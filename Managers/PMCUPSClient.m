/*
   Project: PrintManager
   Module:  PMCUPSClient
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMCUPSClient.h"
#import "../Models/PMDeviceURI.h"
#import "../Models/PMErrorDomain.h"
#import "../Models/PMPaperSize.h"
#import "../Helpers/printmanagerd/PMPlatform.h"

/* Pull in the full libcups API. */
#include <cups/cups.h>
#include <cups/ppd.h>

/* ── Internal constants ───────────────────────────────────────────── */

/** Minimum CUPS IPP status considered "success". */
#define PM_IPP_OK IPP_STATUS_OK_EVENTS_COMPLETE

/* ── PMCUPSClient ────────────────────────────────────────────────── */

@interface PMCUPSClient ()
- (NSString *)_ppdKeywordForPWGKeyword:(NSString *)pwg;
- (NSString *)_displayNameForPWGKeyword:(NSString *)kw;
@end

@implementation PMCUPSClient

/* ── Singleton ───────────────────────────────────────────────────── */

+ (instancetype)sharedClient
{
    static PMCUPSClient *sInstance = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sInstance = [[PMCUPSClient alloc] init];
    });
    return sInstance;
}

/* ── Private helpers ─────────────────────────────────────────────── */

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    NSDictionary *info = [NSDictionary dictionaryWithObject:
        NSLocalizedString(description ? description : @"CUPS error", nil)
                                                     forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:PMCUPSClientErrorDomain
                               code:code
                           userInfo:info];
}

- (NSError *)cupsLastError
{
    int code = cupsLastError();
    const char *msg = cupsLastErrorString();
    NSString *description = msg
        ? [NSString stringWithUTF8String:msg]
        : @"Unknown CUPS error";
    return [self errorWithCode:code description:description];
}

/* ── Connection ──────────────────────────────────────────────────── */

/* http_t is not thread-safe, so every operation opens its own connection and
 * closes it when done, with httpClose(). */
- (nullable http_t *)newConnection
{
    http_t *http = httpConnect2(cupsServer(),
                                ippPort(),
                                NULL,
                                AF_UNSPEC,
                                HTTP_ENCRYPTION_IF_REQUESTED,
                                1,
                                30000,
                                NULL);
    if (!http)
        NSLog(@"[PMCUPSClient] newConnection failed: %s", cupsLastErrorString());
    return http;
}

/* ── Printers ────────────────────────────────────────────────────── */

/* Whether CUPS only knows of a printer because it has seen it on the network,
 * as it does on Linux with Avahi: nobody has created it, so it can neither be
 * modified nor deleted. On being used it gets a queue for a minute. */
static BOOL PMIsOnlyDetected(cups_dest_t *dest)
{
    const char *type      = cupsGetOption("printer-type",
                                          dest->num_options, dest->options);
    const char *temporary = cupsGetOption("printer-is-temporary",
                                          dest->num_options, dest->options);
    return (type && (strtoul(type, NULL, 10) & CUPS_PRINTER_DISCOVERED))
        || (temporary && strcmp(temporary, "true") == 0);
}

