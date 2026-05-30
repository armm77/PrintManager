# PrintManager

GNUstep/NextSpace application for managing CUPS printers.

## Architecture

The project follows a strict MVC pattern with four layers:

```
Controllers/
  PrintManagerController      — App delegate, coordinator, menu, security, audit
  PMOperationCoordinator      — Privilege flow, audit log, session state
  PMPrintersController        — Printers.gorm owner: printer list, toolbar, auto-refresh
  PMQueueController           — Queue.gorm owner: print job list, pause/resume/delete
  PMPrinterFormController     — CreatePrinter.gorm + ModifyPrinter.gorm owner

Managers/
  PMPrinterManager            — CUPS printer operations (adopts PMWritableManager)
  PMQueueManager              — CUPS queue operations  (adopts PMWritableManager)
  PMCUPSPathResolver          — Single source for CUPS executable paths
  PMCommandRunner             — NSTask wrapper for shell commands
  PMCommandResult             — Command output + isSuccess / asNSError
  PMSecurityManager           — Privilege mode availability and policy
  PMAuditLogger               — Append-only operation log
  PMDiagnosticsManager        — Environment and CUPS diagnostics
  PMPrivilegedHelperClient    — IPC to the privileged helper process

Models/
  PMPrinter                   — Printer value object (NSCopying, isEqual:)
  PMPrintJob                  — Print job value object (NSCopying, isEqual:)
  PMDevice                    — CUPS device value object (NSCopying)
  PMErrorDomain               — Centralized error domains and NS_ENUM codes
  PMMemory                    — ARC/MRC compatibility macros

Protocols/
  PMWritableManager           — Contract for privilege-escalated write operations
  PMPrinterManagerDelegate    — Notifications from PMPrinterManager
  PMQueueManagerDelegate      — Notifications from PMQueueManager
  PMOperationCoordinatorDelegate — Privilege mode change notifications
```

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

## GORM File Owners

| File | Owner class |
|------|------------|
| `PrintManager.gorm` | `PrintManagerController` |
| `Printers.gorm` | `PMPrintersController` |
| `Queue.gorm` | `PMQueueController` |
| `CreatePrinter.gorm` | `PMPrinterFormController` |
| `ModifyPrinter.gorm` | `PMPrinterFormController` |
| `Privilege.gorm` | `PrivilegeController` |

## Memory Management

`PMMemory.h` provides ARC/MRC compatible macros:

```objc
PM_RETAIN(obj)        // [obj retain]     / no-op under ARC
PM_RELEASE(obj)       // [obj release]    / no-op under ARC
PM_AUTORELEASE(obj)   // [obj autorelease]/ no-op under ARC
PM_SUPER_DEALLOC()    // [super dealloc]  / no-op under ARC
```

## Key Design Decisions

- **Single lpstat call** — `PMPrinterManager` uses `lpstat -p -d -v -a -l` to load all printer data in one process instead of 4+.
- **Async driver loading** — `lpinfo -m` runs on a background thread in both Create and Modify panels. The UI never blocks.
- **Auto-refresh** — `PMPrintersController` polls CUPS every 3 seconds on a background thread, updating only the NSTableView when the list changes.
- **Delegate pattern** — Both managers notify via formal protocols (`PMPrinterManagerDelegate`, `PMQueueManagerDelegate`) instead of returning data synchronously.
- **Centralized errors** — All NSError domains and codes are defined in `PMErrorDomain.h`.
