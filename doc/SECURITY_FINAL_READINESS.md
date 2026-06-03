# PrintManager Security Final Readiness

A single final readiness check before using the application against the live
daemon backend.

## Command

```sh
./Packaging/scripts/printmanager-verify-daemon.sh
```

This verifies the complete privileged path in one pass: the daemon binary
(non-setuid), the socket (`/run/printmanager/cups.sock`, mode `0660`,
`root:lpadmin`), the systemd service state (active + enabled), daemon
connectivity (`ping`), and the current user's `lpadmin` membership.

## Expected result

```text
All checks passed. printmanagerd is correctly installed.
```

## If it fails

```sh
# (Re)install and enable the daemon, then re-verify:
sudo ./Packaging/scripts/printmanager-install-daemon.sh
./Packaging/scripts/printmanager-verify-daemon.sh

# If the only failure is lpadmin membership:
sudo usermod -aG lpadmin <user>     # then log out and back in
```

Inspect the daemon's own logs when diagnosing a failure:

```sh
sudo journalctl -u printmanagerd -f
```

## After success

Build and run the application normally:

```sh
make clean && make
```

Administrative operations are dispatched straight to `printmanagerd` — there is
no privilege-selection dialog and no setuid helper. The daemon authenticates the
caller (lpadmin via SO_PEERCRED), re-validates every request, and performs the
CUPS operation as root.
