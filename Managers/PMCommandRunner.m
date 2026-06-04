/*
   Project: PrintManager
   Module:  PMCommandRunner
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMCommandRunner.h"
#import "PMCommandResult.h"
#import "../Models/PMMemory.h"
#import "../Models/PMErrorDomain.h"

@implementation PMCommandRunner

- (NSString *)firstExistingExecutableFromCandidates:(NSArray *)candidates
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSEnumerator *enumerator = [candidates objectEnumerator];
    NSString *path = nil;
    while ((path = [enumerator nextObject])) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:path isDirectory:&isDir] && !isDir && [fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

- (NSString *)sudoPath
{
    return [self firstExistingExecutableFromCandidates:[NSArray arrayWithObjects:
        @"/usr/bin/sudo", @"/bin/sudo", @"/usr/local/bin/sudo", nil]];
}

- (NSString *)pkexecPath
{
    return [self firstExistingExecutableFromCandidates:[NSArray arrayWithObjects:
        @"/usr/bin/pkexec", @"/bin/pkexec", @"/usr/local/bin/pkexec", nil]];
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:PMCommandRunnerErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:(description ? description : @"Command error")
                                                                forKey:NSLocalizedDescriptionKey]];
}

- (PMCommandResult *)runCommand:(NSString *)launchPath
                      arguments:(NSArray *)arguments
                          error:(NSError **)error
{
    return [self runCommand:launchPath
                  arguments:arguments
              privilegeMode:PMCommandPrivilegeModeNone
                      error:error];
}

- (PMCommandResult *)runCommand:(NSString *)launchPath
                      arguments:(NSArray *)arguments
                  privilegeMode:(PMCommandPrivilegeMode)privilegeMode
                          error:(NSError **)error
{
    if ([launchPath length] == 0) {
        if (error) *error = [self errorWithCode:1 description:@"Empty command path"];
        return nil;
    }

    NSString *effectiveLaunchPath = launchPath;
    NSArray *effectiveArguments = (arguments ? arguments : [NSArray array]);

    if (privilegeMode == PMCommandPrivilegeModeSudo) {
        NSString *sudo = [self sudoPath];
        if ([sudo length] == 0) {
            if (error) *error = [self errorWithCode:3 description:@"sudo command not found"];
            return nil;
        }
        /* Do NOT use -n (non-interactive). With NOPASSWD configured in sudoers,
         * sudo runs without prompting. Using -n would cause sudo to fail
         * immediately if the sudoers rule requires a password for any reason,
         * giving the user no chance to authenticate. Without -n, if NOPASSWD
         * is missing, sudo falls back to asking for a password via the
         * system agent — which is the correct UX for that case. */
        NSMutableArray *privilegedArguments = [NSMutableArray arrayWithObject:launchPath];
        [privilegedArguments addObjectsFromArray:effectiveArguments];
        effectiveLaunchPath = sudo;
        effectiveArguments = privilegedArguments;
    } else if (privilegeMode == PMCommandPrivilegeModePkexec) {
        NSString *pkexec = [self pkexecPath];
        if ([pkexec length] == 0) {
            if (error) *error = [self errorWithCode:4 description:@"pkexec command not found"];
            return nil;
        }
        NSMutableArray *privilegedArguments = [NSMutableArray arrayWithObject:launchPath];
        [privilegedArguments addObjectsFromArray:effectiveArguments];
        effectiveLaunchPath = pkexec;
        effectiveArguments = privilegedArguments;
    }

    NSTask *task = [[NSTask alloc] init];
    NSPipe *stdoutPipe = [NSPipe pipe];
    NSPipe *stderrPipe = [NSPipe pipe];
    PMCommandResult *result = [[PMCommandResult alloc] init];

    [task setLaunchPath:effectiveLaunchPath];
    [task setArguments:effectiveArguments];
    [task setStandardOutput:stdoutPipe];
    [task setStandardError:stderrPipe];

    @try {
        [task launch];
        [task waitUntilExit];
    }
    @catch (NSException *exception) {
        if (error) *error = [self errorWithCode:2 description:[exception reason]];
        return nil;
    }

    NSData *stdoutData = [[stdoutPipe fileHandleForReading] readDataToEndOfFile];
    NSData *stderrData = [[stderrPipe fileHandleForReading] readDataToEndOfFile];

    NSString *stdoutString = [[NSString alloc] initWithData:stdoutData encoding:NSUTF8StringEncoding];
    NSString *stderrString = [[NSString alloc] initWithData:stderrData encoding:NSUTF8StringEncoding];

    [result setStandardOutput:(stdoutString ? stdoutString : @"")];
    [result setStandardError:(stderrString ? stderrString : @"")];
    [result setTerminationStatus:[task terminationStatus]];


    return result;
}

@end
