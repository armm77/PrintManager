#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# printmanager-install-daemon.sh
#
# Full installation script for the printmanagerd migration.
# Installs the daemon, configures systemd, and verifies the setup.
#
# Usage (must run as root):
#   sudo Packaging/scripts/printmanager-install-daemon.sh
#
# To override binary paths:
#   DAEMON_SOURCE=/custom/path sudo Packaging/scripts/printmanager-install-daemon.sh
#
# Exit: 0 = success, 1 = failure

set -eu

DAEMON_NAME="printmanagerd"
HELPER_NAME="PrintManagerHelper"
INSTALL_DIR="/usr/libexec/PrintManager"
SERVICE_DIR="/etc/systemd/system"
RUNTIME_DIR="/run/printmanager"
SOCKET_PATH="$RUNTIME_DIR/cups.sock"

# Colours
c_ok=''; c_fail=''; c_info=''; c_reset=''
if [ -t 1 ]; then
    c_ok='\033[32m'; c_fail='\033[31m'
    c_info='\033[34m'; c_reset='\033[0m'
fi

step()  { printf "\n${c_info}▶ %s${c_reset}\n" "$1"; }
ok()    { printf "  ${c_ok}✓${c_reset} %s\n" "$1"; }
fail()  { printf "  ${c_fail}✗ %s${c_reset}\n" "$1"; exit 1; }
warn()  { printf "  ⚠ %s\n" "$1"; }

# ── Root check ────────────────────────────────────────────────────
if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: this script must run as root." >&2
    echo "       sudo $0" >&2
    exit 1
fi

printf '\n=== PrintManager daemon installation ===\n'

# ── Step 1: find binaries ─────────────────────────────────────────
step "Locating binaries"

# Daemon binary
DAEMON_SOURCE="${DAEMON_SOURCE:-}"
if [ -z "$DAEMON_SOURCE" ]; then
    for candidate in \
        "./Helpers/printmanagerd/obj/printmanagerd" \
        "./Helpers/printmanagerd/obj/printmanagerd.obj/printmanagerd" \
        "./obj/printmanagerd"
    do
        if [ -x "$candidate" ]; then DAEMON_SOURCE="$candidate"; break; fi
    done
fi
[ -x "${DAEMON_SOURCE:-}" ] || fail "printmanagerd binary not found. Build first: cd Helpers/printmanagerd && make"
ok "daemon binary: $DAEMON_SOURCE"

# Helper binary (optional — update if already installed)
HELPER_SOURCE="${HELPER_SOURCE:-}"
if [ -z "$HELPER_SOURCE" ]; then
    for candidate in \
        "./Helpers/PrintManagerHelper/obj/PrintManagerHelper" \
        "./Helpers/PrintManagerHelper/obj/PrintManagerHelper.obj/PrintManagerHelper"
    do
        if [ -x "$candidate" ]; then HELPER_SOURCE="$candidate"; break; fi
    done
fi
if [ -x "${HELPER_SOURCE:-}" ]; then
    ok "helper binary: $HELPER_SOURCE"
else
    warn "PrintManagerHelper binary not found — skipping helper update"
    HELPER_SOURCE=""
fi

# Service file
SERVICE_SOURCE=""
for candidate in \
    "./Helpers/printmanagerd/printmanagerd.service" \
    "./Packaging/printmanagerd.service"
do
    if [ -f "$candidate" ]; then SERVICE_SOURCE="$candidate"; break; fi
done
[ -n "$SERVICE_SOURCE" ] || fail "printmanagerd.service not found"
ok "service file: $SERVICE_SOURCE"

# ── Step 2: install daemon ────────────────────────────────────────
step "Installing daemon binary"
mkdir -p "$INSTALL_DIR"
install -m 0755 "$DAEMON_SOURCE" "$INSTALL_DIR/$DAEMON_NAME"
chown root:root "$INSTALL_DIR/$DAEMON_NAME"
# Explicitly ensure no setuid bit
chmod 0755 "$INSTALL_DIR/$DAEMON_NAME"
PERMS=$(stat -c '%a' "$INSTALL_DIR/$DAEMON_NAME")
[ "$PERMS" = "755" ] || fail "daemon permissions are $PERMS, expected 755"
ok "installed $INSTALL_DIR/$DAEMON_NAME (mode 0755, no setuid)"

