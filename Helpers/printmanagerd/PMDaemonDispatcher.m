/*
   Project: PrintManager
   Module:  PMDaemonDispatcher
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMDaemonDispatcher.m
 *
 * Maps JSON action requests to direct libcups IPP calls.
 * The IPP logic here mirrors PrintManagerHelper.m exactly — same operations,
 * same validation, same lpoptions handling — but returns structured NSDictionary
 * responses instead of exit codes + stderr text.
 */

#import "PMDaemonDispatcher.h"
#import "PMDaemonProtocol.h"

#include <cups/cups.h>
#include <cups/ipp.h>
#include <sys/stat.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <syslog.h>
#include <unistd.h>
#include <fcntl.h>

/* ── Shared IPP helpers (mirrors PrintManagerHelper.m) ────────────── */

static http_t *PDOpenCUPS(void)
{
    http_t *http = httpConnect2(cupsServer(), ippPort(), NULL,
                                AF_UNSPEC, HTTP_ENCRYPTION_IF_REQUESTED,
                                1, 5000, NULL);
    if (!http)
        syslog(LOG_ERR, "printmanagerd: cannot connect to cupsd: %s",
               cupsLastErrorString());
    return http;
}

static NSString *PDPrinterURI(NSString *name)
{
    return [NSString stringWithFormat:@"ipp://localhost/printers/%@", name];
}

static NSString *PDTrim(NSString *s)
{
    return [s stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

static int PDSimpleIPP(http_t *http, ipp_op_t op, NSString *printerURI)
{
    ipp_t *req = ippNewRequest(op);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, "root");
    ipp_t *resp         = cupsDoRequest(http, req, "/admin/");
    ipp_status_t status = ippGetStatusCode(resp);
    ippDelete(resp);
    return (status <= IPP_STATUS_OK_EVENTS_COMPLETE) ? 0 : (int)status;
}

/* ── /etc/cups/lpoptions model ───────────────────────────────────── *
 * lpoptions stores one line per destination:
 *     Dest    <name> [opt=val ...]      (a non-default destination)
 *     Default <name> [opt=val ...]      (the default destination)
 * Options may carry quoted values with spaces (opt="a b"), so tokenising
 * is quote-aware and option tokens are round-tripped verbatim.
 *
 * We parse the file into an ordered list of destinations, apply the change
 * in memory, and re-serialise. This avoids two bugs of line-by-line edits:
 *   • prefix matching — "Dest p1" must NOT also match "Dest p10";
 *   • option loss — switching the default must keep every printer's options.
 */

/* Split a line into space/tab-separated tokens, keeping quoted runs whole. */
static NSArray *PDTokenize(NSString *line)
{
    NSMutableArray  *tokens = [NSMutableArray array];
    NSMutableString *cur    = [NSMutableString string];
    BOOL inQuote = NO;
    NSUInteger len = [line length];
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == '"') {
            inQuote = !inQuote;
            [cur appendFormat:@"%C", c];
        } else if ((c == ' ' || c == '\t') && !inQuote) {
            if ([cur length]) { [tokens addObject:[cur copy]]; [cur setString:@""]; }
        } else {
            [cur appendFormat:@"%C", c];
        }
    }
    if ([cur length]) [tokens addObject:[cur copy]];
    return tokens;
}

/* The option key is everything before the first '=' (or the whole token). */
static NSString *PDTokenKey(NSString *token)
{
    NSRange eq = [token rangeOfString:@"="];
    return eq.location == NSNotFound ? token : [token substringToIndex:eq.location];
}

/* Read /etc/cups/lpoptions into ordered mutable dest dicts:
 *   { "name": NSString, "default": NSNumber(BOOL), "opts": NSMutableArray }
 * Lines that are neither Dest nor Default are returned in *passthrough so
 * nothing the file already contained is silently dropped. */
