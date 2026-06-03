#import "PMOperationCoordinator.h"
#import <AppKit/AppKit.h>
#import "../Managers/PMSecurityManager.h"
#import "../Managers/PMAuditLogger.h"
#import "../Models/PMMemory.h"

@implementation PMOperationCoordinator

@synthesize securityManager = _securityManager;
@synthesize auditLogger     = _auditLogger;

- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command
{
    return [self _authorizeOperation:operation target:target command:command];
}

- (BOOL)confirmPrivilegeForDestructiveOperation:(NSString *)operation
                                         target:(NSString *)target
                                        command:(NSString *)command
{
    return [self _authorizeOperation:operation target:target command:command];
}

- (BOOL)_authorizeOperation:(NSString *)operation
                     target:(NSString *)target
                    command:(NSString *)command
{
    /* The daemon performs the real authorization (SO_PEERCRED / lpadmin)
     * and validation. Here we only confirm the backend is available and
     * record the audit entry; the operation itself follows immediately. */
    if (![_securityManager writeOperationsEnabled]) {
        [_auditLogger logOperation:operation
                            target:target
                           command:command
                            status:@"blocked"
                           message:@"Privileged write backend is unavailable."];
        [self showMessage:NSLocalizedString(
                @"Printer administration is unavailable on this system.",
                @"Writes unavailable")
                    title:NSLocalizedString(@"Security", @"Security title")];
        return NO;
    }

    [_auditLogger logOperation:operation
                        target:target
                       command:command
                        status:@"authorized"
                       message:@"Operation dispatched to printmanagerd."];
    return YES;
}

- (void)showOperationResultWithSuccessMessage:(NSString *)successMessage
                                        error:(NSError *)error
                                        title:(NSString *)title
{
    if (error) {
        [self showMessage:[error localizedDescription] title:title];
    } else if ([successMessage length] > 0) {
        [self showMessage:successMessage title:title];
    }
}

- (void)showMessage:(NSString *)message title:(NSString *)title
{
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:(title ? title : @"PrintManager")];
    [alert setInformativeText:(message ? message : @"")];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK button")];
    [alert runModal];
}

/* ── Spinning wait cursor ──────────────────────────────────────────── */

- (void)beginSpinner
{
    NSAssert([NSThread isMainThread], @"beginSpinner must be called on main thread");
    _spinnerCount++;
    if (_spinnerCount == 1)
        [NSCursor hide];
}

- (void)endSpinner
{
    NSAssert([NSThread isMainThread], @"endSpinner must be called on main thread");
    if (_spinnerCount > 0) _spinnerCount--;
    if (_spinnerCount == 0)
        [NSCursor unhide];
}

@end
