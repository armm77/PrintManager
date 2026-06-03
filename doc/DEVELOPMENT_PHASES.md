# PrintManager - Historial unificado de fases

Este documento reemplaza los archivos `PHASE*.md` separados. Resume el estado acumulado del proyecto hasta la fase actual.

> **⚠️ ARQUITECTURA ACTUAL (leer primero).**
> Este es un **registro histórico**. Las fases 24–51 describen una arquitectura
> de *helper* privilegiado con `sudo`/`pkexec`/`polkit`/`sudoers` y perfiles de
> build (`make build-helper-*`, `cups_privilege=...`) que **fue retirada por
> completo** (ver «Fase 60» al final). Los comandos, rutas y documentos que esas
> fases mencionan **ya no existen**. El modelo vigente es un **único backend
> privilegiado: el daemon `printmanagerd`** sobre un socket Unix, sin helper
> setuid, sin sudo y sin pkexec. Para la arquitectura y el despliegue actuales,
> consulta el `README.md` raíz y `doc/SECURITY_READINESS.md`.

## Objetivo del proyecto

PrintManager es una aplicación Objective-C para GNUstep/NEXTSPACE inspirada en el PrintManager de OPENSTEP. La interfaz se suministra mediante GORM y la aplicación actúa como frontend para CUPS en sistemas Unix/Linux.

## Decisiones base

- Frameworks objetivo: GNUstep y NEXTSPACE.
- Lenguaje: Objective-C.
- Runtime objetivo: clang/libobjc2 moderno.
- ARC: habilitado, con macros para compatibilidad parcial sin ARC cuando sea necesario.
- Patrón: MVC.
- Backend inicial: comandos CUPS vía wrapper `PMCommandRunner`.
- Seguridad: operaciones administrativas protegidas por bandera de compilación.
- Recursos GORM: suministrados por el usuario y no incluidos en este paquete de código.

## Fases implementadas

1. Estructura MVC base con Controllers, Managers y Models.
2. Lectura de impresoras CUPS con `lpstat`.
3. Panel Queue en modo solo lectura con `lpstat -o`.
4. Panel Configure en modo solo lectura.
5. Separación de acciones `showNewPrinterPanel:` y `showConfigurePanel:`.
6. Descubrimiento de dispositivos con `lpinfo -v`.
7. Descubrimiento de modelos/drivers con `lpinfo -m`.
8. Backend administrativo CUPS protegido por `PM_ENABLE_CUPS_WRITES`.
9. Capa de privilegios con `none`, `sudo` y `pkexec`.
10. `PrivilegeController` separado para `Privilege.gorm`.
11. Validación de campos para Apply en Configure.
12. Acciones protegidas de cola: cancel, hold y resume.

## Compilación segura

```bash
make clean
make
```

## Compilación de laboratorio con escrituras CUPS

```bash
make clean
make enable_cups_writes=yes cups_privilege=sudo
```

O:

```bash
make clean
make enable_cups_writes=yes cups_privilege=pkexec
```

## Nota

Este paquete no incluye `Resources/`. Deben mantenerse los `.gorm`, `.tiff` e `Info.plist` que ya tienes en tu árbol local.

## Phase 13 - Queue NSTableView Support

- Added optional `queueJobsTableView` outlet for `Queue.gorm`.
- Queue jobs can now be displayed in an `NSTableView` with runtime fallback columns: `job`, `owner`, `size`, `status`.
- Administrative queue actions now operate on the selected job when the queue table is connected.
- If no queue table is connected, the older text-only fallback still works and actions target the first queued job.
- No `.gorm` files are included in source-only ZIP artifacts; the user maintains the GORM resources separately.

## Fase 14 - Columnas OPENSTEP para Queue.gorm

Se actualizó el visor de cola para completar las columnas del diseño `Queue.gorm`: `Name`, `Application`, `Owner`, `Pages`, `Size` y `Feed`.

El backend actual usa `lpstat -o`, por lo que CUPS entrega principalmente identificador del trabajo, usuario propietario, tamaño y fecha de envío. Los campos que CUPS no entrega directamente se completan con valores seguros:

- `Name`: identificador/título del trabajo CUPS.
- `Application`: `CUPS` por defecto.
- `Owner`: usuario dueño del trabajo.
- `Pages`: `-` hasta implementar lectura extendida.
- `Size`: tamaño formateado en B/KB/MB.
- `Feed`: `Default` hasta implementar lectura extendida de opciones del job.

Los identificadores de columna pueden configurarse en GORM como `Name`, `Application`, `Owner`, `Pages`, `Size`, `Feed` o sus variantes en minúscula.


## Phase 15 - OPENSTEP queue Pause/Continue toggle

- Added OPENSTEP-style queue button behavior.
- The queue pause button is now a single toggle:
  - shows `Pause` with `pause.tiff` for active jobs
  - shows `Continue` with `continue.tiff` for held/paused jobs
- Delete button loads `delete.tiff`.
- Queue status field now reflects the selected job:
  - `Printing`
  - `Printing is paused`
  - `No queued jobs.`
- The selected queue job drives button state.
- Queue job hold/resume/delete operations remain protected by `PM_ENABLE_CUPS_WRITES`.
- The code supports images located either in the app resources or inside `Queue.gorm`.

## Phase 16 - OPENSTEP Queue Table and Continue Image Fix

- Added automatic discovery of the NSTableView inside Queue.gorm when the outlet is accidentally connected to the NSScrollView or left unconnected.
- Queue table now sets its dataSource/delegate after resolving the actual NSTableView and reloads the selected CUPS jobs.
- Improved queue button image loading for pause/delete/continue icons, with fallbacks for continueD/resume/play/start names.
- The preferred GORM connection remains: connect queueJobsTableView directly to the NSTableView, not to the NSScrollView.

## Phase 17 - Queue Table Runtime Scroll Frame

- Retaken from the last known working queue table implementation.
- Added `ensureQueueTableFrameAndScrollViewIfNeeded`.
- The queue NSTableView is now normalized to the requested OPENSTEP-style frame: `x=8`, `y=8`, `w=526`, `h=121`.
- If the table is already inside an `NSScrollView`, the enclosing scroll view is resized and configured with vertical/horizontal scrollbars.
- If the table is not inside an `NSScrollView`, the code wraps the existing NSTableView in a runtime NSScrollView without changing the data source logic that was already displaying jobs.
- This package still excludes all `.gorm` and `Resources/` content.

## Fase 17c - Queue data table without duplicated header

- The Queue window keeps the OPENSTEP-style column-title bar created in GORM.
- The runtime NSTableView hides its own header view with `setHeaderView:nil` to avoid duplicated column titles.
- Queue data columns are sized to match the GORM design:
  - Name: 172
  - Application: 100
  - Owner: 60
  - Pages: 51
  - Size: 70
  - Feed: 43
- The NSTableView remains inside the runtime NSScrollView at `x=8 y=8 w=526 h=121`.

## Phase 17d - Queue Table Visual Alignment

- Disabled the horizontal scroller for the Queue jobs table.
- Hid the NSTableView internal header because Queue.gorm provides the OPENSTEP-style title bar.
- Disabled NSTableView grid lines for a cleaner OPENSTEP-style job list.
- Updated runtime queue column widths: Name 172, Application 102, Owner 64, Pages 57, Size 77, Feed 43.


## Phase 17e - Queue column width refinement

Adjusted OPENSTEP queue data-table column widths to match the GORM header bar: Name 172, Application 102, Owner 62, Pages 55, Size 70, Feed 43.


## Phase 17g - Queue width adjustment

Adjusted queue table runtime column widths: Name 172, Application 102, Owner 62, Pages 53, Size 65, Feed 49.

