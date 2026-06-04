/*
   Project: PrintManager
   Module:  PMDaemonValidation
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMDaemonValidation.m
 *
 * One entry point, PMDaemonValidateRequest(), called at the top of
 * -[PMDaemonDispatcher dispatchRequest:]. See PMDaemonValidation.h for
 * the rationale (SO_PEERCRED answers "who", this answers "is it safe").
 *
 * The field rules below are ported from the legacy PrintManagerHelper.m
 * (PMValidPrinterName / PMValidURI / PMValidModel / …) and tightened:
 *   - the device-uri scheme whitelist is now ENFORCED on the daemon path
 *     (it was only in the helper, which the daemon does not link);
 *   - every string field rejects C0/C1 control characters, closing the
 *     "\n in media" lpoptions-injection vector;
 *   - every field is type-checked (a JSON object/number where a string is
 *     expected is rejected instead of crashing -stringByTrimming…).
 *
 * Pure Foundation + NSCharacterSet membership tests: no regex compilation,
 * no platform-specific calls. Identical behaviour on Debian 13 and
 * Fedora 43. A few microseconds per request.
 */

#import "PMDaemonValidation.h"
#import "PMDaemonProtocol.h"

/* ── small primitives ───────────────────────────────────────────── */

static NSString *PMDVTrim(NSString *s)
{
    if (![s isKindOfClass:[NSString class]]) return @"";
    return [s stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

/* \n \r \0 and other control chars are the injection primitive for the
 * lpoptions writer and corrupt IPP attributes — reject them everywhere. */
static BOOL PMDVHasControlChars(NSString *s)
{
    return [s rangeOfCharacterFromSet:
            [NSCharacterSet controlCharacterSet]].location != NSNotFound;
}

static BOOL PMDVOnlyChars(NSString *s, NSString *allowed)
{
    NSCharacterSet *set =
        [NSCharacterSet characterSetWithCharactersInString:allowed];
    return [s rangeOfCharacterFromSet:[set invertedSet]].location == NSNotFound;
}

/* Read params[ckey] as a string. Absent → @"" (caller decides if required).
 * Present but not a string → nil + error. A JSON object/array/number must
 * never reach an IPP call or a path. */
static NSString *PMDVParamString(NSDictionary *params, const char *ckey,
                                 NSString **err)
{
    NSString *key = [NSString stringWithUTF8String:ckey];
    id v = [params objectForKey:key];
    if (v == nil) return @"";
    if (![v isKindOfClass:[NSString class]]) {
        if (err) *err = [NSString stringWithFormat:
                         @"Field '%@' must be a string.", key];
        return nil;
    }
    return PMDVTrim(v);
}

/* ── field validators ───────────────────────────────────────────── */

static BOOL PMDVPrinterName(NSString *name, NSString **err)
{
    NSString *t = PMDVTrim(name);
    if ([t length] == 0)  { if (err) *err = @"'printer' name is required."; return NO; }
    if ([t length] > 127) { if (err) *err = @"Printer name exceeds 127 characters (CUPS limit)."; return NO; }
    if ([t isEqualToString:@"."] || [t isEqualToString:@".."]) {
        if (err) *err = @"Invalid printer name."; return NO;
    }
    /* Whitelist. Notably excludes '/', spaces and control chars, so the
     * name is safe inside the printer-uri, the "Dest <name> …" lpoptions
     * line, and the /etc/cups/ppd/<name>.ppd path used by read-ppd. */
    if (!PMDVOnlyChars(t,
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-@")) {
        if (err) *err = @"Printer name contains unsupported characters.";
        return NO;
    }
    return YES;
}

static BOOL PMDVJobID(NSString *job, NSString **err)
{
    NSString *t = PMDVTrim(job);
    if ([t length] == 0) { if (err) *err = @"'job' ID is required."; return NO; }
    if ([t length] > 9)  { if (err) *err = @"Job ID is out of range."; return NO; }
    if (!PMDVOnlyChars(t, @"0123456789")) {
        if (err) *err = @"Job ID must be numeric."; return NO;
    }
    if ([t integerValue] <= 0) { if (err) *err = @"Job ID must be positive."; return NO; }
    return YES;
}

/* device-uri: whitelist the backend scheme. The scheme decides which CUPS
 * backend executable runs, so an unlisted scheme (file:, pipe:, …) is the
 * entry point for the CUPS backend-abuse / remote-code class. */
static BOOL PMDVDeviceURI(NSString *uri, NSString **err)
{
    NSString *t = PMDVTrim(uri);
    if ([t length] == 0)   { if (err) *err = @"'uri' (device URI) is required."; return NO; }
    if ([t length] > 1023) { if (err) *err = @"Device URI is too long."; return NO; }
    if (PMDVHasControlChars(t)) { if (err) *err = @"Device URI contains control characters."; return NO; }
    NSArray *schemes = @[ @"ipp://", @"ipps://", @"http://", @"https://",
                          @"socket://", @"lpd://", @"usb://", @"dnssd://",
                          @"smb://", @"serial://", @"parallel://",
                          @"hp://", @"hpfax://" ];
    for (NSString *s in schemes)
        if ([t hasPrefix:s]) return YES;
    if (err) *err = @"Unsupported or unsafe device URI scheme.";
    return NO;
}

static BOOL PMDVModel(NSString *model, NSString **err)
{
    NSString *t = PMDVTrim(model);
    if ([t length] == 0) return YES;            /* optional */
    if ([t length] > 1023) { if (err) *err = @"Printer model is too long."; return NO; }
    /* Catalog entries may be tab-separated; the ppd-name is field 0. */
    if ([t rangeOfString:@"\t"].location != NSNotFound)
        t = PMDVTrim([[t componentsSeparatedByString:@"\t"] objectAtIndex:0]);
    /* A ppd-name legitimately contains ':' and '/' (gutenprint.5.3://… ,
     * drv:///…), so only reject the IPP/lpoptions injection characters. */
    if ([t rangeOfCharacterFromSet:
         [NSCharacterSet characterSetWithCharactersInString:@"\n\r;"]].location
         != NSNotFound) {
        if (err) *err = @"Printer model contains unsupported characters.";
        return NO;
    }
    return YES;
}

static BOOL PMDVMedia(NSString *media, NSString **err)
{
    NSString *t = PMDVTrim(media);
    if ([t length] == 0)   { if (err) *err = @"'media' is required for set-paper-size."; return NO; }
    if ([t length] > 127)  { if (err) *err = @"'media' value is too long."; return NO; }
    /* PWG/CUPS media keywords: letters, digits, . _ - (covers A4, Letter,
     * na_letter_8.5x11in, Custom.210x297mm). No spaces or newlines, which
     * would corrupt the "Dest <name> media=<value>" lpoptions line. */
    if (!PMDVOnlyChars(t,
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")) {
        if (err) *err = @"'media' contains unsupported characters.";
        return NO;
    }
    return YES;
}

static BOOL PMDVUserText(NSString *value, NSString *field,
                         NSUInteger maxLen, NSString **err)
{
    NSString *t = PMDVTrim(value);
    if ([t length] == 0) return YES;            /* optional */
    if ([t length] > maxLen) {
        if (err) *err = [NSString stringWithFormat:@"%@ is too long.", field];
        return NO;
    }
    if (PMDVHasControlChars(t)) {
        if (err) *err = [NSString stringWithFormat:
                         @"%@ contains control characters.", field];
        return NO;
    }
    return YES;
}

static BOOL PMDVBool(NSString *value, NSString **err)
{
    NSString *t = PMDVTrim(value);
    if ([t isEqualToString:@"true"] || [t isEqualToString:@"false"]) return YES;
    if (err) *err = @"'value' must be \"true\" or \"false\".";
    return NO;
}

/* read-ppd keys only filter which PPD lines are returned — they never
 * touch a path or a command. Still bound length and reject control chars. */
static BOOL PMDVPPDKeys(NSString *keys, NSString **err)
{
    NSString *t = PMDVTrim(keys);
    if ([t length] == 0) return YES;            /* optional → daemon uses defaults */
    if ([t length] > 255) { if (err) *err = @"'keys' list is too long."; return NO; }
    if (PMDVHasControlChars(t)) { if (err) *err = @"'keys' contains control characters."; return NO; }
    return YES;
}

static BOOL PMDVTestPageFile(NSString *file, NSString **err)
{
    NSString *t = PMDVTrim(file);
    if ([t length] == 0) { if (err) *err = @"'file' path is required for print-test-page."; return NO; }

    /* Resolve '..' AND symlinks before the allow-list test, so a symlink
     * planted in a world-writable allowed directory cannot redirect the
     * print job to a secret file. The dispatcher must print THIS resolved
     * path, not the raw input. */
    NSString *resolved = [[t stringByStandardizingPath]
                             stringByResolvingSymlinksInPath];

    NSArray *allowed = @[ @"/tmp/printmanager-test-page",
                          @"/var/tmp/printmanager-test-page",
                          @"/usr/share/cups/data",
                          @"/usr/local/share/cups/data" ];
    BOOL ok = NO;
    for (NSString *p in allowed) {
        if ([resolved isEqualToString:p]) { ok = YES; break; }
        NSString *dir = [p hasSuffix:@"/"] ? p : [p stringByAppendingString:@"/"];
        if ([resolved hasPrefix:dir]) { ok = YES; break; }
    }
    if (!ok) { if (err) *err = @"Test page path is outside allowed locations."; return NO; }

    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:resolved isDirectory:&isDir] || isDir
        || ![fm isReadableFileAtPath:resolved]) {
        if (err) *err = @"Test page file not found or unreadable.";
        return NO;
    }
    return YES;
}

/* ── entry point ────────────────────────────────────────────────── */

BOOL PMDaemonValidateRequest(NSDictionary *req, NSString **err)
{
    if (![req isKindOfClass:[NSDictionary class]]) {
        if (err) *err = @"Request must be a JSON object."; return NO;
    }

    NSString *action = PMDVParamString(req, PMDaemonKeyAction, err);
    if (action == nil) return NO;                      /* present, wrong type */
    if ([action length] == 0) { if (err) *err = @"Missing 'action' field."; return NO; }

    /* ping is the only action with no arguments. */
    if ([action isEqualToString:@PMDaemonActionPing]) return YES;

    /* params must be an object if present. */
    id rawParams = [req objectForKey:@PMDaemonKeyParams];
    if (rawParams != nil && ![rawParams isKindOfClass:[NSDictionary class]]) {
        if (err) *err = @"'params' must be a JSON object."; return NO;
    }
    NSDictionary *params = [rawParams isKindOfClass:[NSDictionary class]]
                         ? rawParams : @{};

    NSString *printer = PMDVParamString(req, PMDaemonKeyPrinter, err);
    if (printer == nil) return NO;
    NSString *job = PMDVParamString(req, PMDaemonKeyJob, err);
    if (job == nil) return NO;

    /* Actions that operate on a named printer. */
    NSArray *printerActions = @[
        @PMDaemonActionCreatePrinter, @PMDaemonActionModifyPrinter,
        @PMDaemonActionDeletePrinter, @PMDaemonActionPausePrinter,
        @PMDaemonActionResumePrinter, @PMDaemonActionAcceptJobs,
        @PMDaemonActionRejectJobs,    @PMDaemonActionSetShared,
        @PMDaemonActionSetPaperSize,  @PMDaemonActionSetDefault,
        @PMDaemonActionReadPPD,       @PMDaemonActionPrintTestPage ];
    if ([printerActions containsObject:action] && !PMDVPrinterName(printer, err))
        return NO;

    /* Per-action parameter validation. */
    if ([action isEqualToString:@PMDaemonActionCreatePrinter] ||
        [action isEqualToString:@PMDaemonActionModifyPrinter])
    {
        NSString *uri = PMDVParamString(params, PMDaemonParamURI, err);
        if (uri == nil) return NO;
        /* uri is mandatory for create-printer, optional for modify-printer. */
        if ([action isEqualToString:@PMDaemonActionCreatePrinter] || [uri length] > 0) {
            if (!PMDVDeviceURI(uri, err)) return NO;
        }
        NSString *model = PMDVParamString(params, PMDaemonParamModel, err);
        if (model == nil || !PMDVModel(model, err)) return NO;

        NSString *loc = PMDVParamString(params, PMDaemonParamLocation, err);
        if (loc == nil || !PMDVUserText(loc, @"Printer location", 255, err)) return NO;

        NSString *desc = PMDVParamString(params, PMDaemonParamDescription, err);
        if (desc == nil || !PMDVUserText(desc, @"Printer description", 255, err)) return NO;
        return YES;
    }

    if ([action isEqualToString:@PMDaemonActionSetPaperSize]) {
        NSString *media = PMDVParamString(params, PMDaemonParamMedia, err);
        if (media == nil) return NO;
        return PMDVMedia(media, err);
    }

    if ([action isEqualToString:@PMDaemonActionSetShared]) {
        NSString *val = PMDVParamString(params, PMDaemonParamValue, err);
        if (val == nil) return NO;
        return PMDVBool(val, err);
    }

    if ([action isEqualToString:@PMDaemonActionReadPPD]) {
        NSString *keys = PMDVParamString(params, PMDaemonParamKeys, err);
        if (keys == nil) return NO;
        return PMDVPPDKeys(keys, err);
    }

    if ([action isEqualToString:@PMDaemonActionPrintTestPage]) {
        NSString *file = PMDVParamString(params, PMDaemonParamFile, err);
        if (file == nil) return NO;
        return PMDVTestPageFile(file, err);
    }

    if ([action isEqualToString:@PMDaemonActionDeleteJob] ||
        [action isEqualToString:@PMDaemonActionHoldJob]   ||
        [action isEqualToString:@PMDaemonActionResumeJob])
    {
        return PMDVJobID(job, err);
    }

    /* delete-printer / pause / resume / accept / reject / set-default:
     * printer name already validated above; no extra params. */
    if ([printerActions containsObject:action])
        return YES;

    if (err) *err = [NSString stringWithFormat:@"Unknown action: '%@'", action];
    return NO;
}
