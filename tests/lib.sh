# Shared helpers for the test scripts. Source, do not run.
# shellcheck shell=bash

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASSED=0
FAILED=0

GREEN=$'\033[32m'; RED=$'\033[31m'; RESET=$'\033[0m'
if [ ! -t 1 ]; then GREEN=""; RED=""; RESET=""; fi

# expect_pass "description" command args...   -> the command must succeed
expect_pass() {
  local name="$1"; shift
  local out
  if out="$("$@" 2>&1)"; then
    echo "${GREEN}PASS${RESET} $name"; PASSED=$((PASSED + 1))
  else
    echo "${RED}FAIL${RESET} $name (expected success)"; echo "$out" | sed 's/^/    /'
    FAILED=$((FAILED + 1))
  fi
}

# expect_fail "description" command args...   -> the command must be REJECTED
expect_fail() {
  local name="$1"; shift
  local out
  if out="$("$@" 2>&1)"; then
    echo "${RED}FAIL${RESET} $name (expected rejection, but it was accepted)"; echo "$out" | sed 's/^/    /'
    FAILED=$((FAILED + 1))
  else
    echo "${GREEN}PASS${RESET} $name"
    echo "$out" | grep -E 'error|FAIL|BAD' | head -n 2 | sed 's/^/    rejected: /'
    PASSED=$((PASSED + 1))
  fi
}

summary() {
  echo
  echo "$PASSED passed, $FAILED failed"
  [ "$FAILED" -eq 0 ]
}

# new_key <gnupghome> <name>  -> creates a throwaway, passphrase-less signing key
# and prints its fingerprint. Never use these keys for anything real.
new_key() {
  local home="$1" name="$2"
  mkdir -p "$home"; chmod 700 "$home"
  GNUPGHOME="$home" gpg --batch --quiet --passphrase '' \
    --quick-gen-key "$name <${name// /-}@example.invalid>" ed25519 sign never 2>/dev/null
  GNUPGHOME="$home" gpg --batch --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}'
}

# Temporary work area, removed on exit.
WORK="$(mktemp -d)"
cleanup() {
  for h in "$WORK"/gpg-*; do
    [ -d "$h" ] && GNUPGHOME="$h" gpgconf --kill gpg-agent >/dev/null 2>&1 || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT
