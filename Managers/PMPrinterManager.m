#import "PMPrinterManager.h"
#import "PMCommandRunner.h"
#import "PMCommandResult.h"
#import "PMPrivilegedHelperClient.h"
#import "PMCUPSPathResolver.h"
#import "PMCUPSClient.h"
#import "PMPrinterManagerDelegate.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMDevice.h"
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"
#include <unistd.h>

@implementation PMPrinterManager

@synthesize delegate = _delegate;

/* ── Private delegate helpers ────────────────────────────────────── */

- (void)notifyDelegateOperation:(NSString *)operation
                      succeeded:(BOOL)succeeded
                          error:(NSError *)error
{
    if (_delegate && [_delegate respondsToSelector:
            @selector(printerManager:didCompleteOperation:succeeded:error:)])
        [_delegate printerManager:self
             didCompleteOperation:operation
                        succeeded:succeeded
                            error:error];
}

- (void)notifyDelegatePrintersUpdated:(NSArray *)printers error:(NSError *)error
{
    if (_delegate && [_delegate respondsToSelector:
            @selector(printerManager:didUpdatePrinters:error:)])
        [_delegate printerManager:self
               didUpdatePrinters:printers
                           error:error];
}

- (void)notifyDelegateDevicesUpdated:(NSArray *)devices
                              models:(NSArray *)models
                               error:(NSError *)error
{
    if (_delegate && [_delegate respondsToSelector:
            @selector(printerManager:didUpdateDevices:models:error:)])
        [_delegate printerManager:self
                 didUpdateDevices:devices
                           models:models
                            error:error];
}

/* ── Init ────────────────────────────────────────────────────────── */

- (instancetype)init
{
    self = [super init];
    if (self) {
        _commandRunner          = [[PMCommandRunner alloc] init];
        _privilegedHelperClient = [[PMPrivilegedHelperClient alloc] init];
        _writePrivilegeModeOverride    = PMCommandPrivilegeModeNone;
        _hasWritePrivilegeModeOverride = NO;
    }
    return self;
}

/* ── PMWritableManager ───────────────────────────────────────────── */

- (BOOL)writeOperationsEnabled
{
#if PM_USE_DAEMON
    /* The daemon (printmanagerd) IS the privileged write path: mutations
     * run as root inside it, after server-side validation. So when the
     * daemon backend is built, administrative writes are enabled.
     * PM_ENABLE_CUPS_WRITES only ever gated the legacy *in-process*
     * lpadmin/sudo path, which is what was unsafe to leave on. */
    return YES;
#elif defined(PM_ENABLE_CUPS_WRITES)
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

- (NSString *)writePrivilegeModeName
{
    PMCommandPrivilegeMode mode = [self writePrivilegeMode];
    if (mode == PMCommandPrivilegeModeSudo)   return @"sudo";
    if (mode == PMCommandPrivilegeModePkexec) return @"pkexec";
    return @"none";
}

/* ── Private helpers ─────────────────────────────────────────────── */

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMPrinterManagerErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:
                               (description ? description : @"Unknown CUPS error")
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

- (BOOL)ensureAdminOperationsAllowedWithError:(NSError **)error
{
    if ([self writeOperationsEnabled]) return YES;
    if (error) *error = [self errorWithCode:30
        description:@"CUPS administrative operations are disabled at compile time. "
                     "Rebuild with PM_ENABLE_CUPS_WRITES=1."];
    return NO;
}

- (void)addOptionalString:(NSString *)value
                     flag:(NSString *)flag
             toArguments:(NSMutableArray *)arguments
{
    NSString *t = [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t length] == 0) return;
    [arguments addObject:flag];
    [arguments addObject:t];
}

/* ── MÓDULO LISTADO — migrado a PMCUPSClient ─────────────────────
 *
 * ANTES: lpstat -p -d -v -a -l  (1 subprocess, parseo frágil de texto)
 * AHORA: cupsGetDests2()         (IPC directo, structs tipados)
 *
 * Ganancia:
 *   - Sin fork/exec
 *   - Sin parseo de texto sensible al locale
 *   - Todos los campos (state, uri, description, location, shared,
 *     accepting, default) en una sola llamada
 * ─────────────────────────────────────────────────────────────── */

- (NSArray *)availablePrintersWithError:(NSError **)error
{
    NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:error];

    /* getPrintersWithError: returns nil only on connection failure,
     * empty array when no printers are configured. */
    if (!printers) {
        /* Fallback message consistent with old error codes. */
        if (error && !*error)
            *error = [self errorWithCode:PMPrinterErrorLpstatNotFound
                description:@"Cannot connect to CUPS daemon."];
        printers = [NSArray array];
    }

    [self notifyDelegatePrintersUpdated:printers
                                  error:(error ? *error : nil)];
    return printers;
}

/* ANTES: lpstat -d  (1 subprocess, parseo de texto)
 * AHORA: cupsGetDests2() ya devuelve is_default en cada dest —
 *        extraemos el nombre del printer marcado como default.        */

