#!/bin/sh
set -eu

WRAPPER="/usr/libexec/PrintManager/PrintManagerHelper.pkexec"
POLICY="/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy"

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root: sudo $0" >&2
    exit 1
fi

rm -f "$WRAPPER" "$POLICY"
echo "Removed pkexec wrapper and polkit policy. Helper binary was not removed."
