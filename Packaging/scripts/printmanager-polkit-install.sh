#!/bin/sh
set -eu

SRC_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
POLKIT_DIR="/usr/share/polkit-1/actions"
HELPER_DIR="/usr/libexec/PrintManager"
WRAPPER_SRC="$SRC_DIR/polkit/printmanager-helper-pkexec-wrapper.example"
POLICY_SRC="$SRC_DIR/polkit/com.nextspace.PrintManager.helper.policy.example"
WRAPPER_DST="$HELPER_DIR/PrintManagerHelper.pkexec"
POLICY_DST="$POLKIT_DIR/com.nextspace.PrintManager.helper.policy"

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root: sudo $0" >&2
    exit 1
fi

if [ ! -f "$WRAPPER_SRC" ]; then
    echo "Missing wrapper template: $WRAPPER_SRC" >&2
    exit 1
fi

if [ ! -f "$POLICY_SRC" ]; then
    echo "Missing polkit policy template: $POLICY_SRC" >&2
    exit 1
fi

mkdir -p "$HELPER_DIR" "$POLKIT_DIR"
install -o root -g root -m 0755 "$WRAPPER_SRC" "$WRAPPER_DST"
install -o root -g root -m 0644 "$POLICY_SRC" "$POLICY_DST"

echo "Installed pkexec wrapper: $WRAPPER_DST"
echo "Installed polkit policy: $POLICY_DST"
echo "Verify with: Packaging/scripts/printmanager-polkit-verify.sh"
