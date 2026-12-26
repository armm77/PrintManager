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
#import "PMDaemonValidation.h"

#include <cups/cups.h>
#include <cups/ipp.h>
#include <sys/stat.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <syslog.h>
#include <unistd.h>
#include <errno.h>

/* ── Shared IPP helpers (mirrors PrintManagerHelper.m) ────────────── */

/* Gives up on a cupsd that does not answer: requests are served one by one,
 * so waiting for ever would block everyone else's. */
static int PDCUPSTimeout(http_t *http, void *context)
{
    (void)http; (void)context;
    return 0;
}

static http_t *PDOpenCUPS(void)
{
    http_t *http = httpConnect2(cupsServer(), ippPort(), NULL,
                                AF_UNSPEC, HTTP_ENCRYPTION_IF_REQUESTED,
                                1, 5000, NULL);
    if (!http)
        syslog(LOG_ERR, "printmanagerd: cannot connect to cupsd: %s",
               cupsLastErrorString());
    else
        httpSetTimeout(http, PM_DAEMON_CUPS_TIMEOUT_SECS, PDCUPSTimeout, NULL);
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
 * nothing the file already contained is silently dropped.
 *
 * Returns nil, with errno set, if the file exists but cannot be read whole:
 * writing it back then would lose the options of every printer. */
static NSMutableArray *PDParseLpoptions(NSMutableArray *passthrough)
{
    NSMutableArray *dests = [NSMutableArray array];

    FILE *fp = fopen(PM_CUPS_CONFDIR "/lpoptions", "r");
    if (!fp) return errno == ENOENT ? dests : nil;    /* no file yet → empty */
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    rewind(fp);
    if (sz == 0) { fclose(fp); return dests; }
    if (sz < 0 || sz > (4 * 1024 * 1024)) { fclose(fp); errno = EFBIG; return nil; }
    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) { fclose(fp); errno = ENOMEM; return nil; }
    size_t n = fread(buf, 1, (size_t)sz, fp);
    buf[n] = '\0';
    fclose(fp);
    if (n != (size_t)sz) { free(buf); errno = EIO; return nil; }

    /* Decode losslessly: UTF-8, falling back to Latin-1 (which never fails)
     * so any existing bytes survive the round-trip instead of clobbering. */
    NSString *text = [[NSString alloc] initWithBytes:buf length:n
                                            encoding:NSUTF8StringEncoding];
    if (!text)
        text = [[NSString alloc] initWithBytes:buf length:n
                                      encoding:NSISOLatin1StringEncoding];
    free(buf);
    if (!text) { errno = EILSEQ; return nil; }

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
 * mode 0644, matching what CUPS clients expect to read.
 * Returns NO, with errno set, if it could not. */
static BOOL PDWriteLpoptions(NSArray *dests, NSArray *passthrough)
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

    char tmp[] = PM_CUPS_CONFDIR "/.lpoptions_XXXXXX";
    int tfd = mkstemp(tmp);
    if (tfd < 0) return NO;

    const char *bytes = [out UTF8String];
    size_t total = strlen(bytes), written = 0;
    BOOL ok = (fchmod(tfd, 0644) == 0);
    while (ok && written < total) {
        ssize_t w = write(tfd, bytes + written, total - written);
        if (w < 0 && errno == EINTR) continue;
        if (w <= 0) ok = NO;
        else        written += (size_t)w;
    }
    if (ok) ok = (fsync(tfd) == 0);     /* durability before the rename */
    int e = errno;
    close(tfd);

    if (ok) {
        ok = (rename(tmp, PM_CUPS_CONFDIR "/lpoptions") == 0);
        e  = errno;
    }
    if (!ok) {
        unlink(tmp);
        errno = e;
    }
    return ok;
}

/* Forget a deleted printer, with its "name/instance" destinations. Otherwise
 * a new printer with the same name would inherit its options. */
