#!/usr/bin/env python3
"""Run a DOS .COM program that uses the AdLib FM synthesiser on the Python CPU and FM models; save a WAV.

  python3 tools/run_opl_demo.py ADPLAY.COM [--seconds 80] [--wav docs/sound/adplay.wav] [--skip 0]
  python3 tools/run_opl_demo.py CUBEJAM.COM --gpu --wav docs/sound/cubejam.wav   (also the GPU model: frames, sync)

The CPU is tools/cpu8088_model.py with the same one wait clock on memory reads as xt_bus.sv, the
program loaded at 1000:0100 like DOS would. BIOS/DOS stubs: INT 16h says "no key", INT 21h AH=09h prints,
AH=4Ch (or INT 20h) ends. I/O 388h/389h go to tools/opl2_model.py (its timers run on the CPU clock, so
the program's own AdLib detection is exercised). The BIOS tick count at 0040:006Ch follows a 25 MHz clock
at 18.2065 Hz; when the program polls it, time jumps ahead to the next tick (the program only waits).

Every register write is time-stamped; afterwards the FM model renders the writes into 16-bit samples at
25 MHz / 503 = 49,702 Hz, the same as opl2.sv on the board. --skip starts the WAV that many seconds in.
"""
import argparse
import os
import sys
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpu8088_model as CM                          # noqa: E402
import gpu_model as GM                              # noqa: E402
import opl2_model as OM                             # noqa: E402

