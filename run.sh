#!/usr/bin/env bash
# Starts the local dev environment: makes sure the Azure SQL Edge Docker container
# is up, waits for it to accept connections, deploys the DB schema, then starts
# the API (in the background) and the Angular dev server (in the foreground).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_PROJ_DIR="$ROOT_DIR/src/API/CustomerManagementSystemApi/CustomerManagementSystem.WebAPI"
API_PROJ="$API_PROJ_DIR/CustomerManagementSystem.WebAPI.csproj"
API_LAUNCH_PROFILE="https"
API_LAUNCH_SETTINGS="$API_PROJ_DIR/Properties/launchSettings.json"
DB_DIR="$ROOT_DIR/src/DB/CustomerManagement"
DB_PROJ="CustomerManagement.sqlproj"
DB_DACPAC="$DB_DIR/bin/Debug/CustomerManagement.dacpac"
UI_DIR="$ROOT_DIR/src/UI"
RUN_DIR="$ROOT_DIR/.run"

SQL_IMAGE="${SQL_IMAGE:-mcr.microsoft.com/azure-sql-edge}"
SQL_CONTAINER_NAME="${SQL_CONTAINER_NAME:-sqlserver}"
SQL_SA_PASSWORD="${SQL_SA_PASSWORD:-MyStrongPassw0rd?}"
SQL_PORT="${SQL_PORT:-1433}"
# linux/arm64 only matches Apple Silicon; everything else (Linux amd64, Intel Mac) needs
# linux/amd64, or the container either fails outright or silently falls back to slow QEMU
# emulation with no explanation. SQL_PLATFORM still overrides either default if set.
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  SQL_PLATFORM="${SQL_PLATFORM:-linux/arm64}"
else
  SQL_PLATFORM="${SQL_PLATFORM:-linux/amd64}"
fi
SQL_DATABASE="${SQL_DATABASE:-CustomerManagement}"

