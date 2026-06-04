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
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"
#import "../Models/PMPaperSize.h"

/* Pull in the full libcups API. */
#include <cups/cups.h>
#include <cups/ppd.h>

/*
 * ERROR 1 FIX: PMCUPSClientErrorDomain ya está declarado como 'extern' en
 * PMErrorDomain.h y definido en PMErrorDomain.m.  No re-declarar aquí.
 * La declaración 'static' en una TU conflicta con 'extern' en el header.
 */

/* ── Internal constants ───────────────────────────────────────────── */

/** Minimum CUPS IPP status considered "success". */
#define PM_IPP_OK IPP_STATUS_OK_EVENTS_COMPLETE

/* Batch size for progressive model delivery to the UI. */
#define PM_MODELS_BATCH_SIZE 25

/*
 * ERRORS 2 & 3 FIX: cupsGetDevices() and cupsGetPPDs2() were removed in
 * CUPS 2.x.  We replace them with raw IPP requests using the still-supported
 * ippNewRequest() / cupsDoRequest() API, which is stable across all CUPS 2.x
 * versions.
 *
 * Opcodes:
 *   IPP_OP_CUPS_GET_DEVICES  (0x400b) — enumerate backend devices
 *   IPP_OP_CUPS_GET_PPDS     (0x400f) — enumerate PPD drivers
 */


/* ── PMCUPSClient ────────────────────────────────────────────────── */

@interface PMCUPSClient ()
- (NSString *)_ppdKeywordForPWGKeyword:(NSString *)pwg;
- (NSString *)_displayNameForPWGKeyword:(NSString *)kw;
@end

@implementation PMCUPSClient
{
    /* Persistent connection — protected by _connectionLock. */
    http_t           *_http;
    NSLock           *_connectionLock;
    NSDate           *_httpTimestamp;   /* when _http was last (re)opened */

    /* Model cache. */
    NSArray          *_cachedModels;
    NSDate           *_cacheTimestamp;
    NSLock           *_cacheLock;

    /* Serial queues prevent concurrent cupsd round-trips. */
    dispatch_queue_t  _modelLoadQueue;
    dispatch_queue_t  _deviceLoadQueue;
}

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