LOAD_SEG = 0x1000
STUB_SEG = 0x0050
SYS_HZ = 25_000_000
TICK_CLKS = SYS_HZ / 18.2065
FRAME_CLKS = 800 * 525                              # one HDMI frame at 25 MHz (59.52 Hz): GPU flips happen at its start


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("com")
    ap.add_argument("--seconds", type=float, default=0, help="stop after this much music (0: one loop of sw/dos/song.inc)")
    ap.add_argument("--skip", type=float, default=0, help="WAV starts this many seconds in")
    ap.add_argument("--wav", default="docs/sound/adplay.wav")
    ap.add_argument("--gpu", action="store_true", help="also run the GPU model (2C0h-2CFh, palette), flips at 59.52 Hz")
    ap.add_argument("--shots", default="3,15,30,45,62,72", help="--gpu: seconds after the first note to save frames at")
    ap.add_argument("--frames-out", default="docs/gpu_frames/cubejam")
    a = ap.parse_args()

    mem = bytearray(1 << 20)
    prog = open(a.com, "rb").read()
    base = LOAD_SEG * 16
    mem[base + 0x100:base + 0x100 + len(prog)] = prog
    mem[base:base + 2] = b"\xCD\x20"
    stubs = {
        0x10: b"\xCF",                              # INT 10h: IRET
        0x16: bytes.fromhex("558BEC834E06405DCF"),  # INT 16h: ZF set (no key), IRET
        0x20: bytes.fromhex("B44CE6E0CF"),          # INT 20h: mov ah,4Ch; out 0E0h,al; iret
        0x21: bytes.fromhex("E6E0CF"),              # INT 21h: out 0E0h,al (the runner looks at AH); iret
    }
    for k, (vec, code) in enumerate(sorted(stubs.items())):
        off = k * 16
        mem[STUB_SEG * 16 + off:STUB_SEG * 16 + off + len(code)] = code
        mem[vec * 4:vec * 4 + 4] = bytes([off & 0xFF, off >> 8, STUB_SEG & 0xFF, STUB_SEG >> 8])

    cpu = CM.Cpu(bus_gap=1)
    cpu.load([0, 0, 0, 0, 0xFFFE, 0, 0, 0], [LOAD_SEG, LOAD_SEG, LOAD_SEG, LOAD_SEG], 0x100, 0x0200)
    opl = OM.Opl2()
    timer_at = 0                                    # virtual clock the FM timers have reached
    g = GM.Gpu() if a.gpu else None
    pal = [(0, 0, 0)] * 256
    pal_idx, pal_comp, pal_rgb, lo = 0, 0, [0, 0, 0], 0
    flip_due = 0                                    # when the last flip reaches the screen
    flips = []                                      # (time shown, translation z, background colour)
    shots_due = sorted(float(x) for x in a.shots.split(",") if x)
    shots = []
    events = {}
    writes = []                                     # (virtual clock, register, value)
    text = []
    clocks = 0                                      # CPU clocks run
    skipped = 0                                     # clocks jumped over while the program waited for a tick
    last_tick_read = -10 ** 9
    tick_seen = [-1, -2]                            # ticks returned by the last two reads of 0040:006Ch
    rd_wait = 0
    done = False
    first_note = None
    limit = (a.seconds or song_seconds() + 0.5) * SYS_HZ
    while not done:
        now = clocks + skipped
        addr, rd, wr, io, inta, wdata = cpu.bus_out()
        mem_rd = rd and not io
        ready = int((not mem_rd) or rd_wait)
        rd_wait = int(mem_rd and not rd_wait)
        rdata = 0xFF
        port = addr & 0x3FF
        if rd and ready:
            if not io:
                if addr in (0x46C, 0x46D):
                    if addr == 0x46C:
                        cur = int(now / TICK_CLKS)
                        # polling: the last two reads already returned this tick and nothing else happened
                        if now - last_tick_read < 400 and tick_seen[0] == tick_seen[1] == cur:
                            nxt = int((cur + 1) * TICK_CLKS) + 1
                            skipped += nxt - now
                            now = nxt
                        last_tick_read = now
                        tick_seen = [tick_seen[1], int(now / TICK_CLKS)]
                    t = int(now / TICK_CLKS) & 0xFFFF
                    rdata = (t >> 8) if addr == 0x46D else (t & 0xFF)
                else:
                    rdata = mem[addr]
            elif g is not None and port == 0x2C2:
                if now < flip_due:                       # the program waits for the flip: jump to it
                    skipped += flip_due - now
                    now = flip_due
                rdata = 0x24 | (g.front_b << 4)
            elif g is not None and port == 0x2C4:
                rdata = g.on
            elif port in (0x388, 0x389):
                opl.clocks(now - timer_at)
                timer_at = now
                rdata = opl.status()
        if wr and ready:
            if not io:
                mem[addr] = wdata
            elif port == 0x388:
                opl.clocks(now - timer_at)
                timer_at = now
                opl.io_write(0, wdata)
            elif port == 0x389:
                opl.clocks(now - timer_at)
                timer_at = now
                reg = opl.addr
                opl.io_write(1, wdata)
                writes.append((now, reg, wdata))
                if first_note is None and 0xB0 <= reg <= 0xB8 and wdata & 0x20:
                    first_note = now
            elif g is not None and port == 0x2C0:
                lo = wdata
            elif g is not None and port == 0x2C1:
                front = g.front_b
                g.push(lo | (wdata << 8))
                g.run()
                if g.front_b != front:                   # a flip: shown at the start of the next HDMI frame
                    shown = (now // FRAME_CLKS + 1) * FRAME_CLKS
                    flip_due = shown
                    bank = g.b if g.front_b else g.a
                    flips.append((shown, g.m[11], bank[0]))
                    if shots_due and first_note is not None and shown - first_note >= shots_due[0] * SYS_HZ:
                        shots.append((shots_due.pop(0), snapshot(bank, pal)))
                    late = first_note is not None and shown - first_note > 30 * SYS_HZ
                    if late and len(flips) > 1 and "kick" not in events and flips[-1][1] < flips[-2][1]:
                        events["kick"] = snapshot(bank, pal)      # the frame a bass drum pulls the cube in
                    if late and len(flips) > 1 and "flash" not in events and flips[-1][2] == 1 and flips[-2][2] != 1:
                        events["flash"] = snapshot(bank, pal)     # the first frame of a snare flash
            elif g is not None and port == 0x2C4:
                g.on = wdata & 1
            elif g is not None and port == 0x3C8:
                pal_idx, pal_comp = wdata, 0
            elif g is not None and port == 0x3C9:
                pal_rgb[pal_comp] = wdata & 0x3F
                pal_comp += 1
                if pal_comp == 3:
                    pal[pal_idx] = tuple(pal_rgb)
                    pal_idx, pal_comp = (pal_idx + 1) & 0xFF, 0
            elif port == 0xE0:
                ah = cpu.gpr[0] >> 8
                if ah == 0x09:
                    p = cpu.sreg[3] * 16 + cpu.gpr[2]
                    s = bytearray()
                    while mem[p] != ord("$") and len(s) < 500:
                        s.append(mem[p])
                        p += 1
                    text.append(s.decode("ascii", "replace"))
                    sys.stdout.write("DOS: " + text[-1])
                elif ah == 0x4C:
                    done = True
        cpu.clock(lambda ad, i, t: rdata, lambda ad, i, d: None, ready=ready)
        clocks += 1
        if cpu.r.state == CM.S_HALT:
            break
        if limit and first_note is not None and now - first_note > limit:
            break
        if clocks > 300_000_000:
            print("stopped: 300M CPU clocks")
            break

    end = clocks + skipped
    print("CPU: %d clocks run, %.1f s of virtual time, %d register writes" % (clocks, end / SYS_HZ, len(writes)))
    if first_note is None:
        print("no notes played")
        return 1

    if g is not None:
        report_gpu(a, flips, writes, first_note, shots)
        for name, img in events.items():
            img.save(os.path.join(a.frames_out, name + ".png"))
            print("  %s frame -> %s" % (name, os.path.join(a.frames_out, name + ".png")))

    # render
    o = OM.Opl2()
    start = first_note - int(0.2 * SYS_HZ) if first_note > 0.2 * SYS_HZ else 0
    t0 = start + int(a.skip * SYS_HZ)
    wi = 0
    while wi < len(writes) and writes[wi][0] <= t0:
        o.reg_write(writes[wi][1], writes[wi][2])
        wi += 1
    n = int((end - t0) / OM.SAMPLE_CLKS)
    out = bytearray()
    peak = 0
    clipped = 0
    t = t0
    for i in range(n):
        while wi < len(writes) and writes[wi][0] <= t:
            o.reg_write(writes[wi][1], writes[wi][2])
            wi += 1
        v = o.sample()
        peak = max(peak, abs(v))
        clipped += abs(v) >= 32767
        out += (v & 0xFFFF).to_bytes(2, "little")
        t += OM.SAMPLE_CLKS
        if i % 200000 == 0 and i:
            print("  rendered %.0f s" % (i * OM.SAMPLE_CLKS / SYS_HZ), flush=True)
    os.makedirs(os.path.dirname(a.wav) or ".", exist_ok=True)
    with wave.open(a.wav, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(round(SYS_HZ / OM.SAMPLE_CLKS))
        w.writeframes(bytes(out))
    print("WAV: %.1f s, peak %d, %d clipped samples -> %s" % (n * OM.SAMPLE_CLKS / SYS_HZ, peak, clipped, a.wav))
    return 0


def snapshot(bank, pal):
    from PIL import Image
    img = Image.new("RGB", (320, 200))
    img.putdata([tuple(c * 255 // 63 for c in pal[p]) for p in bank])
    return img.resize((640, 400), Image.NEAREST)


def report_gpu(a, flips, writes, first_note, shots):
    """Frame rate, and how far the picture lags the drums (from the FM register log, not the program)."""
    from PIL import Image
    played = [f for f in flips if f[0] >= first_note]
    secs = (played[-1][0] - played[0][0]) / SYS_HZ if len(played) > 1 else 0
    print("GPU: %d frames shown, %.1f frames/s while the music played" % (len(flips), (len(played) - 1) / secs if secs else 0))
    for name, bit, hit in (("bass drum", 0x10, lambda k: flips[k][1] < flips[k - 1][1]),
                           ("snare", 0x08, lambda k: flips[k][2] == 1 and flips[k - 1][2] != 1)):
        lags, prev = [], 0
        for t, r, v in writes:
            if r != 0xBD:
                continue
            if v & bit and not prev & bit:
                for k in range(1, len(flips)):
                    if flips[k][0] >= t and hit(k):
                        lags.append((flips[k][0] - t) / FRAME_CLKS)
                        break
                else:
                    lags.append(None)
            prev = v
        got = [x for x in lags if x is not None]
        if got:
            print("  %-9s: %d hits, picture reacts %.2f frames later on average, %.2f at most, %d missed"
                  % (name, len(lags), sum(got) / len(got), max(got), len(lags) - len(got)))
    os.makedirs(a.frames_out, exist_ok=True)
    for t, img in shots:
        img.save(os.path.join(a.frames_out, "t%02d.png" % t))
    if shots:
        sheet = Image.new("RGB", (320 * len(shots), 200))
        for k, (t, img) in enumerate(shots):
            sheet.paste(img.resize((320, 200), Image.NEAREST), (320 * k, 0))
        sheet.save(os.path.join(a.frames_out, "sheet.png"))
        print("  frames at", ", ".join("%g s" % t for t, _ in shots), "->", a.frames_out)


def song_seconds():
    """Length of one loop of sw/dos/song.inc: the first number of every row after "song:", in timer ticks."""
    ticks, on = 0, False
    for line in open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "sw", "dos", "song.inc")):
        if line.startswith("song:"):
            on = True
        elif on and "db" in line:
            t = int(line.split("db")[1].split(",")[0])
            if t == 0:
                break
            ticks += t
    return ticks / 18.2065


if __name__ == "__main__":
    sys.exit(main())