static BOOL PDRemoveLpoptions(NSString *printerName)
{
    NSMutableArray *passthrough = [NSMutableArray array];
    NSMutableArray *dests       = PDParseLpoptions(passthrough);
    if (!dests) return NO;

    NSString       *instances = [printerName stringByAppendingString:@"/"];
    NSMutableArray *kept      = [NSMutableArray array];
    for (NSDictionary *d in dests) {
        NSString *name = [d objectForKey:@"name"];
        if (![name isEqualToString:printerName] && ![name hasPrefix:instances])
            [kept addObject:d];
    }
    if ([kept count] == [dests count]) return YES;
    return PDWriteLpoptions(kept, passthrough);
}

/* Upsert one option (option != nil → "key=value") or switch the default
 * (option == nil) for printerName. Returns NO, with errno set, if the file
 * could not be read or written. */
static BOOL PDWriteLoptionsLine(NSString *printerName, NSString *option)
{
    NSMutableArray *passthrough = [NSMutableArray array];
    NSMutableArray *dests       = PDParseLpoptions(passthrough);
    if (!dests) return NO;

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

    return PDWriteLpoptions(dests, passthrough);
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

/* The printers that CUPS finds, on the network and on the ports. It also gives
 * the names of its protocols, such as "socket", and the serial and parallel
 * ports, which are not printers: those have no "://". nil if it fails. */
static NSArray *PDFindPrinters(http_t *http, ipp_status_t *status)
{
    ipp_t *request = ippNewRequest(IPP_OP_CUPS_GET_DEVICES);
    ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER,
                  "timeout", PM_DAEMON_FIND_SECS);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, "root");
    ipp_t *response = cupsDoRequest(http, request, "/");
    *status = cupsLastError();
    if (*status == IPP_STATUS_ERROR_NOT_FOUND) {
        ippDelete(response);
        return @[];
    }
    if (!response || *status > IPP_STATUS_OK_EVENTS_COMPLETE) {
        ippDelete(response);
        return nil;
    }

    NSDictionary *keys = @{ @"device-uri":            @PMDaemonFoundURI,
                            @"device-make-and-model": @PMDaemonFoundModel,
                            @"device-info":           @PMDaemonFoundInfo,
                            @"device-location":       @PMDaemonFoundLocation,
                            @"device-id":             @PMDaemonFoundDeviceID };
    NSMutableArray      *found  = [NSMutableArray array];
    NSMutableDictionary *device = nil;
    for (ipp_attribute_t *attr = ippFirstAttribute(response); attr;
         attr = ippNextAttribute(response)) {
        /* An empty attribute goes between one printer and the next. */
        if (ippGetGroupTag(attr) != IPP_TAG_PRINTER || !ippGetName(attr)) {
            device = nil;
            continue;
        }
        if (!device) {
            device = [NSMutableDictionary dictionary];
            [found addObject:device];
        }
        const char *text = ippGetString(attr, 0, NULL);
        NSString   *key  = [keys objectForKey:@(ippGetName(attr))];
        NSString   *value = text ? [NSString stringWithUTF8String:text] : nil;
        if (key && value) [device setObject:value forKey:key];
    }
    ippDelete(response);

    return [found filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(id one, NSDictionary *bindings) {
            (void)bindings;
            NSString *uri = [one objectForKey:@PMDaemonFoundURI] ?: @"";
            return [uri rangeOfString:@"://"].location != NSNotFound;
        }]];
}

static NSDictionary *PDIPPError(ipp_status_t st)
{
    NSString *msg = [NSString stringWithFormat:@"IPP error %d: %s",
                     (int)st, cupsLastErrorString()];
    return PDErrorResponse(msg, (int)st);
}

/* CUPS has made the change, but the lpoptions file has not been updated. */
static NSDictionary *PDLpoptionsError(void)
{
    int e = errno;
    syslog(LOG_ERR, "printmanagerd: cannot update %s: %s",
           PM_CUPS_CONFDIR "/lpoptions", strerror(e));
    return PDErrorResponse([NSString stringWithFormat:
        @"CUPS made the change, but %s could not be updated: %s",
        PM_CUPS_CONFDIR "/lpoptions", strerror(e)], 0);
}

/* nil if the printer exists. CUPS-Add-Modify-Printer creates the printers it
 * does not find, so whoever only wants to change one has to ask first. */