- (instancetype)init
{
    self = [super init];
    if (self) {
        _http            = NULL;
        _httpTimestamp   = nil;
        _connectionLock  = [[NSLock alloc] init];
        _cacheLock       = [[NSLock alloc] init];
        _modelLoadQueue  = dispatch_queue_create(
                               "com.printmanager.cupsclient.models",
                               DISPATCH_QUEUE_SERIAL);
        _deviceLoadQueue = dispatch_queue_create(
                               "com.printmanager.cupsclient.devices",
                               DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

/* ── Private helpers ─────────────────────────────────────────────── */

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    NSDictionary *info = [NSDictionary dictionaryWithObject:
        (description ? description : @"CUPS error")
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

- (NSString *)printerURIForName:(NSString *)name
{
    return [NSString stringWithFormat:@"ipp://localhost/printers/%@", name];
}

/* ── Connection ──────────────────────────────────────────────────── */

/*
 * http_t is NOT thread-safe in libcups 2.x — concurrent reads/writes on the
 * same socket from different threads cause SIGSEGV in httpGets/httpWrite.
 *
 * Design change: instead of one shared persistent http_t, each operation
 * that runs on a background thread opens its own connection and closes it
 * when done.  The main-thread path (getPrintersWithError: called from the
 * main thread) still uses the cached _http for speed.
 *
 * Rule: if you are on the main thread, call -connection (cached).
 *       if you are on a background thread, call -newConnection (per-call).
 */

/** Returns a NEW http_t connection.  Caller is responsible for httpClose().
 *  Use this from background threads to avoid sharing the cached connection. */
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

/** Returns the shared cached connection — main thread only.
 *  Reconnects automatically if the socket is dead or older than
 *  PM_HTTP_CONNECTION_TTL_SECONDS (default 60 s), which handles the case
 *  where cupsd restarts and the old socket silently enters CLOSE_WAIT. */
- (http_t *)connection
{
    [_connectionLock lock];

#ifndef PM_HTTP_CONNECTION_TTL_SECONDS
#define PM_HTTP_CONNECTION_TTL_SECONDS 60
#endif

    /* Close and reconnect if: socket is invalid, errored, or TTL expired. */
    if (_http) {
        BOOL socketBad = (httpGetFd(_http) < 0 ||
                          httpGetStatus(_http) == HTTP_STATUS_ERROR);
        BOOL ttlExpired = (_httpTimestamp &&
                           -[_httpTimestamp timeIntervalSinceNow] >
                               PM_HTTP_CONNECTION_TTL_SECONDS);
        if (socketBad || ttlExpired) {
            httpClose(_http);
            _http = NULL;
#if !__has_feature(objc_arc)
            [_httpTimestamp release];
#endif
            _httpTimestamp = nil;
        }
    }

    if (!_http) {
        _http = httpConnect2(cupsServer(),
                             ippPort(),
                             NULL,
                             AF_UNSPEC,
                             HTTP_ENCRYPTION_IF_REQUESTED,
                             1,
                             30000,
                             NULL);
        if (_http) {
#if __has_feature(objc_arc)
            _httpTimestamp = [NSDate date];
#else
            _httpTimestamp = [[NSDate date] retain];
#endif
        } else {
            NSLog(@"[PMCUPSClient] Cannot connect to cupsd: %s",
                  cupsLastErrorString());
        }
    }

    [_connectionLock unlock];
    return _http;
}

- (void)resetConnection
{
    [_connectionLock lock];
    if (_http) {
        httpClose(_http);
        _http = NULL;
    }
#if !__has_feature(objc_arc)
    [_httpTimestamp release];
#endif
    _httpTimestamp = nil;
    [_connectionLock unlock];
}

/* ── Printers ────────────────────────────────────────────────────── */

- (nullable NSArray<PMPrinter *> *)getPrintersWithError:(NSError **)error
{
    /* Use a per-call connection — this method is called from background
     * threads (e.g. the Create-printer polling loop). */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    cups_dest_t *dests    = NULL;
    int          numDests = cupsGetDests2(http, &dests);
    httpClose(http);

    if (numDests < 0) {
        if (error) *error = [self cupsLastError];
        return nil;
    }
    if (numDests == 0) return [NSArray array];

    NSMutableArray *printers = [NSMutableArray arrayWithCapacity:(NSUInteger)numDests];

    for (int i = 0; i < numDests; i++) {
        cups_dest_t *d = &dests[i];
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

/* ── Print jobs ──────────────────────────────────────────────────── */

- (nullable NSArray<PMPrintJob *> *)getJobsForPrinter:(nullable NSString *)printerName
                                                error:(NSError **)error
{
    /* Per-call connection — called from background queue in PMQueueController. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return nil;
    }

    cups_job_t *jobs    = NULL;
    const char *dest    = printerName ? [printerName UTF8String] : NULL;
    int         numJobs = cupsGetJobs2(http, &jobs, dest,
                                       0, CUPS_WHICHJOBS_ACTIVE);

    if (numJobs < 0) {
        if (error) *error = [self cupsLastError];
        return nil;
    }

    NSMutableArray *result = [NSMutableArray arrayWithCapacity:(NSUInteger)numJobs];

    for (int i = 0; i < numJobs; i++) {
        cups_job_t *j   = &jobs[i];
        PMPrintJob *job = [[PMPrintJob alloc] init];

        [job setJobID:[NSString stringWithFormat:@"%d", j->id]];
        [job setPrinterName:j->dest
            ? [NSString stringWithUTF8String:j->dest]
            : (printerName ? printerName : @"")];
        [job setOwner:j->user  ? [NSString stringWithUTF8String:j->user]  : @""];
        [job setTitle:j->title ? [NSString stringWithUTF8String:j->title] : @""];
        [job setSizeBytes:j->size];

        NSString *statusStr;
        switch (j->state) {
            case IPP_JSTATE_PENDING:    statusStr = @"pending";    break;
            case IPP_JSTATE_HELD:       statusStr = @"held";       break;
            case IPP_JSTATE_PROCESSING: statusStr = @"processing"; break;
            case IPP_JSTATE_STOPPED:    statusStr = @"stopped";    break;
            case IPP_JSTATE_CANCELED:   statusStr = @"canceled";   break;
            case IPP_JSTATE_ABORTED:    statusStr = @"aborted";    break;
            case IPP_JSTATE_COMPLETED:  statusStr = @"completed";  break;
            default:                    statusStr = @"unknown";    break;
        }
        [job setStatus:statusStr];
        [job setApplicationName:@"CUPS"];
        [job setFeed:@"Default"];

        if (j->completed_time > 0) {
            static NSDateFormatter *sJobFmt = nil;
            static dispatch_once_t sJobFmtOnce;
            dispatch_once(&sJobFmtOnce, ^{
                sJobFmt = [[NSDateFormatter alloc] init];
                [sJobFmt setDateStyle:NSDateFormatterShortStyle];
                [sJobFmt setTimeStyle:NSDateFormatterShortStyle];
            });
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:
                            (NSTimeInterval)j->completed_time];
            [job setSubmittedAt:[sJobFmt stringFromDate:date]];
        }

        [result addObject:job];
    }

    cupsFreeJobs(numJobs, jobs);
    httpClose(http);
    return result;
}

/* ── Devices (IPP_OP_CUPS_GET_DEVICES — CUPS 2.x replacement) ────── */
/*
 * ERROR 2 FIX: cupsGetDevices() was removed in CUPS 2.x.
 * We send IPP_OP_CUPS_GET_DEVICES (0x400b) directly and iterate
 * the response attributes.  This is exactly what the old function did
 * internally — we just do it explicitly now.
 */

- (void)loadDevicesWithCompletion:(PMDevicesCompletionBlock)completion
{
    NSParameterAssert(completion);

    dispatch_async(_deviceLoadQueue, ^{
        /* Own connection — background thread, not safe to share _http */
        http_t *http = [self newConnection];
        NSMutableArray *devices = [NSMutableArray array];
        NSError *loadError      = nil;

        if (!http) {
            loadError = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                description:@"Cannot connect to CUPS daemon."];
        } else {
            ipp_t *request = ippNewRequest(IPP_OP_CUPS_GET_DEVICES);

            /* requested-limit: max number of devices to return.
             * timeout: max seconds to wait for backends.
             * Both required by CUPS 2.x to avoid "Invalid argument". */
            ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER,
                          "requested-limit", 0);   /* 0 = no limit */
            ippAddInteger(request, IPP_TAG_OPERATION, IPP_TAG_INTEGER,
                          "timeout", 30);

            static const char * const requested[] = {
                "device-class",
                "device-id",
                "device-info",
                "device-make-and-model",
                "device-uri",
                "device-location"
            };
            ippAddStrings(request,
                          IPP_TAG_OPERATION,
                          IPP_TAG_KEYWORD,
                          "requested-attributes",
                          (int)(sizeof(requested) / sizeof(requested[0])),
                          NULL,
                          requested);

            ipp_t *response = cupsDoRequest(http, request, "/");

            if (!response) {
                loadError = [self cupsLastError];
            } else {
                ipp_status_t status = ippGetStatusCode(response);
                if (status > PM_IPP_OK) {
                    loadError = [self cupsLastError];
                } else {
                    ipp_attribute_t *attr = ippFirstAttribute(response);
                    NSString *curClass = nil;
                    NSString *curURI   = nil;

                    while (attr) {
                        const char *attrName = ippGetName(attr);

                        /* In CUPS IPP responses, a group separator is an
                         * attribute with a NULL name — it marks the boundary
                         * between two device entries.  We check attrName
                         * directly (it is a C string, not an ObjC object). */
                        if (!attrName) {
                            /* Flush the accumulated device entry. */
                            if ([curURI length] > 0) {
                                PMDevice *dev = [[PMDevice alloc] init];
                                [dev setClassName:(curClass ? curClass : @"")];
                                [dev setUri:curURI];
                                [dev setInfo:[NSString stringWithFormat:@"%@ %@",
                                              curClass ? curClass : @"", curURI]];
                                [devices addObject:dev];
                            }
                            curClass = nil;
                            curURI   = nil;
                            attr = ippNextAttribute(response);
                            continue;
                        }

                        const char *val = ippGetString(attr, 0, NULL);
                        if (val) {
                            if (strcmp(attrName, "device-class") == 0)
                                curClass = [NSString stringWithUTF8String:val];
                            else if (strcmp(attrName, "device-uri") == 0)
                                curURI = [NSString stringWithUTF8String:val];
                        }

                        attr = ippNextAttribute(response);
                    }

                    /* Flush last entry — response may not end with separator. */
                    if ([curURI length] > 0) {
                        PMDevice *dev = [[PMDevice alloc] init];
                        [dev setClassName:(curClass ? curClass : @"")];
                        [dev setUri:curURI];
                        [dev setInfo:[NSString stringWithFormat:@"%@ %@",
                                      curClass ? curClass : @"", curURI]];
                        [devices addObject:dev];
                    }
                }
                ippDelete(response);
            }
        }

        /* Per-call connection — close when done */
        if (http) httpClose(http);

        /* Always deliver on main thread — completion may touch UI. */
        NSArray *snapshot = [NSArray arrayWithArray:devices];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(snapshot, loadError);
        });
    });
}

/* ── Driver / PPD models (IPP_OP_CUPS_GET_PPDS — CUPS 2.x) ─────────
 *
 * ERROR 3 FIX: cupsGetPPDs2() was removed in CUPS 2.x.
 * We send IPP_OP_CUPS_GET_PPDS (0x400f) directly and iterate the
 * response attributes.  Each PPD entry has ppd-name and
 * ppd-make-and-model.  We build the same "key description" string
 * that lpinfo -m produces so PMPrinterFormController needs no changes.
 */

- (BOOL)_cacheIsValid
{
    /* Must be called with _cacheLock held. */
    if (!_cachedModels || !_cacheTimestamp) return NO;
    NSTimeInterval age = -[_cacheTimestamp timeIntervalSinceNow];
    return (age < PM_MODELS_CACHE_TTL_SECONDS);
}

- (void)invalidateModelsCache
{
    [_cacheLock lock];
    _cachedModels   = nil;
    _cacheTimestamp = nil;
    [_cacheLock unlock];
}

/* Synchronous PPD list fetch — safe to call from any background thread.
 * Does NOT use loadModelsProgressively: (which delivers on the main thread
 * and would deadlock if called with a semaphore from a background queue).
 * Instead it issues IPP_OP_CUPS_GET_PPDS directly using a per-call connection. */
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

#ifdef DEBUG
    NSLog(@"[PMCUPSClient] getPPDListWithError: %lu PPDs",
          (unsigned long)[result count]);
#endif
    return [result count] > 0 ? result : nil;
}

- (void)prefetchModelsIfNeeded
{
    [_cacheLock lock];
    BOOL valid = [self _cacheIsValid];
    [_cacheLock unlock];
    if (valid) return;

    [self loadModelsProgressively:nil
                       completion:^(NSArray *m, NSError *e, BOOL fc){
        (void)m; (void)e; (void)fc;
    }];
}

- (void)loadModelsProgressively:(nullable PMModelsProgressBlock)progress
                     completion:(PMModelsCompletionBlock)completion
{
    NSParameterAssert(completion);

    /* Fast path: serve from cache on main thread. */
    [_cacheLock lock];
    BOOL    valid  = [self _cacheIsValid];
    NSArray *cached = valid ? [NSArray arrayWithArray:_cachedModels] : nil;
    [_cacheLock unlock];

    if (valid && cached) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(cached, nil, YES);
        });
        return;
    }

    dispatch_async(_modelLoadQueue, ^{

        /* Re-check inside serial queue. */
        [self->_cacheLock lock];
        BOOL stillNeeded = ![self _cacheIsValid];
        NSArray *earlyHit = stillNeeded ? nil : [NSArray arrayWithArray:self->_cachedModels];
        [self->_cacheLock unlock];

        if (!stillNeeded) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(earlyHit, nil, YES);
            });
            return;
        }

        /* ── IPP request: CUPS-Get-PPDs ── */
        /* Own connection — background serial queue, not safe to share _http */
        http_t *http       = [self newConnection];
        NSError *loadError = nil;
        NSMutableArray *accumulator = [NSMutableArray array];
        NSMutableArray *batch       = [NSMutableArray array];

        if (!http) {
            loadError = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                description:@"Cannot connect to CUPS daemon."];
        } else {
            ipp_t *request = ippNewRequest(IPP_OP_CUPS_GET_PPDS);

            static const char * const requested[] = {
                "ppd-name",
                "ppd-make-and-model",
                "ppd-make",
                "ppd-natural-language"
            };
            ippAddStrings(request,
                          IPP_TAG_OPERATION,
                          IPP_TAG_KEYWORD,
                          "requested-attributes",
                          (int)(sizeof(requested) / sizeof(requested[0])),
                          NULL,
                          requested);

            ipp_t *response = cupsDoRequest(http, request, "/");

            if (!response) {
                loadError = [self cupsLastError];
            } else {
                ipp_status_t status = ippGetStatusCode(response);
                if (status > PM_IPP_OK) {
                    loadError = [self cupsLastError];
                } else {
                    ipp_attribute_t *attr = ippFirstAttribute(response);
                    NSString *curName     = nil;
                    NSString *curModel    = nil;
                    NSString *curMake     = nil;

                    while (attr) {
                        const char *attrName = ippGetName(attr);

                        /* NULL name = group separator → flush current PPD entry. */
                        if (!attrName) {
                            if ([curName length] > 0) {
                                /* Tab-separated: "ppd-name\tppd-make\tppd-make-and-model"
                                 * Tab never appears in PPD names or model strings.
                                 * field[0]=ppd-name  field[1]=ppd-make  field[2]=ppd-make-and-model */
                                NSString *entry = [NSString stringWithFormat:@"%@\t%@\t%@",
                                                   curName,
                                                   curMake  ? curMake  : @"Generic",
                                                   curModel ? curModel : @""];
                                [accumulator addObject:entry];
                                [batch       addObject:entry];

                                if (progress && [batch count] >= PM_MODELS_BATCH_SIZE) {
                                    NSArray *snap  = [NSArray arrayWithArray:batch];
                                    NSUInteger tot = [accumulator count];
                                    PMModelsProgressBlock blk = progress;
                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        blk(snap, tot);
                                    });
                                    [batch removeAllObjects];
                                }
                                curName  = nil;
                                curModel = nil;
                                curMake  = nil;
                            }
                            attr = ippNextAttribute(response);
                            continue;
                        }

                        const char *val = ippGetString(attr, 0, NULL);
                        if (!val) { attr = ippNextAttribute(response); continue; }

                        if (strcmp(attrName, "ppd-name") == 0) {
                            curName  = [NSString stringWithUTF8String:val];
                        } else if (strcmp(attrName, "ppd-make-and-model") == 0) {
                            curModel = [NSString stringWithUTF8String:val];
                        } else if (strcmp(attrName, "ppd-make") == 0) {
                            curMake  = [NSString stringWithUTF8String:val];
                        }

                        attr = ippNextAttribute(response);
                    }

                    /* Flush last entry — response may not end with separator. */
                    if ([curName length] > 0) {
                        NSString *entry = [NSString stringWithFormat:@"%@\t%@\t%@",
                                           curName,
                                           curMake  ? curMake  : @"Generic",
                                           curModel ? curModel : @""];
                        [accumulator addObject:entry];
                        [batch       addObject:entry];
                    }

                    /* Fire any remaining partial batch. */
                    if (progress && [batch count] > 0) {
                        NSArray *snap  = [NSArray arrayWithArray:batch];
                        NSUInteger tot = [accumulator count];
                        PMModelsProgressBlock blk = progress;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            blk(snap, tot);
                        });
                    }
                }
                ippDelete(response);
            }
        }

        /* Per-call connection — close when done */
        if (http) { httpClose(http); http = NULL; }

        NSArray *result = nil;
        if (!loadError) {
            result = [accumulator sortedArrayUsingSelector:
                      @selector(localizedCaseInsensitiveCompare:)];

            [self->_cacheLock lock];
            self->_cachedModels   = result;
            self->_cacheTimestamp = [NSDate date];
            [self->_cacheLock unlock];
        }

        NSArray *deliverable = result ? [NSArray arrayWithArray:result] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(deliverable, loadError, NO);
        });
    });
}
/* ── IPP write helpers ───────────────────────────────────────────── */

