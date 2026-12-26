#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# printmanager-verify-daemon.sh
#
# Verifies that printmanagerd is correctly installed and operational.
# Runs as a normal user (no root required for most checks).
#
# Usage:
#   Packaging/scripts/printmanager-verify-daemon.sh
#
# Exit: 0 = all OK, 1 = one or more checks failed

set -u

. "$(dirname "$0")/printmanager-platform.sh"
PASS=0; FAIL=0

c_ok=''; c_fail=''; c_warn=''; c_reset=''
if [ -t 1 ]; then
    c_ok='\033[32m'; c_fail='\033[31m'
    c_warn='\033[33m'; c_reset='\033[0m'
fi

ok()   { PASS=$((PASS+1)); printf "  ${c_ok}OK${c_reset}    %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); printf "  ${c_fail}FAIL${c_reset}  %s — %s\n" "$1" "$2"; }
warn() { printf "  ${c_warn}WARN${c_reset}  %s\n" "$1"; }
hdr()  { printf '\n-- %s --\n' "$1"; }

printf '\n=== PrintManager daemon verification ===\n'

# ── Binary checks ─────────────────────────────────────────────────
hdr "Binaries"
[ -x "$DAEMON_PATH" ]      && ok  "daemon binary exists: $DAEMON_PATH" \
                            || fail "daemon binary" "not found at $DAEMON_PATH — run: sudo Packaging/scripts/printmanager-install-daemon.sh"

# ── Permissions — nothing may be setuid ───────────────────────────
hdr "Permissions (no setuid)"
if [ -x "$DAEMON_PATH" ]; then
    DPERMS=$(file_mode "$DAEMON_PATH")
    case "$DPERMS" in
        755)  ok "daemon is NOT setuid (mode $DPERMS)" ;;
        4755) fail "daemon setuid" "daemon is setuid 4755 — run: sudo chmod 0755 $DAEMON_PATH" ;;
        *)    warn "daemon mode is $DPERMS (expected 755)" ;;
    esac
fi
# Left by versions before the daemon; it is no longer used.
if [ -u "$INSTALL_DIR/PrintManagerHelper" ]; then
    fail "old helper" "it is setuid and unused — run: sudo rm $INSTALL_DIR/PrintManagerHelper"
fi

# ── Socket ────────────────────────────────────────────────────────
hdr "Socket"
if [ -S "$SOCKET_PATH" ]; then
    ok "socket exists: $SOCKET_PATH"
    SPERMS=$(file_mode "$SOCKET_PATH")
    SGROUP=$(file_group "$SOCKET_PATH")
    [ "$SPERMS" = "660" ] && ok "socket mode is 660" \
        || fail "socket mode" "expected 660, got $SPERMS"
    case "$SGROUP" in
        lpadmin|_lpadmin) ok "socket group is $SGROUP" ;;
        *) fail "socket group" "expected lpadmin, got $SGROUP" ;;
    esac
else
    fail "socket" "not found at $SOCKET_PATH — is printmanagerd running?"
fi

# ── Service ───────────────────────────────────────────────────────
hdr "Service"
if ! service_manager_available; then
    warn "no service manager found — skipping service checks"
elif [ ! -f "$SERVICE_PATH" ]; then
    fail "service" "not found at $SERVICE_PATH — run: sudo Packaging/scripts/printmanager-install-daemon.sh"
else
    if service_is_active; then
        ok "daemon is active"
    else
        fail "daemon active" "not running — run: sudo $START_CMD"
    fi

    if service_is_enabled; then
        ok "daemon is enabled at boot"
    else
        warn "daemon is not enabled at boot — run: sudo $ENABLE_CMD"
    fi
fi

# ── Ping via socket ───────────────────────────────────────────────
hdr "Connectivity"
if request_tool_available; then
    PING_RESP=$(send_request '{"version":"1.0","action":"ping"}')
    if response_ok "$PING_RESP" true; then
        ok "daemon responds to ping"
    elif [ -n "$PING_RESP" ]; then
        fail "ping response" "got: $PING_RESP"
    else
        fail "ping" "no response from daemon (is this user in lpadmin?)"
    fi
else
    warn "neither socat nor nc is installed — skipping connectivity test"
fi

# ── lpadmin group ─────────────────────────────────────────────────
hdr "lpadmin group"
CURRENT_USER=$(id -un)
# Put each group on its own line and match the whole token. This avoids
# the ERE "stray \ before _" warning (the old '\_lpadmin\b' escaped a '_'
# that needs no escaping) and the trap that 'lpadmin' as a word never
# matches inside '_lpadmin' since '_' is itself a word character.
if id -Gn "$CURRENT_USER" 2>/dev/null | tr ' ' '\n' | grep -qxE 'lpadmin|_lpadmin'; then
    ok "current user ($CURRENT_USER) is in lpadmin"
    # A session keeps the groups it had when it was opened.
    id -Gn | tr ' ' '\n' | grep -qxE 'lpadmin|_lpadmin' ||
        fail "this session" "opened before joining lpadmin — log out and back in"
else
    warn "current user ($CURRENT_USER) is NOT in lpadmin"
    warn "Add with: sudo $ADD_USER_CMD $CURRENT_USER  (then log out and back in)"
fi

# ── Results ───────────────────────────────────────────────────────
printf '\n=== Results ===\n'
printf '  Passed: %d\n' "$PASS"
printf '  Failed: %d\n' "$FAIL"

if [ "$FAIL" -eq 0 ]; then
    printf "\n${c_ok}All checks passed. printmanagerd is correctly installed.${c_reset}\n\n"
    exit 0
fi
printf "\n${c_fail}%d check(s) failed. Review the output above.${c_reset}\n\n" "$FAIL"
exit 1
