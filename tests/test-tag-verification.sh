#!/usr/bin/env bash
# Tests for scripts/verify-tag.sh, the check the release workflow runs first.
# Uses throwaway keys in a temporary repository; nothing real is touched.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "== Tag signature verification =="

DEV_HOME="$WORK/gpg-dev";       DEV_FPR="$(new_key "$DEV_HOME" "Trusted Dev")"
EVIL_HOME="$WORK/gpg-attacker"; EVIL_FPR="$(new_key "$EVIL_HOME" "Attacker")"
TRUSTED_KEY="$(GNUPGHOME="$DEV_HOME" gpg --armor --export "$DEV_FPR")"
EVIL_PUB="$(GNUPGHOME="$EVIL_HOME" gpg --armor --export "$EVIL_FPR")"

REPO="$WORK/repo"
git init -q "$REPO"
cd "$REPO"
git config user.name "Test"; git config user.email "test@example.invalid"
git config commit.gpgSign false; git config tag.gpgSign false
git config core.autocrlf false
cp "$ROOT/hello.cpp" .
git add hello.cpp; git commit -qm "first"
FIRST="$(git rev-parse HEAD)"
echo "// second" >> hello.cpp; git commit -qam "second"

sign_tag() {  # sign_tag <gnupghome> <fpr> <tag> [commit]
  # Builds the same object `git tag -s` makes: tag header + message, followed
  # by an ASCII-armored detached signature over those bytes. Signing with gpg
  # directly (instead of through git) avoids Windows path problems between
  # Git and gpg when using a temporary keyring.
  local commit p="$WORK/tag-$3"
  commit="$(git rev-parse "${4:-HEAD}^{commit}")"
  printf 'object %s\ntype commit\ntag %s\ntagger %s\n\n%s\n' \
    "$commit" "$3" "$(git var GIT_COMMITTER_IDENT)" "$3" > "$p"
  if ! GNUPGHOME="$1" gpg --batch --yes --quiet --local-user "$2" \
         --armor --detach-sign --output "$p.asc" "$p" \
     || ! obj="$(cat "$p" "$p.asc" | git mktag)"; then
    echo "SETUP ERROR: could not create signed tag $3 (is gpg working?)" >&2
    exit 1
  fi
  git update-ref "refs/tags/$3" "$obj"
}
verify() {    # verify <tag> with the trusted key
  TRUSTED_TAG_SIGNER_KEY="$TRUSTED_KEY" TRUSTED_TAG_SIGNER_FPR="${PIN:-$DEV_FPR}" \
    bash "$ROOT/scripts/verify-tag.sh" "$1"
}

sign_tag "$DEV_HOME" "$DEV_FPR" v1.0.0
expect_pass "tag signed by the trusted key is accepted" verify v1.0.0

git tag v1.0.1-lightweight
expect_fail "lightweight (unsigned) tag is rejected" verify v1.0.1-lightweight

git tag -a v1.0.2-unsigned -m "annotated but not signed"
expect_fail "annotated tag with no signature is rejected" verify v1.0.2-unsigned

sign_tag "$EVIL_HOME" "$EVIL_FPR" v1.0.3-attacker
expect_fail "tag signed by an untrusted key is rejected" verify v1.0.3-attacker

# Attacker swaps in their own key as the "trusted" one; the fingerprint pin catches it.
expect_fail "swapped trusted key is caught by the fingerprint pin" \
  env TRUSTED_TAG_SIGNER_KEY="$EVIL_PUB" TRUSTED_TAG_SIGNER_FPR="$DEV_FPR" \
  bash "$ROOT/scripts/verify-tag.sh" v1.0.3-attacker

# Forgery: copy a valid signature onto a tag that points at a different commit.
forged="$(git cat-file tag v1.0.0 | sed "s/^object .*/object $FIRST/")"
forged_obj="$(printf '%s\n' "$forged" | git hash-object -t tag -w --stdin --literally)"
git update-ref refs/tags/v1.0.4-forged "$forged_obj"
expect_fail "valid signature moved to another commit (forged tag) is rejected" \
  env SKIP_HEAD_CHECK=1 TRUSTED_TAG_SIGNER_KEY="$TRUSTED_KEY" bash "$ROOT/scripts/verify-tag.sh" v1.0.4-forged

sign_tag "$DEV_HOME" "$DEV_FPR" v0.9.0 "$FIRST"
expect_fail "signed tag that is not the checked-out commit is rejected" verify v0.9.0

expect_fail "missing trusted key configuration is rejected" \
  env TRUSTED_TAG_SIGNER_KEY="" bash "$ROOT/scripts/verify-tag.sh" v1.0.0

expect_fail "tag that does not exist is rejected" verify v9.9.9

summary
