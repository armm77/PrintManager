# Modify Printer Phase

This phase stops work on Create Printer and focuses Configure.gorm on Modify Printer behavior.

## Behavior

- `Modify` opens `Configure.gorm` in modify mode.
- The selected CUPS queue name is shown as Local Name and is disabled to avoid accidental renames.
- Device URI, Location, and Description/Note are editable.
- Communication and host fields are populated from the current CUPS device URI when those outlets exist.
- Create-only controls such as Type/model selection and Access are disabled in modify mode.
- `OK`/`Apply` uses the existing security flow and calls `PrinterManager modifyPrinterWithName:deviceURI:model:location:descriptor:error:`.

## Build and run

```sh
make clean && make
```

Modify operations are dispatched to the `printmanagerd` daemon; no special build
profile or privilege dialog is involved.
