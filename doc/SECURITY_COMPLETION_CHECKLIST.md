# PrintManager Security Completion Checklist

The recommended sequence to bring up the privileged printing path. The single
privileged backend is the **printmanagerd** daemon — there is no helper, sudo,
pkexec or polkit to configure.

## 1. Build the application

```sh
make clean
make
```

The daemon backend is always compiled (`-DPM_USE_DAEMON=1`).

## 2. Install and enable the daemon

```sh
sudo ./Packaging/scripts/printmanager-install-daemon.sh
```

This builds `Helpers/printmanagerd/`, installs the (non-setuid) binary, installs
and enables the systemd unit, and starts the service. The unit creates the
runtime directory and the socket `/run/printmanager/cups.sock` with mode `0660`,
owner `root:lpadmin`.

## 3. Grant administrative access

A user must be in the `lpadmin` group to be authorised by the daemon
(`SO_PEERCRED`):

```sh
sudo usermod -aG lpadmin <user>     # then log out and back in
```

## 4. Verify

```sh
./Packaging/scripts/printmanager-verify-daemon.sh
```

Expected:

```text
All checks passed. printmanagerd is correctly installed.
```

## 5. Controlled live test

Run the application and exercise a real operation (e.g. print a test page or
create a printer) while watching the daemon log:

```sh
sudo journalctl -u printmanagerd -f
```

There is no privilege-selection dialog: the operation is dispatched straight to
the daemon, which authenticates the caller, re-validates the request, and
performs it as root.

## 6. Production notes

- Never run `PrintManager.app` as root, and never make any component setuid.
- The GUI stays unprivileged; only `printmanagerd` runs as root, behind the
  lpadmin-gated socket with server-side validation of every request.
- Emergency rollback of the migration is via git (tag `pre-legacy-removal`).
