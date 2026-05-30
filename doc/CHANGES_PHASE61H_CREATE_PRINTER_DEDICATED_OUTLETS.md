# Phase 61H - CreatePrinter.gorm dedicated outlets/actions

This update adds explicit `create*` outlets and actions for `Resources/CreatePrinter.gorm`.

## Added outlets in Controllers/PrintManagerController.h

- `IBOutlet NSPanel *createPrinterPanel;`
- `IBOutlet NSTextField *createNameTextField;`
- `IBOutlet NSTextField *createDescriptionTextField;`
- `IBOutlet NSTextField *createLocationTextField;`
- `IBOutlet NSPopUpButton *createProtocolPopupButton;`
- `IBOutlet NSTextField *createHostTextField;`
- `IBOutlet NSTextField *createPortTextField;`
- `IBOutlet NSTextField *createQueuePathTextField;`
- `IBOutlet NSTextField *createDeviceURITextField;`
- `IBOutlet NSPopUpButton *createModelPopupButton;`
- `IBOutlet NSButton *createEnabledCheckBox;`
- `IBOutlet NSButton *createAcceptingJobsCheckBox;`
- `IBOutlet NSButton *createSharedCheckBox;`
- `IBOutlet NSButton *createApplyButton;`
- `IBOutlet NSButton *createOKButton;`
- `IBOutlet NSButton *createCancelButton;`

## Added/kept actions in Controllers/PrintManagerController.h/.m

- `- (IBAction)createProtocolPopupChanged:(id)sender;`
- `- (IBAction)createConnectionFieldChanged:(id)sender;`
- `- (IBAction)applyCreatePrinter:(id)sender;`
- `- (IBAction)okCreatePrinter:(id)sender;`
- `- (IBAction)cancelCreatePrinter:(id)sender;`

## Implementation detail

`CreatePrinter.gorm` now connects to dedicated `create*` outlets. At runtime,
`mapCreatePrinterOutletsToConfigureOutletsIfNeeded` maps those controls into the
existing shared `configure*` implementation path so the mature validation,
URI-generation, model-loading and CUPS `lpadmin` apply logic is reused safely.

`ModifyPrinter.gorm` continues using the existing `configure*` outlets.

## Required GORM connections for CreatePrinter.gorm

| Control | Outlet | Action |
|---|---|---|
| Panel | `createPrinterPanel` | — |
| Name | `createNameTextField` | — |
| Description | `createDescriptionTextField` | — |
| Location | `createLocationTextField` | — |
| Protocol popup | `createProtocolPopupButton` | `createProtocolPopupChanged:` |
| Host | `createHostTextField` | `createConnectionFieldChanged:` |
| Port | `createPortTextField` | `createConnectionFieldChanged:` |
| Queue Path | `createQueuePathTextField` | `createConnectionFieldChanged:` |
| Device URI | `createDeviceURITextField` | optional `createConnectionFieldChanged:` |
| Model popup | `createModelPopupButton` | — |
| Enabled | `createEnabledCheckBox` | — |
| Accepting Jobs | `createAcceptingJobsCheckBox` | — |
| Shared | `createSharedCheckBox` | — |
| Apply | `createApplyButton` | `applyCreatePrinter:` |
| OK | `createOKButton` | `okCreatePrinter:` |
| Cancel | `createCancelButton` | `cancelCreatePrinter:` |
