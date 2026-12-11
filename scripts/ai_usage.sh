#!/usr/bin/env bash
set -uo pipefail

# How much of the Claude and Codex plan limits is used, as bars, the way the
# Claude usage page draws them. Asks the same endpoints the two CLIs ask, with
# the logins they keep: .credentials.json in each Claude config dir, and
# ~/.codex/auth.json. Neither endpoint is documented, so a field can move
# without notice.
#
# Every Claude config dir with a login gets a section: ~/.claude for claude,
# and ~/.claude-accountN for the claudeN fish functions, each its own account.
#
# In a terminal it stays open: r reloads, any other key closes it, and it
# reloads by itself every five minutes. Piped, it prints once.
#
# Neither login is refreshed here: Claude Code and Codex rotate their own
# tokens, and refreshing behind their back could sign them out. An expired
# login says so instead; starting the CLI once renews it.

for cmd in curl jq; do
    command -v "$cmd" >/dev/null 2>&1 || {
        printf '%s is not installed\n' "$cmd" >&2
        exit 1
    }
done

codex_auth=${CODEX_HOME:-$HOME/.codex}/auth.json

# Each source writes lines of tab-separated fields, read back by draw:
#   plan   <name>
#   row    <label> <percent> <reset time, as date -d reads it, or -> <session|week>
# No field may be empty: read folds a run of tabs into one.
#   error  <message>

# fetch URL HEADER... prints the body, then the HTTP status on a line of its
# own. The headers go through stdin, so the token stays out of the process list.
fetch() {
    local url=$1
    shift
    printf '%s\n' "$@" | curl -sS -m 15 -H @- -w '\n%{http_code}' "$url" 2>/dev/null
}

# http_error STATUS CLI says why a request failed, or nothing when it did not.
http_error() {
    case $1 in
        200) return 1 ;;
        000) printf 'error\tCould not reach the usage service\n' ;;
        401 | 403) printf 'error\tLogin expired: start %s once to renew it\n' "$2" ;;
        *) printf 'error\tUsage request failed (HTTP %s)\n' "$1" ;;
    esac
}

# The Claude accounts, one line each: config dir, then the command that runs
# Claude Code on it. CLAUDE_CONFIG_DIR, when set, stands in for ~/.claude.
# Two dirs logged in to one account are one account: the claudeN dirs come
# first, so their name is the one kept.
claude_accounts() {
    local dir id found=0
    local -A seen=()
    for dir in "$HOME"/.claude-account* "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; do
        [ -f "$dir/.credentials.json" ] || continue
        id=$(jq -r '.claudeAiOauth.accountUuid // empty' "$dir/.credentials.json" 2>/dev/null)
        if [ -n "$id" ]; then
            [ -z "${seen[$id]:-}" ] || continue
            seen[$id]=1
        fi
        case ${dir##*/} in
            .claude-account*) printf '%s\tclaude%s\n' "$dir" "${dir##*/.claude-account}" ;;
            *) printf '%s\tclaude\n' "$dir" ;;
        esac
        found=1
    done
    # With no login anywhere, ~/.claude stands in and says it is logged out.
    [ "$found" = 1 ] || printf '%s\tclaude\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
}