- (nullable NSArray<PMPrinter *> *)getPrintersWithError:(NSError **)error
{
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    cups_dest_t *dests    = NULL;
    int          numDests = cupsGetDests2(http, &dests);
    httpClose(http);

    /* It also gives 0 if the connection is lost halfway. */
    if (numDests < 0
        || (numDests == 0 && cupsLastError() >= IPP_STATUS_ERROR_INTERNAL)) {
        if (error) *error = [self cupsLastError];
        return nil;
    }
    if (numDests == 0) return [NSArray array];

    NSMutableArray *printers = [NSMutableArray arrayWithCapacity:(NSUInteger)numDests];

    for (int i = 0; i < numDests; i++) {
        cups_dest_t *d = &dests[i];
        if (PMIsOnlyDetected(d)) continue;
        PMPrinter *p   = [[PMPrinter alloc] initWithName:
                          [NSString stringWithUTF8String:d->name]];

        /* State */
        const char *stateStr = cupsGetOption("printer-state",
                                              d->num_options, d->options);
        int state = stateStr ? atoi(stateStr) : IPP_PSTATE_IDLE;
        if (state == IPP_PSTATE_STOPPED) {
            [p setPaused:YES]; [p setState:@"disabled"];
        } else if (state == IPP_PSTATE_PROCESSING) {
            [p setPaused:NO];  [p setState:@"printing"];
        } else {
            [p setPaused:NO];  [p setState:@"idle"];
        }

        /* Accepting */
        const char *accepting = cupsGetOption("printer-is-accepting-jobs",
                                               d->num_options, d->options);
        [p setAcceptingJobs:(!accepting || strcmp(accepting, "true") == 0)];

        /* Default */
        [p setDefaultPrinter:(d->is_default != 0)];

        /* Shared */
        const char *shared = cupsGetOption("printer-is-shared",
                                            d->num_options, d->options);
        [p setShared:(shared && strcmp(shared, "true") == 0)];

        /* Device URI */
        const char *uri = cupsGetOption("device-uri",
                                         d->num_options, d->options);
        if (uri) [p setDeviceURI:[NSString stringWithUTF8String:uri]];

        /* Description / Location */
        const char *desc = cupsGetOption("printer-info",
                                          d->num_options, d->options);
        if (desc) [p setPrinterDescription:[NSString stringWithUTF8String:desc]];

        const char *loc = cupsGetOption("printer-location",
                                         d->num_options, d->options);
        if (loc) [p setLocation:[NSString stringWithUTF8String:loc]];

        const char *model = cupsGetOption("printer-make-and-model",
                                           d->num_options, d->options);
        if (model) [p setMakeAndModel:[NSString stringWithUTF8String:model]];

        /* Paper size — read media-default (set via IPP) or media option */
        const char *media = cupsGetOption("media",
                                           d->num_options, d->options);
        if (!media) media = cupsGetOption("DefaultMedia",
                                           d->num_options, d->options);
        if (!media) media = cupsGetOption("media-default",
                                           d->num_options, d->options);
        if (media) [p setPaperSize:[NSString stringWithUTF8String:media]];

        /* State reason */
        const char *reason = cupsGetOption("printer-state-reasons",
                                            d->num_options, d->options);
        if (reason) [p setStateMessage:[NSString stringWithUTF8String:reason]];

        [printers addObject:p];
    }

    cupsFreeDests(numDests, dests);

    [printers sortUsingComparator:^NSComparisonResult(PMPrinter *a, PMPrinter *b) {
        return [[a name] localizedCaseInsensitiveCompare:[b name]];
    }];

    return printers;
}

static NSString *PMStringOf(ipp_attribute_t *attr)
{
    const char *value = ippGetString(attr, 0, NULL);
    return (value ? [NSString stringWithUTF8String:value] : nil) ?: @"";
}

/* The jobs not done yet; those of all the printers if there is no name.
 * cupsGetJobs2() gives neither the pages nor the paper, so the request is sent
 * directly. */
- (nullable NSArray<PMPrintJob *> *)getJobsForPrinter:(nullable NSString *)printerName
                                                error:(NSError **)error
{
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    static const char * const requested[] = {
        "job-id", "job-name", "job-originating-user-name", "job-state",
        "job-k-octets", "job-impressions", "job-impressions-completed",
        "job-media-sheets-completed", "media", "PageSize"
    };
    char uri[HTTP_MAX_URI] = "ipp://localhost/";
    if (printerName)
        httpAssembleURIf(HTTP_URI_CODING_ALL, uri, sizeof(uri), "ipp", NULL,
                         "localhost", 0, "/printers/%s", [printerName UTF8String]);
    ipp_t *request = ippNewRequest(IPP_OP_GET_JOBS);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, uri);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, cupsUser());
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                 "which-jobs", NULL, "not-completed");
    ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes",
                  (int)(sizeof(requested) / sizeof(requested[0])), NULL, requested);

    ipp_t *response = cupsDoRequest(http, request, "/");
    httpClose(http);
    if (!response || ippGetStatusCode(response) > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        ippDelete(response);
        return nil;
    }

    NSMutableArray *jobs = [NSMutableArray array];
    PMPrintJob     *job  = nil;
    for (ipp_attribute_t *attr = ippFirstAttribute(response); attr;
         attr = ippNextAttribute(response)) {
        const char *name = ippGetName(attr);
        if (!name || ippGetGroupTag(attr) != IPP_TAG_JOB) {
            job = nil;      /* what separates a job from the next one */
            continue;
        }
        if (!job) {
            job = [[PMPrintJob alloc] init];
            [jobs addObject:job];
        }

        if (strcmp(name, "job-id") == 0)
            [job setJobID:[NSString stringWithFormat:@"%d", ippGetInteger(attr, 0)]];
        else if (strcmp(name, "job-name") == 0)
            [job setTitle:PMStringOf(attr)];
        else if (strcmp(name, "job-originating-user-name") == 0)
            [job setOwner:PMStringOf(attr)];
        else if (strcmp(name, "job-k-octets") == 0)
            [job setSizeKB:ippGetInteger(attr, 0)];
        /* How many pages it has or, if not known, how many are printed. */
        else if (strcmp(name, "job-impressions") == 0
                 || strcmp(name, "job-impressions-completed") == 0
                 || strcmp(name, "job-media-sheets-completed") == 0)
            [job setPages:MAX([job pages], ippGetInteger(attr, 0))];
        else if (strcmp(name, "media") == 0 || strcmp(name, "PageSize") == 0)
            [job setPaper:[self _ppdKeywordForPWGKeyword:PMStringOf(attr)]];
        else if (strcmp(name, "job-state") == 0)
            switch (ippGetInteger(attr, 0)) {
                case IPP_JSTATE_PENDING:    [job setStatus:@"pending"];    break;
                case IPP_JSTATE_HELD:       [job setStatus:@"held"];       break;
                case IPP_JSTATE_PROCESSING: [job setStatus:@"processing"]; break;
                case IPP_JSTATE_STOPPED:    [job setStatus:@"stopped"];    break;
            }
    }
    ippDelete(response);
    return jobs;
}

