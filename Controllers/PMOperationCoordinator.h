/*
   Project: PrintManager
   Module:  PMOperationCoordinator
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class PMSecurityManager;
@class PMAuditLogger;

/**
 * PMOperationCoordinator
 *
 * Shared helper for the sub-controllers that execute CUPS write
 * operations: it audit-logs each operation and provides alert helpers.
 *
 * Privileged operations are carried out by the printmanagerd daemon,
 * which authenticates the caller (lpadmin via SO_PEERCRED) and validates
 * every request. There is no in-process privilege escalation and no
 * backend to choose, so the former privilege-picker modal is gone; the
 * confirm methods simply verify writes are available and record the audit
 * entry.
 */
@interface PMOperationCoordinator : NSObject

/** Injected by PrintManagerController during init. */
@property (nonatomic, retain) PMSecurityManager *securityManager;
@property (nonatomic, retain) PMAuditLogger     *auditLogger;

/**
 * Authorize a write operation before it is dispatched to the daemon. Returns
 * YES when writes are available (daemon backend present) and records an audit
 * entry. Used for Create, Modify and Delete alike — the daemon is the authority
 * on whether the operation is actually allowed (SO_PEERCRED / lpadmin).
 */
- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command;

/** Writes in the audit log how an authorized operation ended. `failures` has
 *  the messages of what went wrong; `done` tells whether the main change was
 *  made in spite of them. Can be called from any thread. */
- (void)recordResultOfOperation:(NSString *)operation
                         target:(NSString *)target
                        command:(NSString *)command
                           done:(BOOL)done
                       failures:(nullable NSArray *)failures;

/** Show the result of an operation in an alert sheet. */
- (void)showOperationResultWithSuccessMessage:(nullable NSString *)successMessage
                                        error:(nullable NSError *)error
                                        title:(NSString *)title;

/** Show a plain informational alert. */
- (void)showMessage:(NSString *)message title:(NSString *)title;

/** Show long, potentially multi-screen text in a scrollable, resizable
 *  window (read-only NSTextView). Use this instead of showMessage: when the
 *  content can exceed the height of an alert panel — e.g. the audit log. */
- (void)showScrollableText:(NSString *)text title:(NSString *)title;

@end

NS_ASSUME_NONNULL_END
