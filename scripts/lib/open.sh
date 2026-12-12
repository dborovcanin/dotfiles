# Opens a file at a line, in the first editor there is: codium, code, then
# $EDITOR (vim and nvim in a foot window), then xdg-open without the line.
# Used by scripts/content_search.sh, the text view of scripts/vicinae.sh and
# rn's text search script (config/rn/scripts/text).
# Needs wm_exec from lib/wm.sh, sourced first.
#
# Usage: open_file <file> <line>

open_file() {
  local file="$1"
  local line="$2"
  local cmd inner

  if command -v codium >/dev/null 2>&1; then
    printf -v cmd 'codium --goto %q' "$file:$line"
    wm_exec "$cmd"
  elif command -v code >/dev/null 2>&1; then
    printf -v cmd 'code --goto %q' "$file:$line"
    wm_exec "$cmd"
  elif [ -n "${EDITOR:-}" ]; then
    case "$EDITOR" in
      *nvim*|*vim*)
        printf -v inner '%s +%s %q' "$EDITOR" "$line" "$file"
        printf -v cmd 'foot sh -lc %q' "$inner"
        wm_exec "$cmd"
        ;;
      *code*|*codium*)
        printf -v cmd '%s --goto %q' "$EDITOR" "$file:$line"
        wm_exec "$cmd"
        ;;
      *)
        printf -v inner '%s %q' "$EDITOR" "$file"
        printf -v cmd 'foot sh -lc %q' "$inner"
        wm_exec "$cmd"
        ;;
    esac
  else
    printf -v cmd 'xdg-open %q' "$file"
    wm_exec "$cmd"
  fi
}
