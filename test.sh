#!/usr/bin/env bash
# Checks and tests everything without a full build: .NET format check and tests, and the Angular app's
# Prettier check, lint and tests. First compiles what changed in the .NET solution (warnings are errors).
# Starts nothing, needs no database. ./build-test.sh is the same after a full build (./build.sh).
# Options: --skip-tests skips only the tests; --build runs ./build.sh first (./build-test.sh does that); -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$ROOT_DIR/scripts/common.sh"
API_SLN="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx"
UI_DIR="$ROOT_DIR/src/UI"

usage() {
  echo "Usage: ./test.sh [--skip-tests]         checks and tests only"
  echo "       ./build-test.sh [--skip-tests]   builds everything first"
  echo "  --skip-tests  skip the tests, keep the other checks"
}

BUILD=0
SKIP_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --build)
      BUILD=1
      SCRIPT_NAME=build-test.sh
      ;;
    --skip-tests) SKIP_TESTS=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# dotnet finds global.json (the pinned SDK, and Microsoft Testing Platform for the tests) by
# walking up from the current directory.
cd "$ROOT_DIR"

if [[ "$BUILD" -eq 1 ]]; then
  step "[1/5] Building everything (build.sh)"
  run_script build.sh
else
  step "[1/5] Compiling what changed in the .NET solution, checking the npm packages" \
    "correct the errors listed above; warnings count as errors."
  need_dotnet_sdk
  need_node_for_angular
  dotnet build "$API_SLN" --configuration Debug -warnaserror
  (cd "$UI_DIR" && npm_packages)
fi

step "[2/5] Format-checking .NET solution" \
  "run: dotnet format src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx (it corrects the files listed above)."
dotnet format "$API_SLN" --verify-no-changes --no-restore

step "[3/5] Running .NET tests" \
  "each failed test is named above, with what it expected and what it got."
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  skipped "--skip-tests"
else
  dotnet test --solution "$API_SLN" --no-build --configuration Debug
fi

step "[4/5] Checking formatting and linting the Angular app" \
  "in src/UI, run: npm run format, then: npm run lint -- --fix. Correct by hand what is left."
(
  cd "$UI_DIR"
  npm run format:check
  npm run lint
)

step "[5/5] Running Angular tests" \
  "each failed test is named above, with what it expected and what it got."
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  skipped "--skip-tests"
else
  (
    cd "$UI_DIR"
    npm test -- --watch=false
  )
fi

if [[ "$SKIP_TESTS" -eq 1 ]]; then
  finish "all checks passed. The tests were skipped (--skip-tests)."
else
  finish "all checks and tests passed."
fi
