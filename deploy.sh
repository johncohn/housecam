#!/bin/bash
# Deploy housecam from your laptop to a Pi:   ./deploy.sh [pi@host]
# Copies ./pi to ~/housecam/pi on the Pi and runs install.sh there.
set -euo pipefail
HOST="${1:-pi@192.168.0.153}"
KEY="${SSH_KEY:-$HOME/.ssh/pi_key}"
SSH=(ssh -i "$KEY" -o ConnectTimeout=15)
cd "$(dirname "$0")"
"${SSH[@]}" "$HOST" 'mkdir -p ~/housecam'
scp -i "$KEY" -r pi "$HOST":housecam/
"${SSH[@]}" "$HOST" 'cd ~/housecam/pi && ./install.sh'