- (NSString *)defaultPrinterNameWithError:(NSError **)error
{
    NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:error];
    for (PMPrinter *p in printers) {
        if ([p isDefaultPrinter]) return [p name];
    }
    return nil;
}

/* ANTES: lpinfo -v  (1 subprocess, parseo de texto)
 * AHORA: IPP_OP_CUPS_GET_DEVICES via PMCUPSClient (IPC directo)
 *
 * La firma pública es sincrónica para mantener compatibilidad con
 * PMPrinterFormController que llama este método desde un hilo de fondo.
 * Internamente bloqueamos hasta que el completion block regrese.       */

- (NSArray *)availableDevicesWithError:(NSError **)error
{
    /* MUST be called from a background thread — loadDevicesWithCompletion:
     * always delivers its completion block on the main thread.  Blocking
     * the main thread here with a semaphore would deadlock. */
    NSAssert(![NSThread isMainThread],
             @"availableDevicesWithError: must not be called from the main thread");

    __block NSArray  *result     = nil;
    __block NSError  *blockError = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    [[PMCUPSClient sharedClient] loadDevicesWithCompletion:
        ^(NSArray *devices, NSError *err) {
            result     = devices;
            blockError = err;
            dispatch_semaphore_signal(sem);
        }];

    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
#if !__has_feature(objc_arc)
    dispatch_release(sem);
#endif
    if (error && blockError) *error = blockError;
    return result ? result : [NSArray array];
}

/* ANTES: lpinfo -m  (1 subprocess, 3-15 s de espera)
 * AHORA: IPP_OP_CUPS_GET_PPDS via PMCUPSClient con caché en memoria
 *
 * La firma sincrónica se mantiene para compatibilidad con el hilo de
 * fondo existente en PMPrinterFormController._backgroundLoadCreatePrinterData.
 * La caché hace que la segunda llamada (y siguientes) sea instantánea. */

- (NSArray *)availableDriverModelsWithError:(NSError **)error
{
    /* MUST be called from a background thread — loadModelsProgressively:
     * always delivers its completion block on the main thread.  Blocking
     * the main thread here with a semaphore would deadlock. */
    NSAssert(![NSThread isMainThread],
             @"availableDriverModelsWithError: must not be called from the main thread");

    __block NSArray  *result     = nil;
    __block NSError  *blockError = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    [[PMCUPSClient sharedClient] loadModelsProgressively:nil
        completion:^(NSArray *models, NSError *err, BOOL fromCache) {
            result     = models;
            blockError = err;
            dispatch_semaphore_signal(sem);
        }];

    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
#if !__has_feature(objc_arc)
    dispatch_release(sem);
#endif
    if (error && blockError) *error = blockError;
    return result ? result : [NSArray array];
}

/* ── Métodos legacy internos eliminados ──────────────────────────
 *
 * Los métodos privados siguientes se eliminan porque su lógica
 * está ahora consolidada en PMCUPSClient.getPrintersWithError:
 *
 *   -mergeDeviceURIsIntoPrinters:error:      (reemplazado por cupsGetDests2)
 *   -mergePrinterDetailsIntoPrinters:        (reemplazado por cupsGetDests2)
 *   -mergeAcceptingStatesIntoPrinters:       (reemplazado por cupsGetDests2)
 *
 * No se exponen en el header — eliminación segura.
 * ─────────────────────────────────────────────────────────────── */

/* ── Write operations (sin cambios — módulos siguientes) ─────────── */

- (BOOL)runCUPSCommand:(NSString *)commandPath
             arguments:(NSArray *)arguments
         privilegeMode:(PMCommandPrivilegeMode)privilegeMode
                 error:(NSError * _Nullable * _Nullable)error
{
    if ([commandPath length] == 0) {
        if (error) *error = [self errorWithCode:31
            description:@"Required CUPS command was not found."];
        return NO;
    }
    PMCommandResult *result = [_commandRunner runCommand:commandPath
                                               arguments:arguments
                                           privilegeMode:privilegeMode
                                                   error:error];
    if (!result) return NO;
    if ([result terminationStatus] != 0) {
        NSString *message = [[result standardError] length] > 0
            ? [result standardError] : [result standardOutput];
        if ([message length] == 0)
            message = [NSString stringWithFormat:
                @"Command %@ failed with exit status %d",
                commandPath, [result terminationStatus]];
        if (error) *error = [self errorWithCode:[result terminationStatus]
                                    description:message];
        return NO;
    }
    return YES;
}

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;

    NSString *trimmedURI = [deviceURI stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmedURI length] == 0) {
        if (error) *error = [self errorWithCode:22 description:@"Device URI is required."];
        return NO;
    }
    NSString *trimmedModel = [model stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

#if PM_USE_DAEMON
    /* Daemon is the single privileged path: route create-printer through it.
     * The daemon revalidates every field server-side before touching CUPS. */
    [_privilegedHelperClient setPrivilegeMode:[self writePrivilegeMode]];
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
#elif PM_USE_PRIVILEGED_HELPER
    [_privilegedHelperClient setPrivilegeMode:[self writePrivilegeMode]];
    return [_privilegedHelperClient createPrinterWithName:name
                                                deviceURI:trimmedURI
                                                    model:trimmedModel
                                                 location:location
                                       printerDescription:printerDescription
                                                    error:error];
#endif

    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:
        @"-p", name, @"-E", @"-v", trimmedURI, @"-m", trimmedModel, nil];
    [self addOptionalString:location          flag:@"-L" toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"-D" toArguments:arguments];

    BOOL ok = [self runCUPSCommand:[PMCUPSPathResolver lpadminPath]
                         arguments:arguments
                     privilegeMode:[self writePrivilegeMode]
                             error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Create Printer", @"Privilege operation create printer")
                        succeeded:ok
                            error:(error ? *error : nil)];
    return ok;
}

- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;

    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:@"-p", name, nil];

    NSString *trimmedURI = [deviceURI stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmedURI length] > 0) {
        [arguments addObject:@"-v"]; [arguments addObject:trimmedURI];
    }
    NSString *trimmedModel = [model stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmedModel length] > 0) {
        [arguments addObject:@"-m"]; [arguments addObject:trimmedModel];
    }
    [self addOptionalString:location          flag:@"-L" toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"-D" toArguments:arguments];

#if PM_USE_DAEMON
    /* Daemon is the single privileged path: route modify-printer through it. */
    [_privilegedHelperClient setPrivilegeMode:[self writePrivilegeMode]];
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
#elif PM_USE_PRIVILEGED_HELPER
    [_privilegedHelperClient setPrivilegeMode:[self writePrivilegeMode]];
    return [_privilegedHelperClient modifyPrinterWithName:name
                                                deviceURI:trimmedURI
                                                    model:trimmedModel
                                                 location:location
                                       printerDescription:printerDescription
                                                    error:error];
#endif

    BOOL ok = [self runCUPSCommand:[PMCUPSPathResolver lpadminPath]
                         arguments:arguments
                     privilegeMode:[self writePrivilegeMode]
                             error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Modify Printer", @"Privilege operation modify printer")
                        succeeded:ok
                            error:(error ? *error : nil)];
    return ok;
}

- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:@"delete-printer", @"--name", name, nil]
                                                        error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Delete Printer", @"Privilege operation delete printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)pausePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:@"pause-printer", @"--name", name, nil]
                                                        error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Pause Printer", @"Privilege operation pause printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)resumePrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:@"resume-printer", @"--name", name, nil]
                                                        error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Resume Printer", @"Privilege operation resume printer")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name enabled:(BOOL)enabled error:(NSError **)error
{
    if (enabled) return [self resumePrinterWithName:name error:error];
    return [self pausePrinterWithName:name error:error];
}

- (BOOL)setPrinterWithName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    NSString *action = accepting ? @"accept-jobs" : @"reject-jobs";
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:action, @"--name", name, nil]
                                                        error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Printer Accepting Jobs", @"Privilege operation set accepting")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name shared:(BOOL)shared error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    NSString *value = shared ? @"true" : @"false";
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:@"set-shared", @"--name", name, @"--value", value, nil]
                                                        error:error];
    [self notifyDelegateOperation:
        NSLocalizedString(@"Set Printer Shared", @"Privilege operation set shared")
                        succeeded:ok error:(error ? *error : nil)];
    return ok;
}

- (BOOL)setPrinterWithName:(NSString *)name paperSize:(NSString *)mediaFlag error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    if ([mediaFlag length] == 0) return YES;
    return [_privilegedHelperClient runHelperWithArguments:
        [NSArray arrayWithObjects:@"set-paper-size",
            @"--name", name, @"--media", mediaFlag, nil]
                                                     error:error];
}

- (NSDictionary *)readPPDForPrinterName:(NSString *)name
{
    return [_privilegedHelperClient readPPDForPrinter:name error:nil];
}

- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError **)error
{
    if (![self ensureAdminOperationsAllowedWithError:error]) return NO;
    if (![self validatePrinterName:name error:error]) return NO;
    BOOL ok = [_privilegedHelperClient runHelperWithArguments:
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
        @"/usr/share/cups/data/testprint",
        @"/usr/share/cups/data/default-testpage.pdf",
        /* Debian / Ubuntu */
        @"/usr/share/cups/data/testprint.ps",
        @"/usr/share/cups/data/testprint.pdf",
        /* Generic fallbacks */
        @"/usr/share/cups/data/default-testpage.ps",
        @"/usr/share/cups/data/default.ps",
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
    /* ── MÓDULO TEST — cupsPrintFile2, sin subprocesos ───────────── */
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

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_commandRunner          release];
    [_privilegedHelperClient release];
    [super dealloc];
#endif
}

@end
