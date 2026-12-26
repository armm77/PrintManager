/*
   Project: PrintManager
   Module:  PMPrintJob
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPrintJob : NSObject <NSCopying>

@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, copy) NSString *owner;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *status;
/** The name of the paper, such as "A4"; nil for the one of the printer. */
@property (nonatomic, copy, nullable) NSString *paper;
/** How many pages it has; 0 if CUPS does not know. */
@property (nonatomic, assign) NSInteger pages;
@property (nonatomic, assign) NSInteger sizeKB;

@end

NS_ASSUME_NONNULL_END
