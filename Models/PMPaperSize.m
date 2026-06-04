/*
   Project: PrintManager
   Module:  PMPaperSize
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPaperSize.h"
#import "PMMemory.h"

@implementation PMPaperSize

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName
                      widthPts:(double)w
                     heightPts:(double)h
{
    self = [super init];
    if (self) {
        _keyword     = [keyword copy];
        _displayName = [displayName copy];
        _widthPts    = w;
        _heightPts   = h;
    }
    return self;
}

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName
{
    return [self initWithKeyword:keyword displayName:displayName
                       widthPts:0 heightPts:0];
}

- (id)copyWithZone:(NSZone *)zone
{
    /* Use the designated initializer — calling bare init leaves
     * _keyword and _displayName as nil since there is no -init
     * in this class (only -initWithKeyword:displayName:...). */
    return [[[self class] allocWithZone:zone]
            initWithKeyword:_keyword
               displayName:_displayName
                  widthPts:_widthPts
                 heightPts:_heightPts];
}

- (NSString *)description
{
    return [NSString stringWithFormat:@"<PMPaperSize %@ (%@) %.0fx%.0fpt>",
            _keyword, _displayName, _widthPts, _heightPts];
}

/* ── Built-in fallback list ─────────────────────────────────────────
 * Used only when no PPD is available and IPP media-supported is empty.
 * Dimensions in PostScript points (1/72 inch).
 * Source: CUPS pwg-media.c standard sizes.
 * ─────────────────────────────────────────────────────────────── */
+ (NSArray *)builtinPaperSizes
{
    static NSArray *sSizes = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sSizes = @[
            [[PMPaperSize alloc] initWithKeyword:@"Letter"
                displayName:@"US Letter"          widthPts:612  heightPts:792],
            [[PMPaperSize alloc] initWithKeyword:@"Legal"
                displayName:@"US Legal"           widthPts:612  heightPts:1008],
            [[PMPaperSize alloc] initWithKeyword:@"A4"
                displayName:@"A4"                 widthPts:595  heightPts:842],
            [[PMPaperSize alloc] initWithKeyword:@"A5"
                displayName:@"A5"                 widthPts:420  heightPts:595],
            [[PMPaperSize alloc] initWithKeyword:@"JIS_B5"
                displayName:@"JIS B5"             widthPts:516  heightPts:729],
            [[PMPaperSize alloc] initWithKeyword:@"B5"
                displayName:@"B5"                 widthPts:499  heightPts:709],
            [[PMPaperSize alloc] initWithKeyword:@"NA_Number-10_4.125x9.5in"
                displayName:@"Envelope #10"       widthPts:297  heightPts:684],
            [[PMPaperSize alloc] initWithKeyword:@"ISO_DL_110x220mm"
                displayName:@"Envelope DL"        widthPts:312  heightPts:624],
            [[PMPaperSize alloc] initWithKeyword:@"Tabloid"
                displayName:@"Tabloid"            widthPts:792  heightPts:1224],
            [[PMPaperSize alloc] initWithKeyword:@"A3"
                displayName:@"A3"                 widthPts:842  heightPts:1191],
            [[PMPaperSize alloc] initWithKeyword:@"ArchB"
                displayName:@"Tabloid Oversize"   widthPts:864  heightPts:1296],
            [[PMPaperSize alloc] initWithKeyword:@"ROC16K_195x270mm"
                displayName:@"ROC 16K"            widthPts:553  heightPts:765],
            [[PMPaperSize alloc] initWithKeyword:@"JIS_Chou3_120x235mm"
                displayName:@"Envelope Choukei 3" widthPts:340  heightPts:666],
            [[PMPaperSize alloc] initWithKeyword:@"SuperB"
                displayName:@"Super B/A3"         widthPts:907  heightPts:1276],
        ];
    });
    return sSizes;
}

+ (nullable instancetype)builtinPaperSizeForKeyword:(NSString *)keyword
{
    if (![keyword length]) return nil;
    for (PMPaperSize *ps in [self builtinPaperSizes]) {
        if ([ps.keyword caseInsensitiveCompare:keyword] == NSOrderedSame)
            return ps;
    }
    return nil;
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_keyword     release];
    [_displayName release];
    [super dealloc];
#endif
}

@end
