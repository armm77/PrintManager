# Phase 61f - Split Create/Modify Printer panels

This update changes the code to use two independent GORM resources:

```text
Resources/ModifyPrinter.gorm
Resources/CreatePrinter.gorm
```

## Code changes

- `showNewPrinterPanel:` now loads `CreatePrinter.gorm`.
- `showConfigurePanel:` now loads `ModifyPrinter.gorm`.
- `GNUmakefile` now installs `Resources/CreatePrinter.gorm` and `Resources/ModifyPrinter.gorm` instead of `Resources/Configure.gorm`.
- Added `loadPrinterPanelNamed:expectedTitleFragment:` so both panels can use the same File Owner outlets safely.
- Added Create Printer actions:
  - `createProtocolPopupChanged:`
  - `createConnectionFieldChanged:`
- Added Modify Printer actions:
  - `modifyProtocolPopupChanged:`
  - `modifyConnectionFieldChanged:`
- Create mode now builds `Device URI` from `Protocol + Host + Port + Queue Path`.
- Create mode no longer overwrites `Device URI` with the first `lpinfo -v` backend.
- Create defaults:
  - Protocol: `AppSocket/HP JetDirect`
  - Port: `9100`
  - Queue Path: disabled/empty for socket
  - Enabled: on
  - Accepting Jobs: on
  - Shared: off

## Required GORM names

Create these resources in the app bundle/resource directory:

```text
Resources/ModifyPrinter.gorm
Resources/CreatePrinter.gorm
```

Both panels can use the existing `configure*` outlets in `PrintManagerController` for now. The important part is that Create and Modify are saved as separate GORM resources.

## Recommended CreatePrinter.gorm action connections

| Control | Action |
|---|---|
| Protocol popup | `createProtocolPopupChanged:` |
| Host | `createConnectionFieldChanged:` |
| Port | `createConnectionFieldChanged:` |
| Queue Path | `createConnectionFieldChanged:` |
| Apply | `applyConfigureChanges:` |
| OK | `okConfigurePanel:` |
| Cancel | `closeConfigurePanel:` |

## Recommended ModifyPrinter.gorm action connections

| Control | Action |
|---|---|
| Protocol popup | `modifyProtocolPopupChanged:` |
| Host | `modifyConnectionFieldChanged:` |
| Port | `modifyConnectionFieldChanged:` |
| Queue Path | `modifyConnectionFieldChanged:` |
| Apply | `applyConfigureChanges:` |
| OK | `okConfigurePanel:` |
| Cancel | `closeConfigurePanel:` |
