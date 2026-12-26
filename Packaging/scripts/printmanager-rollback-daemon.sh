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
# Stops printmanagerd and leaves it out of the next boot: the emergency stop.
# While it is stopped the app can list printers and jobs, but not administer
# them. The setuid helper that used to replace it no longer exists.
#
# Usage (must run as root):
#   sudo Packaging/scripts/printmanager-rollback-daemon.sh            stop it
#   sudo Packaging/scripts/printmanager-rollback-daemon.sh --remove   and delete it

set -eu
. "$(dirname "$0")/printmanager-platform.sh"

ok()   { printf "  ✓ %s\n" "$1"; }
warn() { printf "  ⚠ %s\n" "$1"; }

case "${1:-}" in
    ''|--remove) ;;
    *) echo "Usage: $0 [--remove]" >&2; exit 1 ;;
esac

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: this script must run as root." >&2
    exit 1
fi

if service_manager_available && [ -f "$SERVICE_PATH" ]; then
    service_do stop 2>/dev/null && ok "daemon stopped" || warn "daemon was not running"
    service_do disable 2>/dev/null && ok "daemon disabled at boot" \
        || warn "daemon was not enabled"
else
    warn "service not installed — stop the daemon by hand if it is running"
fi
rm -f "$SOCKET_PATH"

if [ "${1:-}" = "--remove" ]; then
    rm -f "$SERVICE_PATH" "$DAEMON_PATH"
    service_reload_definitions
    ok "removed $SERVICE_PATH and $DAEMON_PATH"
    echo "  The lpadmin group is kept, as CUPS may use it."
fi

printf '\nTo use it again:\n  sudo Packaging/scripts/printmanager-install-daemon.sh\n'
