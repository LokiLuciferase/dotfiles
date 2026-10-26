#!/usr/bin/env bash
# Ubuntu 26.04 / GNOME 50 profile to make GNOME tolerable for i3 users.
set -euo pipefail

case "${1:---dry-run}" in
    --dry-run|--apply) mode="${1:---dry-run}" ;;
    *) echo "Usage: bash $0 [--dry-run|--apply]"; exit 1 ;;
esac

command -v gsettings >/dev/null
command -v dconf >/dev/null
schemas=$(gsettings list-schemas)
settings=()
add() { settings+=("$1|$2|$3"); }
has_schema() { grep -Fxq "$1" <<< "$schemas"; }

wm=org.gnome.desktop.wm.keybindings
prefs=org.gnome.desktop.wm.preferences
shell=org.gnome.shell.keybindings
media=org.gnome.settings-daemon.plugins.media-keys

# Stable workspace numbers; all monitors switch together (unlike i3).
add org.gnome.mutter dynamic-workspaces false
add org.gnome.mutter workspaces-only-on-primary false
add "$prefs" num-workspaces 10
for workspace in {1..10}; do
    digit=$((workspace % 10))
    add "$wm" "switch-to-workspace-$workspace" "['<Super>$digit']"
    add "$wm" "move-to-workspace-$workspace" "['<Super><Shift>$digit']"
done
# Both Shell and Ubuntu Dock otherwise consume these keys.
for digit in {1..9}; do
    add "$shell" "switch-to-application-$digit" '[]'
done
if has_schema org.gnome.shell.extensions.dash-to-dock; then
    add org.gnome.shell.extensions.dash-to-dock hot-keys false
fi

# Individual windows, including other workspaces, rather than application groups.
add "$wm" switch-applications '[]'
add "$wm" switch-applications-backward '[]'
add "$wm" switch-windows "['<Super>Tab', '<Alt>Tab']"
add "$wm" switch-windows-backward "['<Super><Shift>Tab', '<Alt><Shift>Tab']"
add org.gnome.shell.window-switcher current-workspace-only false

# Use GNOME's launcher, default terminal, default browser, and Files.
add "$wm" show-desktop "['<Control><Super>d', '<Control><Alt>d']"
add "$shell" toggle-overview "['<Super>d', '<Super>F1']"
add "$media" terminal "['<Super>Return', '<Control><Alt>t']"
add "$media" www "['<Super>b']"
add "$shell" focus-active-notification '[]'
add "$media" home "['<Super>n']"

add "$wm" close "['<Super><Shift>q', '<Alt>F4']"
add "$wm" toggle-fullscreen "['<Super>f']"
add "$wm" toggle-maximized "['<Super>e', '<Alt>F10']"
add "$wm" begin-resize "['<Super>r', '<Alt>F8']"
# Avoid hiding/locking windows when reaching for i3 split/focus keys.
add "$wm" minimize '[]'
add "$media" screensaver "['<Control><Alt>l']"
add "$shell" screenshot "['<Super>Print', '<Shift>Print']"
add "$shell" show-screenshot-ui "['Print', '<Super><Shift>Print']"

# Translate setxkbmap to GNOME's Wayland-aware input settings.
# GNOME handles Alt+Space itself; do not also set grp:alt_space_toggle.
add org.gnome.desktop.input-sources sources "[('xkb', 'us'), ('xkb', 'at+nodeadkeys')]"
add org.gnome.desktop.input-sources xkb-options "['caps:escape', 'eurosign:e', 'lv3:ralt_switch', 'altwin:menu_win']"
add "$wm" activate-window-menu "['<Super><Alt>space']"
add "$wm" switch-input-source "['<Alt>space', '<Super>space']"
add "$wm" switch-input-source-backward "['<Alt><Shift>space', '<Super><Shift>space']"

# i3-like pointer focus and quick transitions, with the Ubuntu appearance intact.
add "$prefs" focus-mode "'sloppy'"
add "$prefs" auto-raise false
add "$prefs" mouse-button-modifier "'<Super>'"
add "$prefs" resize-with-right-button true
add org.gnome.desktop.interface enable-animations false
add org.gnome.desktop.interface enable-hot-corners false

