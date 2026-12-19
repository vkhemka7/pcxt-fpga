#!/usr/bin/env python3
"""Turn SHOTnnnn.RAW frames from our Doom build (option -shot n1 n2 ...) into PNGs, and run it in DOSBox.

  python3 tools/doom_shots.py SHOT0100.RAW ... [--out dir]       convert (768 palette bytes, 240x160 pixels)
  python3 tools/doom_shots.py --run DOSBOX EXE WAD DIR --shots 100,400 [--args "..."]   run headless, convert
"""
import argparse
import os
import shutil
import subprocess
import time

W, H = 240, 160
TIMEOUT = int(os.environ.get("DOOM_TIMEOUT", "300"))


def convert(path, out):
    from PIL import Image
    d = open(path, "rb").read()
    pal = d[:768]
    px = d[768:768 + W * H]
    img = Image.new("RGB", (W, H))
    img.putdata([tuple(pal[3 * p + c] * 255 // 63 for c in range(3)) for p in px])
    img = img.resize((W * 3, H * 3), Image.NEAREST)
    dst = os.path.join(out, os.path.basename(path).replace(".RAW", ".png"))
    img.save(dst)
    return dst


def run(dosbox, exe, wad, wd, shots, extra):
    os.makedirs(wd, exist_ok=True)
    for f in os.listdir(wd):
        if f.startswith("SHOT"):
            os.remove(os.path.join(wd, f))
    shutil.copy(exe, os.path.join(wd, "DOOMT.EXE"))
    shutil.copy(wad, os.path.join(wd, os.path.basename(wad).upper()))
    conf = os.path.join(wd, "t.conf")
    open(conf, "w").write("[dosbox]\nmachine = svga_paradise\n[cpu]\ncputype = 286\ncpu_cycles = max\n"
                          "[mixer]\nnosound = true\n")
    cmd = "DOOMT.EXE -timedemo demo3 -shot %s %s > OUT.TXT" % (" ".join(str(s) for s in shots), extra)
    env = dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    p = subprocess.Popen([dosbox, "--noprimaryconf", "--nolocalconf", "--conf", conf, "-c", "mount c .", "-c", "c:",
                          "-c", cmd, "-c", "exit"], cwd=wd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    t0 = time.time()
    while p.poll() is None and time.time() - t0 < TIMEOUT:
        time.sleep(1)
    if p.poll() is None:
        p.kill()
        print("DOSBox timed out")
    out = open(os.path.join(wd, "OUT.TXT"), errors="replace").read().replace("\r", "") if os.path.exists(os.path.join(wd, "OUT.TXT")) else ""
    print("\n".join(out.strip().splitlines()[-3:]))
    return sorted(os.path.join(wd, f) for f in os.listdir(wd) if f.startswith("SHOT") and f.endswith(".RAW"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="*")
    ap.add_argument("--run", nargs=4, metavar=("DOSBOX", "EXE", "WAD", "DIR"))
    ap.add_argument("--shots", default="100,400,800,1200")
    ap.add_argument("--args", default="")
    ap.add_argument("--out", default=".")
    a = ap.parse_args()
    files = a.files
    if a.run:
        files = run(*a.run, [int(x) for x in a.shots.split(",")], a.args)
    os.makedirs(a.out, exist_ok=True)
    for f in files:
        print(convert(f, a.out))


if __name__ == "__main__":
    main()
