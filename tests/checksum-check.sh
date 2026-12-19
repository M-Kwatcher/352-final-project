#!/usr/bin/env bash
# checksum-check.sh - compute the SHA-256 checksum of a release's hello.exe and
# compare it with the entry in that release's SHA256SUMS. With --modify, append
# data to hello.exe first to show that the checksum no longer matches.
#
# No private key is needed. If gpg is installed it also checks the signature
# on SHA256SUMS with the public key in keys/release-signing-key.asc.
#
# Usage:
#   bash tests/checksum-check.sh                       # latest release, unmodified
#   bash tests/checksum-check.sh -t v1.0.2             # a specific release
#   bash tests/checksum-check.sh --modify              # append default text, then check
#   bash tests/checksum-check.sh --modify "any text"   # append your own text
#   bash tests/checksum-check.sh -d ~/Downloads/rel    # use files already downloaded
#
# Exit status: 0 = checksum matches, 1 = mismatch, 2 = could not get the files.
set -uo pipefail

REPO="M-Kwatcher/352-final-project"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY="$ROOT/keys/release-signing-key.asc"
RELEASE_FPR="B948D1790609CE4412CC4D98CF1381A95D262529"
TAG="latest"; SRC_DIR=""; MODIFY=0; DATA=""

usage() { sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
while [ $# -gt 0 ]; do
  case "$1" in
    -t|--tag)    TAG="${2:?missing tag}"; shift 2 ;;
    -d|--dir)    SRC_DIR="${2:?missing folder}"; shift 2 ;;
    -m|--modify) MODIFY=1
                 if [ $# -gt 1 ] && [ "${2#-}" = "$2" ]; then DATA="$2"; shift; fi
                 shift ;;
    -h|--help)   usage 0 ;;
    *)           echo "Unknown option: $1" >&2; usage 2 ;;
  esac
done
[ -n "$DATA" ] || DATA="modified by ${USER:-${USERNAME:-someone}} at $(date)"

if [ -t 1 ]; then G=$'\033[32m'; Rd=$'\033[31m'; B=$'\033[1m'; N=$'\033[0m'; else G=""; Rd=""; B=""; N=""; fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ---- 1. Get hello.exe, SHA256SUMS (and SHA256SUMS.asc if available) --------
if [ -n "$SRC_DIR" ]; then
  for f in hello.exe SHA256SUMS; do
    [ -f "$SRC_DIR/$f" ] || { echo "$SRC_DIR/$f not found." >&2; exit 2; }
  done
  cp "$SRC_DIR/hello.exe" "$SRC_DIR/SHA256SUMS" "$WORK/"
  [ -f "$SRC_DIR/SHA256SUMS.asc" ] && cp "$SRC_DIR/SHA256SUMS.asc" "$WORK/"
  echo "Using release files from $SRC_DIR"
else
  if [ "$TAG" = "latest" ]; then base="https://github.com/$REPO/releases/latest/download"
  else base="https://github.com/$REPO/releases/download/$TAG"; fi
  echo "Downloading hello.exe and SHA256SUMS from the $TAG release..."
  got=0
  if command -v gh >/dev/null 2>&1; then
    gh_tag=(); [ "$TAG" != "latest" ] && gh_tag=("$TAG")
    gh release download "${gh_tag[@]}" --repo "$REPO" --dir "$WORK" --clobber \
      --pattern hello.exe --pattern SHA256SUMS --pattern SHA256SUMS.asc >/dev/null 2>&1 && got=1
  fi
  if [ "$got" -eq 0 ]; then
    for f in hello.exe SHA256SUMS; do
      curl -fsSL -o "$WORK/$f" "$base/$f" || {
        echo "Could not download $f from $base." >&2
        echo "If the repo is private, sign in with 'gh auth login', or download the files" >&2
        echo "from https://github.com/$REPO/releases and run with -d <folder>." >&2
        exit 2
      }
    done
    curl -fsSL -o "$WORK/SHA256SUMS.asc" "$base/SHA256SUMS.asc" 2>/dev/null || rm -f "$WORK/SHA256SUMS.asc"
  fi
fi

# ---- 2. Optional: check the signature on SHA256SUMS (public key only) -------
if command -v gpg >/dev/null 2>&1 && [ -f "$WORK/SHA256SUMS.asc" ] && [ -f "$KEY" ]; then
  export GNUPGHOME="$WORK/gnupg"; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
  gpg --batch --quiet --import "$KEY" 2>/dev/null
  if gpg --batch --status-fd 1 --verify "$WORK/SHA256SUMS.asc" "$WORK/SHA256SUMS" 2>/dev/null \
       | grep -q "VALIDSIG .* $RELEASE_FPR$"; then
    echo "${G}Signature on SHA256SUMS is valid${N} (release key $RELEASE_FPR), so its checksums can be trusted."
  else
    echo "${Rd}WARNING: SHA256SUMS.asc is not a valid signature by the release key.${N}"
  fi
  gpgconf --kill gpg-agent >/dev/null 2>&1 || true
else
  echo "(Skipping signature check: needs gpg, SHA256SUMS.asc and keys/release-signing-key.asc.)"
fi

# ---- 3. Optionally modify hello.exe -------------------------------------------
EXE="$WORK/hello.exe"
size_before=$(wc -c < "$EXE" | tr -d ' ')
if [ "$MODIFY" -eq 1 ]; then
  printf '%s' "$DATA" >> "$EXE"
  size_after=$(wc -c < "$EXE" | tr -d ' ')
  echo
  echo "${B}Modified hello.exe${N}: appended \"$DATA\""
  echo "  size: $size_before -> $size_after bytes ($((size_after - size_before)) bytes added)"
fi

# ---- 4. Compute and compare ----------------------------------------------------
expected="$(awk '$2 == "hello.exe" || $2 == "*hello.exe" {print $1}' "$WORK/SHA256SUMS")"
[ -n "$expected" ] || { echo "hello.exe is not listed in SHA256SUMS." >&2; exit 2; }
actual="$(sha256sum "$EXE" | awk '{print $1}')"

echo
echo "SHA256SUMS entry for hello.exe : $expected"
echo "Computed SHA-256 of hello.exe  : $actual"
echo
if [ "$expected" = "$actual" ]; then
  echo "${G}${B}MATCH${N}: hello.exe is exactly the file the release published."
  exit 0
else
  echo "${Rd}${B}MISMATCH${N}: hello.exe is not the released file. Do not run it."
  exit 1
fi
