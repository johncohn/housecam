# housecam

A Raspberry Pi kiosk that shows a live webcam fullscreen on a TV, all day, unattended.

The display (`housecam2`, a Raspberry Pi 3 Model B on Raspbian 10 "Buster") shows the
Brownrice-hosted **schoolhouse1** camera:

- Embed page: <https://live4.brownrice.com/embed/schoolhouse1>
- Raw stream it actually plays: `https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8`
  (HLS, H.264 640×352, 10–15 fps, no audio)

## How it works

```
boot → desktop autologin (pi) → camplayer.service → ~/camplayer.sh → cvlc (fullscreen, HW decode)
                                      ▲                    │
                                      └── restarts on exit ┘   + restart every 3h, reboot nightly 2am
```

| Piece | Where on the Pi | What it does |
|---|---|---|
| `pi/camplayer.sh` | `~/camplayer.sh` | Loops forever playing `CAM_URL` with the chosen player |
| `pi/camplayer.service` | `/etc/systemd/system/` | Starts the player at boot; restarts it if it exits; restarts it every 3 h |
| `pi/camplayer.default` | `/etc/default/camplayer` | Settings: `CAM_URL` and `PLAYER` (`vlc` / `omxplayer` / `mpv`) |
| `pi/root-crontab` | `sudo crontab` | Reboots nightly at 2am (Pi time, America/New_York) |
| `pi/xscreensaver` | `~/.xscreensaver` | Screensaver/blanking off |
| `pi/rapidssl-g1.crt` | `/usr/local/share/ca-certificates/` | Missing intermediate cert so VLC can open the HTTPS stream (see below) |
| `pi/boot-config.txt` | reference for `/boot/config.txt` | Forces HDMI on at 720p60 |
| `pi/install.sh` | run on the Pi | Installs/repairs everything above (idempotent, backs up first) |
| `deploy.sh` | run on your laptop | Copies `pi/` to the Pi and runs `install.sh` |
| `legacy/` | — | The old Chromium kiosk, kept for reference only |

The video is decoded by the Pi's GPU (MMAL), so CPU use is ~5–10%. The old setup ran
the embed page in Chromium 78 at ~65% CPU.

## Setup

### Fresh Pi

1. Flash **Raspberry Pi OS (Legacy) Buster with desktop** (needed for VLC's MMAL hardware
   decode and omxplayer on a Pi 3). Enable SSH, set the user to `pi`.
2. In `sudo raspi-config`: set boot to **Desktop Autologin**, turn **Screen Blanking off**.
3. Add the `/boot/config.txt` lines from `pi/boot-config.txt`, then reboot.
4. Optional, for Wi-Fi setup without a keyboard: `sudo apt install comitup`. If the Pi
   can't find a known network it broadcasts a hotspot named **HouseCam-Setup**. Join it
   from a phone and pick the apartment Wi-Fi.
5. Deploy (below).

### Deploy / update from a laptop

```bash
ssh-copy-id -i ~/.ssh/pi_key pi@<pi-ip>     # once
./deploy.sh pi@<pi-ip>                       # default: pi@192.168.0.153
```

Or on the Pi itself:

```bash
git clone https://github.com/johncohn/housecam ~/housecam
cd ~/housecam/pi && ./install.sh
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
ssh -i ~/.ssh/pi_key pi@192.168.0.153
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
3. **Is the stream up?** From any computer:
   `curl -s https://streamer4.brownrice.com/schoolhouse1/schoolhouse1.stream/main_playlist.m3u8`
   should list recent `.ts` segments with today's date.

**VLC: "Certificate verification failure … issuer is unknown"**

The stream server doesn't send its intermediate certificate, and Buster's 2019 CA bundle
can't fill the gap. `install.sh` installs `pi/rapidssl-g1.crt` (RapidSSL TLS RSA CA G1,
issued by DigiCert Global Root G2). **This cert expires 2027-11-02.** If Brownrice
changes certificates, get the new intermediate with:

```bash
openssl s_client -connect streamer4.brownrice.com:443 -servername streamer4.brownrice.com </dev/null \
  | openssl x509 -noout -text | grep "CA Issuers"     # download that URL, convert:
openssl x509 -inform der -in <downloaded>.crt -out pi/rapidssl-g1.crt
```

Check with
`openssl s_client -connect streamer4.brownrice.com:443 </dev/null | grep "Verify return"`.
It should report `0 (ok)`.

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
  intermediate cert. New power supply ordered.
