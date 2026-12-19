#!/usr/bin/env python3
"""Mac side of the PC/XT link over the Urbana board's USB-UART.

  python3 pcxt_host.py -i freedos.img           upload the floppy image (A:), the PC cold boots from it, then keyboard
  python3 pcxt_host.py -i freedos.img --hdd hdd.img   also upload a hard disk image (C:, made with make_hdd.py)
  python3 pcxt_host.py                          keyboard only
  python3 pcxt_host.py --list                   list serial ports

With no port given it talks straight to the board's FTDI chip (Urbana: FT2232H, 0403:6010, second channel)
through pyftdi, so no macOS serial driver is needed. A /dev/cu.* port can be given instead.

Keyboard: a small window opens (needs pygame); click it and type. Real key down/up events are sent,
so holding keys works (games). F12 resets the PC, F5 saves the whole PC's state, F8 loads it. Without pygame it falls back to the terminal
(keys are tapped, no holding; Ctrl-] quits).

Install once:  pip3 install pyserial pygame pyftdi     and     brew install libusb
"""

import argparse
import os
import sys
import time

try:
    import serial
    import serial.tools.list_ports
except ImportError:
    sys.exit("pyserial missing: pip3 install pyserial")

BOARD_URL = "ftdi://0x0403:0x6010/2"   # Urbana USB chip, channel B = the FPGA's UART (channel A is JTAG)
FLOPPY_SECTORS = 2880          # A: 1.44 MB floppy at device sectors 0-2879
HDD_BASE = 4096                # C: hard disk at device sectors 4096 on (disk_rom.asm)
HDD_SECTORS = 32256            # 32 cylinders x 16 heads x 63 sectors

CMD_KEY, CMD_LOAD, CMD_RESET, CMD_PING = 0x01, 0x02, 0x03, 0x04
CMD_WRITE, CMD_ZERO, CMD_BOOT = 0x05, 0x06, 0x07
CMD_SAVE, CMD_RESTORE = 0x08, 0x09                # save states (needs the 12-10 save-state bitstream)


# ------------------------------------------------------------------ link
def open_port(name, baud):
    if name.startswith("ftdi://"):
        libdirs = ["/opt/homebrew/lib", "/usr/local/lib", os.path.join(sys.prefix, "lib")]   # where libusb may live
        os.environ["DYLD_FALLBACK_LIBRARY_PATH"] = ":".join(
            libdirs + [os.environ.get("DYLD_FALLBACK_LIBRARY_PATH", "")])
        try:
            from pyftdi import serialext
        except ImportError:
            sys.exit("pyftdi missing: pip3 install pyftdi   (and brew install libusb)")
        try:
            s = serialext.serial_for_url(name, baudrate=baud, timeout=0.1)
        except Exception as e:                     # noqa: BLE001
            msg = str(e)
            if "backend" in msg.lower():
                sys.exit("libusb not found: brew install libusb   (then run again)")
            sys.exit(f"could not open the board's USB chip ({msg}).\n"
                     "Is the board plugged in, and is nothing else (Vivado hardware manager) using it right now?")
    else:
        s = serial.Serial(name, baud, timeout=0.1)
    s.reset_input_buffer()
    return s


def ping(s):
    s.reset_input_buffer()
    s.write(bytes([CMD_PING]))
    r = s.read(1)
    return r == b"P"


def _u24(n):
    return bytes([n & 0xFF, (n >> 8) & 0xFF, (n >> 16) & 0xFF])


def _reply(s, what, timeout=5):
    s.timeout = timeout
    r = s.read(3)
    s.timeout = 0.1
    if len(r) != 3:
        sys.exit(f"{what}: no answer from the board (wrong bitstream or baud rate?)")
    return r


def _runs(data, base):
    """Split an image into (sector, count, is_zero) runs so empty space is filled on the board instead of sent."""
    n = len(data) // 512
    zero = bytes(512)
    runs = []
    i = 0
    while i < n:
        z = data[i * 512:(i + 1) * 512] == zero
        j = i + 1
        while j < n and (data[j * 512:(j + 1) * 512] == zero) == z:
            j += 1
        runs.append((base + i, j - i, z))
        i = j
    return runs


def _load(path, sectors, name):
    data = open(path, "rb").read()
    if len(data) > sectors * 512:
        sys.exit(f"{name} image {path} is bigger than {sectors * 512} bytes")
    return data + bytes(sectors * 512 - len(data))       # pad: the rest of the disk is zero


