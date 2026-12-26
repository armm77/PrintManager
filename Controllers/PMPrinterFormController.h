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
 * window. Both may be open at once: each one has its own state.
 *
 * File owner of CreatePrinter.gorm and ModifyPrinter.gorm.
 * Injected dependencies: printerManager, operationCoordinator,
 *                        printersController (to trigger refresh).
 */
@interface PMPrinterFormController : NSObject
    <NSTextFieldDelegate>
{
@private
    /* ModifyPrinter.gorm outlets */
    IBOutlet NSWindow     *modifyWindow;
    IBOutlet NSTextField  *modifyNameTextField;
    IBOutlet NSTextField  *modifyURITextField;
    IBOutlet NSTextField  *modifyLocationTextField;
    IBOutlet NSTextField  *modifyDescriptionTextField;
    IBOutlet NSTextField  *modifyHostNameTextField;
    IBOutlet NSTextField  *modifyPortTextField;
    IBOutlet NSTextField  *modifyQueuePathTextField;
    IBOutlet NSTextField  *modifyIPAddressTextField;
    IBOutlet NSPopUpButton *modifyCommunicationPopUpButton;
    IBOutlet NSPopUpButton *modifyModelPopUpButton;
    IBOutlet NSPopUpButton *modifyMakePopupButton;
    IBOutlet NSPopUpButton *modifyPaperSizePopupButton;
    IBOutlet NSButton     *modifyDefaultCheckBox;
    IBOutlet NSButton     *modifyEnabledButton;
    IBOutlet NSButton     *modifyAcceptingJobsButton;
    IBOutlet NSButton     *modifySharedButton;
    IBOutlet NSButton     *modifyOKButton;
    IBOutlet NSButton     *modifyCancelButton;
    IBOutlet NSButton     *modifyDeleteButton;

    /* "Options Drivers" box — popups laid out in Gorm, filled by code */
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

    NSArray        *_createModels;            /* those that the Create popup shows */
    NSMutableArray *_availableModels;         /* those that the Modify popup shows */
    NSString       *_modifyRequested;         /* printer whose Modify is being opened */
    NSArray        *_allAvailableModels;      /* Create catalog, never changed */
    NSArray        *_modifyAllAvailableModels; /* Modify catalog, never changed */
    NSString       *_modifyDefaultQueuePath;
    NSArray        *_paperSizes;

    NSString *_modifyWindowOriginalModelName;
    NSString *_modifyWindowOriginalModelDisplayName;
    /* The changes of Create and Modify, one after another: none is lost or
     * mixed with the next one, whatever window is opened meanwhile. */
    dispatch_queue_t _writeQueue;
    /* The address was typed in its own field, so it is used as it is, instead
     * of the one made with the host, port and queue. */
    BOOL      _createURITyped;
    BOOL      _modifyURITyped;
    /* Tracks whether the printer was the system default when Modify opened.
     * Used to detect "was default → user unchecked" and select a new default. */
    BOOL      _modifyWindowWasDefault;
    /* What the Modify controls gave on opening, to send only what changes. */
    NSString     *_modifyInitialURI;
    NSString     *_modifyInitialModel;
    NSString     *_modifyInitialMedia;
    NSDictionary *_modifyInitialOptions;
    NSDictionary *_modifyDriverDefaults;  /* PPD keyword → its default */

    /* keyword → NSPopUpButton map for the driver-option popups. */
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
- (IBAction)modifyModelPopupChanged:(id)sender;
- (IBAction)modifyMakePopupChanged:(id)sender;
- (IBAction)modifyResolutionPopupChanged:(id)sender;
- (IBAction)modifyDuplexPopupChanged:(id)sender;
- (IBAction)modifyInputSlotPopupChanged:(id)sender;
- (IBAction)deleteModifiedPrinter:(id)sender;

/** Cancel — closes the Modify window without saving. */
- (IBAction)cancelModifyPrinter:(id)sender;

/** OK — applies changes and closes the Modify window. */
- (IBAction)okModifyPrinter:(id)sender;

@end

NS_ASSUME_NONNULL_END
