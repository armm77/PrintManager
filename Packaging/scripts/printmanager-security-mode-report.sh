#!/bin/sh
set -u

HELPER_PATH="${PRINTMANAGER_HELPER_PATH:-/usr/libexec/PrintManager/PrintManagerHelper}"
PKEXEC_WRAPPER="${PRINTMANAGER_PKEXEC_WRAPPER:-/usr/libexec/PrintManager/PrintManagerHelper.pkexec}"
SUDOERS_FILE="${PRINTMANAGER_SUDOERS_FILE:-/etc/sudoers.d/printmanager-helper}"
POLKIT_FILE="${PRINTMANAGER_POLKIT_FILE:-/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy}"

have_cmd() {
    command -v "$1" >/dev/null 2>&1
}

status_file() {
    label="$1"
    path="$2"
    if [ -e "$path" ]; then
        if [ -x "$path" ]; then
            printf 'OK: %s exists and is executable: %s\n' "$label" "$path"
        else
            printf 'OK: %s exists: %s\n' "$label" "$path"
        fi
    else
        printf 'MISSING: %s not found: %s\n' "$label" "$path"
    fi
}

printf '== PrintManager security mode report ==\n'
printf 'Helper path: %s\n' "$HELPER_PATH"
printf 'pkexec wrapper: %s\n' "$PKEXEC_WRAPPER"
printf 'sudoers file: %s\n' "$SUDOERS_FILE"
printf 'polkit file: %s\n\n' "$POLKIT_FILE"

printf '== Installed components ==\n'
status_file "helper" "$HELPER_PATH"
status_file "pkexec wrapper" "$PKEXEC_WRAPPER"
status_file "sudoers file" "$SUDOERS_FILE"
status_file "polkit policy" "$POLKIT_FILE"
printf '\n'

printf '== Commands ==\n'
for cmd in lpstat lpinfo lpadmin lp cancel sudo pkexec; do
    if have_cmd "$cmd"; then
        printf 'OK: %-8s %s\n' "$cmd" "$(command -v "$cmd")"
    else
        printf 'MISSING: %s\n' "$cmd"
    fi
done
printf '\n'

printf '== Helper checks ==\n'
if [ -x "$HELPER_PATH" ]; then
    "$HELPER_PATH" --version || true
    "$HELPER_PATH" --self-test || true
else
    printf 'SKIP: helper is not executable.\n'
fi
printf '\n'

printf '== Recommended build modes ==\n'
printf 'Safe/read-only build:\n'
printf '  make clean && make\n\n'
printf 'Direct CUPS backend with sudo:\n'
printf '  make clean && make enable_cups_writes=yes cups_privilege=sudo\n\n'
printf 'Helper backend with sudo:\n'
printf '  make clean && make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=sudo\n\n'
printf 'Helper backend with pkexec/polkit:\n'
printf '  make clean && make enable_cups_writes=yes enable_helper_backend=yes cups_privilege=pkexec\n\n'

printf '== Recommended verification order ==\n'
printf '  make helper\n'
printf '  sudo make install-helper\n'
printf '  make verify-helper\n'
printf '  sudo make install-sudoers     # optional sudo backend\n'
printf '  make verify-sudoers\n'
printf '  sudo make install-polkit      # optional pkexec backend\n'
printf '  make verify-polkit\n'
printf '  make verify-security\n'
printf '\n'

printf '== Result interpretation ==\n'
printf 'For production-like NEXTSPACE usage, prefer: helper backend + pkexec/polkit.\n'
printf 'For controlled lab use, helper backend + sudo is acceptable.\n'
printf 'Avoid running PrintManager.app itself as root.\n'
