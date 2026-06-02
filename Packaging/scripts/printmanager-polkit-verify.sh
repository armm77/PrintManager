#!/bin/sh
set -eu

WRAPPER="/usr/libexec/PrintManager/PrintManagerHelper.pkexec"
HELPER="/usr/libexec/PrintManager/PrintManagerHelper"
POLICY="/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy"

status=0

check_exec() {
    if [ -x "$1" ]; then
        echo "OK executable: $1"
    else
        echo "MISSING or not executable: $1" >&2
        status=1
    fi
}

check_file() {
    if [ -f "$1" ]; then
        echo "OK file: $1"
    else
        echo "MISSING file: $1" >&2
        status=1
    fi
}

check_exec "$HELPER"
check_exec "$WRAPPER"
check_file "$POLICY"

if command -v pkexec >/dev/null 2>&1; then
    echo "OK command: $(command -v pkexec)"
else
    echo "MISSING command: pkexec" >&2
    status=1
fi

if command -v pkaction >/dev/null 2>&1; then
    if pkaction --action-id com.nextspace.PrintManager.helper.manage-cups >/dev/null 2>&1; then
        echo "OK polkit action: com.nextspace.PrintManager.helper.manage-cups"
    else
        echo "Polkit action not visible yet. Restart polkit or re-check policy syntax." >&2
        status=1
    fi
else
    echo "WARNING: pkaction not found; unable to query installed action." >&2
fi

exit "$status"
