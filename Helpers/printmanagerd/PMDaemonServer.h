/* PMDaemonServer.h
 *
 * Socket creation, accept loop, SO_PEERCRED verification, and
 * JSON framing for printmanagerd.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMDaemonServer : NSObject

/** Create the Unix domain socket and start listening.
 *  Returns NO and sets error if the socket cannot be created/bound. */
- (BOOL)startWithError:(NSError * _Nullable *)error;

/** Block until one connection arrives, handle it fully, then return.
 *  Safe to call in a tight loop — returns immediately if accept() is
 *  interrupted by a signal (EINTR). */
- (void)acceptOne;

/** Close the listening socket and remove the socket file. */
- (void)stop;

@end

NS_ASSUME_NONNULL_END
