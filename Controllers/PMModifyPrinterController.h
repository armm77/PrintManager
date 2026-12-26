/*
   Project: PrintManager
   Module:  PMModifyPrinterController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrinterFormController.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPaperSize;
@class PMPrinter;

/**
 * PMModifyPrinterController
 *
 * The window to modify or delete a printer. File owner of ModifyPrinter.gorm.
 */
@interface PMModifyPrinterController : PMPrinterFormController
{
@private
    IBOutlet NSWindow      *modifyWindow;
    IBOutlet NSTextField   *modifyNameTextField;
    IBOutlet NSTextField   *modifyDescriptionTextField;
    IBOutlet NSTextField   *modifyLocationTextField;
    IBOutlet NSPopUpButton *modifyCommunicationPopUpButton;
    IBOutlet NSTextField   *modifyHostNameTextField;
    IBOutlet NSTextField   *modifyPortTextField;
    IBOutlet NSTextField   *modifyQueuePathTextField;
    IBOutlet NSTextField   *modifyURITextField;
    IBOutlet NSTextField   *modifyIPAddressTextField;
    IBOutlet NSPopUpButton *modifyMakePopupButton;
    IBOutlet NSPopUpButton *modifyModelPopUpButton;
    IBOutlet NSPopUpButton *modifyPaperSizePopupButton;
    IBOutlet NSPopUpButton *modifyResolutionPopup;
    IBOutlet NSPopUpButton *modifyDuplexPopup;
    IBOutlet NSPopUpButton *modifyInputSlotPopup;
    IBOutlet NSButton      *modifyEnabledButton;
    IBOutlet NSButton      *modifyAcceptingJobsButton;
    IBOutlet NSButton      *modifySharedButton;
    IBOutlet NSButton      *modifyDefaultCheckBox;
    IBOutlet NSButton      *modifyOKButton;
    IBOutlet NSButton      *modifyCancelButton;
    IBOutlet NSButton      *modifyDeleteButton;

    NSString               *_requested;     /* the printer about to be shown */
    NSString               *_proposedQueue; /* that of the protocol just chosen */

    NSArray<PMDriver *>    *_drivers;
    PMDriver               *_installed;     /* first item of the models */
    NSString               *_driverName;    /* of the installed one */
    NSString               *_driverFile;

    /* What the controls gave on opening, to send only what changes. */
    NSString               *_initialURI;
    NSString               *_initialPaper;
    NSString               *_initialModel;
    NSDictionary           *_initialOptions;
    NSDictionary           *_driverDefaults;    /* PPD keyword → its default */
    BOOL                    _wasDefault;
}

/** Asks CUPS for the printer in the background and opens the window with it. */
- (void)showPrinter:(nullable PMPrinter *)printer;

- (IBAction)modifyProtocolPopupChanged:(nullable id)sender;
- (IBAction)modifyMakePopupChanged:(nullable id)sender;
- (IBAction)modifyModelPopupChanged:(nullable id)sender;
/** The options are read on accepting; the actions are there for the .gorm. */
- (IBAction)modifyResolutionPopupChanged:(nullable id)sender;
- (IBAction)modifyDuplexPopupChanged:(nullable id)sender;
- (IBAction)modifyInputSlotPopupChanged:(nullable id)sender;
- (IBAction)deleteModifiedPrinter:(nullable id)sender;
- (IBAction)cancelModifyPrinter:(nullable id)sender;
- (IBAction)okModifyPrinter:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
