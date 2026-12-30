#!/usr/bin/env bash
# Makes the release files in output/ (git-ignored, replaced on every run). It deploys nothing:
#   output/api/  the API, Release build; needs the ASP.NET Core runtime
#   output/db/   the database schema as a .dacpac, for sqlpackage
#   output/ui/   the Angular production build with its SSR server; needs only Node.js
# Builds everything first (./build.sh). It runs no checks or tests: for those, run
# ./build-test.sh first. Options: -h, --help.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$ROOT_DIR/scripts/common.sh"
API_PROJ="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.WebAPI/CustomerManagementSystem.WebAPI.csproj"
API_DLL="CustomerManagementSystem.WebAPI.dll"
API_URL="https://localhost:7145"
DB_DIR="$ROOT_DIR/src/DB/CustomerManagement"
DB_NAME="CustomerManagement"
UI_DIST="$ROOT_DIR/src/UI/dist/customer-management-system"
UI_PORT="4204"
OUT_DIR="$ROOT_DIR/output"

usage() {
  echo "Usage: $0   (checks and tests: ./build-test.sh)"
  echo "Makes the release files (API, database schema, UI) in output/. Deploys nothing."
}

for arg in "$@"; do
  case "$arg" in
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

# The release is made and checked here, and only then replaces the previous one.
STAGE_DIR="$OUT_DIR/.staging"
cleanup() { rm -rf "$STAGE_DIR"; }

# dotnet finds global.json (the pinned SDK) by walking up from the current directory.
cd "$ROOT_DIR"

step "[1/4] Building everything (build.sh)"
run_script build.sh

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/db"

step "[2/4] Publishing API"
# No native launcher (UseAppHost), so the output is the same for every operating system.
dotnet publish "$API_PROJ" --configuration Release --no-self-contained -p:UseAppHost=false \
  --output "$STAGE_DIR/api" -warnaserror
# dotnet publish copies every appsettings file it finds. Settings for one environment, and
# certificates or keys, belong to the machine that runs the app, not in a release.
find "$STAGE_DIR/api" -type f \
  \( -iname 'appsettings.*.json' -o -iname '*.pfx' -o -iname '*.key' -o -iname '.env*' \) -delete

step "[3/4] Building database project" \
  "correct the errors listed above."
dotnet build "$DB_DIR/$DB_NAME.sqlproj" --configuration Release
cp "$DB_DIR/bin/Release/$DB_NAME.dacpac" "$STAGE_DIR/db/"

step "[4/4] Copying Angular app"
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

finish "the release files (api, db, ui) are in $OUT_DIR"
cat <<EOF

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
