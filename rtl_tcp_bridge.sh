#!/bin/bash
# ---------------------------------------------------------------------------
# rtl_tcp -> Linrad bridge
#
# Feeds a networked RTL-SDR (running rtl_tcp) into a local ALSA loopback
# device, so Linrad -- which has NO rtl_tcp client support -- can read it as
# an ordinary soundcard input.
#
#   rtl_tcp (on the SDR host) --TCP--> [ this bridge ] --> ALSA loopback --> Linrad
#
# rtl_tcp's wire format is a 12-byte header (magic + tuner info) followed by
# raw interleaved UNSIGNED 8-bit I/Q samples at the configured sample rate.
#
# The ALSA loopback (snd-aloop) caps at 192000 Hz and does NOT accept U8, so
# sox decimates to OUT_RATE and converts U8 -> S16_LE before aplay hands the
# stream to the loopback. Pick an OUT_RATE that your decoder wants and that is
# <= 192000.
#
# Configuration is via environment variables (see the systemd unit, or export
# them before running). Defaults use RFC 5737 documentation addresses --
# change SDR_HOST to your rtl_tcp host.
# ---------------------------------------------------------------------------
set -uo pipefail

SDR_HOST="${SDR_HOST:-192.0.2.20}"           # host running rtl_tcp
SDR_PORT="${SDR_PORT:-1234}"                  # rtl_tcp -p
IN_RATE="${IN_RATE:-1536000}"                # MUST match rtl_tcp -s
OUT_RATE="${OUT_RATE:-96000}"                # decoder rate, must be <= 192000
LOOPBACK_DEV="${LOOPBACK_DEV:-hw:Loopback,0,0}"  # aplay target (snd-aloop)

nc "$SDR_HOST" "$SDR_PORT" \
  | tail -c +13 \
  | sox -t raw -r "$IN_RATE" -e unsigned -b 8 -c 2 - \
        -t raw -r "$OUT_RATE" -e signed -b 16 -c 2 - \
  | aplay -q -D "$LOOPBACK_DEV" -f S16_LE -c 2 -r "$OUT_RATE" -t raw
