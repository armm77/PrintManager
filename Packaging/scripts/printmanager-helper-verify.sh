#!/usr/bin/env sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# Verify that the installed PrintManagerHelper exists and passes self-test.

set -eu

HELPER_NAME="PrintManagerHelper"
DEFAULT_INSTALL_DIR="/usr/libexec/PrintManager"
INSTALL_DIR="${PRINTMANAGER_HELPER_DIR:-$DEFAULT_INSTALL_DIR}"
HELPER="$INSTALL_DIR/$HELPER_NAME"

if [ ! -x "$HELPER" ]; then
    echo "ERROR: helper is not installed or not executable: $HELPER" >&2
    exit 1
fi

"$HELPER" --version
"$HELPER" --self-test
