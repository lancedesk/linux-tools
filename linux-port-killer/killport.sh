#!/usr/bin/env bash
# Stop whatever is listening on a TCP port.
#
# Usage:
#   killport <port>
#   killport --help
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: killport <port>

Stops the process(es) listening on the given TCP port (1-65535).
Sends SIGTERM first, then SIGKILL if the process does not exit.
Uses sudo only if the listener belongs to another user.
EOF
}

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
esac

if [[ $# -ne 1 ]]; then
  usage >&2
  exit 1
fi

PORT="$1"

if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
  echo "Error: invalid port number: $PORT" >&2
  exit 1
fi

if ! command -v fuser >/dev/null 2>&1; then
  echo "Error: fuser not found. Install psmisc (e.g. sudo apt install psmisc)." >&2
  exit 1
fi

find_pids() {
  fuser -n tcp "$PORT" 2>/dev/null | tr -s ' ' '\n' | grep -E '^[0-9]+$' | sort -u || true
}

port_listening() {
  if command -v ss >/dev/null 2>&1; then
    [[ -n "$(ss -H -ltn "sport = :$PORT" 2>/dev/null)" ]]
  else
    fuser -s -n tcp "$PORT" 2>/dev/null
  fi
}

show_pids() {
  local pid info
  for pid in $1; do
    info="$(ps -p "$pid" -o args= 2>/dev/null || true)"
    printf '  PID %s%s\n' "$pid" "${info:+: $info}"
  done
}

pids="$(find_pids)"

if [[ -z "$pids" ]] && ! port_listening; then
  echo "Nothing is running on port $PORT."
  exit 0
fi

if [[ -n "$pids" ]]; then
  echo "Stopping process(es) on port $PORT:"
  show_pids "$pids"

  kill -TERM $pids 2>/dev/null || true
  for _ in {1..20}; do
    [[ -z "$(find_pids)" ]] && break
    sleep 0.1
  done

  pids="$(find_pids)"
  if [[ -n "$pids" ]]; then
    echo "Process still running; sending SIGKILL..."
    kill -KILL $pids 2>/dev/null || true
    sleep 0.2
  fi
fi

if port_listening; then
  echo "Port $PORT is still in use; retrying with sudo..."
  if ! command -v sudo >/dev/null 2>&1; then
    echo "Error: port $PORT is still in use and sudo is not available." >&2
    exit 1
  fi

  sudo fuser -k -TERM "${PORT}/tcp" >/dev/null 2>&1 || true
  for _ in {1..20}; do
    port_listening || break
    sleep 0.1
  done
  if port_listening; then
    sudo fuser -k -KILL "${PORT}/tcp" >/dev/null 2>&1 || true
    sleep 0.2
  fi
fi

if port_listening; then
  echo "Error: failed to free port $PORT." >&2
  exit 1
fi

echo "Port $PORT cleared successfully."
