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
# Installs printmanagerd and its service (systemd, or rc on FreeBSD), creates
# the lpadmin group if it does not exist, starts the daemon and checks it.
#
# Usage (must run as root, after building Helpers/printmanagerd):
#   sudo Packaging/scripts/printmanager-install-daemon.sh
#
# To install another binary:
#   sudo DAEMON_SOURCE=/custom/path Packaging/scripts/printmanager-install-daemon.sh
#
# Exit: 0 = success, 1 = failure

set -eu
. "$(dirname "$0")/printmanager-platform.sh"

c_ok=''; c_fail=''; c_info=''; c_reset=''
if [ -t 1 ]; then
    c_ok='\033[32m'; c_fail='\033[31m'
    c_info='\033[34m'; c_reset='\033[0m'
fi

step()  { printf "\n${c_info}▶ %s${c_reset}\n" "$1"; }
ok()    { printf "  ${c_ok}✓${c_reset} %s\n" "$1"; }
fail()  { printf "  ${c_fail}✗ %s${c_reset}\n" "$1"; exit 1; }
warn()  { printf "  ⚠ %s\n" "$1"; }

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: this script must run as root." >&2
    echo "       sudo $0" >&2
    exit 1
fi

printf '\n=== PrintManager daemon installation ===\n'

step "Locating files"
DAEMON_SOURCE="${DAEMON_SOURCE:-$PROJECT_DIR/Helpers/printmanagerd/obj/printmanagerd}"
[ -x "$DAEMON_SOURCE" ] || fail "$DAEMON_SOURCE not found. Build it first: $MAKE"
ok "daemon binary: $DAEMON_SOURCE"
if [ -n "$(find "$PROJECT_DIR/Helpers/printmanagerd" -maxdepth 1 -name '*.[mh]' \
           -newer "$DAEMON_SOURCE" 2>/dev/null)" ]; then
    warn "it is older than its source code. To install the current one, stop"
    warn "with Ctrl-C, run $MAKE and start again"
    sleep 5
fi
[ -f "$SERVICE_SOURCE" ] || fail "$SERVICE_SOURCE not found"
ok "service file: $SERVICE_SOURCE"

step "Verifying lpadmin group"
if admin_group_exists; then
    ok "group lpadmin exists"
else
    create_admin_group || fail "could not create the group lpadmin"
    ok "group lpadmin created"
fi

step "Installing daemon binary"
# The old one may be running, and its file cannot be written then.
if service_manager_available; then
    service_do stop >/dev/null 2>&1 || true
fi
mkdir -p "$INSTALL_DIR"
install -m 0755 "$DAEMON_SOURCE" "$DAEMON_PATH"
chown 0:0 "$DAEMON_PATH"
PERMS=$(file_mode "$DAEMON_PATH")
[ "$PERMS" = "755" ] || fail "daemon permissions are $PERMS, expected 755"
ok "installed $DAEMON_PATH (mode 0755, no setuid)"

# Versions before the daemon used a setuid helper, now unused.
if [ -f "$INSTALL_DIR/PrintManagerHelper" ]; then
    chmod 0755 "$INSTALL_DIR/PrintManagerHelper"
    ok "setuid removed from the old $INSTALL_DIR/PrintManagerHelper"
fi

step "Installing the service"
if ! service_manager_available; then
    warn "no service manager found — start it by hand: $DAEMON_PATH"
    exit 0
fi
install -m "$SERVICE_MODE" "$SERVICE_SOURCE" "$SERVICE_PATH"
ok "installed $SERVICE_PATH"
service_reload_definitions
service_do enable 2>/dev/null && ok "daemon enabled at boot" \
    || warn "could not enable the daemon at boot"
service_do start || fail "daemon failed to start. Check: $LOG_HINT"
sleep 1
service_is_active || fail "daemon failed to start. Check: $LOG_HINT"
ok "daemon started"

step "Verifying socket"
WAIT=0
while [ $WAIT -lt 5 ] && [ ! -S "$SOCKET_PATH" ]; do
    sleep 1; WAIT=$((WAIT+1))
done
[ -S "$SOCKET_PATH" ] || fail "socket not created at $SOCKET_PATH. Check: $LOG_HINT"
ok "socket exists: $SOCKET_PATH"
SOCK_PERMS=$(file_mode "$SOCKET_PATH")
SOCK_GROUP=$(file_group "$SOCKET_PATH")
[ "$SOCK_PERMS" = "660" ] && ok "socket permissions: 660" \
    || warn "socket permissions are $SOCK_PERMS, expected 660"
case "$SOCK_GROUP" in
    lpadmin|_lpadmin) ok "socket group: $SOCK_GROUP" ;;
    *) warn "socket group is $SOCK_GROUP, expected lpadmin" ;;
esac

if request_tool_available; then
    PING_RESP=$(send_request '{"version":"1.0","action":"ping"}' || true)
    response_ok "$PING_RESP" true || fail "daemon ping failed: $PING_RESP"
    ok "daemon responds to ping"
else
    warn "neither socat nor nc is installed — skipping ping test"
fi

# systemd starts CUPS with the daemon; rc only orders them.
if [ "$PM_SYSTEM" = freebsd ] && ! service cupsd onestatus >/dev/null 2>&1; then
    warn "CUPS is not running, and nothing can be printed without it:"
    warn "  sudo sysrc cupsd_enable=YES && sudo service cupsd start"
fi

printf '\n%s\n' "════════════════════════════════════════"
printf "${c_ok}Installation complete.${c_reset}\n\n"
printf "  Daemon:  %s\n" "$DAEMON_PATH"
printf "  Socket:  %s\n" "$SOCKET_PATH"
printf "  Service: %s\n" "$SERVICE_PATH"
printf "  Logs:    %s\n\n" "$LOG_HINT"
printf "To let a user administer printers (then log out and back in):\n"
printf "  sudo %s USER\n\n" "$ADD_USER_CMD"
printf "To check the installation as that user:\n"
printf "  Packaging/scripts/printmanager-verify-daemon.sh\n\n"
