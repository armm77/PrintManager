# Modify Printer Panel v1

This phase adapts `Configure.gorm` to the OPENSTEP-style modern CUPS Modify Printer panel.

Recommended File Owner: `PrintManagerController`.

Optional outlets supported by the controller:

- `configureWindow`
- `configureNameTextField`
- `configureDescriptionTextField`
- `configureLocationTextField`
- `configureCommunicationPopUpButton`
- `configureHostNameTextField`
- `configurePortTextField`
- `configureQueuePathTextField`
- `configureURITextField`
- `configureEnabledButton`
- `configureAcceptingJobsButton`
- `configureSharedButton`
- `configureQueueButton`
- `configureApplyButton`
- `configureTestButton`
- `configureCancelButton`
- `configureOKButton`

Recommended actions:

- `Queue` -> `showConfiguredPrinterQueue:`
- `Apply` -> `applyConfigureChanges:`
- `Test` -> `testConfiguredPrinter:`
- `Cancel` -> `closeConfigurePanel:`
- `OK` -> `okConfigurePanel:`

Behavior:

- Name is filled with the CUPS queue name and disabled in Modify mode.
- Description maps to `lpadmin -D`.
- Location maps to `lpadmin -L`.
- Protocol/Host/Port/Queue Path rebuild the Device URI.
- Enabled maps to `cupsenable` / `cupsdisable`.
- Accepting Jobs maps to `cupsaccept` / `cupsreject`.
- Shared maps to `lpadmin -o printer-is-shared=true/false`.
- Apply keeps the window open.
- OK applies and closes the window only if the operation succeeds.