## Phase 17i - Printers table OPENSTEP styling

- Applied the same data-table visual behavior used by Queue.gorm to the Printers panel table.
- The Printers NSTableView now hides its native header because the column-title bar is drawn in GORM.
- Removed internal grid lines and intercell spacing.
- Normalized the first three columns to Name, Type and Host.
- Applied column widths: Name 137, Type 152, Host 93.
- Added host display derivation from the CUPS device URI, with fallback labels for USB, Bonjour, Parallel, Serial, File and Local.


## Phase 17k - Printers table width adjustment

Adjusted the Printers table column widths to Name=148, Type=131, Host=103 while preserving the OPENSTEP-style custom header bar, vertical-only scroll, no internal grid, and frame x=8 y=7 w=406 h=127.

## Phase 19 - Queue Delete and Printers Test alignment

This phase aligns the action layout with the current GORM design:

- `Delete` is treated as a Queue-only operation for print jobs.
- `Printers.gorm` no longer configures Delete/Pause button images or enables those actions.
- `deletePrinter:` remains as a harmless compatibility action, but only shows an informational message.
- `Test` remains a Printers action and is guarded by `PM_ENABLE_CUPS_WRITES`.
- Queue job deletion continues to use `QueueManager deleteJobWithID:error:` and the selected queue job.

The default build remains safe and read-only. Real CUPS write operations still require:

```sh
make enable_cups_writes=yes cups_privilege=sudo
```

or:

```sh
make enable_cups_writes=yes cups_privilege=pkexec
```

## Phase 20 - Security Manager integration

- Added `Managers/PMSecurityManager.h/.m`.
- Centralizes compile-time write enablement checks using `PM_ENABLE_CUPS_WRITES`.
- Centralizes default privilege mode from `cups_privilege=none|sudo|pkexec`.
- Validates whether `sudo` or `pkexec` exists before running privileged operations.
- `PrintManagerController` now uses `PMSecurityManager` before showing `Privilege.gorm`.
- If CUPS writes are disabled, administrative actions stop before calling backend managers and show a clear message.
- Added `showSecurityStatus:` as an optional action that can be connected to a menu item for diagnostics.

Build examples:

```sh
make clean && make
make clean && make enable_cups_writes=yes cups_privilege=sudo
make clean && make enable_cups_writes=yes cups_privilege=pkexec
make clean && make enable_cups_writes=yes cups_privilege=none
```

## Phase 21 - Security Status menu auto-wiring

- Added automatic menu hookup for a `Security Status...` item in `PrintManager.gorm`.
- The item can be titled `Security Status`, `Security Status...`, `Security Status…`, `Security`, `Estado de seguridad`, or `Seguridad`.
- When found, the item is forced to target `PrintManagerController` and action `showSecurityStatus:`.
- This keeps the diagnostic available even if GORM revalidates or rebuilds the menu after launch.
- No `Resources/` or `.gorm` files are included in this package; connect the menu item in your local GORM if desired, or rely on the runtime auto-wiring by using one of the supported titles.


## Phase 22 - Security preflight and setup diagnostics

- Added PMSecurityManager configuredPrivilegeModeReadyWithMessage:.
- Added sudo non-interactive preflight using sudo -n true when the build is compiled with cups_privilege=sudo.
- Added privilegeSetupInstructions for sudoers/pkexec setup guidance.
- Added showSecuritySetup: action. A menu item titled Security Setup... or Configuración de seguridad... is auto-wired at runtime.
- Security Status now includes configured privilege readiness.
- No Resources/ or .gorm files are shipped in this package; keep using the user's GORM resources.

## Phase 23 — Security status/setup split and privilege templates

Security menu actions are now intentionally different:

- `showSecurityStatus:` displays the current runtime/build status: whether CUPS writes are enabled, the configured privilege mode, sudo/pkexec availability and preflight readiness.
- `showSecuritySetup:` displays setup instructions: how to compile for sudo or pkexec, and where the included sudoers/polkit templates are located.

