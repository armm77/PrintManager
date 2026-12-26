#!/bin/sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# Validate PrintManagerHelper argument hardening using dry-run only.
# This script intentionally sends invalid input and expects rejection.

set -u

HELPER_PATH="${PRINTMANAGER_HELPER_PATH:-/usr/libexec/PrintManager/PrintManagerHelper}"
FAILURES=0
TESTS=0

ok() { printf 'OK: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; FAILURES=`expr "$FAILURES" + 1`; }

run_expect_success() {
  desc="$1"; shift
  TESTS=`expr "$TESTS" + 1`
  if "$HELPER_PATH" "$@" >/tmp/pm-helper-test.out 2>/tmp/pm-helper-test.err; then
    ok "$desc"
  else
    fail "$desc"
    cat /tmp/pm-helper-test.err
  fi
}

run_expect_failure() {
  desc="$1"; shift
  TESTS=`expr "$TESTS" + 1`
  if "$HELPER_PATH" "$@" >/tmp/pm-helper-test.out 2>/tmp/pm-helper-test.err; then
    fail "$desc"
    cat /tmp/pm-helper-test.out
  else
    ok "$desc"
  fi
}

printf '== PrintManagerHelper validation tests ==\n'
printf 'Helper path: %s\n\n' "$HELPER_PATH"

if [ ! -x "$HELPER_PATH" ]; then
  printf 'FAIL: helper is not installed or is not executable: %s\n' "$HELPER_PATH"
  exit 1
fi

HELPER_VERSION_OUTPUT="`"$HELPER_PATH" --version 2>/dev/null || true`"
printf 'Installed helper version: %s
' "$HELPER_VERSION_OUTPUT"
case "$HELPER_VERSION_OUTPUT" in
  *'PrintManagerHelper 0.3'*)
    ok "helper hardening version is installed"
    ;;
  *)
    fail "helper hardening version 0.3 is not installed; run: make helper && sudo make install-helper"
    ;;
esac


TEST_PAGE="`mktemp /tmp/printmanager-test-page.validation.XXXXXX`"
trap 'rm -f "$TEST_PAGE" /tmp/pm-helper-test.out /tmp/pm-helper-test.err' EXIT HUP INT TERM
cat > "$TEST_PAGE" <<'PAGE'
PrintManager validation test page.
PAGE

run_expect_success "self-test" --self-test
run_expect_success "valid dry-run create-printer" --dry-run create-printer --name PM_VALID --uri socket://192.0.2.10:9100 --model everywhere
run_expect_success "valid dry-run print-test-page" --dry-run print-test-page --name PM_VALID --file "$TEST_PAGE"
run_expect_success "valid dry-run delete-job" --dry-run delete-job --job PM_VALID-1

run_expect_failure "reject unsupported action" --dry-run unsupported-action
run_expect_failure "reject unsupported option" --dry-run create-printer --name PM_VALID --uri socket://192.0.2.10:9100 --evil yes
run_expect_failure "reject duplicate option" --dry-run create-printer --name PM_VALID --name PM_OTHER --uri socket://192.0.2.10:9100
run_expect_failure "reject invalid printer name" --dry-run create-printer --name 'bad printer;rm' --uri socket://192.0.2.10:9100
run_expect_failure "reject unsafe URI prefix" --dry-run create-printer --name PM_VALID --uri file:///etc/passwd
run_expect_failure "reject invalid model characters" --dry-run create-printer --name PM_VALID --uri socket://192.0.2.10:9100 --model 'everywhere;bad'
run_expect_failure "reject control characters in location" --dry-run create-printer --name PM_VALID --uri socket://192.0.2.10:9100 --location "line1
line2"
run_expect_failure "reject arbitrary test page path" --dry-run print-test-page --name PM_VALID --file /etc/passwd
run_expect_failure "reject invalid job id" --dry-run delete-job --job 'PM_VALID-1;bad'

printf '\n== Result ==\n'
printf 'Tests: %s\n' "$TESTS"
if [ "$FAILURES" -eq 0 ]; then
  printf 'OK: helper validation tests passed\n'
  exit 0
fi

printf 'FAIL: %s helper validation test(s) failed\n' "$FAILURES"
exit 1
