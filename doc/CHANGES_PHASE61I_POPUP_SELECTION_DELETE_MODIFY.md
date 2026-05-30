# Phase 61i - Create popup selection lock fix + Modify Delete button

## Fixed CreatePrinter.gorm popup behavior

The Create Printer panel was resetting both popups to their first entry after a user selection:

- Protocol returned to `AppSocket/HP JetDirect`.
- Model returned to the first CUPS model.

Root cause: generic setup/refresh paths were forcing `selectItemAtIndex:0` after popup actions or model refresh operations.

Changes:

- `setupCreatePrinterPanelControls` no longer forces index 0 for Protocol or Model.
- `createProtocolPopupChanged:` preserves the selected menu item title and reselects it after recalculating port/path/URI defaults.
- `createModelPopupChanged:` was added and preserves the selected model. It does not reload the model list and does not modify Device URI.
- `updateNewPrinterPanelWithDevices:models:error:` now preserves the previously selected model when refreshing `lpinfo -m` results.

## New CreatePrinter.gorm action

Connect:

- `createModelPopupButton` -> `createModelPopupChanged:`

Existing CreatePrinter.gorm action connections:

- `createProtocolPopupButton` -> `createProtocolPopupChanged:`
- `createHostTextField` -> `createConnectionFieldChanged:`
- `createPortTextField` -> `createConnectionFieldChanged:`
- `createQueuePathTextField` -> `createConnectionFieldChanged:`
- `createApplyButton` -> `applyCreatePrinter:`
- `createOKButton` -> `okCreatePrinter:`
- `createCancelButton` -> `cancelCreatePrinter:`

## Added Delete support for ModifyPrinter.gorm

Added:

```objc
IBOutlet NSButton *configureDeleteButton;
- (IBAction)deleteConfiguredPrinter:(id)sender;
```

Connect the new Delete button in `ModifyPrinter.gorm`:

- Delete button outlet -> `configureDeleteButton`
- Delete button action -> `deleteConfiguredPrinter:`

The action:

1. Reads the current selected printer name.
2. Asks for confirmation.
3. Requests the configured privilege method.
4. Calls `PrinterManager deletePrinterWithName:error:`.
5. Runs the existing CUPS delete path: `lpadmin -x <printer>`.
6. Logs success/failure to the audit log.
7. Refreshes the printer list and closes the Modify panel.

The existing `deletePrinter:` action now delegates to `deleteConfiguredPrinter:` so an older Delete button connection can also work.
