# PrintManager Helper sudoers setup

This setup is optional. It is used only when PrintManager is built with:

```sh
make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo
```

The recommended sudo path authorizes only the helper, not raw CUPS commands. The helper performs its own argument validation before invoking `lpadmin`, `lp`, or `cancel`.

## Install for the current sudo user

```sh
make helper
sudo make install-helper
sudo make install-sudoers
make verify-sudoers
```

The installer uses `$SUDO_USER` by default. You can override it:

```sh
sudo PRINTMANAGER_SUDO_USER=armm77 make install-sudoers
```

## Install for a group

```sh
sudo groupadd -f printadmin
sudo usermod -aG printadmin armm77
sudo PRINTMANAGER_SUDO_GROUP=printadmin make install-sudoers
make verify-sudoers
```

Log out and back in after changing group membership.

## What is allowed

The sudoers template allows only these helper subcommands:

```text
create-printer
modify-printer
print-test-page
delete-job
hold-job
resume-job
```

It does not allow direct execution of `lpadmin`, `lp`, or `cancel`.

## Verify manually

```sh
sudo visudo -cf /etc/sudoers.d/printmanager-helper
sudo -n /usr/libexec/PrintManager/PrintManagerHelper --self-test
```

## Uninstall

```sh
sudo make uninstall-sudoers
```
