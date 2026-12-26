/*
   Project: PrintManager
   Module:  PMQueueController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "../Managers/PMQueueManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMQueueManager;
@class PMOperationCoordinator;
@class PMPrinter;
@class PMPrintJob;

/**
 * PMQueueController
 *
 * Manages the Queue.gorm window: the print-job table and
 * Pause/Continue/Delete buttons.
 *
 * File owner of Queue.gorm.
 * Injected dependencies: queueManager, operationCoordinator.
 */
@interface PMQueueController : NSObject
    <NSTableViewDataSource, NSTableViewDelegate, PMQueueManagerDelegate>
{
@private
    IBOutlet NSWindow    *queueWindow;
    IBOutlet NSTableView *queueJobsTableView;
    IBOutlet NSTextField *queuePrinterNameTextField;
    IBOutlet NSTextField *queueTypeTextField;
    IBOutlet NSTextField *queueStatusTextField;
    IBOutlet NSTextField *queueNoteTextField;
    IBOutlet NSButton    *queuePauseButton;
    IBOutlet NSButton    *queueDeleteButton;

    NSMutableArray *_printJobs;
    NSMutableSet   *_heldQueueJobTargets;
}

@property (nonatomic, assign) PMQueueManager         *queueManager;
@property (nonatomic, assign) PMOperationCoordinator *operationCoordinator;
- (void)showQueueForPrinter:(nullable PMPrinter *)printer;

/** Reload jobs from CUPS for the current printer. */
- (IBAction)refreshQueue:(nullable id)sender;

/** NSWindowDelegate — stops the auto-refresh timer when window closes. */
- (void)windowWillClose:(NSNotification *)notification;

/** IBActions wired in Queue.gorm. */
- (IBAction)toggleQueueJobPause:(id)sender;
- (IBAction)deleteQueueJob:(id)sender;


@end

NS_ASSUME_NONNULL_END
