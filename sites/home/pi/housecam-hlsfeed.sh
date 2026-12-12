#!/bin/bash
# housecam-hlsfeed URL — download a live HLS stream's .ts chunks in order and
# write them to stdout, for a player reading from a pipe (mpv ... -).
#
# Why: on Raspberry Pi OS Bookworm, ffmpeg's own HLS reader (used by mpv and
# ffprobe) never delivers a frame from the Brownrice stream, and VLC's avcodec
# decoder drops ~2-3 s of every 8 s chunk as "late". Fetching the chunks with
# curl and piping the plain MPEG-TS into mpv plays smoothly.
#
# Starts LIVE_SEGMENTS chunks behind live (default 4 x 8 s = ~32 s) so the
# player always has a few chunks buffered. Exits when the player goes away.

URL="$1"
BASE="${URL%/*}"
START="${LIVE_SEGMENTS:-4}"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
last=""

while :; do
    pl=$(curl -fsS -m 10 "$URL") || { sleep 2; continue; }
    segs=$(grep -v '^#' <<<"$pl" | grep .)
    if [ -z "$last" ] || ! grep -qxF "$last" <<<"$segs"; then
        # first run, or we fell behind / the stream restarted: rejoin near live
        new=$(tail -n "$START" <<<"$segs")
    else
        new=$(awk -v l="$last" 'f; $0 == l { f = 1 }' <<<"$segs")
    fi
    for s in $new; do
        curl -fsS -m 30 -o "$TMP" "$BASE/$s" || break
        cat "$TMP" || exit 0      # player closed the pipe
        last=$s
    done
    sleep 2
done
