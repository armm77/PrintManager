/*
   Project: PrintManager
   Module:  PMPaperSize
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPaperSize : NSObject <NSCopying>

@property (nonatomic, copy)   NSString *keyword;
@property (nonatomic, copy)   NSString *displayName;
@property (nonatomic, assign) double    widthPts;
@property (nonatomic, assign) double    heightPts;

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName
                       widthPts:(double)w
                      heightPts:(double)h;

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName;

+ (NSArray<PMPaperSize *> *)builtinPaperSizes;

+ (nullable instancetype)builtinPaperSizeForKeyword:(NSString *)keyword;

@end

NS_ASSUME_NONNULL_END
