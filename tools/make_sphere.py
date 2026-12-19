#!/usr/bin/env python3
"""Make sw/dos/sphere.inc: a UV sphere of radius 64 for the Gouraud demo (sw/dos/gpuball.asm).

  python3 tools/make_sphere.py [--lat 6] [--lon 12]

Vertices are integer x, y, z words (y up). Because the radius is 64, a vertex's normal is its position / 64,
so the demo gets each vertex's lighting from its rotated z with no extra multiplies.
Triangles are 4 bytes: three vertex numbers, clockwise as seen from outside (the GPU's front faces),
then the palette base of the triangle's colour ramp (beach-ball bands by longitude).
"""
import argparse
import math
import os

R = 64
BASES = [16, 64, 48]                       # ramps 0 (red), 3 (yellow), 2 (blue) of the demo's palette


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=int, default=6, help="bands from pole to pole")
    ap.add_argument("--lon", type=int, default=12, help="segments around")
    a = ap.parse_args()

    verts = [(0, R, 0)]                                    # north pole
    for i in range(1, a.lat):
        th = math.pi * i / a.lat
        for j in range(a.lon):
            ph = 2 * math.pi * j / a.lon
            verts.append((round(R * math.sin(th) * math.cos(ph)), round(R * math.cos(th)),
                          round(R * math.sin(th) * math.sin(ph))))
    verts.append((0, -R, 0))                               # south pole
    south = len(verts) - 1
    ring = lambda i, j: 1 + (i - 1) * a.lon + (j % a.lon)  # ring i = 1..lat-1

    tris = []
    for j in range(a.lon):
        band = BASES[(j // 2) % 3]
        tris.append((0, ring(1, j), ring(1, j + 1), band))
        for i in range(1, a.lat - 1):
            tris.append((ring(i, j), ring(i + 1, j), ring(i + 1, j + 1), band))
            tris.append((ring(i, j), ring(i + 1, j + 1), ring(i, j + 1), band))
        tris.append((south, ring(a.lat - 1, j + 1), ring(a.lat - 1, j), band))

    out = []                                               # make every triangle clockwise from outside
    for p, q, r, band in tris:
        A, B, C = verts[p], verts[q], verts[r]
        u = [B[k] - A[k] for k in range(3)]
        v = [C[k] - A[k] for k in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        centre = [(A[k] + B[k] + C[k]) for k in range(3)]
        if sum(n[k] * centre[k] for k in range(3)) < 0:    # this rule matches the cube demo's faces
            q, r = r, q
        out.append((p, q, r, band))

    assert len(verts) < 256
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = os.path.join(root, "sw", "dos", "sphere.inc")
    with open(path, "w") as f:
        f.write("; sphere.inc: UV sphere, radius %d, %d bands x %d segments. Made by tools/make_sphere.py.\n" % (R, a.lat, a.lon))
        f.write("NVERT   equ     %d\nNTRI    equ     %d\n" % (len(verts), len(out)))
        f.write("sverts:\n")
        for x, y, z in verts:
            f.write("        dw      %4d, %4d, %4d\n" % (x, y, z))
        f.write("stris:\n")
        for p, q, r, band in out:
            f.write("        db      %3d, %3d, %3d, %3d\n" % (p, q, r, band))
    print("%d vertices, %d triangles -> %s" % (len(verts), len(out), os.path.relpath(path, root)))


if __name__ == "__main__":
    main()
