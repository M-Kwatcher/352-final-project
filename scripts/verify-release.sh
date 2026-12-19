#!/usr/bin/env bash
# verify-release.sh - what a user runs after downloading a release.
#
# Usage:  scripts/verify-release.sh [release-dir] [release-public-key.asc]
#   release-dir             folder with SHA256SUMS, SHA256SUMS.asc and the artifacts (default .)
#   release-public-key.asc  release signing public key (default keys/release-signing-key.asc)
#
# Optional: EXPECTED_RELEASE_FPR pins the fingerprint of the release key
# (defaults to the fingerprint published in README.md).
#
# Step 1 (authenticity): SHA256SUMS.asc is a valid signature on SHA256SUMS by the release key.
# Step 2 (integrity):    every artifact listed in SHA256SUMS that is present matches its hash.
# Exit status 0 only if both pass.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIR="${1:-.}"
KEY="${2:-$here/../keys/release-signing-key.asc}"
EXPECTED_RELEASE_FPR="${EXPECTED_RELEASE_FPR-B948D1790609CE4412CC4D98CF1381A95D262529}"

fail() { echo "FAIL: $*" >&2; exit 1; }

for f in SHA256SUMS SHA256SUMS.asc; do
  [ -f "$DIR/$f" ] || fail "$DIR/$f is missing."
done
[ -f "$KEY" ] || fail "Public key $KEY not found."

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
chmod 700 "$GNUPGHOME"
trap 'gpgconf --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$GNUPGHOME"' EXIT
gpg --batch --quiet --import "$KEY" 2>/dev/null || fail "Could not import $KEY."

key_fpr="$(gpg --batch --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
if [ -n "$EXPECTED_RELEASE_FPR" ] && [ "$key_fpr" != "$EXPECTED_RELEASE_FPR" ]; then
  fail "Key file has fingerprint $key_fpr, expected $EXPECTED_RELEASE_FPR."
fi

echo "== Step 1: authenticity (signature on SHA256SUMS) =="
status="$(gpg --batch --status-fd 1 --verify "$DIR/SHA256SUMS.asc" "$DIR/SHA256SUMS" 2>/dev/null || true)"
signer="$(printf '%s\n' "$status" | awk '/VALIDSIG/ {print $NF; exit}')"
if ! printf '%s\n' "$status" | grep -q '^\[GNUPG:\] GOODSIG' || [ "$signer" != "$key_fpr" ]; then
  fail "SHA256SUMS.asc is NOT a valid signature by $key_fpr. Do not trust this release."
fi
echo "Good signature on SHA256SUMS from $key_fpr"

echo "== Step 2: integrity (artifacts match SHA256SUMS) =="
( cd "$DIR" && sha256sum --ignore-missing --strict -c SHA256SUMS ) \
  || fail "At least one artifact does not match SHA256SUMS. It has been modified."

checked=0
while read -r _ f; do
  f="${f#\*}"
  if [ -f "$DIR/$f" ]; then checked=$((checked + 1)); fi
done < "$DIR/SHA256SUMS"
[ "$checked" -gt 0 ] || fail "None of the files listed in SHA256SUMS are in $DIR."

echo "PASS: release is authentic and unmodified."
