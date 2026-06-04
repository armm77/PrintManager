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
 * operations: it audit-logs each operation and provides alert/spinner
 * helpers.
 *
 * Privileged operations are carried out by the printmanagerd daemon,
 * which authenticates the caller (lpadmin via SO_PEERCRED) and validates
 * every request. There is no in-process privilege escalation and no
 * backend to choose, so the former privilege-picker modal is gone; the
 * confirm methods simply verify writes are available and record the audit
 * entry.
 */
@interface PMOperationCoordinator : NSObject
{
    NSInteger _spinnerCount;  /* reference count for nested beginSpinner/endSpinner */
}

/** Injected by PrintManagerController during init. */
@property (nonatomic, retain) PMSecurityManager *securityManager;
@property (nonatomic, retain) PMAuditLogger     *auditLogger;

/**
 * Authorize a standard (reversible) operation. Returns YES when writes are
 * available (daemon backend present); records an audit entry. Use this for
 * Create and Modify operations.
 */
- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command;

/**
 * Authorize a destructive (irreversible) operation. Behaves like the
 * standard variant; the daemon is the authority on whether it is allowed.
 * Use this for Delete Printer.
 */
- (BOOL)confirmPrivilegeForDestructiveOperation:(NSString *)operation
                                         target:(NSString *)target
                                        command:(NSString *)command;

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

/** Show the system spinning wait cursor. Calls are reference-counted —
 *  every beginSpinner must be paired with an endSpinner on the main thread. */
- (void)beginSpinner;

/** Hide the spinning wait cursor (decrements reference count). */
- (void)endSpinner;

NS_ASSUME_NONNULL_END
@end
