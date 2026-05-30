# PrintManager Security Preflight

This phase adds a single verification entry point for the privileged printing stack.

## Verify everything without changing system configuration

```sh
make verify-security
```

This checks:

- `/usr/libexec/PrintManager/PrintManagerHelper` exists and is executable.
- `PrintManagerHelper --version` works.
- `PrintManagerHelper --self-test` can find required CUPS commands.
- Helper dry-run validation works for create, modify, test-page, delete-job, hold-job, and resume-job.
- `sudo` availability and optional sudoers syntax.
- `sudo -n PrintManagerHelper --self-test`, if possible.
- `pkexec` availability.
- `/usr/libexec/PrintManager/PrintManagerHelper.pkexec` availability.
- polkit policy presence.

The verification script does not modify CUPS and does not install policy files.

## Explicit installation of security templates

The templates are not installed by normal `make install`. To install them intentionally:

```sh
sudo make install-security-templates
```

This installs both sudoers and polkit templates. You may also install them separately:

```sh
sudo Packaging/scripts/printmanager-security-install-templates.sh sudoers
sudo Packaging/scripts/printmanager-security-install-templates.sh polkit
```

Review the files before installing in production.

## Recommended sequence for helper + sudo

```sh
make helper
sudo make install-helper
sudo make install-sudoers
make verify-security
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

## Recommended sequence for helper + pkexec

```sh
make helper
sudo make install-helper
sudo make install-polkit
make verify-security
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

## Phase 40 note: print-test-page dry-run

`print-test-page` validates that the `--file` argument points to a readable file, even in dry-run mode. The security verification script now creates a temporary test page in `/tmp`, passes it to `PrintManagerHelper --dry-run print-test-page`, and removes it afterwards. This keeps the verification safe while exercising the same argument validation used by real execution.
