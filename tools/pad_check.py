#!/usr/bin/env python3
"""Check a PlayStation controller and our controller-to-keys mapping on the Mac, without the board.

  pip3 install hidapi            (once)
  python3 tools/pad_check.py     plug the DualSense (or DualShock 4) into the Mac by USB cable first
  python3 tools/pad_check.py --raw    also dump each report's first 16 bytes

The mapping is the MicroBlaze's own C code (sw/pad_map.c), compiled here and loaded with ctypes, so
what this prints is what the board will send to the PC: buttons and sticks as they change, then the
keyboard keys and the XT scancodes (make / break) that hid_to_xt.sv will produce. Ctrl-C quits.

Use a cable: over Bluetooth macOS gets a different, short report until a game asks for the full one.
"""
import argparse
import ctypes
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PAD_MAP_C = os.path.join(HERE, "..", "sw", "pad_map.c")

BUTTONS = ["Square", "Cross", "Circle", "Triangle", "L1", "R1", "L2", "R2",
           "Create", "Options", "L3", "R3", "PS", "Touchpad", "Mic"]
HAT = ["up", "up-right", "right", "down-right", "down", "down-left", "left", "up-left"]

# HID usage -> (name, XT set 1 make code), for the keys pad_map.c can press
KEYS = {0x28: ("Enter", 0x1C), 0x29: ("Esc", 0x01), 0x2B: ("Tab", 0x0F), 0x2C: ("Space", 0x39),
        0x2F: ("[", 0x1A), 0x30: ("]", 0x1B), 0x36: (",", 0x33), 0x37: (".", 0x34), 0x1C: ("Y", 0x15),
        0x4F: ("Right", 0x4D), 0x50: ("Left", 0x4B), 0x51: ("Down", 0x50), 0x52: ("Up", 0x48)}
MODS = [(0x01, "Ctrl", 0x1D), (0x02, "Shift", 0x2A), (0x04, "Alt", 0x38)]


class PadState(ctypes.Structure):
    _fields_ = [("lx", ctypes.c_ubyte), ("ly", ctypes.c_ubyte), ("rx", ctypes.c_ubyte), ("ry", ctypes.c_ubyte),
                ("l2", ctypes.c_ubyte), ("r2", ctypes.c_ubyte), ("hat", ctypes.c_ubyte), ("btn", ctypes.c_ushort)]


def load_pad_map():
    out = os.path.join(tempfile.mkdtemp(prefix="pad_map_"), "libpadmap.dylib")
    r = subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-o", out, PAD_MAP_C], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("could not compile sw/pad_map.c (are the Xcode command line tools installed?):\n" + r.stderr)
    lib = ctypes.CDLL(out)
    lib.pad_kind.argtypes = [ctypes.c_uint, ctypes.c_uint]
    lib.pad_parse.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_ubyte), ctypes.c_int, ctypes.POINTER(PadState)]
    lib.pad_to_keys.argtypes = [ctypes.POINTER(PadState), ctypes.POINTER(ctypes.c_ubyte), ctypes.POINTER(ctypes.c_ubyte)]
    lib.pad_map_reset.argtypes = []
    return lib


def find_pad(hid, lib):
    for d in hid.enumerate(0x054C, 0):
        kind = lib.pad_kind(d["vendor_id"], d["product_id"])
        if kind and d.get("usage_page", 1) == 1:
            return d, kind
    return None, 0


def xt_bytes(old_mods, old_keys, mods, keys):
    """The scancodes hid_to_xt.sv sends for this report change: modifiers, then breaks, then makes."""
    out = []
    for bit, name, code in MODS:
        if (mods ^ old_mods) & bit:
            out.append((code | (0 if mods & bit else 0x80), name))
    for k in old_keys:
        if k and k not in keys:
            out.append((KEYS[k][1] | 0x80, KEYS[k][0]))
    for k in keys:
        if k and k not in old_keys:
            out.append((KEYS[k][1], KEYS[k][0]))
    return out


def describe_keys(mods, keys):
    names = [n for b, n, _ in MODS if mods & b] + [KEYS[k][0] for k in keys if k]
    return " + ".join(names) if names else "(none)"


def main():
    ap = argparse.ArgumentParser(description="Test a PlayStation controller and the Doom key mapping on the Mac.")
    ap.add_argument("--raw", action="store_true", help="dump the first 16 bytes of every report")
    a = ap.parse_args()
    try:
        import hid
    except ImportError:
        sys.exit("hidapi missing: pip3 install hidapi")
    lib = load_pad_map()

    print("looking for a DualSense / DualShock 4 (plug it in by USB cable) ...")
    while True:
        info, kind = find_pad(hid, lib)
        if info:
            break
        time.sleep(0.5)
    name = {1: "DualSense", 2: "DualShock 4"}[kind]
    print(f"found {name}: {info.get('product_string')!r} {info['vendor_id']:04X}:{info['product_id']:04X} "
          f"interface {info.get('interface_number')}")

    dev = hid.device()
    dev.open_path(info["path"])
    st, last = PadState(), None
    mods_c, keys_c = ctypes.c_ubyte(0), (ctypes.c_ubyte * 6)()
    cur_mods, cur_keys = 0, [0] * 6
    shown_axes = None
    warned = False
    try:
        while True:
            try:
                data = dev.read(64, timeout_ms=500)
            except (OSError, ValueError) as e:
                print(f"\ncontroller gone ({e}): the board releases every key here")
                break
            if not data:
                continue
            if a.raw:
                print("\rraw " + " ".join(f"{b:02X}" for b in data[:16]))
            buf = (ctypes.c_ubyte * len(data))(*data)
            if not lib.pad_parse(kind, buf, len(data), ctypes.byref(st)):
                if not warned:
                    print(f"\rreport {data[0]:02X}h, {len(data)} bytes: not understood (Bluetooth? use a cable)")
                    warned = True
                continue
            if data[0] == 0x01 and len(data) < 64 and not warned:
                print("\rshort report: this looks like Bluetooth, and the board will see the USB report. Use a cable.")
                warned = True
            now = (st.btn, st.hat)
            if last is not None:
                changed = st.btn ^ last[0]
                for i, n in enumerate(BUTTONS):
                    if changed & (1 << i):
                        print(f"\r{n:9s} {'down' if st.btn & (1 << i) else 'up'}          ")
                if st.hat != last[1]:
                    print(f"\rD-pad     {HAT[st.hat] if st.hat < 8 else 'released'}          ")
            last = now
            axes = (st.lx, st.ly, st.rx, st.ry, st.l2, st.r2)
            if shown_axes is None or max(abs(x - y) for x, y in zip(axes, shown_axes)) >= 8:
                shown_axes = axes
                print(f"\rleft {st.lx:3d},{st.ly:3d}  right {st.rx:3d},{st.ry:3d}  L2 {st.l2:3d}  R2 {st.r2:3d}  ",
                      end="", flush=True)
            lib.pad_to_keys(ctypes.byref(st), ctypes.byref(mods_c), keys_c)
            mods, keys = mods_c.value, list(keys_c)
            if mods != cur_mods or keys != cur_keys:
                codes = xt_bytes(cur_mods, cur_keys, mods, keys)
                print("\r  keys: " + describe_keys(mods, keys).ljust(30) + "XT: " +
                      " ".join(f"{c:02X}({'break ' if c & 0x80 else ''}{n})" for c, n in codes))
                cur_mods, cur_keys = mods, keys
    except KeyboardInterrupt:
        print()
    finally:
        dev.close()


if __name__ == "__main__":
    main()
