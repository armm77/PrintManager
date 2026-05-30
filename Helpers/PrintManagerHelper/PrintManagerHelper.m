/*
 * PrintManagerHelper.m
 *
 * Privileged helper for PrintManager.
 * Runs as root (via sudo or pkexec) and performs CUPS administrative
 * operations that require elevated privileges.
 *
 * MIGRATION — Step 3
 * ──────────────────
 * BEFORE: each action spawned a child process (lpadmin, cupsenable, etc.)
 *         → 2 forks per write operation (app → helper → lpadmin)
 *
 * AFTER: each action calls libcups directly via cupsDoRequest()
 *         → 1 fork total (app → helper), helper speaks IPP to cupsd
 *
 * Read-only actions (read-ppd) and print-test-page still use their
 * original logic: read-ppd reads /etc/cups/ppd/ directly (already fast,
 * needs root for file access), print-test-page uses cupsPrintFile2().
 *
 * Security model is unchanged:
 *   - All inputs validated before any CUPS call
 *   - Allowlists for option names, URI prefixes, file paths
 *   - --dry-run flag for safe testing
 */

#import <Foundation/Foundation.h>
#include <cups/cups.h>
#include <cups/ppd.h>
#include <errno.h>
#include <sys/stat.h>
#include <signal.h>

static NSString * const PMHelperVersion = @"0.3";

/* ── Input validation (unchanged from v0.2) ──────────────────────── */

