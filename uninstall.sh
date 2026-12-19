#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
FORCE=false
SHELL_NAME=""
SELECT_MODE="auto"
TOOLS_ARG=""

usage() {
  cat <<'EOF'
Usage: ./uninstall.sh [--shell bash|zsh] [--bin-dir DIR] [--select|--all] [--tools LIST] [--force]

Removes linux-tools commands and shell function sourcing.

Options:
  --shell bash|zsh   Target shell rc file (default: auto-detect)
  --bin-dir DIR      Install directory for commands (default: ~/.local/bin)
  --select           Prompt to choose which tools to uninstall
  --all              Uninstall all detected tools (skip prompt)
  --tools LIST       Comma/space list of tools or numbers (e.g. "1,3" or "linux-archive-extractor")
  --force            Remove files even if they differ from the repo
  -h, --help         Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --shell)
      SHELL_NAME="${2:-}"
      shift 2
      ;;
    --bin-dir)
      BIN_DIR="${2:-}"
      shift 2
      ;;
    --select)
      SELECT_MODE="prompt"
      shift
      ;;
    --all)
      SELECT_MODE="all"
      shift
      ;;
    --tools)
      TOOLS_ARG="${2:-}"
      shift 2
      ;;
    --force)
      FORCE=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
done

if [[ -z "$SHELL_NAME" ]]; then
  if [[ -n "${ZSH_VERSION:-}" || "${SHELL:-}" == */zsh ]]; then
    SHELL_NAME="zsh"
  else
    SHELL_NAME="bash"
  fi
fi

case "$SHELL_NAME" in
  bash) RC_FILE="$HOME/.bashrc" ;;
  zsh)  RC_FILE="$HOME/.zshrc" ;;
  *)
    echo "Unsupported shell: $SHELL_NAME"
    exit 1
    ;;
 esac

SOURCE_EXTRACT="source \"$ROOT_DIR/linux-archive-extractor/extract.sh\""
SOURCE_RENAME="source \"$ROOT_DIR/linux-renaming-tool/rename.sh\""

is_source_installed() {
  local line="$1"
  [[ -f "$RC_FILE" ]] || return 1
  grep -qF "$line" "$RC_FILE" 2>/dev/null
}

is_command_installed() {
  local dest="$1"
  local src="$2"

  if [[ -L "$dest" ]]; then
    local target
    target="$(readlink "$dest")"
    [[ "$target" == "$src" ]]
    return
  fi

  if [[ -f "$dest" ]]; then
    cmp -s "$src" "$dest"
    return
  fi

  return 1
}

AVAILABLE=()
if is_source_installed "$SOURCE_EXTRACT" || is_command_installed "$BIN_DIR/extract" "$ROOT_DIR/linux-archive-extractor/extract.sh"; then
  AVAILABLE+=(archive)
fi
if is_command_installed "$BIN_DIR/server-hardening" "$ROOT_DIR/linux-server-management/server-hardening.sh"; then
  AVAILABLE+=(server)
fi
if is_source_installed "$SOURCE_RENAME"; then
  AVAILABLE+=(renaming)
fi
if is_command_installed "$BIN_DIR/docker-cleanup" "$ROOT_DIR/linux-docker-cleanup/docker-cleanup.sh"; then
  AVAILABLE+=(docker)
fi
if is_command_installed "$BIN_DIR/killport" "$ROOT_DIR/linux-port-killer/killport.sh"; then
  AVAILABLE+=(port)
fi

if [[ ${#AVAILABLE[@]} -eq 0 ]]; then
  echo "No installed tools found."
  exit 0
fi

is_available() {
  local needle="$1"
  local item
  for item in "${AVAILABLE[@]}"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

list_tools() {
  if is_available archive; then
    echo "1) linux-archive-extractor (command: extract, function: ext)"
  fi
  if is_available server; then
    echo "2) linux-server-management (command: server-hardening)"
  fi
  if is_available renaming; then
    echo "3) linux-renaming-tool (function: rename)"
  fi
  if is_available docker; then
    echo "4) linux-docker-cleanup (command: docker-cleanup)"
  fi
  if is_available port; then
    echo "5) linux-port-killer (command: killport)"
  fi
}

add_unique() {
  local item="$1"
  local existing
  for existing in "${SELECTED[@]}"; do
    [[ "$existing" == "$item" ]] && return
  done
  SELECTED+=("$item")
}

parse_tools() {
  local input="$1"
  local token

  if [[ -z "$input" || "$input" == "all" ]]; then
    SELECTED=("${AVAILABLE[@]}")
    return 0
  fi

  input="${input//,/ }"
  for token in $input; do
    case "$token" in
      1|archive|linux-archive-extractor)
        add_unique archive
        ;;
      2|server|linux-server-management|server-management)
        add_unique server
        ;;
      3|rename|renaming|linux-renaming-tool)
        add_unique renaming
        ;;
      4|docker|docker-cleanup|linux-docker-cleanup)
        add_unique docker
        ;;
      5|port|port-killer|killport|linux-port-killer)
        add_unique port
        ;;
      *)
        echo "Unknown selection: $token"
        return 1
        ;;
    esac
  done
}

