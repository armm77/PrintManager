# PrintManager Security Session

Phase 46 adds session-level privilege method visibility and reset controls.

## Purpose

`Privilege.gorm` already has a "remember for session" checkbox. PrintManager now exposes the remembered state in the UI so an operator can review or clear it without restarting the application.

No passwords are stored. Only the selected method is remembered:

- current user
- sudo
- pkexec

## Optional menu items

Add these to `PrintManager.gorm` if desired:

- `Security Session...` -> `showSecuritySession:`
- `Clear Privilege Session...` -> `clearRememberedPrivilegeMode:`

The controller also auto-wires common English and Spanish titles.

## Behavior

`showSecuritySession:` displays the default mode, last authorized mode, remembered mode, and a note that credentials are never stored.

`clearRememberedPrivilegeMode:` clears the session override, resets managers to the default build mode, and writes an audit entry.
