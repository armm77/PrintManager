# PrintManager Security Module - Closed Scope

This document marks the security component as complete for the current
PrintManager development cycle.

## Final security architecture

PrintManager keeps the graphical application unprivileged and delegates
privileged printer/job operations to a single root daemon over a Unix domain
socket:

- Application: `/Applications/PrintManager.app` (unprivileged)
- Daemon: `printmanagerd` (root), source under `Helpers/printmanagerd/`
- Socket: `/run/printmanager/cups.sock` — mode `0660`, owner `root:lpadmin`
- Authentication: `SO_PEERCRED`; caller must be in the `lpadmin` group
- Validation: every request is re-validated server-side before any CUPS call

There is **no setuid helper, no sudo and no pkexec**. The previous helper /
sudo / pkexec / polkit architecture was removed (see `DEVELOPMENT_PHASES.md`,
Phase 60).

## Completed pieces

- `PMSecurityManager` — authorisation state (lpadmin membership, write availability)
- `PMPrivilegedHelperClient` — typed client proxy to the daemon
- `PMHelperConnection` — Unix-domain-socket transport + JSON framing
- `printmanagerd` — the privileged daemon (auth, validation, CUPS execution)
- `PMOperationCoordinator` — authorisation gate + audit logging
- `PMAuditLogger` — append-only operation log (`mode=daemon`)
- daemon install / verify / rollback scripts under `Packaging/scripts/`

## Commands validated

```sh
make clean && make
sudo ./Packaging/scripts/printmanager-install-daemon.sh
./Packaging/scripts/printmanager-verify-daemon.sh
```

Expected verification result:

```text
All checks passed. printmanagerd is correctly installed.
```

## Scope freeze

Do not add more security features unless one of these happens:

1. A real security defect is found.
2. A required administrative operation is not covered by the daemon protocol.
3. The deployment target changes in a way that affects the privilege model.

Next development focus should return to PrintManager functionality:

- Create printer
- Modify printer
- Test page
- Queue pause/continue/delete
- Printer/fax/scanner modules
