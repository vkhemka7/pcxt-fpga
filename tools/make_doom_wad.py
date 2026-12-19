#!/usr/bin/env python3
"""Make DOOMPX.WAD for our Doom8088 build (sw/doom, bpcxt.sh): Doom8088's DOOM1.WAD plus what textured floors
need, taken from the shareware DOOM1.WAD v1.9 (freely distributable, id Software).

  python3 tools/make_doom_wad.py DOOM8088_DOOM1.WAD SHAREWARE_doom1.wad [-o DOOMPX.WAD]

- E1M1-E1M9 SECTORS: Doom8088 stores each sector in 12 bytes with a floor colour instead of a flat name
  (it draws floors in one colour). The textured build reads the original 24-byte records with flat names.
  Each record is checked against Doom8088's (heights, light, special, tag must match) before it is used.
- The flats the E1 maps use, between F_START and F_END (64x64 raw floor and ceiling textures, 4 KB each).
- GENMIDI (Doom's OPL instrument bank) and the songs D_* (MUS), for AdLib music.
Every other lump is Doom8088's, unchanged. Doom8088's WAD layout: 12-byte header (IWAD, int16 lump count,
int16 0, int32 directory offset) and 16-byte directory entries (int32 offset, uint16 size, int16 0, name).
"""
import argparse
import os
import struct
import sys


def read_doom8088(path):
    d = open(path, "rb").read()
    n, _, ofs = struct.unpack("<hhi", d[4:12])
    lumps = []
    for i in range(n):
        pos, size, _, name = struct.unpack("<iHh8s", d[ofs + 16 * i:ofs + 16 * i + 16])
        lumps.append([name.rstrip(b"\0").decode(), d[pos:pos + size]])
    return d[:4], lumps


def read_vanilla(path):
    d = open(path, "rb").read()
    n, ofs = struct.unpack("<ii", d[4:12])
    lumps = []
    for i in range(n):
        pos, size, name = struct.unpack("<ii8s", d[ofs + 16 * i:ofs + 16 * i + 16])
        lumps.append([name.rstrip(b"\0").decode(), d[pos:pos + size]])
    return lumps


def write_doom8088(path, ident, lumps):
    data = bytearray()
    dirs = []
    pos = 12
    for name, blob in lumps:
        assert len(blob) < 65536, name
        dirs.append(struct.pack("<iHh8s", pos + len(data), len(blob), 0, name.encode()))
        data += blob
    out = bytearray(ident + struct.pack("<hhi", len(lumps), 0, 12 + len(data))) + data + b"".join(dirs)
    open(path, "wb").write(out)
    return len(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("doom8088_wad")
    ap.add_argument("shareware_wad")
    ap.add_argument("-o", "--out", default="DOOMPX.WAD")
    a = ap.parse_args()
    ident, lumps = read_doom8088(a.doom8088_wad)
    sw = read_vanilla(a.shareware_wad)

    # SECTORS of each E1 map, after checking them field by field
    swmap = {}
    cur = None
    for name, blob in sw:
        if len(name) == 4 and name.startswith("E1M"):
            cur = name
        elif name == "SECTORS" and cur:
            swmap[cur] = blob
    cur = None
    replaced = 0
    for lump in lumps:
        name, blob = lump
        if len(name) == 4 and name.startswith("E1M"):
            cur = name
        elif name == "SECTORS" and cur:
            van = swmap[cur]
            assert len(blob) % 12 == 0 and len(van) % 26 == 0, (cur, len(blob), len(van))
            n8, nv = len(blob) // 12, len(van) // 26
            assert n8 == nv, (cur, n8, nv)
            out = bytearray()
            for i in range(nv):
                fh, ch, fp, cp, light, special, tag = struct.unpack("<hh8s8shhh", van[26 * i:26 * i + 26])
                f8, c8, fc8, cc8, l8, s8, t8 = struct.unpack("<hhhhBbh", blob[12 * i:12 * i + 12])
                assert (fh, ch, light & 0xFF, special, tag) == (f8, c8, l8, s8, t8), (cur, i)
                out += struct.pack("<hh8s8sBbh", fh, ch, fp, cp, light & 0xFF, special, tag)
            lump[1] = bytes(out)
            replaced += 1
    # the flats: only those the E1 maps use (plus the NUKAGE animation and the sky marker), in WAD order,
    # between F_START and F_END
    names = [n for n, _ in sw]
    f0, f1 = names.index("F_START"), names.index("F_END")
    used = {"F_SKY1", "NUKAGE1", "NUKAGE2", "NUKAGE3"}
    for blob in swmap.values():
        for i in range(len(blob) // 26):
            fp, cp = struct.unpack("<8s8s", blob[26 * i + 4:26 * i + 20])
            used |= {fp.rstrip(b"\0").decode(), cp.rstrip(b"\0").decode()}
    flats = [sw[f0]] + [(n, b) for n, b in sw[f0 + 1:f1] if n in used and len(b) == 4096] + [sw[f1]]
    have = {n for n, _ in lumps}
    assert "F_START" not in have
    lumps += [[n, b] for n, b in flats]
    # AdLib music (sw/doom/i_adlib.c): the OPL instrument bank and the songs (MUS format)
    music = [(n, b) for n, b in sw if n == "GENMIDI" or n.startswith("D_")]
    assert not ({n for n, _ in music} & have)
    lumps += [[n, b] for n, b in music]
    size = write_doom8088(a.out, ident, lumps)
    print("%s: %d lumps, %d bytes; %d SECTORS lumps in the original format (all fields checked), %d flat lumps, "
          "%d music lumps (%s) added" % (a.out, len(lumps), size, replaced, len(flats), len(music),
                                         " ".join(n for n, _ in music)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