static NSDictionary *PDPrinterMissing(http_t *http, NSString *printer)
{
    ipp_t *req = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [PDPrinterURI(printer) UTF8String]);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, "root");
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                 "requested-attributes", NULL, "printer-name");
    ipp_t *resp         = cupsDoRequest(http, req, "/");
    ipp_status_t status = cupsLastError();
    ippDelete(resp);
    if (status <= IPP_STATUS_OK_EVENTS_COMPLETE) return nil;
    if (status == IPP_STATUS_ERROR_NOT_FOUND)
        return PDErrorResponse([NSString stringWithFormat:
            @"The printer '%@' does not exist.", printer], (int)status);
    return PDIPPError(status);
}

/* ── PPD option validation ───────────────────────────── *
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

/* ── PPD option parser ───────────────────────────────── *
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

/* The text of a printer's PPD, or nil if it has none. A PPD may be in UTF-8
 * or in an 8-bit encoding; *encoding tells which, to write it back alike. */
static NSString *PDReadPPD(NSString *printer, NSStringEncoding *encoding)
{
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:
        @PM_CUPS_CONFDIR "/ppd/%@.ppd", printer]];
    if ([data length] == 0) return nil;
    NSStringEncoding enc = NSUTF8StringEncoding;
    NSString *text = [[NSString alloc] initWithData:data encoding:enc];
    if (!text) {
        enc  = NSISOLatin1StringEncoding;
        text = [[NSString alloc] initWithData:data encoding:enc];
    }
    if (encoding) *encoding = enc;
    return text;
}

/* Replace the choice of every "*Default<Keyword>:" line that `choices` names,
 * leaving the rest of the PPD as it is. The keywords found go into `done`. */
static NSString *PDPPDWithDefaults(NSString *ppd, NSDictionary *choices,
                                   NSMutableSet *done)
{
    NSUInteger      prefix = [@"*Default" length];
    NSMutableArray *lines  = [NSMutableArray arrayWithArray:
                              [ppd componentsSeparatedByString:@"\n"]];
    for (NSUInteger i = 0; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        if (![line hasPrefix:@"*Default"]) continue;
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *key = PDTrim([line substringWithRange:
            NSMakeRange(prefix, colon.location - prefix)]);
        NSString *choice = [choices objectForKey:key];
        if (!choice) continue;
        [lines replaceObjectAtIndex:i withObject:[NSString stringWithFormat:
            @"*Default%@: %@%@", key, choice,
            [line hasSuffix:@"\r"] ? @"\r" : @""]];
        [done addObject:key];
    }
    return [lines componentsJoinedByString:@"\n"];
}

/* A file that is deleted on being closed. In the directory of the socket, and
 * not with tmpfile(): systemd gives the service a read-only /tmp. */
static FILE *PDTemporaryFile(void)
{
    char path[] = PM_RUNDIR "/ppd-XXXXXX";
    int  fd     = mkstemp(path);
    if (fd < 0) return NULL;
    unlink(path);
    FILE *file = fdopen(fd, "w+");
    if (!file) {
        int e = errno;
        close(fd);
        errno = e;
    }
    return file;
}

/* Make `options` (PPD keyword → choice) the defaults of a printer. Returns nil
 * if all went well, or the error response.
 *
 * cupsd ignores the options sent as attributes when the printer has a PPD:
 * they have to be changed in the PPD, which is sent back whole, as lpadmin
 * does. Without a PPD they are sent as "<name>-default" attributes. */
