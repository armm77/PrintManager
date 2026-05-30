# PrintManager Security Completion Checklist

This checklist is the recommended sequence before enabling real CUPS write operations from the graphical application.

## 1. Build and install the helper

```sh
make helper
sudo make install-helper
make verify-helper
```

Expected result:

```text
PrintManagerHelper 0.1
PrintManagerHelper 0.1 self-test
lpadmin: ...
lp: ...
cancel: ...
```

## 2. Install exactly one privilege path for testing

### Option A: sudo backend

```sh
sudo make install-sudoers
make verify-sudoers
```

Use this build:

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

### Option B: pkexec/polkit backend

```sh
sudo make install-polkit
make verify-polkit
```

Use this build:

```sh
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

## 3. Run full verification

```sh
make verify-security
make security-report
```

The verification should end with:

```text
OK: security verification completed without hard failures
```

## 4. Run controlled live tests only when ready

The live-test script refuses to run unless explicitly enabled:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes \
  Packaging/scripts/printmanager-helper-live-test.sh \
  --printer IMPRESORA \
  --test-page
```

For job operations, use an existing job ID:

```sh
lpstat -o IMPRESORA
```

Then:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes \
  Packaging/scripts/printmanager-helper-live-test.sh \
  --printer IMPRESORA \
  --job IMPRESORA-4 \
  --hold-resume-job
```

## 5. Production recommendation

For a NEXTSPACE desktop-style deployment, prefer:

```text
PrintManager.app -> pkexec -> PrintManagerHelper.pkexec -> PrintManagerHelper -> CUPS
```

Avoid running `PrintManager.app` as root and avoid setuid binaries.
