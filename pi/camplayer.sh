#!/bin/bash
# Fullscreen kiosk player for the housecam camera stream.
# Runs forever under camplayer.service; restarts the player whenever it exits.
#
# Settings come from /etc/default/camplayer:
#   CAM_URL  - HLS (.m3u8) stream to show
#   PLAYER   - vlc (default) | omxplayer | mpv
#
# vlc:       hardware H.264 decode via MMAL (Pi 3 / Raspbian Buster). Handles live
#            HLS reliably. Needs the RapidSSL intermediate cert (see install.sh).
# omxplayer: also hardware decode, but tends to exit every few minutes on live
#            HLS ("have a nice day"), leaving the screen black while it restarts.
# mpv:       for newer Raspberry Pi OS where omxplayer/MMAL no longer exist.

CAM_URL="${CAM_URL:-https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8}"
PLAYER="${PLAYER:-vlc}"
# How far behind live to play (ms). The stream comes in 8 s chunks; playing
# right at the live edge makes VLC run dry waiting for the next chunk, so the
# picture freezes and then jumps ahead. 40 s keeps ~5 chunks buffered.
# (VLC's Pi hardware decoder also delivers frames ~0.6 s "late"; by default VLC
# drops them, which looked like a few seconds of video then a ~10 s freeze.
# --no-drop-late-frames/--no-skip-frames below shows them instead.)
LIVE_DELAY_MS="${LIVE_DELAY_MS:-40000}"

while true; do
    echo "$(date) starting $PLAYER for $CAM_URL"
    case "$PLAYER" in
        omxplayer)
            omxplayer --live --timeout 30 -n -1 --no-osd --no-keys --blank "$CAM_URL"
            ;;
        mpv)
            DISPLAY="${DISPLAY:-:0}" mpv --fs --no-audio --hwdec=auto --no-osc \
                --no-input-default-bindings --cache=yes "$CAM_URL"
            ;;
        *)
            cvlc --fullscreen --no-video-title-show --no-audio --no-osd \
                --network-caching=4000 --codec=mmal_decoder --vout=mmal_vout \
                --adaptive-livedelay="$LIVE_DELAY_MS" --adaptive-maxbuffer=$((LIVE_DELAY_MS + 20000)) \
                --adaptive-lowlatency=0 \
                --no-drop-late-frames --no-skip-frames \
                --play-and-exit "$CAM_URL"
            ;;
    esac
    echo "$(date) $PLAYER exited ($?), restarting in 5s"
    sleep 5
done
