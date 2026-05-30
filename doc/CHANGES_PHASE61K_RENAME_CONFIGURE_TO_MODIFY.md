# Phase 61K - Rename configure* modify-panel API to modify*

This update separates naming for the two printer panels:

- `Resources/CreatePrinter.gorm` uses only `create*` outlets/actions/methods.
- `Resources/ModifyPrinter.gorm` uses only `modify*` outlets/actions/methods.

## Main rename

The old modify-panel symbols named `configure*` were renamed to `modify*`, including:

- `configureWindow` -> `modifyWindow`
- `configureNameTextField` -> `modifyNameTextField`
- `configureURITextField` -> `modifyURITextField`
- `configureCommunicationPopUpButton` -> `modifyCommunicationPopUpButton`
- `configureModelPopUpButton` -> `modifyModelPopUpButton`
- `configureApplyButton` -> `modifyApplyButton`
- `configureDeleteButton` -> `modifyDeleteButton`
- `showConfigurePanel:` -> `showModifyPanel:`
- `configurePrinter:` -> `modifyPrinter:`
- `applyConfigureChanges:` -> `applyModifyChanges:`
- `okConfigurePanel:` -> `okModifyPanel:`
- `deleteConfiguredPrinter:` -> `deleteModifiedPrinter:`
- `updateConfigurePanelForPrinter:` -> `updateModifyPanelForPrinter:`
- `validateConfigurePanelInputWithErrorMessage:` -> `validateModifyPanelInputWithErrorMessage:`
- `configurePanelModelName` -> `modifyPanelModelName`
- `populateConfigureModelPopUpForModifyPrinter:` -> `populateModifyModelPopUpForPrinter:`

## GORM actions to reconnect

### ModifyPrinter.gorm

Connect the File Owner outlets to the new `modify*` names:

| Control | Outlet | Action |
|---|---|---|
| Panel | `modifyWindow` | — |
| Name | `modifyNameTextField` | — |
| Description | `modifyDescriptionTextField` | — |
| Location | `modifyLocationTextField` | — |
| Protocol popup | `modifyCommunicationPopUpButton` | `modifyProtocolPopupChanged:` |
| Host | `modifyHostNameTextField` | `modifyConnectionFieldChanged:` |
| Port | `modifyPortTextField` | `modifyConnectionFieldChanged:` |
| Queue Path | `modifyQueuePathTextField` | `modifyConnectionFieldChanged:` |
| Device URI | `modifyURITextField` | optional |
| Model popup | `modifyModelPopUpButton` | optional |
| Enabled | `modifyEnabledButton` | — |
| Accepting Jobs | `modifyAcceptingJobsButton` | — |
| Shared | `modifySharedButton` | — |
| Apply | `modifyApplyButton` | `applyModifyChanges:` |
| OK | `modifyOKButton` | `okModifyPanel:` |
| Cancel | `modifyCancelButton` | `closeModifyPanel:` |
| Delete | `modifyDeleteButton` | `deleteModifiedPrinter:` |
| Test | `modifyTestButton` | `testModifiedPrinter:` |
| Queue | `modifyQueueButton` | `showModifiedPrinterQueue:` |

### Main printer window/menu

If the main window had a Configure button connected to `configurePrinter:`, reconnect it to:

```objc
- (IBAction)modifyPrinter:(id)sender;
```

## Remaining `configureButton`

The main toolbar/button outlet remains named `configureButton` because it is the existing button on the main printer list. Its visible title is still set to `Modify`. This was not part of the modify panel outlet family.
