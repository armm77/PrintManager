#!/usr/bin/env sh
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
