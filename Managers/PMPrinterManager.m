/*
   Project: PrintManager
   Module:  PMPrinterManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrinterManager.h"
#import "PMPrivilegedHelperClient.h"
#import "PMCUPSClient.h"
#import "PMPrinterManagerDelegate.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMErrorDomain.h"
#import "../Helpers/printmanagerd/PMPlatform.h"
#include <unistd.h>

@implementation PMPrinterManager

@synthesize delegate = _delegate;

/* ── Private delegate helpers ──────────────────────────────────────
 * The delegate updates windows, which only the main thread may do, while
 * the write operations are usually called from a background queue. */

- (void)notifyDelegateOperation:(NSString *)operation
                      succeeded:(BOOL)succeeded
                          error:(NSError *)error
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self notifyDelegateOperation:operation succeeded:succeeded error:error];
        });
        return;
    }
    if (_delegate && [_delegate respondsToSelector:
            @selector(printerManager:didCompleteOperation:succeeded:error:)])
        [_delegate printerManager:self
             didCompleteOperation:operation
                        succeeded:succeeded
                            error:error];
}

/* ── Init ────────────────────────────────────────────────────────── */

- (instancetype)init
{
    self = [super init];
    if (self) {
        _privilegedHelperClient = [[PMPrivilegedHelperClient alloc] init];
    }
    return self;
}


/* ── Private helpers ─────────────────────────────────────────────── */

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMPrinterManagerErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:
                               NSLocalizedString(description ? description : @"Unknown CUPS error", nil)
                               forKey:NSLocalizedDescriptionKey]];
}

- (BOOL)validatePrinterName:(NSString *)name error:(NSError **)error
{
    NSString *trimmed = [name stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed length] == 0) {
        if (error) *error = [self errorWithCode:20
            description:@"Printer name is required."];
        return NO;
    }
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-@"];
    if ([trimmed rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        if (error) *error = [self errorWithCode:21
            description:@"Printer name contains unsupported characters. "
                         "Use letters, numbers, dot, underscore, dash or @."];
        return NO;
    }
    return YES;
}

/* ── Write operations ────────────────────────────────────────────── */

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;

    NSString *trimmedURI = [deviceURI stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmedURI length] == 0) {
        if (error) *error = [self errorWithCode:22 description:@"Device URI is required."];
        return NO;
    }
    NSString *trimmedModel = [model stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    /* Routed through the daemon, which revalidates every field server-side
     * before touching CUPS. */
    BOOL daemonOK = [_privilegedHelperClient createPrinterWithName:name
                                                        deviceURI:trimmedURI
                                                            model:trimmedModel
                                                         location:location
                                               printerDescription:printerDescription
                                                            error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Create Printer", @"Privilege operation create printer")
                        succeeded:daemonOK
                            error:(error ? *error : nil)];
    return daemonOK;
}

- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;

    NSString *trimmedURI = [deviceURI stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *trimmedModel = [model stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    /* Routed through the daemon, which revalidates every field server-side. */
    BOOL daemonOK = [_privilegedHelperClient modifyPrinterWithName:name
                                                        deviceURI:trimmedURI
                                                            model:trimmedModel
                                                         location:location
                                               printerDescription:printerDescription
                                                            error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Modify Printer", @"Privilege operation modify printer")
                        succeeded:daemonOK
                            error:(error ? *error : nil)];
    return daemonOK;
}

- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient deletePrinterWithName:name error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Delete Printer", @"Privilege operation delete printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)pausePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient pausePrinterWithName:name error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Pause Printer", @"Privilege operation pause printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)resumePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient resumePrinterWithName:name error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Resume Printer", @"Privilege operation resume printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient setPrinterWithName:name
                                           acceptingJobs:accepting
                                                   error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Printer Accepting Jobs", @"Privilege operation set accepting")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name shared:(BOOL)shared error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient setPrinterWithName:name
                                                  shared:shared
                                                   error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Printer Shared", @"Privilege operation set shared")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name paperSize:(NSString *)mediaFlag error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    if ([mediaFlag length] == 0) return YES;
    /* No dedicated wrapper for set-paper-size — use the generic dispatch. */
    return [_privilegedHelperClient dispatchArguments:
        [NSArray arrayWithObjects:@"set-paper-size",
            @"--name", name, @"--media", mediaFlag, nil]
                                                error:error];
}

