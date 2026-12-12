#!/usr/bin/env bash
set -euo pipefail

# Installs the programs the configs call, then copies the configs that programs
# insist on reading from their own locations.
#
# Usage: install.sh [--wm WM[,WM...]] [--dry-run] [--no-backup] [--no-reload]
#                   [--no-packages]
#        --wm          the window managers to install for: sway (the default,
#                      as swayfx), niri, hyprland, i3, or all
#        --dry-run     print what would happen and change nothing
#        --no-backup   overwrite without keeping the file that was there
#        --no-reload   copy the files and leave running programs alone
#        --no-packages copy the files and install nothing
#
# The packages come first, so that a fresh install ends with every program the
# window manager configs, keybindings and scripts start actually there. Most are
# wanted whatever the desktop; the compositor, its bar, locker, idler, wallpaper
# and portal backend, and the clipboard and screenshot tools of its display
# server come only with the window managers --wm names. The configs for all four
# are copied regardless, being small and inert where nothing reads them. Only
# what is missing is asked for - pacman -T says which, provides included - so a
# second run asks for nothing and does not touch sudo. Repo packages go through
# sudo pacman, the AUR ones through yay or paru, both left interactive so a
# conflict (swayfx replacing sway) is a question and not a surprise. With no
# AUR helper, or not on Arch at all, the missing ones are listed and skipped. A
# failed or declined install is reported and the configs are copied anyway.
#
# Colours, fonts and the rest of the look are not written here: scripts/theme.sh
# writes them into the repo, and this copies the result out. Run theme.sh first
# if a theme or themes/style.sh has just changed.
#
# Only half the repo is listed below, because only half of it is copied. Every
# config a window manager reads by path — dbar, dunst, picom, polybar, rofi, the
# i3status bar, hyprland's hyprlock, hypridle and hyprpaper files, bin/search and
# all of scripts/ — is referenced as $HOME/dotfiles/... from the sway, i3, niri
# and hyprland configs, so it runs from the clone and must not be duplicated into
# ~/.config, where it would go stale. hyprland.lua itself is copied, because
# that is the one path hyprland reads without being told.
#
# vicinae's settings.json is the other file not copied: vicinae rewrites it
# from its settings window, so it is only made to import dotfiles.jsonc, which
# is copied beside it. What is changed in that window wins over the repo.
#
# Anything already identical is left alone, so a second run reports nothing.
#
# This copies one way, repo to home, and overwrites whatever is there. When a
# file in home has drifted ahead — an installer appended to ~/.zshrc, an app
# rewrote its own config — bring that change back into the repo first, or this
# will bury it. --dry-run lists everything that would be replaced, which is the
# cheap way to find out.
#
# btop is the one copied here that rewrites its own config every time it quits,
# settings changed from inside it included. The repo copy goes stale by the program
# being used, so copy ~/.config/btop/btop.conf back into the repo before running
# this, or the last thing changed in btop is what gets overwritten.
#
# A destination that is a symlink is removed and replaced by a real file rather
# than written through. cp follows a link and would overwrite whatever sits at
# the far end, which need not be yours: ~/.config/starship.toml arrived as a
# link into ~/.local/share/mybash. Backups dereference for the same reason, so
# that what is saved is the content that was at risk and not just a path.
#
# Replaced files are kept under ~/.config/dotfiles-backup-<timestamp>, laid out
# the way they sat in home, unless --no-backup says otherwise.
#
# The desktop colour scheme is set from the theme that theme.sh applied last.
# libadwaita and the Qt platform theme take light or dark from there rather than
# from any file, so a light theme on a desktop still set to dark gets its own
# background with libadwaita's light-on-dark text over it - unreadable, and the
# reason this is done here rather than left as advice.
#
# What is running is then told to re-read its configuration, so that a copy and
# a visible change are the same step. Only programs that are actually running
# are touched, and only through the mechanism each one documents: sway, i3 and
# hyprland reload over their IPC, dunst over dunstctl, picom on SIGUSR1, polybar by
# restarting its bars, tmux by sourcing its file again, and foot by switching
# between the theme blocks its config already carries. niri watches its own
# config file and needs nobody's help. dbar is sent the realtime signal its config
# names, when the running bar is actually watching for it - /proc says which
# signals a process catches, and one it does not catch would kill it - and is
# restarted with its own argv otherwise.
#
# This runs whether or not a file changed here, because the configs that are
# read from the clone - dbar, dunst, picom, polybar, the i3 status bar,
# hyprland's hyprlock.conf - are rewritten by theme.sh without this script
# seeing it. Reloading is cheap and
# repeatable; --no-reload turns it off.
#
# The xdg-desktop-portal files pick backends per desktop: gtk and wlr on sway,
# gnome and gtk on niri, hyprland and gtk on hyprland, gtk and wlr for the rest.
# gtk or gnome has to be in each list, since those serve the Settings interface
# Chromium-based browsers read light or dark from; wlr alone, which only does
# screen capture, left Brave light. A compositor installed without its own
# backend is reported at the end, since its screen sharing will not work.
#
# Two things are left to do by hand, printed on the way out: tlp.conf belongs to
# /etc and needs root, and a running helix re-reads its config on `:config-reload`
# - it is not signalled here, because an editor that does not handle the signal
# dies of it and takes unsaved buffers with it. X11 clients also want
# `xrdb -merge ~/.Xresources` before the cursor and colours in it take effect,
# which this runs when xrdb is there.

