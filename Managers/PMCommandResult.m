/*
   Project: PrintManager
   Module:  PMCommandResult
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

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
