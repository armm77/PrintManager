# Create Printer phase

This phase returns development focus to the primary PrintManager workflow.

## UI expected from Configure.gorm

Configure.gorm may implement an OPENSTEP-style Create New Printer panel. The controller supports these optional outlets:

- configureNameTextField: Local Name
- configureRemoteNameTextField: Remote Name
- configureDescriptionTextField: Note
- configureTypesTableView: Type/model list
- configureAccessPopUpButton: Access selector
- configureCommunicationPopUpButton: Communications selector
- configureHostNameTextField: Host Name of Printer
- configureIPAddressTextField: IP Address display/status
- configureURITextField: raw CUPS URI/debug field
- configureApplyButton: OK / Apply
- configureCancelButton: Cancel

The code remains compatible if some of these outlets are not connected.

## Behavior

New/Create opens Configure.gorm in create mode, loads CUPS models with `lpinfo -m`, loads devices with `lpinfo -v`, and populates the Type table when connected.

The default communication is HP JetDirect. When Host Name is filled, the controller generates:

```text
socket://<host>:9100
```

IPP and LPD are also supported through the Communications popup:

```text
ipp://<host>/ipp/print
lpd://<host>/queue
```

Create is guarded by the security layer: OK validates the fields and dispatches the create operation to the `printmanagerd` daemon, which authenticates the caller (lpadmin via SO_PEERCRED) and re-validates the request before calling CUPS as root. There is no privilege-selection dialog.
