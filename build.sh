#!/usr/bin/env bash
# Builds everything without checks or tests: the .NET solution (warnings are errors), the SQL
# database project, and the Angular app (npm ci, then the production build in src/UI/dist).
# Starts nothing. ./build-test.sh runs this, then every check and test.
# Options: -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$ROOT_DIR/scripts/common.sh"
API_SLN="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx"
DB_DIR="$ROOT_DIR/src/DB/CustomerManagement"
DB_PROJ="CustomerManagement.sqlproj"
UI_DIR="$ROOT_DIR/src/UI"

usage() {
  echo "Usage: $0"
  echo "Builds the API, the database project and the Angular app. Checks and tests: ./build-test.sh"
}

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      usage
      exit 0
      ;;
    --skip-tests)
      echo "build.sh only builds, so it has no tests to skip. Use: ./build-test.sh --skip-tests" >&2
      exit 1
      ;;
    *)
      echo "Unknown option: $arg" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# dotnet finds global.json (the pinned SDK) by walking up from the current directory.
cd "$ROOT_DIR"

step "[1/5] Checking prerequisites"
need_dotnet_sdk
need_node_for_angular

step "[2/5] Restoring .NET solution" \
  "usually this is the internet connection: check it."
dotnet restore "$API_SLN"

step "[3/5] Building .NET solution" \
  "correct the errors listed above; warnings count as errors."
# Warnings fail the build (Directory.Build.props does the same when CI=true).
dotnet build "$API_SLN" --no-restore --configuration Debug -warnaserror

step "[4/5] Building database project" \
  "correct the errors listed above."
(
  cd "$DB_DIR"
  dotnet restore "$DB_PROJ"
  dotnet build "$DB_PROJ" --no-restore --configuration Debug
)

step "[5/5] Installing dependencies and building the Angular app" \
  "for a network error check the internet connection; otherwise correct the errors listed above."
(
  cd "$UI_DIR"
  npm ci
  npm run build
)

finish "everything is built." "./run.sh starts the app, ./test.sh checks and tests it"
