# PrintManager Security Backend Modes

PrintManager now separates three concerns:

1. **Write enablement**: controlled at compile time with `enable_cups_writes=yes`.
2. **Privilege method**: `cups_privilege=none`, `cups_privilege=sudo`, or `cups_privilege=pkexec`.
3. **Administrative backend**: direct CUPS command execution or the external `PrintManagerHelper`.

## Safe default

```sh
make clean
make
```

This build never runs administrative CUPS commands.

## Direct CUPS backend

```sh
make clean
make enable_cups_writes=yes cups_privilege=sudo
```

or:

```sh
make clean
make enable_cups_writes=yes cups_privilege=pkexec
```

The application invokes CUPS tools directly through `PMCommandRunner`.

## Helper backend

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

The application invokes `/usr/libexec/PrintManager/PrintManagerHelper`, and the helper validates the action and arguments before running the CUPS command. This is the preferred production direction.

## Diagnostics

Use the `Security Status...` menu item. It reports:

- CUPS write enablement
- selected privilege mode
- administrative backend
- helper path and availability
- helper version
- helper self-test
- helper dry-run validation

The dry-run validation does not modify CUPS.
