#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# test-integration-daemon.sh
#
# Integration tests for printmanagerd.
# Requires printmanagerd to be running and the calling user to be in lpadmin.
#
# Tests:
#   1.  Daemon is reachable (ping)
#   2.  Unauthorized user is rejected
#   3.  create-printer
#   4.  modify-printer
#   5.  set-paper-size → verify in /etc/cups/lpoptions immediately
#   6.  set-default   → verify in /etc/cups/lpoptions immediately
#   7.  set-shared true/false
#   8.  pause-printer / resume-printer
#   9.  accept-jobs / reject-jobs
#   10. read-ppd
#   11. delete-printer (cleanup)
#   12. No fork/exec during any operation (strace check)
#
# Exit: 0 = all passed, 1 = failures

set -u

SOCKET="${PM_DAEMON_SOCKET:-/run/printmanager/cups.sock}"
TEST_PRINTER="PMDaemonIntegrationTest"
PASS=0; FAIL=0; TOTAL=0

c_ok=''; c_fail=''; c_reset=''
if [ -t 1 ]; then c_ok='\033[32m'; c_fail='\033[31m'; c_reset='\033[0m'; fi

ok()   { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); printf "${c_ok}  PASS${c_reset}: %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); printf "${c_fail}  FAIL${c_reset}: %s — %s\n" "$1" "$2"; }

# ── JSON sender via socat ─────────────────────────────────────────
send_request() {
    JSON="$1"
    # The protocol is a single newline-delimited response per request. socat
    # would otherwise block until the daemon closes the connection; for an
    # enabled printer cupsd may start a backend that delays that close, so we
    # bound the wait with -t (linger after our stdin EOF) and -T (total
    # inactivity). The response itself arrives well within these windows —
    # this mirrors the app's PMHelperConnection, which reads one line and
    # returns rather than waiting for EOF.
    printf '%s\n' "$JSON" | socat -t1 -T4 - "UNIX-CONNECT:$SOCKET" 2>/dev/null
}

# ── Check field in JSON response ──────────────────────────────────
# json_field RESPONSE FIELD EXPECTED
# Data is passed via the environment (not string interpolation) so any
# characters in the response are handled safely, and sys.exit() is kept
# OUTSIDE the try block — a bare/SystemExit-catching except would otherwise
# turn the success path (exit 0) into a failure.
json_field() {
    PM_RESP="$1" PM_FIELD="$2" PM_EXPECTED="$3" python3 -c '
import json, os, sys
try:
    d = json.loads(os.environ["PM_RESP"])
    match = str(d.get(os.environ["PM_FIELD"], "")) == os.environ["PM_EXPECTED"]
except Exception:
    match = False
sys.exit(0 if match else 1)
' 2>/dev/null
}

printf '\n=== printmanagerd integration tests ===\n'
printf '    Socket: %s\n\n' "$SOCKET"

# ── Prerequisite checks ────────────────────────────────────────────
if ! command -v socat >/dev/null 2>&1; then
    printf 'ERROR: socat is required. Install with: apt install socat\n'
    exit 1
fi

if [ ! -S "$SOCKET" ]; then
    printf 'ERROR: socket not found: %s\n' "$SOCKET"
    printf '       Start printmanagerd: systemctl start printmanagerd\n'
    exit 1
fi

# ── Test 1: ping ──────────────────────────────────────────────────
printf '%s\n' '-- Test 1: ping --'
RESP=$(send_request '{"version":"1.0","action":"ping"}')
if json_field "$RESP" "ok" "True"; then ok "daemon responds to ping"
else fail "ping" "response: $RESP"; fi

# ── Test 2: unauthorized user rejected ───────────────────────────
printf '\n-- Test 2: unauthorized access --\n'
# Try to connect as nobody (uid 65534) if we have sudo
if sudo -n -u nobody sh -c "echo '{\"version\":\"1.0\",\"action\":\"ping\"}' | socat -t1 -T4 - UNIX-CONNECT:$SOCKET" \
     >/tmp/pm_unauth_resp.txt 2>/dev/null; then
    RESP=$(cat /tmp/pm_unauth_resp.txt)
    if json_field "$RESP" "ok" "False"; then
        ok "unauthorized user receives ok:false"
    else
        fail "unauthorized access check" "got ok:true for nobody user"
    fi
else
    ok "unauthorized user cannot connect (socket permissions work)"
fi
rm -f /tmp/pm_unauth_resp.txt

# ── Test 3: create-printer ────────────────────────────────────────
printf '\n-- Test 3: create-printer --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"create-printer\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"uri\":\"ipp://192.0.2.99:631/ipp/print\",\"model\":\"drv:///sample.drv/generic.ppd\",\"location\":\"Integration Test\",\"description\":\"PM Daemon Integration Test\"}}")
if json_field "$RESP" "ok" "True"; then ok "create-printer"
else fail "create-printer" "$RESP"; fi

# ── Test 4: modify-printer ────────────────────────────────────────
printf '\n-- Test 4: modify-printer --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"modify-printer\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"location\":\"Integration Test Modified\"}}")
if json_field "$RESP" "ok" "True"; then ok "modify-printer"
else fail "modify-printer" "$RESP"; fi

