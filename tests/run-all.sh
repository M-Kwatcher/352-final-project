#!/usr/bin/env bash
# Runs every test. Works on Linux, macOS and Git Bash on Windows
# (needs git, gpg, g++ and sha256sum on PATH).
set -uo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status=0
for t in "$dir"/test-*.sh; do
  bash "$t" || status=1
  echo
done
if [ "$status" -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "SOME TESTS FAILED"; fi
exit $status