usage() {
    sed -n '4,${/^#/!q;s/^# \{0,1\}//p}' "$0"
}

root=$(realpath "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/..")
backup=$HOME/.config/dotfiles-backup-$(date +%Y%m%d-%H%M%S)
dry_run=0
keep_backup=1
do_reload=1
do_packages=1
wms=sway

# What every desktop runs, whichever window manager it is, from the Arch repos.
repo_packages=(
    # shells
    git base-devel fish zsh zsh-autosuggestions zsh-syntax-highlighting tmux starship
    # launcher, notifications, clipboard previews, X resources, portals
    rofi dunst libnotify feh xorg-xrdb xdg-desktop-portal xdg-desktop-portal-gtk
    # terminals and what runs in them
    foot alacritty kitty ghostty helix neovim btop yazi
    fzf jq fd ripgrep bat imagemagick chafa libsixel curl mpv yt-dlp trash-cli
    # volume keys, the phone, the desktop colour scheme
    libpulse kdeconnect glib2 gsettings-desktop-schemas
    # the fonts and icons themes/style.sh names
    ttf-jetbrains-mono-nerd adwaita-fonts adwaita-icon-theme noto-fonts-emoji
    papirus-icon-theme
    # to build tools/
    go rust
)

# From the AUR, as package|command. A command already on PATH counts as
# installed, for what was built by hand or came from somewhere else; swayfx has
# none, because plain sway does not understand the blur and corners the sway
# config asks for.
aur_packages=(
    "breezex-cursor-theme|"
    "zsh-theme-powerlevel10k|"
    "brave-bin|brave"
    "vscodium-bin|codium"
    "vicinae-bin|vicinae"
)

# Adds what window manager $1 runs on top of the above: the compositor, its bar,
# locker, idler, wallpaper and portal backend, and the clipboard, screenshot and
# monitor tools of its display server. False for a name it does not know.
add_wm_packages() {
    local wayland=(wl-clipboard cliphist grim slurp satty ddcutil)
    case $1 in
        sway)
            repo_packages+=("${wayland[@]}" swaybg swayidle swaylock xdg-desktop-portal-wlr)
            aur_packages+=("swayfx|" "dbar|dbar")
            ;;
        niri)
            repo_packages+=("${wayland[@]}" niri swaybg swayidle swaylock xdg-desktop-portal-gnome)
            aur_packages+=("dbar|dbar")
            ;;
        hyprland)
            repo_packages+=("${wayland[@]}" hyprland hyprlock hypridle hyprpaper xdg-desktop-portal-hyprland)
            aur_packages+=("dbar|dbar")
            ;;
        i3)
            repo_packages+=(i3-wm i3status-rust i3lock picom flameshot xclip xsel xdotool xorg-xrandr)
            aur_packages+=("kbdd-git|kbdd")
            ;;
        *) return 1 ;;
    esac
}

