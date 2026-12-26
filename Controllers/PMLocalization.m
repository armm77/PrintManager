/*
   Project: PrintManager
   Module:  PMLocalization
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMLocalization.h"
#import "../Models/PMPrinter.h"

/* A text without translation comes back as it is. */
static NSString *PMWindowText(NSString *text)
{
    if (![text length]) return text ?: @"";
    return [[NSBundle mainBundle] localizedStringForKey:text
                                                  value:text
                                                  table:@"Windows"];
}

/* Checkboxes in a row: the places they have in the .gorm are too narrow for
 * some titles, so each gets the width it needs and the rest is shared. */
static void PMSpreadSwitches(NSArray *switches)
{
    if ([switches count] < 2) return;
    NSArray *row = [switches sortedArrayUsingComparator:
        ^NSComparisonResult(NSButton *a, NSButton *b) {
            CGFloat xa = NSMinX([a frame]), xb = NSMinX([b frame]);
            return xa < xb ? NSOrderedAscending
                 : xa > xb ? NSOrderedDescending : NSOrderedSame;
        }];
    CGFloat y = NSMinY([[row objectAtIndex:0] frame]);
    CGFloat needed = 0.0;
    for (NSButton *b in row) {
        if (fabs(NSMinY([b frame]) - y) > 2.0) return;    /* not one row */
        needed += ceil([[b cell] cellSize].width);
    }
    CGFloat x    = NSMinX([[row objectAtIndex:0] frame]);
    CGFloat free = NSMaxX([[[row objectAtIndex:0] superview] bounds]) - x - needed;
    CGFloat gap  = MAX(0.0, floor(free / (CGFloat)[row count]));
    for (NSButton *b in row) {
        NSRect f = [b frame];
        f.origin.x   = x;
        f.size.width = ceil([[b cell] cellSize].width);
        [b setFrame:f];
        x = NSMaxX(f) + gap;
    }
}

static void PMLocalizeView(NSView *view)
{
    if ([view isKindOfClass:[NSPopUpButton class]]) return;   /* the code fills it */

    if ([view isKindOfClass:[NSBox class]]) {
        NSBox *box = (NSBox *)view;
        [box setTitle:PMWindowText([box title])];
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSButton *button = (NSButton *)view;
        [button setTitle:PMWindowText([button title])];
        return;
    } else if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        if (![field isEditable])
            [field setStringValue:PMWindowText([field stringValue])];
        return;
    }

    NSMutableArray *switches = [NSMutableArray array];
    for (NSView *sub in [NSArray arrayWithArray:[view subviews]]) {
        PMLocalizeView(sub);
        if ([sub isKindOfClass:[NSButton class]]
            && [[(NSButton *)sub cell] imagePosition] == NSImageLeft)
            [switches addObject:sub];
    }
    PMSpreadSwitches(switches);
}

void PMLocalizeWindow(NSWindow *window)
{
    if (!window) return;
    [window setTitle:PMWindowText([window title])];
    PMLocalizeView([window contentView]);
}

void PMLocalizeMenu(NSMenu *menu)
{
    for (NSMenuItem *item in [menu itemArray]) {
        [item setTitle:PMWindowText([item title])];
        if ([item hasSubmenu]) {
            NSMenu *submenu = [item submenu];
            [submenu setTitle:PMWindowText([submenu title])];
            PMLocalizeMenu(submenu);
        }
    }
    [menu sizeToFit];
}

/* The commonest printer-state-reasons of CUPS, without the "-error",
 * "-warning" or "-report" that may follow them. nil if there is nothing to
 * tell; one that is not known is shown as CUPS gives it. */
static NSString *PMReasonText(NSString *reason)
{
    for (NSString *end in @[ @"-error", @"-warning", @"-report" ])
        if ([reason hasSuffix:end])
            reason = [reason substringToIndex:[reason length] - [end length]];

    if ([reason length] == 0 || [reason isEqualToString:@"none"]
        || [reason isEqualToString:@"paused"]) return nil;
    if ([reason isEqualToString:@"media-empty"] || [reason isEqualToString:@"media-needed"])
        return NSLocalizedString(@"out of paper", @"Printer state reason");
    if ([reason isEqualToString:@"media-low"])
        return NSLocalizedString(@"paper low", @"Printer state reason");
    if ([reason isEqualToString:@"media-jam"])
        return NSLocalizedString(@"paper jam", @"Printer state reason");
    if ([reason isEqualToString:@"toner-empty"] || [reason isEqualToString:@"marker-supply-empty"])
        return NSLocalizedString(@"out of toner", @"Printer state reason");
    if ([reason isEqualToString:@"toner-low"] || [reason isEqualToString:@"marker-supply-low"])
        return NSLocalizedString(@"toner low", @"Printer state reason");
    if ([reason isEqualToString:@"cover-open"] || [reason isEqualToString:@"door-open"])
        return NSLocalizedString(@"cover open", @"Printer state reason");
    if ([reason isEqualToString:@"offline"])
        return NSLocalizedString(@"offline", @"Printer state reason");
    if ([reason isEqualToString:@"connecting-to-device"])
        return NSLocalizedString(@"connecting", @"Printer state reason");
    return reason;
}

NSString *PMPrinterStatusText(PMPrinter *printer)
{
    NSString *state = [printer state];
    if ([printer isPaused])
        state = NSLocalizedString(@"Paused", @"Printer state");
    else if ([state isEqualToString:@"printing"])
        state = NSLocalizedString(@"Printing", @"Printer state");
    else if ([state isEqualToString:@"idle"])
        state = NSLocalizedString(@"Idle", @"Printer state");

    NSMutableArray *parts = [NSMutableArray arrayWithObject:(state ?: @"")];
    if (![printer isAcceptingJobs])
        [parts addObject:NSLocalizedString(@"rejecting jobs", @"Printer state")];
    for (NSString *reason in [[printer stateMessage] componentsSeparatedByString:@","]) {
        NSString *text = PMReasonText(reason);
        if (text && ![parts containsObject:text]) [parts addObject:text];
    }
    return [parts componentsJoinedByString:@", "];
}

NSString *PMJobStatusText(NSString *status)
{
    if ([status isEqualToString:@"pending"])
        return NSLocalizedString(@"Waiting", @"Print job state");
    if ([status isEqualToString:@"held"])
        return NSLocalizedString(@"Printing is paused", @"Selected print job paused status");
    if ([status isEqualToString:@"stopped"])
        return NSLocalizedString(@"Stopped", @"Print job state");
    if ([status isEqualToString:@"canceled"])
        return NSLocalizedString(@"Canceled", @"Print job state");
    if ([status isEqualToString:@"aborted"])
        return NSLocalizedString(@"Aborted", @"Print job state");
    if ([status isEqualToString:@"completed"])
        return NSLocalizedString(@"Completed", @"Print job state");
    if ([status length] == 0 || [status isEqualToString:@"processing"]
        || [status isEqualToString:@"queued"])
        return NSLocalizedString(@"Printing", @"Selected print job printing status");
    return status;
}
