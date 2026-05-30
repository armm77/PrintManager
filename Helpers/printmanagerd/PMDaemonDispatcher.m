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
#include <cups/ppd.h>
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

/* Atomic write of /etc/cups/lpoptions (mirrors PMWriteLoptionsLine in helper).
 * mode A: option != nil  → upsert "Dest name option"
 * mode B: option == nil  → replace/insert "Default name" directive */
static void PDWriteLoptionsLine(NSString *printerName, NSString *option)
{
    FILE *lpopts = fopen("/etc/cups/lpoptions", "a+");
    if (!lpopts) return;

    fseek(lpopts, 0, SEEK_END);
    long sz = ftell(lpopts);
    rewind(lpopts);
    char *buf = (char *)malloc((size_t)(sz + 1));
    if (!buf) { fclose(lpopts); return; }
    size_t n = fread(buf, 1, (size_t)sz, lpopts);
    buf[n] = '\0';
    fclose(lpopts);

    NSString *existing = [NSString stringWithUTF8String:buf];
    free(buf);
    NSMutableString *result = [NSMutableString string];

    if (option) {
        /* Mode A: upsert Dest line */
        NSString *destPrefix = [NSString stringWithFormat:@"Dest %@", printerName];
        BOOL found = NO;
        for (NSString *line in [existing componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:destPrefix]) {
                NSMutableArray *parts = [NSMutableArray
                    arrayWithArray:[line componentsSeparatedByString:@" "]];
                NSString *optKey = [[option componentsSeparatedByString:@"="] firstObject];
                NSString *prefix = [optKey stringByAppendingString:@"="];
                BOOL replaced = NO;
                for (NSUInteger i = 0; i < [parts count]; i++) {
                    if ([[parts objectAtIndex:i] hasPrefix:prefix]) {
                        [parts replaceObjectAtIndex:i withObject:option];
                        replaced = YES;
                    }
                }
                if (!replaced) [parts addObject:option];
                [result appendFormat:@"%@\n", [parts componentsJoinedByString:@" "]];
                found = YES;
            } else if ([line length] > 0) {
                [result appendFormat:@"%@\n", line];
            }
        }
        if (!found)
            [result appendFormat:@"Dest %@ %@\n", printerName, option];
    } else {
        /* Mode B: replace Default directive */
        for (NSString *line in [existing componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"Default "]) continue;
            if ([line length] > 0)
                [result appendFormat:@"%@\n", line];
        }
        NSString *final = [NSString stringWithFormat:@"Default %@\n%@",
                           printerName, result];
        result = (NSMutableString *)final;
    }

    char tmpOpts[] = "/etc/cups/.lpoptions_XXXXXX";
    int tfd = mkstemp(tmpOpts);
    if (tfd >= 0) {
        fchmod(tfd, 0644);
        FILE *out = fdopen(tfd, "w");
        if (out) {
            fputs([result UTF8String], out);
            fclose(out);
            rename(tmpOpts, "/etc/cups/lpoptions");
        } else {
            close(tfd);
            unlink(tmpOpts);
        }
    }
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

        ipp_t *resp         = cupsDoRequest(http, request, "/admin/");
        ipp_status_t status = ippGetStatusCode(resp);
        ippDelete(resp);
        httpClose(http);

        if (status > IPP_STATUS_OK_EVENTS_COMPLETE) return PDIPPError(status);
        syslog(LOG_INFO, "printmanagerd: %s printer=%s uid=%d",
               [action UTF8String], [printer UTF8String], (int)callerUID);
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
        ppd_file_t *ppd = ppdOpenFile([ppdPath UTF8String]);
        if (!ppd) {
            return PDErrorResponse(
                [NSString stringWithFormat:@"PPD not found: %@", ppdPath], 0);
        }

        /* Requested keys — default set mirrors PrintManagerHelper read-ppd */
        NSString *keysParam = PDTrim([params objectForKey:@PMDaemonParamKeys]);
        NSArray *requestedKeys = [keysParam length] > 0
            ? [keysParam componentsSeparatedByString:@","]
            : @[@"NickName", @"ModelName", @"PCFileName", @"DefaultPageSize"];

        NSMutableDictionary *ppdData = [NSMutableDictionary dictionary];
        for (NSString *key in requestedKeys) {
            NSString *trimKey = PDTrim(key);
            ppd_attr_t *attr = ppdFindAttr(ppd, [trimKey UTF8String], NULL);
            if (attr && attr->value)
                [ppdData setObject:[NSString stringWithUTF8String:attr->value]
                            forKey:trimKey];
        }
        ppdClose(ppd);

        syslog(LOG_INFO, "printmanagerd: read-ppd printer=%s keys=%lu",
               [printer UTF8String], (unsigned long)[ppdData count]);
        return PDOKResponseWithData(ppdData);
    }

    /* ── print-test-page ───────────────────────────────────────── */
    if ([action isEqualToString:@PMDaemonActionPrintTestPage]) {
        if ([printer length] == 0)
            return PDErrorResponse(@"'printer' is required", 0);
        NSString *file = PDTrim([params objectForKey:@PMDaemonParamFile]);
        if ([file length] == 0)
            return PDErrorResponse(@"'file' path is required for print-test-page", 0);

        /* Validate the file path is a known safe test page location */
        NSArray *allowed = @[
            @"/tmp/printmanager-test-page",
            @"/var/tmp/printmanager-test-page",
        ];
        NSString *canonical = [file stringByStandardizingPath];
        BOOL pathOK = NO;
        for (NSString *p in allowed)
            if ([canonical hasPrefix:p]) { pathOK = YES; break; }

        if (!pathOK)
            return PDErrorResponse(
                [NSString stringWithFormat:
                    @"Test page path '%@' is not allowed. "
                    @"Use /tmp/printmanager-test-page.", canonical], 0);

        if (![[NSFileManager defaultManager] fileExistsAtPath:canonical])
            return PDErrorResponse(
                [NSString stringWithFormat:@"Test page file not found: %@", canonical], 0);

        http_t *http = PDOpenCUPS();
        if (!http) return PDErrorResponse(@"Cannot connect to cupsd", 0);
        int jobID = cupsPrintFile2(http, [printer UTF8String],
                                   [canonical UTF8String],
                                   "PrintManager Test Page",
                                   0, NULL);
        httpClose(http);
        if (jobID <= 0) return PDIPPError(cupsLastError());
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
