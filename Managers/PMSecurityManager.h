#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMSecurityManager
 *
 * Reports on the app's authorisation state for printer administration.
 * Privileged operations run in the printmanagerd daemon (single backend);
 * this class no longer selects or probes sudo/pkexec/helper modes.
 */
@interface PMSecurityManager : NSObject

/** Always YES: the daemon is the privileged write backend. */
- (BOOL)writeOperationsEnabled;

/** YES if the current user belongs to the 'lpadmin' group (CUPS admin),
 *  i.e. is allowed to talk to the daemon's socket. */
- (BOOL)currentUserIsAdministrator;

/** YES if writes are enabled AND the current user is an administrator. */
- (BOOL)currentUserCanAdministerPrinters;

/** Human-readable summary of the current privilege/authorisation state,
 *  for the diagnostics UI. */
- (NSString *)privilegeStatusSummary;

/** Readiness summary for administrative operations, for the diagnostics UI. */
- (NSString *)controlledTestingReadinessSummary;

@end

NS_ASSUME_NONNULL_END
