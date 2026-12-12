#!/bin/bash
# Install the everyday desktop apps and put a launcher on every user's desktop.
#
# Usage: sudo ./install-apps.sh
#
# Idempotent: safe to re-run after package updates.

set -euo pipefail

log() { echo "[$(date '+%H:%M:%S')] $*"; }

TMP_APPS=""
cleanup() { [ -n "$TMP_APPS" ] && rm -rf "$TMP_APPS"; }
trap cleanup EXIT

install_launcher_wrapper() {
    log "Installing root-safe GUI launcher wrapper..."
    cat > /usr/local/bin/gui-launch <<'SCRIPT'
#!/bin/bash
# Launch GUI apps safely on this RDP lab (root sessions need --no-sandbox for Electron/Chrome).
set -euo pipefail
app="$1"; shift || true
case "$app" in
  chrome|google-chrome|google-chrome-stable)
    app="/usr/bin/google-chrome-stable"
    if [ "$(id -u)" -eq 0 ]; then exec "$app" --no-sandbox --password-store=basic "$@"; fi
    exec "$app" "$@"
    ;;
  code|vscode)
    app="/usr/share/code/code"
    if [ "$(id -u)" -eq 0 ]; then exec "$app" --no-sandbox --user-data-dir="${HOME}/.config/Code" "$@"; fi
    exec "$app" "$@"
    ;;
  discord)
    app="/usr/bin/discord"
    if [ "$(id -u)" -eq 0 ]; then exec "$app" --no-sandbox "$@"; fi
    exec "$app" "$@"
    ;;
  *)
    exec "$app" "$@"
    ;;
esac
SCRIPT
    chmod 755 /usr/local/bin/gui-launch
}

install_packages() {
    log "Installing OBS Studio and Telegram Desktop from apt..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        obs-studio telegram-desktop

    log "Downloading Chrome, VS Code and Discord packages..."
    TMP_APPS="$(mktemp -d /tmp/desktop-apps.XXXXXX)"

    curl -fsSL --retry 3 -o "$TMP_APPS/google-chrome.deb" \
        "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
    curl -fsSL --retry 3 -o "$TMP_APPS/vscode.deb" \
        "https://code.visualstudio.com/sha/download?build=stable&os=linux-deb-x64"
    curl -fsSL --retry 3 -o "$TMP_APPS/discord.deb" \
        "https://discord.com/api/download?platform=linux&format=deb"

    log "Installing Chrome, VS Code and Discord..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        "$TMP_APPS/google-chrome.deb" "$TMP_APPS/vscode.deb" "$TMP_APPS/discord.deb"
}

write_desktop_file() {
    local dst="$1" name="$2" exec_cmd="$3" icon="$4" comment="$5" categories="$6" wmclass="$7" extra="$8"
    cat > "$dst" <<EOF
[Desktop Entry]
Version=1.0
Name=$name
Comment=$comment
Exec=$exec_cmd
Icon=$icon
Terminal=false
Type=Application
Categories=$categories
StartupNotify=true
EOF
    [ -n "$wmclass" ] && printf 'StartupWMClass=%s\n' "$wmclass" >> "$dst"
    [ -n "$extra" ] && printf '%b\n' "$extra" >> "$dst"
}

install_shortcuts() {
    local home user group desktop
    for home in /root /home/*; do
        [ -d "$home" ] || continue
        user="$(stat -c '%U' "$home")"
        group="$(stat -c '%G' "$home")"
        [ "$user" = "UNKNOWN" ] && continue

        desktop="$home/Desktop"
        mkdir -p "$desktop"

        write_desktop_file "$desktop/Google Chrome.desktop" "Google Chrome" \
            "/usr/local/bin/gui-launch chrome %U" "google-chrome" \
            "Access the Internet" "Network;WebBrowser;" "Google-chrome" \
            "GenericName=Web Browser\nMimeType=application/pdf;application/rdf+xml;application/rss+xml;application/xhtml+xml;application/xhtml_xml;application/xml;image/gif;image/jpeg;image/png;image/webp;text/html;text/xml;x-scheme-handler/http;x-scheme-handler/https;"

        write_desktop_file "$desktop/Visual Studio Code.desktop" "Visual Studio Code" \
            "/usr/local/bin/gui-launch code %F" "vscode" \
            "Code Editing. Redefined." "TextEditor;Development;IDE;" "Code" \
            "GenericName=Text Editor\nMimeType=application/x-code-workspace;\nKeywords=vscode;"

        write_desktop_file "$desktop/Discord.desktop" "Discord" \
            "/usr/local/bin/gui-launch discord --url -- %u" "discord" \
            "All-in-one voice and text chat." "Network;InstantMessaging;" "discord" \
            "GenericName=Internet Messenger"

        write_desktop_file "$desktop/OBS Studio.desktop" "OBS Studio" \
            "obs %U" "com.obsproject.Studio" \
            "Free and Open Source Streaming/Recording Software" "AudioVideo;Recorder;" "obs" \
            "GenericName=Streaming/Recording Software"

        write_desktop_file "$desktop/Telegram Desktop.desktop" "Telegram Desktop" \
            "telegram-desktop -- %u" "telegram" \
            "Official desktop version of Telegram messaging app" "Chat;Network;InstantMessaging;Qt;" "TelegramDesktop" \
            "GenericName=Internet Messenger\nMimeType=x-scheme-handler/tg;x-scheme-handler/tonsite;\nKeywords=tg;chat;im;messaging;messenger;"

        chmod 755 "$desktop"/*.desktop
        chown "$user:$group" "$desktop"/*.desktop "$desktop"
        log "  + $user: shortcuts updated"
    done

    # Mark launchers trusted so XFCE opens them with a double-click.
    for home in /root /home/*; do
        [ -d "$home/Desktop" ] || continue
        user="$(stat -c '%U' "$home")"
        [ "$user" = "UNKNOWN" ] && continue
        uid="$(id -u "$user" 2>/dev/null)" || continue
        pid="$(pgrep -u "$user" -x xfsettingsd | head -1 || true)"
        [ -n "$pid" ] || continue
        local addr disp
        addr="$(tr '\0' '\n' < "/proc/$pid/environ" | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')"
        disp="$(tr '\0' '\n' < "/proc/$pid/environ" | sed -n 's/^DISPLAY=//p')"
        [ -n "$addr" ] || continue
        runuser -u "$user" -- env HOME="$home" DISPLAY="$disp" \
            DBUS_SESSION_BUS_ADDRESS="$addr" XDG_RUNTIME_DIR="/run/user/$uid" \
            bash -c 'for f in "$HOME/Desktop"/*.desktop; do gio set "$f" metadata::trusted true 2>/dev/null || true; done'
    done
}

main() {
    [ "$(id -u)" -eq 0 ] || { echo "Run as root (sudo)." >&2; exit 1; }
    install_launcher_wrapper
    install_packages
    log "Creating desktop shortcuts for every user..."
    install_shortcuts
    log "Done. Right-click the desktop and choose 'Reload' if icons do not appear yet."
}

main "$@"
