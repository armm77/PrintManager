/*
   Project: PrintManager
   Module:  PMWritableManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMWritableManager
 *
 * Formal protocol adopted by every manager that can execute privileged
 * CUPS write operations (PMPrinterManager, PMQueueManager). Privileged
 * operations are carried out by the printmanagerd daemon; there is no
 * in-process privilege mode to select, so the protocol now only exposes
 * whether write operations are available.
 */
@protocol PMWritableManager <NSObject>

@required

/**
 * Returns YES when privileged CUPS write operations are available
 * (i.e. the daemon backend is present). When NO, mutating methods are
 * no-ops and return NO / a descriptive NSError.
 */
- (BOOL)writeOperationsEnabled;

NS_ASSUME_NONNULL_END
@end