/* ── Drivers ─────────────────────────────────────────────────────── */

/* cupsGetPPDs2() is no longer in CUPS 2.x: the request is sent directly. Each
 * entry is "ppd-name TAB make TAB make-and-model"; they are sorted by the last
 * one. */
- (nullable NSArray *)getPPDListWithError:(NSError **)error
{
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    static const char * const requested[] = {
        "ppd-name", "ppd-make", "ppd-make-and-model"
    };
    ipp_t *request = ippNewRequest(IPP_OP_CUPS_GET_PPDS);
    ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                  "requested-attributes",
                  (int)(sizeof(requested) / sizeof(requested[0])),
                  NULL, requested);

    ipp_t *response = cupsDoRequest(http, request, "/");
    httpClose(http);

    if (!response) {
        if (error) *error = [self cupsLastError];
        return nil;
    }

    ipp_status_t status = ippGetStatusCode(response);
    if (status > PM_IPP_OK) {
        ippDelete(response);
        if (error) *error = [self cupsLastError];
        return nil;
    }

    NSMutableArray *result = [NSMutableArray array];
    NSString *curName  = nil;
    NSString *curMake  = nil;
    NSString *curModel = nil;

    ipp_attribute_t *attr = ippFirstAttribute(response);
    while (attr) {
        const char *attrName = ippGetName(attr);
        if (!attrName) {
            if ([curName length] > 0) {
                [result addObject:[NSString stringWithFormat:@"%@\t%@\t%@",
                    curName,
                    curMake  ? curMake  : @"Generic",
                    curModel ? curModel : @""]];
                curName = curMake = curModel = nil;
            }
        } else if (strcmp(attrName, "ppd-name") == 0) {
            const char *v = ippGetString(attr, 0, NULL);
            if (v) curName = [NSString stringWithUTF8String:v];
        } else if (strcmp(attrName, "ppd-make") == 0) {
            const char *v = ippGetString(attr, 0, NULL);
            if (v) curMake = [NSString stringWithUTF8String:v];
        } else if (strcmp(attrName, "ppd-make-and-model") == 0) {
            const char *v = ippGetString(attr, 0, NULL);
            if (v) curModel = [NSString stringWithUTF8String:v];
        }
        attr = ippNextAttribute(response);
    }
    /* Flush last entry if response didn't end with a group separator */
    if ([curName length] > 0)
        [result addObject:[NSString stringWithFormat:@"%@\t%@\t%@",
            curName,
            curMake  ? curMake  : @"Generic",
            curModel ? curModel : @""]];

    ippDelete(response);

    return [result count] > 0 ? result : nil;
}
/* ── IPP write helpers ───────────────────────────────────────────── */

/** Returns paper sizes by reading the PPD from the CUPS driver catalog.
 *  For a driver that the printer does not have yet.
 *  driverKey: e.g. "drv:///sample.drv/laserjet.ppd" */
