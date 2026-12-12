# housecam

A Raspberry Pi kiosk that shows a live webcam fullscreen on a TV, all day, unattended.

## Sites

There are two Pis, each with **its own copy** of the files under `sites/<site>/pi/`.
Changing or deploying one never touches the other.

| Site | Pi | Address | OS | Player | Deploy |
|---|---|---|---|---|---|
| `gabes` | `housecam2`, Pi 3B | `192.168.0.153` | Raspbian 10 Buster | VLC, MMAL hardware decode | `./deploy.sh gabes` |
| `home` | `housecam1`, Pi 3B | `192.168.68.105` | Raspberry Pi OS 12 Bookworm, X11 desktop | mpv, fed by `housecam-hlsfeed` | `./deploy.sh home` |

Both show the same Brownrice-hosted **schoolhouse1** camera:

- Embed page: <https://live4.brownrice.com/embed/schoolhouse1>
- Raw stream it actually plays: `https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8`
  (HLS, H.264 640×352, 10–15 fps, no audio)

## How it works

```
boot → desktop autologin (pi) → camplayer.service → ~/camplayer.sh → player (fullscreen)
                                      ▲                    │
                                      └── restarts on exit ┘   + stall watchdog, restart every 3h, reboot nightly 2am
```

Paths below are relative to `sites/<site>/`.

| Piece | Where on the Pi | What it does |
|---|---|---|
| `pi/camplayer.sh` | `~/camplayer.sh` | Loops forever playing `CAM_URL` with the chosen player |
| `pi/camplayer.service` | `/etc/systemd/system/` | Starts the player at boot; restarts it if it exits; restarts it every 3 h |
| `pi/camplayer.default` | `/etc/default/camplayer` | Settings: `CAM_URL` and `PLAYER` (`vlc` / `omxplayer` / `mpv`) |
| `pi/housecam-hlsfeed.sh` | `/usr/local/bin/housecam-hlsfeed` | **home only.** Downloads the stream's 8 s chunks with curl and pipes them into mpv |
| `pi/root-crontab` | `sudo crontab` | Reboots nightly at 2am (Pi time, America/New_York); runs the cert check daily at 3:30am and after each boot |
| `pi/housecam-certfix.sh` | `/usr/local/bin/housecam-certfix` | Keeps the stream's HTTPS chain trusted by auto-installing the server's intermediate cert (see below) |
| `pi/xscreensaver` | `~/.xscreensaver` | Screensaver/blanking off |
| `pi/boot-config.txt` | reference for `/boot/config.txt` | **gabes only.** Forces HDMI on at 720p60 |
| `pi/install.sh` | run on the Pi | Installs/repairs everything above (idempotent, backs up first) |
| `deploy.sh` (repo root) | run on your laptop | `./deploy.sh gabes\|home`: copies that site's `pi/` to its Pi and runs `install.sh` |
| `legacy/` | — | The old Chromium kiosk, kept for reference only |

At Gabe's the video is decoded by the Pi's GPU (MMAL), so CPU use is ~5–10%. The old
setup ran the embed page in Chromium 78 at ~65% CPU.

### Home Pi (Bookworm) differences

MMAL doesn't exist on Bookworm, and the usual players failed there with this stream:

- **VLC** decodes in software and drops ~2–3 s of every 8 s chunk as "more than 5 seconds
  of late video", even though the CPU is mostly idle. Under Wayland it also crashed once.
- **mpv/ffmpeg** never deliver a frame from the live HLS URL: ffmpeg's HLS reader stalls
  on this server, and the stream's extra data track stalls ffmpeg's format probe.
- The **Wayland** desktop (labwc + wayvnc) used most of the Pi 3's CPU just to show video.