Added template files:

- `Packaging/sudoers.d/printmanager-cups.example`
- `Packaging/polkit/com.nextspace.PrintManager.cups.policy.example`
- `SECURITY_PRIVILEGE_TEMPLATES.md`

These files are documentation/templates only and are not installed automatically.

## Phase 24 — Prepared privileged helper foundation

This phase introduces a separate helper prototype:

```text
Helpers/PrintManagerHelper/
├── PrintManagerHelper.m
├── GNUmakefile
└── README.md
```

The helper is **not activated automatically** by PrintManager.app yet. It prepares the architecture where the GUI remains unprivileged and privileged CUPS operations are routed through a small, auditable command helper.

Supported helper actions:

```text
create-printer
modify-printer
print-test-page
delete-job
hold-job
resume-job
```

The helper validates printer names, job IDs, models and URI prefixes before executing CUPS commands. It is intended to be authorized later through sudo or polkit/pkexec.

Additional packaging templates were added:

```text
Packaging/sudoers.d/printmanager-helper.example
Packaging/polkit/com.nextspace.PrintManager.helper.policy.example
Packaging/polkit/printmanager-helper-pkexec-wrapper.example
```

Nothing is installed or enabled automatically.

## Phase 25 — Privileged Helper Client Backend

Added `PMPrivilegedHelperClient` as the application-side client for the future privileged helper architecture.

### New files

```text
Managers/PMPrivilegedHelperClient.h
Managers/PMPrivilegedHelperClient.m
```

### Build flag

The helper backend is disabled by default. To route administrative CUPS operations through `PrintManagerHelper`, build with:

```bash
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

or:

```bash
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

### Runtime behavior

When `PM_USE_PRIVILEGED_HELPER=1`, the following operations are routed to `PrintManagerHelper`:

```text
create-printer
modify-printer
print-test-page
delete-job
hold-job
resume-job
```

Direct command execution remains available when `enable_helper_backend` is not enabled.

### Security diagnostics

`PMSecurityManager` now reports:

```text
Privileged helper backend: enabled/disabled
Privileged helper path: /usr/libexec/PrintManager/PrintManagerHelper
Privileged helper available: yes/no
```

If the helper backend is enabled but the helper is not installed/executable, the security preflight fails before any administrative operation is attempted.

## Phase 26 — Helper install directory preflight

Updated `Helpers/PrintManagerHelper/GNUmakefile` so `make install` creates the helper installation directory before GNUstep Make attempts to install the helper binary.

The helper install directory is:

```text
/usr/libexec/PrintManager
```

The rule honors `DESTDIR` for package builds:

```bash
make install DESTDIR=/tmp/pkgroot
```

This creates:

```text
/tmp/pkgroot/usr/libexec/PrintManager
```

No privileged helper is activated automatically by this change.

## Phase 27 — Helper GNUmakefile sudo environment fix

The helper GNUmakefile now handles the common case where `sudo make install`
clears `GNUSTEP_MAKEFILES`.  It attempts to locate `common.make` in standard
NEXTSPACE/GNUstep locations before including it, and reports a clear error if
none are found.  The install target still creates `/usr/libexec/PrintManager`
automatically and honors `DESTDIR`.


## Phase 28 - Helper self-test and application-side helper diagnostics

- Added `PrintManagerHelper --self-test`.
- The helper self-test verifies that `lpadmin`, `lp`, and `cancel` are available.
- Added `PMPrivilegedHelperClient` diagnostic methods for helper version and self-test.
- `PMSecurityManager` now includes helper version and self-test output in Security Status.
- When `enable_helper_backend=yes`, security preflight now verifies that the helper exists and passes self-test before privileged operations continue.


## Phase 29 — Helper installation scripts and top-level convenience targets