static NSDictionary *PDSetDefaults(http_t *http, NSString *printer,
                                   NSDictionary *options)
{
    ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [PDPrinterURI(printer) UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, "root");

    NSStringEncoding enc = NSUTF8StringEncoding;
    NSString *ppd = PDReadPPD(printer, &enc);
    if (!ppd) {
        for (NSString *k in options) {
            NSString *name = [k isEqualToString:@"PageSize"] ? @"media" : k;
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_KEYWORD,
                         [[name stringByAppendingString:@"-default"] UTF8String],
                         NULL, [[options objectForKey:k] UTF8String]);
        }
        ippDelete(cupsDoRequest(http, request, "/admin/"));
        ipp_status_t st = cupsLastError();
        return st > IPP_STATUS_OK_EVENTS_COMPLETE ? PDIPPError(st) : nil;
    }

    /* Only what the driver offers. */
    NSArray *offered = PDParsePPDOptions(ppd);
    for (NSString *k in options) {
        NSString *v = [options objectForKey:k];
        BOOL found = NO;
        for (NSDictionary *opt in offered)
            if ([[opt objectForKey:@"keyword"] isEqualToString:k])
                for (NSDictionary *choice in [opt objectForKey:@"choices"])
                    if ([[choice objectForKey:@"keyword"] isEqualToString:v])
                        found = YES;
        if (!found) {
            ippDelete(request);
            return PDErrorResponse([NSString stringWithFormat:
                @"The driver of '%@' does not offer %@=%@.", printer, k, v], 0);
        }
    }

    /* The page size has four defaults, which must agree. */
    NSMutableDictionary *choices = [NSMutableDictionary dictionaryWithDictionary:options];
    NSString *page = [options objectForKey:@"PageSize"];
    if (page)
        for (NSString *k in @[ @"PageRegion", @"ImageableArea", @"PaperDimension" ])
            [choices setObject:page forKey:k];

    NSMutableSet *done    = [NSMutableSet set];
    NSString     *changed = PDPPDWithDefaults(ppd, choices, done);
    for (NSString *k in options)
        if (![done containsObject:k]) {
            ippDelete(request);
            return PDErrorResponse([NSString stringWithFormat:
                @"The driver of '%@' has no default for %@.", printer, k], 0);
        }
    if ([changed isEqualToString:ppd]) {
        ippDelete(request);
        return nil;                             /* they already were */
    }

    NSData *data = [changed dataUsingEncoding:enc];
    FILE   *tmp  = PDTemporaryFile();
    if (!data || !tmp
        || fwrite([data bytes], 1, [data length], tmp) != [data length]
        || fflush(tmp) != 0) {
        int e = errno;
        if (tmp) fclose(tmp);
        ippDelete(request);
        return PDErrorResponse([NSString stringWithFormat:
            @"Cannot prepare the new PPD: %s", strerror(e)], 0);
    }
    lseek(fileno(tmp), 0, SEEK_SET);
    ippDelete(cupsDoIORequest(http, request, "/admin/", fileno(tmp), -1));
    ipp_status_t status = cupsLastError();
    fclose(tmp);
    return status > IPP_STATUS_OK_EVENTS_COMPLETE ? PDIPPError(status) : nil;
}

/* ── PMDaemonDispatcher ─────────────────────────────────────────── */

@implementation PMDaemonDispatcher