- (NSArray *)getPaperSizesForDriverKey:(NSString *)driverKey
{
    if (![driverKey length]) return @[];

    /* Extract base PPD filename: "drv:///sample.drv/laserjet.ppd" → "laserjet" */
    NSString *ppdBase = [[driverKey lastPathComponent] stringByDeletingPathExtension];

    /* ── Strategy 1: find an already-installed printer using this driver ──
     * This is the most reliable source — same PPD that Modify reads.
     * Scan /etc/cups/ppd/ for a file whose PCFileName matches ppdBase. */
    NSString *ppdDir = @PM_CUPS_CONFDIR "/ppd";
    NSArray  *installed = [[NSFileManager defaultManager]
                           contentsOfDirectoryAtPath:ppdDir error:nil];
    for (NSString *file in installed) {
        if (![[file pathExtension] isEqualToString:@"ppd"]) continue;
        NSString *path = [ppdDir stringByAppendingPathComponent:file];
        /* Quick filename match first */
        NSString *fileLow = [[file stringByDeletingPathExtension] lowercaseString];
        BOOL nameMatch = [fileLow rangeOfString:[ppdBase lowercaseString]].location
                         != NSNotFound;
        if (!nameMatch) {
            /* Peek at PCFileName line inside the PPD */
            NSString *head = [NSString stringWithContentsOfFile:path
                              encoding:NSUTF8StringEncoding error:nil];
            NSString *needle = [NSString stringWithFormat:@"PCFileName: %@.ppd",
                                ppdBase];
            nameMatch = [head rangeOfString:needle
                          options:NSCaseInsensitiveSearch].location != NSNotFound;
        }
        if (nameMatch) {
            NSArray *sizes = [self getPaperSizesForPrinter:path error:nil];
            if ([sizes count] > 0) {
                return sizes;
            }
        }
    }

    /* ── Strategy 2: IPP CUPS_GET_PPD → temp file → ppdOpenFile ──────── */
    {
        http_t *http2 = [self newConnection];
        if (http2) {
            ipp_t *req = ippNewRequest(IPP_OP_CUPS_GET_PPD);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "ppd-name", NULL, [driverKey UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, cupsUser());

            char tmpFile[] = "/tmp/pm_ppd_XXXXXX";
            int fd = mkstemp(tmpFile);
            if (fd >= 0) {
                /* cupsDoIORequest takes ownership of req, but not of fd. */
                ipp_t *resp = cupsDoIORequest(http2, req, "/", -1, fd);
                close(fd);
                NSArray *sizes = nil;
                if (resp) {
                    ipp_status_t st = ippGetStatusCode(resp);
                    ippDelete(resp);
                    if (st <= IPP_STATUS_OK_EVENTS_COMPLETE) {
                        NSString *tmpPath = [NSString stringWithUTF8String:tmpFile];
                        sizes = [self getPaperSizesForPrinter:tmpPath error:nil];
                    }
                }
                /* Always remove the temp file — regardless of IPP status. */
                unlink(tmpFile);

                httpClose(http2);
                if ([sizes count] > 0) {
                    return sizes;
                }
            } else {
                /* mkstemp failed — req was not consumed, delete it. */
                ippDelete(req);
                httpClose(http2);
            }
        }
    }

    /* ── Strategy 3: return empty — caller keeps current popup unchanged ─ */
    return @[];
}

- (NSDictionary *)savedOptionsForPrinter:(NSString *)name
{
    NSMutableDictionary *vals = [NSMutableDictionary dictionary];
    if (![name length]) return vals;

    NSCharacterSet *ws    = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSArray        *paths = @[ @PM_CUPS_CONFDIR "/lpoptions",
        [NSHomeDirectory() stringByAppendingPathComponent:@".cups/lpoptions"] ];

    for (NSString *path in paths) {
        NSString *content = [NSString stringWithContentsOfFile:path
                                                      encoding:NSUTF8StringEncoding
                                                         error:NULL];
        for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
            NSMutableArray *tok = [NSMutableArray array];
            for (NSString *t in [line componentsSeparatedByCharactersInSet:ws])
                if ([t length]) [tok addObject:t];
            if ([tok count] < 2) continue;

            /* "Dest <name> opt=val …", or "Default" for the default printer.
             * The whole name: "p1" is neither "p10" nor "p1/instance". */
            NSString *kind = [tok objectAtIndex:0];
            if (![kind isEqualToString:@"Dest"] && ![kind isEqualToString:@"Default"])
                continue;
            if (![[tok objectAtIndex:1] isEqualToString:name]) continue;

            for (NSUInteger i = 2; i < [tok count]; i++) {
                NSString *kv = [tok objectAtIndex:i];
                NSRange eq = [kv rangeOfString:@"="];
                if (eq.location == NSNotFound || eq.location == 0) continue;
                NSString *v = [kv substringFromIndex:NSMaxRange(eq)];
                if ([v length])
                    [vals setObject:v forKey:[kv substringToIndex:eq.location]];
            }
        }
    }
    return vals;
}

/* A connection for IPP to the printer of an address, and the URI to ask it
 * with. NULL if the printer has no IPP or does not answer. */
