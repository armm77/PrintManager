# Phase 61d - Protocol/Model real configuration fix

This update addresses the Modify Printer panel showing stale/default values instead of the printer's current CUPS configuration.

## Protocol / Communication

- Re-reads the current CUPS device URI directly from `lpstat -v` when opening the Modify Printer panel.
- Uses that URI as the source of truth instead of relying only on the previously cached `PMPrinter.deviceURI`.
- Selects the communication popup from the actual URI:
  - `socket://`, `hp://`, `jetdirect://` -> HP JetDirect / AppSocket
  - `ipp://`, `ipps://` -> IPP
  - `lpd://` -> LPD
- Prevents the create-panel initialization routine from resetting the communication popup to the first item while in Modify mode.

## Driver / Model

- The first model popup item in Modify mode is now a safe placeholder:

  `Current driver: <PPD NickName/ModelName>`

- Selecting this first item preserves the current driver and does not send `lpadmin -m`.
- Available CUPS models from `lpinfo -m` are still appended below the current-driver item, so the user can intentionally choose another driver.
- This prevents accidental selection of an unrelated first model, such as `DYMO Label Printer`, when the current PPD cannot be matched exactly against `lpinfo -m`.

## Files changed

- `Controllers/PrintManagerController.m`

