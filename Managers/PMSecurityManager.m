#import "PMSecurityManager.h"
#import "PMCommandResult.h"
#import "PMPrivilegedHelperClient.h"
#import "../Models/PMMemory.h"

#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <grp.h>
#include <pwd.h>

@implementation PMSecurityManager

- (instancetype)init
{
    self = [super init];
    if (self) {
        _commandRunner = [[PMCommandRunner alloc] init];
        _helperClient = [[PMPrivilegedHelperClient alloc] init];
    }
    return self;
}

- (BOOL)currentUserIsAdministrator
{
    /* Check once and cache the result for the session. */
    static BOOL checked  = NO;
    static BOOL isAdmin  = NO;
    if (checked) return isAdmin;
    checked = YES;

    /* Check membership in 'wheel' (general admin) and 'lpadmin' (CUPS admin). */
    NSArray *adminGroups = @[@"wheel", @"lpadmin", @"_lpadmin"];
    NSString *userName   = NSUserName();

    uid_t uid = getuid();

    for (NSString *groupName in adminGroups) {
        /* Use getgrnam_r / getpwuid_r — the non-reentrant versions
         * (getgrnam, getpwuid) return pointers to static buffers that
         * are not thread-safe and can be overwritten by concurrent
         * libc calls on other threads. */
        struct group  grpBuf;
        struct group *grp    = NULL;
        char          buf[4096];
        if (getgrnam_r([groupName UTF8String], &grpBuf, buf, sizeof(buf), &grp) != 0
                || !grp) continue;

        /* Check gr_mem — list of usernames in the group. */
        for (int i = 0; grp->gr_mem[i] != NULL; i++) {
            if ([[NSString stringWithUTF8String:grp->gr_mem[i]]
                    isEqualToString:userName]) {
                isAdmin = YES;
                return YES;
            }
        }

        /* Also check if user's primary GID matches the group. */
        struct passwd  pwBuf;
        struct passwd *pw   = NULL;
        char           pwb[4096];
        if (getpwuid_r(uid, &pwBuf, pwb, sizeof(pwb), &pw) == 0
                && pw && (gid_t)grp->gr_gid == pw->pw_gid) {
            isAdmin = YES;
            return YES;
        }
    }
    return NO;
}

- (BOOL)currentUserCanAdministerPrinters
{
    return [self writeOperationsEnabled] && [self currentUserIsAdministrator];
}

- (BOOL)writeOperationsEnabled
{
#if PM_ENABLE_CUPS_WRITES
    return YES;
#else
    return NO;
#endif
}

- (PMCommandPrivilegeMode)defaultPrivilegeMode
{
#if PM_CUPS_USE_SUDO
    return PMCommandPrivilegeModeSudo;
#elif PM_CUPS_USE_PKEXEC
    return PMCommandPrivilegeModePkexec;
#else
    return PMCommandPrivilegeModeNone;
#endif
}

- (NSString *)nameForPrivilegeMode:(PMCommandPrivilegeMode)mode
{
    switch (mode) {
        case PMCommandPrivilegeModeSudo: return @"sudo";
        case PMCommandPrivilegeModePkexec: return @"pkexec";
        default: return NSLocalizedString(@"Current user", @"Privilege current user");
    }
}

- (NSString *)defaultPrivilegeModeName
{
    return [self nameForPrivilegeMode:[self defaultPrivilegeMode]];
}


- (BOOL)helperBackendEnabled
{
#if PM_USE_PRIVILEGED_HELPER
    return YES;
#else
    return NO;
#endif
}

- (NSString *)administrativeBackendName
{
    return [self helperBackendEnabled] ? @"privileged helper" : @"direct CUPS commands";
}

