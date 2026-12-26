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

INSTALL_DIR="${PRINTMANAGER_HELPER_DIR:-/usr/libexec/PrintManager}"
DAEMON_PATH="$INSTALL_DIR/printmanagerd"
HELPER_PATH="$INSTALL_DIR/PrintManagerHelper"
SOCKET_PATH="${PM_DAEMON_SOCKET:-/run/printmanager/cups.sock}"
SERVICE_NAME="printmanagerd"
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
                            || fail "daemon binary" "not found at $DAEMON_PATH — run: sudo make -C Helpers/printmanagerd install"
[ -x "$HELPER_PATH" ]      && ok  "helper binary exists: $HELPER_PATH" \
                            || fail "helper binary" "not found at $HELPER_PATH"

# ── Permissions — daemon must NOT be setuid ───────────────────────
hdr "Permissions (setuid removed)"
if [ -x "$DAEMON_PATH" ]; then
    DPERMS=$(stat -c '%a' "$DAEMON_PATH" 2>/dev/null || stat -f '%Lp' "$DAEMON_PATH" 2>/dev/null)
    case "$DPERMS" in
        755|0755) ok "daemon is NOT setuid (mode $DPERMS)" ;;
        4755)     fail "daemon setuid" "daemon is still setuid 4755 — run: sudo chmod 0755 $DAEMON_PATH" ;;
        *)        warn "daemon mode is $DPERMS (expected 755)" ;;
    esac
fi

if [ -x "$HELPER_PATH" ]; then
    HPERMS=$(stat -c '%a' "$HELPER_PATH" 2>/dev/null || stat -f '%Lp' "$HELPER_PATH" 2>/dev/null)
    case "$HPERMS" in
        755|0755) ok "helper is NOT setuid (mode $HPERMS)" ;;
        4755)     fail "helper setuid" "helper is still setuid 4755 — run: sudo chmod 0755 $HELPER_PATH" ;;
        *)        warn "helper mode is $HPERMS (expected 755)" ;;
    esac
fi

# ── Socket ────────────────────────────────────────────────────────
hdr "Socket"
if [ -S "$SOCKET_PATH" ]; then
    ok "socket exists: $SOCKET_PATH"
    SPERMS=$(stat -c '%a' "$SOCKET_PATH" 2>/dev/null || stat -f '%Lp' "$SOCKET_PATH" 2>/dev/null)
    SGROUP=$(stat -c '%G' "$SOCKET_PATH" 2>/dev/null || stat -f '%Sg' "$SOCKET_PATH" 2>/dev/null)
    [ "$SPERMS" = "660" ] && ok "socket mode is 660" \
        || fail "socket mode" "expected 660, got $SPERMS"
    case "$SGROUP" in
        lpadmin|_lpadmin) ok "socket group is $SGROUP" ;;
        *) fail "socket group" "expected lpadmin, got $SGROUP" ;;
    esac
else
    fail "socket" "not found at $SOCKET_PATH — is printmanagerd running?"
fi

# ── systemd service ───────────────────────────────────────────────
hdr "Systemd service"
if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
        ok "daemon is active (systemctl)"
    else
        fail "daemon active" "not running — run: sudo systemctl start $SERVICE_NAME"
    fi

    if systemctl is-enabled --quiet "$SERVICE_NAME" 2>/dev/null; then
        ok "daemon is enabled at boot"
    else
        warn "daemon is not enabled at boot — run: sudo systemctl enable $SERVICE_NAME"
    fi
else
    warn "systemd not available — skipping service checks"
fi

# ── Ping via socket ───────────────────────────────────────────────
hdr "Connectivity"
if command -v socat >/dev/null 2>&1; then
    PING_RESP=$(echo '{"version":"1.0","action":"ping"}' | \
                socat -t 3 - "UNIX-CONNECT:$SOCKET_PATH" 2>/dev/null || echo '')
    if [ -n "$PING_RESP" ]; then
        if echo "$PING_RESP" | python3 -c \
            "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get('ok') else 1)" \
            2>/dev/null; then
            ok "daemon responds to ping"
        else
            fail "ping response" "got: $PING_RESP"
        fi
    else
        fail "ping" "no response from daemon"
    fi
else
    warn "socat not installed — skipping connectivity test"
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
else
    warn "current user ($CURRENT_USER) is NOT in lpadmin"
    warn "Add with: sudo usermod -aG lpadmin $CURRENT_USER  (then log out and back in)"
fi

# ── Version check ─────────────────────────────────────────────────
hdr "Versions"
if [ -x "$DAEMON_PATH" ]; then
    DVER=$("$DAEMON_PATH" --version 2>/dev/null || echo "(version flag not supported)")
    ok "printmanagerd: $DVER"
fi
if [ -x "$HELPER_PATH" ]; then
    HVER=$("$HELPER_PATH" --version 2>/dev/null || echo "(unknown)")
    case "$HVER" in
        *0.3*) ok "PrintManagerHelper: $HVER" ;;
        *)     fail "helper version" "expected 0.3, got: $HVER — rebuild and reinstall" ;;
    esac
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
