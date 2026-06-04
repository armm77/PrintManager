/*
   Project: PrintManager
   Module:  PMDaemonValidation
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMDaemonValidation.h
 *
 * Single trust-boundary input gate for printmanagerd.
 *
 * The daemon authenticates the *caller* with SO_PEERCRED (the caller must
 * be a member of group lpadmin). That answers "who is calling" — it does
 * NOT answer "is this particular request safe". Being in lpadmin means
 * "may administer printers", not "may drive root to do arbitrary things".
 * A member of lpadmin — or a buggy / compromised app running with their
 * credentials — must not be able to push the daemon beyond printer
 * administration. Every value that reaches an IPP attribute, a filesystem
 * path, or the /etc/cups/lpoptions writer is validated here, before any
 * privileged work happens.
 */

#ifndef PM_DAEMON_VALIDATION_H
#define PM_DAEMON_VALIDATION_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* Validate a decoded request dictionary. Call ONCE at the very top of
 * -[PMDaemonDispatcher dispatchRequest:callerUID:], before any IPP or
 * filesystem operation.
 *
 * Returns YES if the request is well-formed AND every field is safe for
 * the requested action. Returns NO and sets *errorMessage (an autoreleased
 * string, safe under both ARC and MRC) otherwise.
 *
 * Fails closed: anything unrecognised, mistyped (e.g. a JSON object where
 * a string is required), or carrying an unsafe value is rejected. */
BOOL PMDaemonValidateRequest(NSDictionary *request,
                             NSString * _Nullable * _Nullable errorMessage);

NS_ASSUME_NONNULL_END

#endif /* PM_DAEMON_VALIDATION_H */
