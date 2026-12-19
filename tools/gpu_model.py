#!/usr/bin/env python3
"""Python copy of the polygon GPU (rtl/gpu/gpu_raster.sv and rtl/gpu/gpu.sv), its checks, and its test vectors.

  python3 tools/gpu_model.py            check the rasteriser against a brute-force reference, write
                                        tb/vectors/gpu_raster.vec and tb/vectors/gpu.vec, print clock counts

Gpu follows gpu.sv's commands (FIFO words -> clear / triangle / flip into banks A and B); it is not
clock-accurate, only the results are compared.

gpu.vec (read by tb/tb_gpu.sv), one operation per line:
  1 port value                           CPU I/O write of one byte to 2C0h + port
  5                                      wait until status bit 5 (FIFO at least half empty) is set
  2                                      wait until status bit 0 (busy) is clear
  3 front_b sumA sumB tris               check: front bank, checksums of banks A and B (hex), triangle counter
  6 port value                           CPU I/O read of 2C0h + port must give value
  9                                      end

Raster steps exactly like the RTL: same setup, same clamped bounding box walk, same edge-value
updates (additions only), same clock count. Reference tests every screen pixel directly with the
edge functions. They must agree on every triangle.

Vector file (whitespace-separated, read by tb/tb_gpu_raster.sv):
  0 colour                               clear
  1 x0 y0 x1 y1 x2 y2 colour cull        triangle (coordinates signed decimal)
  3 x0 y0 x1 y1 x2 y2 base cull dither s0 s1 s2    Gouraud triangle (shades 4.4, 0..255)
  4 x0 y0 x1 y1 x2 y2 cull dither shaded transp u0 v0 u1 v1 u2 v2 s0 s1 s2
                                         textured triangle; texture memory holds tex_pattern(i)
  2 checksum                             framebuffer checksum, hex: sum of fb[i] * (i + 1), 32 bits
  9                                      end
"""
import math
import os
import random
import sys

W, H = 320, 200
SETUP_CLKS = 4                     # S_AREA, S_ORIENT, S_BOX, S_EDGE
GOURAUD_CLKS = 50                  # S_NUM, 48 x S_DIV, S_LOAD
FRAC = 12                          # extra fraction bits of the stepped shade
BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]   # [(y & 3) * 4 + (x & 3)]
TEX_BYTES = 32768                  # texture memory: 256 x 128 texels, texel (u, v) at (v & 127) * 256 + u


def tex_pattern(i):
    """Texture memory contents tb_gpu_raster.sv starts with (the same formula is in the testbench)."""
    t = ((i * 37) ^ (i >> 7)) & 0xFF
    return 0 if (t & 7) == 0 else t


def clamp8(g):
    """A stepped attribute (times 4096) as 0..255, as gpu_raster clamps the shade, u and v."""
    return 0 if g < 0 else 255 if g >= (256 << FRAC) else g >> FRAC


def tex_colour(t, sh, x, y, shaded, dith):
    """gpu_raster's textured pixel: the texel, or with shading its low nibble scaled by shade / 128 (128 = as stored)."""
    if not shaded:
        return t
    m = (t & 15) * sh + ((BAYER[(y & 3) * 4 + (x & 3)] << 3) if dith else 0)
    return (t & 0xF0) | min(15, m >> 7)


def tdiv(n, d):
    """Division truncated toward zero, as gpu_raster's dividers do (magnitude, then the sign)."""
    q = abs(n) // d
    return -q if n < 0 else q


def shade_colour(base, g, x, y, dith):
    """gpu_raster's pixel colour for a Gouraud triangle: clamp the 4.4 shade, dither, take the level."""
    sh = 0 if g < 0 else 255 if g >= (256 << FRAC) else g >> FRAC
    shd = sh + (BAYER[(y & 3) * 4 + (x & 3)] if dith else 0)
    lvl = 15 if shd >= 256 else shd >> 4
    return (base + lvl) & 0xFF, sh
CMIN, CMAX = -2048, 2047           # signed 12-bit coordinates


def edge(ax, ay, bx, by, px, py):
    return (bx - ax) * (py - ay) - (by - ay) * (px - ax)


