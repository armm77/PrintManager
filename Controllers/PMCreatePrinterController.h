/*
   Project: PrintManager
   Module:  PMCreatePrinterController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrinterFormController.h"
#import "../Models/PMFoundPrinter.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * PMCreatePrinterController
 *
 * The window to create a printer. File owner of CreatePrinter.gorm.
 */
@interface PMCreatePrinterController : PMPrinterFormController
{
@private
    IBOutlet NSWindow      *createPrinterWindow;
    IBOutlet NSTextField   *createNameTextField;
    IBOutlet NSTextField   *createDescriptionTextField;
    IBOutlet NSTextField   *createLocationTextField;
    IBOutlet NSPopUpButton *createFoundPopupButton;
    IBOutlet NSPopUpButton *createProtocolPopupButton;
    IBOutlet NSTextField   *createHostTextField;
    IBOutlet NSTextField   *createPortTextField;
    IBOutlet NSTextField   *createQueuePathTextField;
    IBOutlet NSTextField   *createDeviceURITextField;
    IBOutlet NSPopUpButton *createMakePopupButton;
    IBOutlet NSPopUpButton *createModelPopupButton;
    IBOutlet NSPopUpButton *createPaperPopupButton;
    IBOutlet NSButton      *createEnabledCheckBox;
    IBOutlet NSButton      *createAcceptingJobsCheckBox;
    IBOutlet NSButton      *createSharedCheckBox;
    IBOutlet NSButton      *createDefaultCheckBox;

    NSArray<PMDriver *>    *_drivers;
    NSString               *_paper;    /* kept when the model changes */
    PMFoundPrinter         *_found;    /* the chosen one, if any */
    BOOL                    _searching;
}

/** Opens the window, empty, and looks for printers. */
- (void)showWindow;

/** Fills the window with the chosen printer, or searches again. */
- (IBAction)foundPopupChanged:(nullable id)sender;
- (IBAction)protocolPopupChanged:(nullable id)sender;
- (IBAction)makePopupChanged:(nullable id)sender;
/** The papers are those of the model. */
- (IBAction)createModelPopupChanged:(nullable id)sender;
- (IBAction)okCreatePrinter:(nullable id)sender;
- (IBAction)cancelCreatePrinter:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
