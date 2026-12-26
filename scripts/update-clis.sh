#!/usr/bin/env bash
# Update the pinned versions and SRI hashes in pkgs/{agy,grok-cli,t3-cli}.nix.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/update-clis.sh [--dry-run]

Check upstream for new agy, grok-cli, and t3-cli releases, and update the
versions and SRI hashes in pkgs/*.nix for aarch64-linux and x86_64-linux.

Options:
  --dry-run   Report available updates without modifying files
  -h, --help  Show this help

Exits 1 if any CLI could not be checked or updated; the others still proceed.
USAGE
}

dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

for tool in curl jq openssl; do
  if ! command -v "$tool" > /dev/null; then
    echo "error: $tool not found; install it (for example: nix shell nixpkgs#$tool) and retry" >&2
    exit 1
  fi
done

pkgs_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../pkgs" && pwd)"
readonly dry_run pkgs_dir
tmp="$(mktemp -d)"
readonly tmp
trap 'rm -rf "$tmp"' EXIT

# Functions below run in `if` conditions, where `set -e` is inactive, so they
# propagate failures explicitly.

fetch() {
  curl -fsSL --proto '=https' --retry 3 --connect-timeout 15 "$@"
}

# latest_* print "<version>" or "<version>-<build>".
latest_agy() {
  local base=https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests
  local arch manifest release previous=""
  for arch in arm64 amd64; do
    manifest="$(fetch "$base/linux_$arch.json")" || return 1
    # The build number only appears in the download URL.
    release="$(jq -er '.version as $v | .url | split("/")[] | select(startswith($v + "-"))' <<< "$manifest")" || return 1
    if [ -n "$previous" ] && [ "$release" != "$previous" ]; then
      echo "agy: architectures disagree on the latest release ($previous, $release)" >&2
      return 1
    fi
    previous="$release"
  done
  echo "$release"
}

latest_grok_cli() {
  fetch https://storage.googleapis.com/grok-build-public-artifacts/cli/stable
}

latest_t3_cli() {
  # The redirect target names the tag, which avoids GitHub API rate limits.
  local url
  url="$(fetch -I -o /dev/null -w '%{url_effective}' https://github.com/pingdotgg/t3code/releases/latest)" || return 1
  echo "${url##*/v}"
}

# field <file> <name>: print the value of a top-level `name = "value";` binding.
field() {
  sed -n "s/^  $2 = \"\(.*\)\";\$/\1/p" "$1"
}

# update <package> <release> <release-regex>
update() {
  local name="$1" release="$2" pattern="$3"
  local file="$pkgs_dir/$name.nix"
  local version build current url hash system
  local script=()

  # The value ends up in Nix source, so accept only the expected shape.
  if ! [[ "$release" =~ ^$pattern$ ]]; then
    echo "$name: no usable upstream version (got '$release')" >&2
    return 1
  fi
  version="${release%%-*}"
  build="${release#"$version"}"
  build="${build#-}"

  current="$(field "$file" version)"
  if [ -n "$build" ]; then
    current="$current-$(field "$file" build)"
  fi
  if [ "$current" = "$release" ]; then
    echo "$name: up to date ($current)"
    return 0
  fi
  echo "$name: $current -> $release"
  if [ "$dry_run" -eq 1 ]; then
    return 0
  fi

  script=(-e "s|^  version = \".*\";|  version = \"$version\";|" -e "s|^  build = \".*\";|  build = \"$build\";|")
  for system in aarch64-linux x86_64-linux; do
    url="$(sed -n "/^    $system = {/,/^    };/s/^ *url = \"\(.*\)\";\$/\1/p" "$file")"
    url="${url//\$\{version\}/$version}"
    url="${url//\$\{build\}/$build}"
    fetch -o "$tmp/artifact" "$url" || return 1
    hash="$(openssl dgst -sha256 -binary "$tmp/artifact" | openssl base64 -A)" || return 1
    script+=(-e "/^    $system = {/,/^    };/s|hash = \".*\";|hash = \"sha256-$hash\";|")
  done
  # Write only once both artifacts are hashed, so a failure never leaves a half-updated file.
  sed "${script[@]}" "$file" > "$tmp/new.nix" || return 1
  cat "$tmp/new.nix" > "$file"
}

readonly semver='[0-9]+\.[0-9]+\.[0-9]+'
failed=0

run() {
  if ! update "$@"; then
    echo "error: $1 was not updated; check the message above and retry" >&2
    failed=1
  fi
}

# A failed lookup yields an empty release, which update rejects.
run agy "$(latest_agy)" "$semver-[0-9]+"
run grok-cli "$(latest_grok_cli)" "$semver"
run t3-cli "$(latest_t3_cli)" "$semver"

exit "$failed"