- (NSString *)privilegedHelperPath
{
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

- (BOOL)privilegedHelperAvailable
{
    return [[NSFileManager defaultManager] isExecutableFileAtPath:[self privilegedHelperPath]];
}

- (NSString *)privilegedHelperPkexecWrapperPath
{
    return [_helperClient pkexecWrapperPath];
}

- (BOOL)privilegedHelperPkexecWrapperAvailable
{
    return [_helperClient pkexecWrapperAvailable];
}


- (BOOL)polkitAuthenticationAgentRunning
{
    /* SC1 — Functional probe instead of process-name search.
     *
     * Approach: attempt to execute a harmless no-op command via pkexec
     * and examine the exit status and stderr to determine whether a
     * Polkit authentication agent is reachable.
     *
     * We use `pkexec --disable-internal-agent /bin/true` with a very
     * short timeout. The flag --disable-internal-agent tells pkexec
     * NOT to fall back to a text-based TTY agent — so it either contacts
     * a graphical agent (agent is running → exit 0 or prompts) or fails
     * immediately with a known error (no agent → exit 127 or specific
     * stderr message).
     *
     * We do NOT actually want to authenticate here — we want to detect
     * whether the agent infrastructure is present. For that reason we
     * treat any result other than "no agent" errors as "agent present":
     * the agent will be there when the real operation needs it.
     *
     * Known "no agent" indicators from polkit/pkexec:
     *   - Exit status 127 with "No authentication agent found"
     *   - stderr contains "Error creating textual authentication agent"
     *   - stderr contains "Cannot connect to D-Bus"
     *   - stderr contains "not authorized" (agent present but denied — OK for probe)
     */

    NSString *pkexecPath = [_commandRunner firstExistingExecutableFromCandidates:
        [NSArray arrayWithObjects:
            @"/usr/bin/pkexec", @"/bin/pkexec", @"/usr/local/bin/pkexec",
            @"/usr/NextSpace/bin/pkexec", nil]];

    if ([pkexecPath length] == 0) {
        /* pkexec not installed at all — no Polkit support. */
        return NO;
    }

    /* Find a harmless executable for the probe. */
    NSString *truePath = nil;
    for (NSString *candidate in @[@"/bin/true", @"/usr/bin/true"]) {
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate]) {
            truePath = candidate;
            break;
        }
    }
    if (!truePath) truePath = @"/bin/true";

    NSError *error = nil;
    PMCommandResult *result = [_commandRunner runCommand:pkexecPath
                                               arguments:[NSArray arrayWithObjects:
                                                   @"--disable-internal-agent", truePath, nil]
                                                   error:&error];

    if (!result) {
        /* Could not launch pkexec at all. */
        return NO;
    }

    NSString *stderr = [[result standardError]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    /* "No agent" indicators — definitive absence of an authentication agent. */
    NSArray *noAgentPatterns = @[
        @"No authentication agent found",
        @"Error creating textual authentication agent",
        @"Cannot connect to",
        @"org.freedesktop.PolicyKit1",
        @"Failed to connect to socket",
        @"GDBus.Error",
    ];
    for (NSString *pattern in noAgentPatterns) {
        if ([stderr rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return NO;
        }
    }

    /* Exit status 127 is pkexec's canonical "no agent" code. */
    if ([result terminationStatus] == 127) {
        return NO;
    }

    /* Any other outcome means pkexec found an agent infrastructure.
     * The probe may have been denied (exit 1, "not authorized") — that
     * is fine; it means the agent is running and ready to ask the user. */
    return YES;
}

- (NSString *)polkitAuthenticationAgentStatusMessage
{
    if ([self polkitAuthenticationAgentRunning]) {
        return @"A graphical Polkit authentication agent appears to be running in this session.";
    }

    return @"No graphical Polkit authentication agent was detected in this session. pkexec may fail from PrintManager.app with: Error creating textual authentication agent / /dev/tty. Start a Polkit authentication agent for NEXTSPACE, or use build-helper-sudo until the NEXTSPACE agent is implemented.";
}

- (NSString *)writeDisabledMessage
{
    return NSLocalizedString(@"Administrative CUPS operations are disabled in this build. Rebuild with enable_cups_writes=yes and choose cups_privilege=sudo, cups_privilege=pkexec, or cups_privilege=none for a controlled test environment.", @"CUPS writes disabled message");
}

- (BOOL)isPrivilegeModeAvailable:(PMCommandPrivilegeMode)mode errorMessage:(NSString **)message
{
    if (mode == PMCommandPrivilegeModeNone) {
        if (message) *message = nil;
        return YES;
    }

    if (mode == PMCommandPrivilegeModeSudo) {
        NSString *sudo = [_commandRunner firstExistingExecutableFromCandidates:[NSArray arrayWithObjects:
            @"/usr/bin/sudo", @"/bin/sudo", @"/usr/local/bin/sudo", nil]];
        if ([sudo length] == 0) {
            if (message) *message = NSLocalizedString(@"sudo was selected, but the sudo executable was not found.", @"sudo not found");
            return NO;
        }
        if (message) *message = nil;
        return YES;
    }

    if (mode == PMCommandPrivilegeModePkexec) {
        NSString *pkexec = [_commandRunner firstExistingExecutableFromCandidates:[NSArray arrayWithObjects:
            @"/usr/bin/pkexec", @"/bin/pkexec", @"/usr/local/bin/pkexec", nil]];
        if ([pkexec length] == 0) {
            if (message) *message = NSLocalizedString(@"pkexec was selected, but the pkexec executable was not found.", @"pkexec not found");
            return NO;
        }
        if (message) *message = nil;
        return YES;
    }

    if (message) *message = NSLocalizedString(@"Unknown privilege mode selected.", @"Unknown privilege mode");
    return NO;
}


- (NSString *)trueExecutablePath
{
    return [_commandRunner firstExistingExecutableFromCandidates:[NSArray arrayWithObjects:
        @"/usr/bin/true", @"/bin/true", nil]];
}

- (BOOL)configuredPrivilegeModeReadyWithMessage:(NSString **)message
{
    if (![self writeOperationsEnabled]) {
        if (message) *message = [self writeDisabledMessage];
        return NO;
    }

    if ([self helperBackendEnabled]) {
        if (![self privilegedHelperAvailable]) {
            if (message) {
                *message = [NSString stringWithFormat:@"Helper backend is enabled, but PrintManagerHelper is not executable at %@.", [self privilegedHelperPath]];
            }
            return NO;
        }

        NSString *versionMessage = nil;
        if (![_helperClient helperVersionMeetsMinimumRequirementWithMessage:&versionMessage]) {
            if (message) {
                *message = versionMessage ? versionMessage : @"Installed PrintManagerHelper version is not compatible.";
            }
            return NO;
        }

        NSError *helperError = nil;
        NSString *selfTestOutput = nil;
        if (![_helperClient runHelperSelfTestWithOutput:&selfTestOutput error:&helperError]) {
            if (message) {
                *message = [NSString stringWithFormat:@"PrintManagerHelper exists, but its self-test failed. Detail: %@", helperError ? [helperError localizedDescription] : @"unknown helper self-test error"];
            }
            return NO;
        }
    }

    PMCommandPrivilegeMode mode = [self defaultPrivilegeMode];
    if ([self helperBackendEnabled] && mode == PMCommandPrivilegeModePkexec && ![self privilegedHelperPkexecWrapperAvailable]) {
        if (message) {
            *message = [NSString stringWithFormat:@"Helper backend with pkexec requires the fixed wrapper at %@. Install the wrapper and polkit policy before using pkexec mode.", [self privilegedHelperPkexecWrapperPath]];
        }
        return NO;
    }

    NSString *availabilityMessage = nil;
    if (![self isPrivilegeModeAvailable:mode errorMessage:&availabilityMessage]) {
        if (message) *message = availabilityMessage;
        return NO;
    }

    if (mode == PMCommandPrivilegeModeSudo) {
        NSString *truePath = [self trueExecutablePath];
        if ([truePath length] == 0) {
            if (message) *message = @"Unable to find /usr/bin/true or /bin/true for sudo preflight.";
            return NO;
        }

        NSError *error = nil;
        PMCommandResult *result = [_commandRunner runCommand:truePath
                                                   arguments:[NSArray array]
                                               privilegeMode:PMCommandPrivilegeModeSudo
                                                       error:&error];
        if (!result || [result terminationStatus] != 0) {
            NSString *stderrText = result ? [result standardError] : nil;
            if ([stderrText length] == 0 && error) stderrText = [error localizedDescription];
            if ([stderrText length] == 0) stderrText = @"sudo -n true failed.";
            if (message) {
                *message = [NSString stringWithFormat:@"sudo is installed, but the current user cannot run sudo without an interactive password prompt. Configure NOPASSWD for the required CUPS commands or use pkexec. Detail: %@", stderrText];
            }
            return NO;
        }
    }

    if (mode == PMCommandPrivilegeModePkexec) {
        if (![self polkitAuthenticationAgentRunning]) {
            if (message) *message = [self polkitAuthenticationAgentStatusMessage];
            return NO;
        }
        if (message) *message = @"pkexec is installed and a graphical Polkit authentication agent appears to be running. Authentication will be delegated to polkit when the privileged operation is executed.";
        return YES;
    }

    if (message) *message = @"Configured privilege mode is ready.";
    return YES;
}

- (BOOL)operationExecutionReadyForPrivilegeMode:(PMCommandPrivilegeMode)mode errorMessage:(NSString **)message
{
    if (![self writeOperationsEnabled]) {
        if (message) *message = [self writeDisabledMessage];
        return NO;
    }

    NSString *availabilityMessage = nil;
    if (![self isPrivilegeModeAvailable:mode errorMessage:&availabilityMessage]) {
        if (message) *message = availabilityMessage;
        return NO;
    }

    if ([self helperBackendEnabled]) {
        if (![self privilegedHelperAvailable]) {
            if (message) {
                *message = [NSString stringWithFormat:@"Helper backend is enabled, but PrintManagerHelper is not executable at %@.", [self privilegedHelperPath]];
            }
            return NO;
        }

        NSString *versionMessage = nil;
        if (![_helperClient helperVersionMeetsMinimumRequirementWithMessage:&versionMessage]) {
            if (message) {
                *message = versionMessage ? versionMessage : @"Installed PrintManagerHelper version is not compatible.";
            }
            return NO;
        }

        NSString *selfTestOutput = nil;
        NSError *helperError = nil;
        if (![_helperClient runHelperSelfTestWithOutput:&selfTestOutput error:&helperError]) {
            NSString *detail = helperError ? [helperError localizedDescription] : selfTestOutput;
            if ([detail length] == 0) detail = @"unknown helper self-test error";
            if (message) {
                *message = [NSString stringWithFormat:@"PrintManagerHelper self-test failed. Detail: %@", detail];
            }
            return NO;
        }

        if (mode == PMCommandPrivilegeModePkexec && ![self privilegedHelperPkexecWrapperAvailable]) {
            if (message) {
                *message = [NSString stringWithFormat:@"Helper backend with pkexec requires the fixed wrapper at %@. Install the wrapper and polkit policy before using pkexec mode.", [self privilegedHelperPkexecWrapperPath]];
            }
            return NO;
        }
    }

    if (mode == PMCommandPrivilegeModeSudo) {
        NSString *truePath = [self trueExecutablePath];
        if ([truePath length] == 0) {
            if (message) *message = @"Unable to find /usr/bin/true or /bin/true for sudo preflight.";
            return NO;
        }

        NSError *error = nil;
        PMCommandResult *result = [_commandRunner runCommand:truePath
                                                   arguments:[NSArray array]
                                               privilegeMode:PMCommandPrivilegeModeSudo
                                                       error:&error];
        if (!result || [result terminationStatus] != 0) {
            NSString *stderrText = result ? [result standardError] : nil;
            if ([stderrText length] == 0 && error) stderrText = [error localizedDescription];
            if ([stderrText length] == 0) stderrText = @"sudo -n true failed.";
            if (message) {
                *message = [NSString stringWithFormat:@"sudo is installed, but the current user cannot run sudo without an interactive password prompt. Configure NOPASSWD for PrintManagerHelper or use pkexec. Detail: %@", stderrText];
            }
            return NO;
        }
    }

    if (mode == PMCommandPrivilegeModePkexec) {
        if (![self polkitAuthenticationAgentRunning]) {
            if (message) *message = [self polkitAuthenticationAgentStatusMessage];
            return NO;
        }
    }

    if (message) *message = @"Security preflight passed for the selected privilege mode.";
    return YES;
}

- (NSString *)privilegeSetupInstructions
{
    NSMutableString *text = [NSMutableString string];
    [text appendString:@"Security setup for privileged CUPS operations:\n\n"];

    [text appendString:@"1. Safe/default build:\n"];
    [text appendString:@"   make clean\n   make\n\n"];
    [text appendString:@"   In this mode PrintManager never runs lpadmin, lp, cancel, cupsenable or cupsdisable.\n\n"];

    [text appendString:@"2. Laboratory build with sudo:\n"];
    [text appendString:@"   make clean\n   make enable_cups_writes=yes cups_privilege=sudo\n\n"];
    [text appendString:@"   Template file included in the source tree:\n"];
    [text appendString:@"   Packaging/sudoers.d/printmanager-cups.example\n\n"];
    [text appendString:@"   Manual installation example:\n"];
    [text appendString:@"   sudo cp Packaging/sudoers.d/printmanager-cups.example /etc/sudoers.d/printmanager-cups\n"];
    [text appendString:@"   sudo chmod 0440 /etc/sudoers.d/printmanager-cups\n"];
    [text appendString:@"   sudo visudo -cf /etc/sudoers.d/printmanager-cups\n\n"];

    [text appendString:@"3. Laboratory build with pkexec / polkit:\n"];
    [text appendString:@"   make clean\n   make enable_cups_writes=yes cups_privilege=pkexec\n\n"];
    [text appendString:@"   Template file included in the source tree:\n"];
    [text appendString:@"   Packaging/polkit/com.nextspace.PrintManager.cups.policy.example\n\n"];
    [text appendString:@"   Manual installation example:\n"];
    [text appendString:@"   sudo cp Packaging/polkit/com.nextspace.PrintManager.cups.policy.example /usr/share/polkit-1/actions/com.nextspace.PrintManager.cups.policy\n\n"];

    [text appendString:@"4. Optional helper backend:\n"];
    [text appendString:@"   make clean\n   make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec\n\n"];
    [text appendString:@"   Helper source is included in:\n"];
    [text appendString:@"   Helpers/PrintManagerHelper/\n\n"];
    [text appendString:@"   Recommended helper install path:\n"];
    [text appendString:@"   /usr/libexec/PrintManager/PrintManagerHelper\n\n"];
    [text appendString:@"   Recommended pkexec wrapper path:\n"];
    [text appendString:@"   /usr/libexec/PrintManager/PrintManagerHelper.pkexec\n\n"];
    [text appendString:@"   Polkit policy template:\n"];
    [text appendString:@"   Packaging/polkit/com.nextspace.PrintManager.helper.policy.example\n\n"];

    [text appendString:@"5. Important security notes:\n"];
    [text appendString:@"   - Edit templates before installing them.\n"];
    [text appendString:@"   - Do not install both sudo and polkit templates unless you explicitly want both paths available.\n"];
    [text appendString:@"   - PrintManager does not store passwords.\n"];
    [text appendString:@"   - sudo mode uses sudo -n and requires NOPASSWD.\n"];
    [text appendString:@"   - pkexec delegates authentication to polkit.\n"];
    [text appendString:@"   - pkexec mode requires a graphical Polkit authentication agent in the user session.\n"];
    [text appendString:@"   - Until NEXTSPACE has its own Polkit agent, use build-helper-sudo for controlled tests if no agent is running.\n"];
    [text appendString:@"   - A future dedicated helper binary is recommended for production.\n"];
    return text;
}

- (NSString *)temporaryDryRunTestPagePath
{
    NSString *templatePath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"printmanager-test-page.XXXXXX"];
    const char *templateCString = [templatePath fileSystemRepresentation];
    char *buffer = strdup(templateCString);
    if (!buffer) return nil;

    int fd = mkstemp(buffer);
    if (fd < 0) {
        free(buffer);
        return nil;
    }

    const char *content = "PrintManager test page\nThis file is used only for PrintManager helper dry-run validation.\n";
    ssize_t ignored = write(fd, content, strlen(content));
    (void)ignored;
    close(fd);

    NSString *path = [NSString stringWithUTF8String:buffer];
    free(buffer);
    return path;
}

- (NSString *)helperDryRunSummary
{
    if (![self privilegedHelperAvailable]) {
        return @"PrintManagerHelper is not installed or is not executable; dry-run skipped.";
    }

    NSString *testPagePath = [self temporaryDryRunTestPagePath];
    if ([testPagePath length] == 0) {
        return @"Unable to create temporary test page file for helper dry-run validation.";
    }

    NSArray *tests = [NSArray arrayWithObjects:
        [NSArray arrayWithObjects:@"create-printer", @"--name", @"PM_DRYRUN", @"--uri", @"socket://192.0.2.10:9100", @"--model", @"everywhere", nil],
        [NSArray arrayWithObjects:@"modify-printer", @"--name", @"PM_DRYRUN", @"--location", @"Lab", nil],
        [NSArray arrayWithObjects:@"print-test-page", @"--name", @"PM_DRYRUN", @"--file", testPagePath, nil],
        [NSArray arrayWithObjects:@"delete-job", @"--job", @"PM_DRYRUN-1", nil],
        [NSArray arrayWithObjects:@"hold-job", @"--job", @"PM_DRYRUN-1", nil],
        [NSArray arrayWithObjects:@"resume-job", @"--job", @"PM_DRYRUN-1", nil],
        nil];

    NSMutableString *summary = [NSMutableString string];
    NSUInteger i;
    for (i = 0; i < [tests count]; i++) {
        NSArray *arguments = [tests objectAtIndex:i];
        NSString *output = nil;
        NSError *error = nil;
        BOOL ok = [_helperClient runHelperDryRunWithActionArguments:arguments output:&output error:&error];
        [summary appendFormat:@"Dry-run %@: %@\n", [arguments objectAtIndex:0], ok ? @"ok" : @"failed"];
        if ([output length] > 0) {
            [summary appendString:output];
            if (![output hasSuffix:@"\n"]) {
                [summary appendString:@"\n"];
            }
        }
        if (!ok && error) {
            [summary appendFormat:@"Detail: %@\n", [error localizedDescription]];
        }
    }

    [[NSFileManager defaultManager] removeItemAtPath:testPagePath error:NULL];
    return summary;
}

