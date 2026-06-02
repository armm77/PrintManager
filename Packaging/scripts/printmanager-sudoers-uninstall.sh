#!/bin/sh
set -eu

DEST="/etc/sudoers.d/printmanager-helper"

if [ "$(id -u)" -ne 0 ]; then
  echo "This uninstaller must be run as root." >&2
  exit 1
fi

if [ -f "$DEST" ]; then
  rm -f "$DEST"
  echo "Removed sudoers fragment: $DEST"
else
  echo "sudoers fragment not installed: $DEST"
fi