def upload(s, floppy, hdd=None):
    """One batch: the floppy at sector 0, the hard disk at HDD_BASE, then boot. The PC stays in reset meanwhile."""
    parts = [(_load(floppy, FLOPPY_SECTORS, "floppy"), 0, "A:")]
    if hdd:
        parts.append((_load(hdd, HDD_SECTORS, "hard disk"), HDD_BASE, "C:"))
    runs = []
    for data, base, _ in parts:
        runs += [(sec, cnt, z, data, base) for sec, cnt, z in _runs(data, base)]
    to_send = sum(cnt for _, cnt, z, _, _ in runs if not z) * 512
    print("uploading " + " + ".join(f"{lbl} {os.path.basename(p)}" for (_, _, lbl), p in zip(parts, [floppy, hdd]))
          + f": {to_send / 1e6:.2f} MB to send (empty space is zero-filled on the board)")

    # big data runs go in 16 KB pieces, so a rare bit error only costs resending one piece
    pieces = []
    for sec, cnt, z, data, base in runs:
        if z:
            pieces.append((sec, cnt, z, data, base))
        else:
            for k in range(0, cnt, 32):
                pieces.append((sec + k, min(32, cnt - k), z, data, base))

    s.reset_input_buffer()
    t0 = time.time()
    sent = 0
    retries = 0
    for sec, cnt, z, data, base in pieces:
        for attempt in range(6):
            if z:
                s.write(bytes([CMD_ZERO]) + _u24(sec) + _u24(cnt))
                r = _reply(s, "zero fill", timeout=10)
                want = 0
            else:
                off = (sec - base) * 512
                chunk = data[off:off + cnt * 512]
                s.write(bytes([CMD_WRITE]) + _u24(sec) + _u24(cnt))
                step = 8192
                for k in range(0, len(chunk), step):
                    s.write(chunk[k:k + step])
                s.flush()
                r = _reply(s, "write")
                want = sum(chunk) & 0xFFFF
            if r[0:1] != b"D":
                print()
                sys.exit({b"T": "the board timed out waiting for data", b"E": "the board refused a step (range or overrun)"}
                         .get(r[0:1], f"unexpected answer {r!r}"))
            got = r[1] | (r[2] << 8)
            if got == want:
                break
            retries += 1                            # a bit got garbled on the line: send this piece again
        else:
            print()
            sys.exit(f"sector {sec}: checksum still wrong after 6 tries (board {got:04X}, file {want:04X})")
        if not z:
            sent += cnt * 512
            rate = sent / max(time.time() - t0, 1e-3)
            print(f"\r  {100 * sent // max(to_send, 1):3d}%  {rate / 1e3:6.1f} KB/s  resent {retries}", end="", flush=True)
    print()
    s.write(bytes([CMD_BOOT]))
    s.timeout = 3
    r = s.read(1)
    s.timeout = 0.1
    if r != b"K":
        sys.exit("the board did not confirm the boot command")
    print(f"done in {time.time() - t0:.1f} s, all checksums ok. The PC is booting.")
    return True


def send_scancode(s, code):
    s.write(bytes([CMD_KEY, code & 0xFF]))


