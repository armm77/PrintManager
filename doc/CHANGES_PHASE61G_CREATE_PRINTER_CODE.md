# Phase 61g - Create Printer code integration

This package adds the explicit Create Printer action methods and keeps the split GORM workflow:

```text
Resources/
├── ModifyPrinter.gorm
└── CreatePrinter.gorm
```

## Create Printer code now present

The controller includes these create-specific methods/actions:

```objc
- (IBAction)showNewPrinterPanel:(id)sender;
- (NSString *)createPanelDeviceURI;
- (void)refreshCreatePrinterDeviceURI;
- (void)applyCreateProtocolDefaultsKeepingHost:(BOOL)keepHost;
- (IBAction)createProtocolPopupChanged:(id)sender;
- (IBAction)createConnectionFieldChanged:(id)sender;
- (IBAction)applyCreatePrinter:(id)sender;
- (IBAction)okCreatePrinter:(id)sender;
- (IBAction)cancelCreatePrinter:(id)sender;
```

`applyCreatePrinter:` and `okCreatePrinter:` route to `applyConfigureChangesAndClose:sender:` with `_configurePanelCreateMode = YES`, which calls:

```objc
[_printerManager createPrinterWithName:deviceURI:model:location:descriptor:error:]
```

That method builds the real CUPS command through `PrinterManager`:

```bash
lpadmin -p <name> -E -v <device-uri> -m <model> -L <location> -D <description>
```

Then the controller applies the state checkboxes through:

```objc
setPrinterWithName:enabled:error:
setPrinterWithName:acceptingJobs:error:
setPrinterWithName:shared:error:
```

## GORM connections for CreatePrinter.gorm

You may connect the CreatePrinter.gorm controls to the existing configure* outlets:

| Control | Outlet | Action |
|---|---|---|
| Window/Panel | configureWindow | - |
| Name | configureNameTextField | - |
| URI / Device URI | configureURITextField | createConnectionFieldChanged: optional |
| Location | configureLocationTextField | - |
| Description | configureDescriptionTextField | - |
| Host | configureHostNameTextField | createConnectionFieldChanged: |
| Port | configurePortTextField | createConnectionFieldChanged: |
| Queue Path | configureQueuePathTextField | createConnectionFieldChanged: |
| Protocol / Communication popup | configureCommunicationPopUpButton | createProtocolPopupChanged: |
| Model popup | configureModelPopUpButton | - |
| Enabled checkbox | configureEnabledButton | - |
| Accepting Jobs checkbox | configureAcceptingJobsButton | - |
| Shared checkbox | configureSharedButton | - |
| Apply button | configureApplyButton | applyCreatePrinter: |
| OK button | configureOKButton | okCreatePrinter: |
| Cancel button | configureCancelButton | cancelCreatePrinter: |

## GORM connections for ModifyPrinter.gorm

ModifyPrinter.gorm can keep using the existing configure actions:

| Control | Action |
|---|---|
| Protocol / Communication popup | modifyProtocolPopupChanged: |
| Host / Port / Queue Path | modifyConnectionFieldChanged: |
| Apply | applyConfigureChanges: |
| OK | okConfigurePanel: |
| Cancel | closeConfigurePanel: |

## Important behavior

CreatePrinter.gorm does not use the current-driver placeholder. The model popup is populated from `lpinfo -m`, and the selected value is converted to the CUPS `-m` model identifier before creating the printer.