Added helper installation support without activating privileged behavior automatically.

New files:

```text
Packaging/scripts/printmanager-helper-install.sh
Packaging/scripts/printmanager-helper-uninstall.sh
Packaging/scripts/printmanager-helper-verify.sh
HELPER_INSTALLATION.md
```

The helper remains outside `PrintManager.app` and is installed to the stable system path:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

The installer creates the destination directory, installs the helper with mode `0755`, supports `DESTDIR`, and runs `--version` plus `--self-test` after installation. No sudoers or polkit files are installed automatically.

## Phase 30 - Helper dry-run validation

Added safe dry-run support to `PrintManagerHelper`:

```sh
PrintManagerHelper --dry-run ACTION [ARGS...]
```

The helper now validates arguments and prints the CUPS command that would be executed without modifying CUPS. A project-level script was added:

```sh
Packaging/scripts/printmanager-helper-dryrun.sh
```

and a convenience make target:

```sh
make dryrun-helper
```

This gives a safe way to verify helper command validation before enabling real administrative CUPS operations.


## Phase 31 — Security backend diagnostics and helper dry-run integration

- Added explicit administrative backend reporting: direct CUPS commands vs privileged helper.
- Added `PMPrivilegedHelperClient -runHelperDryRunWithActionArguments:output:error:`.
- Added `PMSecurityManager -helperDryRunSummary`.
- Security Status now includes helper dry-run validation when the helper is installed.
- Fixed menu stabilization so `Security Setup...` remains mapped to `showSecuritySetup:` instead of being forced back to `showSecurityStatus:`.
- Added `SECURITY_BACKEND_MODES.md`.

## Phase 32 — Administrative Audit Log

Added `PMAuditLogger` to record administrative operation attempts and results in a local per-user log:

```text
~/Library/Logs/PrintManager/admin-operations.log
```

The controller now logs blocked, canceled, authorized, success, and failed administrative flows for:

- Create / Modify printer
- Print test page
- Hold / Resume / Delete queue job

Added optional action:

```objc
- (IBAction)showAuditLog:(id)sender;
```

A menu item named `Audit Log...` can be connected manually in GORM, and common English/Spanish audit-log titles are auto-wired at runtime.

## Phase 33 - Audit log maintenance

- Added automatic rotation for `~/Library/Logs/PrintManager/admin-operations.log`.
- Default maximum log size: 1 MiB.
- Default retained rotated files: 5 (`admin-operations.log.1` through `.5`).
- Added `clearAuditLog:` action for a future `Clear Audit Log...` menu item.
- `showAuditLog:` now reports the active log path and rotation limits.
- The clear operation writes a new audit entry after truncating/recreating the log, so the action itself remains traceable.

Suggested optional menu entries in `PrintManager.gorm`:

- `Audit Log...` -> `showAuditLog:`
- `Clear Audit Log...` -> `clearAuditLog:`


## Phase 34 - Audit Log Open/Reveal Actions

Added two optional menu actions for audit log usability:

- `openAuditLog:` opens `~/Library/Logs/PrintManager/admin-operations.log` with the system workspace.
- `revealAuditLog:` opens `~/Library/Logs/PrintManager/` with the system workspace.

The menu autowire logic recognizes titles such as:

- `Open Audit Log...`
- `Reveal Audit Log...`
- `Show Audit Log Folder...`
- `Abrir log de auditoría...`
- `Mostrar carpeta de auditoría...`

The existing `showAuditLog:` action remains a modal summary/tail viewer. `clearAuditLog:` continues to truncate/recreate the log and then records the clear operation.

## Phase 35 — Environment Diagnostics

Added `PMDiagnosticsManager` to provide a read-only diagnostics summary from the application.

The diagnostics report includes:

