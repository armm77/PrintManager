# Security Readiness

Phase 56 adds an in-application readiness report for controlled administrative testing.

Suggested menu item in `PrintManager.gorm`:

- `Security Readiness...` -> `File Owner` -> `showSecurityReadiness:`

The action summarizes:

- whether CUPS write operations are enabled at compile time
- selected administrative backend: direct CUPS or privileged helper
- selected privilege mode: current user, sudo or pkexec
- helper installation state
- helper minimum version compatibility
- helper self-test
- pkexec wrapper and graphical Polkit agent state when pkexec is selected
- final result: ready/not ready for controlled GUI testing

This is separate from `Security Status...`:

- `Security Status...` is a detailed runtime inventory.
- `Security Readiness...` gives a decision-oriented preflight result and next action.
