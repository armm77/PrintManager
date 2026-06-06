/*
   Project: PrintManager
   Module:  PMPrinterFormController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "../Managers/PMPrinterManagerDelegate.h"

#import "../Models/PMPaperSize.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMOperationCoordinator;
@class PMPrintersController;
@class PMPrinter;

/**
 * PMPrinterFormController
 *
 * Manages both the CreatePrinter.gorm window and the ModifyPrinter.gorm
 * window. A single boolean flag (_inCreateMode) distinguishes the two
 * flows, eliminating the need for two separate controller classes.
 *
 * File owner of CreatePrinter.gorm and ModifyPrinter.gorm.
 * Injected dependencies: printerManager, operationCoordinator,
 *                        printersController (to trigger refresh).
 */
@interface PMPrinterFormController : NSObject
    <NSTableViewDataSource, NSTableViewDelegate,
     NSTextFieldDelegate, PMPrinterManagerDelegate>
{
@private
    /* ModifyPrinter.gorm outlets */
    IBOutlet NSWindow     *modifyWindow;
    IBOutlet NSTextField  *modifyNameTextField;
    IBOutlet NSTextField  *modifyStatusTextField;
    IBOutlet NSTextField  *modifyDefaultTextField;
    IBOutlet NSTextField  *modifyURITextField;
    IBOutlet NSTextField  *modifyLocationTextField;
    IBOutlet NSTextField  *modifyDescriptionTextField;
    IBOutlet NSTextField  *modifyAcceptingTextField;
    IBOutlet NSTextField  *modifyPausedTextField;
    IBOutlet NSTextView   *modifyRawInfoTextView;
    IBOutlet NSTextField  *modifyRemoteNameTextField;
    IBOutlet NSTextField  *modifyHostNameTextField;
    IBOutlet NSTextField  *modifyPortTextField;
    IBOutlet NSTextField  *modifyQueuePathTextField;
    IBOutlet NSTextField  *modifyIPAddressTextField;
    IBOutlet NSTableView  *modifyTypesTableView;
    IBOutlet NSPopUpButton *modifyAccessPopUpButton;
    IBOutlet NSPopUpButton *modifyCommunicationPopUpButton;
    IBOutlet NSPopUpButton *modifyModelPopUpButton;
    IBOutlet NSPopUpButton *modifyMakePopupButton;
    IBOutlet NSPopUpButton *modifyPaperSizePopupButton;
    IBOutlet NSButton     *modifyDefaultCheckBox;
    IBOutlet NSButton     *modifySelectHostButton;
    IBOutlet NSButton     *modifyEnabledButton;
    IBOutlet NSButton     *modifyAcceptingJobsButton;
    IBOutlet NSButton     *modifySharedButton;
    IBOutlet NSButton     *modifyTestButton;
    IBOutlet NSButton     *modifyQueueButton;
    IBOutlet NSButton     *modifyOKButton;
    IBOutlet NSButton     *modifyApplyButton;
    IBOutlet NSButton     *modifyCancelButton;
    IBOutlet NSButton     *modifyDeleteButton;

    /* "Options Drivers" box (Phase 3) — popups laid out in Gorm, filled by code */
    IBOutlet NSBox         *modifyOptionsBox;
    IBOutlet NSPopUpButton *modifyResolutionPopup;
    IBOutlet NSPopUpButton *modifyDuplexPopup;
    IBOutlet NSPopUpButton *modifyInputSlotPopup;

    /* CreatePrinter.gorm outlets */
    IBOutlet NSWindow     *createPrinterWindow;
    IBOutlet NSTextField  *createNameTextField;
    IBOutlet NSTextField  *createDescriptionTextField;
    IBOutlet NSTextField  *createLocationTextField;
    IBOutlet NSPopUpButton *createProtocolPopupButton;
    IBOutlet NSTextField  *createHostTextField;
    IBOutlet NSTextField  *createPortTextField;
    IBOutlet NSTextField  *createQueuePathTextField;
    IBOutlet NSTextField  *createDeviceURITextField;
    IBOutlet NSPopUpButton *createModelPopupButton;
    IBOutlet NSPopUpButton *createMakePopupButton;
    IBOutlet NSButton     *createEnabledCheckBox;
    IBOutlet NSButton     *createAcceptingJobsCheckBox;
    IBOutlet NSButton     *createSharedCheckBox;
    IBOutlet NSButton     *createDefaultCheckBox;
    IBOutlet NSButton     *createApplyButton;

    NSMutableArray *_availableDevices;
    NSMutableArray *_availableModels;
    NSArray        *_allAvailableModels;      /* Create catalog — inmutable */
    NSArray        *_modifyAllAvailableModels; /* Modify catalog — inmutable */
    NSString       *_modifyDefaultQueuePath;
    NSArray        *_paperSizes;
    /* Short-lived printerInfo cache — invalidated after any CUPS write */
    NSString       *_cachedPrinterInfoName;
    NSDictionary   *_cachedPrinterInfo;
    NSDate         *_cachedPrinterInfoTime;  /* fallback when modifyQueuePathTextField=nil */

    BOOL      _inCreateMode;
    NSString *_modifyWindowOriginalModelName;
    NSString *_modifyWindowOriginalModelDisplayName;
    NSInteger _modifyBgSeq;
    /* Tracks whether the printer was the system default when Modify opened.
     * Used to detect "was default → user unchecked" and select a new default. */
    BOOL      _modifyWindowWasDefault;

    /* keyword → NSPopUpButton map for the driver-option popups (Phase 3). */
    NSMutableDictionary *_modifyOptionPopups;
}