- (http_t *)connectionToDeviceURI:(NSString *)deviceURI printerURI:(NSString **)printerURI
{
    char scheme[32], user[256], host[256], resource[1024], uri[1024];
    int  port = 0;

    /* CUPS finds out the host of those of Bonjour, but not with "dnssd://". */
    if ([PMDeviceURI URIIsBonjour:deviceURI]) {
        if ([deviceURI rangeOfString:@"._ipp"].location == NSNotFound) return NULL;
        if ([deviceURI hasPrefix:@"dnssd:"])
            deviceURI = [([deviceURI rangeOfString:@"._ipps."].location == NSNotFound
                             ? @"ipp" : @"ipps") stringByAppendingString:
                                [deviceURI substringFromIndex:[@"dnssd" length]]];
        cups_dest_t *dest = cupsGetDestWithURI(NULL, [deviceURI UTF8String]);
        if (!dest) return NULL;
        http_t *http = cupsConnectDest(dest, CUPS_DEST_FLAGS_DEVICE, 5000, NULL,
                                       resource, sizeof(resource), NULL, NULL);
        cupsFreeDests(1, dest);
        if (!http) return NULL;
        httpGetHostname(http, host, sizeof(host));
        httpAssembleURI(HTTP_URI_CODING_ALL, uri, sizeof(uri), "ipp", NULL, host,
                        httpAddrPort(httpGetAddress(http)), resource);
        *printerURI = [NSString stringWithUTF8String:uri];
        return http;
    }

    if (httpSeparateURI(HTTP_URI_CODING_ALL, [deviceURI UTF8String],
                        scheme, sizeof(scheme), user, sizeof(user),
                        host, sizeof(host), &port, resource, sizeof(resource)) < HTTP_URI_STATUS_OK)
        return NULL;
    /* Most of those used over JetDirect or LPD also have IPP. */
    if (strcmp(scheme, "socket") == 0 || strcmp(scheme, "lpd") == 0) {
        snprintf(scheme, sizeof(scheme), "%s", "ipp");
        snprintf(resource, sizeof(resource), "%s", "/ipp/print");
        port = 631;
    }
    if (strcmp(scheme, "ipp") != 0 && strcmp(scheme, "ipps") != 0) return NULL;

    /* Without the user and the password that the address may have. */
    httpAssembleURI(HTTP_URI_CODING_ALL, uri, sizeof(uri), scheme, NULL, host, port, resource);
    *printerURI = [NSString stringWithUTF8String:uri];
    return httpConnect2(host, port, NULL, AF_UNSPEC,
                        strcmp(scheme, "ipps") == 0 ? HTTP_ENCRYPTION_ALWAYS
                                                    : HTTP_ENCRYPTION_IF_REQUESTED,
                        1, 5000, NULL);
}

- (nullable NSString *)getPaperSizeOfDeviceURI:(NSString *)deviceURI
{
    NSString *uri  = nil;
    http_t   *http = [self connectionToDeviceURI:deviceURI printerURI:&uri];
    if (!http) return nil;
    httpSetTimeout(http, 5.0, NULL, NULL);

    char scheme[32], user[256], host[256], resource[1024];
    int  port = 0;
    httpSeparateURI(HTTP_URI_CODING_ALL, [uri UTF8String], scheme, sizeof(scheme),
                    user, sizeof(user), host, sizeof(host), &port, resource, sizeof(resource));
    ipp_t *request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL,
                 [uri UTF8String]);
    /* Some printers, such as the HP LaserJet M1536dnf, give this one only along
     * with the rest. */
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                 "requested-attributes", NULL, "all");
    ipp_t *response = cupsDoRequest(http, request, resource);
    ipp_attribute_t *attr = ippFindAttribute(response, "media-default", IPP_TAG_ZERO);
    NSString *paper = attr ? [self _ppdKeywordForPWGKeyword:PMStringOf(attr)] : nil;
    ippDelete(response);
    httpClose(http);
    return [paper length] > 0 ? paper : nil;
}

