#import <Foundation/Foundation.h>
#import "PMCommandRunner.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * PMWritableManager
 *
 * Formal protocol adopted by every manager that can execute privileged
 * CUPS write operations (PMPrinterManager, PMQueueManager).
 *
 * The protocol captures the privilege-mode contract so that call sites
 * in the controller can operate on id<PMWritableManager> instead of
 * coupling to concrete manager classes.
 *
 * Required methods must be implemented by all adopters.
 * Optional methods are implemented only where they make sense for the
 * specific manager's domain.
 */
@protocol PMWritableManager <NSObject>

@required

/**
 * Returns YES when CUPS write operations are compiled in
 * (PM_ENABLE_CUPS_WRITES=1).  When NO, all mutating methods are no-ops
 * and return NO / a descriptive NSError.
 */
- (BOOL)writeOperationsEnabled;

/**
 * The effective privilege mode for the next write operation.
 * Returns the override if one is set, otherwise the compile-time default.
 */
- (PMCommandPrivilegeMode)writePrivilegeMode;

/**
 * Force a specific privilege mode for all subsequent write operations,
 * overriding the compile-time default.  Propagates to the underlying
 * privileged helper client if one is in use.
 */
- (void)setWritePrivilegeModeOverride:(PMCommandPrivilegeMode)mode;

/**
 * Remove the privilege mode override and revert to the compile-time
 * default.  Propagates to the underlying privileged helper client.
 */
- (void)clearWritePrivilegeModeOverride;

@optional

/**
 * Human-readable name of the current effective privilege mode.
 * Suitable for display in status UI (e.g. "sudo", "pkexec", "current user").
 * Implemented by PMPrinterManager; not required by PMQueueManager.
 */
- (NSString *)writePrivilegeModeName;


NS_ASSUME_NONNULL_END
@end
