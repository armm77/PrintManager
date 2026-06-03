# PrintManager

GNUstep/NextSpace application for managing CUPS printers.

## Architecture

The project follows a strict MVC pattern with four layers:

```
Controllers/
  PrintManagerController      — App delegate, coordinator wiring, menu, security/audit UI
  PMOperationCoordinator      — Authorisation gate + audit log, alert/spinner helpers
  PMPrintersController        — Printers.gorm owner: printer list, toolbar, auto-refresh
  PMQueueController           — Queue.gorm owner: print job list, pause/resume/delete
  PMPrinterFormController     — CreatePrinter.gorm + ModifyPrinter.gorm owner

Managers/
  PMPrinterManager            — CUPS printer operations (adopts PMWritableManager)
  PMQueueManager              — CUPS queue operations  (adopts PMWritableManager)
  PMSecurityManager           — Authorisation state (lpadmin membership, write availability)
  PMAuditLogger               — Append-only operation log
  PMDiagnosticsManager        — Environment and CUPS diagnostics
  PMPrivilegedHelperClient    — Client proxy to printmanagerd over its Unix socket
  PMHelperConnection          — Unix-domain-socket transport + JSON framing

Models/
  PMPrinter                   — Printer value object (NSCopying, isEqual:)
  PMPrintJob                  — Print job value object (NSCopying, isEqual:)
  PMDevice                    — CUPS device value object (NSCopying)
  PMErrorDomain               — Centralized error domains and NS_ENUM codes
  PMMemory                    — ARC/MRC compatibility macros

Protocols/
  PMWritableManager           — Contract for managers that perform privileged writes
  PMPrinterManagerDelegate    — Notifications from PMPrinterManager
  PMQueueManagerDelegate      — Notifications from PMQueueManager
```

## Privilege model

PrintManager performs **no in-process privilege escalation**: there is no
setuid helper, no `sudo`, and no `pkexec`. All administrative CUPS operations
(create / modify / delete printers, pause / resume, sharing, defaults, test
pages, job control) are dispatched to a single privileged backend:

```
PrintManager (user)                         printmanagerd (root)
  PMPrinterManager / PMQueueManager
        │  typed call
        ▼
  PMPrivilegedHelperClient
        │  JSON request
        ▼
  PMHelperConnection  ───── Unix domain socket ─────▶  request validation
                            /run/printmanager/cups.sock      │
                            mode 0660, root:lpadmin          ▼
                                                        libcups (as root)
```

- **Authentication** — the daemon reads the caller's credentials with
  `SO_PEERCRED` and only serves users in the **lpadmin** group. The socket
  itself is `root:lpadmin`, mode `0660`.
- **Validation** — every request is re-validated server-side (device-URI
  scheme allow-list, option/printer-name sanitisation, type checks) before any
  CUPS call. The client is never trusted.
- **Audit** — each operation is recorded by `PMAuditLogger` (`mode=daemon`).
- **Read operations** — listing printers/jobs and job control on a user's own
  jobs go straight to libcups and need no privilege.

The daemon lives under `Helpers/printmanagerd/`. See `Packaging/scripts/` for
its install / verify / rollback scripts and `doc/SECURITY_READINESS.md` for the
deployment checklist.

## Building

```bash
# With ARC (default)
make

# Without ARC
make enable_arc=no

# Clean build
make clean && make

# Install
make install
```

The daemon backend is always built (`-DPM_USE_DAEMON=1`); there are no
privilege-backend build profiles. Rollback of the security migration is via
git (tag `pre-legacy-removal`), not a build flag.

## GORM File Owners

| File | Owner class |
|------|------------|
| `PrintManager.gorm` | `PrintManagerController` |
| `Printers.gorm` | `PMPrintersController` |
| `Queue.gorm` | `PMQueueController` |
| `CreatePrinter.gorm` | `PMPrinterFormController` |
| `ModifyPrinter.gorm` | `PMPrinterFormController` |

## Memory Management

`PMMemory.h` provides ARC/MRC compatible macros:

```objc
PM_RETAIN(obj)        // [obj retain]     / no-op under ARC
PM_RELEASE(obj)       // [obj release]    / no-op under ARC
PM_AUTORELEASE(obj)   // [obj autorelease]/ no-op under ARC
PM_SUPER_DEALLOC()    // [super dealloc]  / no-op under ARC
```

## Key Design Decisions

- **Single privileged backend** — all writes go through `printmanagerd`; no
  setuid binary, no sudo/pkexec, one authorisation and validation point.
- **Single lpstat call** — `PMPrinterManager` uses `lpstat -p -d -v -a -l` to load all printer data in one process instead of 4+.
- **Async driver loading** — `lpinfo -m` runs on a background thread in both Create and Modify panels. The UI never blocks.
- **Auto-refresh** — `PMPrintersController` polls CUPS every 3 seconds on a background thread, updating only the NSTableView when the list changes.
- **Delegate pattern** — Both managers notify via formal protocols (`PMPrinterManagerDelegate`, `PMQueueManagerDelegate`) instead of returning data synchronously.
- **Centralized errors** — All NSError domains and codes are defined in `PMErrorDomain.h`.
