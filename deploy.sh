#!/bin/bash
# Deploy one site's setup from your laptop to its Pi:
#     ./deploy.sh gabes            # Gabe's house  (housecam2, Buster, VLC)
#     ./deploy.sh home             # our house     (housecam1, Bookworm, mpv)
#     ./deploy.sh home pi@1.2.3.4  # override the address
# Copies sites/<site>/pi to ~/housecam/pi on that Pi and runs install.sh there.
# Each site has its own files, so deploying one never touches the other.
set -euo pipefail
cd "$(dirname "$0")"

SITE="${1:-}"
case "$SITE" in
    gabes) DEFAULT_HOST=pi@192.168.0.153 ;;
    home)  DEFAULT_HOST=pi@192.168.68.105 ;;
    *) echo "usage: $0 gabes|home [pi@host]" >&2; exit 1 ;;
esac
HOST="${2:-$DEFAULT_HOST}"
KEY="${SSH_KEY:-$HOME/.ssh/pi_key}"
SSH=(ssh -i "$KEY" -o ConnectTimeout=15)

echo "== deploying site '$SITE' to $HOST"
"${SSH[@]}" "$HOST" 'rm -rf ~/housecam/pi && mkdir -p ~/housecam'
scp -i "$KEY" -r "sites/$SITE/pi" "$HOST":housecam/
"${SSH[@]}" "$HOST" 'cd ~/housecam/pi && ./install.sh'
