#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# test-security-regression.sh
#
# Regression suite for PrintManager security module operations.
# Tests 8 printer operation scenarios using --dry-run mode so no actual
# CUPS changes are made.  Each test verifies that:
#   1. The helper accepts the correct arguments without error.
#   2. The expected action keyword appears in the dry-run output.
#   3. Argument order and required fields are validated.
#
# Usage:
#   Packaging/scripts/test-security-regression.sh
#   PRINTMANAGER_HELPER_PATH=/custom/path make test-security
#
# Exit codes:
#   0 — all tests passed
#   1 — one or more tests failed

set -u

HELPER="${PRINTMANAGER_HELPER_PATH:-/usr/libexec/PrintManager/PrintManagerHelper}"
PASS=0
FAIL=0
TOTAL=0
TMPOUT=$(mktemp /tmp/pm-regression-out.XXXXXX)
TMPERR=$(mktemp /tmp/pm-regression-err.XXXXXX)
TMPPAGE=$(mktemp /tmp/pm-regression-page.XXXXXX)

trap 'rm -f "$TMPOUT" "$TMPERR" "$TMPPAGE"' EXIT HUP INT TERM

printf '%s\n' "PS" > "$TMPPAGE"

c_ok=''
c_fail=''
c_reset=''
if [ -t 1 ]; then
    c_ok='\033[32m'; c_fail='\033[31m'; c_reset='\033[0m'
fi

ok()   { PASS=$((PASS+1));  TOTAL=$((TOTAL+1)); printf "${c_ok}  PASS${c_reset}: %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); printf "${c_fail}  FAIL${c_reset}: %s\n" "$1"; cat "$TMPERR" | sed 's/^/       /'; }

# ── run_test ──────────────────────────────────────────────────────
# run_test DESCRIPTION EXPECTED_KEYWORD [HELPER_ARGS...]
#   Runs the helper with --dry-run HELPER_ARGS.
#   Passes if exit code == 0 AND output contains EXPECTED_KEYWORD.
run_test() {
    desc="$1"; shift
    expected="$1"; shift
    if "$HELPER" --dry-run "$@" >"$TMPOUT" 2>"$TMPERR"; then
        if grep -qF "$expected" "$TMPOUT" 2>/dev/null; then
            ok "$desc"
        else
            fail "$desc (exit 0 but expected keyword '$expected' not found in output)"
            cat "$TMPOUT" | sed 's/^/       out: /'
        fi
    else
        fail "$desc (helper exited with non-zero status)"
    fi
}

# ── run_test_reject ───────────────────────────────────────────────
# run_test_reject DESCRIPTION REJECT_REASON [HELPER_ARGS...]
#   Passes if exit code != 0 (helper correctly rejects the input).
run_test_reject() {
    desc="$1"; shift
    shift  # reject_reason — for documentation only
    if "$HELPER" --dry-run "$@" >"$TMPOUT" 2>"$TMPERR"; then
        fail "$desc (expected rejection but helper succeeded)"
        cat "$TMPOUT" | sed 's/^/       out: /'
    else
        ok "$desc"
    fi
}

printf '\n=== PrintManager security regression tests ===\n'
printf '    Helper: %s\n\n' "$HELPER"

if [ ! -x "$HELPER" ]; then
    printf 'ERROR: helper not found or not executable: %s\n' "$HELPER"
    printf '       Run: make helper && sudo make install-helper\n'
    exit 1
fi

# ── Version check ─────────────────────────────────────────────────
HELPER_VER=$("$HELPER" --version 2>/dev/null || true)
printf '    Version: %s\n\n' "$HELPER_VER"
case "$HELPER_VER" in
    *'0.3'*) ok "helper version is 0.3" ;;
    *) fail "helper version should be 0.3 (got: $HELPER_VER)" ;;
esac

# ── Scenario 1: create-printer ────────────────────────────────────
printf '\n-- Scenario 1: create-printer --\n'
run_test \
    "create-printer with socket URI and model" \
    "create-printer" \
    create-printer \
    --name  "Regression_Test_Printer" \
    --uri   "socket://192.0.2.55:9100" \
    --model "drv:///sample.drv/laserjet.ppd" \
    --location "TestLab" \
    --description "Regression test printer"

run_test \
    "create-printer with IPP URI" \
    "create-printer" \
    create-printer \
    --name "Regression_IPP" \
    --uri  "ipp://192.0.2.55:631/ipp/print" \
    --model "drv:///sample.drv/generic.ppd"