# ------------------------------------------------------------------ keyboard: pygame window (real key down/up)
def keyboard_pygame(s):
    import pygame
    K = pygame
    xt = {
        K.K_ESCAPE: 0x01, K.K_1: 0x02, K.K_2: 0x03, K.K_3: 0x04, K.K_4: 0x05, K.K_5: 0x06, K.K_6: 0x07,
        K.K_7: 0x08, K.K_8: 0x09, K.K_9: 0x0A, K.K_0: 0x0B, K.K_MINUS: 0x0C, K.K_EQUALS: 0x0D,
        K.K_BACKSPACE: 0x0E, K.K_TAB: 0x0F,
        K.K_q: 0x10, K.K_w: 0x11, K.K_e: 0x12, K.K_r: 0x13, K.K_t: 0x14, K.K_y: 0x15, K.K_u: 0x16,
        K.K_i: 0x17, K.K_o: 0x18, K.K_p: 0x19, K.K_LEFTBRACKET: 0x1A, K.K_RIGHTBRACKET: 0x1B,
        K.K_RETURN: 0x1C, K.K_LCTRL: 0x1D, K.K_RCTRL: 0x1D,
        K.K_a: 0x1E, K.K_s: 0x1F, K.K_d: 0x20, K.K_f: 0x21, K.K_g: 0x22, K.K_h: 0x23, K.K_j: 0x24,
        K.K_k: 0x25, K.K_l: 0x26, K.K_SEMICOLON: 0x27, K.K_QUOTE: 0x28, K.K_BACKQUOTE: 0x29,
        K.K_LSHIFT: 0x2A, K.K_BACKSLASH: 0x2B,
        K.K_z: 0x2C, K.K_x: 0x2D, K.K_c: 0x2E, K.K_v: 0x2F, K.K_b: 0x30, K.K_n: 0x31, K.K_m: 0x32,
        K.K_COMMA: 0x33, K.K_PERIOD: 0x34, K.K_SLASH: 0x35, K.K_RSHIFT: 0x36,
        K.K_LALT: 0x38, K.K_RALT: 0x38, K.K_SPACE: 0x39, K.K_CAPSLOCK: 0x3A,
        K.K_F1: 0x3B, K.K_F2: 0x3C, K.K_F3: 0x3D, K.K_F4: 0x3E, K.K_F5: 0x3F,
        K.K_F6: 0x40, K.K_F7: 0x41, K.K_F8: 0x42, K.K_F9: 0x43, K.K_F10: 0x44,
        K.K_HOME: 0x47, K.K_UP: 0x48, K.K_PAGEUP: 0x49, K.K_LEFT: 0x4B, K.K_RIGHT: 0x4D,
        K.K_END: 0x4F, K.K_DOWN: 0x50, K.K_PAGEDOWN: 0x51, K.K_INSERT: 0x52, K.K_DELETE: 0x53,
        K.K_F11: 0x57,
    }
    for name, code in (("K_NUMLOCK", 0x45), ("K_NUMLOCKCLEAR", 0x45), ("K_SCROLLOCK", 0x46), ("K_SCROLLLOCK", 0x46)):
        if hasattr(K, name):
            xt[getattr(K, name)] = code
    focus_lost = getattr(pygame, "WINDOWFOCUSLOST", None)

    pygame.init()
    screen = pygame.display.set_mode((560, 120))
    pygame.display.set_caption("PC/XT keyboard - click here and type")
    font = pygame.font.SysFont("menlo", 16)
    lines = ["Typing goes to the FPGA PC.", "Keys can be held (games).",
             "F5 = save state   F8 = load state   F12 = reset"]
    screen.fill((0, 0, 120))
    for i, t in enumerate(lines):
        screen.blit(font.render(t, True, (200, 200, 255)), (12, 12 + 30 * i))
    pygame.display.flip()

    held = set()
    while True:
        ev = pygame.event.wait()
        if ev.type == pygame.QUIT:
            break
        if ev.type in (pygame.KEYDOWN, pygame.KEYUP):
            c = xt.get(ev.key)
            print(f"{'down' if ev.type == pygame.KEYDOWN else 'up  '} {pygame.key.name(ev.key):12s} "
                  f"-> {('%02X' % (c if ev.type == pygame.KEYDOWN else c | 0x80)) if c is not None else 'not mapped'}")
        if ev.type == pygame.KEYDOWN:
            if ev.key == K.K_F12:
                s.write(bytes([CMD_RESET]))
                print("PC reset")
                continue
            if ev.key == K.K_F5:
                s.write(bytes([CMD_SAVE]))
                print("save state")
                continue
            if ev.key == K.K_F8:
                s.write(bytes([CMD_RESTORE]))
                print("load state")
                continue
            code = xt.get(ev.key)
            if code is not None and ev.key not in held:
                held.add(ev.key)
                send_scancode(s, code)
        elif ev.type == pygame.KEYUP:
            code = xt.get(ev.key)
            if code is not None and ev.key in held:
                held.discard(ev.key)
                send_scancode(s, code | 0x80)
        elif focus_lost is not None and ev.type == focus_lost:
            for k in list(held):                 # release everything so nothing sticks down
                send_scancode(s, xt[k] | 0x80)
            held.clear()
    pygame.quit()