static NSMutableArray *PDParseLpoptions(NSMutableArray *passthrough)
{
    NSMutableArray *dests = [NSMutableArray array];

    FILE *fp = fopen("/etc/cups/lpoptions", "r");
    if (!fp) return dests;                  /* no file yet → empty model */
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    rewind(fp);
    if (sz <= 0 || sz > (4 * 1024 * 1024)) { fclose(fp); return dests; }
    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) { fclose(fp); return dests; }
    size_t n = fread(buf, 1, (size_t)sz, fp);
    buf[n] = '\0';
    fclose(fp);

    /* Decode losslessly: UTF-8, falling back to Latin-1 (which never fails)
     * so any existing bytes survive the round-trip instead of clobbering. */
    NSString *text = [[NSString alloc] initWithBytes:buf length:n
                                            encoding:NSUTF8StringEncoding];
    if (!text)
        text = [[NSString alloc] initWithBytes:buf length:n
                                      encoding:NSISOLatin1StringEncoding];
    free(buf);
    if (!text) return dests;

    for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([line length] == 0) continue;

        NSArray  *tok  = PDTokenize(line);
        NSString *kind = [tok count] > 0 ? [tok objectAtIndex:0] : @"";
        BOOL isDefault = [kind isEqualToString:@"Default"];
        BOOL isDest    = [kind isEqualToString:@"Dest"];
        if ((!isDefault && !isDest) || [tok count] < 2) {
            [passthrough addObject:line];   /* preserve anything unexpected */
            continue;
        }
        NSMutableArray *opts = [NSMutableArray arrayWithArray:
            [tok subarrayWithRange:NSMakeRange(2, [tok count] - 2)]];
        [dests addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
            [tok objectAtIndex:1], @"name",
            @(isDefault),          @"default",
            opts,                  @"opts", nil]];
    }
    return dests;
}

/* Find a destination by exact name, or nil. */
static NSMutableDictionary *PDFindDest(NSArray *dests, NSString *name)
{
    for (NSMutableDictionary *d in dests)
        if ([[d objectForKey:@"name"] isEqualToString:name]) return d;
    return nil;
}

/* Serialise the model and write it atomically (temp + fsync + rename),
 * mode 0644, matching what CUPS clients expect to read. */
static void PDWriteLpoptions(NSArray *dests, NSArray *passthrough)
{
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *d in dests) {
        [out appendString:[[d objectForKey:@"default"] boolValue] ? @"Default " : @"Dest "];
        [out appendString:[d objectForKey:@"name"]];
        for (NSString *t in [d objectForKey:@"opts"])
            [out appendFormat:@" %@", t];
        [out appendString:@"\n"];
    }
    for (NSString *line in passthrough)
        [out appendFormat:@"%@\n", line];

    char tmp[] = "/etc/cups/.lpoptions_XXXXXX";
    int tfd = mkstemp(tmp);
    if (tfd < 0) return;
    fchmod(tfd, 0644);

    const char *bytes = [out UTF8String];
    size_t total = strlen(bytes), written = 0;
    BOOL ok = YES;
    while (written < total) {
        ssize_t w = write(tfd, bytes + written, total - written);
        if (w <= 0) { ok = NO; break; }
        written += (size_t)w;
    }
    if (ok) fsync(tfd);             /* durability before the rename */
    close(tfd);

    if (ok) rename(tmp, "/etc/cups/lpoptions");
    else    unlink(tmp);
}

/* Upsert one option (option != nil → "key=value") or switch the default
 * (option == nil) for printerName. Drop-in replacement — same signature
 * and same two call sites as before. */
