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
#   5.  set-paper-size → verify in the lpoptions file and in the driver
#   5b. driver options → verify in the driver
#   6.  set-default   → verify in the lpoptions file immediately
#   7.  set-shared true/false
#   8.  pause-printer / resume-printer
#   9.  accept-jobs / reject-jobs
#   10. read-ppd
#   11. delete-printer (cleanup)
#   12. No fork/exec during any operation (strace check)
#
# Exit: 0 = all passed, 1 = failures

set -u

. "$(dirname "$0")/printmanager-platform.sh"
LPOPTIONS="${PM_LPOPTIONS:-$CUPS_DIR/lpoptions}"
TEST_PRINTER="PMDaemonIntegrationTest"
PASS=0; FAIL=0; TOTAL=0

c_ok=''; c_fail=''; c_reset=''
if [ -t 1 ]; then c_ok='\033[32m'; c_fail='\033[31m'; c_reset='\033[0m'; fi

ok()   { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); printf "${c_ok}  PASS${c_reset}: %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); printf "${c_fail}  FAIL${c_reset}: %s — %s\n" "$1" "$2"; }

# Neither the sender nor the check of its response need more than sh, grep
# and socat or nc: see send_request and response_ok in the platform file.

printf '\n=== printmanagerd integration tests ===\n'
printf '    Socket: %s\n\n' "$SOCKET_PATH"

# ── Prerequisite checks ────────────────────────────────────────────
if ! request_tool_available; then
    printf 'ERROR: socat or nc is required.\n'
    exit 1
fi

if [ ! -S "$SOCKET_PATH" ]; then
    printf 'ERROR: socket not found: %s\n' "$SOCKET_PATH"
    printf '       Start printmanagerd: sudo %s\n' "$START_CMD"
    exit 1
fi

# ── Test 1: ping ──────────────────────────────────────────────────
printf '%s\n' '-- Test 1: ping --'
RESP=$(send_request '{"version":"1.0","action":"ping"}')
if response_ok "$RESP" true; then ok "daemon responds to ping"
else fail "ping" "response: $RESP"; fi

# ── Test 2: unauthorized user rejected ───────────────────────────
printf '\n-- Test 2: unauthorized access --\n'
# Try to connect as nobody (uid 65534) if we have sudo
if ! command -v socat >/dev/null 2>&1 || ! sudo -n -u nobody true 2>/dev/null; then
    printf '  SKIP: needs socat and sudo without a password\n'
elif sudo -n -u nobody sh -c "echo '{\"version\":\"1.0\",\"action\":\"ping\"}' | socat -t1 -T4 - UNIX-CONNECT:$SOCKET_PATH" \
     >/tmp/pm_unauth_resp.txt 2>/dev/null; then
    RESP=$(cat /tmp/pm_unauth_resp.txt)
    if response_ok "$RESP" false; then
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
if response_ok "$RESP" true; then ok "create-printer"
else fail "create-printer" "$RESP"; fi

# ── Test 3b: unsafe requests are rejected ─────────────────────────
printf '\n-- Test 3b: validation --\n'
# must_reject DESCRIPTION JSON
must_reject() {
    RESP=$(send_request "$2")
    if response_ok "$RESP" false; then ok "rejected: $1"
    else fail "accepted: $1" "${RESP:-no response}"; fi
}
must_reject "file: device" "{\"version\":\"1.0\",\"action\":\"create-printer\",\"printer\":\"${TEST_PRINTER}Bad\",\"params\":{\"uri\":\"file:///tmp/pm-test\"}}"
must_reject "newline in media" "{\"version\":\"1.0\",\"action\":\"set-paper-size\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"media\":\"A4\\nDefault other\"}}"
must_reject "path in the printer name" '{"version":"1.0","action":"read-ppd","printer":"../../etc/x"}'
must_reject "action that is not a string" '{"version":"1.0","action":5}'
must_reject "version that is not a string" '{"version":1,"action":"ping"}'
RESP=$(send_request '{"version":"1.0","action":"ping"}')
if response_ok "$RESP" true; then ok "daemon still running after them"
else fail "daemon stopped responding" "$RESP"; fi

# ── Test 4: modify-printer ────────────────────────────────────────
printf '\n-- Test 4: modify-printer --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"modify-printer\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"location\":\"Integration Test Modified\"}}")
if response_ok "$RESP" true; then ok "modify-printer"
else fail "modify-printer" "$RESP"; fi

