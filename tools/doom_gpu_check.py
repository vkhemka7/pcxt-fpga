#!/usr/bin/env python3
"""Check our Doom build's GPU commands against the GPU model, frame by frame, without the board.

  python3 tools/doom_gpu_check.py DIR            (DIR holds GPUMEM.BIN, GPUCMD.BIN, GPUINFO.TXT from -gpulog n)

The driver (sw/doom/i_vpcxt.c) records every command word of one frame's 3D view while its C engine draws the
same frame, then saves PC memory. Here the view area of the frame buffer is cleared, the words are replayed
on tools/gpu_model.py (the reference for rtl/gpu/gpu_doom.sv), and the result is compared pixel by pixel with
what the C engine drew. A match means the commands (addresses, colormap numbers, steps) are right and the
GPU would draw the same picture.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gpu_model as GM                              # noqa: E402


def main():
    d = sys.argv[1]
    info = dict(l.split() for l in open(os.path.join(d, "GPUINFO.TXT")) if l.strip())
    screen, width, vh = int(info["screen"]), int(info["width"]), int(info["viewheight"])
    mem = open(os.path.join(d, "GPUMEM.BIN"), "rb").read()
    words = open(os.path.join(d, "GPUCMD.BIN"), "rb").read()
    words = [words[i] | (words[i + 1] << 8) for i in range(0, len(words), 2)]
    g = GM.Gpu()
    g.mem[:len(mem)] = mem
    view = range(screen, screen + width * vh)
    for a in view:
        g.mem[a] = 0                                # the GPU must draw every pixel of the view itself
    counts = {}
    i = 0
    while i < len(words):
        op = words[i] & 0xFF
        counts[op] = counts.get(op, 0) + 1
        n = {0x30: 7, 0x31: 9, 0x32: 3, 0x34: 3, 0x3F: 1, 0x7E: 3}[op]
        i += 1 + n
    # commands whose source bytes changed between issue and the snapshot (purged and reused cache memory):
    # their pixels are not compared (the GPU path waits for the GPU before memory is purged; the snapshot can't)
    sums = open(os.path.join(d, "GPUSRC.BIN"), "rb").read()
    sums = [sums[i] | (sums[i + 1] << 8) for i in range(0, len(sums), 2)]
    stale_px = set()
    cpu_px = set()
    i, k, stale = 0, 0, 0
    while i < len(words):
        op = words[i] & 0xFF
        n = {0x30: 7, 0x31: 9, 0x32: 3, 0x34: 3, 0x3F: 1, 0x7E: 3}[op]
        a = words[i + 1:i + 1 + n]
        if op == 0x7E:                              # a fuzz column the CPU draws (not a GPU command)
            cpu_px |= {(a[0] | (a[1] << 16)) + j * width for j in range(a[2])}
        if op in (0x30, 0x31):
            src = a[3] | ((a[4] & 0xF) << 16)
            ln = 128 if op == 0x30 else 4096
            if (sum(b * (j + 1) for j, b in enumerate(mem[src:src + ln])) & 0xFFFF) != sums[k]:
                stale += 1
                dst, cnt = a[0] | ((a[1] & 0xF) << 16), a[2]
                step = width if op == 0x30 else 1
                stale_px |= {dst + j * step for j in range(cnt)}
        k += 1
        i += 1 + n
    gw, i = [], 0
    while i < len(words):                           # the GPU gets everything except the CPU's fuzz markers
        op = words[i] & 0xFF
        n = {0x30: 7, 0x31: 9, 0x32: 3, 0x34: 3, 0x3F: 1, 0x7E: 3}[op]
        if op != 0x7E:
            gw += words[i:i + 1 + n]
        i += 1 + n
    for w in gw:
        g.push(w)
    g.run()
    bad = [a for a in view if g.mem[a] != mem[a] and a not in stale_px and a not in cpu_px]
    print("pixels drawn by the CPU (fuzz effect, not compared): %d" % len(cpu_px & set(view)))
    print("commands with changed source data (not compared): %d, covering %d pixels" % (stale, len(stale_px & set(view))))
    if info.get("full") == "1":
        print("WARNING: the log filled up; later commands are missing")
    print("frame %s: %d words (%d columns, %d spans, %d fills); view %dx%d at %05x"
          % (info["frame"], len(words), counts.get(0x30, 0), counts.get(0x31, 0), counts.get(0x32, 0), width, vh, screen))
    print("GPU model vs C engine: %d of %d view pixels differ" % (len(bad), len(view)))
    if bad:
        ys = sorted({(a - screen) // width for a in bad})
        print("  first differing pixels:", [((a - screen) % width, (a - screen) // width, g.mem[a], mem[a]) for a in bad[:8]])
        print("  rows involved:", ys[:20], "..." if len(ys) > 20 else "")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