- (NSDictionary *)dispatchRequest:(NSDictionary *)req
                        callerUID:(uid_t)callerUID
{
    NSString *invalid = nil;
    if (!PMDaemonValidateRequest(req, &invalid)) {
        syslog(LOG_WARNING, "printmanagerd: rejected request from uid=%d: %s",
               (int)callerUID, [invalid UTF8String] ?: "invalid request");
        return PDErrorResponse(invalid ?: @"Invalid request", 0);
    }

    NSString *action  = PDTrim([req objectForKey:@PMDaemonKeyAction]);
    NSString *printer = PDTrim([req objectForKey:@PMDaemonKeyPrinter]);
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

        /* PPD option defaults: a dict of option keyword → choice keyword
         * ("Resolution"→"600dpi", "Duplex"→"DuplexNoTumble"). Checked before
         * anything is changed, as they also go into the lpoptions file. */
        NSMutableDictionary *options = [NSMutableDictionary dictionary];
        NSDictionary *optDict = [params objectForKey:@PMDaemonParamOptions];
        if ([optDict isKindOfClass:[NSDictionary class]]) {
            for (id rawKey in optDict) {
                id rawVal = [optDict objectForKey:rawKey];
                if (![rawKey isKindOfClass:[NSString class]] ||
                    ![rawVal isKindOfClass:[NSString class]])
                    return PDErrorResponse(
                        @"Each option key and value must be a string", 0);
                NSString *k = PDTrim(rawKey);
                NSString *v = PDTrim(rawVal);
                if (!PDValidOptionToken(k) || !PDValidOptionToken(v))
                    return PDErrorResponse(
                        [NSString stringWithFormat:
                         @"Invalid PPD option token: '%@'='%@'", k, v], 0);
                [options setObject:v forKey:k];
            }
        }

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);

        BOOL modifying = [action isEqualToString:@PMDaemonActionModifyPrinter];
        if (modifying) {
            NSDictionary *missing = PDPrinterMissing(http, printer);
            if (missing) { httpClose(http); return missing; }
        }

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

        /* An empty text, sent on purpose, clears the one the printer had. */
        if ([loc  length] > 0 ||
            (modifying && [params objectForKey:@PMDaemonParamLocation]))
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                         "printer-location", NULL, [loc UTF8String]);
        if ([desc length] > 0 ||
            (modifying && [params objectForKey:@PMDaemonParamDescription]))
            ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                         "printer-info", NULL, [desc UTF8String]);

        ipp_t *resp         = cupsDoRequest(http, request, "/admin/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
            httpClose(http);
            return PDIPPError(status);
        }

        /* The options go last, into the PPD of the driver just chosen. */
        NSDictionary *failed = [options count] > 0
            ? PDSetDefaults(http, printer, options) : nil;
        httpClose(http);
        if (failed) return failed;

        /* Also in lpoptions, whose options win over those of the PPD. */
        for (NSString *k in options)
            if (!PDWriteLoptionsLine(printer, [NSString stringWithFormat:
                    @"%@=%@", k, [options objectForKey:k]]))
                return PDLpoptionsError();

        syslog(LOG_INFO, "printmanagerd: %s printer=%s uid=%d options=%lu",
               [action UTF8String], [printer UTF8String],
               (int)callerUID, (unsigned long)[options count]);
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
        return PDRemoveLpoptions(printer) ? PDOKResponse() : PDLpoptionsError();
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
        NSDictionary *missing = PDPrinterMissing(http, printer);
        if (missing) { httpClose(http); return missing; }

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

        NSDictionary *failed = PDPrinterMissing(http, printer);
        if (!failed)
            failed = PDSetDefaults(http, printer, @{ @"PageSize": media });
        httpClose(http);
        if (failed) return failed;

        /* Also in lpoptions, whose options win over those of the PPD. */
        return PDWriteLoptionsLine(printer,
                   [NSString stringWithFormat:@"media=%@", media])
            ? PDOKResponse() : PDLpoptionsError();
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
        return PDWriteLoptionsLine(printer, nil)
            ? PDOKResponse() : PDLpoptionsError();
    }

    /* ── read-ppd ──────────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionReadPPD]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);

        NSString *ppdPath = [NSString stringWithFormat:
            @PM_CUPS_CONFDIR "/ppd/%@.ppd", printer];

        /* Read PPD as plain text — avoids ppdOpenFile/ppdFindAttr/ppdClose
         * which are deprecated since CUPS 1.6 and break -Wdeprecated-declarations.
         * PPD keyword lines have the form:  *Key: "Value"  or  *Key: Value */
        NSString *ppdContent = PDReadPPD(printer, NULL);
        if (![ppdContent length]) {
            return PDErrorResponse([NSString stringWithFormat:
                @"PPD not found or unreadable: %@", ppdPath], 0);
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

        /* When the caller requests the special key "options",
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

    /* ── find-printers ─────────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionFindPrinters]) {
        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);
        ipp_status_t status = IPP_STATUS_OK;
        NSArray *found = PDFindPrinters(http, &status);
        httpClose(http);
        if (!found) return PDIPPError(status);
        syslog(LOG_INFO, "printmanagerd: find-printers found=%lu",
               (unsigned long)[found count]);
        return PDOKResponseWithData(@{ @PMDaemonFoundPrinters: found });
    }

    /* ── unknown action ─────────────────────────────────────────── */
    return PDErrorResponse(
        [NSString stringWithFormat:@"Unknown action: '%@'", action], 0);
}

@end