# Default falls back to the "https" launch profile's applicationUrl (stripped of the
# trailing ";" ASP.NET appends when multiple URLs are configured) so the script doesn't
# silently poll the wrong port if the profile is ever changed; set API_URL yourself to
# override either.
DEFAULT_API_URL="https://localhost:7145"
if [[ -z "${API_URL:-}" ]] && [[ -f "$API_LAUNCH_SETTINGS" ]]; then
  DEFAULT_API_URL="$(sed -nE 's/.*"applicationUrl"[[:space:]]*:[[:space:]]*"(https:\/\/[^";]*).*/\1/p' "$API_LAUNCH_SETTINGS" | head -1)"
  DEFAULT_API_URL="${DEFAULT_API_URL:-https://localhost:7145}"
fi
API_URL="${API_URL:-$DEFAULT_API_URL}"
API_PORT="${API_URL##*:}"
API_PORT="${API_PORT%%/*}"
# The dev server port from angular.json ("serve" options), 4200 being Angular's default.
UI_PORT="$(sed -nE 's/.*"port"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' "$UI_DIR/angular.json" 2>/dev/null | head -1 || true)"
UI_PORT="${UI_PORT:-4200}"
API_LOG="$RUN_DIR/api.log"
API_PID=""

cleanup() {
  if [[ -n "$API_PID" ]] && kill -0 "$API_PID" 2>/dev/null; then
    echo "==> Stopping API (pid $API_PID)"
    kill "$API_PID" 2>/dev/null || true
    wait "$API_PID" 2>/dev/null || true
  fi
}
# HUP too: closing the terminal window must not leave the API running in the background.
trap cleanup EXIT INT TERM HUP

# Pure-bash TCP probe (no nc/lsof dependency) so a stale process left over from a
# crashed previous run, or an unrelated service, fails fast with a clear message
# instead of a confusing error from deep inside docker/dotnet. Both loopback addresses:
# Kestrel listens on 127.0.0.1 and ::1, but the Angular dev server only on ::1.
port_in_use() {
  local host
  for host in 127.0.0.1 ::1; do
    if (exec 3<>"/dev/tcp/$host/$1") 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

# Lists what is listening on a port, so an error can say what to stop.
port_owner() {
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 { print "    pid " $2 " (" $1 ")" }' | sort -u
  fi
}

fail_port_in_use() {
  echo "Port $1 (needed for the $2) is already in use by:" >&2
  port_owner "$1" >&2
  echo "Usually that's a leftover from an earlier run.sh: stop it with 'kill <pid>' and re-run." >&2
  echo "If something else needs that port, stop it first." >&2
  exit 1
}

# Shows the end of a log, so a failure explains itself without opening the file.
show_log_tail() {
  echo "---- last lines of $1 ----" >&2
  tail -n "${2:-20}" "$1" >&2 || true
  echo "---- full log: $1 ----" >&2
}

# The SA password the existing container was created with (empty if it has none set).
container_sa_password() {
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$SQL_CONTAINER_NAME" 2>/dev/null |
    sed -nE 's/^(MSSQL_SA_PASSWORD|SA_PASSWORD)=//p' | head -1
}

fail_sa_password() {
  echo "SQL Server in the '$SQL_CONTAINER_NAME' container doesn't accept the SA password this script uses." >&2
  echo "The container was probably created with a different password, e.g. by another project." >&2
  echo "Fix it one of two ways:" >&2
  echo "  - Re-run with the container's password:  SQL_SA_PASSWORD='<its password>' ./run.sh" >&2
  echo "  - Or recreate the container. This deletes its databases, including the sibling apps' ones:" >&2
  echo "      docker rm -f $SQL_CONTAINER_NAME && ./run.sh" >&2
  exit 1
}

echo "==> [1/7] Checking prerequisites"
missing=()
for cmd in dotnet node npm docker curl; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "Missing required tool(s): ${missing[*]}" >&2
  echo "  - .NET SDK: https://dotnet.microsoft.com/download" >&2
  echo "  - Node.js (includes npm): https://nodejs.org/" >&2
  echo "  - Docker Desktop: https://www.docker.com/products/docker-desktop/" >&2
  echo "  - curl: install via your OS package manager" >&2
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

# Checked now rather than at their own steps, so a leftover from an earlier run fails in
# seconds instead of after the database deploy.
if port_in_use "$API_PORT"; then
  fail_port_in_use "$API_PORT" "API"
fi
if port_in_use "$UI_PORT"; then
  fail_port_in_use "$UI_PORT" "Angular dev server"
fi

# The API only listens on HTTPS; without a trusted dev certificate the browser refuses
# its calls before they ever reach it.
if ! dotnet dev-certs https --check --trust >/dev/null 2>&1; then
  echo "The ASP.NET Core HTTPS development certificate is missing or not trusted." >&2
  echo "Run 'dotnet dev-certs https --trust' once, then re-run this script." >&2
  exit 1
fi

echo "==> [2/7] Checking Docker"
if ! docker info >/dev/null 2>&1; then
  echo "    Docker daemon is not running."
  if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "    Starting Docker Desktop..."
    if ! open -a Docker 2>/dev/null; then
      echo "Couldn't start Docker Desktop. Is it installed? https://www.docker.com/products/docker-desktop/" >&2
      exit 1
    fi
  else
    echo "    Please start Docker manually and re-run this script." >&2
    exit 1
  fi

  echo -n "    Waiting for Docker to be ready"
  for _ in $(seq 1 60); do
    if docker info >/dev/null 2>&1; then
      echo
      break
    fi
    echo -n "."
    sleep 2
  done

  if ! docker info >/dev/null 2>&1; then
    echo "Docker did not become ready within 2 minutes." >&2
    echo "Open Docker Desktop, wait until it says it's running, then re-run this script." >&2
    exit 1
  fi
fi
echo "    Docker is running."

echo "==> [3/7] Checking SQL Server container ('$SQL_CONTAINER_NAME')"
if container_state=$(docker inspect -f '{{.State.Running}}' "$SQL_CONTAINER_NAME" 2>/dev/null); then
  # The container is shared with the sibling apps; if one of them created it with another
  # password, every deploy attempt below would fail the same way for minutes.
  existing_password="$(container_sa_password)"
  if [[ -n "$existing_password" && "$existing_password" != "$SQL_SA_PASSWORD" ]]; then
    fail_sa_password
  fi
  if [[ "$container_state" == "true" ]]; then
    echo "    Container already running."
  else
    echo "    Container exists but is stopped, starting it..."
    if ! start_error="$(docker start "$SQL_CONTAINER_NAME" 2>&1 >/dev/null)"; then
      echo "Couldn't start the '$SQL_CONTAINER_NAME' container:" >&2
      echo "  $start_error" >&2
      if [[ "$start_error" == *"already allocated"* || "$start_error" == *"address already in use"* ]]; then
        echo "Port $SQL_PORT is taken. Other containers publishing it:" >&2
        docker ps --filter "publish=$SQL_PORT" --format '    {{.Names}} ({{.Image}})' >&2
        port_owner "$SQL_PORT" >&2
        echo "Stop that ('docker stop <name>', or quit the local SQL Server), then re-run." >&2
      fi
      exit 1
    fi
  fi
else
  if port_in_use "$SQL_PORT"; then
    echo "Port $SQL_PORT is already in use by something other than the '$SQL_CONTAINER_NAME' container:" >&2
    docker ps --filter "publish=$SQL_PORT" --format '    container {{.Names}} ({{.Image}})' >&2
    port_owner "$SQL_PORT" >&2
    echo "Stop whatever is using it, or set SQL_PORT to a different port and re-run." >&2
    exit 1
  fi
  echo "    Container not found, pulling image and creating it..."
  if ! docker pull --platform "$SQL_PLATFORM" "$SQL_IMAGE"; then
    echo "Couldn't download $SQL_IMAGE. Check your internet connection and that Docker can reach mcr.microsoft.com, then re-run." >&2
    exit 1
  fi
  if ! docker run \
    -e "ACCEPT_EULA=1" \
    -e "MSSQL_SA_PASSWORD=$SQL_SA_PASSWORD" \
    -p "$SQL_PORT:1433" \
    --name "$SQL_CONTAINER_NAME" \
    --platform "$SQL_PLATFORM" \
    -d "$SQL_IMAGE" >/dev/null; then
    echo "Couldn't create the '$SQL_CONTAINER_NAME' container (Docker's error is above)." >&2
    exit 1
  fi
fi

mkdir -p "$RUN_DIR"

echo "==> [4/7] Preparing database tooling"
# Pinned to a version known to run against .NET runtimes commonly installed on this
# machine; the latest sqlpackage release can require a newer runtime patch than what's
# available, which fails at launch (not something a "wait longer" fix helps with).
SQLPACKAGE_VERSION="170.3.93"
if ! command -v sqlpackage >/dev/null 2>&1; then
  export PATH="$PATH:$HOME/.dotnet/tools"
fi
if command -v sqlpackage >/dev/null 2>&1 && ! sqlpackage /Version >/dev/null 2>&1; then
  echo "    Installed sqlpackage can't run on this machine's .NET runtime, reinstalling a compatible version..."
  dotnet tool uninstall -g microsoft.sqlpackage >/dev/null 2>&1 || true
fi
if ! command -v sqlpackage >/dev/null 2>&1; then
  echo "    sqlpackage not found, installing as a global dotnet tool..."
  if ! dotnet tool install -g microsoft.sqlpackage --version "$SQLPACKAGE_VERSION"; then
    echo "Couldn't install sqlpackage $SQLPACKAGE_VERSION. It downloads from nuget.org, so check your internet connection." >&2
    exit 1
  fi
fi

if ! (cd "$DB_DIR" && dotnet build "$DB_PROJ" --configuration Debug); then
  echo "The database project ($DB_PROJ) failed to build; the SQL error is above." >&2
  exit 1
fi

echo "==> [5/7] Deploying database schema (retrying until SQL Server accepts connections)"
# Azure SQL Edge doesn't ship sqlcmd/mssql-tools inside the container, so instead of
# probing readiness separately, we retry the real publish (the actual connection the
# API will use) until it succeeds.
TARGET_CONN="Server=localhost,$SQL_PORT;Database=$SQL_DATABASE;User Id=sa;Password=$SQL_SA_PASSWORD;Encrypt=True;TrustServerCertificate=True"
PUBLISH_LOG="$RUN_DIR/sqlpackage.log"

published=0
elapsed=0
max_elapsed=180
echo -n "    "
while [[ "$elapsed" -lt "$max_elapsed" ]]; do
  # BlockOnPossibleDataLoss:false — this is a local, disposable dev DB we actively iterate
  # schema on; SSDT's default guard refuses any table rebuild (e.g. adding a PRIMARY KEY)
  # against a table that already has rows, even when the rebuild is actually safe (as it is
  # here), which otherwise makes every retry below fail identically for the full timeout
  # instead of just succeeding.
  if sqlpackage /Action:Publish /SourceFile:"$DB_DACPAC" /TargetConnectionString:"$TARGET_CONN" \
    /p:BlockOnPossibleDataLoss=false >"$PUBLISH_LOG" 2>&1; then
    published=1
    break
  fi
  # Waiting longer can't fix these two, so stop now instead of after the full timeout.
  if [[ "$(docker inspect -f '{{.State.Running}}' "$SQL_CONTAINER_NAME" 2>/dev/null)" != "true" ]]; then
    echo
    echo "The '$SQL_CONTAINER_NAME' container stopped while SQL Server was starting. Its last log lines:" >&2
    docker logs --tail 25 "$SQL_CONTAINER_NAME" >&2 2>&1 || true
    echo "Common causes: Docker Desktop has less than 2 GB of memory (Settings > Resources)," >&2
    echo "or the image doesn't match this CPU (SQL_PLATFORM is $SQL_PLATFORM)." >&2
    echo "Fix it, then re-run; the script starts the container again." >&2
    exit 1
  fi
  # A wrong password. While SQL Server upgrades its system databases on first start it also
  # refuses logins, but says why ("Reason: Server is in script upgrade mode"), so that
  # keeps waiting.
  if grep -q "Login failed for user 'sa'" "$PUBLISH_LOG" && ! grep -qiE "Reason: Server is|upgrade mode|recovery" "$PUBLISH_LOG"; then
    echo
    fail_sa_password
  fi
  # Base delay plus random jitter so retries aren't in lockstep and the wait is
  # visible instead of looking hung.
  delay=$(( 3 + RANDOM % 4 ))
  echo -n "."
  sleep "$delay"
  elapsed=$(( elapsed + delay ))
done
echo

if [[ "$published" -ne 1 ]]; then
  echo "Failed to publish the database schema within ${max_elapsed}s." >&2
  show_log_tail "$PUBLISH_LOG"
  if grep -qiE "network-related|not accessible|connection refused" "$PUBLISH_LOG"; then
    echo "SQL Server never accepted connections on port $SQL_PORT. Check the container with:" >&2
    echo "  docker logs --tail 50 $SQL_CONTAINER_NAME" >&2
  else
    echo "SQL Server answered but the deploy failed: the error above says why (often a schema change)." >&2
  fi
  exit 1
fi
echo "    Database schema is up to date."

echo "==> [6/7] Starting API"
# Checked in step 1 too; this catches something that took the port during the deploy.
if port_in_use "$API_PORT"; then
  fail_port_in_use "$API_PORT" "API"
fi

: >"$API_LOG"

# ConnectionStrings__Docker points the API at the container started above, even when SQL_PORT or
# SQL_SA_PASSWORD differ from appsettings.json.
ASPNETCORE_ENVIRONMENT=Development ConnectionStrings__Docker="$TARGET_CONN" dotnet run --project "$API_PROJ" --launch-profile "$API_LAUNCH_PROFILE" >"$API_LOG" 2>&1 &
API_PID=$!
echo "    API starting in background (pid $API_PID), logs: $API_LOG"

echo -n "    Waiting for API to come up"
api_ready=0
for _ in $(seq 1 30); do
  if curl -sk "$API_URL/health" >/dev/null 2>&1; then
    echo
    api_ready=1
    break
  fi
  echo -n "."
  sleep 2
done

if ! kill -0 "$API_PID" 2>/dev/null; then
  echo
  echo "The API stopped while starting." >&2
  show_log_tail "$API_LOG" 25
  exit 1
fi

if [[ "$api_ready" -ne 1 ]]; then
  echo
  echo "The API did not answer at $API_URL/health within 60s." >&2
  show_log_tail "$API_LOG" 25
  exit 1
fi

echo "    API is up at $API_URL (Swagger UI: $API_URL/swagger)"

# The Angular app runs server-side rendering, and guarded routes make a real fetch()
# call to the API from Node during SSR. Node's fetch validates TLS certs against its
# own CA store, which doesn't include the ASP.NET Core dev cert even when it's trusted
# at the OS level (e.g. via `dotnet dev-certs https --trust`) — that trust lives in the
# per-user login keychain, which Node's --use-system-ca doesn't read. Without this, SSR
# requests to guarded routes fail their TLS handshake and get aborted (the page still
# renders client-side after hydration, but with noisy "AbortError" output).
DEV_CERT_PEM="$RUN_DIR/dev-cert.pem"
if command -v openssl >/dev/null 2>&1 &&
  echo | openssl s_client -connect localhost:"$API_PORT" -servername localhost 2>/dev/null |
    openssl x509 -outform PEM >"$DEV_CERT_PEM" 2>/dev/null &&
  [[ -s "$DEV_CERT_PEM" ]]; then
  export NODE_EXTRA_CA_CERTS="$DEV_CERT_PEM"
else
  echo "    Warning: couldn't extract the API's TLS cert for Node to trust;" >&2
  echo "    SSR requests to guarded routes may log (harmless) AbortErrors." >&2
  rm -f "$DEV_CERT_PEM"
fi

echo "==> [7/7] Starting Angular dev server and opening the browser (Ctrl+C stops both)..."
cd "$UI_DIR"
# npm writes node_modules/.package-lock.json on every install, so a package-lock.json newer
# than it means the dependencies changed (e.g. after a git pull) and need reinstalling.
if [[ ! -f node_modules/.package-lock.json || package-lock.json -nt node_modules/.package-lock.json ]]; then
  echo "    Installing npm packages (package-lock.json changed since the last install)..."
  if ! npm ci; then
    echo "npm ci failed; the error above says why. Usually it's no internet connection, or a Node.js" >&2
    echo "version Angular doesn't support (this machine has $(node --version))." >&2
    exit 1
  fi
fi
npm start -- --open
