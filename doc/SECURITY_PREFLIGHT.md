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

The daemon backend is always compiled (`-DPM_USE_DAEMON=1`); there are no
write-enable or privilege-backend build profiles.

## Test-page note

`print-test-page` resolves the `--file` argument, opens it with
`O_RDONLY|O_NOFOLLOW`, confirms it is a regular file, and streams its bytes to
CUPS via the IPP create-job/send-document sequence — the path is never handed to
cupsd. All of this happens inside the daemon, after caller authentication.