run_test_reject \
    "create-printer rejects name > 127 chars" \
    "CUPS name limit" \
    create-printer \
    --name "$(python3 -c 'print("A"*128)')" \
    --uri "socket://192.0.2.55:9100"

# ── Scenario 2: modify-printer ────────────────────────────────────
printf '\n-- Scenario 2: modify-printer --\n'
run_test \
    "modify-printer updates URI and model" \
    "modify-printer" \
    modify-printer \
    --name  "Regression_Test_Printer" \
    --uri   "socket://192.0.2.55:9100" \
    --model "drv:///sample.drv/laserjet.ppd" \
    --location "TestLab-B" \
    --description "Updated description"

# ── Scenario 3: pause / resume printer ───────────────────────────
printf '\n-- Scenario 3: pause-printer / resume-printer --\n'
run_test \
    "pause-printer" \
    "pause-printer" \
    pause-printer \
    --name "Regression_Test_Printer"

run_test \
    "resume-printer" \
    "resume-printer" \
    resume-printer \
    --name "Regression_Test_Printer"

# ── Scenario 4: accept-jobs / reject-jobs ────────────────────────
printf '\n-- Scenario 4: accept-jobs / reject-jobs --\n'
run_test \
    "accept-jobs" \
    "accept-jobs" \
    accept-jobs \
    --name "Regression_Test_Printer"

run_test \
    "reject-jobs" \
    "reject-jobs" \
    reject-jobs \
    --name "Regression_Test_Printer"

# ── Scenario 5: set-shared ────────────────────────────────────────
printf '\n-- Scenario 5: set-shared --\n'
run_test \
    "set-shared true" \
    "set-shared" \
    set-shared \
    --name  "Regression_Test_Printer" \
    --value "true"

run_test \
    "set-shared false" \
    "set-shared" \
    set-shared \
    --name  "Regression_Test_Printer" \
    --value "false"

# ── Scenario 6: set-paper-size ────────────────────────────────────
printf '\n-- Scenario 6: set-paper-size --\n'
run_test \
    "set-paper-size A4" \
    "set-paper-size" \
    set-paper-size \
    --name  "Regression_Test_Printer" \
    --media "A4"

run_test \
    "set-paper-size Letter" \
    "set-paper-size" \
    set-paper-size \
    --name  "Regression_Test_Printer" \
    --media "Letter"

run_test_reject \
    "set-paper-size rejects empty media" \
    "media required" \
    set-paper-size \
    --name "Regression_Test_Printer"

# ── Scenario 7: set-default ───────────────────────────────────────
printf '\n-- Scenario 7: set-default --\n'
run_test \
    "set-default" \
    "set-default" \
    set-default \
    --name "Regression_Test_Printer"

# ── Scenario 8: delete-printer ───────────────────────────────────
printf '\n-- Scenario 8: delete-printer --\n'
run_test \
    "delete-printer" \
    "delete-printer" \
    delete-printer \
    --name "Regression_Test_Printer"

run_test_reject \
    "delete-printer rejects empty name" \
    "name required" \
    delete-printer \
    --name ""

# ── Argument injection hardening ──────────────────────────────────
printf '\n-- Argument injection hardening --\n'
run_test_reject \
    "rejects printer name with semicolon" \
    "injection" \
    create-printer \
    --name "bad;name" \
    --uri  "socket://192.0.2.55:9100"

run_test_reject \
    "rejects printer name with space" \
    "injection" \
    create-printer \
    --name "bad name" \
    --uri  "socket://192.0.2.55:9100"

run_test_reject \
    "rejects file:// URI" \
    "unsafe URI" \
    create-printer \
    --name "Regression_Test_Printer" \
    --uri  "file:///etc/passwd"

run_test_reject \
    "rejects unknown action" \
    "unknown" \
    exec-shell \
    --name "Regression_Test_Printer"

# ── Results ───────────────────────────────────────────────────────
printf '\n=== Results ===\n'
printf '  Total:  %d\n' "$TOTAL"
printf '  Passed: %d\n' "$PASS"
printf '  Failed: %d\n' "$FAIL"

if [ "$FAIL" -eq 0 ]; then
    printf "\n${c_ok}All %d regression tests passed.${c_reset}\n\n" "$TOTAL"
    exit 0
fi
printf "\n${c_fail}%d regression test(s) FAILED.${c_reset}\n\n" "$FAIL"
exit 1
