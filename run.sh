#!/usr/bin/env bash
# Starts the local dev environment: starts the Azure SQL Database container
# (compose.yaml), waits for it to accept connections, deploys the DB schema, then starts
# the API (in the background) and the Angular dev server (in the foreground).
# Options: -h, --help. Settings: the environment variables listed in usage() below.
set -euo pipefail

usage() {
  echo "Usage: $0"
  echo "Starts the database (Docker), the API and the Angular dev server. Ctrl+C stops the last two."
  echo "Optional environment variables: SQL_PORT, SQL_SA_PASSWORD, SQL_DATABASE, SQL_CONTAINER_NAME,"
  echo "SQL_IMAGE, API_URL (see README.md)."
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

# The database container is defined in compose.yaml, which reads these same variables. The
# defaults are the same there, so running 'docker compose' by hand uses the same container.
# The container is shared with the sibling apps; each app has its own database in it.
export SQL_CONTAINER_NAME="${SQL_CONTAINER_NAME:-azure-sql-dev}"
export SQL_SA_PASSWORD="${SQL_SA_PASSWORD:-MyStrongPassw0rd?}"
export SQL_PORT="${SQL_PORT:-1433}"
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
# The signal traps exit, which runs the cleanup: a trap that only cleaned up would let the script
# carry on after Ctrl+C. HUP too: closing the terminal window must not leave the API running.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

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

# -f and -p: always this repo's file and this container, whatever COMPOSE_* variables are set.
compose() {
  docker compose -f "$ROOT_DIR/compose.yaml" -p "$SQL_CONTAINER_NAME" "$@"
}

# Runs sqlcmd inside the container (it ships with the image). The password goes through the
# environment, so it doesn't show up in the process list.
sql() {
  SQLCMDPASSWORD="$SQL_SA_PASSWORD" docker exec -e SQLCMDPASSWORD "$SQL_CONTAINER_NAME" \
    /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -l 5 "$@" 2>&1
}

container_status() {
  docker inspect -f '{{.State.Status}}' "$SQL_CONTAINER_NAME" 2>/dev/null || true
}

container_health() {
  docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$SQL_CONTAINER_NAME" 2>/dev/null || true
}

fail_sa_password() {
  echo "SQL Server doesn't accept the SA password this script uses." >&2
  echo "The password is fixed when the database volume is first created; changing SQL_SA_PASSWORD later has no effect." >&2
  echo "Fix it one of two ways:" >&2
  echo "  - Re-run with the password it was created with:  SQL_SA_PASSWORD='<that password>' ./run.sh" >&2
  echo "    (or without SQL_SA_PASSWORD, if you never chose one: 'unset SQL_SA_PASSWORD')" >&2
  echo "  - Or start over. This DELETES THE DATABASES OF ALL THREE APPS that share the container" >&2
  echo "    (customer, employee, Imalo), and anything you entered in them: delete the container '$SQL_CONTAINER_NAME'" >&2
  echo "    and then its volume (in Docker Desktop, or with 'docker rm' and 'docker volume rm'), and re-run." >&2
  exit 1
}

# Catches a bad override here, where it can be explained. SQL Server itself just stops when the
# password is too weak, and a ';' or quote in it would break the connection string.
check_sql_settings() {
  local kinds=0
  if [[ ! "$SQL_PORT" =~ ^[1-9][0-9]{0,4}$ ]] || ((SQL_PORT > 65535)); then
    echo "SQL_PORT must be a port number from 1 to 65535, not '$SQL_PORT'." >&2
    exit 1
  fi
  if [[ ! "$SQL_CONTAINER_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
    echo "SQL_CONTAINER_NAME can only have lowercase letters, digits, '-' and '_', not '$SQL_CONTAINER_NAME'." >&2
    exit 1
  fi
  if [[ ! "$SQL_DATABASE" =~ ^[A-Za-z][A-Za-z0-9_]*$ || "$SQL_DATABASE" =~ ^([Mm][Aa][Ss][Tt][Ee][Rr]|[Mm][Oo][Dd][Ee][Ll]|[Mm][Ss][Dd][Bb]|[Tt][Ee][Mm][Pp][Dd][Bb])$ ]]; then
    echo "SQL_DATABASE must be a plain name (letters, digits, '_') and not a system database, not '$SQL_DATABASE'." >&2
    exit 1
  fi
  if [[ "$SQL_SA_PASSWORD" =~ [[:upper:]] ]]; then kinds=$((kinds + 1)); fi
  if [[ "$SQL_SA_PASSWORD" =~ [[:lower:]] ]]; then kinds=$((kinds + 1)); fi
  if [[ "$SQL_SA_PASSWORD" =~ [[:digit:]] ]]; then kinds=$((kinds + 1)); fi
  if [[ "$SQL_SA_PASSWORD" =~ [^[:alnum:]] ]]; then kinds=$((kinds + 1)); fi
  if [[ ${#SQL_SA_PASSWORD} -lt 8 || $kinds -lt 3 || "$SQL_SA_PASSWORD" == *[\;\'\"[:space:]]* ]]; then
    echo "SQL_SA_PASSWORD isn't usable. It needs at least 8 characters from three of these four kinds: uppercase," >&2
    echo "lowercase, digits, symbols. It can't contain spaces, quotes or semicolons." >&2
    exit 1
  fi
}

# dotnet looks for global.json from the current directory upwards, wherever this was started from.
cd "$ROOT_DIR"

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

check_sql_settings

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
if ! docker_error="$(docker info 2>&1 >/dev/null)"; then
  if [[ "$docker_error" == *"permission denied"* ]]; then
    echo "Docker is installed, but your user isn't allowed to use it:" >&2
    echo "  $docker_error" >&2
    echo "On Linux, run 'sudo usermod -aG docker \$USER', log out and back in, then re-run this script." >&2
    exit 1
  fi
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
if ! docker compose version >/dev/null 2>&1; then
  echo "Docker Compose is missing ('docker compose version' fails). Docker Desktop includes it; on Linux," >&2
  echo "install the docker-compose-plugin package: https://docs.docker.com/compose/install/linux/" >&2
  exit 1
fi
echo "    Docker is running."
# 4 GB is Microsoft's minimum for the database. Docker reports a bit less than what it was given.
docker_memory="$(docker info --format '{{.MemTotal}}' 2>/dev/null || true)"
if [[ "$docker_memory" =~ ^[0-9]+$ ]] && ((docker_memory < 3500000000)); then
  echo "    Warning: Docker has only $((docker_memory / 1000000)) MB of memory and the database needs 4 GB, so it may stop" >&2
  echo "    or fail to start. In Docker Desktop: Settings > Resources." >&2
fi

echo "==> [3/7] Starting the database container ('$SQL_CONTAINER_NAME')"
status="$(container_status)"
if [[ -n "$status" ]]; then
  owner="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$SQL_CONTAINER_NAME" 2>/dev/null || true)"
  if [[ "$owner" != "$SQL_CONTAINER_NAME" ]]; then
    echo "There is already a container named '$SQL_CONTAINER_NAME' that compose.yaml didn't create, so this script won't touch it." >&2
    echo "Use another name:  SQL_CONTAINER_NAME=$SQL_CONTAINER_NAME-2 ./run.sh" >&2
    exit 1
  fi
fi
# Compose can't start a paused container, it only reports an error.
if [[ "$status" == "paused" ]]; then
  echo "    The container is paused, resuming it..."
  docker unpause "$SQL_CONTAINER_NAME" >/dev/null
elif [[ "$status" != "running" ]] && port_in_use "$SQL_PORT"; then
  echo "Port $SQL_PORT (needed for the database) is already in use by:" >&2
  docker ps --filter "publish=$SQL_PORT" --format '    container {{.Names}} ({{.Image}}): stop it with "docker stop {{.Names}}"' >&2
  port_owner "$SQL_PORT" >&2
  echo "Stop it (for a local SQL Server, stop its service) and re-run, or use another port:  SQL_PORT=14330 ./run.sh" >&2
  exit 1
fi
# Compose gives up at once on a container marked unhealthy. Docker marks it that way after a pause
# (or when the computer slept), and it recovers within seconds. If it doesn't, a restart helps.
if [[ "$(container_health)" == "unhealthy" ]]; then
  echo "    The database isn't responding, waiting for it to recover..."
  for _ in $(seq 1 15); do
    sleep 2
    if [[ "$(container_health)" == "healthy" ]]; then
      break
    fi
  done
  if [[ "$(container_health)" != "healthy" ]]; then
    echo "    It didn't recover, restarting it..."
    docker restart "$SQL_CONTAINER_NAME" >/dev/null
  fi
fi
if [[ -z "$status" ]]; then
  echo "    Creating it. The first time, this downloads the image (about 1 GB)..."
fi
if ! compose up --detach --wait --wait-timeout 180; then
  # A sibling app's run.sh may have been creating the same container at the same moment.
  sleep 3
  if ! compose up --detach --wait --wait-timeout 180; then
    echo "The database container didn't start (Docker's error is above)." >&2
    if [[ -n "$(container_status)" ]]; then
      echo "---- its last log lines ----" >&2
      docker logs --tail 25 "$SQL_CONTAINER_NAME" >&2 2>&1 || true
      echo "----------------------------" >&2
    fi
    echo "Common causes: no internet connection for the first download, a full disk ('docker system df')," >&2
    echo "or less than 4 GB of memory for Docker (Docker Desktop: Settings > Resources)." >&2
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

echo "==> [5/7] Deploying database schema"
TARGET_CONN="Server=localhost,$SQL_PORT;Database=$SQL_DATABASE;User Id=sa;Password=$SQL_SA_PASSWORD;Encrypt=True;TrustServerCertificate=True"
PUBLISH_LOG="$RUN_DIR/sqlpackage.log"

# The container is up, but logins can still be refused for a few seconds. A login that keeps
# failing is a wrong password, which waiting can't fix.
login_ready=0
for _ in $(seq 1 10); do
  if sql_output="$(sql -Q "SELECT 1")"; then
    login_ready=1
    break
  fi
  sleep 2
done
if [[ "$login_ready" -ne 1 ]]; then
  if [[ "$sql_output" == *"Login failed for user 'sa'"* ]]; then
    fail_sa_password
  fi
  echo "The database container is running but SQL Server doesn't answer:" >&2
  echo "  $sql_output" >&2
  echo "See its log with: docker logs --tail 50 $SQL_CONTAINER_NAME" >&2
  exit 1
fi

# Created here rather than by sqlpackage, which gives up when a new database refuses connections for
# a moment, with a misleading "Login failed for user 'sa'". Creating it can fail while a sibling app
# is creating its own, so keep trying. Don't use DB_ID('name') to check whether it exists: from
# master, this engine returns NULL even for databases that do.
database_ready=0
for _ in $(seq 1 15); do
  if sql -d "$SQL_DATABASE" -Q "SELECT 1" >/dev/null; then
    database_ready=1
    break
  fi
  sql_output="$(sql -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$SQL_DATABASE') CREATE DATABASE [$SQL_DATABASE];")" || sleep 2
done
if [[ "$database_ready" -ne 1 ]]; then
  echo "Couldn't create or open the database '$SQL_DATABASE':" >&2
  echo "  ${sql_output:-it exists, but refuses connections}" >&2
  echo "Restarting the container may clear this:  docker restart $SQL_CONTAINER_NAME && ./run.sh" >&2
  exit 1
fi

# The database is known to answer by now, so a few attempts cover a dropped connection, and a real
# schema error shows up quickly.
published=0
for attempt in 1 2 3; do
  # BlockOnPossibleDataLoss:false — this is a local, disposable dev DB we actively iterate
  # schema on; SSDT's default guard refuses any table rebuild (e.g. adding a PRIMARY KEY)
  # against a table that already has rows, even when the rebuild is actually safe.
  if sqlpackage /Action:Publish /SourceFile:"$DB_DACPAC" /TargetConnectionString:"$TARGET_CONN" \
    /p:BlockOnPossibleDataLoss=false >"$PUBLISH_LOG" 2>&1; then
    published=1
    break
  fi
  if [[ "$attempt" -lt 3 ]]; then
    echo "    Attempt $attempt failed, trying again..."
    sleep 3
  fi
done

if [[ "$published" -ne 1 ]]; then
  echo "Failed to publish the database schema." >&2
  show_log_tail "$PUBLISH_LOG"
  if [[ "$(container_status)" != "running" ]]; then
    echo "The '$SQL_CONTAINER_NAME' container stopped during the deploy, usually because Docker has less than 4 GB of" >&2
    echo "memory (Docker Desktop: Settings > Resources). Its log: docker logs --tail 50 $SQL_CONTAINER_NAME" >&2
  else
    echo "The database is running, so the error above says why (often a schema change)." >&2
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
  if curl -sk --max-time 5 "$API_URL/health" >/dev/null 2>&1; then
    echo
    api_ready=1
    break
  fi
  # A crash at startup is reported at once, not after the whole wait.
  if ! kill -0 "$API_PID" 2>/dev/null; then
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
  echo "The API did not answer at $API_URL/health in time." >&2
  show_log_tail "$API_LOG" 25
  exit 1
fi

echo "    API is up at $API_URL (Swagger UI: $API_URL/swagger)"

# Only needed when a route that calls the API is rendered on the server. None is now
# (src/UI/src/app/app.routes.server.ts); the rest of this comment is about such a route.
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
