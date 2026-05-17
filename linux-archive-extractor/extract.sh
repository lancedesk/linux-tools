#!/bin/bash

# extract - batch extract archives with optional renaming
# Source it:  source extract.sh  (or add to .bashrc/.zshrc)
# Run it:     extract [ext <prefix>]
#             ext <prefix>
#
# Examples:
#   extract           extract all .zip/.rar files in current directory
#   extract ext stuff  extract and rename outputs to stuff-1, stuff-2, ...

extract() {
  local rename_mode=false
  local prefix=""
  local count=1
  local has_errors=false

  # argument parsing
  if [[ "$1" == "ext" ]]; then
    if [[ -z "$2" ]]; then
      echo "Usage: extract ext <prefix>"
      return 1
    fi
    rename_mode=true
    prefix="$2"
  elif [[ -n "$1" ]]; then
    echo "Usage: extract [ext <prefix>]"
    return 1
  fi

  # collect archives
  local archives=()
  local f
  for f in *.zip *.rar; do
    [[ -f "$f" ]] && archives+=("$f")
  done

  if [[ ${#archives[@]} -eq 0 ]]; then
    echo "No .zip or .rar files found."
    return 1
  fi

  local total=${#archives[@]}
  local i=0

  for archive in "${archives[@]}"; do
    ((i++))
    echo "[$i/$total] $archive"

    case "$archive" in
      *.zip)
        if ! command -v unzip &>/dev/null; then
          echo "  SKIP: install unzip (apt install unzip / brew install unzip)"
          has_errors=true
          continue
        fi
        if $rename_mode; then
          local dir="${prefix}-${count}"
          echo "  -> $dir/"
          unzip -q "$archive" -d "$dir" 2>/dev/null
          if [[ $? -eq 0 ]]; then echo "  ok"; else echo "  FAIL"; has_errors=true; fi
        else
          unzip -q "$archive" 2>/dev/null
          if [[ $? -eq 0 ]]; then echo "  ok"; else echo "  FAIL"; has_errors=true; fi
        fi
        ;;
      *.rar)
        if ! command -v unrar &>/dev/null; then
          echo "  SKIP: install unrar (apt install unrar / brew install unrar)"
          has_errors=true
          continue
        fi
        if $rename_mode; then
          local dir="${prefix}-${count}"
          echo "  -> $dir/"
          mkdir -p "$dir"
          unrar x -y "$archive" "$dir/" 2>/dev/null
          if [[ $? -eq 0 ]]; then echo "  ok"; else echo "  FAIL"; has_errors=true; fi
        else
          unrar x -y "$archive" 2>/dev/null
          if [[ $? -eq 0 ]]; then echo "  ok"; else echo "  FAIL"; has_errors=true; fi
        fi
        ;;
    esac

    ((count++))
  done

  if $has_errors; then
    return 1
  fi
}

# ext - shortcut for rename mode when sourced
ext() {
  extract ext "$@"
}

# if run directly (not sourced), execute the function
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  if [[ "${1:-}" == "ext" ]]; then
    shift
    extract ext "$@"
  else
    extract "$@"
  fi
fi