# claude_usage DIR COMMAND
claude_usage() {
    local creds=$1/.credentials.json cli=$2 token expires plan out status
    plan=$(jq -r '.claudeAiOauth.subscriptionType // empty' "$creds" 2>/dev/null)
    [ -z "$plan" ] || printf 'plan\t%s\n' "${plan^}"

    # Logging out leaves the file behind with the token emptied.
    if ! token=$(jq -er '.claudeAiOauth.accessToken // empty | select(length > 0)' "$creds" 2>/dev/null); then
        printf 'error\tLogged out: run %s and log in\n' "$cli"
        return
    fi

    expires=$(jq -r '.claudeAiOauth.expiresAt // 0' "$creds")
    if [ "$expires" -gt 0 ] && [ "$((expires / 1000))" -le "$(date +%s)" ]; then
        printf 'error\tLogin expired: start %s once to renew it\n' "$cli"
        return
    fi

    out=$(fetch https://api.anthropic.com/api/oauth/usage \
        "Authorization: Bearer $token" \
        'anthropic-beta: oauth-2025-04-20')
    status=${out##*$'\n'}
    http_error "$status" "$cli" && return

    printf '%s\n' "${out%$'\n'*}" | jq -r '
        def row($label; $kind):
            select(.) | ["row", $label, (.utilization // 0 | round), (.resets_at // "-"), $kind];
        (.five_hour | row("Current session"; "session")),
        (.seven_day | row("This week"; "week")),
        (.seven_day_opus | row("This week, Opus"; "week")),
        (.seven_day_sonnet | row("This week, Sonnet"; "week"))
        | map(tostring) | @tsv' 2>/dev/null ||
        printf 'error\tUnexpected answer from the usage service\n'
}

codex_usage() {
    local token account out status
    if ! token=$(jq -er '.tokens.access_token' "$codex_auth" 2>/dev/null); then
        printf 'error\tNo ChatGPT login: run codex login\n'
        return
    fi
    account=$(jq -r '.tokens.account_id // empty' "$codex_auth")

    out=$(fetch https://chatgpt.com/backend-api/wham/usage \
        "Authorization: Bearer $token" \
        ${account:+"ChatGPT-Account-Id: $account"} \
        'User-Agent: codex_cli_rs')
    status=${out##*$'\n'}
    http_error "$status" codex && return

    # A plan has one or two windows, and which is which depends on the plan,
    # so each is named by its length.
    printf '%s\n' "${out%$'\n'*}" | jq -r '
        def name:
            if . <= 18000 then "Current session"
            elif . == 604800 then "This week"
            elif . % 86400 == 0 then "\(. / 86400)-day window"
            else "\(. / 3600 | floor)-hour window" end;
        (select(.plan_type) | ["plan", (.plan_type | ascii_upcase[:1] + .[1:])]),
        (.rate_limit | (.primary_window, .secondary_window) | select(.)
            | ["row", (.limit_window_seconds | name), (.used_percent // 0 | round),
               (if .reset_at then "@\(.reset_at)" else "-" end), (if .limit_window_seconds <= 18000 then "session" else "week" end)])
        | map(tostring) | @tsv' 2>/dev/null ||
        printf 'error\tUnexpected answer from the usage service\n'
}

# The colours of the Claude usage page: amber for the session, blue for the week.
bold=$'\e[1m' dim=$'\e[38;5;245m' red=$'\e[38;2;235;100;90m' reset=$'\e[0m'
track=$'\e[38;2;58;58;58m'
declare -A bar_color=([session]=$'\e[38;2;245;179;0m' [week]=$'\e[38;2;47;128;237m')

repeat() {
    local s
    printf -v s '%*s' "$2" ''
    printf '%s' "${s// /$1}"
}

# reset_text WHEN prints "Resets at 2:20 PM" for today, the weekday within the
# week, and the date past that.
reset_text() {
    local epoch now
    # An unused window has no clock running yet.
    if [ "$1" = - ]; then
        printf 'Starts with the next message\n'
        return
    fi
    epoch=$(date -d "$1" +%s 2>/dev/null) || return 0
    # The services answer a second or so either side of the minute.
    epoch=$(((epoch + 30) / 60 * 60))
    now=$(date +%s)
    if [ "$(date -d "@$epoch" +%F)" = "$(date +%F)" ]; then
        date -d "@$epoch" '+Resets at %-I:%M %p'
    elif [ "$((epoch - now))" -lt 518400 ]; then
        date -d "@$epoch" '+Resets %A %-I:%M %p'
    else
        date -d "@$epoch" '+Resets %b %-d, %-I:%M %p'
    fi
}

# draw NAME FILE prints one service: its name and plan, then a bar for each window.
draw() {
    local name=$1 file=$2 kind label pct when plan="" cols width fill
    cols=$(tput cols 2>/dev/null || echo 80)
    # Two spaces each side, 22 for the label, 6 for the percentage.
    width=$((cols - 2 - 22 - 6 - 2))
    [ "$width" -ge 10 ] || width=10

    plan=$(awk -F'\t' '$1 == "plan" { print $2; exit }' "$file")
    printf '\n  %s%s%s' "$bold" "$name" "$reset"
    [ -z "$plan" ] || printf '  %s%s%s' "$dim" "$plan" "$reset"
    printf '\n\n'

    while IFS=$'\t' read -r kind label pct when bar; do
        case $kind in
            error) printf '  %s%s%s\n\n' "$red" "$label" "$reset" ;;
            row)
                [ "$pct" -le 100 ] || pct=100
                fill=$(((pct * width + 50) / 100))
                printf '  %-22s%s%s%s%s%s%5s%%\n' "$label" \
                    "${bar_color[$bar]}" "$(repeat ━ "$fill")" \
                    "$track" "$(repeat ━ $((width - fill)))" "$reset" "$pct"
                printf '  %s%s%s\n\n' "$dim" "$(reset_text "$when")" "$reset"
                ;;
        esac
    done <"$file"
}

tmp=$(mktemp -d)
interactive=0
[ -t 0 ] && [ -t 1 ] && interactive=1

cleanup() {
    rm -rf "$tmp"
    [ "$interactive" = 0 ] || printf '\e[?25h'
}
trap cleanup EXIT

mapfile -t accounts < <(claude_accounts)

load() {
    local i dir cli
    for i in "${!accounts[@]}"; do
        IFS=$'\t' read -r dir cli <<<"${accounts[i]}"
        claude_usage "$dir" "$cli" >"$tmp/claude$i" &
    done
    codex_usage >"$tmp/codex" &
    wait
}

show() {
    local i cli
    [ "$interactive" = 0 ] || printf '\e[H\e[2J'
    for i in "${!accounts[@]}"; do
        cli=${accounts[i]#*$'\t'}
        # One account needs no telling apart.
        if [ "${#accounts[@]}" -gt 1 ]; then
            draw "Claude ($cli)" "$tmp/claude$i"
        else
            draw Claude "$tmp/claude$i"
        fi
    done
    draw Codex "$tmp/codex"
}

if [ "$interactive" = 0 ]; then
    load
    show
    exit
fi

printf '\e[?25l\e[H\e[2J\n  %sLoading…%s' "$dim" "$reset"
while :; do
    load
    show
    printf '  %sUpdated %s  ·  r reload  ·  any other key closes%s' "$dim" "$(date '+%-I:%M %p')" "$reset"
    key=""
    read -rsn1 -t 300 key
    rc=$?
    # Past 128 the wait ran out: reload. Anything else but r closes.
    if [ "$rc" -le 128 ] && { [ "$rc" -ne 0 ] || [[ $key != [rR] ]]; }; then
        break
    fi
    printf '\r\e[K  %sLoading…%s' "$dim" "$reset"
done