- (NSString *)privilegeStatusSummary
{
    NSMutableString *summary = [NSMutableString string];
    [summary appendFormat:@"CUPS write operations: %@\n", [self writeOperationsEnabled] ? @"enabled" : @"disabled"];
    [summary appendFormat:@"Default privilege mode: %@\n", [self defaultPrivilegeModeName]];
    [summary appendFormat:@"Administrative backend: %@\n", [self administrativeBackendName]];
    [summary appendFormat:@"Privileged helper backend: %@\n", [self helperBackendEnabled] ? @"enabled" : @"disabled"];
    [summary appendFormat:@"Privileged helper path: %@\n", [self privilegedHelperPath]];
    [summary appendFormat:@"Privileged helper available: %@\n", [self privilegedHelperAvailable] ? @"yes" : @"no"];
    [summary appendFormat:@"Privileged helper pkexec wrapper path: %@\n", [self privilegedHelperPkexecWrapperPath]];
    [summary appendFormat:@"Privileged helper pkexec wrapper available: %@\n", [self privilegedHelperPkexecWrapperAvailable] ? @"yes" : @"no"];
    if ([self privilegedHelperAvailable]) {
        NSError *helperVersionError = nil;
        NSString *helperVersion = [_helperClient helperVersionWithError:&helperVersionError];
        [summary appendFormat:@"Privileged helper version: %@\n", [helperVersion length] > 0 ? helperVersion : (helperVersionError ? [helperVersionError localizedDescription] : @"unknown")];
        [summary appendFormat:@"Minimum supported helper version: PrintManagerHelper %@\n", [_helperClient minimumSupportedHelperVersion]];

        NSString *helperCompatibilityMessage = nil;
        BOOL helperCompatible = [_helperClient helperVersionMeetsMinimumRequirementWithMessage:&helperCompatibilityMessage];
        [summary appendFormat:@"Privileged helper compatibility: %@\n", helperCompatible ? @"ok" : @"failed"];
        if ([helperCompatibilityMessage length] > 0) {
            [summary appendFormat:@"Privileged helper compatibility detail: %@\n", helperCompatibilityMessage];
        }

        NSString *selfTestOutput = nil;
        NSError *selfTestError = nil;
        BOOL selfTestOK = [_helperClient runHelperSelfTestWithOutput:&selfTestOutput error:&selfTestError];
        [summary appendFormat:@"Privileged helper self-test: %@\n", selfTestOK ? @"ok" : @"failed"];
        if ([selfTestOutput length] > 0) {
            [summary appendFormat:@"Helper self-test detail:\n%@", selfTestOutput];
            if (![selfTestOutput hasSuffix:@"\n"]) [summary appendString:@"\n"];
        }
        if (!selfTestOK && selfTestError) {
            [summary appendFormat:@"Helper self-test error: %@\n", [selfTestError localizedDescription]];
        }

        NSString *dryRun = [self helperDryRunSummary];
        if ([dryRun length] > 0) {
            [summary appendFormat:@"Helper dry-run validation:\n%@", dryRun];
            if (![dryRun hasSuffix:@"\n"]) [summary appendString:@"\n"];
        }
    }

    NSString *message = nil;
    BOOL sudoOK = [self isPrivilegeModeAvailable:PMCommandPrivilegeModeSudo errorMessage:&message];
    [summary appendFormat:@"sudo available: %@%@\n", sudoOK ? @"yes" : @"no", (!sudoOK && message) ? [NSString stringWithFormat:@" (%@)", message] : @""];

    message = nil;
    BOOL pkexecOK = [self isPrivilegeModeAvailable:PMCommandPrivilegeModePkexec errorMessage:&message];
    [summary appendFormat:@"pkexec available: %@%@\n", pkexecOK ? @"yes" : @"no", (!pkexecOK && message) ? [NSString stringWithFormat:@" (%@)", message] : @""];
    [summary appendFormat:@"Polkit graphical authentication agent: %@\n", [self polkitAuthenticationAgentRunning] ? @"detected" : @"not detected"];
    [summary appendFormat:@"Polkit agent detail: %@\n", [self polkitAuthenticationAgentStatusMessage]];

    NSString *readyMessage = nil;
    BOOL ready = [self configuredPrivilegeModeReadyWithMessage:&readyMessage];
    [summary appendFormat:@"Configured privilege readiness: %@\n", ready ? @"ready" : @"not ready"];
    if ([readyMessage length] > 0) {
        [summary appendFormat:@"Detail: %@\n", readyMessage];
    }

    return summary;
}


