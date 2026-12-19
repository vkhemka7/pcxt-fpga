#!/usr/bin/env python3
"""Run SingleStepTests/8088 vectors against the Python mirror of the RTL.

  python3 tools/sst_run_model.py                   every opcode file, 500 tests each
  python3 tools/sst_run_model.py -n 0              every test (slow)
  python3 tools/sst_run_model.py 00 F6.4 -n 0 -v   chosen files, show failures

Compares the final registers, flags (through the suite's undefined-flags mask)
and memory. Bus cycles and prefetch-queue contents are ignored: the CPU is
instruction-accurate, not cycle-accurate.
"""
import argparse
import gzip
import json
import multiprocessing
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpu8088_model as M  # noqa: E402
import sst_common as C  # noqa: E402


def run_test(cpu, t, mask, waits=False):
    ini = t["initial"]
    regs0 = ini["regs"]
    mem = {a: v for a, v in ini["ram"]}
    notes = []

    def bus_read(addr, io, inta):
        if io:
            return 0xFF
        if addr not in mem:
            notes.append("read of unlisted address %05X" % addr)
            return 0
        return mem[addr]

    def bus_write(addr, io, data):
        if not io:
            mem[addr] = data

    cpu.load([regs0[n] for n in C.GPR_NAMES], [regs0[n] for n in C.SREG_NAMES],
             regs0["ip"], regs0["flags"])
    cpu.clock(bus_read, bus_write, dbg_hold=0)
    n = 0
    while cpu.r.state not in (M.S_NEXT, M.S_HALT):
        ready = random.randrange(3) != 0 if waits else 1
        cpu.clock(bus_read, bus_write, ready=ready, dbg_hold=1)
        n += 1
        if n > 200000:
            return ["timeout"]

    exp = C.expected_state(t, mask)
    errs = []
    got = dict(zip(C.GPR_NAMES, cpu.gpr))
    got.update(zip(C.SREG_NAMES, cpu.sreg))
    got["ip"] = cpu.ip
    got["flags"] = cpu.flags
    for name in C.GPR_NAMES + C.SREG_NAMES + ["ip"]:
        if got[name] != exp["regs"][name]:
            errs.append("%s=%04X exp %04X" % (name, got[name], exp["regs"][name]))
    if (got["flags"] ^ exp["regs"]["flags"]) & mask:
        errs.append("flags=%04X exp %04X (mask %04X)" % (got["flags"], exp["regs"]["flags"], mask))
    for a, (v, m) in exp["ram"].items():
        if (mem.get(a, -1) ^ v) & m or a not in mem:
            errs.append("mem[%05X]=%02X exp %02X" % (a, mem.get(a, -1) & 0xFF, v))
    for a in mem:
        if a not in exp["ram"]:
            errs.append("unexpected write mem[%05X]=%02X" % (a, mem[a]))
    return errs + (notes if errs else [])


# With CPU186 = 1 these 8088 opcodes mean something else (the 186/286 instructions, tested with
# tools/sst286.py), or behave differently: D0-D3 /6 is SAL instead of SETMO, D2/D3 mask CL to 5 bits.
C186_SKIP = {"%02X" % o for o in list(range(0x60, 0x70)) + [0xC0, 0xC1, 0xC8, 0xC9]}


def c186_skips(name):
    op, _, reg = name.partition(".")
    return op in C186_SKIP or op in ("D2", "D3") or (op in ("D0", "D1") and reg == "6")


def run_file(args):
    name, path, limit, verbose, waits, gap, c186 = args
    meta = C.load_metadata(os.path.dirname(path))
    mask, status = C.flags_mask(meta, name)
    with gzip.open(path, "rt") as f:
        tests = json.load(f)
    if limit:
        tests = tests[:limit]
    cpu = M.Cpu(bus_gap=gap, c186=c186)
    random.seed(1)
    fails = 0
    lines = []
    for t in tests:
        errs = run_test(cpu, t, mask, waits)
        if errs:
            fails += 1
            if verbose and len(lines) < verbose:
                lines.append("  [%s #%d] %s | bytes %s | %s" % (
                    name, t.get("idx", -1), t["name"],
                    " ".join("%02X" % b for b in t["bytes"]), "; ".join(errs[:6])))
    return name, status, len(tests), fails, lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("names", nargs="*", help="test files without .json.gz, e.g. 00 F6.4")
    ap.add_argument("-d", "--dir", default=C.DEFAULT_DIR)
    ap.add_argument("-n", type=int, default=500, help="tests per file, 0 = all")
    ap.add_argument("-v", type=int, nargs="?", const=5, default=0, help="show up to N failures per file")
    ap.add_argument("-j", type=int, default=os.cpu_count())
    ap.add_argument("--waits", action="store_true", help="random wait states on the bus")
    ap.add_argument("--nogap", action="store_true", help="model BUS_GAP = 0")
    ap.add_argument("--c186", action="store_true",
                    help="CPU186 = 1 (skips the opcodes it changes, see C186_SKIP)")
    a = ap.parse_args()

    names = a.names or C.list_tests(a.dir)
    if a.c186:
        names = [n for n in names if not c186_skips(n)]
    jobs = [(n, os.path.join(a.dir, n + ".json.gz"), a.n, a.v, a.waits, 0 if a.nogap else 1, int(a.c186))
            for n in names]
    total = bad = 0
    failed_files = []
    with multiprocessing.Pool(a.j) as pool:
        for name, status, cnt, fails, lines in pool.imap(run_file, jobs):
            total += cnt
            bad += fails
            if fails:
                failed_files.append((name, status, cnt, fails))
                print("%-6s %-12s %5d/%5d FAIL" % (name, status, fails, cnt))
                for ln in lines:
                    print(ln)
            sys.stdout.flush()
    print("\n%d files, %d tests, %d failures in %d files" % (len(jobs), total, bad, len(failed_files)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
