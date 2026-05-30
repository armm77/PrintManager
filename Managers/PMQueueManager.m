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
        _privilegedHelperClient        = [[PMPrivilegedHelperClient alloc] init];
        _writePrivilegeModeOverride    = PMCommandPrivilegeModeNone;
        _hasWritePrivilegeModeOverride = NO;
    }
    return self;
}

/* ── PMWritableManager ───────────────────────────────────────────── */

- (BOOL)writeOperationsEnabled
{
#ifdef PM_ENABLE_CUPS_WRITES
    return (PM_ENABLE_CUPS_WRITES != 0);
#else
    return NO;
#endif
}

- (PMCommandPrivilegeMode)writePrivilegeMode
{
    if (_hasWritePrivilegeModeOverride) return _writePrivilegeModeOverride;
#if defined(PM_CUPS_USE_SUDO) && PM_CUPS_USE_SUDO
    return PMCommandPrivilegeModeSudo;
#elif defined(PM_CUPS_USE_PKEXEC) && PM_CUPS_USE_PKEXEC
    return PMCommandPrivilegeModePkexec;
#else
    return PMCommandPrivilegeModeNone;
#endif
}

- (void)setWritePrivilegeModeOverride:(PMCommandPrivilegeMode)mode
{
    _writePrivilegeModeOverride    = mode;
    _hasWritePrivilegeModeOverride = YES;
    [_privilegedHelperClient setPrivilegeMode:mode];
}

- (void)clearWritePrivilegeModeOverride
{
    _writePrivilegeModeOverride    = PMCommandPrivilegeModeNone;
    _hasWritePrivilegeModeOverride = NO;
    [_privilegedHelperClient setPrivilegeMode:[self writePrivilegeMode]];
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
 *        Con helper: app → NSTask → helper → NSTask → subprocess (2 forks)
 *
 * AHORA: IPP_OP_CANCEL_JOB / IPP_OP_HOLD_JOB / IPP_OP_RELEASE_JOB
 *        Flujo: app → cupsDoRequest → cupsd socket (0 forks)
 *
 * No requieren root — cualquier usuario puede operar sus propios jobs.
 * El #if PM_USE_PRIVILEGED_HELPER se mantiene para compatibilidad con
 * builds que aún usan el helper (se eliminará en el paso del helper).
 * ─────────────────────────────────────────────────────────────── */

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error
{
    if (![self validateJobID:jobID error:error]) return NO;

    NSInteger numericID = [jobID integerValue];

#if PM_USE_PRIVILEGED_HELPER
    [_privilegedHelperClient setPrivilegeMode:PMCommandPrivilegeModeNone];
    return [_privilegedHelperClient deleteJobWithID:
        [jobID stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                              error:error];
#endif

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

#if PM_USE_PRIVILEGED_HELPER
    [_privilegedHelperClient setPrivilegeMode:PMCommandPrivilegeModeNone];
    return [_privilegedHelperClient holdJobWithID:
        [jobID stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                            error:error];
#endif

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

#if PM_USE_PRIVILEGED_HELPER
    [_privilegedHelperClient setPrivilegeMode:PMCommandPrivilegeModeNone];
    return [_privilegedHelperClient resumeJobWithID:
        [jobID stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                              error:error];
#endif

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
