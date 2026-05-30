# PrintManager Security Build Profiles

This document summarizes the supported build profiles for the administrative CUPS backend.

## 1. Safe build

```sh
make build-safe
```

Equivalent to:

```sh
make clean
make
```

Behavior:

- CUPS write operations are disabled.
- Test Page, Apply, Delete Job, Hold Job and Resume Job do not modify CUPS.
- This is the recommended daily development build.

## 2. Direct sudo backend

```sh
make build-direct-sudo
```

Equivalent to:

```sh
make clean
make enable_cups_writes=yes cups_privilege=sudo
```

Behavior:

- PrintManager executes CUPS tools through `sudo -n`.
- This mode is useful for debugging only.
- The preferred production path is the helper backend.

## 3. Helper + sudo backend

```sh
make build-helper-sudo
```

Equivalent to:

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

Required setup:

```sh
make helper
sudo make install-helper
sudo make install-sudoers
make verify-sudoers
make verify-security
```

Behavior:

- PrintManager calls `/usr/libexec/PrintManager/PrintManagerHelper` through `sudo -n`.
- Only helper subcommands are allowed by sudoers.
- The helper validates arguments before invoking CUPS.

## 4. Helper + pkexec/polkit backend

```sh
make build-helper-pkexec
```

Equivalent to:

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

Required setup:

```sh
make helper
sudo make install-helper
sudo make install-polkit
make verify-polkit
make verify-security
```

Behavior:

- PrintManager calls the fixed pkexec wrapper:
  `/usr/libexec/PrintManager/PrintManagerHelper.pkexec`
- polkit authorizes the wrapper.
- The wrapper delegates to `PrintManagerHelper`.
- This is the preferred desktop-style backend.

## 5. Helper + current user backend

```sh
make build-helper-current-user
```

Equivalent to:

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=none
```

Behavior:

- PrintManager calls the helper without sudo/pkexec.
- This only works if the current user already has CUPS administrative permissions.
- Useful for development systems where the user is in the right CUPS admin group.

## 6. Combined security readiness check

```sh
make security-ready-check
```

Runs:

```sh
Packaging/scripts/printmanager-security-verify.sh
Packaging/scripts/printmanager-security-mode-report.sh
```

Use this before compiling a write-enabled build.

## Recommended order for production-like testing

For the polkit path:

```sh
make helper
sudo make install-helper
sudo make install-polkit
make verify-helper
make verify-polkit
make verify-security
make build-helper-pkexec
openapp ./PrintManager.app
```

For the sudo path:

```sh
make helper
sudo make install-helper
sudo make install-sudoers
make verify-helper
make verify-sudoers
make verify-security
make build-helper-sudo
openapp ./PrintManager.app
```
