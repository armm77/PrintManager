/*
   Project: PrintManager
   Module:  PMDriver
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMDriver.h"

@implementation PMDriver

- (instancetype)initWithEntry:(NSString *)entry
                          key:(NSString *)key
                         make:(NSString *)make
                         name:(NSString *)name
{
    self = [super init];
    if (self) {
        _entry = [entry copy];
        _key   = [key copy];
        _make  = [make copy];
        _name  = [name copy];
    }
    return self;
}

+ (instancetype)driverWithEntry:(NSString *)entry
{
    NSCharacterSet *blanks = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *field[3] = { @"", @"", @"" };
    NSArray  *fields   = [entry componentsSeparatedByString:@"\t"];
    for (NSUInteger i = 0; i < 3 && i < [fields count]; i++)
        field[i] = [[fields objectAtIndex:i] stringByTrimmingCharactersInSet:blanks];

    if ([field[0] length] == 0) return nil;
    return [[self alloc] initWithEntry:entry
                                   key:field[0]
                                  make:[field[1] length] > 0 ? field[1] : @"Generic"
                                  name:[field[2] length] > 0 ? field[2] : field[0]];
}

+ (instancetype)installedDriverWithTitle:(NSString *)title
{
    return [[self alloc] initWithEntry:@"" key:@"" make:@"" name:title];
}

+ (NSString *)baseNameOfFile:(NSString *)file
{
    return [[file lastPathComponent] stringByDeletingPathExtension] ?: @"";
}

@end
