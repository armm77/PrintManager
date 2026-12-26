/*
   Project: PrintManager
   Module:  PMAuditLogger
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMAuditLogger : NSObject

- (NSString *)logDirectoryPath;
- (NSString *)logFilePath;
- (BOOL)ensureLogDirectoryWithError:(NSError * _Nullable * _Nullable)error;
- (BOOL)logOperation:(NSString *)operation
              target:(NSString *)target
             command:(NSString *)command
              status:(NSString *)status
             message:(NSString *)message;
- (NSString *)tailWithMaximumLines:(NSUInteger)maximumLines;
- (NSUInteger)maximumLogSizeBytes;
- (NSUInteger)maximumRotatedLogFiles;
- (BOOL)rotateLogIfNeededWithError:(NSError * _Nullable * _Nullable)error;
- (BOOL)clearLogWithError:(NSError * _Nullable * _Nullable)error;


@end

NS_ASSUME_NONNULL_END
