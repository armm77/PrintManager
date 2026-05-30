#!/bin/sh
set -eu

DEST="/etc/sudoers.d/printmanager-helper"
HELPER="/usr/libexec/PrintManager/PrintManagerHelper"

if [ ! -f "$DEST" ]; then
  echo "sudoers fragment not installed: $DEST"
  exit 1
fi

if [ ! -x "$HELPER" ]; then
  echo "helper missing or not executable: $HELPER"
  exit 1
fi

visudo -cf "$DEST"

echo "sudoers fragment syntax: OK"

if sudo -n "$HELPER" --self-test >/tmp/printmanager-helper-sudo-test.$$ 2>&1; then
  cat /tmp/printmanager-helper-sudo-test.$$
  rm -f /tmp/printmanager-helper-sudo-test.$$
  echo "sudo helper self-test: OK"
else
  rc=$?
  cat /tmp/printmanager-helper-sudo-test.$$ 2>/dev/null || true
  rm -f /tmp/printmanager-helper-sudo-test.$$
  echo "sudo helper self-test: FAILED (exit $rc)"
  echo "Check that your user/group is allowed in $DEST and that NOPASSWD is intended."
  exit $rc
fi
