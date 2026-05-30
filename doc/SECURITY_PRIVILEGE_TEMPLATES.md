# PrintManager Security and Privilege Templates

PrintManager currently supports three privilege strategies for CUPS write operations:

```text
1. Direct/current user mode
2. sudo / sudoers.d
3. pkexec / polkit
```

The long-term architecture should use a small privileged helper instead of letting the GUI execute CUPS administrative commands directly.

## Existing CUPS command templates

Existing examples remain available for direct command execution:

```text
Packaging/sudoers.d/printmanager-cups.example
Packaging/polkit/com.nextspace.PrintManager.cups.policy.example
```

These are useful for laboratory testing.

## Prepared helper templates

Phase 24 adds helper-oriented templates:

```text
Packaging/sudoers.d/printmanager-helper.example
Packaging/polkit/com.nextspace.PrintManager.helper.policy.example
Packaging/polkit/printmanager-helper-pkexec-wrapper.example
```

These files are examples only. They are not installed automatically.

## sudoers.d helper installation

Review the file first:

```bash
cat Packaging/sudoers.d/printmanager-helper.example
```

Install manually:

```bash
sudo cp Packaging/sudoers.d/printmanager-helper.example /etc/sudoers.d/printmanager-helper
sudo chmod 0440 /etc/sudoers.d/printmanager-helper
sudo visudo -cf /etc/sudoers.d/printmanager-helper
```

Do not use broad sudo rules. Keep the helper path exact.

## polkit helper installation

Install the policy manually:

```bash
sudo cp Packaging/polkit/com.nextspace.PrintManager.helper.policy.example \
  /usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy
```

Install the wrapper manually:

```bash
sudo mkdir -p /usr/libexec/PrintManager
sudo cp Packaging/polkit/printmanager-helper-pkexec-wrapper.example \
  /usr/libexec/PrintManager/PrintManagerHelper.pkexec
sudo chmod 0755 /usr/libexec/PrintManager/PrintManagerHelper.pkexec
```

## Build the helper

```bash
cd Helpers/PrintManagerHelper
make clean
make
```

The helper makefile is prepared to install to:

```text
/usr/libexec/PrintManager/PrintManagerHelper
```

## Important security note

Do not make the helper setuid. Use polkit/pkexec or carefully restricted sudoers rules.