- process/user/bundle paths
- CUPS command availability: `lpstat`, `lpinfo`, `lpadmin`, `lp`, `cancel`, `cupsenable`, `cupsdisable`
- privilege tool availability: `sudo`, `pkexec`
- expected GORM resources in the application bundle
- expected TIFF button resources
- helper installation/executability at `/usr/libexec/PrintManager/PrintManagerHelper`

New optional menu action:

```objc
- (IBAction)showDiagnostics:(id)sender;
```

Suggested menu item in `PrintManager.gorm`:

```text
Diagnostics...
```

The controller also attempts to autowire menu items titled `Diagnostics`, `PrintManager Diagnostics`, `Environment Diagnostics`, `Diagnóstico`, or `Diagnóstico de entorno`.


## Phase 36 - Security execution preflight integration

- `PrintManagerController` now validates the selected privilege mode through `PMSecurityManager` after `Privilege.gorm` confirmation and before any administrative CUPS action is executed.
- The preflight blocks unsafe execution when write operations are disabled, the helper backend is enabled but missing, helper self-test fails, sudo cannot run non-interactively, or pkexec/sudo are unavailable.
- Blocked, canceled, authorized, success and failed administrative operations continue to be logged through `PMAuditLogger`.
- This phase does not enable writes by default; normal builds remain safe.


## Phase 37 - Polkit fixed-wrapper helper setup

Added a fixed pkexec wrapper for `PrintManagerHelper`:

```text
/usr/libexec/PrintManager/PrintManagerHelper.pkexec
```

The polkit policy now authorizes the wrapper path through
`org.freedesktop.policykit.exec.path`. The application validates that the
wrapper exists before using helper backend with `cups_privilege=pkexec`.

New convenience targets:

```bash
sudo make install-polkit
make verify-polkit
sudo make uninstall-polkit
```

The setup remains manual; no polkit or sudoers files are installed by default.


## Phase 38 - Final sudoers helper integration

Added a stricter sudoers template for `PrintManagerHelper` and install/verify/uninstall scripts. The sudoers configuration authorizes the helper subcommands instead of authorizing raw CUPS commands directly.

New files:

- `Packaging/scripts/printmanager-sudoers-install.sh`
- `Packaging/scripts/printmanager-sudoers-verify.sh`
- `Packaging/scripts/printmanager-sudoers-uninstall.sh`
- `SUDOERS_HELPER_SETUP.md`

New targets:

```sh
sudo make install-sudoers
make verify-sudoers
sudo make uninstall-sudoers
```

## Phase 39 — Security preflight and explicit template installer

Added:

- `Packaging/scripts/printmanager-security-verify.sh`
- `Packaging/scripts/printmanager-security-install-templates.sh`
- `SECURITY_PREFLIGHT.md`
- `make verify-security`
- `sudo make install-security-templates`

The new preflight validates helper installation, helper self-test, helper dry-run, sudo readiness, pkexec readiness, sudoers presence, and polkit presence without changing CUPS. Security templates are still installed only when explicitly requested.

## Phase 40 - Security verify test-page dry-run fix

- Fixed `Packaging/scripts/printmanager-security-verify.sh` so `print-test-page` dry-run receives a readable temporary test page file.
- The script now creates `/tmp/printmanager-test-page.XXXXXX`, passes it with `--file`, and removes it safely via trap/cleanup.
- This resolves the false hard failure: `PrintManagerHelper: readable test page file is required.`

## Phase 41 - Guarded live helper testing

Added `Packaging/scripts/printmanager-helper-live-test.sh` and `LIVE_HELPER_TESTING.md`.

The script can perform real helper operations for controlled validation:

- print-test-page
- hold-job
- resume-job
- delete-job

It refuses to run live operations unless `PRINTMANAGER_ALLOW_LIVE_TESTS=yes` is set.

## Phase 42 — Security mode report and completion checklist

Added:

- `Packaging/scripts/printmanager-security-mode-report.sh`
- `make security-report`
- `SECURITY_COMPLETION_CHECKLIST.md`

