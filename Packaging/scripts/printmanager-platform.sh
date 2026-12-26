# shellcheck shell=sh
#
# Copyright (C) 2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# printmanager-platform.sh
#
# What depends on the system in the daemon scripts: paths, service manager,
# groups and stat(1). It is not run, but read by the others:
#   . "$(dirname "$0")/printmanager-platform.sh"
#
# The paths must be the same as in Helpers/printmanagerd/PMPlatform.h.

SERVICE_NAME="printmanagerd"
PROJECT_DIR=$(cd "$(dirname "$0")/../.." && pwd)

case "$(uname -s)" in
FreeBSD|DragonFly)
    PM_SYSTEM="freebsd"
    INSTALL_DIR="/usr/local/libexec/PrintManager"
    CUPS_DIR="/usr/local/etc/cups"
    RUNTIME_DIR="/var/run/printmanager"
    SERVICE_SOURCE="$PROJECT_DIR/Helpers/printmanagerd/printmanagerd.rc"
    SERVICE_PATH="/usr/local/etc/rc.d/printmanagerd"
    SERVICE_MODE=0755
    MAKE="gmake"
    LOG_HINT="grep printmanagerd /var/log/messages"
    ADD_USER_CMD="pw groupmod lpadmin -m"
    START_CMD="service printmanagerd start"
    ENABLE_CMD="sysrc printmanagerd_enable=YES"
    ;;
*)
    PM_SYSTEM="systemd"
    INSTALL_DIR="/usr/libexec/PrintManager"
    CUPS_DIR="/etc/cups"
    RUNTIME_DIR="/run/printmanager"
    SERVICE_SOURCE="$PROJECT_DIR/Helpers/printmanagerd/printmanagerd.service"
    SERVICE_PATH="/etc/systemd/system/printmanagerd.service"
    SERVICE_MODE=0644
    MAKE="make"
    LOG_HINT="journalctl -u printmanagerd -n 20"
    ADD_USER_CMD="usermod -aG lpadmin"
    START_CMD="systemctl start printmanagerd"
    ENABLE_CMD="systemctl enable printmanagerd"
    ;;
esac

DAEMON_PATH="$INSTALL_DIR/printmanagerd"
SOCKET_PATH="${PM_DAEMON_SOCKET:-$RUNTIME_DIR/cups.sock}"

# ── Service ───────────────────────────────────────────────────────

service_manager_available() {
    case "$PM_SYSTEM" in
    freebsd) [ -x /usr/sbin/service ] ;;
    *)       command -v systemctl >/dev/null 2>&1 ;;
    esac
}

service_reload_definitions() {
    [ "$PM_SYSTEM" = freebsd ] || systemctl daemon-reload
}

# service_do start|stop|enable|disable
service_do() {
    case "$PM_SYSTEM:$1" in
    freebsd:enable)  sysrc "${SERVICE_NAME}_enable=YES" >/dev/null ;;
    freebsd:disable) sysrc "${SERVICE_NAME}_enable=NO" >/dev/null ;;
    # "one…" works whether or not the service is enabled in rc.conf.
    freebsd:*)       service "$SERVICE_NAME" "one$1" >/dev/null ;;
    *)               systemctl "$1" "$SERVICE_NAME" ;;
    esac
}

service_is_active() {
    case "$PM_SYSTEM" in
    # Only root can read the pid file, so the others look for the process.
    freebsd) service "$SERVICE_NAME" onestatus >/dev/null 2>&1 ||
                 pgrep -f "^$DAEMON_PATH\$" >/dev/null 2>&1 ;;
    *)       systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null ;;
    esac
}

service_is_enabled() {
    case "$PM_SYSTEM" in
    freebsd) service "$SERVICE_NAME" enabled >/dev/null 2>&1 ;;
    *)       systemctl is-enabled --quiet "$SERVICE_NAME" 2>/dev/null ;;
    esac
}

# ── Files and groups ──────────────────────────────────────────────

file_mode() {
    if [ "$PM_SYSTEM" = freebsd ]; then stat -f '%Mp%Lp' "$1" | sed 's/^0//'
    else stat -c '%a' "$1"; fi
}

file_group() {
    if [ "$PM_SYSTEM" = freebsd ]; then stat -f '%Sg' "$1"
    else stat -c '%G' "$1"; fi
}

admin_group_exists() {
    getent group lpadmin >/dev/null 2>&1 || getent group _lpadmin >/dev/null 2>&1
}

create_admin_group() {
    if [ "$PM_SYSTEM" = freebsd ]; then pw groupadd lpadmin
    else groupadd --system lpadmin; fi
}

# ── Requests to the daemon ────────────────────────────────────────

request_tool_available() {
    command -v socat >/dev/null 2>&1 || command -v nc >/dev/null 2>&1
}

# send_request JSON — prints the one-line response.
# The daemon answers and closes the connection; the time limits only matter
# when it does not.
send_request() {
    if command -v socat >/dev/null 2>&1; then
        printf '%s\n' "$1" | socat -t5 -T15 - "UNIX-CONNECT:$SOCKET_PATH" 2>/dev/null
    else
        printf '%s\n' "$1" | nc -U -w 15 "$SOCKET_PATH" 2>/dev/null
    fi
}

# response_ok RESPONSE true|false — the "ok" field, however it is spaced.
response_ok() {
    printf '%s' "$1" | grep -qE "\"ok\"[[:space:]]*:[[:space:]]*$2"
}
