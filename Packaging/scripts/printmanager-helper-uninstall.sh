#!/usr/bin/env sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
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