# ------------------------------------------------------------------ keyboard: terminal fallback (taps only)
def keyboard_terminal(s):
    import termios
    import tty
    base = {}
    row = "1234567890-="
    for i, c in enumerate(row):
        base[c] = (0x02 + i, False)
    for i, c in enumerate("!@#$%^&*()_+"):
        base[c] = (0x02 + i, True)
    for start, letters in ((0x10, "qwertyuiop"), (0x1E, "asdfghjkl"), (0x2C, "zxcvbnm")):
        for i, c in enumerate(letters):
            base[c] = (start + i, False)
            base[c.upper()] = (start + i, True)
    for c, code, sh in (("[", 0x1A, 0), ("]", 0x1B, 0), ("{", 0x1A, 1), ("}", 0x1B, 1), (";", 0x27, 0), (":", 0x27, 1),
                        ("'", 0x28, 0), ('"', 0x28, 1), ("`", 0x29, 0), ("~", 0x29, 1), ("\\", 0x2B, 0), ("|", 0x2B, 1),
                        (",", 0x33, 0), ("<", 0x33, 1), (".", 0x34, 0), (">", 0x34, 1), ("/", 0x35, 0), ("?", 0x35, 1),
                        (" ", 0x39, 0), ("\r", 0x1C, 0), ("\n", 0x1C, 0), ("\t", 0x0F, 0), ("\x7f", 0x0E, 0), ("\x08", 0x0E, 0)):
        base[c] = (code, bool(sh))
    arrows = {"A": 0x48, "B": 0x50, "C": 0x4D, "D": 0x4B}

    def tap(code, shift=False, ctrl=False):
        if ctrl:
            send_scancode(s, 0x1D)
        if shift:
            send_scancode(s, 0x2A)
        send_scancode(s, code)
        send_scancode(s, code | 0x80)
        if shift:
            send_scancode(s, 0xAA)
        if ctrl:
            send_scancode(s, 0x9D)

    print("terminal keyboard (no key holding). Ctrl-] quits, Esc twice = Esc key.")
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        while True:
            ch = os.read(fd, 1).decode(errors="ignore")
            if ch == "\x1d":
                break
            if ch == "\x1b":
                nxt = os.read(fd, 1).decode(errors="ignore")
                if nxt == "[":
                    a = os.read(fd, 1).decode(errors="ignore")
                    if a in arrows:
                        tap(arrows[a])
                else:
                    tap(0x01)
                continue
            if ch in base:
                code, sh = base[ch]
                tap(code, sh)
            elif "\x01" <= ch <= "\x1a":              # Ctrl+letter
                letter = chr(ord(ch) + 96)
                if letter in base:
                    tap(base[letter][0], ctrl=True)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


# ------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(description="Upload a disk image to the FPGA PC and type into it.")
    ap.add_argument("port", nargs="?", default=BOARD_URL,
                    help=f"default {BOARD_URL} (the board's FTDI chip directly), or a /dev/cu.* port")
    ap.add_argument("--list", action="store_true", help="list serial ports and exit")
    ap.add_argument("-i", "--image", help="floppy image for A: (e.g. the FreeDOS 1.44 MB boot floppy)")
    ap.add_argument("--hdd", help="hard disk image for C: (make it with make_hdd.py); needs -i too")
    ap.add_argument("-b", "--baud", type=int, default=921600, help="must match the FPGA build (default 921600)")
    ap.add_argument("--no-keys", action="store_true", help="upload only, no keyboard")
    ap.add_argument("--terminal", action="store_true", help="use the terminal keyboard even if pygame is installed")
    a = ap.parse_args()

    if a.list:
        print("serial ports:")
        for p in serial.tools.list_ports.comports():
            print(f"  {p.device:40s} {p.description}")
        print(f"(with no port given the script uses {BOARD_URL})")
        return

    s = open_port(a.port, a.baud)
    if ping(s):
        print("board answered")
    else:
        print("no answer to ping: wrong port, wrong baud, or the board isn't running the UART bitstream")
        if a.image:
            return

    if a.hdd and not a.image:
        sys.exit("--hdd needs -i too: the PC boots from the floppy and sees the hard disk as C:")
    if a.image and not upload(s, a.image, a.hdd):
        return
    if a.no_keys:
        return
    if not a.terminal:
        try:
            import pygame  # noqa: F401
            keyboard_pygame(s)
            return
        except ImportError:
            print("pygame not installed (pip3 install pygame): using the terminal keyboard")
    keyboard_terminal(s)


if __name__ == "__main__":
    main()
