#!/usr/bin/env python3
"""Make sw/dos/cubetex.inc for sw/dos/gputex.asm: a 256x128 texture atlas and a textured, lit cube mesh.

  python3 tools/make_textures.py [--png docs/gpu_frames/tex/atlas.png]

Texels are palette indices arranged as the demo palette's ramps: 16 * ramp + brightness (0..15), so the
GPU can shade them (stage 4: the low nibble is scaled by shade / 128). Ramps (palette 16..143):
1 red, 2 green, 3 blue, 4 yellow, 5 magenta, 6 cyan, 7 grey, 8 brown.

The atlas is eight 64x64 tiles, 4 across and 2 down: bricks, checker, wood, "ECE", "385", "8088",
floor tiles, a target. The text uses our own 8x16 font (rom/build/font_cp437.mem), drawn at 2x.

The cube: 24 corners (4 per face, each with the face normal, the 6-word lit format of gpu_mesh.sv) and
12 textured triangles (5 words: (i1<<8)|i0, (base<<8)|i2, then (v<<8)|u per corner), one tile per face.
"""
import argparse
import math
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TW, TH, TILE = 256, 128, 64
RED, GREEN, BLUE, YELLOW, MAGENTA, CYAN, GREY, BROWN = range(1, 9)
RAMPS = [None, (63, 20, 20), (20, 63, 20), (20, 30, 63), (63, 63, 20), (63, 20, 63), (20, 63, 63),
         (63, 63, 63), (63, 40, 16)]


def T(ramp, level):
    return 16 * ramp + max(0, min(15, int(level)))


def font():
    rows = [int(l, 16) for l in open(os.path.join(ROOT, "rom", "build", "font_cp437.mem")) if l.strip()]
    return [rows[c * 16:(c + 1) * 16] for c in range(256)]


