# PrintManagerHelper Validation Tests

Phase 48 adds a dry-run validation test suite for `PrintManagerHelper` hardening.

The script exercises both accepted and rejected command lines without modifying CUPS.

## Run

```sh
make validate-helper-hardening
```

or directly:

```sh
Packaging/scripts/printmanager-helper-validation-test.sh
```

## What it validates

Accepted examples:

- `--self-test`
- dry-run `create-printer`
- dry-run `print-test-page`
- dry-run `delete-job`

Rejected examples:

- unsupported action
- unsupported option
- duplicate option
- invalid printer name
- unsafe URI prefix such as `file://`
- invalid model characters
- control characters in location
- arbitrary test page paths such as `/etc/passwd`
- invalid job ID

The test suite should pass before enabling the helper backend for live administrative operations.
