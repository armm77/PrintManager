/*
   Project: PrintManager
   Module:  PMPrinter
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPrinter : NSObject <NSCopying>

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *deviceURI;
@property (nonatomic, copy) NSString *location;
@property (nonatomic, copy) NSString *printerDescription;
/** Make and model, as its driver says. */
@property (nonatomic, copy, nullable) NSString *makeAndModel;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) NSString *stateMessage;
@property (nonatomic, copy) NSString *paperSize;
@property (nonatomic, assign, getter=isDefaultPrinter) BOOL defaultPrinter;
@property (nonatomic, assign, getter=isPaused) BOOL paused;
@property (nonatomic, assign, getter=isAcceptingJobs) BOOL acceptingJobs;
@property (nonatomic, assign, getter=isShared) BOOL shared;

- (instancetype)initWithName:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
