#!/usr/bin/env python3
"""GPUBOTL design: an interactive 3D water bottle for Neelesh's GPU (pcxt/docs/gpu_design.md).

This file is the reference for sw/dos/gpubotl.asm. Every number is an integer computed the way the 8088 does it
(imul -> 32-bit, '>> 14' = the HI14 macro, idiv truncates toward zero), so the assembly program must send the GPU
exactly the same command words. It also writes the tables the assembly includes (botl_data.inc) and renders frames
on the bit-exact GPU model (gpu_model.py, Gpu).

  python3 bottle_design.py            frames -> frames/*.png, sheet.png; tables -> botl_data.inc
"""
import math
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gpu_model as GM

# ---------------------------------------------------------------- geometry (model units; origin = bottom centre of the bottle)
SEG = 16                                   # slices around
PROFILE = [(42, 0), (42, 92), (36, 108), (18, 122), (14, 128), (14, 150), (16, 154)]  # glass rings (radius, y)
TEXV = [2, 30, 38, 44, 48, 58, 62]         # glass texture row of each ring
RIN = 37                                   # water radius (inside the glass)
YW0 = 3                                    # water bottom
YMAX = 90                                  # the surface stays below the shoulder of the glass
H0 = 62                                    # water level at the axis (volume stays the same when the surface tilts)
RINGS = 4                                  # water surface rings (plus the centre)
NSURF = 1 + RINGS * SEG                    # 65 surface points
NWV = NSURF + 2 * SEG                      # + side tops + side bottoms = 97 water vertices
NGV = len(PROFILE) * SEG + 1               # glass vertices (+ bottom centre)

# mesh memory map (words)
GV, GT_OUT, GT_IN = 0, 700, 1750
TBL_V, TBL_T = 2200, 2230
WT = 2240
WV = (2600, 3200)                          # water vertices, double-buffered
CHUNK = 396                                # words per water upload command (66 vertices)

# palette ramp bases (16 shades each)
C_SIDE, C_SURF, C_GLASS, C_TABLE = 16, 32, 48, 64
RAMPS = [(16, 34, 63), (30, 50, 63), (40, 48, 52), (50, 34, 20)]
HILITE = [(46, 52, 56), (54, 58, 62), (60, 62, 63), (63, 63, 63)]   # palette 252..255: glass highlights
BG = (6, 8, 12)

# camera
FOC, CX, CY, ZSHIFT = 230, 160, 118, 3
PITCH = 52                                 # camera pitch in 1/1024 turn (about 18 degrees, looking down)
CAM = (0, 120, -390)                       # camera position (world = model space of the untilted bottle)

# light: travels down, right and away (Q14), ambient shades
LIGHT = (7000, -12000, 8000)
AMB_GLASS, AMB_WATER, AMB_TABLE, AMB_HILITE = 40, 56, 48, 160

# ---------------------------------------------------------------- tables
SIN = [round(16384 * math.sin(2 * math.pi * i / 1024)) for i in range(1024 + 256)]   # cos(a) = SIN[a + 256]


def hi14(p):                               # the HI14 macro: (DX:AX << 2) high word = floor(p / 16384), 16 bits
    v = p >> 14
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def mul14(a, b):
    return hi14(a * b)


def tdiv(n, d):
    q = abs(n) // abs(d)
    return -q if (n < 0) != (d < 0) else q


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def sat(v, lo, hi):
    return max(lo, min(hi, v))


def light_vec():
    n = math.sqrt(sum(c * c for c in LIGHT))
    return [round(16384 * c / n) for c in LIGHT]


