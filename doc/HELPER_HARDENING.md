# PrintManager Helper Hardening

Phase 47 tightens the privileged helper validation rules.

## Changes

- Unknown options are rejected for every helper action.
- Duplicate options are rejected.
- `--printer` is accepted as an alias for `--name` only for `print-test-page`.
- `location` and `description` are limited to short printable text.
- `file://` device URIs are not allowed by default.
- `print-test-page` cannot print arbitrary readable files through the privileged helper.

## Allowed test page paths

The helper accepts test pages only from these locations:

- `/tmp/printmanager-test-page*`
- `/var/tmp/printmanager-test-page*`
- `/usr/share/cups/data/*`
- `/usr/local/share/cups/data/*`

This avoids a privileged helper being abused to print arbitrary root-readable files.

## Why this matters

The helper may be executed through `sudo` or `pkexec`; therefore the helper itself must be the main security boundary. It must validate arguments strictly before invoking CUPS commands.
