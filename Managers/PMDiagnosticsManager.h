/*
   Project: PrintManager
   Module:  PMDiagnosticsManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMDiagnosticsManager : NSObject

- (NSString *)environmentDiagnosticsSummary;
- (NSString *)pathForExecutableNamed:(NSString *)name;
- (BOOL)resourceExistsInMainBundle:(NSString *)resourceName;


@end

NS_ASSUME_NONNULL_END
