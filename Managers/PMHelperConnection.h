/*
   Project: PrintManager
   Module:  PMHelperConnection
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMHelperConnection.h
 *
 * Socket client for the printmanagerd Unix domain socket.
 * Replaces the NSTask fork+exec path when PM_USE_DAEMON=1.
 *
 * Thread safety: safe to call from any background thread — each call
 * opens a new connection, sends a request, reads the response, and closes.
 * No shared state between calls.
 *
 * Usage:
 *   PMHelperConnection *conn = [[PMHelperConnection alloc] init];
 *   NSError *err = nil;
 *   NSDictionary *result = [conn sendAction:@"set-paper-size"
 *                                  printer:@"HP-m1"
 *                                   params:@{ @"media": @"A4" }
 *                                    error:&err];
 *   if (!result || ![result[@"ok"] boolValue]) {
 *       // handle error
 *   }
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMHelperConnection : NSObject

/** Send a single action request to printmanagerd and return the parsed response.
 *
 *  Returns nil and sets error if:
 *    - The daemon socket is not available (daemon not running)
 *    - The connection times out
 *    - The response JSON is malformed
 *
 *  Returns a dictionary with at minimum {"ok": bool, "error": string|null}
 *  on both success and daemon-side failures.
 *
 *  printer and params are optional — pass nil for actions that don't need them.
 */
- (nullable NSDictionary *)sendAction:(NSString *)action
                              printer:(nullable NSString *)printer
                               params:(nullable NSDictionary *)params
                                error:(NSError * _Nullable *)error;

/** Convenience: send a job-targeted action (delete-job, hold-job, resume-job).
 *  Uses 'job' key instead of 'printer'. */
- (nullable NSDictionary *)sendAction:(NSString *)action
                                  job:(NSString *)jobID
                                error:(NSError * _Nullable *)error;

/** Returns YES if the daemon socket file exists and is a socket.
 *  Does NOT verify that the daemon is actually running. */
+ (BOOL)daemonSocketAvailable;

/** Returns a descriptive NSError for "daemon not running" conditions. */
+ (NSError *)daemonNotRunningError;

@end

NS_ASSUME_NONNULL_END
