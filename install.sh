#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
FORCE=false
SHELL_NAME=""
INSTALL_MODE="copy"
SELECT_MODE="auto"
TOOLS_ARG=""
COMMANDS_INSTALLED=false

usage() {
  cat <<'EOF'
Usage: ./install.sh [--shell bash|zsh] [--bin-dir DIR] [--copy|--link] [--select|--all] [--tools LIST] [--force]

Installs linux-tools commands and enables shell functions.

Options:
  --shell bash|zsh   Target shell rc file (default: auto-detect)
  --bin-dir DIR      Install directory for commands (default: ~/.local/bin)
  --copy             Copy files into bin dir (default)
  --link             Symlink files into bin dir (useful for development)
  --select           Prompt to choose which tools to install
  --all              Install all tools (skip prompt)
  --tools LIST       Comma/space list of tools or numbers (e.g. "1,3" or "linux-archive-extractor")
  --force            Overwrite existing files in bin dir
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
    --copy)
      INSTALL_MODE="copy"
      shift
      ;;
    --link)
      INSTALL_MODE="link"
      shift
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

list_tools() {
  cat <<'EOF'
1) linux-archive-extractor (command: extract, function: ext)
2) linux-server-management (command: server-hardening)
3) linux-renaming-tool (function: rename)
4) linux-docker-cleanup (command: docker-cleanup)
5) linux-port-killer (command: killport)
EOF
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
    SELECTED=(archive server renaming docker port)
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
  echo "Select tools to install (e.g. 1 3, 1,3, or all). Press Enter for all:"
  list_tools
  read -r selection
  parse_tools "$selection"
}

selected() {
  local needle="$1"
  local item
  for item in "${SELECTED[@]}"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

SELECTED=()
if [[ -n "$TOOLS_ARG" ]]; then
  parse_tools "$TOOLS_ARG" || exit 1
elif [[ "$SELECT_MODE" == "all" ]]; then
  SELECTED=(archive server renaming docker port)
elif [[ "$SELECT_MODE" == "prompt" ]]; then
  if [[ -t 0 ]]; then
    prompt_select_tools || exit 1
  else
    SELECTED=(archive server renaming docker port)
  fi
else
  if [[ -t 0 ]]; then
    prompt_select_tools || exit 1
  else
    SELECTED=(archive server renaming docker port)
  fi
fi

if [[ ${#SELECTED[@]} -eq 0 ]]; then
  echo "No tools selected."
  exit 0
fi

touch "$RC_FILE"

add_source_line() {
  local line="$1"
  if grep -qF "$line" "$RC_FILE" 2>/dev/null; then
    return
  fi
  if ! grep -qF "# linux-tools" "$RC_FILE" 2>/dev/null; then
    echo "" >> "$RC_FILE"
    echo "# linux-tools" >> "$RC_FILE"
  fi
  echo "$line" >> "$RC_FILE"
}

install_command() {
  local src="$1"
  local name="$2"
  local dest="$BIN_DIR/$name"

  mkdir -p "$BIN_DIR"

  if [[ -e "$dest" && "$FORCE" != true ]]; then
    echo "SKIP: $dest exists (use --force to overwrite)"
    return
  fi

  chmod +x "$src"
  if [[ "$INSTALL_MODE" == "copy" ]]; then
    cp -f "$src" "$dest"
    chmod +x "$dest"
    echo "Installed (copy): $dest"
  else
    ln -sf "$src" "$dest"
    echo "Installed (link): $dest"
  fi
  COMMANDS_INSTALLED=true
}

if selected archive; then
  add_source_line "source \"$ROOT_DIR/linux-archive-extractor/extract.sh\""
  install_command "$ROOT_DIR/linux-archive-extractor/extract.sh" "extract"
fi

if selected server; then
  install_command "$ROOT_DIR/linux-server-management/server-hardening.sh" "server-hardening"
fi

if selected renaming; then
  add_source_line "source \"$ROOT_DIR/linux-renaming-tool/rename.sh\""
fi

if selected docker; then
  install_command "$ROOT_DIR/linux-docker-cleanup/docker-cleanup.sh" "docker-cleanup"
fi

if selected port; then
  install_command "$ROOT_DIR/linux-port-killer/killport.sh" "killport"
fi

if [[ "$COMMANDS_INSTALLED" == true && ":$PATH:" != *":$BIN_DIR:"* ]]; then
  echo "NOTE: $BIN_DIR is not on PATH."
  echo "Add this to $RC_FILE:"
  echo "  export PATH=\"$BIN_DIR:\$PATH\""
fi

echo "Done. Restart your shell or run: source \"$RC_FILE\""