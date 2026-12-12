#!/bin/bash
# Install the everyday desktop apps and put a launcher on every user's desktop.
#
# Usage: sudo ./install-apps.sh
#
# Idempotent: safe to re-run after package updates.

set -euo pipefail

APPS=(
    "Google Chrome.desktop|com.google.Chrome.desktop"
    "Visual Studio Code.desktop|com.microsoft.VSCode.desktop"
    "Discord.desktop|discord.desktop"
    "OBS Studio.desktop|com.obsproject.Studio.desktop"
    "Telegram Desktop.desktop|org.telegram.desktop.desktop"
)

log() { echo "[$(date '+%H:%M:%S')] $*"; }

TMP_APPS=""
cleanup() { [ -n "$TMP_APPS" ] && rm -rf "$TMP_APPS"; }
trap cleanup EXIT

install_packages() {
    log "Installing OBS Studio and Telegram Desktop from apt..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        obs-studio telegram-desktop

    log "Downloading Chrome, VS Code and Discord packages..."
    local tmp
    tmp="$(mktemp -d /tmp/desktop-apps.XXXXXX)"
    trap 'rm -rf "$tmp"' EXIT

    curl -fsSL --retry 3 -o "$tmp/google-chrome.deb" \
        "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
    curl -fsSL --retry 3 -o "$tmp/vscode.deb" \
        "https://code.visualstudio.com/sha/download?build=stable&os=linux-deb-x64"
    curl -fsSL --retry 3 -o "$tmp/discord.deb" \
        "https://discord.com/api/download?platform=linux&format=deb"

    log "Installing Chrome, VS Code and Discord..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        "$tmp/google-chrome.deb" "$tmp/vscode.deb" "$tmp/discord.deb"
}

install_shortcuts() {
    local home user group desktop entry name src
    for home in /root /home/*; do
        [ -d "$home" ] || continue
        user="$(stat -c '%U' "$home")"
        group="$(stat -c '%G' "$home")"
        [ "$user" = "UNKNOWN" ] && continue

        desktop="$home/Desktop"
        mkdir -p "$desktop"

        for entry in "${APPS[@]}"; do
            name="${entry%%|*}"
            src="/usr/share/applications/${entry#*|}"
            [ -f "$src" ] || { log "  ! missing $src (skipping $name)"; continue; }
            cp -f "$src" "$desktop/$name"
            chmod 755 "$desktop/$name"
            chown "$user:$group" "$desktop/$name"
            log "  + $user: $name"
        done
        chown "$user:$group" "$desktop"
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
    install_packages
    log "Creating desktop shortcuts for every user..."
    install_shortcuts
    log "Done. Right-click the desktop and choose 'Reload' if icons do not appear yet."
}

main "$@"
