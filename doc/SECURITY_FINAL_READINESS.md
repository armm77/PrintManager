# PrintManager Security Final Readiness

This phase adds a single final security readiness check that chains the helper, security, hardening and reporting validations already created in earlier phases.

## Command

```sh
make security-final-check
```

The check runs:

```sh
Packaging/scripts/printmanager-helper-verify.sh
Packaging/scripts/printmanager-security-verify.sh
Packaging/scripts/printmanager-helper-validation-test.sh
Packaging/scripts/printmanager-security-mode-report.sh
```

## Expected result

```text
OK: PrintManager security layer is ready for controlled app testing.
```

## If it fails

Run:

```sh
make helper-clean
make helper
sudo make install-helper
make validate-helper-hardening
make verify-security
make security-final-check
```

## App build profiles after success

For sudo based testing:

```sh
make build-helper-sudo
```

For polkit/pkexec based testing:

```sh
make build-helper-pkexec
```

The application should continue to use `Privilege.gorm` before every administrative operation. The helper remains outside the application bundle at:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```
