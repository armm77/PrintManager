# PrintManager

PrintManager is an Objective-C GNUstep/NEXTSPACE application inspired by OPENSTEP PrintManager. It provides a graphical front-end for CUPS printers and print queues.

Current project characteristics:

```text
- Objective-C
- GNUstep / NEXTSPACE frameworks
- GORM-based UI supplied separately
- MVC-style organization
- CUPS command backend
- ARC enabled, with compatibility macros for non-ARC builds
- Security module with guarded CUPS write operations
- Prepared privileged helper prototype
```

This source ZIP intentionally excludes:

```text
Resources/
*.gorm
```

The user-maintained GORM and image resources should be copied into the project locally.

## Build

```bash
make clean
make
```

## Safe default

By default, CUPS write operations are disabled.

```bash
make clean
make
```

## Laboratory write-enabled builds

```bash
make clean
make enable_cups_writes=yes cups_privilege=sudo
```

or:

```bash
make clean
make enable_cups_writes=yes cups_privilege=pkexec
```

## Helper prototype

A future privileged-helper architecture is prepared under:

```text
Helpers/PrintManagerHelper/
```

The helper is not yet activated automatically by the GUI. It is provided as the foundation for a safer macOS-like architecture where the GUI remains unprivileged and a small authorized helper performs administrative CUPS operations.

## Privileged helper quick commands

Build helper:

```bash
make helper
```

Install helper:

```bash
sudo make install-helper
```

Verify helper:

```bash
make verify-helper
```

See `HELPER_INSTALLATION.md` for details.
