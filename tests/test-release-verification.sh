#!/usr/bin/env bash
# End-to-end test of the build -> SHA256SUMS -> sign -> verify chain, using the
# same commands as .github/workflows/release.yml and a throwaway release key.
# Then shows that every kind of tampering is caught by scripts/verify-release.sh.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "== Release build, signing and verification =="

REL_HOME="$WORK/gpg-release";   REL_FPR="$(new_key "$REL_HOME" "Test Release")"
EVIL_HOME="$WORK/gpg-attacker"; EVIL_FPR="$(new_key "$EVIL_HOME" "Attacker")"
GNUPGHOME="$REL_HOME" gpg --armor --export "$REL_FPR" > "$WORK/release-pub.asc"
export EXPECTED_RELEASE_FPR="$REL_FPR"

# --- Build exactly like the workflow does ---
DIST="$WORK/dist"; mkdir -p "$DIST"
expect_pass "hello.cpp compiles" \
  g++ -std=c++17 -O2 -Wall -Wextra -Werror -DHELLO_VERSION='"v0.0.0-test"' "$ROOT/hello.cpp" -o "$DIST/hello-linux-x86_64"
expect_pass "hello prints the greeting and the tag version" \
  bash -c "'$DIST/hello-linux-x86_64' | grep -q 'Hello, world!' && '$DIST/hello-linux-x86_64' | grep -q 'Version: v0.0.0-test'"

if command -v x86_64-w64-mingw32-g++ >/dev/null; then
  x86_64-w64-mingw32-g++ -std=c++17 -O2 -DHELLO_VERSION='"v0.0.0-test"' \
    -static -static-libgcc -static-libstdc++ "$ROOT/hello.cpp" -o "$DIST/hello.exe"
  expect_pass "hello.exe is a Windows PE executable" bash -c "head -c 2 '$DIST/hello.exe' | grep -q MZ"
else
  echo "(MinGW not installed: using a stand-in hello.exe; CI builds the real one)"
  cp "$DIST/hello-linux-x86_64" "$DIST/hello.exe"
fi

( cd "$DIST" && sha256sum hello.exe hello-linux-x86_64 > SHA256SUMS )
GNUPGHOME="$REL_HOME" gpg --batch --yes --local-user "$REL_FPR" \
  --armor --detach-sign --output "$DIST/SHA256SUMS.asc" "$DIST/SHA256SUMS"

expect_pass "SHA256SUMS.asc is ASCII-armored" grep -q -- '-----BEGIN PGP SIGNATURE-----' "$DIST/SHA256SUMS.asc"
expect_pass "untouched release verifies" bash "$ROOT/scripts/verify-release.sh" "$DIST" "$WORK/release-pub.asc"

fresh() {  # fresh <name> -> copy of the good release to tamper with
  rm -rf "$WORK/$1"; cp -r "$DIST" "$WORK/$1"; echo "$WORK/$1"
}

# 1. Flip one byte in the middle of hello.exe.
T="$(fresh flipped)"
size=$(wc -c < "$T/hello.exe"); off=$((size / 2))
orig=$(dd if="$T/hello.exe" bs=1 skip=$off count=1 2>/dev/null | od -An -tu1 | tr -d ' ')
printf "$(printf '\\%03o' $(( (orig + 1) % 256 )))" | dd of="$T/hello.exe" bs=1 seek=$off conv=notrunc 2>/dev/null
expect_fail "hello.exe with one byte changed is rejected" bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

# 2. Append data to hello.exe (it still runs, but it is not the released file).
T="$(fresh appended)"; echo "malware" >> "$T/hello.exe"
expect_fail "hello.exe with bytes appended is rejected" bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

# 3. Attacker modifies hello.exe AND rewrites SHA256SUMS to match. The signature catches it.
T="$(fresh rehashed)"; echo "malware" >> "$T/hello.exe"
( cd "$T" && sha256sum hello.exe hello-linux-x86_64 > SHA256SUMS )
expect_fail "modified exe with recomputed SHA256SUMS is rejected (bad signature)" \
  bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

# 4. Attacker also re-signs SHA256SUMS, but with their own key.
GNUPGHOME="$EVIL_HOME" gpg --batch --yes --local-user "$EVIL_FPR" \
  --armor --detach-sign --output "$T/SHA256SUMS.asc" "$T/SHA256SUMS"
expect_fail "SHA256SUMS re-signed by an attacker key is rejected" \
  bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

# 5. Attacker hands the user their own public key too; the fingerprint pin catches it.
GNUPGHOME="$EVIL_HOME" gpg --armor --export "$EVIL_FPR" > "$WORK/evil-pub.asc"
expect_fail "attacker's public key is rejected by the fingerprint check" \
  bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/evil-pub.asc"

# 6. Signature file missing or corrupted.
T="$(fresh nosig)"; rm "$T/SHA256SUMS.asc"
expect_fail "release without SHA256SUMS.asc is rejected" bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"
T="$(fresh badsig)"; sed -i '3s/./X/' "$T/SHA256SUMS.asc"
expect_fail "corrupted SHA256SUMS.asc is rejected" bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

# 7. Only one artifact downloaded: still verifiable on its own.
T="$(fresh exeonly)"; rm "$T/hello-linux-x86_64"
expect_pass "downloading only hello.exe still verifies" bash "$ROOT/scripts/verify-release.sh" "$T" "$WORK/release-pub.asc"

summary
