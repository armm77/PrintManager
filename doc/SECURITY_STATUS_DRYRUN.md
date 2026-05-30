# Security Status Dry-Run Validation

`Security Status...` now validates the helper dry-run path without requiring a pre-existing file in `/tmp`.

The application creates a temporary test page file, calls:

```sh
PrintManagerHelper --dry-run print-test-page --name PM_DRYRUN --file <temporary-file>
```

and removes the temporary file afterwards.

This avoids false failures where `print-test-page` was reported as failed only because `/tmp/printmanager-test-page.txt` did not exist.