- (BOOL)_sendSimpleIPPRequest:(ipp_op_t)op
                  printerName:(NSString *)name
                        error:(NSError **)error
{
    /* Use a per-call connection — this method is called from background
     * dispatch queues (applyModify/applyCreate GCD blocks) and http_t is
     * NOT thread-safe.  newConnection opens a fresh socket; caller owns it
     * and we close it before returning. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *printerURI = [self printerURIForName:name];
    ipp_t *request = ippNewRequest(op);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);

    ipp_t *response      = cupsDoRequest(http, request, "/admin/");
    ipp_status_t status  = ippGetStatusCode(response);
    ippDelete(response);
    httpClose(http);

    if (status > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)addModifyPrinterWithName:(NSString *)name
                       deviceURI:(nullable NSString *)deviceURI
                           model:(nullable NSString *)model
                        location:(nullable NSString *)location
                     description:(nullable NSString *)description
                           error:(NSError **)error
{
    /* Per-call connection — called from background queue in applyModify/applyCreate. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *printerURI = [self printerURIForName:name];
    ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);

    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);

    NSString *trimURI = [deviceURI stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimURI length] > 0)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_URI,
                     "device-uri", NULL, [trimURI UTF8String]);

    NSString *trimModel = [model stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimModel length] > 0)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_NAME,
                     "ppd-name", NULL, [trimModel UTF8String]);

    NSString *trimLoc = [location stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimLoc length] > 0)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                     "printer-location", NULL, [trimLoc UTF8String]);

    NSString *trimDesc = [description stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimDesc length] > 0)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                     "printer-info", NULL, [trimDesc UTF8String]);

    ipp_t *response     = cupsDoRequest(http, request, "/admin/");
    ipp_status_t status = ippGetStatusCode(response);
    ippDelete(response);
    httpClose(http);

    if (status > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError **)error
{
    return [self _sendSimpleIPPRequest:IPP_OP_CUPS_DELETE_PRINTER
                           printerName:name error:error];
}

- (BOOL)setPrinterName:(NSString *)name paused:(BOOL)paused error:(NSError **)error
{
    ipp_op_t op = paused ? IPP_OP_PAUSE_PRINTER : IPP_OP_RESUME_PRINTER;
    return [self _sendSimpleIPPRequest:op printerName:name error:error];
}

- (BOOL)setPrinterName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError **)error
{
    ipp_op_t op = accepting ? IPP_OP_CUPS_ACCEPT_JOBS : IPP_OP_CUPS_REJECT_JOBS;
    return [self _sendSimpleIPPRequest:op printerName:name error:error];
}

/** Returns paper sizes by reading the PPD from the CUPS driver catalog.
 *  Used in Create mode before the printer exists.
 *  driverKey: e.g. "drv:///sample.drv/laserjet.ppd" */
/** Finds an already-installed printer that uses the same driver key and
 *  returns its paper sizes from the installed PPD.
 *  Used as fallback in Create mode when CUPS_GET_PPD fails. */
- (NSArray *)getPaperSizesForInstalledDriverKey:(NSString *)driverKey
{
    if (![driverKey length]) return @[];

    /* List all PPD files in /etc/cups/ppd/ and find one whose NickName
     * or PCFileName matches the driver key base name */
    NSString *baseName = [[[driverKey lastPathComponent]
                           stringByDeletingPathExtension] lowercaseString];
    NSString *ppdDir   = @"/etc/cups/ppd";
    NSArray  *ppds     = [[NSFileManager defaultManager]
                          contentsOfDirectoryAtPath:ppdDir error:nil];

    for (NSString *file in ppds) {
        if (![[file pathExtension] isEqualToString:@"ppd"]) continue;
        NSString *path = [ppdDir stringByAppendingPathComponent:file];

        /* Quick check: does the filename hint match? */
        NSString *fileLow = [[file stringByDeletingPathExtension] lowercaseString];
        if ([fileLow rangeOfString:baseName].location == NSNotFound) {
            /* Slower check: peek inside the PPD for PCFileName */
            NSString *content = [NSString stringWithContentsOfFile:path
                                 encoding:NSUTF8StringEncoding error:nil];
            if (![content containsString:baseName]) continue;
        }

        NSArray *sizes = [self getPaperSizesForPrinter:path error:nil];
        if ([sizes count] > 0) {
#ifdef DEBUG
            NSLog(@"[PMCUPSClient] getPaperSizesForInstalledDriverKey: "
                  @"found matching PPD %@ for driver %@", file, driverKey);
#endif
            return sizes;
        }
    }
    return @[];
}

- (NSArray *)getPaperSizesForDriverKey:(NSString *)driverKey
{
    if (![driverKey length]) return @[];

    /* Extract base PPD filename: "drv:///sample.drv/laserjet.ppd" → "laserjet" */
    NSString *ppdBase = [[driverKey lastPathComponent] stringByDeletingPathExtension];

    /* ── Strategy 1: find an already-installed printer using this driver ──
     * This is the most reliable source — same PPD that Modify reads.
     * Scan /etc/cups/ppd/ for a file whose PCFileName matches ppdBase. */
    NSString *ppdDir = @"/etc/cups/ppd";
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
#ifdef DEBUG
                NSLog(@"[PMCUPSClient] getPaperSizesForDriverKey: "
                      @"reused installed PPD %@ for %@", file, ppdBase);
#endif
                return sizes;
            }
        }
    }

    /* ── Strategy 2: IPP CUPS_GET_PPD → temp file → ppdOpenFile ──────── */
    {
        /* Per-call connection — this method may run on a background thread
         * (modifyModelPopupChanged: dispatches asynchronously). */
        http_t *http2 = [self newConnection];
        if (http2) {
            ipp_t *req = ippNewRequest(IPP_OP_CUPS_GET_PPD);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "ppd-name", NULL, [driverKey UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, cupsUser());

            char tmpFile[] = "/tmp/pm_ppd_XXXXXX";
            int fd = mkstemp(tmpFile);
            if (fd >= 0) {
                /* cupsDoIORequest takes ownership of req and closes fd
                 * internally — do NOT call close(fd) after this. */
                ipp_t *resp = cupsDoIORequest(http2, req, "/", -1, fd);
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
#ifdef DEBUG
                    NSLog(@"[PMCUPSClient] getPaperSizesForDriverKey: "
                          @"got %lu sizes via CUPS_GET_PPD for %@",
                          (unsigned long)[sizes count], ppdBase);
#endif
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
#ifdef DEBUG
    NSLog(@"[PMCUPSClient] getPaperSizesForDriverKey: no PPD found for %@",
          ppdBase);
#endif
    return @[];
}

- (nullable NSString *)getDefaultPaperSizeForPrinter:(NSString *)name
                                               error:(NSError **)error
{
    /* ── Strategy 0: /etc/cups/lpoptions ─────────────────────────────────────
     * The helper writes media= to /etc/cups/lpoptions atomically and sets
     * permissions 0644 (fchmod before rename) so the app process, which
     * runs as a normal user, can read the file.
     * This file is the authoritative source: cupsGetDests2 (Strategy 1)
     * reads from cupsd in-memory state which may lag several seconds.
     * Format: "Dest printerName media=A4 ...other-options..." */
    {
        NSError *lpErr = nil;
        NSString *lpopts = [NSString stringWithContentsOfFile:@"/etc/cups/lpoptions"
                                                     encoding:NSUTF8StringEncoding
                                                        error:&lpErr];
#ifdef DEBUG
        if (!lpopts)
            NSLog(@"[PMCUPSClient] Strategy 0: cannot read lpoptions: %@",
                  [lpErr localizedDescription]);
#endif
        if ([lpopts length] > 0) {
            NSString *destPrefix = [NSString stringWithFormat:@"Dest %@", name];
            for (NSString *line in [lpopts componentsSeparatedByString:@"\n"]) {
                NSString *t = [line stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (![t hasPrefix:destPrefix]) continue;
                for (NSString *token in [t componentsSeparatedByString:@" "]) {
                    if (![token hasPrefix:@"media="]) continue;
                    NSString *kw = [[token substringFromIndex:6]
                        stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if ([kw length] > 0) {
                        kw = [self _ppdKeywordForPWGKeyword:kw];
#ifdef DEBUG
                        NSLog(@"[PMCUPSClient] getDefaultPaperSize: %@ → %@ (from lpoptions)",
                              name, kw);
#endif
                        return kw;
                    }
                }
            }
        }
    }

    /* ── Strategy 1: cupsGetDests2 d->options ─────────────────────────
     * The helper's set-paper-size uses cupsSaveDestOptions which writes
     * the media option directly to /etc/cups/printers.conf. cupsGetDests2
     * reads this back and exposes it in d->options["media"].
     * This is the authoritative source for paper size. */
    int num_dests = 0;
    cups_dest_t *dests = NULL;
    http_t *http = [self connection];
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
                result = [self _ppdKeywordForPWGKeyword:result];
#ifdef DEBUG
                NSLog(@"[PMCUPSClient] getDefaultPaperSize: %@ → %@ (from cupsGetDests2)",
                      name, result);
#endif
                return result;
            }
        }
        cupsFreeDests(num_dests, dests);
    }

    /* ── Strategy 2: IPP GET_PRINTER_ATTRIBUTES ───────────────────────
     * Fallback for printers where media is stored as an IPP attribute
     * rather than a printers.conf option.
     * Re-acquire connection here in case the cached one expired between
     * Strategy 1 and Strategy 2 (the previous guard `if (!http)` was
     * unreachable — http was obtained at the top of this method). */
    http_t *http2 = [self connection];
    if (!http2) {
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

    ipp_t *response = cupsDoRequest(http2, request, "/");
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
        : [NSString stringWithFormat:@"/etc/cups/ppd/%@.ppd", name];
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
#ifdef DEBUG
                NSLog(@"[PMCUPSClient] getPaperSizes: %@ → %lu sizes from PPD",
                      name, (unsigned long)[sizes count]);
#endif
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
    http_t *http = [self connection];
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
                ippDelete(resp);
                if ([sizes count] > 0) {
#ifdef DEBUG
                    NSLog(@"[PMCUPSClient] getPaperSizes: %@ → %lu sizes from IPP",
                          name, (unsigned long)[sizes count]);
#endif
                    return [NSArray arrayWithArray:sizes];
                }
            }
            ippDelete(resp);
        }
    }

    /* ── Strategy 3: built-in fallback ───────────────────────────────
     * No PPD, no IPP data — return the 14 common sizes.
     * ─────────────────────────────────────────────────────────────── */
