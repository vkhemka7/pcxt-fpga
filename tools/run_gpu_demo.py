#!/usr/bin/env python3
"""Run a DOS .COM program that uses the polygon GPU on the Python CPU model and GPU model, save frames.

  python3 tools/run_gpu_demo.py disk/dos_tests/GPUCUBE.COM [--frames 32] [--out docs/gpu_frames]

The CPU is tools/cpu8088_model.py (the mirror of our 8088), with the same one wait clock on memory reads
as xt_bus.sv. The program is loaded at 1000:0100 like DOS would. BIOS/DOS calls are stubs: INT 10h does
nothing, INT 16h says "no key", INT 21h halts (the program exiting). Port writes to 2C0h-2CFh go to the
GPU model (tools/gpu_model.py, Gpu), writes to 3C8h/3C9h set the palette. Each flip is one frame; the
front bank is saved as a PNG (doubled to 640x400) for the frames asked for, plus a contact sheet.

The GPU model is infinitely fast here, so the CPU clock counts are the CPU's share of a frame only;
the GPU's own time per frame is estimated separately from the model's clock count.
Multiply and divide take 1 clock in the CPU model but about 20 in the RTL, so the real CPU is slower.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpu8088_model as CM                          # noqa: E402
import gpu_model as GM                              # noqa: E402

LOAD_SEG = 0x1000
STUB_SEG = 0x0050


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("com")
    ap.add_argument("--frames", type=int, default=32)
    ap.add_argument("--save", default="1,2,8,16,24,32", help="frame numbers to save as PNG")
    ap.add_argument("--out", default="docs/gpu_frames")
    ap.add_argument("--max-clocks", type=int, default=50_000_000)
    a = ap.parse_args()

    mem = bytearray(1 << 20)
    prog = open(a.com, "rb").read()
    base = LOAD_SEG * 16
    mem[base + 0x100:base + 0x100 + len(prog)] = prog
    mem[base:base + 2] = b"\xCD\x20"                # PSP: INT 20h at offset 0
    stubs = {
        0x10: b"\xCF",                              # INT 10h: IRET
        0x16: bytes.fromhex("558BEC834E06405DCF"),  # INT 16h: push bp; mov bp,sp; or word [bp+6],40h (ZF: no key); pop bp; iret
        0x20: b"\xF4",                              # INT 20h: HLT (exit)
        0x21: b"\xF4",                              # INT 21h: HLT (exit)
    }
    for k, (vec, code) in enumerate(sorted(stubs.items())):
        off = k * 16
        mem[STUB_SEG * 16 + off:STUB_SEG * 16 + off + len(code)] = code
        mem[vec * 4:vec * 4 + 4] = bytes([off & 0xFF, off >> 8, STUB_SEG & 0xFF, STUB_SEG >> 8])

    cpu = CM.Cpu(bus_gap=1)
    cpu.load([0, 0, 0, 0, 0xFFFE, 0, 0, 0], [LOAD_SEG, LOAD_SEG, LOAD_SEG, LOAD_SEG], 0x100, 0x0200)

    g = GM.Gpu()
    pal = [(0, 0, 0)] * 256
    pal_idx, pal_comp, pal_rgb = 0, 0, [0, 0, 0]
    lo = 0
    saves = {int(x) for x in a.save.split(",") if x}
    frames, last_front, frame_start = 0, g.front_b, 0
    shots, frame_clocks, gpu_clocks, gpu_last = [], [], [], 0
    rd_wait = 0
    clocks = 0

    def snapshot(n):
        from PIL import Image
        bank = g.b if g.front_b else g.a
        img = Image.new("RGB", (320, 200))
        img.putdata([tuple(c * 255 // 63 for c in pal[p]) for p in bank])
        return img.resize((640, 400), Image.NEAREST)

    while clocks < a.max_clocks and frames < a.frames:
        addr, rd, wr, io, inta, wdata = cpu.bus_out()
        mem_rd = rd and not io
        ready = int((not mem_rd) or rd_wait)
        rd_wait = int(mem_rd and not rd_wait)
        rdata = 0xFF
        port = addr & 0x3FF
        if rd and ready:
            if not io:
                rdata = mem[addr]
            elif 0x2C0 <= port <= 0x2CF:
                g.run()
                if port == 0x2C2:
                    rdata = 0x24 | (g.front_b << 4)    # idle, FIFO empty and half free (the model is instant)
                elif port == 0x2C4:
                    rdata = g.on
        if wr and ready:
            if not io:
                mem[addr] = wdata
            elif port == 0x2C0:
                lo = wdata
            elif port == 0x2C1:
                g.push(lo | (wdata << 8))
                g.run()
                if g.front_b != last_front:            # a flip: one finished frame
                    last_front = g.front_b
                    frames += 1
                    frame_clocks.append(clocks - frame_start)
                    frame_start = clocks
                    gpu_clocks.append(g.clocks - gpu_last)
                    gpu_last = g.clocks
                    if frames in saves:
                        shots.append((frames, snapshot(frames)))
            elif port == 0x2C4:
                g.on = wdata & 1
            elif port == 0x3C8:
                pal_idx, pal_comp = wdata, 0
            elif port == 0x3C9:
                pal_rgb[pal_comp] = wdata & 0x3F
                pal_comp += 1
                if pal_comp == 3:
                    pal[pal_idx] = tuple(pal_rgb)
                    pal_idx, pal_comp = (pal_idx + 1) & 0xFF, 0
        cpu.clock(lambda ad, i, t: rdata, lambda ad, i, d: None, ready=ready)
        clocks += 1
        if cpu.r.state == CM.S_HALT:
            break

    os.makedirs(a.out, exist_ok=True)
    for n, img in shots:
        img.save(os.path.join(a.out, "frame_%02d.png" % n))
    if shots:
        from PIL import Image
        sheet = Image.new("RGB", (320 * len(shots), 200))
        for k, (n, img) in enumerate(shots):
            sheet.paste(img.resize((320, 200), Image.NEAREST), (320 * k, 0))
        sheet.save(os.path.join(a.out, "sheet.png"))
    print("%d frames in %d CPU clocks; GPU picture %s" % (frames, clocks, "on" if g.on else "off"))
    if frame_clocks:
        steady = frame_clocks[1:] or frame_clocks
        avg = sum(steady) / len(steady)
        print("CPU clocks per frame: %.0f average (%.1f frames/s of CPU work at 25 MHz, before the multiply/divide correction)"
              % (avg, 25e6 / avg))
    if gpu_clocks:
        ga = sum(gpu_clocks) / len(gpu_clocks)
        print("GPU clocks per frame (model estimate): %.0f = %.1f ms at 25 MHz" % (ga, ga / 25e3))
    print("triangles sent to the rasteriser: %d" % g.tris)
    print("saved:", ", ".join("frame_%02d.png" % n for n, _ in shots), "and sheet.png in", a.out)
    return 0 if frames else 1


if __name__ == "__main__":
    sys.exit(main())