static void PDWriteLoptionsLine(NSString *printerName, NSString *option)
{
    NSMutableArray *passthrough = [NSMutableArray array];
    NSMutableArray *dests       = PDParseLpoptions(passthrough);

    if (option) {
        /* Mode A — set/replace one option on this destination. */
        NSMutableDictionary *d = PDFindDest(dests, printerName);
        if (!d) {
            d = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                 printerName,            @"name",
                 @NO,                    @"default",
                 [NSMutableArray array], @"opts", nil];
            [dests addObject:d];
        }
        NSMutableArray *opts = [d objectForKey:@"opts"];
        NSString *key = PDTokenKey(option);
        BOOL replaced = NO;
        for (NSUInteger i = 0; i < [opts count]; i++) {
            if ([PDTokenKey([opts objectAtIndex:i]) isEqualToString:key]) {
                [opts replaceObjectAtIndex:i withObject:option];
                replaced = YES;
                break;
            }
        }
        if (!replaced) [opts addObject:option];
    } else {
        /* Mode B — make printerName the default; the previous default is
         * demoted to a Dest line, every printer's options preserved. */
        NSMutableDictionary *target = PDFindDest(dests, printerName);
        if (!target) {
            target = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                      printerName,            @"name",
                      @NO,                    @"default",
                      [NSMutableArray array], @"opts", nil];
            [dests addObject:target];
        }
        for (NSMutableDictionary *d in dests)
            [d setObject:@(d == target) forKey:@"default"];
    }

    PDWriteLpoptions(dests, passthrough);
}

/* ── Response builders ─────────────────────────────────────────── */

static NSDictionary *PDOKResponse(void)
{
    return @{ @"ok": @YES, @"error": [NSNull null],
              @"code": @0,  @"data": [NSNull null] };
}

static NSDictionary *PDOKResponseWithData(NSDictionary *data)
{
    return @{ @"ok": @YES, @"error": [NSNull null],
              @"code": @0,  @"data": data };
}

static NSDictionary *PDErrorResponse(NSString *msg, int code)
{
    return @{ @"ok": @NO, @"error": msg,
              @"code": @(code), @"data": [NSNull null] };
}

static NSDictionary *PDIPPError(ipp_status_t st)
{
    NSString *msg = [NSString stringWithFormat:@"IPP error %d: %s",
                     (int)st, cupsLastErrorString()];
    return PDErrorResponse(msg, (int)st);
}

/* ── PPD option validation (Phase 2) ───────────────────────────── *
 * A safe PPD option/choice keyword: 1–64 chars drawn from the PPD-legal
 * set [A-Za-z0-9._/+-] and beginning with a letter or digit. This both
 * rejects anything cupsd would refuse and guarantees the token can be
 * written into /etc/cups/lpoptions as KEY=VALUE with no whitespace,
 * quotes, '=', newlines, or shell/option metacharacters that could
 * corrupt the file or inject extra options. */
