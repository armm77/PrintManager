# PrintManager Diagnostics

`PMDiagnosticsManager` is a read-only diagnostic component intended to help validate an installed PrintManager environment before testing privileged CUPS operations.

## Menu integration

Add an item to `PrintManager.gorm`:

```text
Diagnostics...
```

Connect it to:

```objc
File Owner -> showDiagnostics:
```

The controller also autowires common titles at runtime.

## What it checks

- Current process/user/home path
- Application bundle path
- Application resource path
- CUPS command availability
- `sudo` and `pkexec` availability
- Expected `.gorm` resources in the bundle
- Expected `.tiff` resources in the bundle
- Helper executability at `/usr/libexec/PrintManager/PrintManagerHelper`

## Safety

This action is read-only. It does not execute `lpadmin`, does not modify CUPS, and does not request privileges.