- (nullable NSString *)getDefaultPaperSizeForPrinter:(NSString *)name
                                               error:(NSError **)error
{
    /* ── Strategy 0: /etc/cups/lpoptions ─────────────────────────────────────
     * printmanagerd writes media= to /etc/cups/lpoptions atomically and sets
     * permissions 0644 (fchmod before rename) so the app process, which
     * runs as a normal user, can read the file.
     * This file is the authoritative source: cupsGetDests2 (Strategy 1)
     * reads from cupsd in-memory state which may lag several seconds.
     * Format: "Dest printerName media=A4 ...other-options..." */
    {
        NSDictionary *saved = [self savedOptionsForPrinter:name];
        NSString     *kw    = [saved objectForKey:@"media"]
                           ?: [saved objectForKey:@"PageSize"];
        if (kw) return [self _ppdKeywordForPWGKeyword:kw];
    }

    /* ── The PPD's own default ────────────────────────────────────────
     * Before asking CUPS, which gives it back as a PWG name that does not
     * always have a known PPD keyword. */
    {
        NSString *ppd = [NSString stringWithContentsOfFile:
                            [NSString stringWithFormat:@PM_CUPS_CONFDIR "/ppd/%@.ppd", name]
                                                  encoding:NSISOLatin1StringEncoding
                                                     error:NULL];
        for (NSString *line in [ppd componentsSeparatedByString:@"\n"]) {
            if (![line hasPrefix:@"*DefaultPageSize:"]) continue;
            NSString *kw = [[line substringFromIndex:[@"*DefaultPageSize:" length]]
                stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([kw length]) return kw;
        }
    }

    /* ── Strategy 1: cupsGetDests2 d->options ─────────────────────────
     * cupsSaveDestOptions() writes
     * the media option directly to /etc/cups/printers.conf. cupsGetDests2
     * reads this back and exposes it in d->options["media"].
     * This is the authoritative source for paper size. */
    int num_dests = 0;
    cups_dest_t *dests = NULL;
    http_t *http = [self newConnection];
    if (http) {
        num_dests = cupsGetDests2(http, &dests);
        cups_dest_t *dest = cupsGetDest([name UTF8String], NULL, num_dests, dests);
        if (dest) {
            /* Check "media" option first, then "DefaultMedia" */
            const char *media = cupsGetOption("media",
                                              dest->num_options, dest->options);
            if (!media)
                media = cupsGetOption("DefaultMedia",
                                      dest->num_options, dest->options);
            if (media && strlen(media) > 0) {
                NSString *result = [NSString stringWithUTF8String:media];
                cupsFreeDests(num_dests, dests);
                httpClose(http);
                return [self _ppdKeywordForPWGKeyword:result];
            }
        }
        cupsFreeDests(num_dests, dests);
    }

    /* ── Strategy 2: IPP GET_PRINTER_ATTRIBUTES ───────────────────────
     * Fallback for printers where media is stored as an IPP attribute
     * rather than a printers.conf option. */
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    NSString *printerURI = [NSString stringWithFormat:
                            @"ipp://localhost/printers/%@", name];

    ipp_t *request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, cupsUser());

    static const char * const requested[] = {
        "media-default", "media-col-default", "media"
    };
    ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                  "requested-attributes",
                  (int)(sizeof(requested) / sizeof(requested[0])),
                  NULL, requested);

    ipp_t *response = cupsDoRequest(http, request, "/");
    httpClose(http);
    if (!response) {
        if (error) *error = [self cupsLastError];
        return nil;
    }

    NSString *result = nil;
    ipp_attribute_t *attr = ippFindAttribute(response, "media", IPP_TAG_ZERO);
    if (!attr)
        attr = ippFindAttribute(response, "media-default", IPP_TAG_ZERO);
    if (!attr)
        attr = ippFindAttribute(response, "media-col-default", IPP_TAG_ZERO);
    if (attr) {
        const char *val = ippGetString(attr, 0, NULL);
        if (val) result = [NSString stringWithUTF8String:val];
    }

    ippDelete(response);
    if ([result length])
        result = [self _ppdKeywordForPWGKeyword:result];
    return result;
}

