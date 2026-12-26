/*
   Project: PrintManager
   Module:  PMTableSetup
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMTableSetup.h"

void PMSetupTable(NSTableView *table, NSArray<NSString *> *identifiers,
                  const CGFloat *widths, NSRect frame)
{
    [table setHeaderView:nil];
    [table setGridStyleMask:0];
    [table setIntercellSpacing:NSMakeSize(0.0, 0.0)];

    for (NSUInteger i = 0; i < [identifiers count]; i++) {
        NSString *identifier = [identifiers objectAtIndex:i];
        if (i >= [[table tableColumns] count])
            [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:identifier]];
        NSTableColumn *column = [[table tableColumns] objectAtIndex:i];
        [column setIdentifier:identifier];
        [column setWidth:widths[i]];
        [column setMinWidth:widths[i]];
        [column setMaxWidth:widths[i]];
    }

    NSView       *superview  = [table superview];
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:frame];
    [scrollView setHasVerticalScroller:YES];
    [scrollView setHasHorizontalScroller:NO];
    [scrollView setAutohidesScrollers:NO];
    [scrollView setBorderType:NSBezelBorder];
    [scrollView setAutoresizingMask:[table autoresizingMask]];
    [table removeFromSuperview];
    [table setFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [table setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [scrollView setDocumentView:table];
    [superview addSubview:scrollView];
}
