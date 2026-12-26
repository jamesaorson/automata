#!/usr/bin/env bash
# Check the remote operations targets without contacting a host.
# Usage: tests/makefile.sh [repo-root]   (set MAKE to override the make binary)
# Stubs go in a fresh temporary directory, left for the OS or Nix sandbox to clean.
set -euo pipefail

repo="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
make_bin="${MAKE:-make}"
unset HOST TARGET MAKEFLAGS MAKELEVEL
tmp="$(mktemp -d)"

run() { "$make_bin" --no-print-directory -C "$repo" "$@"; }

expect() { # <haystack> <literal>
  if ! grep -qF -- "$2" <<<"$1"; then
    printf 'expected output to contain: %s\ngot:\n%s\n' "$2" "$1" >&2
    exit 1
  fi
}

# Dry runs expand with default and overridden variables.
expect "$(run -n deploy)" "nixos-rebuild switch --flake .#heron --target-host james@heron.local --sudo"
expect "$(run -n deploy HOST=egret)" "--flake .#egret --target-host james@egret.local --sudo"
expect "$(run -n deploy HOST=egret TARGET=ops@192.0.2.1)" "--flake .#egret --target-host ops@192.0.2.1 --sudo"
for target in status rollback; do
  expect "$(run -n "$target")" "ssh james@heron.local "
  expect "$(run -n "$target" HOST=egret)" "ssh james@egret.local "
  expect "$(run -n "$target" TARGET=ops@192.0.2.1)" "ssh ops@192.0.2.1 "
done

# Execute the remote snippets locally against stubs.
mkdir "$tmp/bin"
stub() { # <name> <body>
  printf '#!/bin/sh\n%s\n' "$2" >"$tmp/bin/$1"
  chmod +x "$tmp/bin/$1"
}
# shellcheck disable=SC2016 # stub bodies expand when the stubs run
{
  stub ssh 'shift; exec sh -c "$*"'
  stub sudo 'exec "$@"'
  stub cat 'echo "cat $*"'
  stub readlink 'echo "system-41-link"'
  stub systemctl 'echo "systemctl $*"; exit 3'
  stub journalctl 'echo "journalctl $*"'
  stub nixos-rebuild 'echo "nixos-rebuild $*"; exit "${REBUILD_RC:-0}"'
}
export PATH="$tmp/bin:$PATH"

stub automata-is-busy 'exit 1'
out="$(run status)"
expect "$out" "cat /etc/automata-flake-rev"
expect "$out" "idle"
expect "$out" "status automata-auto-upgrade.timer"
expect "$out" "-u automata-auto-upgrade.service"

stub automata-is-busy 'echo "load average 2.0"'
expect "$(run status)" "busy: load average 2.0"

out="$(run rollback)"
expect "$out" "nixos-rebuild switch --rollback"
expect "$out" "system-41-link"
expect "$out" "cat /etc/automata-flake-rev"

if REBUILD_RC=1 run rollback >/dev/null 2>&1; then
  echo "expected a failed rollback to fail make" >&2
  exit 1
fi

echo "makefile tests passed"
