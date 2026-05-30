#import "PMPrivilegedHelperClient.h"
#import "PMCommandResult.h"
#import "PMHelperConnection.h"
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"

@implementation PMPrivilegedHelperClient

- (instancetype)init
{
    self = [super init];
    if (self) {
        _commandRunner = [[PMCommandRunner alloc] init];
        _privilegeMode = PMCommandPrivilegeModeNone;
        _helperPathOverride = nil;
    }
    return self;
}

- (void)setPrivilegeMode:(PMCommandPrivilegeMode)mode
{
    _privilegeMode = mode;
}

- (PMCommandPrivilegeMode)privilegeMode
{
    return _privilegeMode;
}

- (void)setHelperPathOverride:(NSString *)path
{
#if !__has_feature(objc_arc)
    [_helperPathOverride release];
#endif
    _helperPathOverride = [path copy];
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMPrivilegedHelperClientErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:(description ? description : @"Privileged helper error")
                                                                forKey:NSLocalizedDescriptionKey]];
}

- (NSString *)helperPath
{
    if ([_helperPathOverride length] > 0) return _helperPathOverride;

    NSArray *candidates = [NSArray arrayWithObjects:
        @"/usr/libexec/PrintManager/PrintManagerHelper",
        @"/usr/local/libexec/PrintManager/PrintManagerHelper",
        @"/usr/NextSpace/libexec/PrintManager/PrintManagerHelper",
        @"/Applications/PrintManager.app/Resources/PrintManagerHelper",
        nil];

    NSString *found = [_commandRunner firstExistingExecutableFromCandidates:candidates];
    if ([found length] > 0) return found;

    return @"/usr/libexec/PrintManager/PrintManagerHelper";
}

- (BOOL)helperAvailable
{
    return [[NSFileManager defaultManager] isExecutableFileAtPath:[self helperPath]];
}

- (NSString *)pkexecWrapperPath
{
    NSArray *candidates = [NSArray arrayWithObjects:
        @"/usr/libexec/PrintManager/PrintManagerHelper.pkexec",
        @"/usr/local/libexec/PrintManager/PrintManagerHelper.pkexec",
        @"/usr/NextSpace/libexec/PrintManager/PrintManagerHelper.pkexec",
        nil];

    NSString *found = [_commandRunner firstExistingExecutableFromCandidates:candidates];
    if ([found length] > 0) return found;

    return @"/usr/libexec/PrintManager/PrintManagerHelper.pkexec";
}

- (BOOL)pkexecWrapperAvailable
{
    return [[NSFileManager defaultManager] isExecutableFileAtPath:[self pkexecWrapperPath]];
}

- (NSString *)effectiveHelperLaunchPathForCurrentPrivilegeModeWithError:(NSError **)error
{
    NSString *helper = [self helperPath];

    if (_privilegeMode == PMCommandPrivilegeModePkexec) {
        NSString *wrapper = [self pkexecWrapperPath];
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:wrapper]) {
            if (error) {
                *error = [self errorWithCode:2
                                 description:[NSString stringWithFormat:@"pkexec helper backend requires the fixed wrapper at %@. Install Packaging/polkit/printmanager-helper-pkexec-wrapper.example there and make it executable.", wrapper]];
            }
            return nil;
        }
        return wrapper;
    }

    if (![[NSFileManager defaultManager] isExecutableFileAtPath:helper]) {
        if (error) {
            *error = [self errorWithCode:1
                             description:[NSString stringWithFormat:@"PrintManagerHelper was not found or is not executable at %@. Install the helper before using the helper backend.", helper]];
        }
        return nil;
    }

    return helper;
}

- (void)addOptionalString:(NSString *)value flag:(NSString *)flag toArguments:(NSMutableArray *)arguments
{
    NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed length] == 0) return;
    [arguments addObject:flag];
    [arguments addObject:trimmed];
}


- (PMCommandResult *)runHelperDiagnosticArguments:(NSArray *)arguments error:(NSError **)error
{
    NSString *helper = [self helperPath];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:helper]) {
        if (error) {
            *error = [self errorWithCode:1
                             description:[NSString stringWithFormat:@"PrintManagerHelper was not found or is not executable at %@.", helper]];
        }
        return nil;
    }

    PMCommandResult *result = [_commandRunner runCommand:helper
                                               arguments:arguments
                                           privilegeMode:PMCommandPrivilegeModeNone
                                                   error:error];
    if (!result) return nil;

    if ([result terminationStatus] != 0) {
        NSString *message = [[result standardError] length] > 0 ? [result standardError] : [result standardOutput];
        if ([message length] == 0) {
            message = [NSString stringWithFormat:@"PrintManagerHelper diagnostic failed with exit status %d", [result terminationStatus]];
        }
        if (error) *error = [self errorWithCode:[result terminationStatus] description:message];
        return nil;
    }

    return result;
}

