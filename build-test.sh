#!/usr/bin/env bash
# The full check: builds everything (./build.sh), then runs every check and test (./test.sh).
# Starts nothing, needs no database.
# Options: --skip-tests skips only the tests; -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# test.sh checks the options first, then runs build.sh because of --build.
exec "$ROOT_DIR/test.sh" --build "$@"
