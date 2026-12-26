/*
   Project: PrintManager
   Module:  PMQueueManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMQueueManager.h"
#import "PMCUPSClient.h"
#import "PMQueueManagerDelegate.h"
#import "../Models/PMPrintJob.h"
#import "../Models/PMErrorDomain.h"

@implementation PMQueueManager

@synthesize delegate = _delegate;

/* ── Private helpers ───────────────────────────────────────────────
 * The delegate updates windows, which only the main thread may do, while
 * jobs are held and resumed from a background queue. */

- (void)notifyDelegateOperation:(NSString *)operation
                          jobID:(NSString *)jobID
                      succeeded:(BOOL)succeeded
                          error:(NSError *)error
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self notifyDelegateOperation:operation jobID:jobID
                                succeeded:succeeded error:error];
        });
        return;
    }
    if (_delegate && [_delegate respondsToSelector:
            @selector(queueManager:didCompleteOperation:jobID:succeeded:error:)])
        [_delegate queueManager:self
            didCompleteOperation:operation
                           jobID:jobID
                       succeeded:succeeded
                           error:error];
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMQueueManagerErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:
                               NSLocalizedString(description ? description : @"CUPS queue error", nil)
                               forKey:NSLocalizedDescriptionKey]];
}

/* ── Init ────────────────────────────────────────────────────────── */


/* ── Validation ──────────────────────────────────────────────────── */

- (BOOL)validateJobID:(NSString *)jobID error:(NSError **)error
{
    NSString *t = [jobID stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t length] == 0) {
        if (error) *error = [self errorWithCode:20
            description:@"Job ID is empty or invalid."];
        return NO;
    }
    /* IPP operations require a numeric job ID */
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
    if ([t rangeOfCharacterFromSet:[digits invertedSet]].location != NSNotFound) {
        if (error) *error = [self errorWithCode:21
            description:@"Job ID must be numeric."];
        return NO;
    }
    return YES;
}

/* Any user can cancel, hold and resume their own jobs, so these go straight
 * to CUPS, without printmanagerd. */

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error
{
    if (![self validateJobID:jobID error:error]) return NO;

    NSInteger numericID = [jobID integerValue];
    BOOL ok = [[PMCUPSClient sharedClient] cancelJobWithID:numericID error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Delete Print Job", @"Privilege operation delete print job")
                            jobID:jobID
                        succeeded:ok
                            error:(error ? *error : nil)];
    return ok;
}

- (BOOL)holdJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error
{
    if (![self validateJobID:jobID error:error]) return NO;

    NSInteger numericID = [jobID integerValue];
    BOOL ok = [[PMCUPSClient sharedClient] setJobID:numericID held:YES error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Hold Print Job", @"Privilege operation hold print job")
                            jobID:jobID
                        succeeded:ok
                            error:(error ? *error : nil)];
    return ok;
}

- (BOOL)resumeJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error
{
    if (![self validateJobID:jobID error:error]) return NO;

    NSInteger numericID = [jobID integerValue];
    BOOL ok = [[PMCUPSClient sharedClient] setJobID:numericID held:NO error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Resume Print Job", @"Privilege operation resume print job")
                            jobID:jobID
                        succeeded:ok
                            error:(error ? *error : nil)];
    return ok;
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

@end
