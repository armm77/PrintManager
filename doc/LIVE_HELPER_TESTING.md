# PrintManager live helper testing

Phase 41 adds an explicit live-test script for the privileged helper.

The normal verification scripts remain non-destructive. The live-test script is intentionally guarded so it cannot modify CUPS unless the operator explicitly sets:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes
```

## Script

```sh
Packaging/scripts/printmanager-helper-live-test.sh
```

## Safe examples

Print a small test page:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes \
  Packaging/scripts/printmanager-helper-live-test.sh \
  --printer IMPRESORA \
  --test-page
```

Hold and resume an existing job:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes \
  Packaging/scripts/printmanager-helper-live-test.sh \
  --printer IMPRESORA \
  --job IMPRESORA-4 \
  --hold-resume-job
```

Delete an existing job. This is destructive:

```sh
PRINTMANAGER_ALLOW_LIVE_TESTS=yes \
  Packaging/scripts/printmanager-helper-live-test.sh \
  --printer IMPRESORA \
  --job IMPRESORA-4 \
  --delete-job
```

## Target

From the project root:

```sh
make live-test-helper
```

The target intentionally fails unless you provide the required environment variable and options manually by invoking the script directly.

## Recommended order

```sh
make helper
sudo make install-helper
make verify-helper
make verify-security
```

Then run live tests only on a lab printer or a controlled queue.
