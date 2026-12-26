/*
   Project: PrintManager
   Module:  PMPrintersController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "../Managers/PMPrinterManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMOperationCoordinator;
@class PMSecurityManager;
@class PMPrinter;

/**
 * PMPrintersController
 *
 * Manages the Printers.gorm window: the printer list table, toolbar
 * buttons (New, Configure, Queue, Pause, Test), and detail text fields.
 *
 * File owner of Printers.gorm.
 * Injected dependencies: printerManager, operationCoordinator.
 */
@interface PMPrintersController : NSObject
    <NSTableViewDataSource, NSTableViewDelegate,
     NSWindowDelegate, PMPrinterManagerDelegate>
{
@private
    IBOutlet NSWindow     *printersWindow;
    IBOutlet NSTableView  *printersTableView;
    IBOutlet NSTextField  *statusTextField;

    IBOutlet NSButton     *queueButton;
    IBOutlet NSButton     *createButton;
    IBOutlet NSButton     *modifyButton;
    IBOutlet NSButton     *testButton;

    NSMutableArray        *_printers;
    NSTimer               *_refreshTimer;
    NSString              *_lastListSignature;
    BOOL                   _isFetching;
    BOOL                   _fetchAgain;
    BOOL                   _alertIfFails;  /* and not only say it in the note */
}

/** Cached printer list — updated on every refresh. */
@property (nonatomic, readonly) NSArray *printers;

/** Injected by PrintManagerController. */
@property (nonatomic, assign) PMPrinterManager       *printerManager;
@property (nonatomic, assign) PMOperationCoordinator *operationCoordinator;
@property (nonatomic, assign) PMSecurityManager      *securityManager;
- (IBAction)showPrintersWindow:(id)sender;


/** Returns the currently selected PMPrinter, or nil. */
- (PMPrinter *)selectedPrinter;

/** Reload the printer list from CUPS in the background, with an alert if it
 *  does not answer. */
- (IBAction)refreshPrinters:(nullable id)sender;

/** IBActions wired in Printers.gorm. */
- (IBAction)queuePrinter:(id)sender;
- (IBAction)createPrinter:(id)sender;
- (IBAction)modifyPrinter:(id)sender;
- (IBAction)printTestPage:(id)sender;


@end

NS_ASSUME_NONNULL_END
