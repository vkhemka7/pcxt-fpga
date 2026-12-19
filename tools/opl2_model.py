#!/usr/bin/env python3
"""Python model of rtl/audio/opl2.sv, our AdLib-compatible FM synthesiser (docs/sound_design.md).

  python3 tools/opl2_model.py            independent checks, planted-bug test, tables, test vectors

Written from the YM3812 datasheet's register descriptions (rates, levels in dB, waveforms, timers);
the tables are computed here from their mathematical definitions. The RTL mirrors this file bit for bit:
same slot order, same arithmetic, same order of operations inside a slot.

Outputs:
  rtl/audio/opl2_rom_pkg.sv   log-sine, exponent, key-scale and multiple ROMs as SystemVerilog functions
  tb/vectors/opl2.vec         register writes and per-block sample hashes for tb/tb_opl2.sv

One sample = one pass over the 18 operator slots (channel 0 op 1, channel 0 op 2, channel 1 op 1, ...).
"""
import math
import os
import random
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------------------------------------------------------------- tables (from their definitions)
LOGSIN = [int(-math.log2(math.sin((i + 0.5) * math.pi / 512)) * 256 + 0.5) for i in range(256)]  # -log2(sin) in 1/256
EXP = [int((2 ** (i / 256) - 1) * 1024 + 0.5) for i in range(256)]                                # 2^(i/256) mantissa
KSLT = [0] + [int(24 + 8 * math.log2(i) + 0.5) for i in range(1, 16)]   # key scale, 0.75 dB units, block 7
MT = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30]       # frequency multiple x2 (0 = 1/2)
ATT, DEC, SUS, REL = 0, 1, 2, 3
SAMPLE_CLKS = 503                                   # 25 MHz / 503 = 49,702 Hz (the chip: 49,716 Hz)
TIMER_CLKS = 2000                                   # 80 us at 25 MHz


