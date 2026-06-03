#import <Foundation/Foundation.h>
#import "PMWritableManager.h"
#import "PMQueueManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrivilegedHelperClient;

@interface PMQueueManager : NSObject <PMWritableManager>
{
@private
    PMPrivilegedHelperClient *_privilegedHelperClient;
}

/**
 * Delegate that receives notifications after read and write operations.
 * Weak reference — the delegate is typically the owning controller.
 */
@property (nonatomic, assign) id<PMQueueManagerDelegate> delegate;

/* ── Read operations ─────────────────────────────────────────────── */

- (NSArray *)jobsForPrinter:(NSString *)printerName error:(NSError * _Nullable * _Nullable)error;

/* ── PMWritableManager ───────────────────────────────────────────── */

- (BOOL)writeOperationsEnabled;

/* ── Write operations ────────────────────────────────────────────── */

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error;
- (BOOL)holdJobWithID:(NSString *)jobID   error:(NSError * _Nullable * _Nullable)error;
- (BOOL)resumeJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error;

NS_ASSUME_NONNULL_END
@end
