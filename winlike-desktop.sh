#!/bin/bash
# winlike-desktop.sh - Windows 11 style (dark) for XFCE on xrdp lab nodes
#
# Usage:
#   winlike-desktop.sh install   # as root: install theme/icons + autostart
#   winlike-desktop.sh apply     # inside an XFCE session: apply settings
#
# The apply step is wired into /etc/xdg/autostart, so every RDP login
# (as any user) gets the Windows-like look automatically.

set -u

APPLY_PATH="/usr/local/sbin/winlike-desktop.sh"
WALL="/usr/share/backgrounds/win11-bloom.jpg"
WALL_DARK="/usr/share/backgrounds/win11-bloom-dark.jpg"
START_ICON="/usr/share/pixmaps/windows11-start.png"
THEME="Win11-Dark"
ICONS="Win11-dark"
THEME_GIT="https://github.com/yeyushengfan258/Win11-gtk-theme.git"
ICON_GIT="https://github.com/yeyushengfan258/Win11-icon-theme.git"
WALL_URL="https://raw.githubusercontent.com/bartekl1/windows-ui-assets/main/Wallpapers/Windows%2011/Desktop/Windows/img0.jpg"

set_prop() { # channel path value [type]
    local ch="$1" p="$2" v="$3" t="${4:-string}"
    if xfconf-query -c "$ch" -p "$p" >/dev/null 2>&1; then
        xfconf-query -c "$ch" -p "$p" -s "$v" >/dev/null 2>&1 || true
    else
        xfconf-query -c "$ch" -p "$p" -n -t "$t" -s "$v" >/dev/null 2>&1 || true
    fi
}

# Remove the old liquid-glass overrides (picom and per-user GTK CSS).
# Called on apply so machines that had the previous version revert cleanly.
remove_glass() {
    local dir f tmp
    for dir in "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"; do
        f="$dir/gtk.css"
        [ -f "$f" ] || continue
        if head -n 1 "$f" 2>/dev/null | grep -q 'liquid-glass: managed by winlike-desktop.sh'; then
            rm -f "$f"
            continue
        fi
        if grep -q 'liquid-glass: managed by winlike-desktop.sh' "$f" 2>/dev/null; then
            tmp="$dir/.gtk.css.new"
            awk '
                /\/\* === liquid-glass: managed by winlike-desktop.sh === \*\// { skip = 1; next }
                /\/\* === end liquid-glass === \*\// { skip = 0; next }
                !skip
            ' "$f" > "$tmp" 2>/dev/null && mv "$tmp" "$f"
        fi
    done

    # Stop picom for this user: no compositor is needed for a solid taskbar.
    pkill -u "$(id -u)" -x picom >/dev/null 2>&1 || true
}

