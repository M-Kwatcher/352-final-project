#!/usr/bin/env bash
# presentation-demo.sh - walks through the "Signed Software Releases" checklist
# in order, pausing between steps. Steps that happen in the browser print
# exactly what to open and point at.
#
# Usage (from Git Bash in the repo folder):
#   bash tests/presentation-demo.sh v1.0.2          # create, push and demo a NEW tag
#   bash tests/presentation-demo.sh v1.0.1 --existing  # demo a tag that is already released
#
# Needs: git, gpg, sha256sum, curl. Uses `gh` if installed (for private repos).
set -uo pipefail

REPO="M-Kwatcher/352-final-project"
URL="https://github.com/$REPO"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:?usage: presentation-demo.sh <tag> [--existing]}"
MODE="${2:-new}"
DL="$ROOT/demo-download/$TAG"
cd "$ROOT"

B=$'\033[1m'; C=$'\033[36m'; Y=$'\033[33m'; G=$'\033[32m'; R=$'\033[0m'
step()  { echo; echo "${B}${C}=== Step $1: $2 ===${R}"; }
show()  { echo "${Y}>> SHOW IN BROWSER:${R} $*"; }
say()   { echo "${G}--${R} $*"; }
run()   { echo "${B}\$ $*${R}"; "$@"; }
pause() { echo; read -r -p "[Enter] to continue..." _; }

TAG_KEY="$(cat keys/tag-signer-key.asc)"
TAG_FPR="8F0C372F19C392202E468B46C7F82FFC640D7642"

# ---------------------------------------------------------------------------
step 1 "Create and push a signed version tag from the command line"
if [ "$MODE" = "--existing" ]; then
  say "Using existing tag $TAG (it was created with: git tag -s $TAG -m \"Release $TAG\")"
  git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || run git fetch origin "refs/tags/$TAG:refs/tags/$TAG"
else
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "Tag $TAG already exists. Pick a new version, or add --existing." >&2; exit 1
  fi
  run git switch main && run git pull --ff-only
  say "-s makes an annotated tag signed with my GPG key (user.signingkey)."
  run git tag -s "$TAG" -m "Release $TAG" || { echo "Signing failed." >&2; exit 1; }
fi
say "The tag object: header + message + ASCII-armored PGP signature."
run git cat-file tag "$TAG"
say "Git confirms the signature locally:"
run git tag -v "$TAG"
if [ "$MODE" != "--existing" ]; then
  echo
  read -r -p "Push $TAG to GitHub now (this starts the release workflow)? [y/N] " ok
  if [ "$ok" = "y" ] || [ "$ok" = "Y" ]; then
    run git push origin "$TAG"
  else
    echo "Not pushed. Re-run later, or push with: git push origin $TAG"; exit 0
  fi
fi
pause

# ---------------------------------------------------------------------------
step 2 "Workflow verifies the tag with a trusted public key and builds from the tagged commit"
say "Trigger and the verify step in .github/workflows/release.yml:"
sed -n '/^on:/,/^permissions:/p' .github/workflows/release.yml
grep -n -A8 'name: Check out the tagged commit' .github/workflows/release.yml
grep -n -A8 'name: Verify tag signature' .github/workflows/release.yml
say "The trusted key comes from the repo variable TRUSTED_TAG_SIGNER_KEY, not from the commit."
say "Running the same check locally against the trusted public key:"
TRUSTED_TAG_SIGNER_KEY="$TAG_KEY" TRUSTED_TAG_SIGNER_FPR="$TAG_FPR" SKIP_HEAD_CHECK=1 \
  run bash scripts/verify-tag.sh "$TAG"
say "And it rejects unsigned, wrong-key and forged tags:"
run bash tests/test-tag-verification.sh
show "$URL/actions  -> open the 'Signed release' run for $TAG."
show "  'Verify tag signature' step: 'OK: $TAG -> <commit> is signed by $TAG_FPR'"
show "  'Check out the tagged commit' + 'Build hello' steps: build uses the tagged commit."
show "  Optional: $URL/settings/variables/actions  -> TRUSTED_TAG_SIGNER_KEY"
pause