def noise(x, y, seed):
    h = (x * 374761393 + y * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return (h >> 16) & 0xFF


def bricks(x, y):
    row = y // 16
    off = 16 if row % 2 else 0
    if y % 16 in (0, 1) or (x + off) % 32 in (0, 1):
        return T(GREY, 6 + noise(x, y, 1) % 2)
    return T(RED, 9 + noise((x + off) // 32, row, 2) % 3 - (1 if noise(x, y, 3) < 40 else 0))


def checker(x, y):
    return T(BLUE, 10) if ((x // 8) + (y // 8)) % 2 else T(YELLOW, 11)


def wood(x, y):
    r = math.hypot(x - 20, (y - 70) * 0.35)
    ring = 0.5 + 0.5 * math.sin(r * 0.9 + 1.5 * math.sin(y * 0.15))
    return T(BROWN, 6 + 5 * ring + (noise(x, y, 4) % 2))


def text(word, ramp_bg, ramp_fg, glyphs):
    gw = 16 if len(word) <= 3 else 14                             # 8x16 glyphs at 2x (4 letters: 7 columns each)
    w = gw * len(word)
    x0, y0 = (TILE - w) // 2, (TILE - 32) // 2

    def f(x, y):
        if x < 2 or y < 2 or x > 61 or y > 61:
            return T(ramp_fg, 8)                                  # border
        gx, gy = x - x0, y - y0
        if 0 <= gx < w and 0 <= gy < 32:
            ch = glyphs[ord(word[gx // gw])]
            if (ch[gy // 2] >> (7 - (gx % gw) // 2)) & 1:
                return T(ramp_fg, 13)
        return T(ramp_bg, 4 + (1 if (x + y) % 8 < 4 else 0))
    return f


def floor_tiles(x, y):
    if x % 32 in (0, 31) or y % 32 in (0, 31):
        return T(GREY, 4)
    return T(MAGENTA if ((x // 32) + (y // 32)) % 2 else CYAN, 8 + (noise(x, y, 5) % 3))


def target(x, y):
    r = math.hypot(x - 31.5, y - 31.5)
    return T(RED, 11) if int(r / 5) % 2 == 0 else T(GREY, 12)


def atlas():
    g = font()
    tiles = [bricks, checker, wood, text("ECE", BLUE, YELLOW, g), text("385", GREEN, GREY, g),
             text("8088", RED, YELLOW, g), floor_tiles, target]
    tex = bytearray(TW * TH)
    for k, fn in enumerate(tiles):
        tx, ty = (k % 4) * TILE, (k // 4) * TILE
        for y in range(TILE):
            for x in range(TILE):
                tex[(ty + y) * TW + tx + x] = fn(x, y)
    return tex


def cube(size=50):
    # faces: normal, the two in-face axes (u to the right, v down as seen from outside), atlas tile
    faces = [((0, 0, -1), (1, 0, 0), (0, -1, 0), 3),     # front (toward the camera at rest): "ECE"
             ((0, 0, 1), (-1, 0, 0), (0, -1, 0), 4),     # back: "385"
             ((1, 0, 0), (0, 0, 1), (0, -1, 0), 5),      # right: "8088"
             ((-1, 0, 0), (0, 0, -1), (0, -1, 0), 0),    # left: bricks
             ((0, 1, 0), (1, 0, 0), (0, 0, 1), 1),       # top: checker
             ((0, -1, 0), (1, 0, 0), (0, 0, -1), 2)]     # bottom: wood
    verts, tris = [], []
    for n, uax, vax, tile in faces:
        base = len(verts)
        tu, tv = (tile % 4) * TILE, (tile // 4) * TILE
        corners = []
        for cu, cv in ((0, 0), (1, 0), (1, 1), (0, 1)):
            p = [size * (n[i] + (2 * cu - 1) * uax[i] + (2 * cv - 1) * vax[i]) for i in range(3)]
            verts.append((p, n))
            corners.append((tu + 63 * cu, tv + 63 * cv))
        for t in ((0, 1, 2), (0, 2, 3)):
            A, B, C = (verts[base + k][0] for k in t)
            ab = [B[i] - A[i] for i in range(3)]
            ac = [C[i] - A[i] for i in range(3)]
            cr = (ab[1] * ac[2] - ab[2] * ac[1], ab[2] * ac[0] - ab[0] * ac[2], ab[0] * ac[1] - ab[1] * ac[0])
            if sum(cr[i] * n[i] for i in range(3)) < 0:            # the winding rule of make_torus.py
                t = (t[0], t[2], t[1])
            tris.append(([base + k for k in t], [corners[k] for k in t]))
    return verts, tris


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--png", default=os.path.join(ROOT, "docs", "gpu_frames", "tex", "atlas.png"))
    a = ap.parse_args()
    tex = atlas()
    verts, tris = cube()
    path = os.path.join(ROOT, "sw", "dos", "cubetex.inc")
    with open(path, "w") as f:
        f.write("; cubetex.inc: 256x128 texture atlas and a textured cube. Made by tools/make_textures.py.\n")
        f.write("TEXWORDS equ    %d\nCNVERT  equ     %d\nCNTRI   equ     %d\nCVWORDS equ     %d\nCTWORDS equ     %d\n"
                % (len(tex) // 2, len(verts), len(tris), 6 * len(verts), 5 * len(tris)))
        f.write("cverts:\n")
        for p, n in verts:
            f.write("        dw      %4d, %4d, %4d, %6d, %6d, %6d\n" % (*p, *(16384 * c for c in n)))
        f.write("ctris:\n")
        for idx, uv in tris:
            f.write("        dw      %5d, %5d, %5d, %5d, %5d\n" % (idx[0] | (idx[1] << 8), idx[2],
                                                                *(u | (v << 8) for u, v in uv)))
        f.write("texwords:\n")
        for i in range(0, len(tex), 32):
            f.write("        dw      " + ", ".join("%d" % (tex[j] | (tex[j + 1] << 8)) for j in range(i, i + 32, 2)) + "\n")
    print("%d texels, %d vertices, %d triangles -> %s" % (len(tex), len(verts), len(tris), os.path.relpath(path, ROOT)))
    if a.png:
        from PIL import Image
        pal = [(0, 0, 0)] * 256
        for r in range(1, 9):
            for lv in range(16):
                pal[16 * r + lv] = tuple(c * (lv + 4) // 19 * 255 // 63 for c in RAMPS[r])
        img = Image.new("RGB", (TW, TH))
        img.putdata([pal[t] for t in tex])
        os.makedirs(os.path.dirname(a.png), exist_ok=True)
        img.resize((TW * 2, TH * 2), Image.NEAREST).save(a.png)
        print("preview:", os.path.relpath(a.png, ROOT))


if __name__ == "__main__":
    main()
