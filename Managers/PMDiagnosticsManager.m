/*
   Project: PrintManager
   Module:  PMDiagnosticsManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMDiagnosticsManager.h"
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"

@implementation PMDiagnosticsManager

- (NSString *)pathForExecutableNamed:(NSString *)name
{
    if (![name length]) return nil;

    NSArray *paths = [NSArray arrayWithObjects:
        /* First: FreeBSD has its own lp in /usr/bin, and CUPS goes here. */
        @"/usr/local/bin",
        @"/usr/local/sbin",
        @"/usr/bin",
        @"/usr/sbin",
        @"/bin",
        @"/sbin",
        @"/usr/NextSpace/bin",
        @"/usr/local/NextSpace/bin",
        @"/Developer/Tools",
        nil];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSEnumerator *enumerator = [paths objectEnumerator];
    NSString *directory = nil;
    while ((directory = [enumerator nextObject])) {
        NSString *candidate = [directory stringByAppendingPathComponent:name];
        if ([fm isExecutableFileAtPath:candidate]) {
            return candidate;
        }
    }

    return nil;
}

- (BOOL)resourceExistsInMainBundle:(NSString *)resourceName
{
    if (![resourceName length]) return NO;

    NSBundle *bundle = [NSBundle mainBundle];
    NSString *resourcePath = [bundle resourcePath];
    if (![resourcePath length]) return NO;

    NSString *candidate = [resourcePath stringByAppendingPathComponent:resourceName];
    return [[NSFileManager defaultManager] fileExistsAtPath:candidate];
}

- (void)appendExecutable:(NSString *)name toSummary:(NSMutableString *)summary
{
    NSString *path = [self pathForExecutableNamed:name];
    [summary appendFormat:@"%@: %@\n", name, path ? path : @"not found"];
}

- (void)appendResource:(NSString *)name toSummary:(NSMutableString *)summary
{
    [summary appendFormat:@"%@: %@\n", name, [self resourceExistsInMainBundle:name] ? @"yes" : @"no"];
}

- (NSString *)environmentDiagnosticsSummary
{
    NSMutableString *summary = [NSMutableString string];
    NSBundle *bundle = [NSBundle mainBundle];
    NSProcessInfo *processInfo = [NSProcessInfo processInfo];

    [summary appendString:@"PrintManager diagnostics\n\n"];
    [summary appendFormat:@"Process name: %@\n", [processInfo processName]];
    [summary appendFormat:@"User: %@\n", NSUserName()];
    [summary appendFormat:@"Home: %@\n", NSHomeDirectory()];
    [summary appendFormat:@"Bundle path: %@\n", [bundle bundlePath]];
    [summary appendFormat:@"Resource path: %@\n", [bundle resourcePath]];
    [summary appendString:@"\nCUPS commands:\n"];
    [self appendExecutable:@"lpstat" toSummary:summary];
    [self appendExecutable:@"lpinfo" toSummary:summary];
    [self appendExecutable:@"lpadmin" toSummary:summary];
    [self appendExecutable:@"lp" toSummary:summary];
    [self appendExecutable:@"cancel" toSummary:summary];
    [self appendExecutable:@"cupsenable" toSummary:summary];
    [self appendExecutable:@"cupsdisable" toSummary:summary];

    [summary appendString:@"\nPrivileged backend (printmanagerd):\n"];
    {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *daemonPath = @PM_DAEMON_PATH;
        NSString *socketPath = @PM_DAEMON_SOCKET_PATH;
        [summary appendFormat:@"daemon binary: %@: %@\n", daemonPath,
            [fm isExecutableFileAtPath:daemonPath] ? @"executable" : @"not installed"];
        [summary appendFormat:@"socket: %@: %@\n", socketPath,
            [fm fileExistsAtPath:socketPath] ? @"present" : @"not present"];
    }

    [summary appendString:@"\nExpected GORM resources:\n"];
    [self appendResource:@"PrintManager.gorm" toSummary:summary];
    [self appendResource:@"Printers.gorm" toSummary:summary];
    [self appendResource:@"CreatePrinter.gorm" toSummary:summary];
    [self appendResource:@"ModifyPrinter.gorm" toSummary:summary];
    [self appendResource:@"Queue.gorm" toSummary:summary];

    [summary appendString:@"\nExpected image resources:\n"];
    [self appendResource:@"create.tiff" toSummary:summary];
    [self appendResource:@"modify.tiff" toSummary:summary];
    [self appendResource:@"queue.tiff" toSummary:summary];
    [self appendResource:@"pause.tiff" toSummary:summary];
    [self appendResource:@"continue.tiff" toSummary:summary];
    [self appendResource:@"delete.tiff" toSummary:summary];
    [self appendResource:@"test.tiff" toSummary:summary];

    return summary;
}

@end
