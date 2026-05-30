#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMCommandResult
 *
 * Encapsulates the output of a shell command executed by PMCommandRunner.
 * Use isSuccess to check the exit status and asNSError to convert a
 * failure into a localized NSError for display or propagation.
 */
@interface PMCommandResult : NSObject
{
@private
    NSString *_standardOutput;
    NSString *_standardError;
    int       _terminationStatus;
}

@property (nonatomic, copy)   NSString *standardOutput;
@property (nonatomic, copy)   NSString *standardError;
@property (nonatomic, assign) int       terminationStatus;

/** Returns YES when the command exited with status 0. */
- (BOOL)isSuccess;

/** Backward-compatible alias for isSuccess. */
- (BOOL)succeeded;

/**
 * Returns nil when isSuccess is YES.
 * Returns an NSError in PMCommandRunnerErrorDomain when the command failed,
 * with the stderr output as the localized description.
 */
- (nullable NSError *)asNSError;

@end

NS_ASSUME_NONNULL_END
