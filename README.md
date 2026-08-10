# rtlsdr-linrad-bridge

Feed a **networked RTL-SDR into [Linrad](https://www.sm5bsz.com/linuxdsp/linrad.htm)**
by way of an ALSA loopback device.

Linrad is a superb weak-signal / EME receiver, but it has **no rtl_tcp client
support** — you can't point it at an RTL-SDR running on another machine. This
bridge closes that gap: the SDR host runs stock `rtl_tcp`, and a small pipeline
on the Linrad machine turns that network stream into an ordinary soundcard
input that Linrad reads like any other.

```
 ┌─────────────────┐      TCP (raw I/Q)      ┌──────────────────────────────┐
 │  SDR host        │  ───────────────────►  │  Linrad host                  │
 │  (e.g. Pi + RTL) │                        │                               │
 │  rtl_tcp         │                        │  nc → sox → aplay             │
 └─────────────────┘                        │        │                       │
                                            │        ▼                       │
                                            │  ALSA loopback (snd-aloop)     │
                                            │        │                       │
                                            │        ▼                       │
                                            │  Linrad  (Soundcard input)     │
                                            └──────────────────────────────┘
```

Developed for a 1296 MHz EME (moonbounce) station where a Pi 3B+ at the dish
runs the RTL-SDR and a separate x86 box runs Linrad + MAP65, but nothing here
is band- or mode-specific.

## Why a loopback, and why decimate in the bridge?

Two hard constraints shape this design — worth knowing before you change it:

1. **Linrad can't talk rtl_tcp.** Confirmed by source inspection and testing:
   there is no rtl_tcp client in Linrad. Its network input speaks Linrad's own
   protocol, not rtl_tcp. So the SDR stream has to reach Linrad as *audio*.
   The kernel's `snd-aloop` module gives us a virtual soundcard whose output is
   wired straight back to its input — write to one end, Linrad reads the other.

2. **`snd-aloop` caps at 192000 Hz and rejects U8.** rtl_tcp emits *unsigned
   8-bit* I/Q, typically at 1.5–2.4 Msps — both the format and the rate are
   more than the loopback accepts. So the conversion (U8 → S16_LE) and the
   decimation (down to a rate your decoder wants, ≤ 192000) **must happen in
   the bridge**, before the samples ever reach the audio device. `sox` does
   both in one pass.

The I/Q pair maps onto the loopback's two audio channels (I = left, Q = right).

## What's here

| File                            | Where it goes                                   |
| ------------------------------- | ----------------------------------------------- |
| `systemd/rtltcp.service`        | **SDR host** `/etc/systemd/system/`             |
| `rtl_tcp_bridge.sh`             | **Linrad host**, e.g. `~/rtl_tcp_bridge.sh`     |
| `systemd/rtltcp-bridge.service` | **Linrad host** `/etc/systemd/system/`          |
| `snd-aloop.conf`                | **Linrad host** `/etc/modules-load.d/`          |

## Setup

### 1. SDR host — serve the RTL-SDR over the network

Install `rtl-sdr`, drop in `systemd/rtltcp.service`, and edit its `ExecStart`
for your frequency / sample rate / gain:

```
ExecStart=/usr/bin/rtl_tcp -a 0.0.0.0 -p 1234 -f 1296090000 -s 1536000 -g 40.2
```

```bash
sudo systemctl enable --now rtltcp.service
```

Even a Pi 3 handles this — `rtl_tcp` does no DSP, it just ships raw samples.

### 2. Linrad host — create the loopback

```bash
echo snd-aloop | sudo tee /etc/modules-load.d/snd-aloop.conf   # persist at boot
sudo modprobe snd-aloop                                        # load now
aplay -l | grep Loopback                                       # confirm it exists
```

`snd-aloop` presents two devices. Whatever `aplay` writes to
`hw:Loopback,0,0` appears on the capture side `hw:Loopback,1,0` — that capture
side is what Linrad will read.

### 3. Linrad host — install the bridge

Copy `rtl_tcp_bridge.sh` to the Linrad user's home and make it executable:

```bash
chmod +x ~/rtl_tcp_bridge.sh
```

Install `systemd/rtltcp-bridge.service`, replacing `CHANGEME` with your
username and setting the `Environment=` lines:

- `SDR_HOST` — the SDR host's address (**required change**)
- `IN_RATE` — must equal rtl_tcp's `-s`
- `OUT_RATE` — the rate your decoder wants, **≤ 192000**
- `LOOPBACK_DEV` — usually `hw:Loopback,0,0`

Make sure that user is in the `audio` group, then start it:

```bash
sudo usermod -aG audio <user>      # then log out/in (or reboot)
sudo systemctl enable --now rtltcp-bridge.service
journalctl -u rtltcp-bridge.service -f
```

You can sanity-check the audio before involving Linrad:

```bash
arecord -D hw:Loopback,1,0 -f S16_LE -c 2 -r 96000 -d 3 /tmp/iq.wav
```

A non-silent capture means the whole chain is flowing.

### 4. Linrad — select the loopback as input

In Linrad's setup, choose **Soundcard** input (not Network) and pick the
`Loopback` capture device. Set the input sample rate to your `OUT_RATE`.

## Troubleshooting

- **Linrad's device list doesn't show `Loopback`.** Linrad's ALSA picker only
  lists devices the *running process's* user can access. Group changes (adding
  yourself to `audio`) don't apply to already-running processes — restart
  Linrad (and the bridge) after `usermod`.
- **`aplay ... underrun!!!` in the logs.** Normal and transient right after the
  SDR host (re)connects — the pipe briefly starves while the stream re-primes.
  `Restart=always` reconnects automatically if the SDR host reboots.
- **Wrong / drifting frequency.** Cheap RTL-SDR dongles (no TCXO) drift with
  temperature; `rtl_tcp -P <ppm>` corrects a *fixed* error but can't track
  thermal drift. A TCXO dongle is the real fix for long sessions. Frequency,
  gain and ppm are all station-specific — the values in the unit files are only
  an example.
- **Rate mismatch.** `IN_RATE` in the bridge must exactly equal rtl_tcp's `-s`,
  or sox will mis-decimate and everything lands on the wrong frequency.

## Scope

This repo is just the **SDR → Linrad transport**. Downstream pieces from the
station it came from (Linrad → TIMF2 → MAP65 fan-out, moon scheduling, etc.)
are separate concerns and not included here.

## License

MIT — see [LICENSE](LICENSE).

73 de DL6ZG / ON6ZG
