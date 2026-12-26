#!/usr/bin/env bash
# Makes the release files in publish/ (git-ignored, replaced on every run). It deploys nothing:
#   publish/api/  the API, Release build; needs the ASP.NET Core runtime
#   publish/db/   the database schema as a .dacpac, for sqlpackage
#   publish/ui/   the Angular production build with its SSR server; needs only Node.js
# Runs the full check (./build-test.sh) first.
# Options: --skip-checks only builds first (./build.sh), without checks or tests; -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_PROJ="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.WebAPI/CustomerManagementSystem.WebAPI.csproj"
API_DLL="CustomerManagementSystem.WebAPI.dll"
API_URL="https://localhost:7145"
DB_DIR="$ROOT_DIR/src/DB/CustomerManagement"
DB_NAME="CustomerManagement"
UI_DIST="$ROOT_DIR/src/UI/dist/customer-management-system"
UI_PORT="4204"
OUT_DIR="$ROOT_DIR/publish"

usage() {
  echo "Usage: $0 [--skip-checks]"
  echo "Makes the release files (API, database schema, UI) in publish/. Deploys nothing."
  echo "  --skip-checks  only build first, without the checks and tests of ./build-test.sh"
}

SKIP_CHECKS=0
for arg in "$@"; do
  case "$arg" in
    -h | --help)
      usage
      exit 0
      ;;
    --skip-checks) SKIP_CHECKS=1 ;;
    *)
      echo "Unknown option: $arg" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# The release is made and checked here, and only then replaces the previous one.
STAGE_DIR="$OUT_DIR/.staging"
trap 'rm -rf "$STAGE_DIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# dotnet finds global.json (the pinned SDK) by walking up from the current directory.
cd "$ROOT_DIR"

if [[ "$SKIP_CHECKS" -eq 1 ]]; then
  echo "==> [1/4] Building everything (build.sh; checks and tests skipped)"
  "$ROOT_DIR/build.sh"
else
  echo "==> [1/4] Running the full check (build-test.sh)"
  "$ROOT_DIR/build-test.sh"
fi

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/db"

echo "==> [2/4] Publishing API"
# No native launcher (UseAppHost), so the output is the same for every operating system.
dotnet publish "$API_PROJ" --configuration Release --no-self-contained -p:UseAppHost=false \
  --output "$STAGE_DIR/api" -warnaserror
# dotnet publish copies every appsettings file it finds. Settings for one environment, and
# certificates or keys, belong to the machine that runs the app, not in a release.
find "$STAGE_DIR/api" -type f \
  \( -iname 'appsettings.*.json' -o -iname '*.pfx' -o -iname '*.key' -o -iname '.env*' \) -delete

echo "==> [3/4] Building database project"
dotnet build "$DB_DIR/$DB_NAME.sqlproj" --configuration Release
cp "$DB_DIR/bin/Release/$DB_NAME.dacpac" "$STAGE_DIR/db/"

echo "==> [4/4] Copying Angular app"
# build.sh has just made it. The server bundle includes its packages, so it needs no node_modules.
cp -R "$UI_DIST" "$STAGE_DIR/ui"

for file in "api/$API_DLL" "db/$DB_NAME.dacpac" ui/server/server.mjs ui/browser/index.csr.html; do
  if [[ ! -s "$STAGE_DIR/$file" ]]; then
    echo "The release is missing $file. The previous one, if any, is unchanged." >&2
    exit 1
  fi
done
for part in api db ui; do
  rm -rf "${OUT_DIR:?}/$part"
  mv "$STAGE_DIR/$part" "$OUT_DIR/$part"
done

cat <<EOF
==> Published to $OUT_DIR

Start it in this order:
  Database  sqlpackage /Action:Publish /SourceFile:"$OUT_DIR/db/$DB_NAME.dacpac" /TargetConnectionString:"<connection string>"
  API       cd "$OUT_DIR/api" && ConnectionStrings__Docker="<connection string>" ASPNETCORE_URLS=$API_URL dotnet $API_DLL
  UI        PORT=$UI_PORT NG_ALLOWED_HOSTS=localhost,127.0.0.1 node "$OUT_DIR/ui/server/server.mjs"

Configuration:
  - An environment variable overrides any setting in api/appsettings.json: Section__Key (two underscores).
    The passwords and keys in that file are for local development only: override every one of them.
  - Settings for one environment (appsettings.<Environment>.json) are left out on purpose.
  - The UI calls the API at the address in src/UI/src/environments/environment.ts, fixed when it is built.
EOF
