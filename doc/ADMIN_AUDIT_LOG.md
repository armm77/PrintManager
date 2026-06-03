# PrintManager Administrative Audit Log

Phase 32 adds a local, per-user audit log for administrative operations requested from the UI.

## Log path

```text
~/Library/Logs/PrintManager/admin-operations.log
```

The directory is created automatically when the first administrative operation is attempted.

## What is logged

PrintManager records:

- timestamp
- current user
- mode: `daemon` (operations are dispatched to printmanagerd)
- status: blocked, canceled, authorized, success, failed
- operation name
- target printer or job
- command family
- message/detail

The log intentionally stores operational metadata only. It does not store passwords.

## UI entry

Optionally add a menu item in `PrintManager.gorm`:

```text
Audit Log...
```

Connect it to:

```text
File Owner -> showAuditLog:
```

The code also attempts to auto-wire menu items titled:

```text
Audit Log
Operation Log
Admin Log
Registro de auditoría
Log de auditoría
```

## Notes

This is not a system-wide audit mechanism. It is a PrintManager diagnostic and trace log. For production, pair it with the printmanagerd journal (`journalctl -u printmanagerd`) and CUPS logs.

## Opening the Audit Log from the UI

Optional menu items can be connected to these actions:

- `showAuditLog:` - show path, rotation settings, and recent entries in an alert.
- `openAuditLog:` - open the log file with the desktop workspace.
- `revealAuditLog:` - open the log directory with the desktop workspace.
- `clearAuditLog:` - clear/recreate the log and record the clear operation.

Suggested menu entries:

```text
Audit Log...
Open Audit Log...
Show Audit Log Folder...
Clear Audit Log...
```