/** Injected by PrintManagerController. */
@property (nonatomic, assign) PMPrinterManager       *printerManager;
@property (nonatomic, assign) PMOperationCoordinator *operationCoordinator;
@property (nonatomic, assign) PMPrintersController   *printersController;

/* ── Entry points ─────────────────────────────────────────────────── */

/** Open Create window for a brand-new printer. */
- (void)handleShowCreatePrinterWindow:(NSNotification *)notification;

/** Open Create window for a brand-new printer. */
- (void)showCreatePrinterWindow;

/** Reset all Create Printer form fields to their default values. */
- (void)resetCreatePrinterForm;

/** Open Modify window for an existing printer. */
- (void)showModifyWindowForPrinter:(PMPrinter *)printer sender:(id)sender;

/* ── CreatePrinter.gorm IBActions ─────────────────────────────────── */

- (IBAction)protocolPopupChanged:(id)sender;
- (IBAction)connectionFieldChanged:(id)sender;
- (IBAction)createModelPopupChanged:(id)sender;
- (IBAction)makePopupChanged:(id)sender;
- (IBAction)okCreatePrinter:(id)sender;
- (IBAction)cancelCreatePrinter:(id)sender;

/* ── ModifyPrinter.gorm IBActions ─────────────────────────────────── */

- (IBAction)modifyProtocolPopupChanged:(id)sender;
- (IBAction)modifyConnectionFieldChanged:(id)sender;
- (IBAction)modifyPaperSizePopupChanged:(id)sender;
- (IBAction)modifyModelPopupChanged:(id)sender;
- (IBAction)modifyMakePopupChanged:(id)sender;
- (IBAction)modifyResolutionPopupChanged:(id)sender;
- (IBAction)modifyDuplexPopupChanged:(id)sender;
- (IBAction)modifyInputSlotPopupChanged:(id)sender;
- (IBAction)deleteModifiedPrinter:(id)sender;

/** Cancel — closes the Modify window without saving. */
- (IBAction)cancelModifyPrinter:(id)sender;

/** Apply — saves changes without closing the Modify window. */

/** OK — applies changes and closes the Modify window. */
- (IBAction)okModifyPrinter:(id)sender;

- (IBAction)showModifiedPrinterQueue:(id)sender;


NS_ASSUME_NONNULL_END
@end