class Raster:
    """Mirror of gpu_raster.sv. Methods write into fb (bytearray of 64000) and return clocks used."""

    def clear(self, fb, colour):
        for i in range(W * H):
            fb[i] = colour
        return W * H + 1                                     # + the output stage draining

    def tri(self, fb, v, colour, cull, gour=0, dith=0, shades=(0, 0, 0), probe=None,
            tex=0, transp=0, uvs=((0, 0), (0, 0), (0, 0)), tmem=None):
        """Flat, Gouraud (gour = 1) or textured (tex = 1; with gour = 1 the texel is shaded) triangle.
        probe: list that gets (x, y, shade, u, v) per drawn or transparent pixel, the stepped values as floats."""
        (ax, ay), (bx, by), (cx, cy) = v
        sa, sb, sc = shades
        (ua, va), (ub, vb), (uc, vc) = uvs
        clocks = 2                                           # S_AREA, S_ORIENT
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if area == 0:
            return clocks
        if area < 0:
            if cull:
                return clocks
            bx, by, cx, cy = cx, cy, bx, by                  # swap v1 and v2, with their shades and u, v
            sb, sc = sc, sb
            ub, vb, uc, vc = uc, vc, ub, vb
        den = abs(area)
        clocks += 1                                          # S_BOX
        minx = max(min(ax, bx, cx), 0)
        maxx = min(max(ax, bx, cx), W - 1)
        miny = max(min(ay, by, cy), 0)
        maxy = min(max(ay, by, cy), H - 1)
        if minx > maxx or miny > maxy:
            return clocks
        clocks += 1                                          # S_EDGE
        e = [(bx, by, cx, cy), (cx, cy, ax, ay), (ax, ay, bx, by)]   # edge i: a -> b, opposite vertex i
        dx = [q[2] - q[0] for q in e]
        dy = [q[3] - q[1] for q in e]
        wrow = [dx[i] * (miny - e[i][1]) - dy[i] * (minx - e[i][0]) for i in range(3)]
        w = list(wrow)

        def setup(a0, a1, a2):                               # one pass of the three dividers: start value, x step, y step
            ns = (a0 * w[0] + a1 * w[1] + a2 * w[2]) << FRAC
            nx = -((a0 * dy[0] + a1 * dy[1] + a2 * dy[2]) << FRAC)
            ny = (a0 * dx[0] + a1 * dx[1] + a2 * dx[2]) << FRAC
            for n in (ns, nx, ny):
                assert abs(n) < (1 << 47), "numerator too wide for the 48-bit dividers"
            return [tdiv(ns, den), tdiv(nx, den), tdiv(ny, den)]

        # attributes: 0 shade, 1 u, 2 v; each [value here, x step, y step], plus the row start value
        at = [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
        if gour:
            at[0] = setup(sa, sb, sc)
            clocks += GOURAUD_CLKS
        if tex:
            at[1] = setup(ua, ub, uc)
            at[2] = setup(va, vb, vc)
            clocks += 2 * GOURAUD_CLKS
        rowv = [a[0] for a in at]
        x, y = minx, miny
        row_addr = miny * W + minx
        addr = row_addr
        while True:                                          # S_RUN: one clock per box pixel
            clocks += 1
            if w[0] >= 0 and w[1] >= 0 and w[2] >= 0:
                g, gu, gv = at[0][0], at[1][0], at[2][0]
                if probe is not None:
                    probe.append((x, y, g / (1 << FRAC), gu / (1 << FRAC), gv / (1 << FRAC)))
                if tex:
                    t = tmem[(clamp8(gv) & 127) * 256 + clamp8(gu)]
                    if not (transp and t == 0):
                        fb[addr] = tex_colour(t, clamp8(g), x, y, gour, dith)
                elif gour:
                    fb[addr], _ = shade_colour(colour, g, x, y, dith)
                else:
                    fb[addr] = colour
            if x == maxx:
                if y == maxy:
                    return clocks + 1                        # + the output stage draining
                y += 1
                x = minx
                wrow = [wrow[i] + dx[i] for i in range(3)]
                w = list(wrow)
                for k in range(3):
                    rowv[k] += at[k][2]
                    at[k][0] = rowv[k]
                row_addr += W
                addr = row_addr
            else:
                x += 1
                w = [w[i] - dy[i] for i in range(3)]
                for k in range(3):
                    at[k][0] += at[k][1]
                addr += 1


def reference_tri(fb, v, colour, cull):
    (ax, ay), (bx, by), (cx, cy) = v
    area = edge(ax, ay, bx, by, cx, cy)
    if area == 0 or (area < 0 and cull):
        return
    if area < 0:
        bx, by, cx, cy = cx, cy, bx, by
    for py in range(H):
        for px in range(W):
            if (edge(bx, by, cx, cy, px, py) >= 0 and edge(cx, cy, ax, ay, px, py) >= 0
                    and edge(ax, ay, bx, by, px, py) >= 0):
                fb[py * W + px] = colour


def wrap(v, bits):
    """v as a signed number of the given width (what a narrower register keeps)."""
    m = 1 << bits
    v &= m - 1
    return v - m if v >= (m >> 1) else v


def sat12(v):
    return max(-2048, min(2047, v))


NEAR = 8                           # gpu_mesh: vertices with camera z below this are invalid


class Gpu:
    """Command semantics of gpu.sv (and gpu_mesh.sv): words pushed through ports 0/1, executed in order."""

    def __init__(self):
        self.a, self.b = bytearray(W * H), bytearray(W * H)
        self.front_b, self.tris, self.on = 0, 0, 0
        self.r = Raster()
        self.words = []
        self.mmem = [0] * 4096                       # mesh memory
        self.tmem = bytearray(TEX_BYTES)             # texture memory (stage 4)
        self.m = [16384, 0, 0, 0, 0, 16384, 0, 0, 0, 0, 16384, 256]   # rows m.. t, reset values
        self.foc, self.cx, self.cy, self.zshift = 256, 160, 100, 2
        self.lx, self.ly, self.lz, self.amb = 0, 0, 16384, 32
        self.vbuf = [None] * 256                     # transformed vertices: (sx, sy, shade, z) or None (invalid)
        self.clocks = 0                              # rough GPU clocks (no overlap of fetch and drawing counted)
        self.mem = bytearray(1 << 20)                # PC memory, for the Doom engine commands 30h-34h (stage 5)
        self.stride = 240                            # destination stride of column commands (command 3Fh)

    def draw_mesh(self, vbase, nverts, tbase, ntris, flags):
        cull, dith, lit, srt = flags & 1, (flags >> 1) & 1, (flags >> 2) & 1, (flags >> 3) & 1
        tex, transp = (flags >> 4) & 1, (flags >> 5) & 1
        tw = 5 if tex else 2                             # words per triangle
        M = [wrap(x, 16) for x in self.m]
        rows = [M[0:4], M[4:8], M[8:12]]
        foc, cx, cy = wrap(self.foc, 16), wrap(self.cx, 16), wrap(self.cy, 16)
        L = [wrap(self.lx, 16), wrap(self.ly, 16), wrap(self.lz, 16)]
        addr = vbase
        for vi in range(nverts):
            k = 6 if lit else 3
            self.clocks += 2 * k + (21 if lit else 9) + 1 + 40 + 1   # read, multiply-adds, project, divide, write
            vw = [wrap(self.mmem[(addr + j) & 0xFFF], 16) for j in range(k)]
            addr += k
            p = [wrap(((r[0] * vw[0] + r[1] * vw[1] + r[2] * vw[2]) >> 14) + r[3], 24) for r in rows]
            shade = 0
            if lit:
                n = [wrap((r[0] * vw[3] + r[1] * vw[4] + r[2] * vw[5]) >> 14, 18) for r in rows]
                d = -(n[0] * L[0] + n[1] * L[1] + n[2] * L[2])
                shade = min(255, (self.amb & 0xFF) + ((d >> 20) if d > 0 else 0))
            if p[2] < NEAR:
                self.vbuf[vi & 0xFF] = None
            else:
                sx = sat12(cx + tdiv(p[0] * foc, p[2]))
                sy = sat12(cy - tdiv(p[1] * foc, p[2]))
                self.vbuf[vi & 0xFF] = (sx, sy, shade, min(p[2], 65535))
        order = list(range(ntris))
        if srt and ntris:                                # ordering table: far keys first, mesh order within a key
            self.clocks += 256 + 512 + ntris * (9 + 2) + ntris * 3
            keys = {}
            for ti in range(ntris):
                a = tbase + tw * ti
                w0, w1 = self.mmem[a & 0xFFF], self.mmem[(a + 1) & 0xFFF]
                e = [self.vbuf[w0 & 0xFF], self.vbuf[w0 >> 8], self.vbuf[w1 & 0xFF]]
                if None not in e:
                    keys[ti] = min(255, (e[0][3] + e[1][3] + e[2][3]) >> (self.zshift & 15))
            order = sorted(keys, key=lambda t: -keys[t])
        for ti in order:
            a = tbase + tw * ti
            w0, w1 = self.mmem[a & 0xFFF], self.mmem[(a + 1) & 0xFFF]
            e = [self.vbuf[w0 & 0xFF], self.vbuf[w0 >> 8], self.vbuf[w1 & 0xFF]]
            self.clocks += 2 * tw + 5                                # the words, three vertex reads, go
            if None in e:
                continue
            uvs = ((0, 0), (0, 0), (0, 0))
            if tex:
                uw = [self.mmem[(a + 2 + j) & 0xFFF] for j in range(3)]
                uvs = tuple((q & 0xFF, q >> 8) for q in uw)
            self.clocks += self.r.tri(self.back(), [(q[0], q[1]) for q in e], w1 >> 8, cull, lit, dith,
                                      tuple(q[2] for q in e), None, tex, transp, uvs, self.tmem)
            self.tris = (self.tris + 1) & 0xFFFF

    def back(self):
        return self.a if self.front_b else self.b

    def doom(self, op, a):
        """Stage 5, the Doom engine (gpu_doom.sv): columns, spans and fills in PC memory, a blit of PC memory
        into the back bank, and the colormap load. Addresses are 20-bit physical; the colormap is texture
        memory byte (cm * 256 + texel), loaded by 34h."""
        mem, tm = self.mem, self.tmem
        addr = lambda lo, hi: lo | ((hi & 0xF) << 16)
        if op in (0x30, 0x31, 0x32):
            d, cm, n = addr(a[0], a[1]), (a[1] >> 8) & 0x3F, a[2]
            if op == 0x32:                                 # fill a column with colour a[1] >> 8
                for _ in range(n):
                    mem[d] = a[1] >> 8
                    d = (d + self.stride) & 0xFFFFF
                self.clocks += 3 * n + 2
                return
            src = addr(a[3], a[4])
            if op == 0x30:                                 # column: texel = src[(frac >> 9) & 127]
                frac, step = a[5], a[6]
                for _ in range(n):
                    t = mem[(src + ((frac >> 9) & 127)) & 0xFFFFF]
                    mem[d] = tm[(cm * 256 + t) & (TEX_BYTES - 1)]
                    d = (d + self.stride) & 0xFFFFF
                    frac = (frac + step) & 0xFFFF
            else:                                          # span: texel = src[(v6 << 6) | u6] of a 64x64 flat
                pos, step = a[5] | (a[6] << 16), a[7] | (a[8] << 16)
                for _ in range(n):
                    t = mem[(src + (((pos >> 4) & 0xFC0) | (pos >> 26))) & 0xFFFFF]
                    mem[d] = tm[(cm * 256 + t) & (TEX_BYTES - 1)]
                    d = (d + 1) & 0xFFFFF
                    pos = (pos + step) & 0xFFFFFFFF
            self.clocks += 8 * n + 2
        elif op == 0x33:                                   # blit width x height from PC memory to the back bank
            src, w, h, ss, doff = addr(a[0], a[1]), a[2], a[3], a[4], a[5]
            bank = self.back()
            for y in range(h):
                for x in range(w):
                    o = (doff + y * 320 + x) & 0xFFFF
                    if o < len(bank):
                        bank[o] = mem[(src + y * ss + x) & 0xFFFFF]
            self.clocks += 5 * w * h + 2
        else:                                              # 34h: colormap (any bytes) into texture memory from 0
            src = addr(a[0], a[1])
            for k in range(min(a[2], TEX_BYTES)):
                tm[k] = mem[(src + k) & 0xFFFFF]
            self.clocks += 5 * a[2] + 2

    def push(self, w):
        self.words.append(w & 0xFFFF)

    def run(self):
        """Execute every complete command in the queue (what gpu.sv does before it is idle)."""
        q, i = self.words, 0
        while i < len(q):
            op, flags = q[i] & 0xFF, q[i] >> 8
            n = {1: 1, 2: 7, 4: 8, 5: 11, 0x10: 2, 0x11: 12, 0x12: 4, 0x13: 4, 0x14: 4, 0x20: 2,
                 0x30: 7, 0x31: 9, 0x32: 3, 0x33: 6, 0x34: 3, 0x3F: 1}.get(op, 0)
            if op in (0x10, 0x20) and i + 3 <= len(q):
                n = 2 + q[i + 2]                         # upload: the data words follow the two arguments
            if i + 1 + n > len(q):
                break                                    # incomplete: waits for more words
            args = q[i + 1:i + 1 + n]
            if op == 1:
                self.clocks += self.r.clear(self.back(), args[0] & 0xFF)
            elif op == 2:
                sx = lambda v: ((v & 0xFFF) ^ 0x800) - 0x800    # the low 12 bits, signed
                v = [(sx(args[0]), sx(args[1])), (sx(args[2]), sx(args[3])), (sx(args[4]), sx(args[5]))]
                self.clocks += self.r.tri(self.back(), v, args[6] & 0xFF, flags & 1)
                self.tris = (self.tris + 1) & 0xFFFF
            elif op == 4:                                # Gouraud: (s1<<8|s0), (base<<8|s2)
                sx = lambda v: ((v & 0xFFF) ^ 0x800) - 0x800
                v = [(sx(args[0]), sx(args[1])), (sx(args[2]), sx(args[3])), (sx(args[4]), sx(args[5]))]
                self.clocks += self.r.tri(self.back(), v, args[7] >> 8, flags & 1, 1, (flags >> 1) & 1,
                           (args[6] & 0xFF, args[6] >> 8, args[7] & 0xFF))
                self.tris = (self.tris + 1) & 0xFFFF
            elif op == 5:                                # textured: uv words (v<<8|u), then (s1<<8|s0), (x<<8|s2)
                sx = lambda v: ((v & 0xFFF) ^ 0x800) - 0x800
                v = [(sx(args[0]), sx(args[1])), (sx(args[2]), sx(args[3])), (sx(args[4]), sx(args[5]))]
                uvs = tuple((args[6 + j] & 0xFF, args[6 + j] >> 8) for j in range(3))
                self.clocks += self.r.tri(self.back(), v, 0, flags & 1, (flags >> 2) & 1, (flags >> 1) & 1,
                                          (args[9] & 0xFF, args[9] >> 8, args[10] & 0xFF), None,
                                          1, (flags >> 3) & 1, uvs, self.tmem)
                self.tris = (self.tris + 1) & 0xFFFF
            elif op == 3:
                self.front_b ^= 1
            elif op == 0x20:                             # texture upload: two texels per word, low byte first
                for j, w in enumerate(args[2:]):
                    a = ((args[0] + j) & 0x3FFF) * 2
                    self.tmem[a], self.tmem[a + 1] = w & 0xFF, w >> 8
            elif op == 0x10:
                for j, w in enumerate(args[2:]):
                    self.mmem[(args[0] + j) & 0xFFF] = w
            elif op == 0x11:
                self.m = list(args)
            elif op == 0x12:
                self.foc, self.cx, self.cy, self.zshift = args[0], args[1], args[2], args[3] & 15
            elif op == 0x13:
                self.lx, self.ly, self.lz, self.amb = args[0], args[1], args[2], args[3] & 0xFF
            elif op == 0x14:
                self.draw_mesh(args[0] & 0xFFF, args[1] & 0x1FF, args[2] & 0xFFF, args[3] & 0x3FF, flags)
            elif 0x30 <= op <= 0x34:
                self.doom(op, args)
            elif op == 0x3F:
                self.stride = args[0]
            i += 1 + n
        self.words = q[i:]


def rot_q14(ay, ax):
    """Rotation about Y then X as 9 Q14 words (rows), like the demos build it."""
    sy, cy, sx, cx = math.sin(ay), math.cos(ay), math.sin(ax), math.cos(ax)
    m = [[cy, 0, sy], [sy * sx, cx, -sx * cy], [-sy * cx, sx, cy * cx]]
    return [round(16384 * v) for row in m for v in row]


def random_mesh(rng, nv, nt, lit, spread=80, tex=0):
    words = []
    for _ in range(nv):
        x, y, z = (rng.randint(-spread, spread) for _ in range(3))
        words += [x & 0xFFFF, y & 0xFFFF, z & 0xFFFF]
        if lit:
            a, b = rng.uniform(0, 2 * math.pi), rng.uniform(-1, 1)
            n = (math.sqrt(1 - b * b) * math.cos(a), b, math.sqrt(1 - b * b) * math.sin(a))
            words += [round(16384 * c) & 0xFFFF for c in n]
    tris = []
    for _ in range(nt):
        i0, i1, i2 = (rng.randrange(nv) for _ in range(3))
        tris += [i0 | (i1 << 8), i2 | (rng.randrange(1, 15) * 16 << 8)]
        if tex:
            tris += [rng.randrange(65536) for _ in range(3)]       # (v << 8) | u per corner
    return words, tris


def transform_check(rng):
    """Independent check of draw_mesh's fixed-point vertex maths against floating point."""
    worst_xy = worst_s = 0.0
    for trial in range(200):
        g = Gpu()
        ay, ax = rng.uniform(0, 2 * math.pi), rng.uniform(0, 2 * math.pi)
        R = rot_q14(ay, ax)
        t = (rng.randint(-60, 60), rng.randint(-60, 60), rng.randint(150, 600))
        g.m = R[0:3] + [t[0]] + R[3:6] + [t[1]] + R[6:9] + [t[2]]
        g.foc, g.cx, g.cy = rng.randint(100, 400), 160, 100
        Lv = (rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))
        ln = math.sqrt(sum(c * c for c in Lv)) or 1
        g.lx, g.ly, g.lz = (round(16384 * c / ln) for c in Lv)
        g.amb = rng.randint(0, 64)
        words, _ = random_mesh(rng, 20, 0, 1)
        g.mmem[0:len(words)] = words
        g.draw_mesh(0, 20, 0, 0, 4)
        Rf = [[v / 16384 for v in R[0:3]], [v / 16384 for v in R[3:6]], [v / 16384 for v in R[6:9]]]
        for vi in range(20):
            v = [wrap(w, 16) for w in words[vi * 6:vi * 6 + 3]]
            nrm = [wrap(w, 16) / 16384 for w in words[vi * 6 + 3:vi * 6 + 6]]
            p = [sum(Rf[r][c] * v[c] for c in range(3)) + t[r] for r in range(3)]
            n = [sum(Rf[r][c] * nrm[c] for c in range(3)) for r in range(3)]
            sx = 160 + p[0] * g.foc / p[2]
            sy = 100 - p[1] * g.foc / p[2]
            d = -sum(n[c] * (g.lx, g.ly, g.lz)[c] / 16384 for c in range(3))
            shade = min(255, g.amb + max(0.0, d) * 256)
            got = g.vbuf[vi]
            if max(abs(sx), abs(sy)) < 2040:                   # beyond that the hardware saturates on purpose
                # camera-space positions are whole units (floor), and perspective magnifies that by foc / z
                allowed = 1 + 1.5 * g.foc / p[2]
                worst_xy = max(worst_xy, max(abs(got[0] - sx), abs(got[1] - sy)) / allowed)
            worst_s = max(worst_s, abs(got[2] - shade))
    return worst_xy, worst_s


