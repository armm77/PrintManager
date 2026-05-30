# PrintManager Security Module - Closed Scope

This document marks the security component as complete for the current PrintManager development cycle.

## Final security architecture

PrintManager keeps the graphical application unprivileged and delegates privileged printer/job operations to an external helper:

- Application: `/Applications/PrintManager.app`
- Helper: `/usr/libexec/PrintManager/PrintManagerHelper`
- Minimum helper version: `0.2`
- Preferred backend for controlled tests: helper + sudo
- Future desktop backend: helper + pkexec/polkit, pending a NEXTSPACE Polkit Authentication Agent

## Completed pieces

- `PMSecurityManager`
- `PMPrivilegedHelperClient`
- `PrivilegeController`
- `PrintManagerHelper`
- helper install/verify scripts
- sudoers/polkit templates
- helper dry-run validation
- helper hardening validation
- minimum helper version gate
- basic audit logging

## Commands validated

```sh
make helper-clean
make helper
sudo make install-helper
/usr/libexec/PrintManager/PrintManagerHelper --version
make validate-helper-hardening
make verify-security
```

Expected helper version:

```text
PrintManagerHelper 0.2
```

Expected hardening result:

```text
OK: helper validation tests passed
```

## Build profile to continue application development

Use this profile for controlled functional testing without requiring a Polkit graphical agent:

```sh
make build-helper-sudo
```

Use this later, after integrating/starting a Polkit Authentication Agent for NEXTSPACE:

```sh
make build-helper-pkexec
```

## Scope freeze

Do not add more security features unless one of these happens:

1. A real security defect is found.
2. A required administrative operation is not covered by the helper.
3. NEXTSPACE Polkit Authentication Agent integration is started.

Next development focus should return to PrintManager functionality:

- Create printer
- Modify printer
- Test page
- Queue pause/continue/delete
- Printer/fax/scanner modules