Purpose:

- Show installed helper, sudoers, polkit, wrapper, and command availability.
- Print the recommended build modes.
- Provide the final sequence before enabling real CUPS write operations.

## Phase 43 - Security Status helper dry-run temporary test page

- Updated `PMSecurityManager` so the in-application `Security Status...` helper dry-run validation creates a temporary test page file at runtime.
- The `print-test-page` dry-run no longer depends on `/tmp/printmanager-test-page.txt` already existing.
- The temporary file is removed after the dry-run checks complete.
- This matches the behavior previously added to `printmanager-security-verify.sh`.

## Phase 44 — Security Build Profiles

Added convenience build targets for the supported administrative backend modes:

- `make build-safe`
- `make build-direct-sudo`
- `make build-helper-sudo`
- `make build-helper-pkexec`
- `make build-helper-current-user`
- `make security-ready-check`

Added documentation:

- `SECURITY_BUILD_PROFILES.md`

These targets do not install privilege files automatically. They only compile the application with the selected backend profile.

## Phase 45 — Test Page Fallback

The Printers window **Test** action now falls back to a generated temporary text test page when the standard CUPS test-page files are missing. This prevents false failures on distributions that do not install `/usr/share/cups/data/testprint` or similar files by default.

The fallback file is created in the system temporary directory and then submitted through the same selected administrative backend: direct CUPS commands or `PrintManagerHelper`.


## Phase 46 - Security Session Controls

Added UI actions for reviewing and clearing the privilege method remembered for the current application session.

New actions:

- `showSecuritySession:`
- `clearRememberedPrivilegeMode:`

The feature is designed for the existing `Privilege.gorm` "remember for session" option. It stores only the selected privilege method and never stores passwords.

## Phase 47 - Helper hardening

- Added strict helper option validation.
- Rejected duplicate helper options.
- Restricted test page file paths to safe PrintManager/CUPS locations.
- Removed `file://` from default allowed device URI prefixes.
- Added helper hardening documentation.

## Phase 48 - Helper validation tests

Added `Packaging/scripts/printmanager-helper-validation-test.sh` and `make validate-helper-hardening` to exercise helper argument hardening in dry-run mode. The test suite validates both accepted and rejected helper invocations without modifying CUPS.

## Phase 49 - Installed helper hardening/version check

- Bumped PrintManagerHelper to 0.2 so validation can detect whether the hardened helper is actually installed.
- Hardened option parsing: unsupported options, duplicate options, missing option values, and unexpected positional arguments are rejected before command construction.
- Fixed a duplicate fprintf statement in the helper exception path.
- Updated printmanager-helper-validation-test.sh to fail clearly when the installed helper is older than the source tree; reinstall with `make helper && sudo make install-helper`.


## Phase 50 — sudo install-helper environment fix

The main GNUmakefile now detects GNUSTEP_MAKEFILES when sudo clears the environment, so `sudo make install-helper` no longer expands the include path to `/common.make`. The helper install script also recognizes GNUstep object output paths such as `obj/PrintManagerHelper.obj/PrintManagerHelper`.

## Phase 53 - Helper version compatibility gate

- Added a minimum supported helper version check in `PMPrivilegedHelperClient`.
- PrintManager now requires `PrintManagerHelper 0.2` when the helper backend is enabled.
- `PMSecurityManager` blocks administrative operations when an older helper is installed, even if `--self-test` passes.
- `Security Status...` now shows helper version, minimum required version, and compatibility status.
- Added `HELPER_VERSION_COMPATIBILITY.md`.

## Phase 54 — Final security readiness check

Added `Packaging/scripts/printmanager-security-final-check.sh` and `make security-final-check`.

The target runs helper verification, full security verification, helper hardening validation and the security mode report as one final gate before controlled GUI testing with `build-helper-sudo` or `build-helper-pkexec`.

## Phase 55 - Polkit agent diagnostic gate

