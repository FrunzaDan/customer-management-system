#!/usr/bin/env bash
# The full check: builds everything (./build.sh), then checks and tests it: .NET format check and
# tests, and the Angular app's Prettier check, lint and tests. Starts nothing, needs no database.
# Options: --skip-tests skips only the .NET and Angular tests; -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_SLN="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx"
UI_DIR="$ROOT_DIR/src/UI"

usage() {
  echo "Usage: $0 [--skip-tests]"
  echo "Builds everything (./build.sh), then runs the format checks, lint and every test."
  echo "  --skip-tests  skip the .NET and Angular tests, keep the other checks"
}

SKIP_TESTS=0
for arg in "$@"; do
  case "$arg" in
    -h | --help)
      usage
      exit 0
      ;;
    --skip-tests) SKIP_TESTS=1 ;;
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

echo "==> [1/5] Building everything (build.sh)"
"$ROOT_DIR/build.sh"

echo "==> [2/5] Format-checking .NET solution"
dotnet format "$API_SLN" --verify-no-changes --no-restore

echo "==> [3/5] Running .NET tests"
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  echo "    Skipped (--skip-tests)"
else
  dotnet test --solution "$API_SLN" --no-build --configuration Debug
fi

echo "==> [4/5] Checking formatting and linting the Angular app"
(
  cd "$UI_DIR"
  npm run format:check
  npm run lint
)

echo "==> [5/5] Running Angular tests"
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  echo "    Skipped (--skip-tests)"
else
  (
    cd "$UI_DIR"
    npm test -- --watch=false
  )
fi

echo "==> Build and tests complete."
