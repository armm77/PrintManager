#import <Foundation/Foundation.h>
#import "../Managers/PMCommandRunner.h"

NS_ASSUME_NONNULL_BEGIN

@class PMSecurityManager;
@class PMAuditLogger;
@class PrivilegeController;

/**
 * PMOperationCoordinator
 *
 * Encapsulates the privilege confirmation + audit log flow shared by
 * every sub-controller that executes a CUPS write operation.
 *
 * The coordinator owns the session state (remembered privilege mode)
 * and notifies a delegate when the mode changes so all managers stay
 * in sync.
 */

@protocol PMOperationCoordinatorDelegate <NSObject>
@optional
/** Called when the user selects or clears a privilege mode. */
- (void)operationCoordinator:(id)coordinator
    didChangePrivilegeMode:(PMCommandPrivilegeMode)mode;
@end


@interface PMOperationCoordinator : NSObject
{
    NSInteger _spinnerCount;  /* reference count for nested beginSpinner/endSpinner */
}

@property (nonatomic, assign) id<PMOperationCoordinatorDelegate> delegate;

/** Injected by PrintManagerController during init. */
@property (nonatomic, retain) PMSecurityManager   *securityManager;
@property (nonatomic, retain) PMAuditLogger       *auditLogger;
@property (nonatomic, retain) PrivilegeController *privilegeController;

/** Last privilege mode used in this session (0 = not yet set). */
@property (nonatomic, readonly) PMCommandPrivilegeMode lastPrivilegeMode;

/**
 * Confirm privilege for a standard (reversible) operation.
 *
 * If the user previously selected "remember for session", the modal is
 * skipped — the remembered mode is used directly without asking again.
 * Use this for Create and Modify operations.
 */
- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command;

/**
 * Confirm privilege for a DESTRUCTIVE (irreversible) operation.
 *
 * The modal is ALWAYS shown, even if the user selected "remember for session".
 * Use this for Delete Printer — an action that cannot be undone.
 */
- (BOOL)confirmPrivilegeForDestructiveOperation:(NSString *)operation
                                         target:(NSString *)target
                                        command:(NSString *)command;

/** Show the result of an operation in an alert sheet. */
- (void)showOperationResultWithSuccessMessage:(nullable NSString *)successMessage
                                        error:(nullable NSError *)error
                                        title:(NSString *)title;

/** Show a plain informational alert. */
- (void)showMessage:(NSString *)message title:(NSString *)title;

/** Show the system spinning wait cursor. Calls are reference-counted —
 *  every beginSpinner must be paired with an endSpinner on the main thread. */
- (void)beginSpinner;

/** Hide the spinning wait cursor (decrements reference count). */
- (void)endSpinner;

/** Clear the remembered privilege mode for this session. */
- (void)clearRememberedPrivilegeMode;


NS_ASSUME_NONNULL_END
@end