def op_offset(s):
    """Register offset of slot s (0..17): channel s//2, operator s%2."""
    ch = s >> 1
    return (ch // 3) * 8 + ch % 3 + 3 * (s & 1)


def wave(idx, ws, att):
    """One waveform sample: phase idx (10 bits), waveform ws, attenuation att (9 bits, 0.1875 dB)."""
    hi = (idx >> 9) & 1
    q = (idx >> 8) & 1
    if (ws == 1 and hi) or (ws == 3 and q):
        return 0
    i8 = (~idx & 255) if q else (idx & 255)
    lg = LOGSIN[i8] + (att << 3)
    m = ((EXP[255 - (lg & 255)] + 1024) << 1) >> (lg >> 8)
    return -m if (hi and ws == 0) else m


class Opl2:
    def __init__(self, bug=None):
        self.bug = bug                                # planted-bug name (tests only)
        self.R = [0] * 256
        self.addr = 0
        self.phase = [0] * 18
        self.env = [511] * 18
        self.stage = [REL] * 18
        self.eacc = [0] * 18
        self.kon = [0] * 18
        self.fb0 = [0] * 9
        self.fb1 = [0] * 9
        self.scnt = 0
        self.am_pos = 0
        self.noise = 1
        # timers
        self.pre = 0
        self.pre2 = 0
        self.cnt1 = 0
        self.cnt2 = 0
        self.t1f = 0
        self.t2f = 0

    # ------------------------------------------------------------ CPU side
    def io_write(self, port, v):
        if port & 1 == 0:
            self.addr = v
        else:
            self.reg_write(self.addr, v)

    def reg_write(self, a, v):
        if a == 4:
            if v & 0x80:
                self.t1f = self.t2f = 0               # IRQ reset: flags cleared, nothing else written
                return
            if v & 1:
                self.cnt1 = self.R[2]
            if v & 2:
                self.cnt2 = self.R[3]
        self.R[a] = v

    def status(self):
        return ((self.t1f | self.t2f) << 7) | (self.t1f << 6) | (self.t2f << 5) | 0x06

    def clocks(self, n):
        """Advance the timers by n system clocks."""
        for _ in range(n):
            self.pre += 1
            if self.pre == TIMER_CLKS:
                self.pre = 0
                self.tick(1)
                self.pre2 = (self.pre2 + 1) & 3
                if self.pre2 == 0:
                    self.tick(2)

    def tick(self, t):
        r4 = self.R[4]
        if t == 1 and r4 & 1:
            self.cnt1 += 1
            if self.cnt1 == 256:
                self.cnt1 = self.R[2]
                if not r4 & 0x40:
                    self.t1f = 1
        if t == 2 and r4 & 2:
            self.cnt2 += 1
            if self.cnt2 == 256:
                self.cnt2 = self.R[3]
                if not r4 & 0x20:
                    self.t2f = 1

    # ------------------------------------------------------------ one output sample
    def sample(self):
        R = self.R
        wse = (R[1] >> 5) & 1
        nts = (R[8] >> 6) & 1
        bd = R[0xBD]
        dam, dvb, rhy = (bd >> 7) & 1, (bd >> 6) & 1, (bd >> 5) & 1
        vpos = (self.scnt >> 10) & 7
        t = self.am_pos if self.am_pos < 105 else 209 - self.am_pos
        amv = (t >> 2) if dam else (t >> 4)
        nb = self.noise & 1
        mix = 0
        mod_out = 0
        hhbit = 0
        for s in range(18):
            ch, op = s >> 1, s & 1
            off = op_offset(s)
            r20, r40, r60, r80, re0 = R[0x20 + off], R[0x40 + off], R[0x60 + off], R[0x80 + off], R[0xE0 + off]
            fnum = ((R[0xB0 + ch] & 3) << 8) | R[0xA0 + ch]
            blk = (R[0xB0 + ch] >> 2) & 7
            k = (R[0xB0 + ch] >> 5) & 1
            fbv = (R[0xC0 + ch] >> 1) & 7
            cnt = R[0xC0 + ch] & 1
            drum = rhy and ch >= 6
            if drum:
                k |= (bd >> {12: 4, 13: 4, 14: 0, 15: 3, 16: 2, 17: 1}[s]) & 1
            # key on / off
            if k and not self.kon[s]:
                self.stage[s] = ATT
                self.phase[s] = 0
            elif not k and self.kon[s]:
                self.stage[s] = REL
            self.kon[s] = k
            # attenuation
            kv = max(0, KSLT[fnum >> 6] - 8 * (7 - blk))
            kb = r40 >> 6
            if self.bug == "ksl_swap":
                kb = {1: 2, 2: 1}.get(kb, kb)
            ksl = 0 if kb == 0 else (kv << 1) if kb == 1 else kv if kb == 2 else (kv << 2)
            att = min(511, self.env[s] + ((r40 & 63) << 2) + ksl + (amv if r20 & 0x80 else 0))
            # phase index
            p = self.phase[s] >> 10
            rh = rhy and ch >= 7
            if s == 14 and rhy:
                hhbit = p >> 9
            if rh and s == 14:                           # hi-hat: noise sign at a fixed level
                idx = (nb << 9) | 0xC0
            elif rh and s == 15:                         # snare: its tone with a noise sign
                idx = p ^ (nb << 9)
            elif rh and s == 16:                         # tom: plain tone
                idx = p
            elif rh and s == 17:                         # cymbal: square of two tones XORed
                idx = ((((p >> 9) ^ hhbit) & 1) << 9) | 0x100
            elif op == 0:
                sh = 9 - fbv if self.bug != "fb_shift" else 8 - fbv
                pm = 0 if fbv == 0 else (self.fb0[ch] + self.fb1[ch]) >> sh
                idx = (p + pm) & 0x3FF
            else:
                pm = mod_out if cnt == 0 else 0
                idx = (p + pm) & 0x3FF
            ws = (re0 & 3) if wse else 0
            out = wave(idx, ws, att)
            if op == 0:
                if not rh:
                    self.fb1[ch] = self.fb0[ch]
                    self.fb0[ch] = out
                mod_out = out
            else:
                a, b = mod_out, out
                if rh:
                    mix += 2 * (a + b)
                elif drum:                                # bass drum (channel 6)
                    mix += 2 * (b if cnt == 0 else a + b)
                else:
                    mix += b if cnt == 0 else a + b
            # phase advance
            if r20 & 0x40:
                d = (fnum >> 7) if dvb else (fnum >> 8)
                vd = (0, d >> 1, d, d >> 1, 0, -(d >> 1), -d, -(d >> 1))[vpos]
            else:
                vd = 0
            mt = MT[r20 & 15]
            if self.bug == "mt_table" and (r20 & 15) == 10:
                mt = 22
            inc = (((fnum + vd) << blk) * mt) >> 1
            self.phase[s] = (self.phase[s] + inc) & 0xFFFFF
            # envelope
            ksrn = (blk << 1) | (((fnum >> 8) if nts else (fnum >> 9)) & 1)
            rof = ksrn if r20 & 0x10 else ksrn >> 2
            st = self.stage[s]
            if st == ATT:
                rr = r60 >> 4
            elif st == DEC:
                rr = r60 & 15
            elif st == SUS:
                rr = 0 if r20 & 0x20 else r80 & 15
            else:
                rr = r80 & 15
            rate = 0 if rr == 0 else min(63, 4 * rr + rof)
            einc = 0 if rr == 0 else (4 + (rate & 3)) << (rate >> 2)
            tot = self.eacc[s] + einc
            n = tot >> 15
            self.eacc[s] = tot & 0x7FFF
            e = self.env[s]
            if st == ATT:
                if rate >= 60:
                    e = 0
                elif n:
                    dec = ((e * n) >> 3) + n
                    e = 0 if dec >= e else e - dec
                if e == 0 and self.bug != "attack_stuck":
                    st = DEC
            else:
                e = min(511, e + n)
                sl = 496 if (r80 >> 4) == 15 else (r80 >> 4) << 4
                if st == DEC and e >= sl:
                    st = SUS
            self.env[s] = e
            self.stage[s] = st
        # end of sample
        self.scnt = (self.scnt + 1) & 0xFFFF
        if (self.scnt & 63) == 0:
            self.am_pos = 0 if self.am_pos == 209 else self.am_pos + 1
        bit = ((self.noise >> 22) ^ (self.noise >> 17)) & 1
        self.noise = ((self.noise << 1) | bit) & 0x7FFFFF
        return max(-32768, min(32767, mix))


# ---------------------------------------------------------------- helpers for tests and demos
def fnum_for(hz, mult=1.0, rate=25e6 / SAMPLE_CLKS):
    """Block and F-number for a frequency (datasheet: f = fnum * rate * 2^(block-20) * mult)."""
    for blk in range(8):
        f = round(hz * (1 << (20 - blk)) / rate / mult)
        if f < 1024:
            return blk, f
    return 7, 1023


def h32(samples):
    h = 0
    for v in samples:
        h = (h * 31 + (v & 0xFFFF)) & 0xFFFFFFFF
    return h


def run(o, n):
    return [o.sample() for _ in range(n)]


def setw(o, pairs):
    for a, v in pairs:
        o.reg_write(a, v)


def tone_regs(ch, hz, tl_car=0, tl_mod=63, ar=15, dr=0, sl=0, rr=15, egt=1, mult=1, ws=0, fb=0, cnt=0,
              ksl=0, ksr=0, key=1, mod=None):
    o1 = (ch // 3) * 8 + ch % 3
    o2 = o1 + 3
    blk, f = fnum_for(hz, max(0.5, mult) if mult else 0.5)
    mcode = mult if mult >= 1 else 0
    car20 = (egt << 5) | (ksr << 4) | mcode
    m20, m40, m60, m80 = mod if mod else (0x21, tl_mod, 0xF0, 0x0F)
    return [(0x20 + o1, m20), (0x40 + o1, m40), (0x60 + o1, m60), (0x80 + o1, m80), (0xE0 + o1, 0),
            (0x20 + o2, car20), (0x40 + o2, (ksl << 6) | tl_car), (0x60 + o2, (ar << 4) | dr),
            (0x80 + o2, (sl << 4) | rr), (0xE0 + o2, ws), (0xC0 + ch, (fb << 1) | cnt),
            (0xA0 + ch, f & 255), (0xB0 + ch, (key << 5) | (blk << 2) | (f >> 8))]


# ---------------------------------------------------------------- independent checks (datasheet numbers)
def checks():
    rate = 25e6 / SAMPLE_CLKS
    ok = True

    def bad(msg):
        nonlocal ok
        ok = False
        print("FAIL:", msg)

    # 1. pitch: zero crossings of a plain sine against f = fnum * rate * 2^(block-20) * mult
    for hz, mult in ((440, 1), (110, 2), (1000, 1), (55, 0.5), (3000, 4)):
        o = Opl2()
        setw(o, tone_regs(0, hz, mult=mult))
        blk, f = fnum_for(hz, mult)
        want = f * rate * 2 ** (blk - 20) * mult
        x = run(o, 30000)[2000:]
        ups = [i for i in range(1, len(x)) if x[i - 1] < 0 <= x[i]]
        got = (len(ups) - 1) * rate / (ups[-1] - ups[0])
        if abs(got / want - 1) > 0.002:
            bad("pitch %g Hz mult %g: %.2f Hz, want %.2f" % (hz, mult, got, want))
    print("pitch: 5 tones within 0.2% of the datasheet formula")

    # 2. levels: total level is 0.75 dB a step; amplitude of TL 0 = 4090 (full scale of one operator)
    def peak(regs, n=6000):
        o = Opl2()
        setw(o, regs)
        return max(abs(v) for v in run(o, n)[1000:])
    p0 = peak(tone_regs(0, 440))
    for tl in (8, 16, 32, 48):
        db = 20 * math.log10(p0 / peak(tone_regs(0, 440, tl_car=tl)))
        if abs(db - 0.75 * tl) > 0.3:
            bad("TL %d: %.2f dB, want %.2f" % (tl, db, 0.75 * tl))
    print("total level: 0.75 dB per step within 0.3 dB; full scale %d" % p0)

    # 3. key scale level: 1.5 / 3 / 6 dB per octave once above the knee
    for kslc, dbo in ((2, 1.5), (1, 3.0), (3, 6.0)):
        a = peak(tone_regs(0, 1760, ksl=kslc))
        b = peak(tone_regs(0, 3520, ksl=kslc))
        db = 20 * math.log10(a / b)
        if abs(db - dbo) > 0.25:
            bad("KSL %d: %.2f dB/octave, want %.1f" % (kslc, db, dbo))
    print("key scale level: 1.5, 3, 6 dB per octave within 0.25 dB")

    # 4. envelope: decay time halves for each step of the rate; sustain level in 3 dB steps
    def decay_samples(dr):
        o = Opl2()
        setw(o, tone_regs(0, 440, dr=dr, sl=15, egt=1))
        o.sample()                                        # key on: instant attack to 0 dB
        n = 0
        while o.env[1] < 496 and n < 3_000_000:
            o.sample()
            n += 1
        return n
    t = {dr: decay_samples(dr) for dr in (6, 7, 8, 10)}
    for a, b in ((6, 7), (7, 8)):
        r = t[a] / t[b]
        if abs(r - 2) > 0.1:
            bad("decay rate %d -> %d: time ratio %.3f, want 2" % (a, b, r))
    secs = t[10] / rate * 96 / 93
    want = 39.28 / 2 ** 9 * 4 / 6                           # datasheet: rate 4 takes about 39.3 s for 96 dB; this tone
                                                            # (block 4, KSR off) has rate 4 * 10 + 2 = 42
    if abs(secs / want - 1) > 0.1:
        bad("DR 10 (rate 42) takes %.0f ms for 96 dB, datasheet about %.0f ms" % (secs * 1000, want * 1000))
    print("decay: halves per rate step (DR 6/7/8 ratios %.3f, %.3f); DR 10 (rate 42) = %.0f ms for 96 dB (datasheet ~%.0f ms)"
          % (t[6] / t[7], t[7] / t[8], secs * 1000, want * 1000))
    for sl in (1, 4, 10):
        o = Opl2()
        setw(o, tone_regs(0, 440, dr=12, sl=sl, egt=1))
        run(o, 20000)
        db = o.env[1] * 0.1875
        if abs(db - 3 * sl) > 0.5 or o.stage[1] != SUS:
            bad("sustain level %d: %.2f dB, want %d" % (sl, db, 3 * sl))
    print("sustain level: 3 dB steps within 0.5 dB")

    # 5. waveforms (WSE on): half sine never negative, abs sine never negative, quarter pulses zero half the time
    for ws in (1, 2, 3):
        o = Opl2()
        setw(o, [(1, 0x20)] + tone_regs(0, 440, ws=ws))
        x = run(o, 4000)[500:]
        neg = sum(v < 0 for v in x)
        zero = sum(v == 0 for v in x) / len(x)
        want_zero = {1: 0.5, 2: 0.0, 3: 0.5}[ws]
        if neg or abs(zero - want_zero) > 0.03:
            bad("waveform %d: %d negative, %.2f zero" % (ws, neg, zero))
    o = Opl2()
    setw(o, tone_regs(0, 440, ws=2))                      # WSE off: waveform select ignored
    if not any(v < 0 for v in run(o, 2000)):
        bad("waveform select used while WSE = 0")
    print("waveforms 1-3 shapes right; ignored while WSE = 0")

    # 6. FM: a modulator at twice the carrier puts energy at 3f; with the modulator silent there is none
    def harm(regs, k):
        o = Opl2()
        setw(o, regs)
        x = run(o, 12000)[2000:]
        blk, f = fnum_for(500)
        f0 = f * rate * 2 ** (blk - 20)
        w = 2 * math.pi * k * f0 / rate
        re = sum(v * math.cos(w * i) for i, v in enumerate(x))
        im = sum(v * math.sin(w * i) for i, v in enumerate(x))
        return math.hypot(re, im) / len(x)
    modp = (0x22, 20, 0xF0, 0x0F)
    on, off = harm(tone_regs(0, 500, mod=modp), 3), harm(tone_regs(0, 500, mod=(0x22, 63, 0x00, 0x0F)), 3)
    if not (on > 20 * max(off, 1e-9) and on > 50):
        bad("FM sideband: %.1f with modulator, %.3f without" % (on, off))
    print("FM: sideband at 3f = %.0f with the modulator, %.2f without" % (on, off))

    # 7. timers: the AdLib detection sequence, and overflow times
    o = Opl2()
    o.reg_write(4, 0x60)
    o.reg_write(4, 0x80)
    s1 = o.status()
    o.reg_write(2, 0xFF)
    o.reg_write(4, 0x21)
    o.clocks(2100)
    s2 = o.status()
    if (s1 & 0xE0) != 0 or (s2 & 0xE0) != 0xC0:
        bad("detection: status %02X then %02X" % (s1, s2))
    o.reg_write(4, 0x60)
    o.reg_write(4, 0x80)
    print("timers: AdLib detection reads %02X then %02X (wants 00h and C0h in the top bits)" % (s1 & 0xE0, s2 & 0xE0))
    return ok


# ---------------------------------------------------------------- test vectors
MAX_GROUP = 20                                          # writes per gap between samples (tb_opl2 checks the timing)


class VecWriter:
    def __init__(self, o):
        self.o = o
        self.lines = []
        self.pending = []
        self.nsamples = 0
        self.blocks = []

    def w(self, a, v):
        self.pending.append((a, v))

    def ws(self, pairs):
        self.pending.extend(pairs)

    def flush(self):
        while self.pending:
            grp, self.pending = self.pending[:MAX_GROUP], self.pending[MAX_GROUP:]
            for a, v in grp:
                self.lines.append("W %d %d" % (a, v))
                self.o.reg_write(a, v)
            if self.pending:
                self.s(1)

    def s(self, n):
        self.flush()
        while n:
            k = min(n, 64)
            x = run(self.o, k)
            self.lines.append("S %d %d" % (k, h32(x)))
            self.blocks.append(x)
            self.nsamples += k
            n -= k


def vectors(bug=None):
    rng = random.Random(385)
    o = Opl2(bug)
    v = VecWriter(o)

    def go(n):
        v.flush()
        v.s(n)
    go(1)                                                   # one silent sample first (as after reset)
    # plain tones, every multiplier and block on channel 0
    for m in range(16):
        v.ws(tone_regs(0, 300, mult=m if m else 0.5, ar=15, rr=15))
        v.ws([(0x20 + 3, 0x20 | m)])
        go(150)
    # envelopes: ADSR shapes on three channels, key off halfway
    for ar, dr, sl, rr, egt in ((10, 6, 4, 7, 1), (6, 9, 8, 5, 0), (12, 3, 2, 9, 1), (15, 12, 15, 3, 0)):
        v.ws(tone_regs(1, 523, ar=ar, dr=dr, sl=sl, rr=rr, egt=egt))
        v.ws(tone_regs(2, 659, ar=ar, dr=dr, sl=sl, rr=rr, egt=egt, ksr=1))
        go(900)
        v.ws([(0xB1, 0), (0xB2, 0)])
        go(600)
    # feedback, connection, waveforms, KSL, AM, vibrato
    v.ws([(1, 0x20), (0xBD, 0xC0)])
    for k in range(12):
        ch = k % 9
        v.ws(tone_regs(ch, 200 + 70 * k, fb=k % 8, cnt=k & 1, ws=k & 3, ksl=k & 3,
                       mod=(0xC0 | (k & 15), 10 + k, 0xF3, 0x25)))
        v.ws([(0x20 + op_offset(2 * ch + 1), 0xE0 | (k & 15))])
        go(300)
    # rhythm mode: drum hits with key off between them
    v.ws(tone_regs(6, 60, mod=(0x01, 12, 0xF6, 0x47), dr=6, sl=15, egt=0, rr=6, key=0))
    v.ws(tone_regs(7, 400, dr=7, sl=15, egt=0, rr=7, key=0, mod=(0x01, 0, 0xF7, 0x07)))
    v.ws(tone_regs(8, 300, dr=6, sl=15, egt=0, rr=6, key=0, mod=(0x01, 4, 0xF7, 0x07)))
    for bits in (0x10, 0x01, 0x08, 0x04, 0x02, 0x1F, 0x11, 0x0A):
        v.w(0xBD, 0x20)
        go(40)
        v.w(0xBD, 0x20 | bits | 0xC0)
        go(400)
    v.w(0xBD, 0)
    go(100)
    # random register fuzz: everything except the timer registers, keys toggling
    for rnd in range(70):
        for _ in range(rng.randrange(3, 40)):
            a = rng.choice([1, 8, 0xBD] + [b + op_offset(s) for b in (0x20, 0x40, 0x60, 0x80, 0xE0) for s in range(18)]
                           + [b + c for b in (0xA0, 0xB0, 0xC0) for c in range(9)])
            val = rng.randrange(256)
            if 0x40 <= a <= 0x55 and rng.random() < 0.6:
                val &= 0xDF                                  # keep many operators loud enough to matter
            v.w(a, val)
        go(rng.randrange(20, 260))
    # writes to the timer registers in between (must not disturb the sound)
    v.ws([(2, 0x80), (3, 0x10), (4, 0x03), (4, 0x80)])
    go(200)
    v.flush()
    return v


def write_tables():
    path = os.path.join(ROOT, "rtl", "audio", "opl2_rom_pkg.sv")
    with open(path, "w") as f:
        f.write("// opl2_rom_pkg.sv: ROMs for opl2.sv, made by tools/opl2_model.py from their definitions. Do not edit.\n")
        f.write("// logsin(i) = round(-log2(sin((i + 0.5) * pi / 512)) * 256): quarter sine as attenuation, 1/256 octave\n")
        f.write("// expo(i)   = round((2^(i / 256) - 1) * 1024)\n")
        f.write("// kslt(i)   = round(24 + 8 * log2(i)), kslt(0) = 0: key scale level at block 7, 0.75 dB units\n")
        f.write("// mt(i)     = 2 x the frequency multiple (register 20h bits 3-0; 0 means 1/2)\n")
        f.write("package opl2_rom_pkg;\n\n")
        for name, tab, w, n in (("logsin", LOGSIN, 12, 8), ("expo", EXP, 10, 8), ("kslt", KSLT, 6, 4), ("mt", MT, 5, 4)):
            f.write("  function automatic logic [%d:0] %s(input logic [%d:0] i);\n    case (i)\n" % (w - 1, name, n - 1))
            for i in range(0, len(tab), 4):
                f.write("     " + "".join(" %d'd%d: %s = %d'd%d;" % (n, j, name, w, tab[j]) for j in range(i, i + 4)) + "\n")
            f.write("      default: %s = '0;\n    endcase\n  endfunction\n\n" % name)
        f.write("endpackage\n")
    return path


def main():
    ok = checks()
    tpath = write_tables()
    v = vectors()
    vpath = os.path.join(ROOT, "tb", "vectors", "opl2.vec")
    with open(vpath, "w") as f:
        f.write("# opl2.vec: made by tools/opl2_model.py. W reg value | S samples hash (h = h*31 + sample, per block)\n")
        f.write("\n".join(v.lines) + "\n")
    nw = sum(1 for l in v.lines if l[0] == "W")
    loud = sum(1 for b in v.blocks for x in b if abs(x) > 500)
    print("vectors: %d writes, %d samples (%d above 500), %d blocks -> %s"
          % (nw, v.nsamples, loud, len(v.blocks), os.path.relpath(vpath, ROOT)))
    print("tables ->", os.path.relpath(tpath, ROOT))
    ref = [l for l in v.lines if l[0] == "S"]
    for bug in ("ksl_swap", "fb_shift", "mt_table", "attack_stuck"):
        bl = [l for l in vectors(bug).lines if l[0] == "S"]
        diff = sum(1 for a, b in zip(ref, bl) if a != b)
        print("planted bug %-13s: %d of %d blocks differ%s" % (bug, diff, len(ref), "" if diff else "  <-- NOT CAUGHT"))
        ok = ok and diff > 0
    print("ALL CHECKS PASS" if ok else "SOME CHECKS FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
