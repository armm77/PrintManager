#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMWritableManager
 *
 * Formal protocol adopted by every manager that can execute privileged
 * CUPS write operations (PMPrinterManager, PMQueueManager). Privileged
 * operations are carried out by the printmanagerd daemon; there is no
 * in-process privilege mode to select, so the protocol now only exposes
 * whether write operations are available.
 */
@protocol PMWritableManager <NSObject>

@required

/**
 * Returns YES when privileged CUPS write operations are available
 * (i.e. the daemon backend is present). When NO, mutating methods are
 * no-ops and return NO / a descriptive NSError.
 */
- (BOOL)writeOperationsEnabled;

NS_ASSUME_NONNULL_END
@end
