/*
   Project: PrintManager
   Module:  PMFoundPrinter
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMFoundPrinter.h"
#import "PMDeviceURI.h"
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"

@implementation PMFoundPrinter

/* A text of the dictionary, or an empty one. */
static NSString *PMText(NSDictionary *dictionary, NSString *key)
{
    id value = [dictionary objectForKey:key];
    if (![value isKindOfClass:[NSString class]]) return @"";
    return [value stringByTrimmingCharactersInSet:
               [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/* A field of an IEEE 1284 identification, "MFG:HP;MDL:LaserJet;CMD:PCL,PS;". */
static NSString *PMDeviceIDField(NSString *deviceID, NSArray<NSString *> *names)
{
    for (NSString *field in [deviceID componentsSeparatedByString:@";"]) {
        NSRange colon = [field rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *name = [[field substringToIndex:colon.location]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([names containsObject:[name uppercaseString]])
            return [field substringFromIndex:NSMaxRange(colon)];
    }
    return @"";
}

+ (instancetype)printerWithDictionary:(NSDictionary *)dictionary
{
    NSString *uri = PMText(dictionary, @PMDaemonFoundURI);
    if ([uri length] == 0) return nil;

    PMFoundPrinter *printer = [[self alloc] init];
    printer->_URI      = [uri copy];
    printer->_location = [PMText(dictionary, @PMDaemonFoundLocation) copy];

    /* CUPS says "Unknown" when the printer does not tell its model. */
    NSString *model = PMText(dictionary, @PMDaemonFoundModel);
    if ([model length] == 0 || [model caseInsensitiveCompare:@"Unknown"] == NSOrderedSame)
        model = PMText(dictionary, @PMDaemonFoundInfo);
    if ([model length] == 0) model = [PMDeviceURI hostOfURI:uri];
    printer->_model = [model copy];

    NSMutableArray *languages = [NSMutableArray array];
    NSString       *commands  = PMDeviceIDField(PMText(dictionary, @PMDaemonFoundDeviceID),
                                                @[ @"CMD", @"COMMAND SET" ]);
    for (NSString *language in [commands componentsSeparatedByString:@","])
        [languages addObject:[[language uppercaseString] stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    printer->_languages = [languages copy];
    return printer;
}

- (NSString *)place
{
    /* What Bonjour gives as host is the name of the printer. */
    if ([PMDeviceURI URINeedsHost:_URI]) return [PMDeviceURI hostOfURI:_URI];
    return [[[_URI componentsSeparatedByString:@":"] objectAtIndex:0] uppercaseString];
}

- (NSString *)proposedName
{
    NSCharacterSet *forbidden = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *word in [_model componentsSeparatedByCharactersInSet:forbidden])
        if ([word length] > 0) [words addObject:word];
    NSString *name = [words componentsJoinedByString:@"_"];
    return [name length] > 127 ? [name substringToIndex:127] : name;
}

@end
