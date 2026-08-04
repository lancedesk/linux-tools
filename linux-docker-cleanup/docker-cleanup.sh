#!/usr/bin/env bash
# Free disk space left by unused Docker data (dangling <none> images, etc.).
#
# Usage:
#   ./docker-cleanup.sh           # safe: remove dangling images only
#   ./docker-cleanup.sh --all     # also remove unused images, stopped containers,
#                                 # unused networks (keeps volumes)
#   ./docker-cleanup.sh --deep    # same as --all, plus unused volumes
#
# What <none>:<none> means:
#   When you rebuild an image with the same name:tag, Docker retags the new
#   build and the previous image loses its name. Those orphaned layers show up
#   as REPOSITORY=<none> TAG=<none> ("dangling" images). They are safe to delete
#   if no container still references them.
set -euo pipefail

MODE="dangling"

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \?//'
  exit "${1:-0}"
}

for arg in "$@"; do
  case "$arg" in
    -h|--help) usage 0 ;;
    --all)     MODE="all" ;;
    --deep)    MODE="deep" ;;
    *)
      echo "Unknown option: $arg" >&2
      usage 1
      ;;
  esac
done

if ! command -v docker >/dev/null 2>&1; then
  echo "docker not found in PATH" >&2
  exit 1
fi

echo "=== Docker disk usage (before) ==="
docker system df
echo ""

echo "=== Dangling images (<none>) ==="
dangling="$(docker images -f dangling=true -q)"
if [ -z "$dangling" ]; then
  echo "(none)"
else
  docker images -f dangling=true
fi
echo ""

case "$MODE" in
  dangling)
    echo "=== Pruning dangling images ==="
    docker image prune -f
    ;;
  all)
    echo "=== Pruning unused containers, networks, and images (volumes kept) ==="
    docker system prune -af
    ;;
  deep)
    echo "=== Pruning unused containers, networks, images, AND volumes ==="
    echo "WARNING: unused named volumes will be deleted."
    docker system prune -af --volumes
    ;;
esac

echo ""
echo "=== Docker disk usage (after) ==="
docker system df
echo ""
echo "Done (mode: $MODE)."
