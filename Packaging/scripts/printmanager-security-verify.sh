#!/usr/bin/env bash
set -u

HELPER_PATH="${PRINTMANAGER_HELPER_PATH:-/usr/libexec/PrintManager/PrintManagerHelper}"
PKEXEC_WRAPPER="${PRINTMANAGER_PKEXEC_WRAPPER:-/usr/libexec/PrintManager/PrintManagerHelper.pkexec}"
SUDOERS_FILE="${PRINTMANAGER_SUDOERS_FILE:-/etc/sudoers.d/printmanager-helper}"
POLKIT_FILE="${PRINTMANAGER_POLKIT_FILE:-/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy}"

status=0

ok() { printf 'OK: %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; status=1; }
section() { printf '\n== %s ==\n' "$*"; }

section "PrintManager security verification"
printf 'Helper path: %s\n' "$HELPER_PATH"
printf 'pkexec wrapper: %s\n' "$PKEXEC_WRAPPER"
printf 'sudoers file: %s\n' "$SUDOERS_FILE"
printf 'polkit file: %s\n' "$POLKIT_FILE"

section "Helper binary"
if [ -x "$HELPER_PATH" ]; then
    ok "helper is installed and executable"
    "$HELPER_PATH" --version || fail "helper --version failed"
    "$HELPER_PATH" --self-test || fail "helper --self-test failed"
else
    fail "helper is missing or not executable: $HELPER_PATH"
fi

section "Helper dry-run"
if [ -x "$HELPER_PATH" ]; then
    TEST_PAGE="$(mktemp /tmp/printmanager-test-page.XXXXXX)"
    cleanup_test_page() {
        [ -n "${TEST_PAGE:-}" ] && rm -f "$TEST_PAGE"
    }
    trap cleanup_test_page EXIT HUP INT TERM

    cat > "$TEST_PAGE" <<'EOF'
PrintManager test page
This file is used only for PrintManager helper dry-run validation.
EOF

    "$HELPER_PATH" --dry-run create-printer --name TEST_PRINTMANAGER --uri socket://192.0.2.10:9100 --model everywhere || fail "dry-run create-printer failed"
    "$HELPER_PATH" --dry-run modify-printer --name TEST_PRINTMANAGER --uri socket://192.0.2.10:9100 --model everywhere || fail "dry-run modify-printer failed"
    "$HELPER_PATH" --dry-run print-test-page --name TEST_PRINTMANAGER --file "$TEST_PAGE" || fail "dry-run print-test-page failed"
    "$HELPER_PATH" --dry-run delete-job --job TEST_PRINTMANAGER-1 || fail "dry-run delete-job failed"
    "$HELPER_PATH" --dry-run hold-job --job TEST_PRINTMANAGER-1 || fail "dry-run hold-job failed"
    "$HELPER_PATH" --dry-run resume-job --job TEST_PRINTMANAGER-1 || fail "dry-run resume-job failed"

    cleanup_test_page
    trap - EXIT HUP INT TERM
fi

section "sudo backend"
if command -v sudo >/dev/null 2>&1; then
    ok "sudo command is available"
    if [ -f "$SUDOERS_FILE" ]; then
        ok "sudoers file exists"
        if sudo visudo -cf "$SUDOERS_FILE" >/dev/null 2>&1; then
            ok "sudoers syntax is valid"
        else
            fail "sudoers syntax check failed for $SUDOERS_FILE"
        fi
    else
        warn "sudoers file not installed; sudo backend may still work if configured elsewhere"
    fi

    if [ -x "$HELPER_PATH" ]; then
        if sudo -n "$HELPER_PATH" --self-test >/dev/null 2>&1; then
            ok "sudo non-interactive helper self-test passed"
        else
            warn "sudo -n helper self-test failed; configure NOPASSWD or use pkexec"
        fi
    fi
else
    warn "sudo command is not available"
fi

section "pkexec/polkit backend"
if command -v pkexec >/dev/null 2>&1; then
    ok "pkexec command is available"
else
    warn "pkexec command is not available"
fi

if [ -x "$PKEXEC_WRAPPER" ]; then
    ok "pkexec wrapper exists and is executable"
else
    warn "pkexec wrapper is missing or not executable: $PKEXEC_WRAPPER"
fi

if [ -f "$POLKIT_FILE" ]; then
    ok "polkit policy file exists"
else
    warn "polkit policy file not installed"
fi

section "Result"
if [ "$status" -eq 0 ]; then
    ok "security verification completed without hard failures"
else
    fail "security verification found hard failures"
fi

exit "$status"
