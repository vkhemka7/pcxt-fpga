#!/usr/bin/env python3
"""Tables for our Doom8088 build (sw/doom): textured floors at 240 columns, and light diminishing.

  python3 tools/make_doom_tables.py      -> sw/doom/r_dist240.h, sw/doom/r_lightt.h

r_dist240.h  distscaleTable[240]: 1 / cos(view angle of column x), as Doom's distscale, stored like
             Doom8088's 60-column table (the low 16 bits; r_plane.c adds 0x10000). The view angles are
             Doom8088's own xtoviewangleTable for VIEWWINDOWWIDTH 240 (read from sw/doom/tables.c).
r_lightt.h   scalelightTable[16][48] and zlightTable[16][128]: colormap numbers (0 bright .. 31 dark) for
             light level i (0..15) and wall/sprite scale index j (scale >> 12) or floor distance index
             j (distance >> 20). Doom's R_InitLightTables / R_ExecuteSetViewSize formulas (as in PrBoom):
             startmap = (15 - i) * 4; walls: startmap - j * 320 / viewwidth / 2; floors:
             startmap - (FixedDiv(160 << 16, (j + 1) << 20) >> 12) / 2; clamped to 0..31.
"""
import math
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOOM = os.path.join(ROOT, "sw", "doom")
LIGHTLEVELS, NUMCOLORMAPS, MAXLIGHTSCALE, MAXLIGHTZ, DISTMAP = 16, 32, 48, 128, 2
VIEWWIDTH = 240


def xtoviewangle240():
    src = open(os.path.join(DOOM, "tables.c")).read()
    m = re.search(r"#if VIEWWINDOWWIDTH == 240(.*?)#elif", src, re.S)
    vals = [int(v, 0) for v in re.findall(r"0x[0-9A-Fa-f]+|\b\d+\b", m.group(1))]
    assert len(vals) == VIEWWIDTH + 1, len(vals)
    return vals


def fixed_div(a, b):
    return int(a * 65536 / b)


def main():
    ang = xtoviewangle240()
    dist = []
    for x in range(VIEWWIDTH):
        c = abs(math.cos(ang[x] * 2 * math.pi / 65536))
        v = min(int(65536 / c), 0x1FFFF)
        assert 65536 <= v < 131072, (x, v)
        dist.append(v - 65536)
    with open(os.path.join(DOOM, "r_dist240.h"), "w") as f:
        f.write("// r_dist240.h: made by tools/make_doom_tables.py. distscale for VIEWWINDOWWIDTH 240 (low 16 bits).\n")
        f.write("static const uint16_t __far distscaleTable[VIEWWINDOWWIDTH] =\n{\n")
        for i in range(0, VIEWWIDTH, 8):
            f.write("    " + ",".join("0x%04X" % v for v in dist[i:i + 8]) + ",\n")
        f.write("};\n")

    scal, zl = [], []
    for i in range(LIGHTLEVELS):
        startmap = ((LIGHTLEVELS - 1 - i) * 2) * NUMCOLORMAPS // LIGHTLEVELS
        scal.append([max(0, min(NUMCOLORMAPS - 1, startmap - j * 320 // VIEWWIDTH // DISTMAP))
                     for j in range(MAXLIGHTSCALE)])
        row = []
        for j in range(MAXLIGHTZ):
            scale = fixed_div(160 * 65536, (j + 1) << 20) >> 12
            row.append(max(0, min(NUMCOLORMAPS - 1, startmap - scale // DISTMAP)))
        zl.append(row)
    with open(os.path.join(DOOM, "r_lightt.h"), "w") as f:
        f.write("// r_lightt.h: made by tools/make_doom_tables.py. Light diminishing: colormap numbers.\n")
        f.write("#define MAXLIGHTSCALE   48\n#define LIGHTSCALESHIFT 12\n#define MAXLIGHTZ      128\n#define LIGHTZSHIFT     20\n\n")
        for name, tab, n in (("scalelightTable", scal, MAXLIGHTSCALE), ("zlightTable", zl, MAXLIGHTZ)):
            f.write("static const uint8_t __far %s[16][%d] =\n{\n" % (name, n))
            for row in tab:
                f.write("    {" + ",".join(str(v) for v in row) + "},\n")
            f.write("};\n\n")
    print("distscale 240: %04X .. %04X; light tables 16x48 and 16x128" % (min(dist), max(dist)))

    # AdLib music (i_adlib.c): F-number and block of each MIDI note at the OPL2's 49,716 Hz, and the extra
    # attenuation (0.75 dB steps, as the OPL total level) for MIDI volume v: 40 log10(v / 127) dB.
    notes = []
    for n in range(128):
        hz = 440 * 2 ** ((n - 69) / 12)
        for blk in range(8):
            f = round(hz * (1 << (20 - blk)) / 49716)
            if f < 1024:
                break
        notes.append((blk << 10) | min(f, 1023))
    att = [63] + [min(63, round(-40 * math.log10(v / 127) / 0.75)) for v in range(1, 128)]
    with open(os.path.join(DOOM, "i_adlibt.h"), "w") as f:
        f.write("// i_adlibt.h: made by tools/make_doom_tables.py. AdLib music tables for i_adlib.c.\n")
        f.write("// noteTable[n] = (block << 10) | F-number of MIDI note n; volumeAtten[v] = 0.75 dB steps for volume v.\n")
        for name, tab, typ in (("noteTable", notes, "uint16_t"), ("volumeAtten", att, "uint8_t")):
            f.write("static const %s __far %s[128] =\n{\n" % (typ, name))
            for i in range(0, 128, 16):
                f.write("    " + ",".join(str(v) for v in tab[i:i + 16]) + ",\n")
            f.write("};\n\n")


if __name__ == "__main__":
    main()