- (NSString *)helperVersionWithError:(NSError **)error
{
    PMCommandResult *result = [self runHelperDiagnosticArguments:[NSArray arrayWithObject:@"--version"] error:error];
    if (!result) return nil;
    return [[result standardOutput] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}


- (NSString *)minimumSupportedHelperVersion
{
    return @"0.3";
}

- (BOOL)helperVersionMeetsMinimumRequirementWithMessage:(NSString **)message
{
    NSError *error = nil;
    NSString *version = [self helperVersionWithError:&error];

    if ([version length] == 0) {
        if (message) {
            *message = [NSString stringWithFormat:@"Unable to determine PrintManagerHelper version. Detail: %@",
                        error ? [error localizedDescription] : @"unknown version error"];
        }
        return NO;
    }

    NSString *minimum = [self minimumSupportedHelperVersion];
    NSString *expected = [NSString stringWithFormat:@"PrintManagerHelper %@", minimum];

    if ([version rangeOfString:expected].location == NSNotFound) {
        if (message) {
            *message = [NSString stringWithFormat:@"Installed helper version '%@' does not meet the minimum required version '%@'. Rebuild and reinstall the helper with: make helper-clean && make helper && sudo make install-helper",
                        version, expected];
        }
        return NO;
    }

    if (message) {
        *message = [NSString stringWithFormat:@"Installed helper version is compatible: %@", version];
    }
    return YES;
}

- (BOOL)runHelperSelfTestWithOutput:(NSString **)output error:(NSError **)error
{
    PMCommandResult *result = [self runHelperDiagnosticArguments:[NSArray arrayWithObject:@"--self-test"] error:error];
    if (!result) return NO;
    if (output) {
        NSMutableString *text = [NSMutableString string];
        if ([[result standardOutput] length] > 0) [text appendString:[result standardOutput]];
        if ([[result standardError] length] > 0) [text appendString:[result standardError]];
        *output = text;
    }
    return YES;
}

- (BOOL)runHelperDryRunWithActionArguments:(NSArray *)actionArguments output:(NSString **)output error:(NSError **)error
{
    NSMutableArray *arguments = [NSMutableArray arrayWithObject:@"--dry-run"];
    if (actionArguments) {
        [arguments addObjectsFromArray:actionArguments];
    }

    PMCommandResult *result = [self runHelperDiagnosticArguments:arguments error:error];
    if (!result) return NO;

    if (output) {
        NSMutableString *text = [NSMutableString string];
        if ([[result standardOutput] length] > 0) [text appendString:[result standardOutput]];
        if ([[result standardError] length] > 0) [text appendString:[result standardError]];
        *output = text;
    }
    return YES;
}

- (NSDictionary *)readPPDForPrinter:(NSString *)name
                               error:(NSError **)error
{
#if PM_USE_DAEMON
    /* ── Daemon path: read-ppd via socket ─────────────────────── */
    if (!_connection)
        _connection = [[PMHelperConnection alloc] init];

    NSError *connError = nil;
    NSDictionary *response = [(PMHelperConnection *)_connection
                              sendAction:@PMDaemonActionReadPPD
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

#ifdef DEBUG
    NSLog(@"[readPPD] daemon returned keys: %@", [data allKeys]);
#endif
    return data;

#else
    /* ── Legacy path: subprocess ─────────────────────────────── */
    NSError *pathError = nil;
    NSString *launchPath = [self effectiveHelperLaunchPathForCurrentPrivilegeModeWithError:&pathError];
    if (![launchPath length]) {
#ifdef DEBUG
        NSLog(@"[readPPD] no launchPath: %@", pathError);
#endif
        if (error) *error = pathError;
        return [NSDictionary dictionary];
    }

    NSArray *helperArgs = [NSArray arrayWithObjects:@"read-ppd", @"--name", name, nil];

    PMCommandPrivilegeMode effectiveMode = _privilegeMode;
    if (effectiveMode == PMCommandPrivilegeModeNone) {
#if defined(PM_CUPS_USE_SUDO) && PM_CUPS_USE_SUDO
        effectiveMode = PMCommandPrivilegeModeSudo;
#elif defined(PM_CUPS_USE_PKEXEC) && PM_CUPS_USE_PKEXEC
        effectiveMode = PMCommandPrivilegeModePkexec;
#endif
    }

#ifdef DEBUG
    NSLog(@"[readPPD] name=%@ privilegeMode=%d launchPath=%@",
          name, (int)effectiveMode, launchPath);
#endif

    PMCommandResult *result = [_commandRunner runCommand:launchPath
                                               arguments:helperArgs
                                           privilegeMode:effectiveMode
                                                   error:error];
#ifdef DEBUG
    NSLog(@"[readPPD] status=%d stdout='%@'",
          result ? (int)[result terminationStatus] : -1,
          result ? [result standardOutput] : @"(nil)");
#endif

    if (!result || [result terminationStatus] != 0)
        return [NSDictionary dictionary];

    NSMutableDictionary *ppd = [NSMutableDictionary dictionary];
    for (NSString *line in [[result standardOutput]
            componentsSeparatedByString:@"\n"]) {
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *key = [[line substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *val = [[line substringFromIndex:NSMaxRange(eq)]
            stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([key length] && [val length])
            [ppd setObject:val forKey:key];
    }
#ifdef DEBUG
    NSLog(@"[readPPD] parsed keys: %@", [ppd allKeys]);
#endif
    return ppd;
#endif /* PM_USE_DAEMON */
}

- (BOOL)runHelperWithArguments:(NSArray *)arguments error:(NSError **)error
{
#ifdef DEBUG
    NSLog(@"[Helper] args=%@", [arguments componentsJoinedByString:@" "]);
#endif

#if PM_USE_DAEMON
    /* ── Daemon socket path ────────────────────────────────────────
     * Translate the argv-style argument array to a JSON request and
     * dispatch via PMHelperConnection.  The legacy NSTask path is not
     * used when PM_USE_DAEMON=1.
     * ─────────────────────────────────────────────────────────────*/
    if (!_connection)
        _connection = [[PMHelperConnection alloc] init];

    return [self runViaConnection:(PMHelperConnection *)_connection
                    withArguments:arguments
                            error:error];
#else
    /* ── Legacy NSTask path (default) ──────────────────────────── */
    NSString *launchPath = [self effectiveHelperLaunchPathForCurrentPrivilegeModeWithError:error];
    if ([launchPath length] == 0) return NO;

    PMCommandResult *result = [_commandRunner runCommand:launchPath
                                               arguments:arguments
                                           privilegeMode:_privilegeMode
                                                   error:error];
    if (!result) return NO;

    if ([result terminationStatus] != 0) {
        NSString *message = [[result standardError] length] > 0
            ? [result standardError] : [result standardOutput];
        if ([message length] == 0)
            message = [NSString stringWithFormat:
                @"PrintManagerHelper failed with exit status %d",
                [result terminationStatus]];
        if (error) *error = [self errorWithCode:[result terminationStatus]
                                    description:message];
        return NO;
    }
    return YES;
#endif
}

#if PM_USE_DAEMON
/* ── argv → JSON translator ────────────────────────────────────────
 * Converts the legacy NSArray argument format (action --flag value ...)
 * into a JSON request dict and dispatches via PMHelperConnection.
 *
 * All operations that use runHelperWithArguments: pass their arguments
 * in the form: @[action, @"--name", name, @"--flag", value, ...]
 * This method extracts each --flag/value pair and builds the params dict.
 * ─────────────────────────────────────────────────────────────────── */
- (BOOL)runViaConnection:(PMHelperConnection *)conn
           withArguments:(NSArray *)arguments
                   error:(NSError **)error
{
    if ([arguments count] == 0) {
        if (error) *error = [self errorWithCode:1 description:@"Empty arguments array"];
        return NO;
    }

    NSString *action = [arguments objectAtIndex:0];

    /* Extract --name, --job and all other --flag value pairs */
    NSString *printer   = nil;
    NSString *job       = nil;
    NSMutableDictionary *params = [NSMutableDictionary dictionary];

    for (NSUInteger i = 1; i + 1 < [arguments count]; i += 2) {
        NSString *flag = [arguments objectAtIndex:i];
        NSString *val  = [arguments objectAtIndex:i + 1];

        if ([flag isEqualToString:@"--name"])        printer                         = val;
        else if ([flag isEqualToString:@"--job"])    job                             = val;
        else if ([flag isEqualToString:@"--uri"])    params[@PMDaemonParamURI]        = val;
        else if ([flag isEqualToString:@"--model"])  params[@PMDaemonParamModel]      = val;
        else if ([flag isEqualToString:@"--location"]) params[@PMDaemonParamLocation] = val;
        else if ([flag isEqualToString:@"--description"]) params[@PMDaemonParamDescription] = val;
        else if ([flag isEqualToString:@"--media"])  params[@PMDaemonParamMedia]      = val;
        else if ([flag isEqualToString:@"--value"])  params[@PMDaemonParamValue]      = val;
        else if ([flag isEqualToString:@"--file"])   params[@PMDaemonParamFile]       = val;
        else if ([flag isEqualToString:@"--keys"])   params[@PMDaemonParamKeys]       = val;
    }

    /* Dispatch — job actions use sendAction:job:error:, all others use printer */
    NSDictionary *response;
    if ([job length] > 0)
        response = [conn sendAction:action job:job error:error];
    else
        response = [conn sendAction:action
                            printer:printer
                             params:[params count] > 0 ? params : nil
                              error:error];

    if (!response) return NO;  /* error already set by PMHelperConnection */
    return [[response objectForKey:@"ok"] boolValue];
}
#endif /* PM_USE_DAEMON */

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                         error:(NSError **)error
{
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:
        @"create-printer", @"--name", name, @"--uri", deviceURI, nil];
    [self addOptionalString:model flag:@"--model" toArguments:arguments];
    [self addOptionalString:location flag:@"--location" toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"--description" toArguments:arguments];
    return [self runHelperWithArguments:arguments error:error];
}

- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                         error:(NSError **)error
{
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:@"modify-printer", @"--name", name, nil];
    [self addOptionalString:deviceURI flag:@"--uri" toArguments:arguments];
    [self addOptionalString:model flag:@"--model" toArguments:arguments];
    [self addOptionalString:location flag:@"--location" toArguments:arguments];
    [self addOptionalString:printerDescription flag:@"--description" toArguments:arguments];
    return [self runHelperWithArguments:arguments error:error];
}

- (BOOL)deletePrinterWithName:(NSString *)name
                        error:(NSError **)error
{
    return [self runHelperWithArguments:
        [NSArray arrayWithObjects:@"delete-printer", @"--name", name, nil]
                                  error:error];
}

- (BOOL)pausePrinterWithName:(NSString *)name
                       error:(NSError **)error
{
    return [self runHelperWithArguments:
        [NSArray arrayWithObjects:@"pause-printer", @"--name", name, nil]
                                  error:error];
}

- (BOOL)resumePrinterWithName:(NSString *)name
                        error:(NSError **)error
{
    return [self runHelperWithArguments:
        [NSArray arrayWithObjects:@"resume-printer", @"--name", name, nil]
                                  error:error];
}

- (BOOL)setPrinterWithName:(NSString *)name
              acceptingJobs:(BOOL)accepting
                      error:(NSError **)error
{
    NSString *action = accepting ? @"accept-jobs" : @"reject-jobs";
    return [self runHelperWithArguments:
        [NSArray arrayWithObjects:action, @"--name", name, nil]
                                  error:error];
}

- (BOOL)setPrinterWithName:(NSString *)name
                    shared:(BOOL)shared
                     error:(NSError **)error
{
    NSString *value = shared ? @"true" : @"false";
    return [self runHelperWithArguments:
        [NSArray arrayWithObjects:@"set-shared", @"--name", name, @"--value", value, nil]
                                  error:error];
}

- (BOOL)printTestPageForPrinter:(NSString *)name filePath:(NSString *)filePath error:(NSError **)error
{
    return [self runHelperWithArguments:[NSArray arrayWithObjects:
        @"print-test-page", @"--name", name, @"--file", filePath, nil]
                                  error:error];
}

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self runHelperWithArguments:[NSArray arrayWithObjects:@"delete-job", @"--job", jobID, nil] error:error];
}

- (BOOL)holdJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self runHelperWithArguments:[NSArray arrayWithObjects:@"hold-job", @"--job", jobID, nil] error:error];
}

- (BOOL)resumeJobWithID:(NSString *)jobID error:(NSError **)error
{
    return [self runHelperWithArguments:[NSArray arrayWithObjects:@"resume-job", @"--job", jobID, nil] error:error];
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_commandRunner      release];
    [_helperPathOverride release];
    [_connection         release];
    [super dealloc];
#endif
}

@end