def camera():
    cp, sp = SIN[PITCH + 256], SIN[PITCH]
    # C = rotation about x by the pitch: camera space = C . (world - CAM)
    C = [[16384, 0, 0], [0, cp, sp], [0, -sp, cp]]  # looking down: far points move up the screen
    d = [-CAM[0], -CAM[1], -CAM[2]]
    T = [sum(C[r][c] * d[c] for c in range(3)) // 16384 for r in range(3)]
    return C, T


def surf_xz():
    """Water surface points: centre, then rings 1..4 x 16 slices."""
    pts = [(0, 0)]
    for k in range(1, RINGS + 1):
        r = RIN * k / RINGS
        for j in range(SEG):
            a = 2 * math.pi * j / SEG
            pts.append((round(r * math.cos(a)), round(r * math.sin(a))))
    return pts


def ring_idx(k, j):
    return 0 if k == 0 else 1 + (k - 1) * SEG + (j % SEG)


def orient(verts, tris, inside_pt, outward=True):
    """Make each triangle's right-hand normal point away from inside_pt (the GPU culls the others)."""
    out = []
    for t in tris:
        a, b, c = (verts[i] for i in t[:3])
        u = [b[q] - a[q] for q in range(3)]
        v = [c[q] - a[q] for q in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        m = [(a[q] + b[q] + c[q]) / 3 - inside_pt[q] for q in range(3)]
        good = sum(n[q] * m[q] for q in range(3)) > 0
        if good != outward:
            t = (t[0], t[2], t[1]) + tuple(t[3:])
        out.append(t)
    return out


def glass_mesh():
    """Glass vertices (lit: x y z nx ny nz) and triangles: outer (textured, front) and inner (lit, back wall)."""
    verts, pos, uv = [], [], []
    for r, (rad, y) in enumerate(PROFILE):
        # normal: radial, tilted by the profile slope
        if r + 1 < len(PROFILE):
            dr, dy = PROFILE[r + 1][0] - rad, PROFILE[r + 1][1] - y
        else:
            dr, dy = rad - PROFILE[r - 1][0], y - PROFILE[r - 1][1]
        ln = math.hypot(dr, dy)
        nr, ny = dy / ln, -dr / ln
        for j in range(SEG):
            a = 2 * math.pi * j / SEG
            x, z = rad * math.cos(a), rad * math.sin(a)
            pos.append((round(x), y, round(z)))
            verts.append((round(x), y, round(z), round(16384 * nr * math.cos(a)), round(16384 * ny),
                          round(16384 * nr * math.sin(a))))
            uv.append((j * 16, TEXV[r]))
    pos.append((0, 0, 0))
    verts.append((0, 0, 0, 0, -16384, 0))
    uv.append((0, 0))
    tris = []
    for r in range(len(PROFILE) - 1):
        for j in range(SEG):
            a, b = r * SEG + j, r * SEG + (j + 1) % SEG
            c, d = a + SEG, b + SEG
            tris.append((a, b, d, j))
            tris.append((a, d, c, j))
    for j in range(SEG):
        tris.append((NGV - 1, (j + 1) % SEG, j, j))
    centre = (0, 75, 0)
    outer = orient(pos, tris, centre, True)
    inner = orient(pos, tris, centre, False)
    return verts, uv, outer, inner


def tri_words(t, base):
    return [t[0] | (t[1] << 8), t[2] | (base << 8)]


def tex_tri_words(t, uv):
    w = tri_words(t, 0)
    for q, i in enumerate(t[:3]):
        u, v = uv[i]
        if u == 256:
            u = 255
        # the slice j = 15 -> 16 wraps around: use 255 for the corners of slice 16
        w.append((v << 8) | u)
    return w


def glass_uvs(outer, uv):
    """Per-triangle uv: the corners of the last slice (j = 15, wrapping to j = 0) use u = 255."""
    res = []
    for t in outer:
        j = t[3]
        uvs = []
        for i in t[:3]:
            u, v = uv[i]
            if j == SEG - 1 and u == 0 and i != NGV - 1:
                u = 255
            uvs.append((u, v))
        res.append(uvs)
    return res


def water_tris():
    pts3 = []
    xz = surf_xz()
    for (x, z) in xz:
        pts3.append((x, H0, z))
    for j in range(SEG):
        x, z = xz[ring_idx(RINGS, j)]
        pts3.append((x, H0, z))
    for j in range(SEG):
        x, z = xz[ring_idx(RINGS, j)]
        pts3.append((x, YW0, z))
    surf, side = [], []
    for j in range(SEG):
        surf.append((0, ring_idx(1, j), ring_idx(1, j + 1)))
    for k in range(1, RINGS):
        for j in range(SEG):
            a, b = ring_idx(k, j), ring_idx(k, j + 1)
            c, d = ring_idx(k + 1, j), ring_idx(k + 1, j + 1)
            surf.append((a, c, d))
            surf.append((a, d, b))
    for j in range(SEG):
        a, b = NSURF + j, NSURF + (j + 1) % SEG
        c, d = a + SEG, b + SEG
        side.append((a, c, d))
        side.append((a, d, b))
    # surface faces up (normal +y), sides face outward
    up = [(t if _ny(pts3, t) > 0 else (t[0], t[2], t[1])) for t in surf]
    side = orient(pts3, side, (0, (H0 + YW0) / 2, 0), True)
    return up, side


def _ny(p, t):
    a, b, c = (p[i] for i in t)
    u = [b[q] - a[q] for q in range(3)]
    v = [c[q] - a[q] for q in range(3)]
    return u[2] * v[0] - u[0] * v[2]


def texture():
    """Glass highlights: 256 x 64 texels, 0 = clear. Two vertical streaks and the rim bands."""
    t = [0] * (256 * 64)
    for v in range(64):
        for u in range(256):
            c = 0
            if 36 <= u < 44 and 4 <= v < 56:
                c = 254 if 38 <= u < 42 else 253
            elif 52 <= u < 54 and 6 <= v < 50:
                c = 252
            elif 212 <= u < 216 and 8 <= v < 44:
                c = 252
            elif v in (2, 3) and (u // 2) % 2 == 0:
                c = 253
            elif 60 <= v < 64 and (u // 2) % 2 == 0:
                c = 254
            t[v * 256 + u] = c
    return t


# ---------------------------------------------------------------- the simulation (one frame = step())
K_UP, K_DOWN, K_LEFT, K_RIGHT, K_SPACE, K_R = 0x48, 0x50, 0x4B, 0x4D, 0x39, 0x13
TMAX = 100 * 64                            # tilt while a key is held: 100/1024 turn (35 degrees), angles in 1/64 step


class Sim:
    def __init__(self):
        self.ax = self.az = self.vax = self.vaz = 0          # tilt about x / z (1/64 of 1/1024 turn) and speeds
        self.sx = self.sz = self.vsx = self.vsz = 0          # surface slope (Q14) and speeds
        self.h = [0] * NSURF                                  # wave heights (1/16 unit) and speeds
        self.v = [0] * NSURF
        self.space_was = 0
        self.shake = 1
        self.frame = 0
        self.xz = surf_xz()

    def step(self, keys):
        # ---- bottle tilt: springs toward the held direction
        tz = (TMAX if keys.get(K_LEFT) else 0) - (TMAX if keys.get(K_RIGHT) else 0)
        tx = (TMAX if keys.get(K_UP) else 0) - (TMAX if keys.get(K_DOWN) else 0)
        sp = keys.get(K_SPACE, 0)
        if sp and not self.space_was:                         # shake: kick both tilts and the waves
            self.vaz = s16(self.vaz + 1000 * self.shake)
            self.vax = s16(self.vax - 700 * self.shake)
            self.shake = -self.shake
            for j in range(0, SEG, 4):
                i = ring_idx(RINGS, j)
                self.v[i] = s16(self.v[i] + 160 * self.shake)
        self.space_was = sp
        if keys.get(K_R):
            self.__init__()
        self.vaz = s16(self.vaz + ((tz - self.az) >> 4) - (self.vaz >> 3))
        self.az = sat(s16(self.az + self.vaz), -7000, 7000)
        self.vax = s16(self.vax + ((tx - self.ax) >> 4) - (self.vax >> 3))
        self.ax = sat(s16(self.ax + self.vax), -7000, 7000)

        # ---- rotation R = Rz(az) Rx(ax)
        ia, ib = (self.ax >> 6) & 1023, (self.az >> 6) & 1023
        sa, ca = SIN[ia], SIN[ia + 256]
        sb, cb = SIN[ib], SIN[ib + 256]
        R = [[cb, -mul14(sb, ca), mul14(sb, sa)],
             [sb, mul14(cb, ca), -mul14(cb, sa)],
             [0, sa, ca]]

        # ---- the level the water wants (in bottle space), and the slosh spring toward it
        tsx = -tdiv(R[1][0] * 16384, R[1][1])
        tsz = -tdiv(R[1][2] * 16384, R[1][1])
        self.vsx = s16(self.vsx + ((tsx - self.sx) >> 3) - (self.vsx >> 3))
        self.sx = sat(s16(self.sx + self.vsx), -12000, 12000)
        self.vsz = s16(self.vsz + ((tsz - self.sz) >> 3) - (self.vsz >> 3))
        self.sz = sat(s16(self.sz + self.vsz), -12000, 12000)

        # ---- ripples: a small wave equation on the surface points (speeds first, then heights)
        h, v = self.h, self.v
        tot = 0
        for j in range(SEG):
            tot += h[ring_idx(1, j)]
        v[0] = s16(v[0] + (((tot >> 4) - h[0]) >> 1))
        v[0] = s16(v[0] - (v[0] >> 4))
        for k in range(1, RINGS + 1):
            for j in range(SEG):
                i = ring_idx(k, j)
                nb = h[ring_idx(k, j - 1)] + h[ring_idx(k, j + 1)] + h[ring_idx(k - 1, j)]
                nb += h[ring_idx(k + 1, j)] if k < RINGS else h[i]
                vi = s16(v[i] + (((nb >> 2) - h[i]) >> 1))
                v[i] = s16(vi - (vi >> 4))
        for i in range(NSURF):
            h[i] = sat(s16(h[i] + v[i]), -160, 160)

        # ---- the matrix for the bottle: M = C R, translation T
        C, T = CAMERA
        M = [R[0][:],
             [mul14(C[1][1], R[1][c]) + mul14(C[1][2], R[2][c]) for c in range(3)],
             [mul14(C[2][1], R[1][c]) + mul14(C[2][2], R[2][c]) for c in range(3)]]

        # ---- water vertices
        wv = []
        ys = []
        for i, (x, z) in enumerate(self.xz):
            y = sat(H0 + hi14(self.sx * x) + hi14(self.sz * z) + (h[i] >> 4), YW0 + 2, YMAX)
            ys.append(y)
            if i == 0:
                q, cj, sj = 0, 0, 0
            else:
                k, j = (i - 1) // SEG + 1, (i - 1) % SEG
                ino = ring_idx(k - 1, j)
                out = ring_idx(k + 1, j) if k < RINGS else i
                q = sat((h[out] - h[ino]) * 54, -8000, 8000)
                cj, sj = SIN[j * 64 + 256], SIN[j * 64]
            gx = sat(self.sx + hi14(q * cj), -16000, 16000)
            gz = sat(self.sz + hi14(q * sj), -16000, 16000)
            s2 = min(16383, hi14(gx * gx) + hi14(gz * gz))
            f = 16384 - ((s2 * 3) >> 3)
            wv += [x, y, z, -hi14(gx * f), f, -hi14(gz * f)]
        for j in range(SEG):
            x, z = self.xz[ring_idx(RINGS, j)]
            cj, sj = SIN[j * 64 + 256], SIN[j * 64]
            wv += [x, ys[ring_idx(RINGS, j)], z, cj, 0, sj]
        for j in range(SEG):
            x, z = self.xz[ring_idx(RINGS, j)]
            cj, sj = SIN[j * 64 + 256], SIN[j * 64]
            wv += [x, YW0, z, cj, 0, sj]
        self.frame += 1
        return M, T, [w & 0xFFFF for w in wv]


CAMERA = camera()

# ---------------------------------------------------------------- the command stream (what the 8088 sends)
F_CULL, F_DITH, F_LIT, F_SORT, F_TEX, F_TRANSP = 1, 2, 4, 8, 16, 32


def mat_cmd(M, T):
    return [0x0011] + M[0] + [T[0]] + M[1] + [T[1]] + M[2] + [T[2]]


def light_cmd(amb):
    return [0x0013] + light_vec() + [amb]


def draw_cmd(flags, vb, nv, tb, nt):
    return [0x0014 | (flags << 8), vb, nv, tb, nt]


def setup_words():
    """Everything sent once at start: mesh, texture, projection. (The assembly sends the same words.)"""
    gverts, uv, outer, inner = glass_mesh()
    up, side = water_tris()
    out = []

    def upload(op, addr, data):
        for k in range(0, len(data), 400):
            ch = data[k:k + 400]
            out.extend([op, addr + k, len(ch)] + ch)

    upload(0x0010, GV, [w & 0xFFFF for vt in gverts for w in vt])
    gu = glass_uvs(outer, uv)
    words = []
    for t, uvs in zip(outer, gu):
        words += tri_words(t, 0) + [(v << 8) | u for (u, v) in uvs]
    upload(0x0010, GT_OUT, words)
    upload(0x0010, GT_IN, [w for t in inner for w in tri_words(t, C_GLASS)])
    tbl = [(-700, 0, -250, 0, 16384, 0), (700, 0, -250, 0, 16384, 0), (700, 0, 900, 0, 16384, 0), (-700, 0, 900, 0, 16384, 0)]
    upload(0x0010, TBL_V, [w & 0xFFFF for vt in tbl for w in vt])
    tt = orient([t[:3] for t in tbl], [(0, 1, 2), (0, 2, 3)], (0, -10, 0), True)
    upload(0x0010, TBL_T, [w for t in tt for w in tri_words(t, C_TABLE)])
    upload(0x0010, WT, [w for t in up for w in tri_words(t, C_SURF)] + [w for t in side for w in tri_words(t, C_SIDE)])
    tex = texture()
    upload(0x0020, 0, [tex[2 * i] | (tex[2 * i + 1] << 8) for i in range(len(tex) // 2)])
    out += [0x0012, FOC, CX, CY, ZSHIFT]
    return out, len(up) + len(side), len(outer), len(inner)


def frame_words(sim, keys, n):
    M, T, wv = sim.step(keys)
    C, Tc = CAMERA
    out = [0x0001, 0]
    out += [0x0011] + C[0] + [Tc[0]] + C[1] + [Tc[1]] + C[2] + [Tc[2]]
    out += light_cmd(AMB_TABLE)
    out += draw_cmd(F_CULL | F_LIT | F_DITH, TBL_V, 4, TBL_T, 2)
    out += [0x0011] + M[0] + [T[0]] + M[1] + [T[1]] + M[2] + [T[2]]
    out += light_cmd(AMB_GLASS)
    out += draw_cmd(F_CULL | F_LIT | F_DITH | F_SORT, GV, NGV, GT_IN, NT_IN)
    wb = WV[n & 1]
    for k in range(0, len(wv), CHUNK):                       # 66 whole vertices per upload command
        ch = wv[k:k + CHUNK]
        out += [0x0010, wb + k, len(ch)] + ch
    out += light_cmd(AMB_WATER)
    out += draw_cmd(F_CULL | F_LIT | F_DITH | F_SORT, wb, NWV, WT, NT_W)
    out += light_cmd(AMB_HILITE)                             # glass vertices have normals: draw lit, at full brightness
    out += draw_cmd(F_CULL | F_LIT | F_SORT | F_TEX | F_TRANSP, GV, NGV, GT_OUT, NT_OUT)
    out += [0x0003]
    return [w & 0xFFFF for w in out]


SETUP, NT_W, NT_OUT, NT_IN = setup_words()


def palette():
    pal = [(0, 0, 0)] * 256
    pal[0] = BG
    for k, (r, g, b) in enumerate(RAMPS):
        for l in range(16):
            pal[16 * (k + 1) + l] = tuple(c * (l + 4) // 19 for c in (r, g, b))
    for k, c in enumerate(HILITE):
        pal[252 + k] = c
    return pal


def render(script, frames, save, outdir):
    from PIL import Image
    os.makedirs(outdir, exist_ok=True)
    g = GM.Gpu()
    for w in SETUP:
        g.push(w)
    g.run()
    sim = Sim()
    pal = palette()
    shots = []
    streams = []
    for n in range(frames):
        keys = script(n)
        words = frame_words(sim, keys, n)
        streams.append(words)
        for w in words:
            g.push(w)
        g.run()
        if n + 1 in save:
            bank = g.b if g.front_b else g.a
            img = Image.new("RGB", (320, 200))
            img.putdata([tuple(c * 255 // 63 for c in pal[p]) for p in bank])
            shots.append(img.resize((640, 400), Image.NEAREST))
            img.resize((640, 400), Image.NEAREST).save(os.path.join(outdir, "frame_%03d.png" % (n + 1)))
    cols = 4
    rows = (len(shots) + cols - 1) // cols
    sheet = Image.new("RGB", (320 * cols, 200 * rows))
    for k, im in enumerate(shots):
        sheet.paste(im.resize((320, 200)), ((k % cols) * 320, (k // cols) * 200))
    sheet.save(os.path.join(outdir, "sheet.png"))
    return streams, g


def demo_script(n):
    """Tilt left for a while, let go, tilt forward, shake twice."""
    k = {}
    if 5 <= n < 30:
        k[K_LEFT] = 1
    if 50 <= n < 70:
        k[K_UP] = 1
    if n in (90, 91, 100, 101):
        k[K_SPACE] = 1
    return k


def write_inc(path_equ, path_data):
    C, T = CAMERA
    L = light_vec()
    xz = surf_xz()
    with open(path_equ, "w") as f:
        f.write("; generated by bottle_design.py - constants for gpubotl.asm\n")
        for name, val in [("TMAX", TMAX), ("H0", H0), ("YW0", YW0), ("YMAX", YMAX), ("NWV", NWV), ("CHUNK", CHUNK),
                          ("WV0", WV[0]), ("WV1", WV[1]), ("SETUP_N", len(SETUP)),
                          ("K_UP", K_UP), ("K_DOWN", K_DOWN), ("K_LEFT", K_LEFT), ("K_RIGHT", K_RIGHT),
                          ("K_SPACE", K_SPACE), ("K_R", K_R),
                          ("C11", C[1][1]), ("C12", C[1][2]), ("C21", C[2][1]), ("C22", C[2][2]),
                          ("T0", T[0]), ("T1", T[1]), ("T2", T[2])]:
            f.write("%-8s equ %d\n" % (name, val))
    with open(path_data, "w") as f:
        def dw(label, vals, per=12):
            f.write(label + ":\n")
            for k in range(0, len(vals), per):
                f.write("        dw " + ", ".join(str(s16(v)) for v in vals[k:k + per]) + "\n")
        f.write("; generated by bottle_design.py - tables for gpubotl.asm\n")
        f.write("pal:\n")
        for k in range(0, 256, 8):
            f.write("        db " + ", ".join("%d,%d,%d" % c for c in palette()[k:k + 8]) + "\n")
        dw("sintab", SIN)
        # per surface point: x, z, cos, sin, inner point, outer point (byte offsets into the height array)
        node = []
        for i, (x, z) in enumerate(xz):
            if i == 0:
                node += [x, z, 0, 0, 0, 0]
            else:
                k, j = (i - 1) // SEG + 1, (i - 1) % SEG
                ino = ring_idx(k - 1, j)
                out = ring_idx(k + 1, j) if k < RINGS else i
                node += [x, z, SIN[j * 64 + 256], SIN[j * 64], 2 * ino, 2 * out]
        dw("nodes", node, 6)
        nb = []
        for k in range(1, RINGS + 1):
            for j in range(SEG):
                i = ring_idx(k, j)
                nb += [2 * ring_idx(k, j - 1), 2 * ring_idx(k, j + 1), 2 * ring_idx(k - 1, j),
                       2 * (ring_idx(k + 1, j) if k < RINGS else i)]
        dw("nbr", nb, 4)
        # frame constants: clear, camera matrix, table light + draw
        k1 = [0x0001, 0, 0x0011] + C[0] + [T[0]] + C[1] + [T[1]] + C[2] + [T[2]]
        k1 += light_cmd(AMB_TABLE) + draw_cmd(F_CULL | F_LIT | F_DITH, TBL_V, 4, TBL_T, 2)
        dw("kc1", k1)
        f.write("KC1N equ ($ - kc1) / 2\n")
        k2 = light_cmd(AMB_GLASS) + draw_cmd(F_CULL | F_LIT | F_DITH | F_SORT, GV, NGV, GT_IN, NT_IN)
        dw("kc2", k2)
        f.write("KC2N equ ($ - kc2) / 2\n")
        k3 = light_cmd(AMB_WATER) + [0x0014 | ((F_CULL | F_LIT | F_DITH | F_SORT) << 8)]
        dw("kc3", k3)
        f.write("KC3N equ ($ - kc3) / 2\n")
        k4 = [NWV, WT, NT_W] + light_cmd(AMB_HILITE) + draw_cmd(F_CULL | F_LIT | F_SORT | F_TEX | F_TRANSP, GV, NGV, GT_OUT, NT_OUT) + [0x0003]
        dw("kc4", k4)
        f.write("KC4N equ ($ - kc4) / 2\n")
        dw("setup_words", SETUP, 16)


if __name__ == "__main__":
    write_inc("botl_equ.inc", "botl_data.inc")
    print("setup words:", len(SETUP), " water tris:", NT_W, " glass tris:", NT_OUT, NT_IN, " glass verts:", NGV)
    save = {1, 12, 22, 30, 38, 46, 60, 70, 80, 92, 96, 104}
    streams, g = render(demo_script, 110, save, "frames")
    print("words per frame:", len(streams[-1]), " triangles drawn so far:", g.tris)