static BOOL PDValidOptionToken(NSString *s)
{
    NSUInteger n = [s length];
    if (n == 0 || n > 64) return NO;

    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/+-"];
    if ([s rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound)
        return NO;

    unichar c0 = [s characterAtIndex:0];
    return (c0 >= 'A' && c0 <= 'Z') ||
           (c0 >= 'a' && c0 <= 'z') ||
           (c0 >= '0' && c0 <= '9');
}

/* ── PPD option parser (Phase 1) ───────────────────────────────── *
 * Walk the PPD text and extract every user-selectable option group, i.e.
 * each block delimited by:
 *     *OpenUI *<Keyword>/<Translated Label>: PickOne|PickMany|Boolean
 *       *Default<Keyword>: <choiceKeyword>
 *       *<Keyword> <choiceKeyword>/<Translated Label>: "<PostScript code>"
 *       ...
 *     *CloseUI: *<Keyword>
 * (and the JCL variants *JCLOpenUI / *JCLCloseUI).
 *
 * Returns an array of dictionaries:
 *     { keyword, label, default, choices:[ { keyword, label }, ... ] }
 * Pure Foundation string parsing — no PPD API (which is deprecated since
 * CUPS 1.6) and no external helpers, so it is self-contained. Groups with
 * no parsed choices are dropped. */
static NSArray *PDParsePPDOptions(NSString *ppdContent)
{
    NSMutableArray      *options    = [NSMutableArray array];
    NSMutableDictionary *current    = nil;
    NSString            *currentKey = nil;
    NSCharacterSet      *ws = [NSCharacterSet whitespaceCharacterSet];

    for (NSString *raw in [ppdContent componentsSeparatedByString:@"\n"]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![line hasPrefix:@"*"]) continue;

        /* *OpenUI *Keyword/Translated Label: PickOne|PickMany|Boolean */
        NSString *openPrefix = nil;
        if ([line hasPrefix:@"*OpenUI "])         openPrefix = @"*OpenUI ";
        else if ([line hasPrefix:@"*JCLOpenUI "]) openPrefix = @"*JCLOpenUI ";
        if (openPrefix) {
            NSString *rest = [line substringFromIndex:[openPrefix length]];
            NSRange colon = [rest rangeOfString:@":"];
            NSString *spec = (colon.location != NSNotFound)
                ? [rest substringToIndex:colon.location] : rest;
            spec = [spec stringByTrimmingCharactersInSet:ws];
            if ([spec hasPrefix:@"*"]) spec = [spec substringFromIndex:1];

            NSString *kw = spec, *label = spec;
            NSRange slash = [spec rangeOfString:@"/"];
            if (slash.location != NSNotFound) {
                kw    = [spec substringToIndex:slash.location];
                label = [spec substringFromIndex:NSMaxRange(slash)];
            }
            currentKey = kw;
            current = [NSMutableDictionary dictionary];
            [current setObject:kw    forKey:@"keyword"];
            [current setObject:label forKey:@"label"];
            [current setObject:@""   forKey:@"default"];
            [current setObject:[NSMutableArray array] forKey:@"choices"];
            continue;
        }

        /* *CloseUI: *Keyword */
        if ([line hasPrefix:@"*CloseUI:"] || [line hasPrefix:@"*JCLCloseUI:"]) {
            if (current && [[current objectForKey:@"choices"] count] > 0)
                [options addObject:current];
            current = nil; currentKey = nil;
            continue;
        }

        if (!current || !currentKey) continue;

        /* *Default<Keyword>: choiceKeyword */
        NSString *defPrefix = [NSString stringWithFormat:@"*Default%@:", currentKey];
        if ([line hasPrefix:defPrefix]) {
            NSString *def = [[line substringFromIndex:[defPrefix length]]
                             stringByTrimmingCharactersInSet:ws];
            [current setObject:def forKey:@"default"];
            continue;
        }

        /* *<Keyword> choiceKeyword[/Translated Label]: "<code>" */
        NSString *choicePrefix = [NSString stringWithFormat:@"*%@ ", currentKey];
        if ([line hasPrefix:choicePrefix]) {
            NSString *rest = [line substringFromIndex:[choicePrefix length]];
            NSRange colon = [rest rangeOfString:@":"];
            NSString *spec = (colon.location != NSNotFound)
                ? [rest substringToIndex:colon.location] : rest;
            spec = [spec stringByTrimmingCharactersInSet:ws];

            NSString *ck = spec, *cl = spec;
            NSRange slash = [spec rangeOfString:@"/"];
            if (slash.location != NSNotFound) {
                ck = [spec substringToIndex:slash.location];
                cl = [spec substringFromIndex:NSMaxRange(slash)];
            }
            if ([ck length] > 0) {
                [[current objectForKey:@"choices"] addObject:
                    [NSDictionary dictionaryWithObjectsAndKeys:
                        ck, @"keyword", cl, @"label", nil]];
            }
            continue;
        }
    }
    return options;
}

/* ── PMDaemonDispatcher ─────────────────────────────────────────── */

@implementation PMDaemonDispatcher

