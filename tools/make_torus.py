#!/usr/bin/env python3
"""Make sw/dos/torus.inc: a torus mesh in the GPU's mesh-memory format, for sw/dos/gputorus.asm.

  python3 tools/make_torus.py [--around 16] [--tube 10] [--R 60] [--r 24]

Vertices: x y z nx ny nz words (normal in Q14) - the 6-word "lit" format of gpu_mesh.sv.
Triangles: (i1 << 8) | i0, (base << 8) | i2 - clockwise as seen from outside, checkered in two colour ramps.
"""
import argparse
import math
import os

BASES = [16, 96]                           # ramps 0 (red) and 5 (cyan) of the demo palette


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--around", type=int, default=16)
    ap.add_argument("--tube", type=int, default=10)
    ap.add_argument("--R", type=float, default=60)
    ap.add_argument("--r", type=float, default=24)
    a = ap.parse_args()

    verts, norms = [], []
    for i in range(a.around):
        u = 2 * math.pi * i / a.around
        for j in range(a.tube):
            v = 2 * math.pi * j / a.tube
            n = (math.cos(v) * math.cos(u), math.sin(v), math.cos(v) * math.sin(u))
            verts.append(tuple(round(c) for c in ((a.R + a.r * math.cos(v)) * math.cos(u), a.r * math.sin(v),
                                                  (a.R + a.r * math.cos(v)) * math.sin(u))))
            norms.append(n)
    idx = lambda i, j: (i % a.around) * a.tube + (j % a.tube)
    tris = []
    for i in range(a.around):
        for j in range(a.tube):
            base = BASES[(i + j) % 2]
            q = [idx(i, j), idx(i + 1, j), idx(i + 1, j + 1), idx(i, j + 1)]
            for t in ((q[0], q[1], q[2]), (q[0], q[2], q[3])):
                A, B, C = (verts[k] for k in t)
                ab = [B[k] - A[k] for k in range(3)]
                ac = [C[k] - A[k] for k in range(3)]
                cr = (ab[1] * ac[2] - ab[2] * ac[1], ab[2] * ac[0] - ab[0] * ac[2], ab[0] * ac[1] - ab[1] * ac[0])
                nrm = [sum(norms[k][c] for k in t) for c in range(3)]
                if sum(cr[c] * nrm[c] for c in range(3)) < 0:      # clockwise from outside, as in the cube demo
                    t = (t[0], t[2], t[1])
                tris.append((t[0], t[1], t[2], base))
    assert len(verts) <= 256

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = os.path.join(root, "sw", "dos", "torus.inc")
    with open(path, "w") as f:
        f.write("; torus.inc: torus R=%g r=%g, %d x %d. Made by tools/make_torus.py. GPU mesh-memory format.\n"
                % (a.R, a.r, a.around, a.tube))
        f.write("TNVERT  equ     %d\nTNTRI   equ     %d\nTVWORDS equ     %d\nTTWORDS equ     %d\n"
                % (len(verts), len(tris), 6 * len(verts), 2 * len(tris)))
        f.write("tverts:\n")
        for (x, y, z), n in zip(verts, norms):
            f.write("        dw      %4d, %4d, %4d, %6d, %6d, %6d\n" % (x, y, z, *(round(16384 * c) for c in n)))
        f.write("ttris:\n")
        for p, q, r, b in tris:
            f.write("        dw      %5d, %5d\n" % (p | (q << 8), r | (b << 8)))
    print("%d vertices, %d triangles -> %s" % (len(verts), len(tris), os.path.relpath(path, root)))


if __name__ == "__main__":
    main()
