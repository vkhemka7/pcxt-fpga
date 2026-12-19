#!/usr/bin/env python3
"""Render the OPL register writes our Doom build logged (option -opllog -> OPLLOG.BIN) through the FM synthesiser
model (tools/opl2_model.py, the reference for rtl/audio/opl2.sv) into a WAV.

  python3 tools/doom_music_wav.py OPLLOG.BIN out.wav [--seconds 30]

OPLLOG.BIN: 4 bytes per write: music tick (16 bits, 140 per second), register, value.
"""
import argparse
import os
import sys
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import opl2_model as OM                             # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("wav")
    ap.add_argument("--seconds", type=float, default=30)
    a = ap.parse_args()
    d = open(a.log, "rb").read()
    ev, base, last = [], None, 0
    for i in range(0, len(d) - 3, 4):
        t = d[i] | (d[i + 1] << 8)
        if base is None:
            base = t
        tt = (t - base) & 0xFFFF
        ev.append((tt, d[i + 2], d[i + 3]))
    rate = 25e6 / OM.SAMPLE_CLKS
    o = OM.Opl2()
    n = int(min(a.seconds, (ev[-1][0] if ev else 0) / 140 + 1) * rate)
    out = bytearray()
    k = 0
    notes = sum(1 for _, r, v in ev if 0xB0 <= r <= 0xB8 and v & 0x20)
    peak = 0
    for i in range(n):
        t = i / rate * 140
        while k < len(ev) and ev[k][0] <= t:
            o.reg_write(ev[k][1], ev[k][2])
            k += 1
        s = o.sample()
        peak = max(peak, abs(s))
        out += (s & 0xFFFF).to_bytes(2, "little")
    with wave.open(a.wav, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(round(rate))
        w.writeframes(bytes(out))
    print("%d register writes, %d key-ons, %.1f s rendered, peak %d -> %s" % (len(ev), notes, n / rate, peak, a.wav))


if __name__ == "__main__":
    main()
