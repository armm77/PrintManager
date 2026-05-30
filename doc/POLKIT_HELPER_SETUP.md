# PrintManagerHelper polkit / pkexec setup

This phase keeps privileged execution separated from `PrintManager.app`.
The application remains unprivileged. Administrative operations are delegated to:

```text
/usr/libexec/PrintManager/PrintManagerHelper.pkexec
  -> /usr/libexec/PrintManager/PrintManagerHelper
```

The polkit policy authorizes the fixed wrapper path, not arbitrary CUPS commands.

## Manual install

Build and install the helper first:

```bash
make helper
sudo make install-helper
make verify-helper
```

Install the pkexec wrapper and policy:

```bash
sudo Packaging/scripts/printmanager-polkit-install.sh
Packaging/scripts/printmanager-polkit-verify.sh
```

Build the app for helper + pkexec mode:

```bash
make clean
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec
```

## Files installed manually

```text
/usr/libexec/PrintManager/PrintManagerHelper
/usr/libexec/PrintManager/PrintManagerHelper.pkexec
/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy
```

## Notes

Do not set the helper or wrapper as setuid. Use polkit/pkexec or sudoers.d to authorize execution.
