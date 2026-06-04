/*
   Project: PrintManager
   Module:  PMSecurityManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMSecurityManager
 *
 * Reports on the app's authorisation state for printer administration.
 * Privileged operations run in the printmanagerd daemon (single backend);
 * this class no longer selects or probes sudo/pkexec/helper modes.
 */
@interface PMSecurityManager : NSObject

/** Always YES: the daemon is the privileged write backend. */
- (BOOL)writeOperationsEnabled;

/** YES if the current user belongs to the 'lpadmin' group (CUPS admin),
 *  i.e. is allowed to talk to the daemon's socket. */
- (BOOL)currentUserIsAdministrator;

/** YES if writes are enabled AND the current user is an administrator. */
- (BOOL)currentUserCanAdministerPrinters;

/** Human-readable summary of the current security/authorisation state
 *  (backend, socket, lpadmin membership, readiness), for the Security menu. */
- (NSString *)securityStatusSummary;

@end

NS_ASSUME_NONNULL_END