- (NSString *)controlledTestingReadinessSummary
{
    NSMutableString *summary = [NSMutableString string];
    NSString *message = nil;

    [summary appendString:@"PrintManager controlled testing readiness\n\n"];
    [summary appendFormat:@"CUPS write operations: %@\n", [self writeOperationsEnabled] ? @"enabled" : @"disabled"];
    [summary appendFormat:@"Administrative backend: %@\n", [self administrativeBackendName]];
    [summary appendFormat:@"Default privilege mode: %@\n", [self defaultPrivilegeModeName]];

    if (![self writeOperationsEnabled]) {
        [summary appendString:@"\nResult: NOT READY for live administrative operations.\n"];
        [summary appendString:@"Reason: This build was compiled in safe/read-only mode.\n"];
        [summary appendString:@"Recommended build for controlled testing: make build-helper-sudo\n"];
        [summary appendString:@"Alternative after NEXTSPACE Polkit agent is available: make build-helper-pkexec\n"];
        return summary;
    }

    if ([self helperBackendEnabled]) {
        [summary appendFormat:@"Helper path: %@\n", [self privilegedHelperPath]];
        [summary appendFormat:@"Helper installed/executable: %@\n", [self privilegedHelperAvailable] ? @"yes" : @"no"];

        NSError *versionError = nil;
        NSString *version = [_helperClient helperVersionWithError:&versionError];
        [summary appendFormat:@"Helper version: %@\n", [version length] ? version : @"unavailable"];
        [summary appendFormat:@"Minimum helper version: %@\n", [_helperClient minimumSupportedHelperVersion]];

        message = nil;
        BOOL versionOK = [_helperClient helperVersionMeetsMinimumRequirementWithMessage:&message];
        [summary appendFormat:@"Helper version compatible: %@\n", versionOK ? @"yes" : @"no"];
        if ([message length] > 0) [summary appendFormat:@"Helper version detail: %@\n", message];

        NSString *selfTestOutput = nil;
        NSError *selfTestError = nil;
        BOOL selfTestOK = [_helperClient runHelperSelfTestWithOutput:&selfTestOutput error:&selfTestError];
        [summary appendFormat:@"Helper self-test: %@\n", selfTestOK ? @"ok" : @"failed"];
        if (!selfTestOK && selfTestError) {
            [summary appendFormat:@"Helper self-test detail: %@\n", [selfTestError localizedDescription]];
        }
    } else {
        [summary appendString:@"Helper backend: disabled; direct CUPS commands will be used.\n"];
    }

    PMCommandPrivilegeMode mode = [self defaultPrivilegeMode];
    message = nil;
    BOOL modeAvailable = [self isPrivilegeModeAvailable:mode errorMessage:&message];
    [summary appendFormat:@"Selected privilege mode available: %@\n", modeAvailable ? @"yes" : @"no"];
    if ([message length] > 0) [summary appendFormat:@"Privilege mode detail: %@\n", message];

    if (mode == PMCommandPrivilegeModePkexec) {
        [summary appendFormat:@"pkexec wrapper: %@\n", [self privilegedHelperPkexecWrapperPath]];
        [summary appendFormat:@"pkexec wrapper executable: %@\n", [self privilegedHelperPkexecWrapperAvailable] ? @"yes" : @"no"];
        [summary appendFormat:@"Polkit graphical authentication agent: %@\n", [self polkitAuthenticationAgentRunning] ? @"detected" : @"not detected"];
        if (![self polkitAuthenticationAgentRunning]) {
            [summary appendFormat:@"Polkit detail: %@\n", [self polkitAuthenticationAgentStatusMessage]];
        }
    }

    message = nil;
    BOOL executionReady = [self operationExecutionReadyForPrivilegeMode:mode errorMessage:&message];
    [summary appendString:@"\n"];
    [summary appendFormat:@"Result: %@\n", executionReady ? @"READY for controlled GUI testing" : @"NOT READY for controlled GUI testing"];
    if ([message length] > 0) {
        [summary appendFormat:@"Detail: %@\n", message];
    }

    if (executionReady) {
        [summary appendString:@"Next tests: PrintManager -> Security Status, then Printers -> Test, then Queue -> Pause/Continue/Delete using a test job.\n"];
    } else if (mode == PMCommandPrivilegeModePkexec) {
        [summary appendString:@"Recommended temporary path: make build-helper-sudo until the NEXTSPACE Polkit authentication agent is available.\n"];
    }

    return summary;
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_commandRunner release];
    [_helperClient  release];
    [super dealloc];
#endif
}

@end
