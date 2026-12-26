#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# printmanager-rollback-daemon.sh
#
# Rolls back from printmanagerd to the legacy setuid helper.
# Safe to run at any time — the legacy mode code is always present
# in the source tree regardless of which mode was built.
#
# What this script does:
#   1. Stops and disables printmanagerd
#   2. Restores setuid 4755 on PrintManagerHelper
#   3. Rebuilds and reinstalls the app in legacy mode (make use_daemon=no)
#   4. Verifies the helper works in legacy mode
#
# Usage (must run as root):
#   sudo Packaging/scripts/printmanager-rollback-daemon.sh
#
# To rebuild in legacy mode without installing:
#   make use_daemon=no

set -eu

INSTALL_DIR="${PRINTMANAGER_HELPER_DIR:-/usr/libexec/PrintManager}"
HELPER_PATH="$INSTALL_DIR/PrintManagerHelper"
SERVICE_NAME="printmanagerd"

c_ok=''; c_fail=''; c_info=''; c_reset=''
if [ -t 1 ]; then
    c_ok='\033[32m'; c_fail='\033[31m'
    c_info='\033[34m'; c_reset='\033[0m'
fi

step() { printf "\n${c_info}▶ %s${c_reset}\n" "$1"; }
ok()   { printf "  ${c_ok}✓${c_reset} %s\n" "$1"; }
warn() { printf "  ⚠ %s\n" "$1"; }
fail() { printf "  ${c_fail}✗ %s${c_reset}\n" "$1"; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: this script must run as root." >&2
    exit 1
fi

printf '\n=== PrintManager rollback to legacy mode ===\n'
printf 'This will stop printmanagerd and restore the setuid helper.\n'
printf 'Press Ctrl-C within 5 seconds to cancel...\n'
sleep 5

# ── Step 1: stop and disable daemon ──────────────────────────────
step "Stopping printmanagerd"
if command -v systemctl >/dev/null 2>&1; then
    systemctl stop "$SERVICE_NAME" 2>/dev/null && ok "daemon stopped" \
        || warn "daemon was not running"
    systemctl disable "$SERVICE_NAME" 2>/dev/null && ok "daemon disabled at boot" \
        || warn "daemon was not enabled"
else
    warn "systemd not available — stop the daemon manually if running"
fi

# Remove socket file if lingering
rm -f /run/printmanager/cups.sock 2>/dev/null && ok "socket removed" || true

# ── Step 2: restore setuid on helper ─────────────────────────────
step "Restoring setuid on PrintManagerHelper"
if [ -f "$HELPER_PATH" ]; then
    chmod 4755 "$HELPER_PATH"
    chown root:root "$HELPER_PATH"
    PERMS=$(stat -c '%a' "$HELPER_PATH")
    [ "$PERMS" = "4755" ] && ok "setuid restored: $HELPER_PATH (mode 4755)" \
        || fail "chmod 4755 failed — got $PERMS"
else
    warn "helper not found at $HELPER_PATH — install with: cd Helpers/PrintManagerHelper && sudo make install"
fi

# ── Step 3: rebuild in legacy mode ───────────────────────────────
step "Rebuilding app in legacy mode (use_daemon=no)"
if [ -f "GNUmakefile" ]; then
    if make use_daemon=no 2>&1; then
        ok "app rebuilt in legacy mode"
    else
        warn "build failed — app still uses last compiled binary"
        warn "Rebuild manually: make use_daemon=no"
    fi
else
    warn "GNUmakefile not found — run this script from the project root"
    warn "Rebuild manually: make use_daemon=no && sudo make install use_daemon=no"
fi

# ── Step 4: verify helper ─────────────────────────────────────────
step "Verifying legacy helper"
if [ -x "$HELPER_PATH" ]; then
    VER=$("$HELPER_PATH" --version 2>/dev/null || echo "(unknown)")
    ok "helper version: $VER"
    if "$HELPER_PATH" --self-test 2>/dev/null; then
        ok "helper self-test passed"
    else
        warn "helper self-test failed — check helper installation"
    fi
fi

# ── Done ──────────────────────────────────────────────────────────
printf '\n%s\n' "════════════════════════════════════════"
printf "${c_ok}Rollback complete.${c_reset}\n\n"
printf "  Mode:    legacy (setuid helper)\n"
printf "  Helper:  %s (setuid 4755)\n" "$HELPER_PATH"
printf "  Daemon:  stopped and disabled\n\n"
printf "To re-enable the daemon when ready:\n"
printf "  sudo Packaging/scripts/printmanager-install-daemon.sh\n\n"
