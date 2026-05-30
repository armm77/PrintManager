#!/bin/sh
set -eu

SRC="Packaging/sudoers.d/printmanager-helper.example"
DEST="/etc/sudoers.d/printmanager-helper"
USER_NAME="${PRINTMANAGER_SUDO_USER:-${SUDO_USER:-${USER:-}}}"
GROUP_NAME="${PRINTMANAGER_SUDO_GROUP:-}"

if [ "$(id -u)" -ne 0 ]; then
  echo "This installer must be run as root." >&2
  exit 1
fi

if [ ! -f "$SRC" ]; then
  echo "Template not found: $SRC" >&2
  exit 1
fi

TMP="$(mktemp /tmp/printmanager-sudoers.XXXXXX)"
trap 'rm -f "$TMP"' EXIT

cp "$SRC" "$TMP"

if [ -n "$GROUP_NAME" ]; then
  sed -i "s/^armm77 ALL=/# armm77 ALL=/" "$TMP"
  sed -i "s/^# %printadmin ALL=/%$GROUP_NAME ALL=/" "$TMP"
elif [ -n "$USER_NAME" ]; then
  sed -i "s/^armm77 ALL=/$USER_NAME ALL=/" "$TMP"
else
  echo "Unable to determine target user. Set PRINTMANAGER_SUDO_USER or PRINTMANAGER_SUDO_GROUP." >&2
  exit 1
fi

chmod 0440 "$TMP"
visudo -cf "$TMP"
install -o root -g root -m 0440 "$TMP" "$DEST"
visudo -cf "$DEST"

echo "Installed sudoers fragment: $DEST"
