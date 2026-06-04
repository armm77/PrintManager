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
#import "PMPrivilegedHelperClient.h"
#import "PMQueueManagerDelegate.h"
#import "../Models/PMPrintJob.h"
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"

@implementation PMQueueManager

@synthesize delegate = _delegate;

/* ── Private helpers ─────────────────────────────────────────────── */

- (void)notifyDelegateJobsUpdated:(NSArray *)jobs
                       forPrinter:(NSString *)printerName
                            error:(NSError *)error
{
    if (_delegate && [_delegate respondsToSelector:
            @selector(queueManager:didUpdateJobs:forPrinter:error:)])
        [_delegate queueManager:self
                didUpdateJobs:jobs
                   forPrinter:printerName
                        error:error];
}

- (void)notifyDelegateOperation:(NSString *)operation
                          jobID:(NSString *)jobID
                      succeeded:(BOOL)succeeded
                          error:(NSError *)error
{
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
                               (description ? description : @"CUPS queue error")
                               forKey:NSLocalizedDescriptionKey]];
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

/* ── PMWritableManager ───────────────────────────────────────────── */

- (BOOL)writeOperationsEnabled
{
    /* The daemon (printmanagerd) is the privileged write backend. */
    return YES;
}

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

/* ── MÓDULO QUEUE — jobsForPrinter migrado a PMCUPSClient ───────────
 *
 * ANTES: lpstat -o <printer>  (1 subprocess, parseo incompleto)
 *        Campos faltantes: título real, estado detallado, fecha
 *
 * AHORA: cupsGetJobs2()  (IPC directo, structs cups_job_t completos)
 *        Campos disponibles: id, dest, user, title, format, state,
 *                            size, priority, completed_time
 *
 * La firma pública es sincrónica — PMQueueController ya llama este
 * método desde un hilo de fondo vía NSThread/GCD.
 * ─────────────────────────────────────────────────────────────── */

- (NSArray *)jobsForPrinter:(NSString *)printerName
                      error:(NSError * _Nullable * _Nullable)error
{
    NSArray *jobs = [[PMCUPSClient sharedClient]
                     getJobsForPrinter:printerName error:error];

    if (!jobs) {
        if (error && !*error)
            *error = [self errorWithCode:PMQueueErrorCommandNotFound
                description:@"Cannot connect to CUPS daemon."];
        jobs = [NSArray array];
    }

    [self notifyDelegateJobsUpdated:jobs
                         forPrinter:(printerName ? printerName : @"")
                              error:(error ? *error : nil)];
    return jobs;
}

/* ── MÓDULO QUEUE — write ops migradas a PMCUPSClient ───────────────
 *
 * ANTES: cancel <jobid>  /  lp -i <jobid> -H hold/resume
 *        Flujo: app → NSTask → subprocess (1 fork por operación)
 *        (legacy helper path: app → NSTask → helper → subprocess — removed)
 *
 * AHORA: IPP_OP_CANCEL_JOB / IPP_OP_HOLD_JOB / IPP_OP_RELEASE_JOB
 *        Flujo: app → cupsDoRequest → cupsd socket (0 forks)
 *
 * No requieren root — cualquier usuario puede operar sus propios jobs,
 * por lo que estas operaciones van directas a libcups sin pasar por el
 * daemon de privilegio.
 * ─────────────────────────────────────────────────────────────── */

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