- (NSDictionary *)readPPDForPrinterName:(NSString *)name
{
    return [_privilegedHelperClient readPPDForPrinter:name error:nil];
}

- (NSArray *)readPPDOptionsForPrinterName:(NSString *)name
{
    return [_privilegedHelperClient readPPDOptionsForPrinter:name error:nil];
}

- (BOOL)setPrinterWithName:(NSString *)name
                   options:(NSDictionary *)options
                     error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    if (![options count]) return YES;   /* nothing to apply */
    BOOL ok = [_privilegedHelperClient setPrinterOptions:options
                                              forPrinter:name
                                                   error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Printer Options", @"Set printer options operation")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;
    /* No dedicated wrapper for set-default — use the generic dispatch. */
    BOOL ok = [_privilegedHelperClient dispatchArguments:
        [NSArray arrayWithObjects:@"set-default", @"--name", name, nil]
                                                   error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Default Printer", @"Privilege operation set default printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

/* ── Test page ───────────────────────────────────────────────────── */

- (NSString *)generatedTemporaryTestPagePathForPrinter:(NSString *)printerName
{
    NSString *tmpDir = NSTemporaryDirectory();
    if ([tmpDir length] == 0) tmpDir = @"/tmp";

    NSString *safe = [printerName stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([safe length] == 0) safe = @"printer";

    NSString *fileName = [NSString stringWithFormat:
        @"printmanager-test-page-%@-%d.txt", safe, (int)getpid()];
    NSString *path = [tmpDir stringByAppendingPathComponent:fileName];

    NSString *content = [NSString stringWithFormat:
        @"PrintManager Test Page\nPrinter: %@\n"
         "Generated by PrintManager for CUPS test-page validation.\n"
         "This file may be safely deleted after the print job is submitted.\n",
         safe];

    if (![content writeToFile:path atomically:YES
                     encoding:NSUTF8StringEncoding error:nil])
        return nil;
    return path;
}

- (NSString *)firstExistingTestPagePathForPrinter:(NSString *)printerName
{
    NSArray *candidates = [NSArray arrayWithObjects:
        /* Fedora / RHEL */
        @PM_CUPS_DATADIR "/data/testprint",
        @PM_CUPS_DATADIR "/data/default-testpage.pdf",
        /* Debian / Ubuntu */
        @PM_CUPS_DATADIR "/data/testprint.ps",
        @PM_CUPS_DATADIR "/data/testprint.pdf",
        /* Generic fallbacks */
        @PM_CUPS_DATADIR "/data/default-testpage.ps",
        @PM_CUPS_DATADIR "/data/default.ps",
        nil];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in candidates) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:path isDirectory:&isDir] && !isDir)
            return path;
    }
    return [self generatedTemporaryTestPagePathForPrinter:printerName];
}

- (BOOL)printTestPageForPrinter:(NSString *)name error:(NSError **)error
{
    if (![self validatePrinterName:name error:error]) return NO;

    NSString *testPage = [self firstExistingTestPagePathForPrinter:name];
    if ([testPage length] == 0) {
        if (error) *error = [self errorWithCode:PMPrinterErrorTestPageNotFound
            description:@"No CUPS test page file found and PrintManager "
                         "could not create a temporary test page."];
        return NO;
    }

    NSString *title = [NSString stringWithFormat:
                       @"PrintManager Test Page — %@", name];
    BOOL ok = [[PMCUPSClient sharedClient] printFile:testPage
                                          toprinter:name
                                              title:title
                                              error:error];

    [self notifyDelegateOperation:
        NSLocalizedString(@"Print Test Page", @"Privilege operation print test page")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

@end
