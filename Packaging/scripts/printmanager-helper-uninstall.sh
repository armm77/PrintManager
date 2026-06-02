#!/usr/bin/env sh
# Remove PrintManagerHelper from its install location.
# This script does not remove sudoers or polkit policy files.

set -eu

HELPER_NAME="PrintManagerHelper"
DEFAULT_INSTALL_DIR="/usr/libexec/PrintManager"
INSTALL_DIR="${PRINTMANAGER_HELPER_DIR:-$DEFAULT_INSTALL_DIR}"
DESTDIR_PREFIX="${DESTDIR:-}"
TARGET="$DESTDIR_PREFIX$INSTALL_DIR/$HELPER_NAME"

if [ -e "$TARGET" ]; then
    rm -f "$TARGET"
    printf 'Removed %s\n' "$TARGET"
else
    printf 'Helper is not installed at %s\n' "$TARGET"
fi

# Remove the directory only if it is empty.
rmdir "$DESTDIR_PREFIX$INSTALL_DIR" 2>/dev/null || true
