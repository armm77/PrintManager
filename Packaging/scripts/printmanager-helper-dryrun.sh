#!/usr/bin/env sh
#
# Copyright (C) 2020-2026 Andres Morales
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# Safe validation script for PrintManagerHelper.
# It validates helper argument parsing without modifying CUPS.

set -eu

HELPER_PATH="${HELPER_PATH:-/usr/libexec/PrintManager/PrintManagerHelper}"

if [ ! -x "$HELPER_PATH" ]; then
  echo "PrintManagerHelper is not executable: $HELPER_PATH" >&2
  exit 1
fi

printf 'Helper version:\n'
"$HELPER_PATH" --version

printf '\nHelper self-test:\n'
"$HELPER_PATH" --self-test

printf '\nDry-run create-printer:\n'
"$HELPER_PATH" --dry-run create-printer \
  --name TEST_PRINTMANAGER \
  --uri socket://192.0.2.10:9100 \
  --model everywhere \
  --location Lab \
  --description "PrintManager dry-run printer"

printf '\nDry-run modify-printer:\n'
"$HELPER_PATH" --dry-run modify-printer \
  --name TEST_PRINTMANAGER \
  --location "Updated Lab" \
  --description "Updated dry-run printer"

printf '\nDry-run print-test-page:\n'
TEST_PAGE="${TEST_PAGE:-/etc/hosts}"
"$HELPER_PATH" --dry-run print-test-page \
  --name TEST_PRINTMANAGER \
  --file "$TEST_PAGE"

printf '\nDry-run queue actions:\n'
"$HELPER_PATH" --dry-run delete-job --job TEST_PRINTMANAGER-1
"$HELPER_PATH" --dry-run hold-job --job TEST_PRINTMANAGER-1
"$HELPER_PATH" --dry-run resume-job --job TEST_PRINTMANAGER-1

printf '\nDry-run validation completed successfully. No CUPS changes were made.\n'