- (NSDictionary *)dispatchRequest:(NSDictionary *)req
                        callerUID:(uid_t)callerUID
{
    NSString *action  = PDTrim([req objectForKey:@PMDaemonKeyAction]);
    NSString *printer = PDTrim([req objectForKey:@PMDaemonKeyPrinter]);
    NSString *job     = PDTrim([req objectForKey:@PMDaemonKeyJob]);
    NSDictionary *params = [req objectForKey:@PMDaemonKeyParams];
    if (![params isKindOfClass:[NSDictionary class]]) params = @{};

    if ([action length] == 0)
        return PDErrorResponse(@"Missing 'action' field", 0);

    /* ── ping ──────────────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionPing])
        return PDOKResponse();

    /* ── create-printer / modify-printer ───────────────────────── */
    if ([action isEqualToString:@PMDaemonActionCreatePrinter] ||
        [action isEqualToString:@PMDaemonActionModifyPrinter])
    {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        if ([printer length] > 127)
            return PDErrorResponse(@"Printer name exceeds 127 characters (CUPS limit)", 0);

        NSString *uri   = PDTrim([params objectForKey:@PMDaemonParamURI]);
        NSString *model = PDTrim([params objectForKey:@PMDaemonParamModel]);
        NSString *loc   = PDTrim([params objectForKey:@PMDaemonParamLocation]);
        NSString *desc  = PDTrim([params objectForKey:@PMDaemonParamDescription]);

        if ([action isEqualToString:@PMDaemonActionCreatePrinter] && [uri length] == 0)
            return PDErrorResponse(@"'uri' is required for create-printer", 0);

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);

        ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                     "printer-uri", NULL, [PDPrinterURI(printer) UTF8String]);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                     "requesting-user-name", NULL, "root");

        if ([uri length] > 0)
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_URI,
                         "device-uri", NULL, [uri UTF8String]);

        if ([model length] > 0) {
            NSArray *fields = [model componentsSeparatedByString:@"\t"];
            NSString *ppdName = PDTrim([fields objectAtIndex:0]);
            if ([ppdName length] > 0)
                ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_NAME,
                             "ppd-name", NULL, [ppdName UTF8String]);
            if ([fields count] >= 3) {
                NSString *mam = PDTrim([fields objectAtIndex:2]);
                if ([mam length] > 0)
                    ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                                 "printer-make-and-model", NULL, [mam UTF8String]);
            }
        }

        if ([loc  length] > 0)
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                         "printer-location", NULL, [loc UTF8String]);
        if ([desc length] > 0)
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                         "printer-info", NULL, [desc UTF8String]);

        /* Phase 2: apply arbitrary PPD option defaults. The "options" param
         * is a dict of PPD option keyword → choice keyword (e.g.
         * "Resolution"→"600dpi", "Duplex"→"DuplexNoTumble"). Each rides this
         * same CUPS-Add-Modify-Printer request as an IPP_TAG_KEYWORD printer
         * attribute; cupsd maps it to *Default<Keyword> in the printer's PPD,
         * exactly as `lpadmin -o KEY=VALUE` does. Tokens are validated so the
         * pairs can also be round-tripped into /etc/cups/lpoptions safely. */
        NSDictionary *optDict = [params objectForKey:@"options"];
        NSMutableArray *appliedOpts = [NSMutableArray array];
        if ([optDict isKindOfClass:[NSDictionary class]]) {
            for (id rawKey in optDict) {
                id rawVal = [optDict objectForKey:rawKey];
                if (![rawKey isKindOfClass:[NSString class]] ||
                    ![rawVal isKindOfClass:[NSString class]]) {
                    ippDelete(request); httpClose(http);
                    return PDErrorResponse(
                        @"Each option key and value must be a string", 0);
                }
                NSString *k = PDTrim(rawKey);
                NSString *v = PDTrim(rawVal);
                if (!PDValidOptionToken(k) || !PDValidOptionToken(v)) {
                    ippDelete(request); httpClose(http);
                    return PDErrorResponse(
                        [NSString stringWithFormat:
                         @"Invalid PPD option token: '%@'='%@'", k, v], 0);
                }
                ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_KEYWORD,
                             [k UTF8String], NULL, [v UTF8String]);
                [appliedOpts addObject:
                    [NSString stringWithFormat:@"%@=%@", k, v]];
            }
        }

        ipp_t *resp         = cupsDoRequest(http, request, "/admin/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        httpClose(http);

        if (status > IPP_STATUS_OK_EVENTS_COMPLETE) return PDIPPError(status);

        /* Mirror set-paper-size: persist each applied option into
         * /etc/cups/lpoptions so the app reads it back immediately, without
         * waiting for cupsd to propagate the new PPD default. */
        for (NSString *opt in appliedOpts)
            PDWriteLoptionsLine(printer, opt);

        syslog(LOG_INFO, "printmanagerd: %s printer=%s uid=%d options=%lu",
               [action UTF8String], [printer UTF8String],
               (int)callerUID, (unsigned long)[appliedOpts count]);
        return PDOKResponse();
    }

    /* ── delete-printer ────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionDeletePrinter]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);
        int rc = PDSimpleIPP(http, IPP_OP_CUPS_DELETE_PRINTER, PDPrinterURI(printer));
        httpClose(http);
        if (rc) return PDIPPError((ipp_status_t)rc);
        return PDOKResponse();
    }

    /* ── pause-printer / resume-printer / accept-jobs / reject-jobs */
    if ([action isEqualToString:@PMDaemonActionPausePrinter]  ||
        [action isEqualToString:@PMDaemonActionResumePrinter] ||
        [action isEqualToString:@PMDaemonActionAcceptJobs]    ||
        [action isEqualToString:@PMDaemonActionRejectJobs])
    {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);

        ipp_op_t op;
        if      ([action isEqualToString:@PMDaemonActionPausePrinter])  op = IPP_OP_PAUSE_PRINTER;
        else if ([action isEqualToString:@PMDaemonActionResumePrinter]) op = IPP_OP_RESUME_PRINTER;
        else if ([action isEqualToString:@PMDaemonActionAcceptJobs])    op = IPP_OP_CUPS_ACCEPT_JOBS;
        else                                                             op = IPP_OP_CUPS_REJECT_JOBS;

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);
        int rc = PDSimpleIPP(http, op, PDPrinterURI(printer));
        httpClose(http);
        return rc ? PDIPPError((ipp_status_t)rc) : PDOKResponse();
    }

    /* ── set-shared ────────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionSetShared]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        NSString *val = PDTrim([params objectForKey:@PMDaemonParamValue]);
        if ([val length] == 0)
            return PDErrorResponse(@"'value' (true/false) is required for set-shared", 0);
        BOOL shared = [val isEqualToString:@"true"];

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);

        ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                     "printer-uri", NULL, [PDPrinterURI(printer) UTF8String]);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                     "requesting-user-name", NULL, "root");
        ippAddBoolean(request, IPP_TAG_PRINTER, "printer-is-shared", shared ? 1 : 0);

        ipp_t *resp         = cupsDoRequest(http, request, "/admin/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        httpClose(http);
        return (status > IPP_STATUS_OK_EVENTS_COMPLETE)
            ? PDIPPError(status) : PDOKResponse();
    }

    /* ── set-paper-size ────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionSetPaperSize]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        NSString *media = PDTrim([params objectForKey:@PMDaemonParamMedia]);
        if ([media length] == 0)
            return PDErrorResponse(@"'media' is required for set-paper-size", 0);

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);

        ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                     "printer-uri", NULL, [PDPrinterURI(printer) UTF8String]);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                     "requesting-user-name", NULL, "root");
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_KEYWORD,
                     "media", NULL, [media UTF8String]);

        ipp_t *resp         = cupsDoRequest(http, request, "/admin/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        httpClose(http);

        if (status > IPP_STATUS_OK_EVENTS_COMPLETE) return PDIPPError(status);
        /* Update lpoptions immediately so app can read it without waiting
         * for cupsd to propagate the change to cupsGetDests2. */
        PDWriteLoptionsLine(printer,
            [NSString stringWithFormat:@"media=%@", media]);
        return PDOKResponse();
    }

    /* ── set-default ───────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionSetDefault]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);
        int rc = PDSimpleIPP(http, IPP_OP_CUPS_SET_DEFAULT, PDPrinterURI(printer));
        httpClose(http);
        if (rc) return PDIPPError((ipp_status_t)rc);
        /* Immediately reflect in lpoptions */
        PDWriteLoptionsLine(printer, nil);
        return PDOKResponse();
    }

    /* ── read-ppd ──────────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionReadPPD]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);

        NSString *ppdPath = [NSString stringWithFormat:
            @"/etc/cups/ppd/%@.ppd", printer];

        /* Read PPD as plain text — avoids ppdOpenFile/ppdFindAttr/ppdClose
         * which are deprecated since CUPS 1.6 and break -Wdeprecated-declarations.
         * PPD keyword lines have the form:  *Key: "Value"  or  *Key: Value */
        NSError *readErr = nil;
        NSString *ppdContent = [NSString stringWithContentsOfFile:ppdPath
                                                         encoding:NSUTF8StringEncoding
                                                            error:&readErr];
        if (![ppdContent length]) {
            return PDErrorResponse(
                [NSString stringWithFormat:@"PPD not found or unreadable: %@ (%@)",
                 ppdPath, [readErr localizedDescription] ?: @"unknown error"], 0);
        }

        NSString *keysParam = PDTrim([params objectForKey:@PMDaemonParamKeys]);
        NSArray *requestedKeys = [keysParam length] > 0
            ? [keysParam componentsSeparatedByString:@","]
            : @[@"NickName", @"ModelName", @"PCFileName", @"DefaultPageSize"];

        NSMutableSet *wantedKeys = [NSMutableSet setWithCapacity:[requestedKeys count]];
        for (NSString *k in requestedKeys)
            [wantedKeys addObject:PDTrim(k)];

        NSMutableDictionary *ppdData = [NSMutableDictionary dictionary];
        for (NSString *line in [ppdContent componentsSeparatedByString:@"\n"]) {
            if (![line hasPrefix:@"*"]) continue;
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) continue;
            NSString *key = [[[line substringToIndex:colon.location]
                              substringFromIndex:1]
                             stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (![wantedKeys containsObject:key]) continue;
            NSString *val = [[line substringFromIndex:NSMaxRange(colon)]
                             stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([val hasPrefix:@"\""] && [val hasSuffix:@"\""] && [val length] >= 2)
                val = [val substringWithRange:NSMakeRange(1, [val length] - 2)];
            if ([key length] > 0 && [val length] > 0)
                [ppdData setObject:val forKey:key];
        }

        syslog(LOG_INFO, "printmanagerd: read-ppd printer=%s keys=%lu",
               [printer UTF8String], (unsigned long)[ppdData count]);

        /* Phase 1: when the caller requests the special key "options",
         * attach the full PPD option set parsed from the *OpenUI groups.
         * Gated so the lightweight 4-key diagnostics call skips the parse. */
        if ([wantedKeys containsObject:@"options"]) {
            NSArray *opts = PDParsePPDOptions(ppdContent);
            [ppdData setObject:opts forKey:@"options"];
            syslog(LOG_INFO, "printmanagerd: read-ppd printer=%s options=%lu",
                   [printer UTF8String], (unsigned long)[opts count]);
        }

        return PDOKResponseWithData(ppdData);
    }

    /* ── print-test-page ───────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionPrintTestPage]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        NSString *file = PDTrim([params objectForKey:@PMDaemonParamFile]);
        if ([file length] == 0)
            return PDErrorResponse(@"'file' path is required for print-test-page", 0);

        /* Resolve '..' and symlinks, then confirm the result is inside an
         * allowed location. Resolving BEFORE the allow-list check means a
         * symlink planted in /tmp cannot point the print outside it. */
        NSString *canonical = [[file stringByStandardizingPath]
                                  stringByResolvingSymlinksInPath];
        NSArray *allowed = @[ @"/tmp/printmanager-test-page",
                              @"/var/tmp/printmanager-test-page",
                              @"/usr/share/cups/data",
                              @"/usr/local/share/cups/data" ];
        BOOL pathOK = NO;
        for (NSString *p in allowed) {
            if ([canonical isEqualToString:p]) { pathOK = YES; break; }
            NSString *dir = [p hasSuffix:@"/"] ? p : [p stringByAppendingString:@"/"];
            if ([canonical hasPrefix:dir]) { pathOK = YES; break; }
        }
        if (!pathOK)
            return PDErrorResponse(@"Test page path is outside allowed locations.", 0);

        /* Open WITHOUT following a final-component symlink and confirm a
         * regular file — this closes the check->use race in world-writable
         * /tmp. We stream the bytes from our own fd, so cupsd never receives
         * the path and cannot re-open (re-follow) it. (Hardlink-to-secret is
         * blocked by the kernel's fs.protected_hardlinks, on by default on
         * Debian 13 / Fedora 43.) */
        int fd = open([canonical fileSystemRepresentation],
                      O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0)
            return PDErrorResponse(
                @"Cannot open test page (missing, or path is a symlink)", 0);
        struct stat stbuf;
        if (fstat(fd, &stbuf) != 0 || !S_ISREG(stbuf.st_mode)) {
            close(fd);
            return PDErrorResponse(@"Test page is not a regular file", 0);
        }

        http_t *http = PDOpenCUPS();
        if (!http) { close(fd); return PDErrorResponse(@"Cannot connect to cupsd", 0); }

        int jobID = cupsCreateJob(http, [printer UTF8String],
                                  "PrintManager Test Page", 0, NULL);
        if (jobID <= 0) {
            ipp_status_t e = cupsLastError();
            close(fd); httpClose(http);
            return PDIPPError(e);
        }

        /* CUPS_FORMAT_AUTO lets cupsd sniff the document type. */
        if (cupsStartDocument(http, [printer UTF8String], jobID, "test-page",
                              CUPS_FORMAT_AUTO, 1) != HTTP_STATUS_CONTINUE) {
            close(fd); httpClose(http);
            return PDErrorResponse(@"cupsd rejected the test-page document", 0);
        }

        char rbuf[8192];
        ssize_t rn;
        BOOL streamOK = YES;
        while ((rn = read(fd, rbuf, sizeof(rbuf))) > 0) {
            if (cupsWriteRequestData(http, rbuf, (size_t)rn) != HTTP_STATUS_CONTINUE) {
                streamOK = NO;
                break;
            }
        }
        if (rn < 0) streamOK = NO;      /* read error */
        close(fd);

        ipp_status_t fin = cupsFinishDocument(http, [printer UTF8String]);
        httpClose(http);

        if (!streamOK)
            return PDErrorResponse(@"Failed streaming test page to CUPS", 0);
        if (fin > IPP_STATUS_OK_EVENTS_COMPLETE)
            return PDIPPError(fin);
        return PDOKResponseWithData(@{ @"job_id": @(jobID) });
    }

    /* ── delete-job / hold-job / resume-job ────────────────────── */
    if ([action isEqualToString:@PMDaemonActionDeleteJob] ||
        [action isEqualToString:@PMDaemonActionHoldJob]   ||
        [action isEqualToString:@PMDaemonActionResumeJob])
    {
        if ([job length] == 0)
            return PDErrorResponse(@"'job' is required for job operations", 0);

        NSInteger jobNum = [job integerValue];
        if (jobNum <= 0)
            return PDErrorResponse(@"Invalid job ID", 0);

        NSString *jobURI = [NSString stringWithFormat:
            @"ipp://localhost/jobs/%ld", (long)jobNum];

        ipp_op_t op;
        if      ([action isEqualToString:@PMDaemonActionDeleteJob]) op = IPP_OP_CANCEL_JOB;
        else if ([action isEqualToString:@PMDaemonActionHoldJob])   op = IPP_OP_HOLD_JOB;
        else                                                         op = IPP_OP_RELEASE_JOB;

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);

        ipp_t *request = ippNewRequest(op);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                     "job-uri", NULL, [jobURI UTF8String]);
        ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                     "requesting-user-name", NULL, "root");

        ipp_t *resp         = cupsDoRequest(http, request, "/jobs/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        httpClose(http);
        return (status > IPP_STATUS_OK_EVENTS_COMPLETE)
            ? PDIPPError(status) : PDOKResponse();
    }

    /* ── unknown action ─────────────────────────────────────────── */
    return PDErrorResponse(
        [NSString stringWithFormat:@"Unknown action: '%@'", action], 0);
}

@end