# ---------------------------------------------------------------------------
step 3 "Signing key is accessed securely and never stored in the repository"
say "The workflow only reads the private key from GitHub's encrypted secrets:"
grep -n 'secrets\.' .github/workflows/release.yml
say "It is imported into a throwaway keyring that is deleted when the step ends:"
grep -n -A3 'export GNUPGHOME' .github/workflows/release.yml | tail -n 4
say "Searching EVERY commit in the repo's history for private key material:"
hits="$(git grep -l -e 'PRIVATE KEY BLOCK' $(git rev-list --all) -- . 2>/dev/null || true)"
if [ -z "$hits" ]; then echo "  none found in $(git rev-list --all | wc -l | tr -d ' ') commits"; else echo "$hits"; fi
say "Only public keys are committed:"
run git ls-files keys/
for f in keys/*.asc; do head -n1 "$f" | sed "s|^|  $f: |"; done
say ".gitignore blocks private key files:"
grep -n -A5 'private key' .gitignore
show "$URL/settings/secrets/actions  -> RELEASE_SIGNING_KEY is listed, its value cannot be viewed."
show "In the Actions log, the 'Sign SHA256SUMS' step shows the key as ***."
pause

# ---------------------------------------------------------------------------
step 4 "The published release contains the executable, SHA256SUMS and SHA256SUMS.asc"
mkdir -p "$DL"
download() {
  if command -v gh >/dev/null 2>&1 && gh release download "$TAG" --repo "$REPO" --dir "$DL" --clobber 2>/dev/null; then
    return 0
  fi
  local f
  for f in hello.exe hello-linux-x86_64 SHA256SUMS SHA256SUMS.asc; do
    curl -fsSL -o "$DL/$f" "$URL/releases/download/$TAG/$f" || return 1
  done
}
say "Waiting for the release workflow to publish $TAG (up to 5 minutes)..."
for i in $(seq 1 30); do
  if download; then break; fi
  [ "$i" -eq 30 ] && {
    echo "Could not download the release. If the repo is private, download hello.exe,"
    echo "SHA256SUMS and SHA256SUMS.asc from $URL/releases/tag/$TAG into:"
    echo "  $DL"
    read -r -p "[Enter] when done..." _
  }
  sleep 10
done
run ls -l "$DL"
show "$URL/releases/tag/$TAG  -> assets: hello.exe, hello-linux-x86_64, SHA256SUMS, SHA256SUMS.asc"
pause

# ---------------------------------------------------------------------------
step 5 "A user verifies the signature on SHA256SUMS and checks the executable against it"
say "5a. Import the release public key and compare its fingerprint with the README:"
export GNUPGHOME="$(mktemp -d)"; chmod 700 "$GNUPGHOME"
run gpg --import keys/release-signing-key.asc
run gpg --fingerprint B948D1790609CE4412CC4D98CF1381A95D262529
say "5b. Authenticity: SHA256SUMS was signed by the release key"
(cd "$DL" && run gpg --verify SHA256SUMS.asc SHA256SUMS)
say "5c. Integrity: the downloaded executable matches the signed checksum"
(cd "$DL" && run cat SHA256SUMS && run sha256sum --ignore-missing -c SHA256SUMS)
gpgconf --kill gpg-agent >/dev/null 2>&1; rm -rf "$GNUPGHOME"; unset GNUPGHOME
say "The same two checks in one command:"
run bash scripts/verify-release.sh "$DL"
say "The verified program runs:"
if [ -n "${WINDIR:-}" ]; then run "$DL/hello.exe"; else chmod +x "$DL/hello-linux-x86_64"; run "$DL/hello-linux-x86_64"; fi
pause

# ---------------------------------------------------------------------------
step 6 "Modify the executable and show that checksum verification fails"
run bash tests/tamper-demo.sh "$DL"
pause

# ---------------------------------------------------------------------------
step 7 "Instructions for developers creating new releases"
say "From README.md (also on $URL#readme):"
sed -n '/^## One-time setup (maintainer)/,/^## Verifying a release (users)/p' README.md | sed '$d'
show "$URL#making-a-release-command-line"

echo; echo "${B}${G}Demo complete.${R}"
