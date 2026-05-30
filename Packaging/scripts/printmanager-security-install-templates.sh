#!/usr/bin/env bash
set -eu

MODE="${1:-help}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

usage() {
    cat <<USAGE
Usage: $0 sudoers|polkit|all

Installs security templates explicitly. Review the files before using this script.
This script does not run from normal make/install unless you call it directly.

Examples:
  sudo $0 sudoers
  sudo $0 polkit
  sudo $0 all
USAGE
}

install_sudoers() {
    src="$ROOT/Packaging/sudoers.d/printmanager-helper.example"
    dst="/etc/sudoers.d/printmanager-helper"
    install -d -m 0755 /etc/sudoers.d
    install -m 0440 "$src" "$dst"
    visudo -cf "$dst"
    echo "Installed sudoers template: $dst"
}

install_polkit() {
    policy_src="$ROOT/Packaging/polkit/com.nextspace.PrintManager.helper.policy.example"
    policy_dst="/usr/share/polkit-1/actions/com.nextspace.PrintManager.helper.policy"
    wrapper_src="$ROOT/Packaging/polkit/printmanager-helper-pkexec-wrapper.example"
    wrapper_dst="/usr/libexec/PrintManager/PrintManagerHelper.pkexec"
    install -d -m 0755 /usr/share/polkit-1/actions
    install -d -m 0755 /usr/libexec/PrintManager
    install -m 0644 "$policy_src" "$policy_dst"
    install -m 0755 "$wrapper_src" "$wrapper_dst"
    echo "Installed polkit policy: $policy_dst"
    echo "Installed pkexec wrapper: $wrapper_dst"
}

case "$MODE" in
    sudoers) install_sudoers ;;
    polkit) install_polkit ;;
    all) install_sudoers; install_polkit ;;
    *) usage; exit 2 ;;
esac
