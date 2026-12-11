#!/usr/bin/env bash
set -euo pipefail

# Opens vicinae, starting its server first when it is not running, so a key
# binding works whether or not anything started the server at login.
#
# Usage: vicinae.sh [root|apps|clipboard|files|text|server|restart]
#
#   root       toggle the launcher on its root search (the default)
#   apps       toggle it on the installed applications alone
#   clipboard  toggle it on the clipboard history
#   files      toggle it on the file search
#   text       search the text inside files, as scripts/content_search.sh does
#   server     only make sure the server is running
#   restart    stop the server and start it again, to pick up the flags below
#
# The server is started lean:
#   - Qt Quick draws through Vulkan when a Vulkan driver is installed. Qt's
#     default, OpenGL, costs about 40 MB more on Mesa, whose GL driver pulls
#     in twice as much of LLVM. Not software rendering, which saves more but
#     skips vicinae's shaders: the window frame and the selected row vanish.
#     An exported QSG_RHI_BACKEND (opengl, vulkan) wins.
#   - No node process for TypeScript (Raycast) extensions, about 65 MB; the
#     built-in commands do not need it. VICINAE_EXTENSIONS=1 starts it.
#
# Everything is drawn 10% larger. vicinae sets its icons in pixels, so its font
# size alone would leave them small; Qt's scale factor grows both. It grows the
# window as well, which is why launcher_window.size in theme.sh is 10% under
# the size it ends up on screen. An exported QT_SCALE_FACTOR wins.
scale=1.1

server_running() { vicinae ping >/dev/null 2>&1; }

start_server() {
    local flags=() rhi=${QSG_RHI_BACKEND:-}
    [ "${VICINAE_EXTENSIONS:-0}" = 1 ] || flags+=(--no-extension-runtime)
    if [ -z "$rhi" ] && compgen -G '/usr/share/vulkan/icd.d/*.json' >/dev/null; then
        rhi=vulkan
    fi

    env ${rhi:+QSG_RHI_BACKEND="$rhi"} QT_SCALE_FACTOR="${QT_SCALE_FACTOR:-$scale}" \
        setsid -f vicinae server "${flags[@]}" >/dev/null 2>&1

    # The first start loads the app list and the file index; a deeplink sent
    # before the server answers would be lost.
    for _ in {1..50}; do
        server_running && return 0
        sleep 0.1
    done

    printf 'vicinae server did not start; see `vicinae logs`\n' >&2
    return 1
}

# The server and what it runs: its helpers under libexec, and the node
# extension runtime. Matched from the start of the command line, so a process
# that only mentions one of these paths in its arguments is left alone.
processes='^vicinae-server|^/[^ ]*/libexec/vicinae/|^[^ ]*node [^ ]*/vicinae/extension-manager\.js'

# vicinae's own way out (vicinae://kill) runs its destructors, which abort in
# the file indexer and leave node behind, so everything is sent SIGTERM at
# once instead. This also clears what a crashed server left running.
stop_server() {
    pkill -u "$(id -u)" -f "$processes" || true
    for _ in {1..30}; do
        pgrep -u "$(id -u)" -f "$processes" >/dev/null || return 0
        sleep 0.1
    done
    pkill -KILL -u "$(id -u)" -f "$processes" || true
}

# The text view: the contents of a directory searched with rg, the way
# content_search.sh does it in fzf, as three vicinae menus - where, what, which
# match. A vicinae menu filters the list it was handed and cannot rerun rg on
# every key, so the search runs once, on Return, and the matches can then be
# narrowed by typing. The recent directories are content_search.sh's.
text_history=${XDG_STATE_HOME:-$HOME/.local/state}/content_search/history
other_dir='Other directory…'

menu() { vicinae dmenu --no-quick-look "$@"; }

text_dir() {
    local dir
    dir=$(
        {
            tac "$text_history" 2>/dev/null | awk '!seen[$0]++' | grep -Fvx "$HOME" | head -n 10
            printf '%s\n' "$HOME" "$other_dir"
        } | menu -n 'Search text in' -p 'Directory'
    ) || return 1
    if [ "$dir" = "$other_dir" ]; then
        dir=$(
            fd --type d --hidden --absolute-path --exclude .git --exclude node_modules \
                --exclude .cache --exclude target --exclude .venv . "$HOME" 2>/dev/null |
                menu -n 'Search text in' -p 'Find a directory'
        ) || return 1
    fi
    # fd ends a directory with a slash; the history keeps one spelling.
    [ "$dir" = / ] || dir=${dir%/}
    [ -d "$dir" ] && printf '%s\n' "$dir"
}

text_search() {
    local dir query matches match file line rest here where
    dir=$(text_dir) || return 0
    where=${dir/#"$HOME"/\~}

    # A menu with nothing in it hands back what was typed when Return is
    # pressed. Until then it says "No results", so the labels say what to do.
    query=$(menu -n "Return searches $where" -p "Text to find in $where, then Return" </dev/null) || return 0
    [ -n "$query" ] || return 0

    # The path is given even though it is the working directory: without one,
    # rg reads stdin whenever stdin is not a terminal, which under sway it is not.
    matches=$(
        cd "$dir" &&
            rg --color=never --ignore-case --fixed-strings --hidden --follow \
                --line-number --no-heading --max-columns 300 --max-columns-preview \
                --glob '!.git' --glob '!node_modules' --glob '!vendor' --glob '!target' \
                --glob '!.venv' --glob '!.cache' -- "$query" . 2>/dev/null |
                sed 's|^\./||' | head -n 2000
    ) || true
    [ -n "$matches" ] || matches="No matches for $query"

    match=$(printf '%s\n' "$matches" | menu -n "\"$query\" in $where" -p 'Filter the matches') || return 0
    file=${match%%:*}
    rest=${match#*:}
    line=${rest%%:*}
    [[ $line =~ ^[0-9]+$ ]] || line=1
    [ -f "$dir/$file" ] || return 0

    mkdir -p "${text_history%/*}"
    { grep -Fvx "$dir" "$text_history" 2>/dev/null || true; printf '%s\n' "$dir"; } |
        tail -n 50 >"$text_history.tmp"
    mv "$text_history.tmp" "$text_history"

    here=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
    source "$here/lib/wm.sh"
    source "$here/lib/open.sh"
    open_file "$dir/$file" "$line"
}

command -v vicinae >/dev/null 2>&1 || {
    printf 'vicinae is not installed; run scripts/install.sh\n' >&2
    exit 1
}

view=${1:-root}

if [ "$view" = restart ]; then
    stop_server
    start_server
    exit
fi

server_running || { stop_server; start_server; }

case "$view" in
    root) exec vicinae toggle ;;
    apps) exec vicinae deeplink 'vicinae://launch/applications?toggle=true' ;;
    clipboard) exec vicinae deeplink 'vicinae://launch/clipboard/history?toggle=true' ;;
    files) exec vicinae deeplink 'vicinae://launch/files/search?toggle=true' ;;
    text) text_search ;;
    server) ;;
    *)
        printf 'usage: %s [root|apps|clipboard|files|text|server|restart]\n' "${0##*/}" >&2
        exit 2
        ;;
esac
