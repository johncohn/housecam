#!/bin/bash
# housecam installer for the HOME Pi (housecam1: Pi 3B, Raspberry Pi OS Bookworm)
# — run ON the Raspberry Pi as user pi:
#     cd ~/housecam/pi && ./install.sh
# Safe to re-run. Backs up anything it replaces into ~/kiosk-backup/<timestamp>.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BACKUP=~/kiosk-backup/$(date +%Y%m%d-%H%M%S)
AUTOSTART=/etc/xdg/lxsession/LXDE-pi/autostart
mkdir -p "$BACKUP"

echo "== backing up current config to $BACKUP"
crontab -l > "$BACKUP/crontab.pi" 2>/dev/null || true
sudo crontab -l > "$BACKUP/crontab.root" 2>/dev/null || true
[ -f "$AUTOSTART" ] && cp "$AUTOSTART" "$BACKUP/autostart"
[ -f ~/camplayer.sh ] && cp ~/camplayer.sh "$BACKUP/"
[ -f ~/.xscreensaver ] && cp ~/.xscreensaver "$BACKUP/xscreensaver"

# Bookworm: mpv fed by housecam-hlsfeed (VLC drops frames here; see camplayer.sh).
PKG=mpv

echo "== installing packages"
if ! dpkg -s "$PKG" >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y "$PKG"
fi

echo "== installing player script and service"
install -m 755 "$HERE/camplayer.sh" ~/camplayer.sh
sudo install -m 755 "$HERE/housecam-hlsfeed.sh" /usr/local/bin/housecam-hlsfeed
sudo install -m 644 "$HERE/camplayer.service" /etc/systemd/system/camplayer.service
if [ ! -f /etc/default/camplayer ]; then
    sudo install -m 644 "$HERE/camplayer.default" /etc/default/camplayer
fi

echo "== disabling old Chromium kiosk (if present)"
if [ -f "$AUTOSTART" ]; then
    sudo sed -i '\#restartchrome.sh#d; \#chromium#d' "$AUTOSTART"
fi
( crontab -l 2>/dev/null | grep -v -e restartchrome.sh -e /sbin/shutdown ) | crontab - || true
pkill -f '[r]estartchrome.sh' || true
pkill -f '[c]hromium-browser' || true
pkill -f '[/]usr/lib/chromium/chromium' || true

echo "== cert auto-fix (stream server omits its intermediate cert)"
sudo install -m 755 "$HERE/housecam-certfix.sh" /usr/local/bin/housecam-certfix
sudo /usr/local/bin/housecam-certfix || echo "WARNING: certfix failed; see journalctl -t housecam-certfix"

echo "== root crontab: nightly 2am reboot + daily cert check"
sudo crontab "$HERE/root-crontab"

if ! grep -q '^autologin-session=LXDE-pi-x' /etc/lightdm/lightdm.conf; then
    echo "== switching desktop from Wayland to X11 (smooth playback on a Pi 3); reboot needed"
    sudo raspi-config nonint do_wayland W1
    # RealVNC server works on X11; wayvnc only on Wayland
    sudo systemctl disable wayvnc >/dev/null 2>&1 || true
    sudo systemctl enable vncserver-x11-serviced >/dev/null 2>&1 || true
    NEED_REBOOT=1
fi

echo "== screen blanking off"
install -m 644 "$HERE/xscreensaver" ~/.xscreensaver
if command -v raspi-config >/dev/null; then
    sudo raspi-config nonint do_blanking 1 || true   # 1 = disable blanking
    sudo raspi-config nonint do_boot_behaviour B4 || true  # desktop autologin
fi

echo "== starting camplayer"
sudo systemctl daemon-reload
sudo systemctl enable camplayer.service
sudo systemctl restart camplayer.service
sleep 3
systemctl --no-pager status camplayer.service | head -5

echo
[ -n "${NEED_REBOOT:-}" ] && echo "REBOOT NEEDED for the X11 switch:  sudo reboot"
echo "Done. Check power:  vcgencmd get_throttled   (want throttled=0x0)"
echo "Logs:               journalctl -u camplayer -f"