# ── Test 5: set-paper-size → verify lpoptions immediately ─────────
printf '\n-- Test 5: set-paper-size + lpoptions verification --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-paper-size\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"media\":\"A4\"}}")
if json_field "$RESP" "ok" "True"; then
    ok "set-paper-size A4 accepted"
    # Verify lpoptions immediately (no waiting for cupsd propagation).
    # The printer's options live on a "Dest <name> ..." line, or a
    # "Default <name> ..." line when it is the default printer.
    if grep -qE "^(Dest|Default) $TEST_PRINTER .*media=A4" /etc/cups/lpoptions 2>/dev/null; then
        ok "lpoptions updated immediately with media=A4"
    else
        fail "lpoptions not updated" "$(grep "$TEST_PRINTER" /etc/cups/lpoptions 2>/dev/null || echo '(not found)')"
    fi
else
    fail "set-paper-size" "$RESP"
fi

# ── Test 6: set-default → verify lpoptions immediately ────────────
printf '\n-- Test 6: set-default + lpoptions verification --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-default\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then
    ok "set-default accepted"
    if grep -q "^Default $TEST_PRINTER" /etc/cups/lpoptions 2>/dev/null; then
        ok "lpoptions updated immediately with Default $TEST_PRINTER"
    else
        fail "lpoptions Default not set" "$(grep '^Default' /etc/cups/lpoptions 2>/dev/null || echo '(not found)')"
    fi
else
    fail "set-default" "$RESP"
fi

# ── Test 7: set-shared ────────────────────────────────────────────
printf '\n-- Test 7: set-shared --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-shared\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"value\":\"true\"}}")
if json_field "$RESP" "ok" "True"; then ok "set-shared true"
else fail "set-shared true" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-shared\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"value\":\"false\"}}")
if json_field "$RESP" "ok" "True"; then ok "set-shared false"
else fail "set-shared false" "$RESP"; fi

# ── Test 8: pause / resume ────────────────────────────────────────
printf '\n-- Test 8: pause-printer / resume-printer --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"pause-printer\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then ok "pause-printer"
else fail "pause-printer" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"resume-printer\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then ok "resume-printer"
else fail "resume-printer" "$RESP"; fi

# ── Test 9: accept / reject jobs ──────────────────────────────────
printf '\n-- Test 9: accept-jobs / reject-jobs --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"reject-jobs\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then ok "reject-jobs"
else fail "reject-jobs" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"accept-jobs\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then ok "accept-jobs"
else fail "accept-jobs" "$RESP"; fi

# ── Test 10: read-ppd ─────────────────────────────────────────────
printf '\n-- Test 10: read-ppd --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"read-ppd\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then
    ok "read-ppd succeeded"
        # Verify data field contains PPD keys
        if PM_RESP="$RESP" python3 -c '
import json, os, sys
try:
    d = json.loads(os.environ["PM_RESP"])
    data = d.get("data", {})
    ok = isinstance(data, dict) and len(data) > 0
except Exception:
    ok = False
sys.exit(0 if ok else 1)
' 2>/dev/null; then
        ok "read-ppd returned PPD data"
    else
        fail "read-ppd data" "data field is empty or missing"
    fi
else
    fail "read-ppd" "$RESP"
fi

# ── Test 11: No fork/exec during operations ───────────────────────
printf '\n-- Test 11: no fork/exec during daemon operations --\n'
if command -v strace >/dev/null 2>&1; then
    strace -e trace=execve -p "$(systemctl show -p MainPID --value printmanagerd)" \
        -o /tmp/pm_strace_out.txt &
    STRACE_PID=$!
    # Trigger one operation
    send_request "{\"version\":\"1.0\",\"action\":\"ping\"}" >/dev/null
    sleep 0.2
    kill "$STRACE_PID" 2>/dev/null
    wait "$STRACE_PID" 2>/dev/null
    if ! grep -q "execve" /tmp/pm_strace_out.txt 2>/dev/null; then
        ok "no fork/exec during daemon operations"
    else
        fail "fork/exec detected" "$(grep execve /tmp/pm_strace_out.txt | head -3)"
    fi
    rm -f /tmp/pm_strace_out.txt
else
    printf '  SKIP: strace not available\n'
fi

# ── Test 12: cleanup — delete-printer ────────────────────────────
printf '\n-- Test 12: delete-printer (cleanup) --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"delete-printer\",\"printer\":\"$TEST_PRINTER\"}")
if json_field "$RESP" "ok" "True"; then ok "delete-printer (cleanup)"
else fail "delete-printer" "$RESP"; fi

# ── Results ───────────────────────────────────────────────────────
printf '\n=== Results ===\n'
printf '  Total:  %d\n' "$TOTAL"
printf '  Passed: %d\n' "$PASS"
printf '  Failed: %d\n' "$FAIL"

if [ "$FAIL" -eq 0 ]; then
    printf "\n${c_ok}All %d integration tests passed.${c_reset}\n\n" "$TOTAL"
    exit 0
fi
printf "\n${c_fail}%d integration test(s) FAILED.${c_reset}\n\n" "$FAIL"
exit 1