What works: the desktop switched to **X11** (`raspi-config nonint do_wayland W1`, done by
`install.sh`; RealVNC's server replaces wayvnc), and `housecam-hlsfeed` downloads each chunk
with curl and pipes plain MPEG-TS into mpv (software decode, low CPU). 40 s behind live
(`LIVE_DELAY_MS`, rounded up to 8 s chunks). Old setup backups are in `~/kiosk-backup/` on the Pi.

## Setup

### Fresh Pi

1. Flash the OS. Gabe's setup needs **Raspberry Pi OS (Legacy) Buster with desktop**
   (for VLC's MMAL hardware decode). The home setup runs on current Bookworm.
   Enable SSH and set the user to `pi`.
2. In `sudo raspi-config`: set boot to **Desktop Autologin**, turn **Screen Blanking off**.
3. Gabe's only: add the `/boot/config.txt` lines from `pi/boot-config.txt`, then reboot.
4. Optional, for Wi-Fi setup without a keyboard: `sudo apt install comitup`. If the Pi
   can't find a known network it broadcasts a hotspot named **HouseCam-Setup**. Join it
   from a phone and pick the apartment Wi-Fi.
5. Deploy (below).

### Deploy / update from a laptop

```bash
./deploy.sh gabes                  # Gabe's Pi, pi@192.168.0.153
./deploy.sh home                   # home Pi,   pi@192.168.68.105
./deploy.sh home pi@<other-ip>     # if its address changes
```

The laptop's key (`~/.ssh/pi_key.pub`) must be in the Pi's `~/.ssh/authorized_keys`.
The home Pi only allows key logins, so add it at the Pi itself the first time.

Or on the Pi itself:

```bash
git clone https://github.com/johncohn/housecam ~/housecam-src
cp -r ~/housecam-src/sites/<site>/pi ~/housecam/ && cd ~/housecam/pi && ./install.sh
```

`install.sh` backs up whatever it replaces to `~/kiosk-backup/<timestamp>/`, removes
the old Chromium kiosk from autostart and cron, installs the cert, player, service,
cron and screensaver settings, and starts the player.

### Changing the camera

Edit `/etc/default/camplayer` on the Pi, then `sudo systemctl restart camplayer`.
To find a Brownrice camera's stream URL, open `https://live4.brownrice.com/?sn=<name>&em=1`
and search for `playlistUrl`.

## Troubleshooting

```bash
ssh -i ~/.ssh/pi_key pi@192.168.0.153    # gabes   (home: pi@192.168.68.105)
systemctl status camplayer            # running?
journalctl -u camplayer -f            # player starts/exits
vcgencmd get_throttled                # power: want throttled=0x0
dmesg | grep -i voltage               # under-voltage events
tvservice -s                          # HDMI state
```

**Screen goes blank / video drops out**

1. **Power first.** `throttled=0x50005` means under-voltage right now and in the past.
   On 2026-12-02 the Pi logged ~800 under-voltage events per day. A Pi 3 needs a real
   **5.1 V / 2.5 A** supply with a short, thick cable. Phone chargers aren't enough.
2. **Player restarting.** Look for `exited` in `journalctl -u camplayer`. omxplayer
   exits every ~3 min on this live stream ("have a nice day ;)"). That's why VLC is the
   default.
3. **Picture stutters (on-screen clock freezes, then jumps).** Two VLC settings in
   `camplayer.sh` fix this. Keep both:
   - `--no-drop-late-frames --no-skip-frames`: the Pi's hardware decoder hands frames to
     VLC about 0.6 s "late". By default VLC dropped ~40% of them, giving a few seconds of
     video then a ~10 s freeze.
   - `--adaptive-livedelay` (`LIVE_DELAY_MS`, default 40 s behind live): keeps several
     8 s chunks buffered so playback never runs dry.

   To check, run VLC by hand with `-vv` and count `picture is too late to be displayed`.
   It should be 0.
4. **Long freeze that later fixes itself.** The stream server sometimes drops the stream
   (`HTTP 404` on the playlist in the log). VLC then shows the last frame but doesn't exit.
   A watchdog in `camplayer.sh` restarts the player if under `STALL_MIN_BYTES` (100 KB)
   arrive in `STALL_SECS` (90 s). Look for `watchdog:` in `journalctl -u camplayer`.
   On 2026-12-03 (before the watchdog) one of these froze the screen for ~2 hours, until
   the 3-hour restart.
5. **Is the stream up?** From any computer:
   `curl -s https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8`
   should list recent `.ts` segments with today's date.

**VLC: "Certificate verification failure … issuer is unknown"**

The stream server doesn't send its intermediate certificate (a server misconfiguration),
and Buster's 2019 CA bundle can't fill the gap. When Brownrice renews its certificate
(currently expires 2027-02-09), DigiCert may sign it with a different intermediate, so a
fixed copy of the intermediate isn't a lasting fix.

`housecam-certfix` handles this. It runs at install time, daily at 3:30am, and 90 s after
boot. If the chain already verifies, it does nothing. Otherwise it reads the
server's certificate, downloads the intermediate from its "CA Issuers" URL, and installs
it as `/usr/local/share/ca-certificates/housecam-intermediate-<hash>.crt`. It installs
the certificate **only if** all of these hold:

- it is a CA certificate,
- it is signed by a root already in the Pi's trust store,
- it completes a valid chain for the stream's hostname.

These checks matter because the download is plain HTTP. After installing, it restarts
the player.

```bash
sudo housecam-certfix                      # check / fix now
sudo CERTFIX_FORCE=1 housecam-certfix      # exercise the full download+verify path
journalctl -t housecam-certfix             # what it did and when
```

The real fix is on Brownrice's side: their server should send the full chain. Once it
does, this script will keep reporting "chain OK" and nothing else is needed.

**Why not just show the embed page in a browser?** The Brownrice player auto-pauses
live video after 10 minutes (`pausetime = 600`) so idle tabs don't waste bandwidth. On
an unattended kiosk that leaves a frozen picture. Chromium 78 on a Pi 3 also struggled
with GPU errors. Playing the raw HLS stream avoids both.

## Rolling back to the old Chromium kiosk

```bash
sudo systemctl disable --now camplayer
cp ~/housecam/legacy/restartchrome.sh ~/ && chmod +x ~/restartchrome.sh
echo '@/home/pi/restartchrome.sh' | sudo tee -a /etc/xdg/lxsession/LXDE-pi/autostart
(crontab -l; echo '*/15 * * * * /home/pi/restartchrome.sh') | crontab -
```

## History

- **2026-12-02:** Diagnosed the "plays briefly then goes blank" problem: under-voltage,
  Brownrice's 10-minute auto-pause, and Chromium restarting every 15 min via cron.
  Replaced Chromium with a VLC systemd service, fixed the nightly reboot (the old cron
  line had an invalid `root` field in a user crontab), and installed the missing
  intermediate cert. Added `housecam-certfix` so future certificate changes fix
  themselves. Fixed stutter (VLC was dropping late hardware-decoded frames; now plays
  them, ~40 s behind live). New power supply ordered.
- **2026-12-04:** Gabe's: new power supply fixed under-voltage. Added the stall watchdog
  after a ~2 h freeze on 2026-12-03 caused by the stream server returning 404.
- **2026-12-11:** Home Pi (`housecam1`, Bookworm) moved from the Chromium kiosk to this
  setup: X11 desktop, mpv fed by `housecam-hlsfeed`, watchdog, nightly reboot, cert fix.
  Split the repo into `sites/gabes` and `sites/home`. Home Pi still shows under-voltage
  (`0x50005`); needs a 5.1 V / 2.5 A supply.