# ── Step 3: update helper (remove setuid) ────────────────────────
step "Updating PrintManagerHelper (removing setuid)"
if [ -n "$HELPER_SOURCE" ]; then
    install -m 0755 "$HELPER_SOURCE" "$INSTALL_DIR/$HELPER_NAME"
    chown root:root "$INSTALL_DIR/$HELPER_NAME"
    chmod 0755 "$INSTALL_DIR/$HELPER_NAME"
    HPERMS=$(stat -c '%a' "$INSTALL_DIR/$HELPER_NAME")
    [ "$HPERMS" = "755" ] || fail "helper permissions are $HPERMS, expected 755"
    ok "updated $INSTALL_DIR/$HELPER_NAME (mode 0755, setuid removed)"
elif [ -f "$INSTALL_DIR/$HELPER_NAME" ]; then
    # Remove setuid from existing installation
    chmod 0755 "$INSTALL_DIR/$HELPER_NAME"
    ok "setuid removed from existing $INSTALL_DIR/$HELPER_NAME"
else
    warn "helper not installed — setuid removal skipped"
fi

# ── Step 4: ensure lpadmin group exists ──────────────────────────
step "Verifying lpadmin group"
if getent group lpadmin >/dev/null 2>&1; then
    ok "group lpadmin exists"
elif getent group _lpadmin >/dev/null 2>&1; then
    ok "group _lpadmin exists (macOS/BSD variant)"
else
    warn "group lpadmin not found — creating it"
    groupadd --system lpadmin 2>/dev/null || warn "could not create lpadmin group"
fi

# ── Step 5: install systemd unit ─────────────────────────────────
step "Installing systemd unit"
if ! command -v systemctl >/dev/null 2>&1; then
    warn "systemd not available — skipping unit installation"
    warn "Start printmanagerd manually: $INSTALL_DIR/$DAEMON_NAME"
else
    install -m 0644 "$SERVICE_SOURCE" "$SERVICE_DIR/$DAEMON_NAME.service"
    ok "installed $SERVICE_DIR/$DAEMON_NAME.service"

    systemctl daemon-reload
    ok "systemd reloaded"

    systemctl enable "$DAEMON_NAME" 2>/dev/null && ok "daemon enabled at boot" \
        || warn "could not enable daemon at boot"

    # Stop old instance if running
    systemctl stop "$DAEMON_NAME" 2>/dev/null || true

    systemctl start "$DAEMON_NAME"
    sleep 1

    if systemctl is-active --quiet "$DAEMON_NAME"; then
        ok "daemon started successfully"
    else
        fail "daemon failed to start. Check: journalctl -u $DAEMON_NAME -n 20"
    fi
fi

# ── Step 6: verify socket ─────────────────────────────────────────
step "Verifying socket"
WAIT=0
while [ $WAIT -lt 5 ]; do
    if [ -S "$SOCKET_PATH" ]; then break; fi
    sleep 1; WAIT=$((WAIT+1))
done

if [ -S "$SOCKET_PATH" ]; then
    SOCK_PERMS=$(stat -c '%a' "$SOCKET_PATH")
    SOCK_GROUP=$(stat -c '%G' "$SOCKET_PATH")
    ok "socket exists: $SOCKET_PATH"
    ok "socket permissions: $SOCK_PERMS (expected 660)"
    ok "socket group: $SOCK_GROUP (expected lpadmin)"
    [ "$SOCK_PERMS" = "660" ] || warn "socket permissions are $SOCK_PERMS, expected 660"
else
    fail "socket not created at $SOCKET_PATH after 5 seconds"
fi

# ── Step 7: ping test ─────────────────────────────────────────────
step "Ping test"
if command -v socat >/dev/null 2>&1; then
    PING_RESP=$(echo '{"version":"1.0","action":"ping"}' | \
                socat - "UNIX-CONNECT:$SOCKET_PATH" 2>/dev/null || echo '{}')
    if echo "$PING_RESP" | python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get('ok') else 1)" 2>/dev/null; then
        ok "daemon responds to ping"
    else
        fail "daemon ping failed: $PING_RESP"
    fi
else
    warn "socat not installed — skipping ping test"
    warn "Test manually: echo '{\"version\":\"1.0\",\"action\":\"ping\"}' | socat - UNIX-CONNECT:$SOCKET_PATH"
fi

# ── Done ──────────────────────────────────────────────────────────
printf '\n%s\n' "════════════════════════════════════════"
printf "${c_ok}Installation complete.${c_reset}\n\n"
printf "  Daemon:  %s\n" "$INSTALL_DIR/$DAEMON_NAME"
printf "  Socket:  %s\n" "$SOCKET_PATH"
printf "  Service: systemctl status %s\n" "$DAEMON_NAME"
printf "  Logs:    journalctl -u %s -f\n\n" "$DAEMON_NAME"
printf "To rollback to legacy mode:\n"
printf "  make use_daemon=no && sudo make install\n"
printf "  sudo chmod 4755 %s/%s\n\n" "$INSTALL_DIR" "$HELPER_NAME"
