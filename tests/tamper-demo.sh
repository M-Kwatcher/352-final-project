#!/usr/bin/env bash
# tamper-demo.sh - demonstrate on a REAL published release that modifying
# hello.exe produces a checksum that no longer matches the signed SHA256SUMS.
#
# Usage:
#   tests/tamper-demo.sh              # download the latest release from GitHub
#   tests/tamper-demo.sh v1.0.1       # download a specific tag
#   tests/tamper-demo.sh path/to/dir  # use assets you already downloaded
#
# Works in Git Bash on Windows, Linux and macOS (needs curl, gpg, sha256sum).
# If the repository is private, download the assets by hand (or with
# `gh release download <tag>`) and pass the folder instead.
set -euo pipefail

REPO="M-Kwatcher/352-final-project"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFY="$ROOT/scripts/verify-release.sh"
ARG="${1:-latest}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

hr() { printf '\n==== %s ====\n' "$*"; }
expected_hash() { awk -v f="$2" '$2 == f || $2 == "*"f {print $1}' "$1/SHA256SUMS"; }
actual_hash()   { sha256sum "$1" | awk '{print $1}'; }

ORIG="$WORK/original"; mkdir -p "$ORIG"
if [ -d "$ARG" ]; then
  cp "$ARG"/SHA256SUMS "$ARG"/SHA256SUMS.asc "$ARG"/hello.exe "$ORIG"/
  echo "Using release assets from $ARG"
else
  if [ "$ARG" = "latest" ]; then base="https://github.com/$REPO/releases/latest/download"
  else base="https://github.com/$REPO/releases/download/$ARG"; fi
  echo "Downloading release assets from $base"
  for f in hello.exe SHA256SUMS SHA256SUMS.asc; do
    curl -fsSL -o "$ORIG/$f" "$base/$f" || {
      echo "Could not download $f. If the repo is private, download the assets and pass the folder." >&2
      exit 2
    }
  done
fi

hr "1. The untouched download"
echo "SHA256SUMS says : $(expected_hash "$ORIG" hello.exe)"
echo "hello.exe hashes: $(actual_hash "$ORIG/hello.exe")"
bash "$VERIFY" "$ORIG" || { echo "Original release did not verify, so the demo cannot continue." >&2; exit 1; }

hr "2. Change ONE byte of hello.exe"
T="$WORK/tampered"; cp -r "$ORIG" "$T"
size=$(wc -c < "$T/hello.exe"); off=$((size / 2))
orig=$(dd if="$T/hello.exe" bs=1 skip=$off count=1 2>/dev/null | od -An -tu1 | tr -d ' ')
new=$(( (orig + 1) % 256 ))
printf "$(printf '\\%03o' "$new")" | dd of="$T/hello.exe" bs=1 seek=$off conv=notrunc 2>/dev/null
echo "Byte at offset $off changed from $orig to $new (file size still $size bytes)."
exp="$(expected_hash "$T" hello.exe)"; act="$(actual_hash "$T/hello.exe")"
echo "SHA256SUMS says : $exp"
echo "hello.exe hashes: $act"
if [ "$exp" = "$act" ]; then echo "UNEXPECTED: hashes still match" >&2; exit 1; fi
echo "-> The hashes differ: the modification is detected."
if bash "$VERIFY" "$T"; then echo "UNEXPECTED: tampered file verified" >&2; exit 1; fi

hr "3. Attacker also rewrites SHA256SUMS to match the modified exe"
( cd "$T" && sha256sum hello.exe > SHA256SUMS )
echo "SHA256SUMS now says: $(expected_hash "$T" hello.exe)"
echo "-> The hashes match, but SHA256SUMS.asc was made for the ORIGINAL SHA256SUMS:"
if bash "$VERIFY" "$T"; then echo "UNEXPECTED: forged SHA256SUMS verified" >&2; exit 1; fi

hr "Result"
echo "DEMO PASSED: the real release verifies, and both kinds of tampering are rejected."
echo "Without the release private key (kept only in GitHub secrets) an attacker cannot"
echo "produce a SHA256SUMS.asc that matches a modified executable."
