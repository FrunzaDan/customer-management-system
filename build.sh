#!/usr/bin/env bash
# Restores, builds, and tests the .NET solution and the SQL database project,
# then installs dependencies, builds, and tests the Angular app.
# Pass --skip-tests to skip both test steps for a faster sanity build.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_SLN="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx"
DB_DIR="$ROOT_DIR/src/DB/CustomerManagement"
DB_PROJ="CustomerManagement.sqlproj"
UI_DIR="$ROOT_DIR/src/UI"

SKIP_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --skip-tests) SKIP_TESTS=1 ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--skip-tests]" >&2
      exit 1
      ;;
  esac
done

echo "==> [1/7] Checking prerequisites"
missing=()
for cmd in dotnet node npm; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "Missing required tool(s): ${missing[*]}" >&2
  echo "  - .NET SDK: https://dotnet.microsoft.com/download" >&2
  echo "  - Node.js (includes npm): https://nodejs.org/" >&2
  exit 1
fi

# global.json pins the .NET SDK. Without a matching one every dotnet command fails with a
# vague "A compatible .NET SDK was not found" (and 'dotnet --version' prints the installed
# SDKs instead of one version), so check up front and say what to install.
if ! sdk_version="$(cd "$ROOT_DIR" && dotnet --version 2>/dev/null)" ||
  [[ ! "$sdk_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*$ ]]; then
  required_sdk="$(sed -nE 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$ROOT_DIR/global.json" | head -1)"
  echo "This repo needs the .NET SDK $required_sdk or a later ${required_sdk%.*}.x (see global.json), and it isn't installed." >&2
  echo "Installed SDKs:" >&2
  dotnet --list-sdks 2>/dev/null | sed 's/^/  /' >&2
  echo "Download: https://dotnet.microsoft.com/download/dotnet/${required_sdk%.*}" >&2
  exit 1
fi

echo "==> [2/7] Restoring .NET solution"
dotnet restore "$API_SLN"

echo "==> [3/7] Building and format-checking .NET solution"
# Warnings fail the build here too, as they do in CI (see Directory.Build.props).
dotnet build "$API_SLN" --no-restore --configuration Debug -warnaserror
dotnet format "$API_SLN" --verify-no-changes --no-restore

echo "==> [4/7] Running .NET tests"
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  echo "    Skipped (--skip-tests)"
else
  # dotnet finds global.json (which selects Microsoft Testing Platform) by walking up
  # from the current directory, so run from the repo root wherever this script was started.
  (cd "$ROOT_DIR" && dotnet test --solution "$API_SLN" --no-build --configuration Debug)
fi

echo "==> [5/7] Building database project"
(
  cd "$DB_DIR"
  dotnet restore "$DB_PROJ"
  dotnet build "$DB_PROJ" --no-restore --configuration Debug
)

echo "==> [6/7] Checking formatting, linting and building Angular app"
(
  cd "$UI_DIR"
  npm ci
  npm run format:check
  npm run lint
  npm run build
)

echo "==> [7/7] Running Angular tests"
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  echo "    Skipped (--skip-tests)"
else
  (
    cd "$UI_DIR"
    npm test -- --watch=false
  )
fi

echo "==> Build complete."
