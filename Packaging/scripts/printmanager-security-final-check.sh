#!/usr/bin/env bash
set -u

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
HELPER="/usr/libexec/PrintManager/PrintManagerHelper"
FAILURES=0

run_step() {
  local title="$1"
  shift
  echo
  echo "== ${title} =="
  if "$@"; then
    echo "OK: ${title}"
  else
    local rc=$?
    echo "FAIL: ${title} returned ${rc}"
    FAILURES=$((FAILURES + 1))
  fi
}

require_file() {
  local path="$1"
  local description="$2"
  if [ -e "$path" ]; then
    echo "OK: ${description}: ${path}"
    return 0
  fi
  echo "FAIL: ${description} missing: ${path}"
  return 1
}

echo "== PrintManager final security readiness check =="
echo "Project root: ${ROOT_DIR}"
echo "Helper path: ${HELPER}"

if [ -x "$HELPER" ]; then
  echo "Installed helper version: $($HELPER --version 2>&1)"
else
  echo "FAIL: helper is not installed or not executable"
  FAILURES=$((FAILURES + 1))
fi

run_step "helper verification" "${ROOT_DIR}/Packaging/scripts/printmanager-helper-verify.sh"
run_step "security verification" "${ROOT_DIR}/Packaging/scripts/printmanager-security-verify.sh"
run_step "helper hardening validation" "${ROOT_DIR}/Packaging/scripts/printmanager-helper-validation-test.sh"
run_step "security mode report" "${ROOT_DIR}/Packaging/scripts/printmanager-security-mode-report.sh"

echo

echo "== Optional backend files =="
require_file "/etc/sudoers.d/printmanager-helper" "sudoers file" || true
require_file "/usr/libexec/PrintManager/PrintManagerHelper.pkexec" "pkexec wrapper" || true
require_file "/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy" "polkit policy" || true

echo
if [ "$FAILURES" -eq 0 ]; then
  echo "== Result =="
  echo "OK: PrintManager security layer is ready for controlled app testing."
  echo
  echo "Recommended app build profiles:"
  echo "  make build-helper-sudo"
  echo "  make build-helper-pkexec"
  exit 0
fi

echo "== Result =="
echo "FAIL: ${FAILURES} required security check(s) failed."
echo "Run these commands before retrying:"
echo "  make helper-clean"
echo "  make helper"
echo "  sudo make install-helper"
echo "  make validate-helper-hardening"
exit 1
