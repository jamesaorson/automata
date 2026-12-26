#!/usr/bin/env bash
# Offline test for scripts/update-clis.sh: runs a copy of the repo files against a fake curl.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
export FAKE_URL_LOG="$tmp/urls"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

reset() {
  rm -rf "$tmp/work"
  mkdir -p "$tmp/work"
  cp -R "$repo/scripts" "$repo/pkgs" "$tmp/work/"
  chmod -R u+w "$tmp/work"
  : > "$tmp/urls"
  export FAKE_AGY=9.8.7 FAKE_AGY_AMD64=9.8.7 FAKE_GROK=9.8.6 FAKE_T3=9.8.5 FAKE_FAIL=none
}

run() { bash "$tmp/work/scripts/update-clis.sh" "$@" 2>&1; }
unchanged() { diff -r "$repo/pkgs" "$tmp/work/pkgs"; }
sri() { printf 'sha256-%s' "$(printf '%s' "$1" | openssl dgst -sha256 -binary | openssl base64 -A)"; }

# Artifact bodies are their own URL, so every expected hash is distinct and predictable.
curl() {
  local out="" url="" base=https://storage.googleapis.com/antigravity-public/antigravity-cli
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -o) out="$2"; shift ;;
      https://*) url="$1" ;;
    esac
    shift
  done
  echo "$url" >> "$FAKE_URL_LOG"
  # shellcheck disable=SC2254 # FAKE_FAIL is a glob on purpose
  case "$url" in $FAKE_FAIL) return 22 ;; esac
  case "$url" in
    */manifests/linux_arm64.json)
      printf '{"version":"%s","url":"%s"}' "$FAKE_AGY" "$base/$FAKE_AGY-123/linux-arm/cli_linux_arm64.tar.gz" ;;
    */manifests/linux_amd64.json)
      printf '{"version":"%s","url":"%s"}' "$FAKE_AGY_AMD64" "$base/$FAKE_AGY_AMD64-123/linux-x64/cli_linux_x64.tar.gz" ;;
    */cli/stable) echo "$FAKE_GROK" ;;
    */releases/latest) printf 'https://github.com/pingdotgg/t3code/releases/tag/v%s' "$FAKE_T3" ;;
    *) printf '%s' "$url" > "$out" ;;
  esac
}
export -f curl

# --dry-run reports without writing or downloading artifacts.
reset
out="$(run --dry-run)" || fail "dry-run exited non-zero: $out"
for want in "9.8.7-123" "9.8.6" "9.8.5"; do
  grep -qF -- "-> $want" <<< "$out" || fail "dry-run did not report $want: $out"
done
unchanged || fail "dry-run modified files"
[ "$(wc -l < "$tmp/urls")" -eq 4 ] || fail "dry-run made unexpected requests: $(cat "$tmp/urls")"

# A real run writes versions, build, and the matching hash for each system.
out="$(run)" || fail "update exited non-zero: $out"
grep -qF 'version = "9.8.7";' "$tmp/work/pkgs/agy.nix" || fail "agy version"
grep -qF 'build = "123";' "$tmp/work/pkgs/agy.nix" || fail "agy build"
grep -qF 'version = "9.8.6";' "$tmp/work/pkgs/grok-cli.nix" || fail "grok version"
grep -qF 'version = "9.8.5";' "$tmp/work/pkgs/t3-cli.nix" || fail "t3 version"
check_hash() {
  grep -qF "hash = \"$(sri "$3")\";" <<< "$(grep -F -A3 "$2 = {" "$tmp/work/pkgs/$1.nix")" || fail "$1 $2 hash"
}
agy=https://storage.googleapis.com/antigravity-public/antigravity-cli/9.8.7-123
grok=https://storage.googleapis.com/grok-build-public-artifacts/cli/grok-9.8.6-linux
t3=https://github.com/pingdotgg/t3code/releases/download/v9.8.5/t3-9.8.5-linux
check_hash agy aarch64-linux "$agy/linux-arm/cli_linux_arm64.tar.gz"
check_hash agy x86_64-linux "$agy/linux-x64/cli_linux_x64.tar.gz"
check_hash grok-cli aarch64-linux "$grok-aarch64.zst"
check_hash grok-cli x86_64-linux "$grok-x86_64.zst"
check_hash t3-cli aarch64-linux "$t3-arm64.tar.gz"
check_hash t3-cli x86_64-linux "$t3-x64.tar.gz"

# A second run is a no-op.
cp -R "$tmp/work/pkgs" "$tmp/first"
run > /dev/null || fail "second run exited non-zero"
diff -r "$tmp/first" "$tmp/work/pkgs" || fail "second run was not idempotent"

# A failed artifact leaves that file whole, updates the others, and exits non-zero.
reset
export FAKE_FAIL='*linux-x86_64.zst'
if out="$(run)"; then fail "failed download exited 0"; fi
cmp "$repo/pkgs/grok-cli.nix" "$tmp/work/pkgs/grok-cli.nix" || fail "grok partially updated"
grep -qF 'version = "9.8.5";' "$tmp/work/pkgs/t3-cli.nix" || fail "t3 blocked by grok failure"

# An unreachable version endpoint is an error even in dry-run.
reset
export FAKE_FAIL='*/cli/stable'
if out="$(run --dry-run)"; then fail "unreachable endpoint exited 0"; fi
grep -qF -- "-> 9.8.5" <<< "$out" || fail "t3 not reported after grok failure"

# Mismatched agy manifests and malformed versions are rejected.
reset
# shellcheck disable=SC2016 # literal Nix interpolation
export FAKE_AGY_AMD64=9.8.8 FAKE_GROK='1.0.0${evil}' FAKE_T3='1"; x = "'
if run > /dev/null; then fail "bad upstream data exited 0"; fi
unchanged || fail "bad upstream data was written"

# Usage.
grep -q "Usage:" <<< "$(run --help)" || fail "no usage"
if run --bogus > /dev/null; then fail "unknown option exited 0"; fi

echo "update-clis tests passed"
