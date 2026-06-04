/*
   Project: PrintManager
   Module:  PMDaemonDispatcher
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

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