static NSString *PMTrim(NSString *value)
{
    if (!value) return @"";
    return [value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL PMValidPrinterName(NSString *name, NSString **error)
{
    NSString *t = PMTrim(name);
    if ([t length] == 0) {
        if (error) *error = @"Printer name is required.";
        return NO;
    }
    /* CUPS IPP limits printer-name to 127 bytes (RFC 8011 §5.4.4).
     * Enforce this here so the user gets a clear validation message
     * instead of an opaque IPP error from cupsd. */
    if ([t length] > 127) {
        if (error) *error = @"Printer name exceeds 127 characters (CUPS limit).";
        return NO;
    }
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-@"];
    if ([t rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        if (error) *error = @"Printer name contains unsupported characters.";
        return NO;
    }
    return YES;
}

static BOOL PMValidJobID(NSString *jobID, NSString **error)
{
    NSString *t = PMTrim(jobID);
    if ([t length] == 0) {
        if (error) *error = @"Job ID is required.";
        return NO;
    }
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"0123456789"];
    if ([t rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        if (error) *error = @"Job ID must be numeric.";
        return NO;
    }
    return YES;
}

static BOOL PMValidURI(NSString *uri, NSString **error)
{
    NSString *t = PMTrim(uri);
    if ([t length] == 0) {
        if (error) *error = @"Device URI is required.";
        return NO;
    }
    NSArray *allowed = @[@"ipp://", @"ipps://", @"socket://", @"lpd://",
                         @"usb://", @"dnssd://", @"smb://",
                         @"serial://", @"parallel://"];
    for (NSString *prefix in allowed) {
        if ([t hasPrefix:prefix]) return YES;
    }
    if (error) *error = @"Unsupported or unsafe device URI prefix.";
    return NO;
}

static BOOL PMValidModel(NSString *model, NSString **error)
{
    NSString *t = PMTrim(model);
    if ([t length] == 0) return YES;
    /* Tab-separated catalog entry — extract ppd-name (field[0]) for validation */
    if ([t rangeOfString:@"\t"].location != NSNotFound) {
        NSArray *fields = [t componentsSeparatedByString:@"\t"];
        t = PMTrim([fields objectAtIndex:0]);
    }
    NSCharacterSet *forbidden = [NSCharacterSet
        characterSetWithCharactersInString:@"\n\r;"];
    if ([t rangeOfCharacterFromSet:forbidden].location != NSNotFound) {
        if (error) *error = @"Printer model contains unsupported characters.";
        return NO;
    }
    return YES;
}

static BOOL PMValidUserText(NSString *value, NSString *fieldName,
                             NSUInteger maxLen, NSString **error)
{
    NSString *t = PMTrim(value);
    if ([t length] == 0) return YES;
    if ([t length] > maxLen) {
        if (error) *error = [NSString stringWithFormat:@"%@ is too long.", fieldName];
        return NO;
    }
    if ([t rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]]
            .location != NSNotFound) {
        if (error) *error = [NSString stringWithFormat:
                             @"%@ contains unsupported control characters.", fieldName];
        return NO;
    }
    return YES;
}

static BOOL PMValidTestPageFile(NSString *file, NSString **error)
{
    NSString *path = [PMTrim(file) stringByStandardizingPath];
    if ([path length] == 0) {
        if (error) *error = @"Readable test page file is required.";
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]
        || isDir
        || ![fm isReadableFileAtPath:path]) {
        if (error) *error = @"Readable test page file is required.";
        return NO;
    }
    NSArray *allowedPrefixes = @[
        @"/tmp/printmanager-test-page",
        @"/var/tmp/printmanager-test-page",
        @"/usr/share/cups/data/",
        @"/usr/local/share/cups/data/"
    ];
    for (NSString *prefix in allowedPrefixes) {
        if ([path hasPrefix:prefix]) return YES;
    }
    if (error) *error = @"Test page file path is outside allowed locations.";
    return NO;
}

static BOOL PMValidateOptions(NSArray *args, NSSet *allowed, NSString **error)
{
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger count   = [args count];
    for (NSUInteger i = 0; i < count; i += 2) {
        NSString *arg = [args objectAtIndex:i];
        if (![arg hasPrefix:@"--"]) {
            if (error) *error = [NSString stringWithFormat:
                @"Unexpected positional argument: %@", arg];
            return NO;
        }
        if (![allowed containsObject:arg]) {
            if (error) *error = [NSString stringWithFormat:
                @"Unsupported option: %@", arg];
            return NO;
        }
        if ([seen containsObject:arg]) {
            if (error) *error = [NSString stringWithFormat:
                @"Duplicate option: %@", arg];
            return NO;
        }
        [seen addObject:arg];
        if (i + 1 >= count || [[args objectAtIndex:i+1] hasPrefix:@"--"]) {
            if (error) *error = [NSString stringWithFormat:
                @"Missing value for option: %@", arg];
            return NO;
        }
    }
    return YES;
}

static NSString *PMArgumentValue(NSArray *args, NSString *name)
{
    NSUInteger idx = [args indexOfObject:name];
    if (idx == NSNotFound || idx + 1 >= [args count]) return nil;
    return [args objectAtIndex:idx + 1];
}

/* ── libcups helpers ─────────────────────────────────────────────── */

/** Opens a connection to cupsd.  Caller must httpClose() when done. */
static http_t *PMOpenCUPS(void)
{
    http_t *http = httpConnect2(cupsServer(), ippPort(), NULL, AF_UNSPEC,
                                HTTP_ENCRYPTION_IF_REQUESTED,
                                1, 30000, NULL);
    if (!http)
        fprintf(stderr, "PrintManagerHelper: cannot connect to cupsd: %s\n",
                cupsLastErrorString());
    return http;
}

/** Builds ipp://localhost/printers/<name>. */
static NSString *PMPrinterURI(NSString *name)
{
    return [NSString stringWithFormat:@"ipp://localhost/printers/%@", PMTrim(name)];
}

/**
 * Sends a single-attribute IPP request (printer-uri only).
 * Used for pause, resume, accept-jobs, reject-jobs, set-default.
 */
static int PMSimpleIPP(http_t *http, ipp_op_t op, NSString *printerURI)
{
    ipp_t *req = ippNewRequest(op);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                 "printer-uri", NULL, [printerURI UTF8String]);
    ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                 "requesting-user-name", NULL, "root");
    ipp_t *resp         = cupsDoRequest(http, req, "/admin/");
    ipp_status_t status = ippGetStatusCode(resp);
    ippDelete(resp);

    if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
        fprintf(stderr, "PrintManagerHelper: IPP error %d: %s\n",
                status, cupsLastErrorString());
        return 1;
    }
    return 0;
}

/* ── PMWriteLoptionsLine ──────────────────────────────────────────────
 * Writes or updates a single option token in /etc/cups/lpoptions.
 *
 * Two call modes:
 *   option != nil  → upsert "Dest printerName option" line
 *                    (used by set-paper-size: option = "media=A4")
 *   option == nil  → write or replace the "Default printerName" directive
 *                    (used by set-default)
 *
 * Uses atomic write (mkstemp + rename) so a crash mid-write leaves the
 * original file intact.
 * ──────────────────────────────────────────────────────────────────── */
