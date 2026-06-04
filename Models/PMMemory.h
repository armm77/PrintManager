/*
   Project: PrintManager
   Module:  PMMemory
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/*
 * PMMemory.h
 * ARC / non-ARC compatibility helpers for GNUstep/libobjc2 builds.
 */
#import <Foundation/Foundation.h>

#ifndef PM_AUTORELEASE
# if __has_feature(objc_arc)
#  define PM_AUTORELEASE(obj) (obj)
#  define PM_RELEASE(obj) do { (void)(obj); } while (0)
#  define PM_RETAIN(obj) do { (void)(obj); } while (0)
#  define PM_SUPER_DEALLOC() do { } while (0)
# else
#  define PM_AUTORELEASE(obj) [(obj) autorelease]
#  define PM_RELEASE(obj) [(obj) release]
#  define PM_RETAIN(obj) [(obj) retain]
#  define PM_SUPER_DEALLOC() [super dealloc]
# endif
#endif
