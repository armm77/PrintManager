#import "PMCommandResult.h"
#import "../Models/PMErrorDomain.h"
#import "../Models/PMMemory.h"

@implementation PMCommandResult

@synthesize standardOutput    = _standardOutput;
@synthesize standardError     = _standardError;
@synthesize terminationStatus = _terminationStatus;

- (BOOL)isSuccess
{
    return (_terminationStatus == 0);
}

- (BOOL)succeeded
{
    return [self isSuccess];
}

- (nullable NSError *)asNSError
{
    if ([self isSuccess]) return nil;

    NSString *message = ([_standardError length] > 0)
        ? _standardError
        : [NSString stringWithFormat:
            NSLocalizedString(@"Command exited with status %d.",
                              @"Command exit status error"), _terminationStatus];

    return [NSError errorWithDomain:PMCommandRunnerErrorDomain
                               code:PMCommandRunnerErrorLaunchException
                           userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@end