Added detection for a graphical Polkit authentication agent in the user session.
When `pkexec` is selected and no agent is detected, PrintManager now blocks the
operation before calling `pkexec` and shows a clear explanation instead of the
low-level `/dev/tty` textual authentication agent error. This keeps the project
usable with `build-helper-sudo` while the NEXTSPACE-specific Polkit agent is
implemented later.

## Phase 56 - Security readiness report

Added `showSecurityReadiness:` and `PMSecurityManager controlledTestingReadinessSummary`.
The readiness report gives a direct ready/not-ready decision for controlled GUI testing and explains the next action, especially when the pkexec backend is selected but no graphical Polkit authentication agent is available.

## Phase 59 - Create Printer Types Table Frame and Scroll

- Added runtime framing for `configureTypesTableView` in the Create New Printer panel.
- The table is forced to `w:272 h:145`, preserving the origin defined in GORM.
- If the table is already inside an `NSScrollView`, the existing scroll view is adjusted.
- If the table is not inside an `NSScrollView`, one is created at runtime.
- Horizontal scrolling is disabled; vertical scrolling is enabled.
- The internal table header remains hidden so the OPENSTEP-style title bar drawn in GORM can be used.

## Phase 60 — Retiro total del andamiaje de privilegios legacy

Se completó la migración a un **único backend privilegiado**, el daemon
`printmanagerd`, y se eliminó por completo toda la maquinaria anterior descrita
en las fases 24–51. Esta fase es el cierre de ese trabajo.

**Eliminado del código y del build:**

- Helper setuid `Helpers/PrintManagerHelper/` (binario, GNUmakefile y self-test).
- `PMCommandRunner` / `PMCommandResult` (ejecución de subprocesos con escalada).
- `PMCUPSPathResolver` (rutas de `lpadmin`/`lp`/`cancel` para el camino directo).
- `PrivilegeController` y `Resources/Privilege.gorm` (popup de selección sudo/pkexec).
- El enum `PMCommandPrivilegeMode` (`none`/`sudo`/`pkexec`) y todas sus firmas
  (`writePrivilegeMode`, `setWritePrivilegeModeOverride:`, `defaultPrivilegeMode`,
  `nameForPrivilegeMode:`, el delegate `didChangePrivilegeMode:`, etc.).
- Flags de build `enable_cups_writes`, `cups_privilege=sudo|pkexec`,
  `enable_helper_backend`, `use_daemon=no`. El build ahora es `-DPM_USE_DAEMON=1`
  incondicional.
- Empaquetado de `polkit` y `sudoers.d` y sus scripts de install/verify/uninstall;
  scripts `printmanager-helper-*` y `test-security-regression.sh`.
- Documentos de operación del modelo legacy (instalación/validación/hardening del
  helper, polkit, sudoers, modos de backend, perfiles de build, sesión de
  privilegio, dry-run).

**Modelo resultante:**

- La GUI corre sin privilegios. Toda operación administrativa de CUPS se despacha
  al daemon `printmanagerd` por `/run/printmanager/cups.sock` (modo `0660`,
  `root:lpadmin`).
- El daemon autentica al llamante con `SO_PEERCRED` (grupo `lpadmin`) y
  **revalida cada petición** server-side antes de tocar CUPS.
- `PMOperationCoordinator` ya no muestra diálogo de selección de backend: verifica
  disponibilidad de escritura, registra en auditoría (`mode=daemon`) y la
  operación va directa al daemon.
- Las lecturas (listar impresoras/trabajos, control de los propios trabajos) usan
  libcups directamente, sin privilegio.

**Rollback:** mediante git (etiqueta `pre-legacy-removal`), no por flag de build.

A partir de aquí, la referencia de arquitectura y despliegue es el `README.md`
raíz; `doc/SECURITY_READINESS.md` mantiene la checklist de puesta en marcha del
daemon.