- (NSArray *)getPaperSizesForPrinter:(NSString *)name
                               error:(NSError **)error
{
    /* ── Strategy 1: read PageSize choices from installed PPD ─────────
     * This is the same approach used by Apple (PMPrinterCopyPaperList)
     * and GNOME (system-config-printer ppdFindOption "PageSize").
     * The PPD is the most accurate source — it lists exactly what the
     * printer supports, with the correct display names and dimensions.
     * ─────────────────────────────────────────────────────────────── */
    /* Accept both a printer name ("m1") and an absolute PPD path ("/tmp/foo.ppd") */
    NSString *ppdPath = [name hasPrefix:@"/"]
        ? name
        : [NSString stringWithFormat:@PM_CUPS_CONFDIR "/ppd/%@.ppd", name];
    if ([[NSFileManager defaultManager] fileExistsAtPath:ppdPath]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        ppd_file_t *ppd = ppdOpenFile([ppdPath UTF8String]);
        if (ppd) {
            ppd_option_t *opt = ppdFindOption(ppd, "PageSize");
            if (opt && opt->num_choices > 0) {
                NSMutableArray *sizes = [NSMutableArray arrayWithCapacity:
                                         (NSUInteger)opt->num_choices];
                for (int i = 0; i < opt->num_choices; i++) {
                    ppd_choice_t *ch = &opt->choices[i];
                    NSString *keyword = [NSString stringWithUTF8String:ch->choice];
                    NSString *display = (strlen(ch->text) > 0)
                        ? [NSString stringWithUTF8String:ch->text]
                        : keyword;
                    ppd_size_t *sz = ppdPageSize(ppd, ch->choice);
                    double w = sz ? sz->width  : 0;
                    double h = sz ? sz->length : 0;
                    PMPaperSize *ps = [[PMPaperSize alloc]
                                       initWithKeyword:keyword
                                           displayName:display
                                             widthPts:w
                                            heightPts:h];
                    [sizes addObject:ps];
                }
                ppdClose(ppd);
                return [NSArray arrayWithArray:sizes];
            }
            ppdClose(ppd);
        }
#pragma clang diagnostic pop
    }

    /* ── Strategy 2: IPP media-supported attribute ────────────────────
     * Used when no PPD exists (raw queue, IPP Everywhere printer).
     * IMPORTANT: IPP returns PWG long keywords (iso_a4_210x297mm) but
     * CUPS set-paper-size only persists PPD short keywords (A4, Letter).
     * Always normalize PWG → PPD keyword before storing in PMPaperSize.
     * ─────────────────────────────────────────────────────────────── */
    http_t *http = [self newConnection];
    if (http) {
        NSString *printerURI = [NSString stringWithFormat:
                                @"ipp://localhost/printers/%@", name];
        ipp_t *req = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
        ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                     "printer-uri", NULL, [printerURI UTF8String]);
        ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                     "requesting-user-name", NULL, cupsUser());
        static const char * const reqAttrs[] = { "media-supported" };
        ippAddStrings(req, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                      "requested-attributes", 1, NULL, reqAttrs);

        ipp_t *resp = cupsDoRequest(http, req, "/");
        httpClose(http);
        if (resp) {
            ipp_attribute_t *attr = ippFindAttribute(resp,
                "media-supported", IPP_TAG_ZERO);
            if (attr && ippGetCount(attr) > 0) {
                NSMutableArray *sizes = [NSMutableArray array];
                for (int i = 0; i < (int)ippGetCount(attr); i++) {
                    const char *kw = ippGetString(attr, (unsigned)i, NULL);
                    if (!kw) continue;
                    NSString *pwgKeyword = [NSString stringWithUTF8String:kw];
                    /* Normalize: "iso_a4_210x297mm" → "A4", "na_letter_8.5x11in" → "Letter" */
                    NSString *keyword = [self _ppdKeywordForPWGKeyword:pwgKeyword];
                    PMPaperSize *builtin = [PMPaperSize builtinPaperSizeForKeyword:keyword];
                    NSString *display = builtin
                        ? builtin.displayName
                        : [self _displayNameForPWGKeyword:pwgKeyword];
                    PMPaperSize *ps = [[PMPaperSize alloc]
                                       initWithKeyword:keyword
                                           displayName:display
                                             widthPts:(builtin ? builtin.widthPts : 0)
                                            heightPts:(builtin ? builtin.heightPts : 0)];
                    [sizes addObject:ps];
                }
                if ([sizes count] > 0) {
                    ippDelete(resp);
                    return sizes;
                }
            }
            ippDelete(resp);
        }
    }

    /* ── Strategy 3: built-in fallback ───────────────────────────────
     * No PPD, no IPP data — return the 14 common sizes.
     * ─────────────────────────────────────────────────────────────── */
    return [PMPaperSize builtinPaperSizes];
}

/** Converts a PWG/IPP media keyword to a human-readable display name.
 *  e.g. "na-letter" → "US Letter", "iso-a4" → "A4" */
- (NSString *)_ppdKeywordForPWGKeyword:(NSString *)pwg
{
    if (![pwg length]) return pwg;
    static NSDictionary *sMap = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sMap = @{
            @"na_letter_8.5x11in"       : @"Letter",
            @"na_letter_215.9x279.4mm"  : @"Letter",
            @"na_legal_8.5x14in"        : @"Legal",
            @"iso_a4_210x297mm"         : @"A4",
            @"iso_a5_148x210mm"         : @"A5",
            @"iso_a3_297x420mm"         : @"A3",
            @"jis_b5_182x257mm"         : @"JIS_B5",
            @"iso_b5_176x250mm"         : @"B5",
            @"na_number-10_4.125x9.5in" : @"NA_Number-10_4.125x9.5in",
            @"iso_dl_110x220mm"         : @"ISO_DL_110x220mm",
            @"na_tabloid_11x17in"       : @"Tabloid",
            @"na_arch-b_12x18in"        : @"ArchB",
            @"roc_16k_195x270mm"        : @"ROC16K_195x270mm",
            @"jis_chou3_120x235mm"      : @"JIS_Chou3_120x235mm",
            @"na_super-b_13x19in"       : @"SuperB",
        };
    });
    NSString *lower = [pwg lowercaseString];
    for (NSString *key in sMap)
        if ([[key lowercaseString] isEqualToString:lower]) return sMap[key];
    /* No mapping — return unchanged (PPD keywords already short) */
    return pwg;
}