#ifdef DEBUG
    NSLog(@"[PMCUPSClient] getPaperSizes: %@ → using builtin fallback", name);
#endif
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

- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError **)error
{
    return [self _sendSimpleIPPRequest:IPP_OP_CUPS_SET_DEFAULT
                           printerName:name error:error];
}

- (BOOL)setPrinterName:(NSString *)name shared:(BOOL)shared error:(NSError **)error
{
    /* Per-call connection — called from background queue. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *printerURI = [self printerURIForName:name];
    ipp_t *request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);

    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);
    ippAddBoolean(request, IPP_TAG_PRINTER,
                  "printer-is-shared", shared ? 1 : 0);

    ipp_t *response     = cupsDoRequest(http, request, "/admin/");
    ipp_status_t status = ippGetStatusCode(response);
    ippDelete(response);
    httpClose(http);

    if (status > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)printFile:(NSString *)filePath
        toprinter:(NSString *)printerName
            title:(NSString *)title
            error:(NSError **)error
{
    /* Per-call connection — may be called from background. */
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
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)cancelJobWithID:(NSInteger)jobID error:(NSError **)error
{
    /* Per-call connection — may be called from background. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *jobURI = [NSString stringWithFormat:@"ipp://localhost/jobs/%ld",
                        (long)jobID];
    ipp_t *request = ippNewRequest(IPP_OP_CANCEL_JOB);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "job-uri", NULL, [jobURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);

    ipp_t *response     = cupsDoRequest(http, request, "/jobs/");
    ipp_status_t status = ippGetStatusCode(response);
    ippDelete(response);
    httpClose(http);

    if (status > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

- (BOOL)setJobID:(NSInteger)jobID held:(BOOL)held error:(NSError **)error
{
    /* Per-call connection — may be called from background. */
    http_t *http = [self newConnection];
    if (!http) {
        if (error) *error = [self errorWithCode:HTTP_STATUS_SERVICE_UNAVAILABLE
                                    description:@"Cannot connect to CUPS daemon."];
        return NO;
    }

    NSString *jobURI = [NSString stringWithFormat:@"ipp://localhost/jobs/%ld",
                        (long)jobID];
    ipp_op_t op = held ? IPP_OP_HOLD_JOB : IPP_OP_RELEASE_JOB;
    ipp_t *request = ippNewRequest(op);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "job-uri", NULL, [jobURI UTF8String]);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, [NSUserName() UTF8String]);

    ipp_t *response     = cupsDoRequest(http, request, "/jobs/");
    ipp_status_t status = ippGetStatusCode(response);
    ippDelete(response);
    httpClose(http);

    if (status > PM_IPP_OK) {
        if (error) *error = [self cupsLastError];
        return NO;
    }
    return YES;
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

- (void)dealloc
{
    if (_http) { httpClose(_http); _http = NULL; }
#if !__has_feature(objc_arc)
    [_httpTimestamp release];
    [_connectionLock release];
    [_cacheLock release];
    [_cachedModels release];
    [_cacheTimestamp release];
#endif
}

@end
