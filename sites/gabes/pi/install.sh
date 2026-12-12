#!/bin/bash
# housecam installer — run ON the Raspberry Pi as user pi:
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

echo "== installing packages"
if ! command -v cvlc >/dev/null; then
    sudo apt-get update
    sudo apt-get install -y vlc
fi

echo "== installing player script and service"
install -m 755 "$HERE/camplayer.sh" ~/camplayer.sh
sudo install -m 644 "$HERE/camplayer.service" /etc/systemd/system/camplayer.service
if [ ! -f /etc/default/camplayer ]; then
    sudo install -m 644 "$HERE/camplayer.default" /etc/default/camplayer
fi

echo "== disabling old Chromium kiosk (if present)"
if [ -f "$AUTOSTART" ]; then
    sudo sed -i '\#restartchrome.sh#d; \#chromium#d' "$AUTOSTART"
fi
( crontab -l 2>/dev/null | grep -v -e restartchrome.sh -e /sbin/shutdown ) | crontab - || true
pkill -f '[c]hromium-browser' || true

echo "== cert auto-fix (stream server omits its intermediate cert)"
sudo install -m 755 "$HERE/housecam-certfix.sh" /usr/local/bin/housecam-certfix
sudo /usr/local/bin/housecam-certfix || echo "WARNING: certfix failed; see journalctl -t housecam-certfix"

echo "== root crontab: nightly 2am reboot + daily cert check"
sudo crontab "$HERE/root-crontab"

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
echo "Done. Check power:  vcgencmd get_throttled   (want throttled=0x0)"
echo "Logs:               journalctl -u camplayer -f"