- (NSString *)_displayNameForPWGKeyword:(NSString *)kw
{
    /* Strip common PWG prefixes */
    NSString *s = [kw lowercaseString];
    if ([s hasPrefix:@"na_"])   s = [s substringFromIndex:3];
    if ([s hasPrefix:@"iso_"])  s = [s substringFromIndex:4];
    if ([s hasPrefix:@"jis_"])  s = [s substringFromIndex:4];
    if ([s hasPrefix:@"roc_"])  s = [s substringFromIndex:4];
    if ([s hasPrefix:@"oe_"])   s = [s substringFromIndex:3];

    /* Remove trailing dimension "_WxHmm" or "_W.WxH.Hin" */
    NSRange under = [s rangeOfString:@"_" options:NSBackwardsSearch];
    if (under.location != NSNotFound) {
        NSString *suffix = [s substringFromIndex:NSMaxRange(under)];
        if ([suffix rangeOfString:@"mm"].location != NSNotFound ||
            [suffix rangeOfString:@"in"].location != NSNotFound)
            s = [s substringToIndex:under.location];
    }

    /* Capitalize words */
    NSArray *words = [s componentsSeparatedByString:@"-"];
    NSMutableArray *cap = [NSMutableArray arrayWithCapacity:[words count]];
    for (NSString *w in words)
        [cap addObject:([w length] > 0)
            ? [NSString stringWithFormat:@"%@%@",
               [[w substringToIndex:1] uppercaseString],
               [w substringFromIndex:1]]
            : w];
    return [cap componentsJoinedByString:@" "];
}

- (NSSize)sizeOfPaper:(NSString *)keyword
{
    pwg_media_t *media = pwgMediaForPPD([keyword UTF8String]);
    if (!media) return NSZeroSize;
    /* CUPS has them in hundredths of a millimetre. */
    return NSMakeSize(round(media->width  * 72.0 / 2540.0),
                      round(media->length * 72.0 / 2540.0));
}

- (BOOL)printFile:(NSString *)filePath
        toprinter:(NSString *)printerName
            title:(NSString *)title
            error:(NSError **)error
{
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    int jobID = cupsPrintFile2(http,
                               [printerName UTF8String],
                               [filePath UTF8String],
                               title ? [title UTF8String] : "Test Page",
                               0, NULL);
    httpClose(http);
    if (jobID <= 0) {
        if (error) {
            *error = [self cupsLastError];
            /* cupsd only knows how to convert files with the filters of a
             * separate package, and its own message does not say so. */
            if (cupsLastError() == IPP_STATUS_ERROR_DOCUMENT_FORMAT_NOT_SUPPORTED)
                *error = [self errorWithCode:[*error code]
                                 description:[[*error localizedDescription]
                    stringByAppendingFormat:@"\n%@", NSLocalizedString(
                        @"CUPS cannot convert this kind of file. "
                        @"Install the package cups-filters.",
                        @"Missing CUPS filters")]];
        }
        return NO;
    }
    return YES;
}

/* Cancel, hold or release: all of them only take the job. */
- (BOOL)_sendOperation:(ipp_op_t)op forJobID:(NSInteger)jobID error:(NSError **)error
{
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *jobURI = [NSString stringWithFormat:@"ipp://localhost/jobs/%ld",
                        (long)jobID];
    ipp_t *request = ippNewRequest(op);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "job-uri", NULL, [jobURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);

    ippDelete(cupsDoRequest(http, request, "/jobs/"));
    httpClose(http);

    /* Also when there is no reply at all. */
    if (cupsLastError() > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)cancelJobWithID:(NSInteger)jobID error:(NSError **)error
{
    return [self _sendOperation:IPP_OP_CANCEL_JOB forJobID:jobID error:error];
}

- (BOOL)setJobID:(NSInteger)jobID held:(BOOL)held error:(NSError **)error
{
    return [self _sendOperation:held ? IPP_OP_HOLD_JOB : IPP_OP_RELEASE_JOB
                       forJobID:jobID error:error];
}


@end
