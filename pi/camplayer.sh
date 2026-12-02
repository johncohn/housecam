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
                --play-and-exit "$CAM_URL"
            ;;
    esac
    echo "$(date) $PLAYER exited ($?), restarting in 5s"
    sleep 5
done
