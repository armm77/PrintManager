/*
   Project: PrintManager
   Module:  PMPrivilegedHelperClient
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrivilegedHelperClient.h"
#import "PMHelperConnection.h"
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"

@implementation PMPrivilegedHelperClient

- (instancetype)init
{
    self = [super init];
    if (self) {
        _connection = nil;
    }
    return self;
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMPrivilegedHelperClientErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:
                               (description ? description : @"Privileged operation error")
                                                                forKey:NSLocalizedDescriptionKey]];
}

- (PMHelperConnection *)connection
{
    if (!_connection)
        _connection = [[PMHelperConnection alloc] init];
    return (PMHelperConnection *)_connection;
}

- (void)addOptionalString:(NSString *)value
                     flag:(NSString *)flag
              toArguments:(NSMutableArray *)arguments
{
    NSString *trimmed = [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed length] == 0) return;
    [arguments addObject:flag];
    [arguments addObject:trimmed];
}

- (NSDictionary *)readPPDForPrinter:(NSString *)name
                              error:(NSError **)error
{
    NSError *connError = nil;
    NSDictionary *response = [[self connection] sendAction:@PMDaemonActionReadPPD
                                                   printer:name
                                                    params:nil
                                                     error:&connError];

    if (!response || ![[response objectForKey:@"ok"] boolValue]) {
        if (error) *error = connError;
#ifdef DEBUG
        NSLog(@"[readPPD] daemon error: %@", [connError localizedDescription]);
#endif
        return [NSDictionary dictionary];
    }

    NSDictionary *data = [response objectForKey:@"data"];
    if (![data isKindOfClass:[NSDictionary class]]) return [NSDictionary dictionary];
    return data;
}

/* ── argv → JSON dispatch ──────────────────────────────────────────
 * Each operation builds an argument array of the form
 *   @[action, @"--name", name, @"--flag", value, ...]
 * which this method converts into the daemon's JSON request and sends
 * over the socket via PMHelperConnection.
 * ─────────────────────────────────────────────────────────────────── */
- (BOOL)dispatchArguments:(NSArray *)arguments error:(NSError **)error
{
#ifdef DEBUG
    NSLog(@"[Daemon] args=%@", [arguments componentsJoinedByString:@" "]);
#endif
    if ([arguments count] == 0) {
        if (error) *error = [self errorWithCode:1 description:@"Empty arguments array"];
        return NO;
    }

    NSString *action  = [arguments objectAtIndex:0];
    NSString *printer = nil;
    NSString *job     = nil;
    NSMutableDictionary *params = [NSMutableDictionary dictionary];

    for (NSUInteger i = 1; i + 1 < [arguments count]; i += 2) {
        NSString *flag = [arguments objectAtIndex:i];
        NSString *val  = [arguments objectAtIndex:i + 1];

        if ([flag isEqualToString:@"--name"])             printer                          = val;
        else if ([flag isEqualToString:@"--job"])         job                              = val;
        else if ([flag isEqualToString:@"--uri"])         params[@PMDaemonParamURI]         = val;
        else if ([flag isEqualToString:@"--model"])       params[@PMDaemonParamModel]       = val;
        else if ([flag isEqualToString:@"--location"])    params[@PMDaemonParamLocation]    = val;
        else if ([flag isEqualToString:@"--description"]) params[@PMDaemonParamDescription] = val;
        else if ([flag isEqualToString:@"--media"])       params[@PMDaemonParamMedia]       = val;
        else if ([flag isEqualToString:@"--value"])       params[@PMDaemonParamValue]       = val;
        else if ([flag isEqualToString:@"--file"])        params[@PMDaemonParamFile]        = val;
        else if ([flag isEqualToString:@"--keys"])        params[@PMDaemonParamKeys]        = val;
    }

    NSDictionary *response;
    if ([job length] > 0)
        response = [[self connection] sendAction:action job:job error:error];
    else
        response = [[self connection] sendAction:action
                                         printer:printer
                                          params:([params count] > 0 ? params : nil)
                                           error:error];

    if (!response) return NO;   /* error already set by PMHelperConnection */
    return [[response objectForKey:@"ok"] boolValue];
}

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:
        @"create-printer", @"--name", name, @"--uri", deviceURI, nil];
    [self addOptionalString:model              flag:@"--model"       toArguments:arguments];
    [self addOptionalString:location           flag:@"--location"    toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"--description" toArguments:arguments];
    return [self dispatchArguments:arguments error:error];
}

- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:
        @"modify-printer", @"--name", name, nil];
    [self addOptionalString:deviceURI          flag:@"--uri"         toArguments:arguments];
    [self addOptionalString:model              flag:@"--model"       toArguments:arguments];
    [self addOptionalString:location           flag:@"--location"    toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"--description" toArguments:arguments];
    return [self dispatchArguments:arguments error:error];
}

- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"delete-printer", @"--name", name, nil] error:error];
}

- (BOOL)pausePrinterWithName:(NSString *)name error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"pause-printer", @"--name", name, nil] error:error];
}

- (BOOL)resumePrinterWithName:(NSString *)name error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"resume-printer", @"--name", name, nil] error:error];
}

- (BOOL)setPrinterWithName:(NSString *)name
             acceptingJobs:(BOOL)accepting
                     error:(NSError **)error
{
    NSString *action = accepting ? @"accept-jobs" : @"reject-jobs";
    return [self dispatchArguments:
        [NSArray arrayWithObjects:action, @"--name", name, nil] error:error];
}

- (BOOL)setPrinterWithName:(NSString *)name
                    shared:(BOOL)shared
                     error:(NSError **)error
{
    NSString *value = shared ? @"true" : @"false";
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"set-shared", @"--name", name, @"--value", value, nil]
                             error:error];
}

- (BOOL)printTestPageForPrinter:(NSString *)name
                       filePath:(NSString *)filePath
                          error:(NSError **)error
{
    return [self dispatchArguments:[NSArray arrayWithObjects:
        @"print-test-page", @"--name", name, @"--file", filePath, nil] error:error];
}

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"delete-job", @"--job", jobID, nil] error:error];
}

- (BOOL)holdJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"hold-job", @"--job", jobID, nil] error:error];
}

- (BOOL)resumeJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self dispatchArguments:
        [NSArray arrayWithObjects:@"resume-job", @"--job", jobID, nil] error:error];
}

- (NSArray *)readPPDOptionsForPrinter:(NSString *)name
                                error:(NSError **)error
{
    /* Request only the special "options" key so the daemon parses every
     * *OpenUI group and skips the lightweight scalar-key path. */
    NSDictionary *params = [NSDictionary dictionaryWithObject:@"options"
                                                       forKey:@PMDaemonParamKeys];
    NSError *connError = nil;
    NSDictionary *response = [[self connection] sendAction:@PMDaemonActionReadPPD
                                                   printer:name
                                                    params:params
                                                     error:&connError];
    if (!response || ![[response objectForKey:@"ok"] boolValue]) {
        if (error) *error = connError;
#ifdef DEBUG
        NSLog(@"[readPPDOptions] daemon error: %@", [connError localizedDescription]);
#endif
        return [NSArray array];
    }
    NSDictionary *data = [response objectForKey:@"data"];
    if (![data isKindOfClass:[NSDictionary class]]) return [NSArray array];
    NSArray *opts = [data objectForKey:@"options"];
    return [opts isKindOfClass:[NSArray class]] ? opts : [NSArray array];
}

- (BOOL)setPrinterOptions:(NSDictionary *)options
               forPrinter:(NSString *)name
                    error:(NSError **)error
{
    if (![options isKindOfClass:[NSDictionary class]] || [options count] == 0)
        return YES;   /* nothing to apply */

    /* modify-printer accepts an "options" dict and applies each pair to the
     * PPD default + lpoptions. Sent as a nested params value (dispatchArguments:
     * only models flat --flag value pairs). Literal "options" key avoids any
     * dependency on the PMDaemonParamOptions macro in this file. */
    NSDictionary *params = [NSDictionary dictionaryWithObject:options
                                                       forKey:@"options"];
    NSDictionary *response = [[self connection] sendAction:@PMDaemonActionModifyPrinter
                                                   printer:name
                                                    params:params
                                                     error:error];
    if (!response) return NO;
    return [[response objectForKey:@"ok"] boolValue];
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_connection release];
    [super dealloc];
#endif
}

@end
