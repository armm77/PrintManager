# PrintManager

GNUstep/NextSpace application for managing CUPS printers.

## Architecture

The project follows a strict MVC pattern with four layers:

```
Controllers/
  PrintManagerController      — App delegate, coordinator wiring, menu, security/audit UI
  PMOperationCoordinator      — Authorisation gate + audit log, alert/spinner helpers
  PMLocalization              — Translation of the windows and the menu, state texts
  PMPrintersController        — Printers.gorm owner: printer list, toolbar, auto-refresh
  PMQueueController           — Queue.gorm owner: print job list, pause/resume/delete
  PMPrinterFormController     — What Create and Modify share: popups, checks, saving
  PMCreatePrinterController   — CreatePrinter.gorm owner
  PMModifyPrinterController   — ModifyPrinter.gorm owner
  PMTableSetup                — Columns and scroll view of the tables

Managers/
  PMPrinterManager            — CUPS printer operations
  PMQueueManager              — CUPS queue operations
  PMSecurityManager           — Authorisation state (lpadmin membership, write availability)
  PMAuditLogger               — Append-only operation log
  PMDiagnosticsManager        — Environment and CUPS diagnostics
  PMCUPSClient                — Direct access to CUPS through libcups
  PMTestPage                  — The page to test a printer
  PMModelCatalog              — List of drivers: built-in, saved and from CUPS
  PMPrivilegedHelperClient    — Client proxy to printmanagerd over its Unix socket
  PMHelperConnection          — Unix-domain-socket transport + JSON framing

Models/
  PMPrinter                   — Printer value object (NSCopying, isEqual:)
  PMPrintJob                  — Print job value object (NSCopying, isEqual:)
  PMDeviceURI                 — Takes apart and puts together printer addresses
  PMDriver                    — A driver of the list: key, make and name
  PMErrorDomain               — Centralized error domains and NS_ENUM codes

Protocols/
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
                            cups.sock                        │
                            mode 0660, root:lpadmin          ▼
                                                        libcups (as root)
```

- **Authentication** — the daemon asks the kernel who is calling
  (`SO_PEERCRED` on Linux, `getpeereid()` on FreeBSD) and only serves root and
  the users in the **lpadmin** group. The socket itself is `root:lpadmin`,
  mode `0660`.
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
make

# Clean build
make clean && make

# Install
make install
```

On FreeBSD use `gmake`, and install CUPS first with `pkg install cups`. Printing
text, images or PDF also needs `cups-filters`; and so does the test page, which
is PostScript, unless the printer takes PostScript.

## Installing the daemon

The app lists printers and jobs on its own, but needs the daemon to administer
them. Build it, install it and check it with (`gmake` on FreeBSD):

```bash
make -C Helpers/printmanagerd
sudo Packaging/scripts/printmanager-install-daemon.sh
```

The script installs the program and its service, creates the `lpadmin` group if
it does not exist and starts the daemon. Then add to that group whoever is to
administer printers, who must log out and back in:

```bash
sudo usermod -aG lpadmin USER         # Linux
sudo pw groupmod lpadmin -m USER      # FreeBSD
Packaging/scripts/printmanager-verify-daemon.sh
```

| | Linux (systemd) | FreeBSD (rc) |
|---|---|---|
| Program | `/usr/libexec/PrintManager/printmanagerd` | `/usr/local/libexec/PrintManager/printmanagerd` |
| Service | `/etc/systemd/system/printmanagerd.service` | `/usr/local/etc/rc.d/printmanagerd` |
| Socket | `/run/printmanager/cups.sock` | `/var/run/printmanager/cups.sock` |
| CUPS | `/etc/cups` | `/usr/local/etc/cups` |

These paths are in `Helpers/printmanagerd/PMPlatform.h` for the code and in
`Packaging/scripts/printmanager-platform.sh` for the scripts. On FreeBSD, CUPS
must be enabled too: `sudo sysrc cupsd_enable=YES && sudo service cupsd start`.

`printmanager-rollback-daemon.sh` stops the daemon, and with `--remove` it also
uninstalls it.

The daemon backend is always built; there are no
privilege-backend build profiles. Rollback of the security migration is via
git (tag `pre-legacy-removal`), not a build flag.

## GORM File Owners

| File | Owner class |
|------|------------|
| `PrintManager.gorm` | `PrintManagerController` |
| `Printers.gorm` | `PMPrintersController` |
| `Queue.gorm` | `PMQueueController` |
| `CreatePrinter.gorm` | `PMCreatePrinterController` |
| `ModifyPrinter.gorm` | `PMModifyPrinterController` |

## Languages

Each window has a single `.gorm` file, in English, in `Resources/`. Its texts are
translated when it is loaded, with `<Language>.lproj/Windows.strings`; those of the
code are in `Localizable.strings`. To add a language, create its `.lproj` folder with
both files and add it to `PrintManager_LANGUAGES` in the `GNUmakefile`.

The replies of `printmanagerd`, the diagnostics and the names of the drivers are not
translated.

## Memory Management

The code uses ARC (`-fobjc-arc`) and cannot be built without it.

## Key Design Decisions

- **Single privileged backend** — all writes go through `printmanagerd`; no
  setuid binary, no sudo/pkexec, one authorisation and validation point.
- **No subprocesses** — `PMCUPSClient` talks to CUPS through libcups: neither `lpstat` nor `lpinfo` are run.
- **Driver options in the PPD** — paper size, resolution, two-sided and media source are written as defaults of the printer's PPD, as `lpadmin` does, and also in `lpoptions`.
- **Async driver loading** — the list of drivers is refreshed on a background thread and kept in a cache.
- **Auto-refresh** — `PMPrintersController` polls CUPS every 3 seconds on a background thread, updating only the NSTableView when the list changes.
- **Delegate pattern** — Both managers notify via formal protocols (`PMPrinterManagerDelegate`, `PMQueueManagerDelegate`) instead of returning data synchronously.
- **Centralized errors** — All NSError domains and codes are defined in `PMErrorDomain.h`.
