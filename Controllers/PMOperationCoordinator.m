#import "PMOperationCoordinator.h"
#import "../Managers/PMSecurityManager.h"
#import "../Managers/PMAuditLogger.h"
#import "PrivilegeController.h"
#import "../Models/PMMemory.h"

@implementation PMOperationCoordinator
{
    PMCommandPrivilegeMode _rememberedPrivilegeMode;
    PMCommandPrivilegeMode _lastPrivilegeMode;
    BOOL _hasRememberedPrivilegeMode;
}

@synthesize delegate            = _delegate;
@synthesize securityManager     = _securityManager;
@synthesize auditLogger         = _auditLogger;
@synthesize privilegeController = _privilegeController;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _rememberedPrivilegeMode  = PMCommandPrivilegeModeNone;
        _lastPrivilegeMode        = PMCommandPrivilegeModeNone;
        _hasRememberedPrivilegeMode = NO;
    }
    return self;
}

- (PMCommandPrivilegeMode)lastPrivilegeMode
{
    return _lastPrivilegeMode;
}

- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command
{
    return [self _confirmPrivilegeForOperation:operation
                                        target:target
                                       command:command
                                  destructive:NO];
}

- (BOOL)confirmPrivilegeForDestructiveOperation:(NSString *)operation
                                         target:(NSString *)target
                                        command:(NSString *)command
{
    return [self _confirmPrivilegeForOperation:operation
                                        target:target
                                       command:command
                                  destructive:YES];
}

- (BOOL)_confirmPrivilegeForOperation:(NSString *)operation
                                target:(NSString *)target
                               command:(NSString *)command
                           destructive:(BOOL)destructive
{
    if (![_securityManager writeOperationsEnabled]) {
        [_auditLogger logOperation:operation
                            target:target
                           command:command
                     privilegeMode:[_securityManager defaultPrivilegeMode]
                            status:@"blocked"
                           message:@"CUPS write operations are disabled at compile time."];
        [self showMessage:[_securityManager writeDisabledMessage]
                    title:NSLocalizedString(@"Security", @"Security title")];
        return NO;
    }

    PMCommandPrivilegeMode defaultMode = _hasRememberedPrivilegeMode
        ? _rememberedPrivilegeMode
        : [_securityManager defaultPrivilegeMode];

    NSString *availabilityMessage = nil;
    if (![_securityManager isPrivilegeModeAvailable:defaultMode
                                       errorMessage:&availabilityMessage]) {
        defaultMode = PMCommandPrivilegeModeNone;
    }

    /* ── SB1: skip modal if mode is remembered AND operation is not destructive ── */
    if (_hasRememberedPrivilegeMode && !destructive) {
        /* Verify the remembered mode is still available before using it silently. */
        NSString *checkMessage = nil;
        if (![_securityManager isPrivilegeModeAvailable:_rememberedPrivilegeMode
                                           errorMessage:&checkMessage]) {
            /* Remembered mode became unavailable — fall through to show modal. */
            _hasRememberedPrivilegeMode = NO;
        } else {
            /* Use remembered mode without showing the modal. */
            _lastPrivilegeMode = _rememberedPrivilegeMode;
            [_auditLogger logOperation:operation
                                target:target
                               command:command
                         privilegeMode:_rememberedPrivilegeMode
                                status:@"authorized"
                               message:@"Privilege request auto-authorized using remembered session mode."];
            if (_delegate && [_delegate respondsToSelector:
                    @selector(operationCoordinator:didChangePrivilegeMode:)]) {
                [_delegate operationCoordinator:self
                          didChangePrivilegeMode:_rememberedPrivilegeMode];
            }
            return YES;
        }
    }

    /* ── Standard flow: show the privilege picker modal ── */
    NSInteger result = [_privilegeController runModalForOperation:operation
                                                           target:target
                                                          command:command
                                                      defaultMode:defaultMode];
    if (result != NSOKButton) {
        [_auditLogger logOperation:operation
                            target:target
                           command:command
                     privilegeMode:defaultMode
                            status:@"canceled"
                           message:@"Privilege request canceled by user."];
        return NO;
    }

    PMCommandPrivilegeMode selectedMode = [_privilegeController selectedPrivilegeMode];
    availabilityMessage = nil;
    if (![_securityManager isPrivilegeModeAvailable:selectedMode
                                       errorMessage:&availabilityMessage]) {
        [_auditLogger logOperation:operation
                            target:target
                           command:command
                     privilegeMode:selectedMode
                            status:@"blocked"
                           message:(availabilityMessage
                               ? availabilityMessage
                               : @"The selected privilege method is not available.")];
        [self showMessage:(availabilityMessage
                ? availabilityMessage
                : NSLocalizedString(@"The selected privilege method is not available.",
                                    @"Privilege method unavailable"))
                    title:NSLocalizedString(@"Security", @"Security title")];
        return NO;
    }

    _lastPrivilegeMode = selectedMode;

    if ([_privilegeController rememberForSession]) {
        _rememberedPrivilegeMode    = selectedMode;
        _hasRememberedPrivilegeMode = YES;
    }

    [_auditLogger logOperation:operation
                        target:target
                       command:command
                 privilegeMode:selectedMode
                        status:@"authorized"
                       message:@"Privilege request authorized by user."];

    if (_delegate && [_delegate respondsToSelector:
            @selector(operationCoordinator:didChangePrivilegeMode:)]) {
        [_delegate operationCoordinator:self
                  didChangePrivilegeMode:selectedMode];
    }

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

- (void)clearRememberedPrivilegeMode
{
    _rememberedPrivilegeMode    = PMCommandPrivilegeModeNone;
    _hasRememberedPrivilegeMode = NO;
    _lastPrivilegeMode          = PMCommandPrivilegeModeNone;
}

/* ── Spinning wait cursor ──────────────────────────────────────────── */

- (void)beginSpinner
{
    NSAssert([NSThread isMainThread], @"beginSpinner must be called on main thread");
    _spinnerCount++;
    if (_spinnerCount == 1)
        [NSCursor hide];   /* GNUstep: push the busy cursor */
}

- (void)endSpinner
{
    NSAssert([NSThread isMainThread], @"endSpinner must be called on main thread");
    if (_spinnerCount > 0) _spinnerCount--;
    if (_spinnerCount == 0)
        [NSCursor unhide]; /* restore normal cursor */
}

@end
