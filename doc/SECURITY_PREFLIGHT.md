# PrintManager Security Preflight

A single verification entry point for the privileged printing stack. The only
privileged backend is the **printmanagerd** daemon; there is no helper, sudo,
pkexec or polkit to check.

## Verify everything without changing system configuration

```sh
./Packaging/scripts/printmanager-verify-daemon.sh
```

This checks:

- the daemon binary is installed and is **not** setuid;
- the socket exists at `/run/printmanager/cups.sock` with mode `0660` and group `lpadmin`;
- the `printmanagerd` systemd service is active and enabled;
- the daemon responds to a `ping` request;
- the current user belongs to the `lpadmin` group.

The script does not modify CUPS and installs no policy files.

## Install / enable the daemon

```sh
sudo ./Packaging/scripts/printmanager-install-daemon.sh
```

This builds `Helpers/printmanagerd/`, installs the binary, installs and enables
the systemd unit (which creates the runtime directory and socket with the
correct ownership), and starts the service.

## Grant a user administrative access

Membership of the `lpadmin` group is what authorises a user (via `SO_PEERCRED`)
to talk to the daemon:

```sh
sudo usermod -aG lpadmin <user>     # then log out and back in
```

## Build

```sh
make clean
make
```

The daemon backend is always compiled; there are no
write-enable or privilege-backend build profiles.

## Test-page note

The app sends the test page straight to CUPS with `cupsPrintFile2()`, as any
user may print. The daemon neither opens nor prints files for its callers.