# Configure Ubuntu's bundled extension if present; install/enable nothing.
if has_schema org.gnome.shell.extensions.tiling-assistant; then
    tiling=org.gnome.shell.extensions.tiling-assistant
    add "$tiling" enable-tiling-popup false
    add "$tiling" window-gap 0
    add "$tiling" dynamic-keybinding-behavior 0
    # Shift+Super moves/tiles, as in i3. Retain Ubuntu's original shortcuts too.
    add "$tiling" tile-left-half "['<Super><Shift>Left', '<Super>Left', '<Super>KP_4']"
    add "$tiling" tile-right-half "['<Super><Shift>Right', '<Super>Right', '<Super>KP_6']"
    add "$tiling" tile-top-half "['<Super><Shift>Up', '<Super>KP_8']"
    add "$tiling" tile-bottom-half "['<Super><Shift>Down', '<Super>KP_2']"
    # These otherwise compete for Shift+Super+arrows. Add Control for monitors.
    for direction in Left Right Up Down; do
        add "$wm" "move-to-monitor-${direction,,}" "['<Super><Control><Shift>$direction']"
    done
fi

# Check all keys before writing. These schemas all have paths matching their IDs.
for setting in "${settings[@]}"; do
    IFS='|' read -r schema key value <<< "$setting"
    gsettings get "$schema" "$key" >/dev/null
    if [[ "$mode" == --apply && $(gsettings writable "$schema" "$key") != true ]]; then
        echo "Setting is locked: $schema $key" >&2
        exit 1
    fi
done

if [[ "$mode" == --apply ]]; then
    # Record only touched keys, preserving the distinction between unset and set.
    # A fresh undo file is created for each invocation, including partial failures.
    umask 077
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/gnome"
    mkdir -p "$state_dir"
    undo=$(mktemp "$state_dir/undo-XXXXXXXX.sh")
    printf '#!/usr/bin/env bash\nset -euo pipefail\n' > "$undo"
    printf 'Undo this invocation with: bash %q\n' "$undo"
fi

for setting in "${settings[@]}"; do
    IFS='|' read -r schema key value <<< "$setting"
    if [[ "$mode" == --dry-run ]]; then
        printf 'gsettings set %q %q %q\n' "$schema" "$key" "$value"
        continue
    fi
    path="/${schema//.//}/$key"
    previous=$(dconf read "$path")
    if [[ -n "$previous" ]]; then
        printf 'dconf write %q %q\n' "$path" "$previous" >> "$undo"
    else
        printf 'dconf reset %q\n' "$path" >> "$undo"
    fi
    gsettings set "$schema" "$key" "$value"
done

# Prefer an installed Alacritty without replacing other terminal fallbacks.
# Desktop-specific lists precede xdg-terminals.list in xdg-terminal-exec.
if command -v alacritty >/dev/null && command -v xdg-terminal-exec >/dev/null; then
    IFS=: read -r -a data_dirs <<< "${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    for data_dir in "${data_dirs[@]}"; do
        [[ -f "$data_dir/applications/Alacritty.desktop" ]] || continue
        desktop="${XDG_CURRENT_DESKTOP:-}"
        desktop="${desktop%%:*}"
        config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
        terminal_config="$config_dir/${desktop:+${desktop,,}-}xdg-terminals.list"
        if [[ "$mode" == --dry-run ]]; then
            printf '# Prefer Alacritty in %q (preserve other entries; include in undo).\n' "$terminal_config"
            break
        fi
        mkdir -p "$config_dir"
        if [[ -e "$terminal_config" || -L "$terminal_config" ]]; then
            cp -a -- "$terminal_config" "$undo.terminal"
            printf 'cp -a --remove-destination -- %q %q\n' "$undo.terminal" "$terminal_config" >> "$undo"
        else
            printf 'rm -f -- %q\n' "$terminal_config" >> "$undo"
        fi
        terminal_tmp=$(mktemp "$config_dir/.xdg-terminals.XXXXXXXX")
        trap 'rm -f -- "${terminal_tmp:-}"' EXIT
        {
            # Also override any lower-priority fallback exclusion of Alacritty.
            printf '+Alacritty.desktop\nAlacritty.desktop\n'
            if [[ -f "$terminal_config" ]]; then
                sed '/^[[:space:]]*[-+]*Alacritty\.desktop[[:space:]]*$/d' "$terminal_config"
            fi
        } > "$terminal_tmp"
        # Replace a symlink itself, leaving its dotfiles-managed target untouched.
        mv -T -- "$terminal_tmp" "$terminal_config"
        printf 'Preferred terminal: Alacritty (%s)\n' "$terminal_config"
        break
    done
fi

if [[ "$mode" == --apply ]]; then
    echo 'Applied. Log out and back in if a running extension retains old shortcuts.'
fi
