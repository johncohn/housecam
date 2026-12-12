#!/bin/bash
# Fullscreen kiosk player for the housecam camera stream.
# Runs forever under camplayer.service; restarts the player whenever it exits,
# and kills it (so it restarts) if the stream stops arriving.
#
# Settings come from /etc/default/camplayer:
#   CAM_URL  - HLS (.m3u8) stream to show
#   PLAYER   - vlc (default) | omxplayer | mpv
#
# vlc:       hardware H.264 decode via MMAL (Pi 3 / Raspbian Buster). Handles live
#            HLS reliably. Needs the RapidSSL intermediate cert (see install.sh).
# omxplayer: also hardware decode, but tends to exit every few minutes on live
#            HLS ("have a nice day"), leaving the screen black while it restarts.
# mpv:       for Raspberry Pi OS Bookworm, where omxplayer/MMAL no longer exist.
#            Use the X11 desktop (raspi-config > Advanced > Wayland > X11): under
#            Wayland the compositor and wayvnc ate most of a Pi 3's CPU. The stream
#            is fed in by housecam-hlsfeed (see that script for why).

CAM_URL="${CAM_URL:-https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8}"
PLAYER="${PLAYER:-vlc}"
# How far behind live to play (ms). The stream comes in 8 s chunks; playing
# right at the live edge makes VLC run dry waiting for the next chunk, so the
# picture freezes and then jumps ahead. 40 s keeps ~5 chunks buffered.
# (VLC's Pi hardware decoder also delivers frames ~0.6 s "late"; by default VLC
# drops them, which looked like a few seconds of video then a ~10 s freeze.
# --no-drop-late-frames/--no-skip-frames below shows them instead.)
LIVE_DELAY_MS="${LIVE_DELAY_MS:-40000}"
# Stall watchdog. If the stream server drops out (e.g. Brownrice returns 404 for
# the playlist, as on 2026-12-03), VLC gives up on the stream but does NOT exit:
# it just shows the last frame. So we watch the network instead: the stream
# normally brings in ~10-20 KB/s; if less than STALL_MIN_BYTES arrive in
# STALL_SECS, the player is killed and the loop below starts a fresh one.
STALL_SECS="${STALL_SECS:-90}"
STALL_MIN_BYTES="${STALL_MIN_BYTES:-100000}"
STALL_GRACE="${STALL_GRACE:-60}"   # don't judge the first N seconds after start

# Total bytes received on all network interfaces except loopback.
rx_bytes() {
    sed 1,2d /proc/net/dev | tr ':' ' ' | awk '$1 != "lo" { s += $2 } END { print s + 0 }'
}

watchdog() {
    local pid=$1 last now
    sleep "$STALL_GRACE"
    last=$(rx_bytes)
    while kill -0 "$pid" 2>/dev/null; do
        sleep "$STALL_SECS"
        now=$(rx_bytes)
        if (( now - last < STALL_MIN_BYTES )); then
            echo "$(date) watchdog: only $((now - last)) bytes received in ${STALL_SECS}s, stream stalled; killing $PLAYER"
            kill "$pid" 2>/dev/null
            sleep 5
            kill -9 "$pid" 2>/dev/null
            return
        fi
        last=$now
    done
}

while true; do
    echo "$(date) starting $PLAYER for $CAM_URL"
    case "$PLAYER" in
        omxplayer)
            omxplayer --live --timeout 30 -n -1 --no-osd --no-keys --blank "$CAM_URL" &
            ;;
        mpv)
            LIVE_SEGMENTS=$(( (LIVE_DELAY_MS + 7999) / 8000 )) housecam-hlsfeed "$CAM_URL" |
                DISPLAY="${DISPLAY:-:0}" mpv --fs --no-audio --hwdec=no --no-osc --no-terminal \
                    --no-input-default-bindings --demuxer-lavf-format=mpegts \
                    --demuxer-lavf-probe-info=nostreams --demuxer-lavf-analyzeduration=1 \
                    --cache=yes --demuxer-readahead-secs=60 --demuxer-max-bytes=32MiB - &
            ;;
        *)
            cvlc --fullscreen --no-video-title-show --no-audio --no-osd \
                --network-caching=4000 --codec=mmal_decoder --vout=mmal_vout \
                --adaptive-livedelay="$LIVE_DELAY_MS" --adaptive-maxbuffer=$((LIVE_DELAY_MS + 20000)) \
                --adaptive-lowlatency=0 \
                --no-drop-late-frames --no-skip-frames \
                --play-and-exit "$CAM_URL" &
            ;;
    esac
    pid=$!
    watchdog "$pid" &
    wd=$!
    wait "$pid"
    rc=$?
    kill "$wd" 2>/dev/null
    wait "$wd" 2>/dev/null
    pkill -f '[h]ousecam-hlsfeed'     # mpv mode: don't leave the feeder running
    echo "$(date) $PLAYER exited ($rc), restarting in 5s"
    sleep 5
done