apply_look() {
    command -v xfconf-query >/dev/null 2>&1 || exit 0
    # let xfce4-session/xfconfd settle
    sleep 2
    local i
    for i in 1 2 3 4 5; do
        xfconf-query -c xsettings -l >/dev/null 2>&1 && break
        sleep 1
    done

    # Dark GTK theme, dark icons, fonts, client-side decoration layout
    set_prop xsettings /Net/ThemeName "$THEME"
    set_prop xsettings /Net/IconThemeName "$ICONS"
    set_prop xsettings /Gtk/FontName "Noto Sans 10"
    set_prop xsettings /Gtk/CursorThemeName Adwaita
    set_prop xsettings /Gtk/DecorationLayout "icon,menu:minimize,maximize,close"

    # Window manager: Win11 dark decorations, buttons on the right like Windows
    set_prop xfwm4 /general/theme "$THEME"
    set_prop xfwm4 /general/title_font "Noto Sans Bold 9"
    set_prop xfwm4 /general/button_layout "O|HMC"
    set_prop xfwm4 /general/title_alignment center
    set_prop xfwm4 /general/double_click_action maximize
    # No compositor at all: keeps things fast/stable over RDP and mobile networks.
    set_prop xfwm4 /general/use_compositing false bool

    remove_glass

    # Never blank/lock the remote desktop on idle (phone screen off, network blips)
    set_prop xfce4-power-manager /xfce4-power-manager/dpms-enabled false bool
    set_prop xfce4-power-manager /xfce4-power-manager/blank-on-ac 0 int
    set_prop xfce4-power-manager /xfce4-power-manager/dpms-on-ac-sleep 0 uint
    set_prop xfce4-power-manager /xfce4-power-manager/dpms-on-ac-off 0 uint
    set_prop xfce4-power-manager /xfce4-power-manager/inactivity-on-ac 0 uint
    set_prop xfce4-power-manager /xfce4-power-manager/lock-screen-suspend-hibernate false bool
    set_prop xfce4-screensaver /saver/enabled false bool
    set_prop xfce4-screensaver /saver/idle-activation/enabled false bool
    set_prop xfce4-screensaver /lock/enabled false bool

    # Taskbar at the bottom, always visible, full width
    set_prop xfce4-panel /panels/panel-1/position "p=12;x=0;y=0"
    set_prop xfce4-panel /panels/panel-1/size 32 uint
    set_prop xfce4-panel /panels/panel-1/icon-size 16 uint
    set_prop xfce4-panel /panels/panel-1/length 100 uint
    set_prop xfce4-panel /panels/panel-1/position-locked true bool
    set_prop xfce4-panel /panels/panel-1/autohide false bool
    set_prop xfce4-panel /panels/panel-1/autohide-behavior 0 uint

    # Solid dark Windows 11 taskbar: let the (patched) GTK theme paint it.
    # The installed Win11 dark theme has an opaque #202020 panel rule, so no
    # compositor or transparency is involved and the bar is always visible.
    set_prop xfce4-panel /panels/panel-1/background-style 0 int

    # Whisker menu as the Start button
    set_prop xfce4-panel /plugins/plugin-1/button-icon "$START_ICON"
    set_prop xfce4-panel /plugins/plugin-1/show-button-title false bool
    set_prop xfce4-panel /plugins/plugin-1/show-generic-names false bool

    # Dark wallpaper on every monitor.
    # XFCE 4.20 keys are per-workspace and use the XRandR monitor NAME (e.g. rdp0),
    # older versions use monitor0..N without a workspace level - set both.
    local wall="$WALL_DARK"
    [ -f "$wall" ] || wall="$WALL"
    local wall_changed=0
    if [ -f "$wall" ]; then
        local scr nws mon ws m cur
        scr=$(echo "${DISPLAY:-:0}" | sed -n 's/^[^:]*:[0-9]*\.\([0-9][0-9]*\).*/\1/p')
        [ -z "$scr" ] && scr=0
        nws=$(xfconf-query -c xfwm4 -p /general/workspace_count 2>/dev/null)
        case "$nws" in ''|*[!0-9]*) nws=4 ;; esac
        [ "$nws" -lt 1 ] && nws=4

        for mon in $(xrandr --query 2>/dev/null | awk '/ connected/{print $1}'); do
            for ((ws = 0; ws < nws; ws++)); do
                cur=$(xfconf-query -c xfce4-desktop \
                      -p "/backdrop/screen$scr/monitor$mon/workspace$ws/last-image" 2>/dev/null)
                [ "$cur" = "$wall" ] || wall_changed=1
                set_prop xfce4-desktop "/backdrop/screen$scr/monitor$mon/workspace$ws/image-path" "$wall"
                set_prop xfce4-desktop "/backdrop/screen$scr/monitor$mon/workspace$ws/last-image" "$wall"
                set_prop xfce4-desktop "/backdrop/screen$scr/monitor$mon/workspace$ws/image-style" 5 int
                set_prop xfce4-desktop "/backdrop/screen$scr/monitor$mon/workspace$ws/image-show" true bool
            done
        done

        # Legacy (pre-4.18) monitor-index keys
        for m in $(xfconf-query -c xfce4-desktop -l 2>/dev/null \
                   | sed -n "s#^/backdrop/screen[0-9]*/\(monitor[0-9]*\)/image-path\$#\1#p"); do
            set_prop xfce4-desktop "/backdrop/screen$scr/$m/image-path" "$wall"
            set_prop xfce4-desktop "/backdrop/screen$scr/$m/last-image" "$wall"
            set_prop xfce4-desktop "/backdrop/screen$scr/$m/image-style" 5 int
        done
    fi

    # Nudge running components so changes show immediately.
    # Only restart if already running: forcing a restart while xfce4-session is
    # still starting the panel can race and leave the session without a taskbar.
    if pgrep -u "$(id -u)" -x xfce4-panel >/dev/null 2>&1; then
        xfce4-panel -r >/dev/null 2>&1 || true
    else
        # Self-heal a session whose panel never started.
        setsid xfce4-panel >/dev/null 2>&1 &
        disown 2>/dev/null || true
    fi
    if pgrep -u "$(id -u)" -x xfdesktop >/dev/null 2>&1; then
        if [ "$wall_changed" -eq 1 ]; then
            # xfdesktop does not reliably reload backdrops on --reload: restart it.
            xfdesktop --quit >/dev/null 2>&1 || pkill -u "$(id -u)" -x xfdesktop >/dev/null 2>&1
            sleep 1
            setsid xfdesktop >/dev/null 2>&1 &
            disown 2>/dev/null || true
        else
            xfdesktop --reload >/dev/null 2>&1 || true
        fi
    fi
}

