/*
   Project: PrintManager
   Module:  PMDaemonServer
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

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
