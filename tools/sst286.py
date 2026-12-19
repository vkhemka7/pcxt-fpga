#!/usr/bin/env python3
"""SingleStepTests/80286 real-mode tests for our CPU's 80186/80286 instructions (CPU186 = 1).

  python3 tools/sst286.py run [names] [-n N] [-v K]     run the tests on the Python model (tools/cpu8088_model.py)
  python3 tools/sst286.py vec [names] [-n N]            write tb/vectors/286/<name>.vec and tb/vectors/286/all.lst

Names are the suite's file names without .MOO.gz (60, 6B, C0.4, C8, ...); default: every file in
third_party/sst286/v1_real_mode (the instructions the 8088 does not have). The .MOO.gz files are read with the
suite's own parser (third_party/sst286/tools/moo2json.py).

The tests were recorded on a real 80286. Our CPU is an 8088 with the 186/286 instructions added, so a few
things are translated, and tests our CPU cannot match are left out and counted:
  - the 286 has 24 address lines; addresses are wrapped to 20 bits as on the 8088. A test whose bytes then
    land on the same address is left out ("wrap").
  - final IP: the suite's IP is after its terminating HALT, so 1 is subtracted.
  - FLAGS bits 12-15 read 0 on the 286 in real mode and 1 on the 8088, so they are not compared, in the
    registers or in the flags word an exception pushes; nor are the flags the suite's metadata calls undefined.
  - exceptions: 5 (BOUND out of range) and 6 (invalid opcode: BOUND with a register operand) are kept; any other
    (13: a word access at offset FFFFh, or an instruction longer than 10 bytes) is the 286's protection
    behaviour, which the 8088 does not have, and is left out ("exc13").
  - tests listed in the suite's revocation_list.txt are left out.

Vector format: as tools/sst2vec.py (tb/tb_cpu_sst.sv reads both).
"""
import argparse
import gzip
import importlib.util
import json
import multiprocessing
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sst_common as C  # noqa: E402

SUITE = os.path.join(C.ROOT, "third_party", "sst286")
SRC = os.path.join(SUITE, "v1_real_mode")
MAX_RAM = 1024                                      # must match MAX_RAM in tb_cpu_sst.sv
CMP_FLAGS = 0x0FD5                                  # flag bits the 8088 has: CF PF AF ZF SF TF IF DF OF


