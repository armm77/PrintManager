/*
   Project: PrintManager
   Module:  PMPrinter
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrinter.h"
#import "PMMemory.h"

@implementation PMPrinter

- (instancetype)init
{
    return [self initWithName:@""];
}

- (instancetype)initWithName:(NSString *)name
{
    self = [super init];
    if (self) {
        _name = [name copy];
        _displayName = [name copy];
        _state = [@"unknown" copy];
        _acceptingJobs = YES;
    }
    return self;
}

- (NSString *)description
{
    return [NSString stringWithFormat:@"<PMPrinter: %@ state=%@ default=%@ uri=%@>",
                                      _name,
                                      _state,
                                      _defaultPrinter ? @"YES" : @"NO",
                                      _deviceURI];
}

- (instancetype)copyWithZone:(NSZone *)zone
{
    PMPrinter *copy = [[[self class] allocWithZone:zone] initWithName:_name];
    copy.displayName        = _displayName;
    copy.deviceURI          = _deviceURI;
    copy.location           = _location;
    copy.printerDescription = _printerDescription;
    copy.state              = _state;
    copy.stateMessage       = _stateMessage;
    copy.paperSize          = _paperSize;
    copy.defaultPrinter     = _defaultPrinter;
    copy.paused             = _paused;
    copy.acceptingJobs      = _acceptingJobs;
    copy.shared             = _shared;
    return copy;
}

- (BOOL)isEqual:(id)object
{
    if (self == object) return YES;
    if (![object isKindOfClass:[PMPrinter class]]) return NO;
    PMPrinter *other = (PMPrinter *)object;
    if (_name == nil && other->_name == nil) return YES;
    return [_name isEqualToString:other->_name];
}

- (NSUInteger)hash
{
    return [_name hash];
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_name               release];
    [_displayName        release];
    [_deviceURI          release];
    [_location           release];
    [_printerDescription release];
    [_state              release];
    [_stateMessage       release];
    [_paperSize          release];
    [super dealloc];
#endif
}

@end