# Make the taskbar opaque regardless of compositor: append one rule to the
# installed dark theme. Without this the theme uses rgba(31,31,31,0.8), which
# renders black (or nearly invisible) when no compositor is running.
patch_theme_panel() {
    local f="/usr/share/themes/$THEME/gtk-3.0/gtk.css"
    [ -f "$f" ] || return 0
    grep -q 'winlike-solid-panel' "$f" && return 0
    cat >> "$f" <<'CSS'

/* winlike-solid-panel: opaque Windows 11 dark taskbar (no compositor needed) */
.xfce4-panel.background {
  border: none;
  background-color: #202020;
  background-image: none;
  color: rgba(255, 255, 255, 0.88);
}
CSS
}

install_look() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "install must run as root" >&2
        exit 1
    fi

    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1 || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
            git curl imagemagick sassc >/dev/null 2>&1 || true
    fi

    local tmp
    tmp=$(mktemp -d)
    git clone -q --depth 1 "$THEME_GIT" "$tmp/gtk" 2>/dev/null || true
    git clone -q --depth 1 "$ICON_GIT" "$tmp/icon" 2>/dev/null || true
    [ -x "$tmp/gtk/install.sh" ] && ( cd "$tmp/gtk" && ./install.sh >/dev/null 2>&1 || true )
    [ -x "$tmp/icon/install.sh" ] && ( cd "$tmp/icon" && ./install.sh >/dev/null 2>&1 || true )
    rm -rf "$tmp"

    patch_theme_panel

    mkdir -p /usr/share/backgrounds
    curl -fsSL -o "$WALL" "$WALL_URL" 2>/dev/null || true

    # Dark variant of the Win11 Bloom wallpaper (bloom glow over deep navy)
    if [ -f "$WALL" ] && command -v convert >/dev/null 2>&1; then
        convert "$WALL" -resize 1920x1080^ -gravity center -extent 1920x1080 \
            -modulate 52,160,100 -fill '#0a1226' -colorize 30% -blur 0x0.6 \
            -background '#05070d' -vignette 0x120 "$WALL_DARK" 2>/dev/null || true
    fi

    if command -v convert >/dev/null 2>&1; then
        convert -size 128x128 xc:none -fill '#0078D4' \
            -draw "rectangle 12,12 59,59 rectangle 69,12 116,59 rectangle 12,69 59,116 rectangle 69,69 116,116" \
            "PNG24:$START_ICON" 2>/dev/null || true
    fi

    # Make sure no compositor (ours or the distro autostart) runs anymore.
    rm -f /etc/xdg/autostart/liquid-glass.desktop
    if [ -f /etc/xdg/autostart/picom.desktop ]; then
        if ! grep -qx 'Hidden=true' /etc/xdg/autostart/picom.desktop; then
            printf '\nHidden=true\nX-GNOME-Autostart-enabled=false\n' \
                >> /etc/xdg/autostart/picom.desktop
        fi
    fi

    # Keep a stable copy for the autostart entry
    if [ "$(readlink -f "$0")" != "$(readlink -f "$APPLY_PATH")" ]; then
        install -m 0755 "$0" "$APPLY_PATH"
    fi

    cat > /etc/xdg/autostart/winlike-desktop.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Windows-like desktop
Comment=Apply Windows 11 dark style to the XFCE session
Exec=/usr/local/sbin/winlike-desktop.sh apply
Terminal=false
NoDisplay=true
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
EOF

    echo "winlike-desktop installed"
}

case "${1:-}" in
    install) install_look ;;
    apply)   apply_look ;;
    *) echo "usage: $0 {install|apply}"; exit 1 ;;
esac