static void PMWriteLoptionsLine(NSString *printerName, NSString *option)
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
        /* ── Mode A: upsert "Dest printerName <option>" line ── */
        NSString *destPrefix = [NSString stringWithFormat:@"Dest %@", printerName];
        BOOL found = NO;
        for (NSString *line in [existing componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:destPrefix]) {
                NSMutableArray *parts = [NSMutableArray
                    arrayWithArray:[line componentsSeparatedByString:@" "]];
                NSString *optKey = [[option componentsSeparatedByString:@"="] firstObject];
                NSString *optPrefix = [optKey stringByAppendingString:@"="];
                BOOL replaced = NO;
                for (NSUInteger i = 0; i < [parts count]; i++) {
                    if ([[parts objectAtIndex:i] hasPrefix:optPrefix]) {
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
        /* ── Mode B: replace/insert "Default printerName" directive ── */
        for (NSString *line in [existing componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"Default "]) continue; /* drop old default */
            if ([line length] > 0)
                [result appendFormat:@"%@\n", line];
        }
        NSString *final = [NSString stringWithFormat:@"Default %@\n%@",
                           printerName, result];
        result = (NSMutableString *)final;
    }

    /* Atomic write: temp file in same directory + rename() */
    char tmpOpts[] = "/etc/cups/.lpoptions_XXXXXX";
    int tfd = mkstemp(tmpOpts);
    if (tfd >= 0) {
        /* mkstemp creates the file with 0600 (root-only).
         * Set 0644 so the app process (running as a normal user) can
         * read /etc/cups/lpoptions for the Strategy-0 paper-size lookup. */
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

/* ── Dry-run support (unchanged) ─────────────────────────────────── */

static void PMDryRunIPP(NSString *action, NSDictionary *params)
{
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"PrintManagerHelper dry-run: would send IPP request:\n"
         "  action : %@\n", action];
    for (NSString *key in [params allKeys])
        [out appendFormat:@"  %-12@: %@\n", key, [params objectForKey:key]];
    printf("%s", [out UTF8String]);
}

/* ── Usage ───────────────────────────────────────────────────────── */

static void PMUsage(void)
{
    fprintf(stderr,
            "PrintManagerHelper %s\n"
            "Usage:\n"
            "  PrintManagerHelper --version\n"
            "  PrintManagerHelper --self-test\n"
            "  PrintManagerHelper --dry-run ACTION [ARGS...]\n"
            "  PrintManagerHelper create-printer  --name NAME --uri URI "
                "[--model MODEL] [--location TEXT] [--description TEXT]\n"
            "  PrintManagerHelper modify-printer  --name NAME "
                "[--uri URI] [--model MODEL] [--location TEXT] [--description TEXT]\n"
            "  PrintManagerHelper delete-printer  --name NAME\n"
            "  PrintManagerHelper pause-printer   --name NAME\n"
            "  PrintManagerHelper resume-printer  --name NAME\n"
            "  PrintManagerHelper accept-jobs     --name NAME\n"
            "  PrintManagerHelper reject-jobs     --name NAME\n"
            "  PrintManagerHelper set-shared      --name NAME --value true|false\n"
            "  PrintManagerHelper set-paper-size  --name NAME --media MEDIA\n"
            "  PrintManagerHelper set-default     --name NAME\n"
            "  PrintManagerHelper read-ppd        --name NAME [--key KEY1,KEY2,...]\n"
            "  PrintManagerHelper print-test-page --name NAME --file PATH\n"
            "  PrintManagerHelper delete-job      --job JOBID\n"
            "  PrintManagerHelper hold-job        --job JOBID\n"
            "  PrintManagerHelper resume-job      --job JOBID\n",
            [PMHelperVersion UTF8String]);
}

/* ── main ────────────────────────────────────────────────────────── */

int main(int argc, const char * argv[])
{
    @autoreleasepool {

        NSMutableArray *args = [NSMutableArray array];
        for (int i = 1; i < argc; i++)
            [args addObject:[NSString stringWithUTF8String:argv[i]]];

        if ([args count] == 0 || [args containsObject:@"--help"]) {
            PMUsage();
            return [args count] == 0 ? 2 : 0;
        }

        BOOL dryRun = [args containsObject:@"--dry-run"];
        if (dryRun) [args removeObject:@"--dry-run"];

        if ([args containsObject:@"--version"]) {
            printf("PrintManagerHelper %s\n", [PMHelperVersion UTF8String]);
            return 0;
        }

        if ([args containsObject:@"--self-test"]) {
            http_t *http = PMOpenCUPS();
            printf("PrintManagerHelper %s self-test\n", [PMHelperVersion UTF8String]);
            printf("cupsd connection: %s\n", http ? "OK" : "FAILED");
            if (http) httpClose(http);
            return http ? 0 : 1;
        }

        NSString *action   = [args objectAtIndex:0];
        NSArray  *rest     = [args subarrayWithRange:
                              NSMakeRange(1, [args count] - 1)];
        NSString *valError = nil;

        /* ── create-printer / modify-printer ── */
        if ([action isEqualToString:@"create-printer"] ||
            [action isEqualToString:@"modify-printer"])
        {
            NSSet *allowed = [NSSet setWithObjects:
                @"--name", @"--uri", @"--model",
                @"--location", @"--description", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }

            NSString *name  = PMArgumentValue(rest, @"--name");
            NSString *uri   = PMArgumentValue(rest, @"--uri");
            NSString *model = PMArgumentValue(rest, @"--model");
            NSString *loc   = PMArgumentValue(rest, @"--location");
            NSString *desc  = PMArgumentValue(rest, @"--description");

            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if ([action isEqualToString:@"create-printer"] &&
                !PMValidURI(uri, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if ([uri length] > 0 && !PMValidURI(uri, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (!PMValidModel(model, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (!PMValidUserText(loc,  @"Printer location",    255, &valError) ||
                !PMValidUserText(desc, @"Printer description", 255, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }

            if (dryRun) {
                NSMutableDictionary *p = [NSMutableDictionary dictionary];
                [p setObject:PMTrim(name) forKey:@"name"];
                if ([uri   length] > 0) [p setObject:PMTrim(uri)   forKey:@"uri"];
                if ([model length] > 0) [p setObject:PMTrim(model) forKey:@"model"];
                if ([loc   length] > 0) [p setObject:PMTrim(loc)   forKey:@"location"];
                if ([desc  length] > 0) [p setObject:PMTrim(desc)  forKey:@"description"];
                PMDryRunIPP(action, p);
                return 0;
            }

            /* ── libcups: IPP_OP_CUPS_ADD_MODIFY_PRINTER ── */
            http_t *http = PMOpenCUPS();
            if (!http) return 1;

            NSString *printerURI = PMPrinterURI(name);
            ipp_t *req = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);

            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "printer-uri", NULL, [printerURI UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, "root");

            NSString *trimURI = PMTrim(uri);
            if ([trimURI length] > 0)
                ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_URI,
                             "device-uri", NULL, [trimURI UTF8String]);

            NSString *trimModel = PMTrim(model);
            /* Model key may arrive as full tab-separated catalog entry
             * "ppd-name\tppd-make\tppd-make-and-model" — extract field[0] only.
             * field[2] = make-and-model display name — stored as printer-make-and-model
             * so Modify can recover it even when no PPD file is created. */
            NSString *makeAndModel = nil;
            if ([trimModel length] > 0) {
                NSArray *fields = [trimModel componentsSeparatedByString:@"\t"];
                trimModel = PMTrim([fields objectAtIndex:0]);
                if ([fields count] >= 3)
                    makeAndModel = PMTrim([fields objectAtIndex:2]);
                else if ([fields count] >= 1)
                    makeAndModel = trimModel;
            }
            if ([trimModel length] > 0)
                ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_NAME,
                             "ppd-name", NULL, [trimModel UTF8String]);
            /* Store make-and-model so IPP GET_PRINTER_ATTRIBUTES can return it
             * even when drv:// cannot be resolved and no PPD file is written. */
            if ([makeAndModel length] > 0)
                ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                             "printer-make-and-model", NULL,
                             [makeAndModel UTF8String]);

            NSString *trimLoc = PMTrim(loc);
            if ([trimLoc length] > 0)
                ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                             "printer-location", NULL, [trimLoc UTF8String]);

            NSString *trimDesc = PMTrim(desc);
            if ([trimDesc length] > 0)
                ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                             "printer-info", NULL, [trimDesc UTF8String]);

            ipp_t *resp         = cupsDoRequest(http, req, "/admin/");
            ipp_status_t status = ippGetStatusCode(resp);

            if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
                /* Extract detailed message from cupsd response */
                const char *detail = NULL;
                if (resp) {
                    ipp_attribute_t *a = ippFindAttribute(resp,
                        "status-message", IPP_TAG_TEXT);
                    if (a) detail = ippGetString(a, 0, NULL);
                }
                fprintf(stderr, "PrintManagerHelper: IPP error %d: %s — cupsd: %s\n",
                        status, cupsLastErrorString(),
                        detail ? detail : "(no detail)");
                ippDelete(resp);

                /* Retry without ppd-name if model caused the rejection.
                 * cupsd returns Bad Request (1280) when the PPD key is not
                 * found in its database.  A queue without a PPD still works
                 * with IPP Everywhere / raw printing. */
                if ([trimModel length] > 0) {
                    fprintf(stderr, "PrintManagerHelper: retrying without ppd-name\n");
                    ipp_t *req2 = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
                    ippAddString(req2, IPP_TAG_OPERATION, IPP_TAG_URI,
                                 "printer-uri", NULL, [printerURI UTF8String]);
                    ippAddString(req2, IPP_TAG_OPERATION, IPP_TAG_NAME,
                                 "requesting-user-name", NULL, "root");
                    if ([trimURI length] > 0)
                        ippAddString(req2, IPP_TAG_PRINTER, IPP_TAG_URI,
                                     "device-uri", NULL, [trimURI UTF8String]);
                    if ([trimLoc length] > 0)
                        ippAddString(req2, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                                     "printer-location", NULL, [trimLoc UTF8String]);
                    if ([trimDesc length] > 0)
                        ippAddString(req2, IPP_TAG_PRINTER, IPP_TAG_TEXT,
                                     "printer-info", NULL, [trimDesc UTF8String]);

                    ipp_t *resp2 = cupsDoRequest(http, req2, "/admin/");
                    ipp_status_t status2 = ippGetStatusCode(resp2);
                    ippDelete(resp2);
                    httpClose(http);

                    if (status2 <= IPP_STATUS_OK_EVENTS_COMPLETE) {
                        fprintf(stderr, "PrintManagerHelper: retry succeeded (no PPD)\n");

                        /* Step 3: write stub PPD after printer exists so CUPS
                         * picks up the make-and-model without rejecting the request.
                         * cupsd reloads PPD files from /etc/cups/ppd/ on next access. */
                        /* Write stub PPD using cupsGetPPD3 to get the real PPD content,
                         * or fall back to a minimal valid PPD stub.
                         * The PPD path is determined by CUPS internals. */
                        if ([makeAndModel length] > 0) {
                            NSString *ppdPath = [NSString stringWithFormat:
                                @"/etc/cups/ppd/%@.ppd", PMTrim(name)];
                            if (![[NSFileManager defaultManager] fileExistsAtPath:ppdPath]) {
                                NSString *mfr = (([[makeAndModel componentsSeparatedByString:@" "]
                                    count] > 0) ? [[makeAndModel componentsSeparatedByString:@" "]
                                    firstObject] : @"Generic") ?: @"Generic";
                                /* Build minimal PPD valid for cupstestppd */
                                /* Write PPD stub directly using fprintf */
                                const char *cPath  = [ppdPath UTF8String];
                                const char *cName  = [PMTrim(name) UTF8String];
                                const char *cMfr   = [mfr UTF8String];
                                const char *cModel = [makeAndModel UTF8String];

                                mkdir("/etc/cups/ppd", 0755);
                                FILE *fppd = fopen(cPath, "w");
                                if (fppd) {
                                    fprintf(fppd, "*PPD-Adobe: \"4.3\"\n");
                                    fprintf(fppd, "*FormatVersion: \"4.3\"\n");
                                    fprintf(fppd, "*FileVersion: \"1.0\"\n");
                                    fprintf(fppd, "*LanguageVersion: English\n");
                                    fprintf(fppd, "*LanguageEncoding: ISOLatin1\n");
                                    fprintf(fppd, "*PCFileName: \"%s.ppd\"\n", cName);
                                    fprintf(fppd, "*Manufacturer: \"%s\"\n", cMfr);
                                    fprintf(fppd, "*ModelName: \"%s\"\n", cModel);
                                    fprintf(fppd, "*NickName: \"%s\"\n", cModel);
                                    fprintf(fppd, "*ShortNickName: \"%s\"\n", cModel);
                                    fprintf(fppd, "*Product: \"(%s)\"\n", cModel);
                                    fprintf(fppd, "*PSVersion: \"(3010.000) 0\"\n");
                                    fprintf(fppd, "*LanguageLevel: \"3\"\n");
                                    fprintf(fppd, "*ColorDevice: False\n");
                                    fprintf(fppd, "*DefaultColorSpace: Gray\n");
                                    fprintf(fppd, "*FileSystem: False\n");
                                    fprintf(fppd, "*Throughput: \"1\"\n");
                                    fprintf(fppd, "*LandscapeOrientation: Plus90\n");
                                    fprintf(fppd, "*VariablePaperSize: False\n");
                                    fprintf(fppd, "*TTRasterizer: Type42\n");
                                    fprintf(fppd, "*OpenGroup: General/General\n");
                                    fprintf(fppd, "*OpenUI *PageSize/Media Size: PickOne\n");
                                    fprintf(fppd, "*DefaultPageSize: Letter\n");
                                    fprintf(fppd, "*PageSize Letter/US Letter: \"<</PageSize[612 792]>>setpagedevice\"\n");
                                    fprintf(fppd, "*PageSize A4/A4: \"<</PageSize[595 842]>>setpagedevice\"\n");
                                    fprintf(fppd, "*CloseUI: *PageSize\n");
                                    fprintf(fppd, "*OpenUI *PageRegion: PickOne\n");
                                    fprintf(fppd, "*DefaultPageRegion: Letter\n");
                                    fprintf(fppd, "*PageRegion Letter/US Letter: \"<</PageSize[612 792]>>setpagedevice\"\n");
                                    fprintf(fppd, "*PageRegion A4/A4: \"<</PageSize[595 842]>>setpagedevice\"\n");
                                    fprintf(fppd, "*CloseUI: *PageRegion\n");
                                    fprintf(fppd, "*DefaultImageableArea: Letter\n");
                                    fprintf(fppd, "*ImageableArea Letter: \"18 18 594 774\"\n");
                                    fprintf(fppd, "*ImageableArea A4: \"18 18 577 824\"\n");
                                    fprintf(fppd, "*DefaultPaperDimension: Letter\n");
                                    fprintf(fppd, "*PaperDimension Letter: \"612 792\"\n");
                                    fprintf(fppd, "*PaperDimension A4: \"595 842\"\n");
                                    fprintf(fppd, "*CloseGroup: General\n");
                                    fprintf(fppd, "*%%%% Stub PPD\n");
                                    fclose(fppd);
                                    chmod(cPath, 0644);
                                    fprintf(stderr, "PrintManagerHelper: wrote PPD stub to %s\n", cPath);

                                    /* Signal cupsd to reload config and re-read PPDs.
                                     * CUPS does not accept absolute paths in ppd-name via IPP.
                                     * Sending SIGHUP forces cupsd to reload all PPD files. */
                                    FILE *pidf = fopen("/run/cups/cupsd.pid", "r");
                                    if (!pidf) pidf = fopen("/var/run/cups/cupsd.pid", "r");
                                    if (pidf) {
                                        int cupsd_pid = 0;
                                        fscanf(pidf, "%d", &cupsd_pid);
                                        fclose(pidf);
                                        if (cupsd_pid > 0) {
                                            kill(cupsd_pid, SIGHUP);
                                            fprintf(stderr,
                                                "PrintManagerHelper: sent SIGHUP to cupsd (pid %d)\n",
                                                cupsd_pid);
                                        }
                                    }
                                } else {
                                    fprintf(stderr, "PrintManagerHelper: fopen(%s) failed: %s\n",
                                            cPath, strerror(errno));
                                }
                            } /* if (!fileExists) */
                        } /* if (makeAndModel) */
                        return 0;
                    } /* if (status2 <= OK) */
                    fprintf(stderr, "PrintManagerHelper: retry also failed: %d: %s\n",
                            status2, cupsLastErrorString());
                } else {
                    httpClose(http);
                }
                return 1;
            }
            ippDelete(resp);
            httpClose(http);
            return 0;
        }

        /* ── delete-printer ── */
        if ([action isEqualToString:@"delete-printer"]) {
            NSSet *allowed = [NSSet setWithObjects:@"--name", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name)});
                return 0;
            }
            http_t *http = PMOpenCUPS();
            if (!http) return 1;
            int rc = PMSimpleIPP(http, IPP_OP_CUPS_DELETE_PRINTER, PMPrinterURI(name));
            httpClose(http);
            return rc;
        }

        /* ── pause-printer / resume-printer ── */
        if ([action isEqualToString:@"pause-printer"] ||
            [action isEqualToString:@"resume-printer"])
        {
            NSSet *allowed = [NSSet setWithObjects:@"--name", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name)});
                return 0;
            }
            ipp_op_t op = [action isEqualToString:@"pause-printer"]
                ? IPP_OP_PAUSE_PRINTER : IPP_OP_RESUME_PRINTER;
            http_t *http = PMOpenCUPS();
            if (!http) return 1;
            int rc = PMSimpleIPP(http, op, PMPrinterURI(name));
            httpClose(http);
            return rc;
        }

        /* ── accept-jobs / reject-jobs ── */
        if ([action isEqualToString:@"accept-jobs"] ||
            [action isEqualToString:@"reject-jobs"])
        {
            NSSet *allowed = [NSSet setWithObjects:@"--name", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name)});
                return 0;
            }
            ipp_op_t op = [action isEqualToString:@"accept-jobs"]
                ? IPP_OP_CUPS_ACCEPT_JOBS : IPP_OP_CUPS_REJECT_JOBS;
            http_t *http = PMOpenCUPS();
            if (!http) return 1;
            int rc = PMSimpleIPP(http, op, PMPrinterURI(name));
            httpClose(http);
            return rc;
        }

        /* ── set-shared ── */
        if ([action isEqualToString:@"set-shared"]) {
            NSSet *allowed = [NSSet setWithObjects:@"--name", @"--value", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name  = PMArgumentValue(rest, @"--name");
            NSString *value = PMArgumentValue(rest, @"--value");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            BOOL isShared = [PMTrim(value) isEqualToString:@"true"];
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name),
                                      @"shared": isShared ? @"true" : @"false"});
                return 0;
            }
            http_t *http = PMOpenCUPS();
            if (!http) return 1;

            NSString *printerURI = PMPrinterURI(name);
            ipp_t *req = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "printer-uri", NULL, [printerURI UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, "root");
            ippAddBoolean(req, IPP_TAG_PRINTER,
                          "printer-is-shared", isShared ? 1 : 0);

            ipp_t *resp         = cupsDoRequest(http, req, "/admin/");
            ipp_status_t status = ippGetStatusCode(resp);
            ippDelete(resp);
            httpClose(http);

            if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
                fprintf(stderr, "PrintManagerHelper: IPP error %d: %s\n",
                        status, cupsLastErrorString());
                return 1;
            }
            return 0;
        }

        /* ── set-paper-size ── */
        if ([action isEqualToString:@"set-paper-size"]) {
            NSSet *allowed = [NSSet setWithObjects:@"--name", @"--media", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name  = PMArgumentValue(rest, @"--name");
            NSString *media = PMArgumentValue(rest, @"--media");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if ([PMTrim(media) length] == 0) return 0;

            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name),
                                      @"media": PMTrim(media)});
                return 0;
            }
            /* Set paper size via IPP_OP_CUPS_ADD_MODIFY_PRINTER.
             * Use IPP_TAG_KEYWORD for media — this matches how lpadmin
             * stores the option and makes cupsGetDests2 expose it in
             * d->options so getDefaultPaperSizeForPrinter: can read it. */
            http_t *http = PMOpenCUPS();
            if (!http) return 1;

            NSString *printerURI = PMPrinterURI(name);
            NSString *mediaVal   = PMTrim(media);

            ipp_t *req = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "printer-uri", NULL, [printerURI UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, "root");

            /* IPP_TAG_KEYWORD in IPP_TAG_PRINTER — this is how lpadmin
             * stores media options that cupsGetDests2 can read back */
            ippAddString(req, IPP_TAG_PRINTER, IPP_TAG_KEYWORD,
                         "media", NULL, [mediaVal UTF8String]);

            ipp_t *resp         = cupsDoRequest(http, req, "/admin/");
            ipp_status_t status = ippGetStatusCode(resp);

            if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
                const char *detail = NULL;
                if (resp) {
                    ipp_attribute_t *a = ippFindAttribute(resp,
                        "status-message", IPP_TAG_TEXT);
                    if (a) detail = ippGetString(a, 0, NULL);
                }
                fprintf(stderr,
                    "PrintManagerHelper: set-paper-size error %d: %s — %s\n",
                    status, cupsLastErrorString(),
                    detail ? detail : "(no detail)");
                ippDelete(resp);
                httpClose(http);
                return 1;
            }

            /* Also write to /etc/cups/lpoptions as system-level default.
             * This ensures cupsGetDests2 finds it in d->options["media"]. */
            PMWriteLoptionsLine(PMTrim(name),
                                [NSString stringWithFormat:@"media=%@", mediaVal]);

            ippDelete(resp);
            httpClose(http);
            fprintf(stderr, "PrintManagerHelper: set-paper-size media=%s for %s\n",
                    [mediaVal UTF8String], [PMTrim(name) UTF8String]);
            return 0;
        }

        /* ── set-default ── */
        if ([action isEqualToString:@"set-default"]) {
            NSSet *allowed = [NSSet setWithObjects:@"--name", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name)});
                return 0;
            }
            http_t *http = PMOpenCUPS();
            if (!http) return 1;
            int rc = PMSimpleIPP(http, IPP_OP_CUPS_SET_DEFAULT, PMPrinterURI(name));
            httpClose(http);
            if (rc != 0) return rc;

            /* Write "Default NAME" to /etc/cups/lpoptions so that
             * cupsGetDests2 reflects is_default=1 immediately — passing nil
             * as option selects the "Default" directive mode. */
            PMWriteLoptionsLine(PMTrim(name), nil);

            fprintf(stderr, "PrintManagerHelper: set-default printer=%s\n",
                    [PMTrim(name) UTF8String]);
            return 0;
        }

        /* ── read-ppd — reads file directly, no subprocess, no change ── */
        if ([action isEqualToString:@"read-ppd"]) {
            NSSet *allowed = [NSSet setWithObjects:@"--name", @"--key", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }

            NSArray *ppdPaths = @[
                [NSString stringWithFormat:@"/etc/cups/ppd/%@.ppd", PMTrim(name)],
                [NSString stringWithFormat:@"/private/etc/cups/ppd/%@.ppd", PMTrim(name)]
            ];
            NSString *ppdPath = nil;
            for (NSString *p in ppdPaths) {
                if ([[NSFileManager defaultManager] fileExistsAtPath:p]) {
                    ppdPath = p; break;
                }
            }
            if (!ppdPath) {
                fprintf(stderr, "PrintManagerHelper: PPD not found for %s\n",
                        [PMTrim(name) UTF8String]);
                return 1;
            }

            NSError *readErr = nil;
            NSString *content = [NSString stringWithContentsOfFile:ppdPath
                                                          encoding:NSUTF8StringEncoding
                                                             error:&readErr];
            if (![content length]) {
                fprintf(stderr, "PrintManagerHelper: Cannot read PPD %s\n",
                        [ppdPath UTF8String]);
                return 1;
            }

            NSString *keysArg = PMArgumentValue(rest, @"--key");
            NSArray *keys = ([keysArg length] > 0)
                ? [keysArg componentsSeparatedByString:@","]
                : @[@"NickName", @"ModelName", @"PCFileName", @"DefaultPageSize"];

            for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
                for (NSString *key in keys) {
                    NSString *prefix = [NSString stringWithFormat:@"*%@:", PMTrim(key)];
                    if (![line hasPrefix:prefix]) continue;
                    NSString *val = [[line substringFromIndex:[prefix length]]
                        stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if ([val hasPrefix:@"\""]) val = [val substringFromIndex:1];
                    if ([val hasSuffix:@"\""]) val = [val substringToIndex:[val length]-1];
                    val = [val stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    printf("%s=%s\n", [PMTrim(key) UTF8String], [val UTF8String]);
                }
            }

            /* Shared state is no longer read from printers.conf here.
             * cupsGetDests2() in PMCUPSClient returns printer-is-shared
             * directly from cupsd and is always up-to-date.
             * Reading printers.conf caused stale values when set-shared
             * had just been applied but the file had not yet been flushed. */
            return 0;
        }

        /* ── print-test-page — migrado a cupsPrintFile2 ── */
        if ([action isEqualToString:@"print-test-page"]) {
            NSSet *allowed = [NSSet setWithObjects:
                @"--name", @"--printer", @"--file", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *name = PMArgumentValue(rest, @"--name");
            if (!name) name = PMArgumentValue(rest, @"--printer");
            NSString *file = PMArgumentValue(rest, @"--file");

            if (!PMValidPrinterName(name, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (!PMValidTestPageFile(file, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"name": PMTrim(name), @"file": PMTrim(file)});
                return 0;
            }

            /* cupsPrintFile2: no subprocess, no lp binary needed. */
            http_t *http = PMOpenCUPS();
            if (!http) return 1;

            NSString *title = [NSString stringWithFormat:
                               @"PrintManager Test Page — %@", PMTrim(name)];
            int jobID = cupsPrintFile2(http,
                                       [PMTrim(name) UTF8String],
                                       [[PMTrim(file) stringByStandardizingPath]
                                           UTF8String],
                                       [title UTF8String],
                                       0, NULL);
            httpClose(http);

            if (jobID <= 0) {
                fprintf(stderr, "PrintManagerHelper: cupsPrintFile2 failed: %s\n",
                        cupsLastErrorString());
                return 1;
            }
            printf("PrintManagerHelper: test page submitted as job %d\n", jobID);
            return 0;
        }

        /* ── Job operations (delete/hold/resume) ── */
        if ([action isEqualToString:@"delete-job"] ||
            [action isEqualToString:@"hold-job"]   ||
            [action isEqualToString:@"resume-job"])
        {
            NSSet *allowed = [NSSet setWithObjects:@"--job", nil];
            if (!PMValidateOptions(rest, allowed, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            NSString *jobStr = PMArgumentValue(rest, @"--job");
            if (!PMValidJobID(jobStr, &valError)) {
                fprintf(stderr, "PrintManagerHelper: %s\n", [valError UTF8String]);
                return 64;
            }
            if (dryRun) {
                PMDryRunIPP(action, @{@"job": PMTrim(jobStr)});
                return 0;
            }

            http_t *http = PMOpenCUPS();
            if (!http) return 1;

            NSInteger jobID = [PMTrim(jobStr) integerValue];
            NSString *jobURI = [NSString stringWithFormat:
                                @"ipp://localhost/jobs/%ld", (long)jobID];

            ipp_op_t op;
            NSString *path;
            if ([action isEqualToString:@"delete-job"]) {
                op = IPP_OP_CANCEL_JOB;   path = @"/jobs/";
            } else if ([action isEqualToString:@"hold-job"]) {
                op = IPP_OP_HOLD_JOB;     path = @"/jobs/";
            } else {
                op = IPP_OP_RELEASE_JOB;  path = @"/jobs/";
            }

            ipp_t *req = ippNewRequest(op);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "job-uri", NULL, [jobURI UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, "root");

            ipp_t *resp         = cupsDoRequest(http, req, [path UTF8String]);
            ipp_status_t status = ippGetStatusCode(resp);
            ippDelete(resp);
            httpClose(http);

            if (status > IPP_STATUS_OK_EVENTS_COMPLETE) {
                fprintf(stderr, "PrintManagerHelper: IPP error %d: %s\n",
                        status, cupsLastErrorString());
                return 1;
            }
            return 0;
        }

        fprintf(stderr, "PrintManagerHelper: unsupported action: %s\n",
                [action UTF8String]);
        PMUsage();
        return 64;
    }
}
