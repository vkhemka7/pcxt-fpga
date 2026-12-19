#!/usr/bin/env python3
"""Make sw/dos/song.inc for sw/dos/adplay.asm: our own AdLib arrangement of Grieg's "In the Hall of the
Mountain King" (1875, public domain), compiled into register writes per row.

  python3 tools/make_song.py

The theme plays four times, each round faster (5, 4, 3, 2 timer ticks per eighth note, the BIOS timer runs at
18.2 Hz) and with more instruments: pizzicato bass and lead, then a pad and hi-hats, then a bell an octave up
and full drums (rhythm mode). An ending chord, a short rest, and the song loops.

song.inc layout:
  init:  db n, then n pairs (register, value): instruments, rhythm mode, waveform select
  song:  rows of  db ticks, n_on, n_on pairs, n_off, n_off pairs  ; ticks = 0 ends the song (loop)
The player writes the "on" pairs at the start of a row, waits ticks - 1 timer ticks, writes the "off" pairs
(key off for notes that end with this row, drums off) and waits one more tick.
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RATE = 49716                                        # the chip's sample rate, which DOS programs assume

NOTES = {"C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11}


def midi(name):
    return NOTES[name[:-1]] + 12 * (int(name[-1]) + 1)


def fblk(m):
    hz = 440 * 2 ** ((m - 69) / 12)
    for blk in range(8):
        f = round(hz * (1 << (20 - blk)) / RATE)
        if f < 1024:
            return blk, f
    raise ValueError(m)


def op1(ch):
    return (ch // 3) * 8 + ch % 3


# instrument patches (our own): (20h, 40h, 60h, 80h, E0h) for operator 1 and 2, C0h
LEAD = ((0x21, 0x1A, 0xF3, 0x35, 0x00), (0x21, 0x02, 0xF4, 0x47, 0x00), 0x06)   # reedy FM, feedback 3
PAD = ((0x21, 0x1E, 0x64, 0x1A, 0x00), (0x22, 0x14, 0x64, 0x1A, 0x00), 0x01)    # soft organ, additive
BASS = ((0x01, 0x12, 0xF6, 0xF6, 0x00), (0x01, 0x03, 0xF4, 0xF5, 0x00), 0x0A)   # pizzicato pluck, feedback 5
BELL = ((0x07, 0x1E, 0xF5, 0xF6, 0x00), (0x01, 0x06, 0xF3, 0xF6, 0x00), 0x00)   # bell: modulator x7
CH_LEAD, CH_PAD, CH_BASS, CH_BELL = 0, 1, 2, 3
BD, SD, TT, CY, HH = 0x10, 0x08, 0x04, 0x02, 0x01

A = [("B3", 1), ("C#4", 1), ("D4", 1), ("E4", 1), ("F#4", 1), ("D4", 1), ("F#4", 2),
     ("F4", 1), ("C#4", 1), ("F4", 2), ("E4", 1), ("C4", 1), ("E4", 2),
     ("B3", 1), ("C#4", 1), ("D4", 1), ("E4", 1), ("F#4", 1), ("D4", 1), ("F#4", 1), ("B4", 1),
     ("A4", 1), ("F#4", 1), ("D4", 1), ("F#4", 1), ("A4", 4)]
B = [("F#4", 1), ("G#4", 1), ("A#4", 1), ("B4", 1), ("C#5", 1), ("A#4", 1), ("C#5", 2),
     ("D5", 1), ("A#4", 1), ("D5", 2), ("C#5", 1), ("A#4", 1), ("C#5", 2),
     ("F#4", 1), ("G#4", 1), ("A#4", 1), ("B4", 1), ("C#5", 1), ("A#4", 1), ("C#5", 1), ("F#5", 1),
     ("E5", 1), ("C#5", 1), ("A#4", 1), ("C#5", 1), ("E5", 4)]
BASS_A = ["B2", "F#2", "B2", "F#2", "C#3", "G#2", "C3", "G2", "B2", "F#2", "B2", "F#2", "D3", "A2", "F#2", "C#3"]
BASS_B = ["F#2", "C#3", "F#2", "C#3", "A#2", "F2", "F#2", "C#3", "F#2", "C#3", "F#2", "C#3", "C#3", "G#2", "C#3", "F#2"]
PAD_A = ["D4", "D4", "F4", "E4", "D4", "D4", "F#4", "C#4"]
PAD_B = ["A#4", "A#4", "A#4", "A#4", "A#4", "A#4", "G#4", "G#4"]


def init_writes():
    w = [(0x01, 0x20), (0x08, 0x00), (0xBD, 0x20)]           # waveform select on, rhythm mode on, drums off
    for ch, (m, c, conn) in ((CH_LEAD, LEAD), (CH_PAD, PAD), (CH_BASS, BASS), (CH_BELL, BELL)):
        for o, regs in ((op1(ch), m), (op1(ch) + 3, c)):
            w += [(base + o, v) for base, v in zip((0x20, 0x40, 0x60, 0x80, 0xE0), regs)]
        w.append((0xC0 + ch, conn))
    # drums: channel 6 bass drum (2 operators), 7 hi-hat (op 1) + snare (op 2), 8 tom (op 1) + cymbal (op 2)
    drums = {op1(6): (0x00, 0x0D, 0xF8, 0x47, 0x00), op1(6) + 3: (0x00, 0x00, 0xF6, 0x46, 0x00),
             op1(7): (0x01, 0x06, 0xF8, 0xF8, 0x00), op1(7) + 3: (0x01, 0x02, 0xF7, 0xF7, 0x00),
             op1(8): (0x02, 0x04, 0xF6, 0xF6, 0x00), op1(8) + 3: (0x01, 0x05, 0xF5, 0xF5, 0x00)}
    for o, regs in drums.items():
        w += [(base + o, v) for base, v in zip((0x20, 0x40, 0x60, 0x80, 0xE0), regs)]
    w += [(0xC6, 0x08)]
    for ch, note in ((6, "G1"), (7, "D4"), (8, "A3")):
        blk, f = fblk(midi(note))
        w += [(0xA0 + ch, f & 0xFF), (0xB0 + ch, (blk << 2) | (f >> 8))]
    return w


def build():
    rows = []                                                 # (ticks, on, off)

    def add_section(melody, bassl, padl, rnd, tk):
        n = 32
        on = [[] for _ in range(n)]
        off = [[] for _ in range(n)]

        def note(ch, r, length, name):
            blk, f = fblk(midi(name))
            on[r] += [(0xA0 + ch, f & 0xFF), (0xB0 + ch, 0x20 | (blk << 2) | (f >> 8))]
            off[r + length - 1] += [(0xB0 + ch, (blk << 2) | (f >> 8))]
        r = 0
        for name, ln in melody:
            note(CH_LEAD, r, ln, name)
            if rnd >= 2:
                note(CH_BELL, r, ln, name[:-1] + str(int(name[-1]) + 1))
            r += ln
        for k, name in enumerate(bassl):
            note(CH_BASS, 2 * k, 2, name)
        if rnd >= 1:
            for k, name in enumerate(padl):
                note(CH_PAD, 4 * k, 4, name)
        for r in range(n):
            bits = 0
            if rnd >= 1:
                bits |= HH
                if r % 4 == 0:
                    bits |= BD
            if rnd >= 2 and r % 4 == 2:
                bits |= SD
            if rnd >= 3 and r % 8 == 7:
                bits |= TT
            if bits:
                on[r].append((0xBD, 0x20 | bits))
                off[r].append((0xBD, 0x20))
            rows.append((tk, on[r], off[r]))

    for rnd, tk in enumerate((5, 4, 3, 2)):
        for mel, bl, pl in ((A, BASS_A, PAD_A), (B, BASS_B, PAD_B), (A, BASS_A, PAD_A)):
            add_section(mel, bl, pl, rnd, tk)
    # ending: B minor chord with bass drum and cymbal, held, then a rest
    end_on, end_off = [], []
    for ch, name in ((CH_LEAD, "B4"), (CH_PAD, "F#4"), (CH_BASS, "B2"), (CH_BELL, "D5")):
        blk, f = fblk(midi(name))
        end_on += [(0xA0 + ch, f & 0xFF), (0xB0 + ch, 0x20 | (blk << 2) | (f >> 8))]
        end_off += [(0xB0 + ch, (blk << 2) | (f >> 8))]
    rows.append((24, end_on + [(0xBD, 0x20 | BD | CY)], end_off + [(0xBD, 0x20)]))
    rows.append((36, [], []))
    return rows


def main():
    init = init_writes()
    rows = build()
    path = os.path.join(ROOT, "sw", "dos", "song.inc")
    nbytes = 0
    with open(path, "w") as f:
        f.write("; song.inc: \"In the Hall of the Mountain King\" (Grieg), our AdLib arrangement. Made by tools/make_song.py.\n")
        f.write("init:   db      %d\n" % len(init))
        for a, v in init:
            f.write("        db      %3d, %3d\n" % (a, v))
        f.write("song:\n")
        for tk, on, off in rows:
            b = [tk, len(on)] + [x for p in on for x in p] + [len(off)] + [x for p in off for x in p]
            nbytes += len(b)
            f.write("        db      " + ", ".join(str(x) for x in b) + "\n")
        f.write("        db      0\n")
    ticks = sum(r[0] for r in rows)
    print("%d init writes, %d rows, %d bytes, %.1f s per loop -> %s"
          % (len(init), len(rows), nbytes + 1, ticks / 18.2065, os.path.relpath(path, ROOT)))


if __name__ == "__main__":
    main()
