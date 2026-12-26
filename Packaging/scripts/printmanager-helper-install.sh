#!/usr/bin/env sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# Install PrintManagerHelper into a stable privileged-helper location.
# This script does not modify sudoers or polkit policies.

set -eu

HELPER_NAME="PrintManagerHelper"
DEFAULT_INSTALL_DIR="/usr/libexec/PrintManager"
INSTALL_DIR="${PRINTMANAGER_HELPER_DIR:-$DEFAULT_INSTALL_DIR}"
HELPER_SOURCE="${1:-}"

if [ -z "$HELPER_SOURCE" ]; then
    if [ -x "./obj/$HELPER_NAME" ]; then
        HELPER_SOURCE="./obj/$HELPER_NAME"
    elif [ -x "./obj/$HELPER_NAME.obj/$HELPER_NAME" ]; then
        HELPER_SOURCE="./obj/$HELPER_NAME.obj/$HELPER_NAME"
    elif [ -x "./$HELPER_NAME" ]; then
        HELPER_SOURCE="./$HELPER_NAME"
    elif [ -x "./Helpers/PrintManagerHelper/obj/$HELPER_NAME" ]; then
        HELPER_SOURCE="./Helpers/PrintManagerHelper/obj/$HELPER_NAME"
    elif [ -x "./Helpers/PrintManagerHelper/obj/$HELPER_NAME.obj/$HELPER_NAME" ]; then
        HELPER_SOURCE="./Helpers/PrintManagerHelper/obj/$HELPER_NAME.obj/$HELPER_NAME"
    elif [ -x "./Helpers/PrintManagerHelper/$HELPER_NAME" ]; then
        HELPER_SOURCE="./Helpers/PrintManagerHelper/$HELPER_NAME"
    else
        echo "ERROR: helper binary not found. Pass the helper path as first argument." >&2
        echo "Example: sudo $0 Helpers/PrintManagerHelper/obj/$HELPER_NAME" >&2
        exit 1
    fi
fi

if [ ! -x "$HELPER_SOURCE" ]; then
    echo "ERROR: helper source is not executable: $HELPER_SOURCE" >&2
    exit 1
fi

DESTDIR_PREFIX="${DESTDIR:-}"
TARGET_DIR="$DESTDIR_PREFIX$INSTALL_DIR"
TARGET="$TARGET_DIR/$HELPER_NAME"

mkdir -p "$TARGET_DIR"
install -m 0755 "$HELPER_SOURCE" "$TARGET"

# Only chown when installing into the live filesystem as root. Package builds with
# DESTDIR usually record ownership later in the package metadata.
if [ -z "$DESTDIR_PREFIX" ] && [ "$(id -u)" -eq 0 ]; then
    chown root:root "$TARGET"
fi

printf 'Installed %s\n' "$TARGET"
"$TARGET" --version || true
"$TARGET" --self-test || true