# src|dst, one per line. src is relative to the repo, dst absolute.
targets() {
    cat <<EOF
config/niri/config.kdl|$HOME/.config/niri/config.kdl
config/sway/config|$HOME/.config/sway/config
config/hypr/hyprland.lua|$HOME/.config/hypr/hyprland.lua
config/i3/config|$HOME/.config/i3/config
config/foot/foot.ini|$HOME/.config/foot/foot.ini
config/alacritty/alacritty.toml|$HOME/.config/alacritty/alacritty.toml
config/kitty/kitty.conf|$HOME/.config/kitty/kitty.conf
config/ghostty/config|$HOME/.config/ghostty/config
config/helix/config.toml|$HOME/.config/helix/config.toml
config/nvim/lua/plugins/theme.lua|$HOME/.config/nvim/lua/plugins/theme.lua
config/nvim/colors/dotfiles.lua|$HOME/.config/nvim/colors/dotfiles.lua
config/btop/btop.conf|$HOME/.config/btop/btop.conf
config/btop/themes/dotfiles.theme|$HOME/.config/btop/themes/dotfiles.theme
config/yazi/theme.toml|$HOME/.config/yazi/theme.toml
config/starship/starship.toml|$HOME/.config/starship.toml
config/gtk-3.0/gtk.css|$HOME/.config/gtk-3.0/gtk.css
config/gtk-3.0/settings.ini|$HOME/.config/gtk-3.0/settings.ini
config/gtk-4.0/gtk.css|$HOME/.config/gtk-4.0/gtk.css
config/gtk-4.0/settings.ini|$HOME/.config/gtk-4.0/settings.ini
config/gtk-2.0/gtkrc.mine|$HOME/.gtkrc-2.0.mine
config/qt/kdeglobals|$HOME/.config/kdeglobals
config/qt/Dotfiles.colors|$HOME/.local/share/color-schemes/Dotfiles.colors
config/xdg-desktop-portal/portals.conf|$HOME/.config/xdg-desktop-portal/portals.conf
config/xdg-desktop-portal/sway-portals.conf|$HOME/.config/xdg-desktop-portal/sway-portals.conf
config/xdg-desktop-portal/niri-portals.conf|$HOME/.config/xdg-desktop-portal/niri-portals.conf
config/xdg-desktop-portal/hyprland-portals.conf|$HOME/.config/xdg-desktop-portal/hyprland-portals.conf
config/xdg-desktop-portal-wlr/config|$HOME/.config/xdg-desktop-portal-wlr/config
config/systemd/user/trash-empty.service|$HOME/.config/systemd/user/trash-empty.service
config/systemd/user/trash-empty.timer|$HOME/.config/systemd/user/trash-empty.timer
config/rn/theme.toml|$HOME/.config/rn/theme.toml
config/rn/scripts/rates|$HOME/.config/rn/scripts/rates
config/rn/scripts/text|$HOME/.config/rn/scripts/text
config/vicinae/dotfiles.jsonc|$HOME/.config/vicinae/dotfiles.jsonc
config/vicinae/dotfiles.toml|$HOME/.local/share/vicinae/themes/dotfiles.toml
config/vicinae/vicinae.desktop|$HOME/.local/share/applications/vicinae.desktop
tmux/.tmux.conf|$HOME/.tmux.conf
zsh/.zshrc|$HOME/.zshrc
.Xresources|$HOME/.Xresources
.Xdefaults|$HOME/.Xdefaults
.spacemacs|$HOME/.spacemacs
EOF
}

# fish is the one file that is sourced rather than copied, so that editing the
# clone changes the running shell. Everything else in config/fish is reached
# from there: config.fish puts config/fish/functions on fish_function_path.
fish_line="source \$HOME/dotfiles/config/fish/config.fish"

installed=0
skipped=0
backed_up=0
portal_changed=0

say() { printf '  %-10s %s\n' "$1" "$2"; }