def _moo():
    spec = importlib.util.spec_from_file_location("moo2json", os.path.join(SUITE, "tools", "moo2json.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def list_names():
    return sorted(f[:-7] for f in os.listdir(SRC) if f.endswith(".MOO.gz"))


def load(name):
    import contextlib
    import io
    with gzip.open(os.path.join(SRC, name + ".MOO.gz"), "rb") as f:
        with contextlib.redirect_stdout(io.StringIO()):      # the parser prints a line per file
            _, tests = _moo().parse_moo_bytes(f.read())
    return tests


def metadata():
    with open(os.path.join(SRC, "metadata.json")) as f:
        return json.load(f)


def revoked():
    with open(os.path.join(SUITE, "revocation_list.txt")) as f:
        return {ln.strip() for ln in f if ln.strip() and not ln.startswith("#")}


def flag_mask(meta, name):
    op, _, reg = name.partition(".")
    e = meta["opcodes"].get(op, {})
    if reg and "reg" in e:
        e = e["reg"].get(reg, {})
    return e.get("flags-mask", 0xFFFF) & CMP_FLAGS


def translate(t, mask):
    """Our version of a test: (initial regs, initial ram, expected regs, expected ram {addr: (val, mask)}),
    or a string saying why it is left out."""
    exc = t.get("exception")
    if exc and exc["number"] not in (5, 6):
        return "exc%d" % exc["number"]
    ini, fin = t["initial"], t["final"]
    origin = {}                                     # 20-bit address -> the 24-bit address it came from
    for a, _ in list(ini["ram"]) + list(fin["ram"]):
        w = a & 0xFFFFF
        if origin.setdefault(w, a) != a:
            return "wrap"
    iram = {a & 0xFFFFF: v for a, v in ini["ram"]}
    regs = dict(ini["regs"])
    regs.update(fin["regs"])
    regs["ip"] = (regs["ip"] - 1) & 0xFFFF
    eram = {a: (v, 0xFF) for a, v in iram.items()}
    for a, v in fin["ram"]:
        eram[a & 0xFFFFF] = (v, 0xFF)
    if exc:                                         # the flags word the exception pushed
        fa = exc["flag_address"]
        lo, hi = fa & 0xFFFFF, (fa + 1) & 0xFFFFF
        if lo in eram:
            eram[lo] = (eram[lo][0], mask & 0xFF)
        if hi in eram:
            eram[hi] = (eram[hi][0], (mask >> 8) & 0x0F)
    if len(iram) > MAX_RAM or len(eram) > MAX_RAM:
        return "size"
    return ini["regs"], iram, regs, eram


def prepare(name, limit):
    meta = metadata()
    mask = flag_mask(meta, name)
    bad = revoked()
    out, skipped = [], {}
    for t in load(name):
        if limit and len(out) >= limit:
            break
        if t.get("hash") in bad:
            skipped["revoked"] = skipped.get("revoked", 0) + 1
            continue
        x = translate(t, mask)
        if isinstance(x, str):
            skipped[x] = skipped.get(x, 0) + 1
            continue
        out.append((t, x))
    return mask, out, skipped


# ---------------------------------------------------------------- model run
def run_one(cpu, M, x, mask):
    iregs, iram, eregs, eram = x
    mem = dict(iram)
    notes = []

    def bus_read(addr, io, inta):
        if io:
            return 0xFF
        if addr not in mem:
            notes.append("read of unlisted %05X" % addr)
            return 0
        return mem[addr]

    def bus_write(addr, io, data):
        if not io:
            mem[addr] = data

    cpu.load([iregs[n] for n in C.GPR_NAMES], [iregs[n] for n in C.SREG_NAMES], iregs["ip"], iregs["flags"])
    cpu.clock(bus_read, bus_write, dbg_hold=0)
    n = 0
    while cpu.r.state not in (M.S_NEXT, M.S_HALT):
        cpu.clock(bus_read, bus_write, dbg_hold=1)
        n += 1
        if n > 400000:
            return ["timeout"]
    got = dict(zip(C.GPR_NAMES, cpu.gpr))
    got.update(zip(C.SREG_NAMES, cpu.sreg))
    got["ip"] = cpu.ip
    errs = ["%s=%04X exp %04X" % (k, got[k], eregs[k]) for k in C.GPR_NAMES + C.SREG_NAMES + ["ip"]
            if got[k] != eregs[k]]
    if (cpu.flags ^ eregs["flags"]) & mask:
        errs.append("flags=%04X exp %04X (mask %04X)" % (cpu.flags, eregs["flags"], mask))
    for a, (v, m) in eram.items():
        if a not in mem or (mem[a] ^ v) & m:
            errs.append("mem[%05X]=%02X exp %02X" % (a, mem.get(a, -1) & 0xFF, v))
    for a in mem:
        if a not in eram:
            errs.append("stray write mem[%05X]=%02X" % (a, mem[a]))
    return errs + (notes if errs else [])


def run_file(args):
    name, limit, verbose = args
    import cpu8088_model as M
    mask, tests, skipped = prepare(name, limit)
    cpu = M.Cpu(bus_gap=1, c186=1)
    fails, lines = 0, []
    for t, x in tests:
        errs = run_one(cpu, M, x, mask)
        if errs:
            fails += 1
            if len(lines) < verbose:
                lines.append("  [%s #%d] %s | %s | %s" % (name, t["idx"], t["name"],
                                                       " ".join("%02X" % b for b in t["bytes"]), "; ".join(errs[:6])))
    return name, len(tests), fails, skipped, lines


# ---------------------------------------------------------------- vectors
def write_vec(args):
    name, limit, out_dir = args
    mask, tests, skipped = prepare(name, limit)
    out = ["%x" % len(tests)]
    for t, (iregs, iram, eregs, eram) in tests:
        out.append("%x %04x %x %x" % (t["idx"], mask, len(iram), len(eram)))
        out.append(" ".join("%04x" % iregs[n] for n in C.STATE_NAMES))
        out.append(" ".join("%04x" % eregs[n] for n in C.STATE_NAMES))
        out += ["%05x %02x" % (a, v) for a, v in iram.items()]
        out += ["%05x %02x %02x" % (a, v, m) for a, (v, m) in eram.items()]
    with open(os.path.join(out_dir, name + ".vec"), "w") as f:
        f.write("\n".join(out) + "\n")
    return name, len(tests), skipped


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=("run", "vec"))
    ap.add_argument("names", nargs="*")
    ap.add_argument("-n", type=int, default=0, help="tests per file (0 = all)")
    ap.add_argument("-v", type=int, default=5, help="failures shown per file")
    ap.add_argument("-o", default=os.path.join(C.ROOT, "tb", "vectors", "286"))
    a = ap.parse_args()
    names = a.names or list_names()
    total = bad = 0
    skips = {}
    with multiprocessing.Pool() as pool:
        if a.cmd == "run":
            for name, cnt, fails, skipped, lines in pool.imap(run_file, [(n, a.n, a.v) for n in names]):
                total += cnt
                bad += fails
                for k, v in skipped.items():
                    skips[k] = skips.get(k, 0) + v
                print("%-6s %5d tests %5d fail  left out: %s" % (name, cnt, fails, skipped or "-"))
                for ln in lines:
                    print(ln)
            print("\n%d files, %d tests, %d failures; left out %s" % (len(names), total, bad, skips))
            return 1 if bad else 0
        os.makedirs(a.o, exist_ok=True)
        for name, cnt, skipped in pool.imap(write_vec, [(n, a.n, a.o) for n in names]):
            total += cnt
            for k, v in skipped.items():
                skips[k] = skips.get(k, 0) + v
            print("\r%-6s" % name, end="", flush=True)
        if not a.names:
            with open(os.path.join(a.o, "all.lst"), "w") as f:
                f.write("\n".join(n + ".vec" for n in names) + "\n")
        print("\rwrote %d tests in %d files to %s; left out %s" % (total, len(names), a.o, skips))
    return 0


if __name__ == "__main__":
    sys.exit(main())
