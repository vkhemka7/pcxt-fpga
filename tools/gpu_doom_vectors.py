#!/usr/bin/env python3
"""Test vectors and checks for the GPU's Doom engine (stage 5: commands 30h-34h, 3Fh; rtl/gpu/gpu_doom.sv).

  python3 tools/gpu_doom_vectors.py        -> tb/vectors/gpu_doom.vec (read by tb/tb_gpu_doom.sv)

1. Independent check: the model's column and span commands against Python copies of Doom8088's own C
   inner loops (i_vvga13.c: R_DrawColumn2 with COLBITS 9, R_DrawSpanPixel), one pixel per step as in the
   240-wide view, on random sources, colormaps and steps.
2. Vectors: PC memory starts as pm(i) in both the model and the testbench; random colormap loads, columns,
   spans and fills into a frame buffer, blits into the back bank, flips, and a textured triangle between them
   (the colormap shares texture memory with the textures). Checks: memory region hashes and bank checksums.
3. Planted bugs in the model must change the vectors.

Vector lines (as tb/vectors/gpu.vec, plus 7): 1 port value | 5 (wait for room) | 2 (wait until idle) |
3 front sumA sumB tris | 6 port value | 7 start length hash (hash = sum of mem[start+i] * (i+1), 32 bits) | 9
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gpu_model as GM                              # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FB = 0x30000                                        # frame buffer region used by the vectors


def pm(i):
    """Initial PC memory byte (tb_gpu_doom.sv computes the same)."""
    return ((i * 151) ^ (i >> 7) ^ (i >> 13)) & 0xFF


def mem_hash(mem, start, n):
    return sum(mem[(start + i) & 0xFFFFF] * (i + 1) for i in range(n)) & 0xFFFFFFFF


# ---------------------------------------------------------------- Doom8088's loops, copied from its C
def doom_column(mem, cmap, dest, src, frac, fracstep, count, stride):
    # R_DrawColumnSprite: *dest = colormap[source[frac>>COLBITS]]; dest += SCREENWIDTH; frac += fracstep (uint16_t)
    for _ in range(count):
        mem[dest] = cmap[mem[src + (frac >> 9)]]
        dest += stride
        frac = (frac + fracstep) & 0xFFFF


def doom_span(mem, cmap, dest, src, position, step, count):
    # R_DrawSpanPixel: colormap[source[((position >> 4) & 0x0fc0) | (position >> 26)]], one pixel per step
    for _ in range(count):
        mem[dest] = cmap[mem[src + (((position >> 4) & 0x0FC0) | (position >> 26))]]
        dest += 1
        position = (position + step) & 0xFFFFFFFF


def independent_check(rng):
    bad = 0
    for trial in range(300):
        g = GM.Gpu()
        for i in range(0x40000):
            g.mem[i] = pm(i)
        ref = bytearray(g.mem)
        cmsrc = rng.randrange(0x1000, 0x20000)
        g.push(0x0034); g.push(cmsrc & 0xFFFF); g.push(cmsrc >> 16); g.push(34 * 256)
        g.run()
        cm = rng.randrange(34)
        cmap = ref[cmsrc + cm * 256:cmsrc + cm * 256 + 256]
        dest = 0x30000 + rng.randrange(0, 240)
        src = rng.randrange(0x1000, 0x2F000)
        n = rng.randint(1, 160)
        if trial % 2 == 0:
            frac, step = rng.randrange(65536), rng.randrange(65536)
            for w in (0x0030, dest & 0xFFFF, (cm << 8) | (dest >> 16), n, src & 0xFFFF, src >> 16, frac, step):
                g.push(w)
            doom_column(ref, cmap, dest, src, frac, step, n, 240)
        else:
            pos, step = rng.randrange(1 << 32), rng.randrange(1 << 32)
            for w in (0x0031, dest & 0xFFFF, (cm << 8) | (dest >> 16), n, src & 0xFFFF, src >> 16,
                      pos & 0xFFFF, pos >> 16, step & 0xFFFF, step >> 16):
                g.push(w)
            doom_span(ref, cmap, dest, src, pos, step, n)
        g.run()
        if g.mem[:0x40000] != ref[:0x40000]:
            bad += 1
    print("independent check: 300 columns and spans against Doom8088's loops, %d differ" % bad)
    return bad == 0


# ---------------------------------------------------------------- vectors
def vectors(rng, bug=None):
    g = GM.Gpu()
    for i in range(1 << 20):
        g.mem[i] = pm(i)
    if bug:
        orig = g.doom

        def buggy(op, a):
            if bug == "span_v_off" and op == 0x31:          # v off by one texel row
                a = list(a)
                a[5] = (a[5] + 0x0400) & 0xFFFF
            if bug == "column_no_wrap" and op == 0x30:
                a = list(a)
                a[5] &= 0x7FFF
            if bug == "blit_stride" and op == 0x33:
                a = list(a)
                a[4] += 1
            orig(op, a)
        g.doom = buggy
    lines = []

    def out_word(w):
        lines.append("1 0 %d" % (w & 0xFF))
        lines.append("1 1 %d" % ((w >> 8) & 0xFF))
        g.push(w)

    def command(words):
        lines.append("5")
        for w in words:
            out_word(w & 0xFFFF)

    def check_mem(start, n):
        g.run()
        lines.append("2")
        lines.append("7 %d %d %d" % (start, n, mem_hash(g.mem, start, n)))

    def check_banks():
        g.run()
        lines.append("2")
        lines.append("3 %d %08x %08x %d" % (g.front_b, GM.checksum(g.a), GM.checksum(g.b), g.tris))

    lines.append("1 4 1")
    stride = 240
    for rnd in range(6):
        cmsrc = rng.randrange(0x1000, 0x2E000)
        command([0x0034, cmsrc & 0xFFFF, cmsrc >> 16, rng.choice([34 * 256, 34 * 256, 4096, 32768])])
        if rnd % 3 == 2:
            stride = rng.choice([240, 320, 1, 64])
            command([0x003F, stride])
        for k in range(rng.randint(40, 120)):
            kind = rng.random()
            row, col = rng.randrange(0, 150), rng.randrange(0, 240)
            dest = FB + row * 240 + col
            cm = rng.randrange(34) if rng.random() < 0.95 else rng.randrange(64)
            src = rng.randrange(0x400, 0xF0000)
            if kind < 0.45:
                n = rng.randint(0, 128)
                command([0x0030, dest & 0xFFFF, (cm << 8) | (dest >> 16), n, src & 0xFFFF, src >> 16,
                         rng.randrange(65536), rng.choice([rng.randrange(65536), rng.randrange(256, 4096)])])
            elif kind < 0.85:
                n = rng.randint(0, 240 - col)
                pos, st = rng.randrange(1 << 32), rng.randrange(1 << 32)
                command([0x0031, dest & 0xFFFF, (cm << 8) | (dest >> 16), n, src & 0xFFFF, src >> 16,
                         pos & 0xFFFF, pos >> 16, st & 0xFFFF, st >> 16])
            else:
                command([0x0032, dest & 0xFFFF, (rng.randrange(256) << 8) | (dest >> 16), rng.randint(0, 100)])
        check_mem(FB, 240 * 160)
        command([0x0001, rng.randrange(256)])
        w, h = rng.choice([(240, 160), (320, 200), (17, 9), (1, 1)])
        doff = rng.choice([0, 20 * 320 + 40, rng.randrange(0, 64000 - (h - 1) * 320 - w + 1)])
        command([0x0033, FB & 0xFFFF, FB >> 16, w, h, rng.choice([240, w]), doff])
        if rnd % 2:                                       # a textured triangle reads texture memory after a colormap load
            v = GM.random_tri(rng)
            command([0x0005] + [c & 0xFFFF for xy in v for c in xy] + [0x1020, 0x4060, 0x7F80, 0x8080, 0x80])
        command([0x0003])
        check_banks()
    command([0x0033, 0, 0, 0, 5, 240, 0])                 # zero width: nothing
    command([0x0030, 0, 0, 0, 0, 0, 0, 0])                # zero count: nothing
    check_mem(0, 1 << 16)
    check_banks()
    lines.append("9")
    return lines


def main():
    ok = independent_check(random.Random(11))
    lines = vectors(random.Random(385))
    path = os.path.join(ROOT, "tb", "vectors", "gpu_doom.vec")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s: %d operations, %d memory checks, %d bank checks"
          % (os.path.relpath(path, ROOT), len(lines), sum(l.startswith("7 ") for l in lines),
             sum(l.startswith("3 ") for l in lines)))
    for bug in ("span_v_off", "column_no_wrap", "blit_stride"):
        bl = vectors(random.Random(385), bug)
        diff = sum(1 for a, b in zip(lines, bl) if a != b and (a[0] in "37"))
        print("planted bug %-15s: %d checks differ%s" % (bug, diff, "" if diff else "  <-- NOT CAUGHT"))
        ok = ok and diff > 0
    print("ALL CHECKS PASS" if ok else "SOME CHECKS FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