# Keeps the file that is about to be overwritten, once per run, under one
# timestamped directory that mirrors the path it came from.
#
# A symlink is dereferenced on the way in: copying the link itself would save
# nothing but a path, and the content it points at is exactly what is at risk.
save() {
    local dst=$1 rel=${1#"$HOME"/} dest
    ((keep_backup)) || return 0
    dest=$backup/$rel
    ((dry_run)) && return 0
    mkdir -p "$(dirname "$dest")"
    cp -L "$dst" "$dest" 2>/dev/null || cp -a "$dst" "$dest"
    ((++backed_up))
}

put() {
    local src=$root/$1 dst=$2
    if [[ ! -f $src ]]; then
        say "missing" "${1} is not in the repo" >&2
        return 1
    fi
    if [[ -f $dst ]] && cmp -s "$src" "$dst"; then
        ((++skipped))
        return 0
    fi
    if [[ -e $dst || -L $dst ]]; then
        save "$dst"
        if [[ -L $dst ]]; then
            say "replace" "${dst/#"$HOME"/\~} (was a link to $(readlink "$dst"))"
        else
            say "replace" "${dst/#"$HOME"/\~}"
        fi
    else
        say "create" "${dst/#"$HOME"/\~}"
    fi
    ((++installed))
    [[ $dst == "$HOME"/.config/xdg-desktop-portal/* || $dst == "$HOME"/.config/xdg-desktop-portal-wlr/* ]] && portal_changed=1
    ((dry_run)) && return 0
    mkdir -p "$(dirname "$dst")"
    # The link is removed rather than written through. cp follows a symlink and
    # would overwrite whatever it points at, which is somebody else's file:
    # ~/.config/starship.toml is a link into ~/.local/share/mybash.
    rm -f "$dst"
    cp "$src" "$dst"
}

# fish: the target holds one source line, not a copy of the config.
put_fish() {
    local dst=$HOME/.config/fish/config.fish
    if [[ -f $dst ]] && [[ $(cat "$dst") == "$fish_line" ]]; then
        ((++skipped))
        return 0
    fi
    if [[ -e $dst || -L $dst ]]; then
        save "$dst"
        say "replace" "${dst/#"$HOME"/\~} (source line)"
    else
        say "create" "${dst/#"$HOME"/\~} (source line)"
    fi
    ((++installed))
    ((dry_run)) && return 0
    mkdir -p "$(dirname "$dst")"
    rm -f "$dst"
    printf '%s\n' "$fish_line" >"$dst"
}

# vicinae: settings.json is vicinae's own, rewritten from its settings window,
# so it is not copied over. It only has to import dotfiles.jsonc, which is
# copied beside it; the import is added to whatever is there, and nothing else
# in the file is touched.
vicinae_import=dotfiles.jsonc

put_vicinae_import() {
    local dst=$HOME/.config/vicinae/settings.json
    if [[ -f $dst ]] && grep -qF "\"$vicinae_import\"" "$dst"; then
        ((++skipped))
        return 0
    fi
    if [[ -s $dst ]]; then
        save "$dst"
        say "update" "${dst/#"$HOME"/\~} (imports $vicinae_import)"
    else
        say "create" "${dst/#"$HOME"/\~} (imports $vicinae_import)"
    fi
    ((++installed))
    ((dry_run)) && return 0
    mkdir -p "$(dirname "$dst")"
    if [[ ! -s $dst ]]; then
        printf '{\n   "imports": ["%s"]\n}\n' "$vicinae_import" >"$dst"
    elif grep -q '"imports": *\[ *\]' "$dst"; then
        sed -i "s|\"imports\": *\[ *\]|\"imports\": [\"$vicinae_import\"]|" "$dst"
    elif grep -q '"imports"' "$dst"; then
        sed -i "s|\"imports\": *\[|&\"$vicinae_import\", |" "$dst"
    else
        # vicinae writes the braces of the object on lines of their own, or {}.
        sed -i "0,/^{\$/s||{\n   \"imports\": [\"$vicinae_import\"],|; s|^{}\$|{ \"imports\": [\"$vicinae_import\"] }|" "$dst"
    fi
}

# The names in $@ that nothing installed provides. pacman -T prints exactly
# those, and exits non-zero when there are any.
unsatisfied() {
    pacman -T "$@" || true
}

# $@ once each, in order: two window managers ask for the same Wayland tools.
uniq_args() {
    printf '%s\n' "$@" | awk '!seen[$0]++'
}

install_packages() {
    local wanted=() missing=() entries=() aur=() entry pkg cmd helper
    ((do_packages)) || return 0
    mapfile -t wanted < <(uniq_args "${repo_packages[@]}")
    if ! command -v pacman >/dev/null; then
        say "skip" "packages: no pacman here; install by hand: ${wanted[*]}" >&2
        return 0
    fi

    mapfile -t missing < <(unsatisfied "${wanted[@]}")
    if ((${#missing[@]})); then
        say "package" "${missing[*]}"
        if ! ((dry_run)) && ! sudo pacman -S --needed "${missing[@]}"; then
            say "failed" "pacman; carrying on with the configs" >&2
        fi
    fi

    mapfile -t entries < <(uniq_args "${aur_packages[@]}")
    for entry in "${entries[@]}"; do
        IFS='|' read -r pkg cmd <<<"$entry"
        [[ -n $cmd ]] && command -v "$cmd" >/dev/null && continue
        [[ -n $(unsatisfied "$pkg") ]] && aur+=("$pkg")
    done
    ((${#aur[@]})) || return 0
    helper=$(command -v paru || command -v yay || true)
    if [[ -z $helper ]]; then
        say "missing" "no AUR helper (paru or yay) for: ${aur[*]}" >&2
        return 0
    fi
    say "aur" "${aur[*]}"
    if ! ((dry_run)) && ! "$helper" -S --needed "${aur[@]}"; then
        say "failed" "${helper##*/}; carrying on with the configs" >&2
    fi
}

while (($#)); do
    case $1 in
        --dry-run) dry_run=1 ;;
        --no-backup) keep_backup=0 ;;
        --no-reload) do_reload=0 ;;
        --no-packages) do_packages=0 ;;
        --wm)
            (($# > 1)) || { usage >&2; exit 2; }
            wms=$2
            shift
            ;;
        --wm=*) wms=${1#--wm=} ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

[[ $wms == all ]] && wms=sway,niri,hyprland,i3
IFS=, read -ra wm_list <<<"$wms"
((${#wm_list[@]})) || { usage >&2; exit 2; }
for wm in "${wm_list[@]}"; do
    if ! add_wm_packages "$wm"; then
        echo "install.sh: unknown window manager '$wm'; want sway, niri, hyprland, i3 or all" >&2
        exit 2
    fi
done

((dry_run)) && echo "Dry run; nothing is written."

install_packages

while IFS='|' read -r src dst; do
    [[ -n $src ]] || continue
    put "$src" "$dst"
done < <(targets)
put_fish
put_vicinae_import

# light or dark, as the theme applied last asked for; empty when there is no
# readable theme to ask. Both the desktop setting and foot's colours want this.
theme_scheme() {
    local name file
    name=$(cat "$root/themes/current" 2>/dev/null) || return 0
    [[ -n ${name:-} ]] || return 0
    if [[ $name == */* ]]; then file=$name; else file=$root/themes/$name.sh; fi
    [[ -r $file ]] || return 0

    # Sourced in a subshell: these files set THEME_* wholesale and this script
    # has no business carrying them afterwards.
    (
        # shellcheck disable=SC1090
        THEME_SCHEME=dark
        source "$root/themes/gruvbox.sh" 2>/dev/null
        source "$file" 2>/dev/null
        [[ $THEME_SCHEME == light ]] && echo light || echo dark
    )
}

# The theme applied last decides whether the desktop asks for light or dark.
sync_scheme() {
    local name scheme want have
    name=$(cat "$root/themes/current" 2>/dev/null) || return 0
    scheme=$(theme_scheme)
    [[ -n $scheme ]] || return 0
    command -v gsettings >/dev/null || return 0

    [[ $scheme == light ]] && want=prefer-light || want=prefer-dark
    have=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d \')
    [[ $have == "$want" ]] && return 0
    say "scheme" "$want (was $have), for $name"
    ((dry_run)) && return 0
    gsettings set org.gnome.desktop.interface color-scheme "$want"
}

# X11 clients read the resource database once, at load.
sync_xrdb() {
    command -v xrdb >/dev/null || return 0
    [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]] || return 0
    [[ -f $HOME/.Xresources ]] || return 0
    ((dry_run)) && return 0
    xrdb -merge "$HOME/.Xresources" 2>/dev/null || true
}

# --- Telling what is running to re-read what was just written ---------------
#
# Every one of these is a no-op unless that program is running, so the same
# script is correct on a machine that has none of them, and a failure to reload
# is never a failure to install: the files are already on disk by this point.

running() { pgrep -x "$1" >/dev/null 2>&1; }

reload_sway() {
    [[ -n ${SWAYSOCK:-} ]] || return 0
    command -v swaymsg >/dev/null || return 0
    say "reload" "sway"
    ((dry_run)) || swaymsg -q reload || true
}

reload_i3() {
    command -v i3-msg >/dev/null || return 0
    running i3 || return 0
    say "reload" "i3"
    ((dry_run)) || i3-msg -q reload >/dev/null 2>&1 || true
}

# Hyprland watches its own config, but this replaces the file rather than writing
# through it - rm then cp, so the watcher can be left holding the old inode. It is
# cheap to ask outright, and the ask is what makes a copy and a visible change one
# step.
reload_hyprland() {
    [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || return 0
    command -v hyprctl >/dev/null || return 0
    say "reload" "hyprland"
    ((dry_run)) || hyprctl reload >/dev/null 2>&1 || true
}

# dunst was started with -config pointing into the clone, so the reload has to
# name the same file. Left bare it would re-read the default path instead and
# quietly forget the theme.
reload_dunst() {
    command -v dunstctl >/dev/null || return 0
    running dunst || return 0
    say "reload" "dunst"
    ((dry_run)) || dunstctl reload "$root/config/dunst/dunstrc" >/dev/null 2>&1 || true
}

reload_picom() {
    running picom || return 0
    say "reload" "picom"
    ((dry_run)) || pkill -USR1 -x picom || true
}

reload_polybar() {
    command -v polybar-msg >/dev/null || return 0
    running polybar || return 0
    say "reload" "polybar"
    ((dry_run)) || polybar-msg cmd restart >/dev/null 2>&1 || true
}

reload_tmux() {
    command -v tmux >/dev/null || return 0
    tmux has-session >/dev/null 2>&1 || return 0
    say "reload" "tmux"
    ((dry_run)) || tmux source-file "$HOME/.tmux.conf" >/dev/null 2>&1 || true
}

# foot has no config reload. What it does have is [colors-dark] and
# [colors-light] in the file it already read, and a signal that chooses between
# them - which is the half of foot.ini a theme change actually moves.
reload_foot() {
    local scheme
    running foot || return 0
    scheme=$(theme_scheme)
    [[ -n $scheme ]] || return 0
    say "reload" "foot ($scheme colours)"
    ((dry_run)) && return 0
    if [[ $scheme == light ]]; then
        pkill -USR2 -x foot || true
    else
        pkill -USR1 -x foot || true
    fi
}

# ghostty does not watch its config file, but it rereads it on SIGUSR2, which
# covers the colours and the font. Its own windows are one process under
# gtk-single-instance, so one signal reaches all of them.
reload_ghostty() {
    running ghostty || return 0
    say "reload" "ghostty"
    ((dry_run)) || pkill -USR2 -x ghostty || true
}

# The realtime signal offset the bar's config asks to be re-read on, if it asks.
dbar_reload_offset() {
    sed -n 's/^[[:space:]]*reload_signal[[:space:]]*=[[:space:]]*\([0-9]\{1,\}\).*/\1/p' \
        "$root/config/dbar/config.toml" 2>/dev/null | head -n 1
}

# Whether process $1 has a handler installed for signal number $2.
#
# SigCgt in /proc/PID/status is the mask of signals the process catches, one bit per
# signal, so this is the process itself answering rather than a guess from its config.
# It has to be asked: a realtime signal that nothing catches kills what it is sent to.
catches() {
    local mask
    mask=$(sed -n 's/^SigCgt:[[:space:]]*//p' "/proc/$1/status" 2>/dev/null) || return 1
    [[ -n $mask ]] || return 1
    (((0x$mask >> ($2 - 1)) & 1))
}

# dbar reads its config once. A bar whose config names a reload signal, and that was
# started late enough to be watching for it, is told to read the file again; anything
# else is restarted. Signalling is worth the check because a restart takes the tray with
# it - every application has to register with the new bar, and some never do until they
# are restarted themselves.
reload_dbar() {
    local offset number pid
    command -v dbar >/dev/null || return 0
    running dbar || return 0
    offset=$(dbar_reload_offset)
    number=""
    [[ -n $offset ]] && number=$(kill -l "RTMIN+$offset" 2>/dev/null || true)
    for pid in $(pgrep -x dbar); do
        if [[ -n $number ]] && catches "$pid" "$number"; then
            say "reload" "dbar (SIGRTMIN+$offset)"
            ((dry_run)) || kill -s "RTMIN+$offset" "$pid" 2>/dev/null || true
            continue
        fi
        say "reload" "dbar (restart)"
        ((dry_run)) && continue
        restart_dbar "$pid"
    done
}

# Start a bar again with the argv it was started with, because sway and niri start it
# differently: niri points it at a copy under $XDG_RUNTIME_DIR with the layer rewritten,
# and that copy is regenerated here or the restart would put the pre-theme file back on
# screen. The rewrite is the line in config/niri/config.kdl, and the two have to move
# together.
restart_dbar() {
    local pid=$1 conf i argv
    mapfile -d '' -t argv <"/proc/$pid/cmdline" 2>/dev/null || return 0
    ((${#argv[@]})) || return 0
    conf=""
    for ((i = 0; i < ${#argv[@]}; i++)); do
        [[ ${argv[i]} == -c ]] && conf=${argv[i + 1]:-}
    done
    if [[ -n $conf && $conf != "$root"/* && -f $root/config/dbar/config.toml ]]; then
        sed 's/^layer = "bottom"$/layer = "top"/' \
            "$root/config/dbar/config.toml" >"$conf"
    fi
    kill "$pid" 2>/dev/null || return 0
    # Wait for the surface to go before asking for another one.
    for _ in $(seq 20); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    setsid "${argv[@]}" >/dev/null 2>&1 &
}

# xdg-desktop-portal reads its backend choice once, at startup. Unlike the rest,
# it is restarted only when one of its files changed: a restart drops any screen
# share in progress. Apps that already asked it for the colour scheme, Brave and
# the other Chromiums included, want restarting too.
# The rn launcher re-reads its theme when asked; the daemon is what draws it.
reload_rn() {
    command -v rn >/dev/null || return 0
    running rn-daemon || return 0
    say "reload" "rn"
    ((dry_run)) || rn reload >/dev/null 2>&1 || true
}

reload_portal() {
    ((portal_changed)) || return 0
    systemctl --user -q is-active xdg-desktop-portal.service 2>/dev/null || return 0
    say "restart" "xdg-desktop-portal"
    ((dry_run)) || systemctl --user restart xdg-desktop-portal.service || true
    # xdg-desktop-portal-wlr reads its chooser config at startup as well
    systemctl --user -q is-active xdg-desktop-portal-wlr.service 2>/dev/null || return 0
    say "restart" "xdg-desktop-portal-wlr"
    ((dry_run)) || systemctl --user restart xdg-desktop-portal-wlr.service || true
}

reload_running() {
    ((do_reload)) || return 0
    # niri watches its own config file and has already reloaded from the copy
    # above; alacritty and kitty watch theirs. None of the three is signalled.
    reload_sway
    reload_i3
    reload_hyprland
    reload_dunst
    reload_picom
    reload_polybar
    reload_tmux
    reload_foot
    reload_ghostty
    reload_dbar
    reload_rn
    reload_portal
}

# The backend each compositor's portal file names first, as compositor|backend.
check_portals() {
    local wm backend
    while IFS='|' read -r wm backend; do
        command -v "$wm" >/dev/null || continue
        [[ -f /usr/share/xdg-desktop-portal/portals/$backend.portal ]] && continue
        say "missing" "xdg-desktop-portal-$backend, for $wm: pacman -S xdg-desktop-portal-$backend" >&2
    done <<EOF
sway|wlr
niri|gnome
Hyprland|hyprland
EOF
}

# Empties trash older than 30 days. Only once trash-cli is there to do it.
enable_trash_timer() {
    command -v trash-empty >/dev/null || return 0
    say "enable" "trash-empty.timer"
    ((dry_run)) && return 0
    { systemctl --user daemon-reload && systemctl --user enable --now trash-empty.timer; } || true
}

sync_scheme
sync_xrdb
reload_running
check_portals
enable_trash_timer

printf '\n%d %s, %d already current' "$installed" \
    "$( ((dry_run)) && echo "to install" || echo installed )" "$skipped"
((backed_up)) && printf ', %d saved under %s' "$backed_up" "${backup/#"$HOME"/\~}"
printf '.\n'

cat <<'EOF'

Not copied, on purpose:
  etc/tlp.conf          belongs to /etc and needs root:
                        sudo cp etc/tlp.conf /etc/tlp.conf
  dbar, dunst, picom, polybar, rofi, i3/status.toml, bin, scripts
  hypr/hyprlock.conf, hypr/hypridle.conf, hypr/hyprpaper.conf
                        read from the clone by the window manager configs

Reloaded above, where the program was running: sway, i3, hyprland, dunst, picom,
polybar, tmux, foot's colour block, ghostty, dbar on its reload signal, or by
restarting it when the running bar predates the signal, and xdg-desktop-portal
when its config changed. niri, alacritty, kitty and vicinae watch their own
config files. Left by hand: a running helix wants `:config-reload` typed into it,
since an editor that does not handle the signal dies of it, and GTK and Qt
apps, and browsers, pick up colours when they next start. The
desktop colour scheme and the X resource database were handled above.
EOF
