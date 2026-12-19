#!/usr/bin/env bash
# verify-tag.sh - check that a Git tag carries a valid GPG signature from ONE
# trusted key, and that it points at the commit currently checked out.
#
# Usage:  scripts/verify-tag.sh <tag>
#
# Inputs (environment):
#   TRUSTED_TAG_SIGNER_KEY  ASCII-armored public key that is allowed to sign tags (required)
#   TRUSTED_TAG_SIGNER_FPR  Expected fingerprint of that key (optional extra pin)
#   SKIP_HEAD_CHECK=1       Do not require HEAD == tagged commit (used by local demos)
#
# Exit status 0 = tag is trusted, anything else = reject.
set -euo pipefail

TAG="${1:?usage: verify-tag.sh <tag>}"
fail() { echo "::error::$*" >&2; exit 1; }

[ -n "${TRUSTED_TAG_SIGNER_KEY:-}" ] || fail "TRUSTED_TAG_SIGNER_KEY is not set."

git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null || fail "Tag ${TAG} does not exist."

# Only annotated tags can carry a signature.
[ "$(git cat-file -t "refs/tags/${TAG}")" = "tag" ] \
  || fail "${TAG} is a lightweight tag. Create it with: git tag -s ${TAG}"

# Isolated keyring that contains ONLY the trusted key, so "good signature"
# can only mean "signed by the trusted key".
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
chmod 700 "$GNUPGHOME"
trap 'gpgconf --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$GNUPGHOME"' EXIT

printf '%s\n' "$TRUSTED_TAG_SIGNER_KEY" | gpg --batch --quiet --import 2>/dev/null \
  || fail "Could not import TRUSTED_TAG_SIGNER_KEY."

expected_fpr="$(gpg --batch --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
if [ -n "${TRUSTED_TAG_SIGNER_FPR:-}" ]; then
  want="$(printf '%s' "$TRUSTED_TAG_SIGNER_FPR" | tr -d ' ' | tr 'a-f' 'A-F')"
  [ "$expected_fpr" = "$want" ] \
    || fail "Trusted key is ${expected_fpr}, but the pinned fingerprint is ${want}."
fi
echo "Trusted tag signer: ${expected_fpr}"

# Check the signature ourselves instead of via `git verify-tag`. A signed tag
# object is "<tag header + message>" followed by an ASCII-armored detached
# signature over exactly those bytes; this is what git verify-tag does too.
# Calling gpg directly means the trusted keyring above is always the one
# used, even on Windows where Git and gpg may disagree about paths.
work="$(mktemp -d)"
git cat-file tag "${TAG}" > "$work/tag"
sed '/^-----BEGIN PGP SIGNATURE-----/,$d' "$work/tag" > "$work/payload"
sed -n '/^-----BEGIN PGP SIGNATURE-----/,$p' "$work/tag" > "$work/payload.asc"
if [ ! -s "$work/payload.asc" ]; then
  rm -rf "$work"
  fail "${TAG} is not signed (no PGP signature in the tag object)."
fi

# --status-fd gives machine-readable lines so we can confirm WHICH key signed.
status="$work/status"
if ! gpg --batch --status-fd 1 --verify "$work/payload.asc" "$work/payload" >"$status" 2>/dev/null \
   || ! grep -q '^\[GNUPG:\] GOODSIG' "$status"; then
  grep '^\[GNUPG:\]' "$status" >&2 || true
  rm -rf "$work"
  fail "Signature on ${TAG} did not verify against the trusted key."
fi

# VALIDSIG <signing-key-fpr> ... <primary-key-fpr>
signing_fpr="$(awk '/VALIDSIG/ {print $3; exit}' "$status")"
primary_fpr="$(awk '/VALIDSIG/ {print $NF; exit}' "$status")"
rm -rf "$work"
[ "$primary_fpr" = "$expected_fpr" ] || [ "$signing_fpr" = "$expected_fpr" ] \
  || fail "Tag was signed by ${primary_fpr}, expected ${expected_fpr}."

tag_commit="$(git rev-parse "refs/tags/${TAG}^{commit}")"
if [ "${SKIP_HEAD_CHECK:-0}" != "1" ]; then
  head_commit="$(git rev-parse HEAD)"
  [ "$tag_commit" = "$head_commit" ] \
    || fail "HEAD ${head_commit} is not the tagged commit ${tag_commit}."
fi

echo "OK: ${TAG} -> ${tag_commit} is signed by ${expected_fpr}"
