# Phase 61J - Separate CreatePrinter and ModifyPrinter logic

This version separates Create Printer from Modify/Configure Printer so the two GORM panels no longer share or remap outlets.

## Main changes

- Removed the create* -> configure* outlet mapping path.
- `CreatePrinter.gorm` now uses only dedicated `create*` outlets and actions.
- `ModifyPrinter.gorm` continues to use only `configure*` outlets and actions.
- `applyCreatePrinter:` / `okCreatePrinter:` now call `applyCreatePrinterAndClose:`.
- `applyConfigureChanges:` / `okConfigurePanel:` now remain Modify-only.
- `createPanelDeviceURI`, `refreshCreatePrinterDeviceURI`, `applyCreateProtocolDefaultsKeepingHost`, and model selection now use only `create*` controls.
- `updateNewPrinterPanelWithDevices:models:error:` now populates `createModelPopupButton`, not `configureModelPopUpButton`.

## CreatePrinter.gorm connections

- Panel -> `createPrinterPanel`
- Name -> `createNameTextField`
- Description -> `createDescriptionTextField`
- Location -> `createLocationTextField`
- Protocol popup -> `createProtocolPopupButton`
- Host -> `createHostTextField`
- Port -> `createPortTextField`
- Queue Path -> `createQueuePathTextField`
- Device URI -> `createDeviceURITextField`
- Model popup -> `createModelPopupButton`
- Enabled -> `createEnabledCheckBox`
- Accepting Jobs -> `createAcceptingJobsCheckBox`
- Shared -> `createSharedCheckBox`
- Apply -> `createApplyButton`
- OK -> `createOKButton`
- Cancel -> `createCancelButton`

Actions:

- Protocol popup -> `createProtocolPopupChanged:`
- Host -> `createConnectionFieldChanged:`
- Port -> `createConnectionFieldChanged:`
- Queue Path -> `createConnectionFieldChanged:`
- Model popup -> `createModelPopupChanged:`
- Apply -> `applyCreatePrinter:`
- OK -> `okCreatePrinter:`
- Cancel -> `cancelCreatePrinter:`

## ModifyPrinter.gorm connections

Modify keeps the existing `configure*` outlets/actions.

- Protocol popup -> `modifyProtocolPopupChanged:`
- Host / Port / Queue Path -> `modifyConnectionFieldChanged:`
- Delete button -> `deleteConfiguredPrinter:`
- Apply -> `applyConfigureChanges:`
- OK -> `okConfigurePanel:`
- Cancel -> `closeConfigurePanel:`