prompt_select_tools() {
  echo "Select tools to uninstall (e.g. 1 3, 1,3, or all). Press Enter for all installed:"
  list_tools
  read -r selection
  parse_tools "$selection"
}

SELECTED=()
if [[ -n "$TOOLS_ARG" ]]; then
  parse_tools "$TOOLS_ARG" || exit 1
elif [[ "$SELECT_MODE" == "all" ]]; then
  SELECTED=("${AVAILABLE[@]}")
elif [[ "$SELECT_MODE" == "prompt" ]]; then
  if [[ -t 0 ]]; then
    prompt_select_tools || exit 1
  else
    SELECTED=("${AVAILABLE[@]}")
  fi
else
  if [[ -t 0 ]]; then
    prompt_select_tools || exit 1
  else
    SELECTED=("${AVAILABLE[@]}")
  fi
fi

FILTERED=()
for item in "${SELECTED[@]}"; do
  if is_available "$item"; then
    FILTERED+=("$item")
  else
    echo "SKIP: $item is not installed"
  fi
done
SELECTED=("${FILTERED[@]}")

if [[ ${#SELECTED[@]} -eq 0 ]]; then
  echo "No installed tools selected."
  exit 0
fi

remove_line() {
  local line="$1"
  [[ -f "$RC_FILE" ]] || return
  if grep -qF "$line" "$RC_FILE" 2>/dev/null; then
    local tmp
    tmp="$(mktemp)"
    grep -vF "$line" "$RC_FILE" > "$tmp"
    mv "$tmp" "$RC_FILE"
  fi
}

cleanup_comment() {
  [[ -f "$RC_FILE" ]] || return
  if grep -qF "# linux-tools" "$RC_FILE" 2>/dev/null; then
    if ! grep -vF "# linux-tools" "$RC_FILE" | grep -qF "linux-tools"; then
      local tmp
      tmp="$(mktemp)"
      grep -vF "# linux-tools" "$RC_FILE" > "$tmp"
      mv "$tmp" "$RC_FILE"
    fi
  fi
}

remove_command() {
  local dest="$1"
  local src="$2"

  if [[ ! -e "$dest" ]]; then
    return
  fi

  if [[ "$FORCE" == true ]]; then
    rm -f "$dest"
    echo "Removed: $dest"
    return
  fi

  if [[ -L "$dest" ]]; then
    local target
    target="$(readlink "$dest")"
    if [[ "$target" == "$src" ]]; then
      rm -f "$dest"
      echo "Removed: $dest"
    else
      echo "SKIP: $dest points to $target (use --force to remove)"
    fi
    return
  fi

  if [[ -f "$dest" ]]; then
    if cmp -s "$src" "$dest"; then
      rm -f "$dest"
      echo "Removed: $dest"
    else
      echo "SKIP: $dest differs (use --force to remove)"
    fi
    return
  fi

  echo "SKIP: $dest is not a regular file or symlink"
}

selected() {
  local needle="$1"
  local item
  for item in "${SELECTED[@]}"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

if selected archive; then
  remove_line "$SOURCE_EXTRACT"
fi

if selected renaming; then
  remove_line "$SOURCE_RENAME"
fi
cleanup_comment

if selected archive; then
  remove_command "$BIN_DIR/extract" "$ROOT_DIR/linux-archive-extractor/extract.sh"
fi

if selected server; then
  remove_command "$BIN_DIR/server-hardening" "$ROOT_DIR/linux-server-management/server-hardening.sh"
fi

if selected docker; then
  remove_command "$BIN_DIR/docker-cleanup" "$ROOT_DIR/linux-docker-cleanup/docker-cleanup.sh"
fi

if selected port; then
  remove_command "$BIN_DIR/killport" "$ROOT_DIR/linux-port-killer/killport.sh"
fi

echo "Done. Restart your shell or run: source \"$RC_FILE\""