def gpu_vectors(rng):
    g = Gpu()
    lines = []

    def out_word(w):                                     # OUT DX, AX: low byte to 2C0h, high byte to 2C1h
        lines.append("1 0 %d" % (w & 0xFF))
        lines.append("1 1 %d" % ((w >> 8) & 0xFF))
        g.push(w)

    def command(words):
        lines.append("5")
        for w in words:
            out_word(w)

    def check():
        g.run()
        lines.append("2")
        lines.append("3 %d %08x %08x %d" % (g.front_b, checksum(g.a), checksum(g.b), g.tris))
        lines.append("6 2 %d" % (0x24 | (g.front_b << 4)))  # idle: empty, half free, front bank, no overflow

    lines.append("6 4 0")                                # GPU picture off after reset
    lines.append("1 4 1")
    lines.append("6 4 1")
    for frame in range(8):
        command([0x0001, rng.randrange(256)])            # clear the back bank
        for t in range(rng.randint(3, 25)):
            v = random_tri(rng)
            cull = rng.randrange(2)
            if rng.random() < 0.5:
                command([0x0002 | (cull << 8)] + [c & 0xFFFF for xy in v for c in xy] + [rng.randrange(1, 256)])
            else:                                        # Gouraud, dithered or not
                s0, s1, s2, base = (rng.randrange(256) for _ in range(4))
                command([0x0004 | ((cull | (rng.randrange(2) << 1)) << 8)] + [c & 0xFFFF for xy in v for c in xy]
                        + [s0 | (s1 << 8), s2 | (base << 8)])
            if rng.random() < 0.1:
                command([rng.choice([0x0000, 0x00FF, 0x12E6])])      # unknown opcode: skipped (not 0x1234: 34h is a Doom command since stage 5)
        if frame % 3 == 2:
            check()                                      # look at the back bank before the flip too
        command([0x0003])                                # flip
        check()
    # ---- stage 3: meshes (upload, matrix, projection, light, draw)
    lit_words, lit_tris = random_mesh(rng, 40, 60, 1)
    flat_words, flat_tris = random_mesh(rng, 30, 40, 0)
    big_words, big_tris = random_mesh(rng, 256, 100, 0, 60)
    layout = [(0, lit_words), (300, lit_tris), (500, flat_words), (700, flat_tris), (1000, big_words), (2000, big_tris)]
    for base, data in layout:
        for k in range(0, len(data), 400):                     # at most 402 words per command
            chunk = data[k:k + 400]
            command([0x0010, base + k, len(chunk)] + chunk)
    for frame in range(6):
        command([0x0001, rng.randrange(256)])
        R = rot_q14(rng.uniform(0, 6.3), rng.uniform(0, 6.3))
        tz = rng.choice([40, 120, 250, 400])                   # 40: some vertices behind the near plane
        command([0x0011] + R[0:3] + [rng.randint(-40, 40) & 0xFFFF] + R[3:6] + [rng.randint(-40, 40) & 0xFFFF]
                + R[6:9] + [tz])
        command([0x0012, rng.randint(120, 400), rng.randint(120, 200), rng.randint(80, 120), rng.randint(0, 4)])
        Lv = (rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))
        ln = math.sqrt(sum(c * c for c in Lv)) or 1
        command([0x0013] + [round(16384 * c / ln) & 0xFFFF for c in Lv] + [rng.randint(0, 80)])
        command([0x0014 | ((4 | rng.randrange(4) | (8 * (frame % 2))) << 8), 0, 40, 300, 60])   # lit; cull/dither; sorted every other frame
        command([0x0014 | ((rng.randrange(2) | 8 * (frame >= 3)) << 8), 500, 30, 700, 40])   # flat; sorted from frame 3
        if frame == 2:
            command([0x0014, 0, 0, 0, 0])                                     # empty draw: nothing
            command([0x0014, 500, 0, 700, 40])                                # no vertices: reuses the buffer
        if frame == 4:
            command([0x0014, 1000, 256, 2000, 100])                           # 256 vertices
            command([0x0814, 1000, 0, 2000, 100])                             # the same, sorted, reusing the buffer
        if frame == 5:
            command([0x0814, 0, 0, 0, 0])                                     # empty sorted draw
        command([0x0003])
        check()
    # ---- stage 4: textures (upload, textured triangles, textured meshes)
    tex_words = []
    for _ in range(TEX_BYTES // 2):
        lo, hi = (0 if rng.random() < 0.12 else rng.randrange(1, 256) for _ in range(2))
        tex_words.append(lo | (hi << 8))
    for k in range(0, len(tex_words), 400):
        command([0x0020, k, len(tex_words[k:k + 400])] + tex_words[k:k + 400])
    tm_words, tm_tris = random_mesh(rng, 50, 70, 1, 80, 1)
    command([0x0010, 3000, len(tm_words)] + tm_words)
    command([0x0010, 3400, len(tm_tris)] + tm_tris)
    for frame in range(4):
        command([0x0001, rng.randrange(256)])
        for t in range(rng.randint(8, 20)):
            v = random_tri(rng)
            fl = rng.randrange(16)                               # cull, dither, shaded, texel 0 transparent
            command([0x0005 | (fl << 8)] + [c & 0xFFFF for xy in v for c in xy]
                    + [rng.randrange(65536) for _ in range(3)]
                    + [rng.randrange(65536), rng.randrange(65536)])
            if t == 3:                                           # re-upload while a big triangle may still be drawing:
                command([0x0005] + [0, 0, 319, 0, 0, 199] + [0x0000, 0x00FF, 0x7F00] + [0, 0])
                k = rng.randrange(0, 40) * 128                   # texels it uses (rows 0-39, u 0-119): the GPU must
                                                                 # finish it with the old texels first
                command([0x0020, k, 60] + [rng.randrange(65536) for _ in range(60)])
        R = rot_q14(rng.uniform(0, 6.3), rng.uniform(0, 6.3))
        command([0x0011] + R[0:3] + [0] + R[3:6] + [0] + R[6:9] + [rng.choice([150, 250])])
        mfl = 0x10 | rng.randrange(16) | (0x20 * (frame % 2))   # textured; random cull/dither/lit/sort; transparent
        command([0x0014 | (mfl << 8), 3000, 50, 3400, 70])
        command([0x0003])
        check()
    lines.append("1 4 0")
    lines.append("6 4 0")
    lines.append("9")
    return lines


def uv_exact(v, vals, px, py):
    return exact_shade(v, vals, px, py)


def tex_check(before, after, v, uvs, shades, shaded, dith, transp, probe, tmem):
    """Independent check of one textured triangle: interpolated u, v (and shade) within 0.2 of the exact
    barycentric values, and every pixel's colour is what the spec gives for a texel next to the exact u, v.
    Returns (worst interpolation error, number of bad pixels)."""
    worst, bad = 0.0, 0
    us, vs = [q[0] for q in uvs], [q[1] for q in uvs]
    for x, y, gs, gu, gv in probe:
        eu, ev, es = uv_exact(v, us, x, y), uv_exact(v, vs, x, y), uv_exact(v, shades, x, y)
        worst = max(worst, abs(gu - eu), abs(gv - ev), abs(gs - es) if shaded else 0)
        near = lambda e: {max(0, min(255, math.floor(e - 0.2))), max(0, min(255, math.floor(e + 0.2)))}
        allowed = set()
        for u in near(eu):
            for vv in near(ev):
                t = tmem[(vv & 127) * 256 + u]
                if transp and t == 0:
                    allowed.add(None)
                elif not shaded:
                    allowed.add(t)
                else:
                    for sh in near(es):                          # texel brightness times shade / 128, plus the dither
                        thr = BAYER[(y & 3) * 4 + (x & 3)] / 16 if dith else 0
                        allowed.add((t & 0xF0) + min(15, math.floor((t & 15) * sh / 128 + thr)))
        i = y * W + x
        if not (after[i] in allowed or (None in allowed and after[i] == before[i])):
            bad += 1
    return worst, bad


def exact_shade(v, shades, px, py):
    """Barycentric shade at pixel (px, py) from the original vertices, independent of the hardware's steps."""
    (ax, ay), (bx, by), (cx, cy) = v
    area = edge(ax, ay, bx, by, cx, cy)
    l0 = edge(bx, by, cx, cy, px, py) / area
    l1 = edge(cx, cy, ax, ay, px, py) / area
    l2 = edge(ax, ay, bx, by, px, py) / area
    return shades[0] * l0 + shades[1] * l1 + shades[2] * l2


def checksum(fb):
    return sum(b * (i + 1) for i, b in enumerate(fb)) & 0xFFFFFFFF


def clampc(c):
    return max(CMIN, min(CMAX, c))


def random_tri(rng):
    kind = rng.randrange(10)
    if kind == 0:                                            # small, on screen
        x, y = rng.randrange(W), rng.randrange(H)
        v = [(x + rng.randint(-15, 15), y + rng.randint(-15, 15)) for _ in range(3)]
    elif kind == 1:                                          # large, on screen
        v = [(rng.randrange(W), rng.randrange(H)) for _ in range(3)]
    elif kind == 2:                                          # partly off screen
        v = [(rng.randint(-400, 700), rng.randint(-300, 500)) for _ in range(3)]
    elif kind == 3:                                          # fully off one side
        side = rng.randrange(4)
        v = []
        for _ in range(3):
            x, y = rng.randint(-300, 600), rng.randint(-300, 500)
            if side == 0: x = rng.randint(-2048, -1)
            if side == 1: x = rng.randint(W, 2047)
            if side == 2: y = rng.randint(-2048, -1)
            if side == 3: y = rng.randint(H, 2047)
            v.append((x, y))
    elif kind == 4:                                          # huge, to the coordinate limits
        v = [(rng.choice([CMIN, CMAX, rng.randint(CMIN, CMAX)]), rng.choice([CMIN, CMAX, rng.randint(CMIN, CMAX)]))
             for _ in range(3)]
    elif kind == 5:                                          # degenerate: collinear or repeated vertices
        x0, y0 = rng.randrange(W), rng.randrange(H)
        dx, dy = rng.randint(-20, 20), rng.randint(-20, 20)
        v = [(x0, y0), (x0 + dx, y0 + dy), (x0 + 2 * dx, y0 + 2 * dy)] if rng.random() < 0.5 else \
            [(x0, y0), (x0, y0), (rng.randrange(W), rng.randrange(H))]
    elif kind == 6:                                          # thin sliver
        x0, y0 = rng.randrange(W), rng.randrange(H)
        x1, y1 = rng.randrange(W), rng.randrange(H)
        v = [(x0, y0), (x1, y1), (x1 + rng.choice([-1, 1]), y1 + rng.choice([-1, 0, 1]))]
    elif kind == 7:                                          # one pixel, or two
        x, y = rng.randrange(W), rng.randrange(H)
        v = [(x, y), (x + rng.randint(0, 1), y), (x, y + rng.randint(0, 1))]
    elif kind == 8:                                          # right triangle with screen-aligned edges
        x, y = rng.randrange(W), rng.randrange(H)
        a, b = rng.randint(-60, 60), rng.randint(-60, 60)
        v = [(x, y), (x + a, y), (x, y + b)]
    else:                                                    # touching the screen edges exactly
        v = [(rng.choice([0, W - 1, rng.randrange(W)]), rng.choice([0, H - 1, rng.randrange(H)])) for _ in range(3)]
    return [(clampc(x), clampc(y)) for x, y in v]


def main():
    rng = random.Random(385)
    model, ref = bytearray(W * H), bytearray(W * H)
    r = Raster()
    lines, tris, clocks, bad = [], 0, 0, 0
    fixed = [                                                # hand-picked cases first
        ([(10, 10), (100, 10), (10, 100)], 1, 0),
        ([(10, 10), (10, 100), (100, 10)], 2, 0),            # same triangle, other winding: drawn (cull off)
        ([(10, 10), (10, 100), (100, 10)], 3, 1),            # other winding with cull: skipped
        ([(0, 0), (319, 0), (0, 199)], 4, 0),
        ([(319, 199), (319, 0), (0, 199)], 5, 0),            # shares the diagonal with the one above
        ([(-2048, -2048), (2047, -2048), (-2048, 2047)], 6, 0),
        ([(2047, 2047), (-2048, 2047), (2047, -2048)], 7, 1),
        ([(50, 50), (50, 50), (50, 50)], 8, 0),              # a point: area 0
        ([(160, 100), (160, 100), (161, 100)], 9, 0),
        ([(400, 10), (500, 10), (450, 100)], 10, 0),         # off the right edge
    ]
    cmds = [("clear", 0)] + [("tri", f) for f in fixed]
    for i in range(400):
        if i % 97 == 96:
            cmds.append(("clear", rng.randrange(256)))
        cmds.append(("tri", (random_tri(rng), rng.randrange(1, 256), rng.randrange(2))))
    gfixed = [                                               # Gouraud, hand-picked
        ([(20, 20), (300, 30), (60, 190)], 16, 0, 0, (0, 128, 255)),
        ([(20, 20), (300, 30), (60, 190)], 32, 0, 1, (0, 128, 255)),   # the same, dithered
        ([(0, 0), (319, 0), (0, 199)], 48, 0, 1, (255, 255, 255)),     # constant shade
        ([(10, 10), (10, 100), (100, 10)], 64, 0, 0, (10, 200, 90)),   # other winding: shades follow the swap
        ([(-2048, -2048), (2047, -2048), (-2048, 2047)], 80, 0, 1, (0, 255, 0)),
        ([(160, 100), (161, 100), (300, 101)], 96, 0, 0, (255, 0, 255)),  # sliver: tiny area, steep shade
    ]
    cmds.append(("clear", 0))
    cmds += [("gtri", g) for g in gfixed]
    for i in range(200):
        if i % 67 == 66:
            cmds.append(("clear", rng.randrange(256)))
        cmds.append(("gtri", (random_tri(rng), rng.randrange(16, 240), rng.randrange(2), rng.randrange(2),
                              tuple(rng.randrange(256) for _ in range(3)))))
    tfixed = [                                               # textured, hand-picked: (v, cull, dith, shaded, transp, uvs, shades)
        ([(0, 0), (255, 0), (0, 127)], 0, 0, 0, 0, ((0, 0), (255, 0), (0, 127)), (0, 0, 0)),   # texels 1:1
        ([(255, 0), (255, 127), (0, 127)], 0, 0, 0, 0, ((255, 0), (255, 127), (0, 127)), (0, 0, 0)),
        ([(20, 20), (300, 30), (60, 190)], 0, 1, 1, 0, ((0, 0), (255, 40), (30, 255)), (0, 128, 255)),
        ([(10, 10), (10, 100), (100, 10)], 0, 0, 1, 1, ((5, 9), (200, 30), (90, 250)), (128, 128, 128)),  # swap
        ([(160, 100), (161, 100), (300, 101)], 0, 0, 0, 1, ((0, 0), (255, 255), (255, 0)), (0, 0, 0)),   # sliver
        ([(-2048, -2048), (2047, -2048), (-2048, 2047)], 0, 1, 1, 1, ((0, 0), (255, 0), (0, 255)), (255, 0, 64)),
    ]
    cmds.append(("clear", 0))
    cmds += [("ttri", t) for t in tfixed]
    for i in range(220):
        if i % 73 == 72:
            cmds.append(("clear", rng.randrange(256)))
        cmds.append(("ttri", (random_tri(rng), rng.randrange(2), rng.randrange(2), rng.randrange(2), rng.randrange(2),
                              tuple((rng.randrange(256), rng.randrange(256)) for _ in range(3)),
                              tuple(rng.randrange(256) for _ in range(3)))))
    tmem = bytearray(tex_pattern(i) for i in range(TEX_BYTES))
    gtris, ttris, worst, tworst, tbad = 0, 0, 0.0, 0.0, 0
    for kind, arg in cmds:
        if kind == "clear":
            clocks += r.clear(model, arg)
            for j in range(W * H):
                ref[j] = arg
            lines.append("0 %d" % arg)
        elif kind == "tri":
            v, colour, cull = arg
            clocks += r.tri(model, v, colour, cull)
            reference_tri(ref, v, colour, cull)
            tris += 1
            if model != ref:
                bad += 1
                print("MISMATCH", v, colour, cull)
                ref[:] = model
            lines.append("1 %d %d %d %d %d %d %d %d" % (v[0][0], v[0][1], v[1][0], v[1][1], v[2][0], v[2][1], colour, cull))
        elif kind == "gtri":                                 # coverage must match; shade within 0.2 of exact
            v, base, cull, dith, sh = arg
            probe = []
            clocks += r.tri(model, v, base, cull, 1, dith, sh, probe)
            cov = bytearray(W * H)
            reference_tri(cov, v, 1, cull)
            covered = {y * W + x for x, y, *_ in probe}
            if covered != {i for i in range(W * H) if cov[i]}:
                bad += 1
                print("GOURAUD COVERAGE MISMATCH", v, cull)
            for x, y, got, *_ in probe:
                worst = max(worst, abs(got - exact_shade(v, sh, x, y)))
            gtris += 1
            ref[:] = model
            lines.append("3 %d %d %d %d %d %d %d %d %d %d %d %d" % (v[0][0], v[0][1], v[1][0], v[1][1], v[2][0], v[2][1],
                                                                  base, cull, dith, sh[0], sh[1], sh[2]))
        elif kind == "ttri":                                 # coverage must match; u, v, shade and colours checked
            v, cull, dith, shaded, transp, uvs, sh = arg
            probe, before = [], bytes(model)
            clocks += r.tri(model, v, 0, cull, shaded, dith, sh, probe, 1, transp, uvs, tmem)
            cov = bytearray(W * H)
            reference_tri(cov, v, 1, cull)
            if {y * W + x for x, y, *_ in probe} != {i for i in range(W * H) if cov[i]}:
                bad += 1
                print("TEXTURE COVERAGE MISMATCH", v, cull)
            if (bytes(model) != before) and not probe:
                bad += 1
                print("TEXTURE WROTE OUTSIDE THE TRIANGLE", v)
            e, nb = tex_check(before, model, v, uvs, sh, shaded, dith, transp, probe, tmem)
            tworst, tbad = max(tworst, e), tbad + nb
            ttris += 1
            ref[:] = model
            lines.append("4 %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d" % (
                v[0][0], v[0][1], v[1][0], v[1][1], v[2][0], v[2][1], cull, dith, shaded, transp,
                uvs[0][0], uvs[0][1], uvs[1][0], uvs[1][1], uvs[2][0], uvs[2][1], sh[0], sh[1], sh[2]))
        lines.append("2 %08x" % checksum(model))
    lines.append("9")
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, "tb", "vectors", "gpu_raster.vec")
    with open(out, "w") as f:
        f.write("\n".join(lines) + "\n")
    gl = gpu_vectors(random.Random(3850))
    with open(os.path.join(root, "tb", "vectors", "gpu.vec"), "w") as f:
        f.write("\n".join(gl) + "\n")
    print("wrote tb/vectors/gpu.vec: %d operations, %d checks" % (len(gl), sum(1 for x in gl if x.startswith("3 "))))
    if worst > 0.2 or tworst > 0.2 or tbad:
        bad += 1
    wxy, wsh = transform_check(random.Random(77))
    print("transform vs floating point: worst screen error %.2f of the allowed 1 + 1.5*foc/z px, worst shade error %.2f (limit 2)" % (wxy, wsh))
    if wxy > 1.0 or wsh > 2.0:
        bad += 1
    print("%d flat + %d Gouraud triangles, %d commands, model vs reference: %s" % (tris, gtris, len(cmds), "all agree" if not bad else "%d MISMATCHES" % bad))
    print("Gouraud: largest |stepped shade - exact shade| = %.4f (4.4 units, 16 = one level; limit 0.2)" % worst)
    print("textured: %d triangles, largest |stepped u, v or shade - exact| = %.4f (limit 0.2), %d pixels with a wrong colour"
          % (ttris, tworst, tbad))
    print("clocks: %d in all (%.1f ms at 25 MHz)" % (clocks, clocks / 25e3))
    print("wrote", os.path.relpath(out, root))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
