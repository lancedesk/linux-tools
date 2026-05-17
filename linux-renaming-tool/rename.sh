#!/bin/bash

rename() {
    local prefix="${1:?Usage: rename <prefix>}"
    local i=1 file ext
    for file in *; do
        [ -f "$file" ] || continue
        ext="${file##*.}"
        if [ "$ext" != "$file" ]; then
            mv -v "$file" "${prefix}-${i}.${ext}"
        else
            mv -v "$file" "${prefix}-${i}"
        fi
        ((i++))
    done
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    case "${1:-}" in
        install|--install)
            SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
            [ -n "$ZSH_VERSION" ] && rc="$HOME/.zshrc" || rc="$HOME/.bashrc"
            grep -qF "source \"$SCRIPT\"" "$rc" 2>/dev/null || echo "source \"$SCRIPT\"" >> "$rc"
            echo "Installed. Run: source $rc"
            echo "Then: rename <prefix>"
            ;;
        *)
            echo "Usage:"
            echo "  source $(basename "$0") && rename <prefix>"
            echo "  $(basename "$0") install"
            ;;
    esac
fi
