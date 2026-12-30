# Shared by the scripts in the repo root, which load it with "source"; it does nothing on its own.
# It numbers and times the steps, says in plain words what failed and what to do, and checks the
# tools that a script needs. The same file is in every repo: change all the copies together.
# shellcheck shell=bash

SCRIPT_NAME="$(basename "$0")"
STEP_TITLE=""
STEP_HINT=""
STEP_START=0
STEP_SKIPPED=0
FAILURE_EXPLAINED=0
SCRIPT_START=$SECONDS

# Colours only in a terminal, so that a log file stays plain text.
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  BOLD=$'\033[1m' RED=$'\033[1;31m' GREEN=$'\033[1;32m' PLAIN=$'\033[0m'
else
  BOLD="" RED="" GREEN="" PLAIN=""
fi

# 75 -> "1 min 15 s"
duration() {
  if (($1 >= 60)); then echo "$(($1 / 60)) min $(($1 % 60)) s"; else echo "$1 s"; fi
}

end_step() {
  if [[ -n "$STEP_TITLE" && "$STEP_SKIPPED" -eq 0 ]]; then
    echo "    OK ($(duration $((SECONDS - STEP_START))))"
  fi
}

# step "[1/4] What it does" ["What to do if it fails"]
step() {
  end_step
  STEP_TITLE="$1"
  STEP_HINT="${2:-}"
  STEP_START=$SECONDS
  STEP_SKIPPED=0
  echo
  # A script started by another one says its own name, so that two "[1/4]" are not confused.
  echo "${BOLD}==> ${PARENT_SCRIPT:+$SCRIPT_NAME }$STEP_TITLE${PLAIN}"
}

# skipped "why"
skipped() {
  echo "    Skipped ($1)"
  STEP_SKIPPED=1
}

# finish "What was done." ["What to do next"]
finish() {
  end_step
  STEP_TITLE=""
  echo
  echo "${GREEN}==> DONE: $1${PLAIN} ($SCRIPT_NAME, $(duration $((SECONDS - SCRIPT_START))))"
  if [[ -n "${2:-}" && -z "${PARENT_SCRIPT:-}" ]]; then echo "    Next: $2"; fi
}

# Runs another root script as part of this one: run_script build.sh
run_script() {
  local code=0
  PARENT_SCRIPT="$SCRIPT_NAME" "$ROOT_DIR/$1" "${@:2}" || code=$?
  if [[ "$code" -ne 0 ]]; then
    if [[ "$code" -lt 128 ]]; then
      echo "    $SCRIPT_NAME stopped here, because $1 failed (see above). Nothing after it was run." >&2
    fi
    FAILURE_EXPLAINED=1
    exit "$code"
  fi
}

# Runs at every exit. A script that has something to clean up defines a function named "cleanup".
on_exit() {
  local code=$?
  trap - EXIT
  set +e
  if declare -F cleanup >/dev/null; then cleanup; fi
  if [[ "$FAILURE_EXPLAINED" -eq 0 && -n "$STEP_TITLE" ]]; then
    case "$code" in
      0) ;;
      129 | 130 | 143) echo && echo "==> Stopped ($SCRIPT_NAME)." ;;
      *)
        {
          echo
          echo "${RED}==> FAILED: $SCRIPT_NAME, at step $STEP_TITLE${PLAIN} (after $(duration $((SECONDS - SCRIPT_START))))"
          echo "    What went wrong is in the lines just above."
          if [[ -n "$STEP_HINT" ]]; then echo "    What to do: $STEP_HINT"; fi
          echo "    Then run it again: ./${PARENT_SCRIPT:-$SCRIPT_NAME}"
        } >&2
        ;;
    esac
  fi
  exit "$code"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# need_tools dotnet node npm: stops with a download link for each one that is not installed.
need_tools() {
  local tool missing=0
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 && continue
    missing=1
    case "$tool" in
      dotnet) echo "Not installed: the .NET SDK. Get it from https://dotnet.microsoft.com/download" >&2 ;;
      node | npm) echo "Not installed: $tool, which comes with Node.js. Get it from https://nodejs.org/" >&2 ;;
      docker) echo "Not installed: Docker. Get Docker Desktop from https://www.docker.com/products/docker-desktop/" >&2 ;;
      *) echo "Not installed: $tool" >&2 ;;
    esac
  done
  if [[ "$missing" -eq 1 ]]; then
    STEP_HINT="install what is missing, then open a new terminal window."
    exit 1
  fi
}

# global.json pins the .NET SDK. Without a matching one every dotnet command fails with a vague message.
need_dotnet_sdk() {
  local version required
  need_tools dotnet
  if ! version="$(cd "$ROOT_DIR" && dotnet --version 2>/dev/null)" ||
    [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*$ ]]; then
    required="$(sed -nE 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$ROOT_DIR/global.json" | head -1)"
    echo "This project needs the .NET SDK $required or a later ${required%.*}.x (see global.json). Installed now:" >&2
    dotnet --list-sdks 2>/dev/null | sed 's/^/  /' >&2
    STEP_HINT="install it from https://dotnet.microsoft.com/download/dotnet/${required%.*}"
    exit 1
  fi
}

# The Node.js versions that Angular 22 runs on.
need_node_for_angular() {
  need_tools node npm
  if ! node -e '
    const [major, minor, patch] = process.versions.node.split(".").map(Number);
    const ok = major >= 26 || (major === 24 && minor >= 15) || (major === 22 && (minor > 22 || (minor === 22 && patch >= 3)));
    process.exit(ok ? 0 : 1);
  '; then
    echo "Node.js $(node --version) is installed, but Angular needs 22.22.3 or later, 24.15 or later, or 26 and up." >&2
    STEP_HINT="install a newer Node.js from https://nodejs.org/"
    exit 1
  fi
}

# Installs the npm packages of the current folder, only if they are missing or package-lock.json changed.
# npm writes node_modules/.package-lock.json at the end of every install.
npm_packages() {
  if [[ package-lock.json -nt node_modules/.package-lock.json ]]; then
    echo "    The npm packages are missing or outdated, installing them (needs internet)..."
    npm ci
  else
    echo "    npm packages: up to date"
  fi
}

# need_free_port 4201 "http://localhost:4201": stops if something already listens there, and says what.
# Both loopback addresses: the Angular dev server listens only on ::1.
need_free_port() {
  local host
  for host in 127.0.0.1 ::1; do
    if (exec 3<>"/dev/tcp/$host/$1") 2>/dev/null; then
      echo "Something already uses port $1, probably this app, started earlier:" >&2
      if command -v lsof >/dev/null 2>&1; then
        lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 { print "    " $1 ", process id " $2 }' | sort -u >&2 || true
      fi
      STEP_HINT="if it is this app, just open $2. To start it again, first stop the old one: kill <process id>"
      exit 1
    fi
  done
}
