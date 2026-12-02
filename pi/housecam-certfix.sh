#!/bin/bash
# housecam-certfix — keep the stream's HTTPS certificate chain trusted.
#
# The stream server does not send its intermediate certificate, and Buster's
# 2019 CA bundle can't fill the gap, so VLC refuses to connect. This script
# runs daily from root's crontab. When the chain doesn't verify, it:
#   1. reads the server's certificate and its "CA Issuers" (AIA) URL,
#   2. downloads that intermediate,
#   3. installs it ONLY if it is a CA cert signed by a root the Pi already trusts
#      AND it completes a valid chain for the server's hostname,
#   4. restarts camplayer.
# The AIA download is plain HTTP, so step 3 is what keeps a tampered download
# from being trusted.
#
# Usage: sudo housecam-certfix            (normal; does nothing if all is well)
#        sudo CERTFIX_FORCE=1 housecam-certfix   (skip the first check, for testing)
# Logs:  journalctl -t housecam-certfix

set -uo pipefail
[ -f /etc/default/camplayer ] && . /etc/default/camplayer
CAM_URL="${CAM_URL:-https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8}"
HOST="$(echo "$CAM_URL" | sed -E 's#^https://([^/:]+).*#\1#')"
BUNDLE=/etc/ssl/certs/ca-certificates.crt
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

log() { echo "$*"; logger -t housecam-certfix "$*"; }

chain_ok() {
    openssl s_client -connect "$HOST:443" -servername "$HOST" -verify_hostname "$HOST" \
        -CAfile "$BUNDLE" </dev/null 2>/dev/null | grep -q "Verify return code: 0 (ok)"
}

case "$CAM_URL" in https://*) ;; *) log "CAM_URL is not https, nothing to do"; exit 0;; esac

if [ "${CERTFIX_FORCE:-0}" != 1 ] && chain_ok; then
    log "$HOST chain OK"
    exit 0
fi
log "$HOST chain does not verify, trying to fetch the missing intermediate"

openssl s_client -connect "$HOST:443" -servername "$HOST" </dev/null 2>/dev/null \
    | openssl x509 > "$WORK/leaf.pem" 2>/dev/null
if [ ! -s "$WORK/leaf.pem" ]; then log "could not read certificate from $HOST (offline?)"; exit 1; fi

AIA="$(openssl x509 -in "$WORK/leaf.pem" -noout -text | grep -o 'CA Issuers - URI:[^ ]*' | head -1 | sed 's/CA Issuers - URI://')"
if [ -z "$AIA" ]; then log "server cert has no CA Issuers URL; cannot auto-fix"; exit 1; fi
log "fetching intermediate from $AIA"
if ! curl -fsS -m 30 -o "$WORK/inter.raw" "$AIA"; then log "download failed"; exit 1; fi

# AIA files may be DER, PEM, or PKCS#7 bundles
openssl x509 -inform der -in "$WORK/inter.raw" -out "$WORK/inter.pem" 2>/dev/null \
 || openssl x509 -in "$WORK/inter.raw" -out "$WORK/inter.pem" 2>/dev/null \
 || { openssl pkcs7 -inform der -in "$WORK/inter.raw" -print_certs 2>/dev/null \
      || openssl pkcs7 -in "$WORK/inter.raw" -print_certs 2>/dev/null; } | openssl x509 -out "$WORK/inter.pem" 2>/dev/null
if [ ! -s "$WORK/inter.pem" ]; then log "could not parse downloaded certificate"; exit 1; fi

# --- safety checks: only trust it if it chains to an existing root ---
if ! openssl x509 -in "$WORK/inter.pem" -noout -text | grep -q "CA:TRUE"; then
    log "REJECTED: downloaded cert is not a CA certificate"; exit 1
fi
if ! openssl verify -CAfile "$BUNDLE" "$WORK/inter.pem" >/dev/null 2>&1; then
    log "REJECTED: downloaded intermediate is not signed by a trusted root"; exit 1
fi
if ! openssl verify -CAfile "$BUNDLE" -untrusted "$WORK/inter.pem" -verify_hostname "$HOST" "$WORK/leaf.pem" >/dev/null 2>&1; then
    log "REJECTED: intermediate does not complete a valid chain for $HOST"; exit 1
fi

SUBJ="$(openssl x509 -in "$WORK/inter.pem" -noout -subject | sed 's/^subject=//')"
END="$(openssl x509 -in "$WORK/inter.pem" -noout -enddate | sed 's/^notAfter=//')"
HASH="$(openssl x509 -in "$WORK/inter.pem" -noout -fingerprint -sha256 | tr -d ':' | sed 's/.*=//' | cut -c1-16)"
DEST="/usr/local/share/ca-certificates/housecam-intermediate-$HASH.crt"

if [ -f "$DEST" ] && [ "${CERTFIX_FORCE:-0}" = 1 ]; then
    log "intermediate already installed: $SUBJ (expires $END) — forced test OK, nothing changed"
    exit 0
fi

install -m 644 "$WORK/inter.pem" "$DEST"
update-ca-certificates >/dev/null 2>&1
log "installed intermediate: $SUBJ (expires $END) -> $DEST"

if chain_ok; then
    log "$HOST chain now verifies; restarting camplayer"
    systemctl restart camplayer.service 2>/dev/null || true
    exit 0
fi
log "chain still does not verify after install"
exit 1
