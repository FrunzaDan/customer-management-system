#!/usr/bin/env bash
# Builds everything without checks or tests: the .NET solution (warnings are errors), the SQL
# database project, and the Angular app (npm ci, then the production build in src/UI/dist).
# Starts nothing. ./build-test.sh runs this, then every check and test.
# Options: -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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

echo "==> [1/5] Checking prerequisites"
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
if ! sdk_version="$(dotnet --version 2>/dev/null)" ||
  [[ ! "$sdk_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*$ ]]; then
  required_sdk="$(sed -nE 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$ROOT_DIR/global.json" | head -1)"
  echo "This repo needs the .NET SDK $required_sdk or a later ${required_sdk%.*}.x (see global.json), and it isn't installed." >&2
  echo "Installed SDKs:" >&2
  dotnet --list-sdks 2>/dev/null | sed 's/^/  /' >&2
  echo "Download: https://dotnet.microsoft.com/download/dotnet/${required_sdk%.*}" >&2
  exit 1
fi

echo "==> [2/5] Restoring .NET solution"
dotnet restore "$API_SLN"

echo "==> [3/5] Building .NET solution"
# Warnings fail the build (Directory.Build.props does the same when CI=true).
dotnet build "$API_SLN" --no-restore --configuration Debug -warnaserror

echo "==> [4/5] Building database project"
(
  cd "$DB_DIR"
  dotnet restore "$DB_PROJ"
  dotnet build "$DB_PROJ" --no-restore --configuration Debug
)

echo "==> [5/5] Installing dependencies and building the Angular app"
(
  cd "$UI_DIR"
  npm ci
  npm run build
)

echo "==> Build complete."
