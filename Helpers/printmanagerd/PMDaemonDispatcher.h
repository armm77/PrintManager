/* PMDaemonDispatcher.h
 *
 * Routes validated JSON requests to the appropriate IPP operation.
 * All IPP logic lives here; PMDaemonServer only handles transport.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMDaemonDispatcher : NSObject

/** Dispatch a validated request dictionary and return a response dictionary.
 *  Never returns nil — always produces a valid {"ok":...} response.
 *  callerUID is used for audit logging. */
- (NSDictionary *)dispatchRequest:(NSDictionary *)request
                        callerUID:(uid_t)callerUID;

@end

NS_ASSUME_NONNULL_END