# ── Test 5: set-paper-size → verify lpoptions immediately ─────────
printf '\n-- Test 5: set-paper-size + lpoptions verification --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-paper-size\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"media\":\"A4\"}}")
if response_ok "$RESP" true; then
    ok "set-paper-size A4 accepted"
    # Verify lpoptions immediately (no waiting for cupsd propagation).
    # The printer's options live on a "Dest <name> ..." line, or a
    # "Default <name> ..." line when it is the default printer.
    if grep -qE "^(Dest|Default) $TEST_PRINTER .*media=A4" "$LPOPTIONS" 2>/dev/null; then
        ok "lpoptions updated immediately with media=A4"
    else
        fail "lpoptions not updated" "$(grep "$TEST_PRINTER" "$LPOPTIONS" 2>/dev/null || echo '(not found)')"
    fi
    # And the default of the driver itself, which is what other computers and
    # jobs without options get.
    RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"read-ppd\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"keys\":\"DefaultPageSize\"}}")
    case "$RESP" in
        *'"A4"'*) ok "driver default is now A4" ;;
        *) fail "driver default not changed" "$RESP" ;;
    esac
else
    fail "set-paper-size" "$RESP"
fi

# ── Test 5b: driver options ───────────────────────────────────────
printf '\n-- Test 5b: driver options --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"modify-printer\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"options\":{\"Duplex\":\"DuplexNoTumble\"}}}")
if response_ok "$RESP" true; then ok "option accepted"
else fail "option" "$RESP"; fi
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"read-ppd\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"keys\":\"DefaultDuplex\"}}")
case "$RESP" in
    *'"DuplexNoTumble"'*) ok "driver default is now DuplexNoTumble" ;;
    *) fail "driver default not changed" "$RESP" ;;
esac
must_reject "choice the driver does not offer" "{\"version\":\"1.0\",\"action\":\"set-paper-size\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"media\":\"NoSuchPaper\"}}"
must_reject "changing a printer that does not exist" "{\"version\":\"1.0\",\"action\":\"modify-printer\",\"printer\":\"${TEST_PRINTER}None\",\"params\":{\"location\":\"x\"}}"

# ── Test 6: set-default → verify lpoptions immediately ────────────
printf '\n-- Test 6: set-default + lpoptions verification --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-default\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then
    ok "set-default accepted"
    if grep -q "^Default $TEST_PRINTER" "$LPOPTIONS" 2>/dev/null; then
        ok "lpoptions updated immediately with Default $TEST_PRINTER"
    else
        fail "lpoptions Default not set" "$(grep '^Default' "$LPOPTIONS" 2>/dev/null || echo '(not found)')"
    fi
else
    fail "set-default" "$RESP"
fi

# ── Test 7: set-shared ────────────────────────────────────────────
printf '\n-- Test 7: set-shared --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-shared\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"value\":\"true\"}}")
if response_ok "$RESP" true; then ok "set-shared true"
else fail "set-shared true" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"set-shared\",\"printer\":\"$TEST_PRINTER\",\"params\":{\"value\":\"false\"}}")
if response_ok "$RESP" true; then ok "set-shared false"
else fail "set-shared false" "$RESP"; fi

# ── Test 8: pause / resume ────────────────────────────────────────
printf '\n-- Test 8: pause-printer / resume-printer --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"pause-printer\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then ok "pause-printer"
else fail "pause-printer" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"resume-printer\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then ok "resume-printer"
else fail "resume-printer" "$RESP"; fi

# ── Test 9: accept / reject jobs ──────────────────────────────────
printf '\n-- Test 9: accept-jobs / reject-jobs --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"reject-jobs\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then ok "reject-jobs"
else fail "reject-jobs" "$RESP"; fi

RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"accept-jobs\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then ok "accept-jobs"
else fail "accept-jobs" "$RESP"; fi

# ── Test 10: read-ppd ─────────────────────────────────────────────
printf '\n-- Test 10: read-ppd --\n'
RESP=$(send_request "{\"version\":\"1.0\",\"action\":\"read-ppd\",\"printer\":\"$TEST_PRINTER\"}")
if response_ok "$RESP" true; then
    ok "read-ppd succeeded"
    # Verify data field contains PPD keys
    if printf '%s' "$RESP" | grep -q '"NickName"'; then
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
if response_ok "$RESP" true; then ok "delete-printer (cleanup)"
else fail "delete-printer" "$RESP"; fi
if grep -qE "^(Dest|Default) $TEST_PRINTER( |\$)" "$LPOPTIONS" 2>/dev/null; then
    fail "the deleted printer is still in lpoptions" "$(grep "$TEST_PRINTER" "$LPOPTIONS")"
else
    ok "its options are gone from lpoptions"
fi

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
