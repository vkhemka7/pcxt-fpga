#!/usr/bin/env python3
"""Structural checks for the SystemVerilog sources (no simulator needed).

  python3 tools/check_sv.py

For every file: balanced begin/end, case/endcase, module/endmodule, function, task and
brackets, and no comment after a `define's line-continuation backslash. For every instance of a module
defined in rtl/, tb/ or third_party/ece385/: each named port and parameter exists, no port of the module
is left out, and a port connected to a plain signal or a sized constant has the same width as it (only
when both widths are plain numbers, such as [12:0]; ranges with parameters are skipped). Inside each
module, a signal declared at module level (two-space indent) with logic/wire must not be used above its
declaration (Vivado rejects that).
Instances of Vivado IP (MIG, clocking wizard, HDMI, block design) are listed, not checked.
This is not a compiler: types, widths and semantics are only checked by Vivado.
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = sorted(glob.glob(os.path.join(ROOT, "rtl", "**", "*.sv"), recursive=True) +
               glob.glob(os.path.join(ROOT, "tb", "*.sv")))
LIB = [os.path.join(ROOT, "third_party", "ece385", f) for f in ("sdcard_init.sv", "hex_driver.sv", "VGA_controller.sv")]
IP = {"mig_7series_0", "clk_wiz_0", "hdmi_tx_0", "mb_block_wrapper", "SdCardCtrl", "IBUF", "BUFG",
      "OSERDESE2", "OBUFDS"}
KEYWORDS = {"module", "if", "else", "for", "case", "casez", "assign", "always_ff", "always_comb", "begin",
            "end", "function", "task", "return", "while", "repeat", "initial", "forever", "do", "typedef",
            "foreach", "logic", "int", "wire", "localparam", "parameter", "input", "output", "inout", "import"}


def strip(src):
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"//[^\n]*", "", src)
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', src)


def balanced(s, i):
    """s[i] == '('; returns the index of the matching ')'."""
    depth = 0
    for j in range(i, len(s)):
        if s[j] == "(":
            depth += 1
        elif s[j] == ")":
            depth -= 1
            if depth == 0:
                return j
    return -1


def width(ranges):
    """Bits in a list of packed ranges like ['[12:0]', '[3:0]'], or None if one is not plain numbers."""
    w = 1
    for r in ranges:
        m = re.match(r"\[\s*([\d\s+\-*()]+):([\d\s+\-*()]+)\]$", r.strip())
        if not m:
            return None
        a, b = eval(m.group(1)), eval(m.group(2))
        w *= abs(a - b) + 1
    return w


def decl_widths(text):
    """{signal: width} for logic/wire declarations and ports in a module's text (width None if not plain)."""
    out = {}
    for m in re.finditer(r"\b(?:input|output|inout)?\s*\b(?:logic|wire|reg)\b\s*(?:signed\s*)?((?:\[[^\]]*\]\s*)*)([^;=()]*?)(?=[;)=]|,\s*(?:input|output|inout)\b)", text):
        w = width(re.findall(r"\[[^\]]*\]", m.group(1)))
        for name in m.group(2).split(","):
            name = re.sub(r"\[[^\]]*\]", "", name).strip()     # drop unpacked dimensions
            if re.fullmatch(r"\w+", name):
                out.setdefault(name, w)
    return out


def modules(src):
    """{name: (ports, params)} for modules defined in src (ANSI headers)."""
    out = {}
    for m in re.finditer(r"\bmodule\s+(\w+)", src):
        i = m.end()
        params, ports = set(), set()
        k = i
        while src[k].isspace():
            k += 1
        if src.startswith("import", k):
            k = src.index(";", k) + 1
            while src[k].isspace():
                k += 1
        if src[k] == "#":
            p0 = src.index("(", k)
            p1 = balanced(src, p0)
            params = set(re.findall(r"parameter\s+(?:\w+\s+)?(?:\[[^\]]*\]\s*)*(\w+)\s*=", src[p0:p1]))
            k = p1 + 1
        p0 = src.index("(", k)
        p1 = balanced(src, p0)
        body = src[p0 + 1:p1]
        for decl in re.split(r",(?![^\[]*\])", body):
            names = re.findall(r"(\w+)\s*(?:\[[^\]]*\]\s*)*$", decl.strip())
            if names and re.search(r"\b(input|output|inout)\b", decl):
                ports.add(names[0])
            elif names and ports:
                ports.add(names[0])          # continuation of a declaration list: "input a, b"
        end = src.find("endmodule", p1)
        params |= set(re.findall(r"\bparameter\s+(?:\w+\s+)?(?:\[[^\]]*\]\s*)*(\w+)\s*=", src[p1:end]))
        out[m.group(1)] = (ports, params, decl_widths(body.replace(",", ";")))
    return out


def instances(src):
    """Yields (module, instance, param_text, port_text)."""
    for m in re.finditer(r"\b(\w+)\s*(#\s*\()?", src):
        name = m.group(1)
        if name in KEYWORDS:
            continue
        k = m.end()
        ptext = ""
        if m.group(2):
            p0 = k - 1
            p1 = balanced(src, p0)
            if p1 < 0:
                continue
            ptext = src[p0 + 1:p1]
            k = p1 + 1
        mi = re.match(r"\s*(\w+)\s*\(", src[k:])
        if not mi:
            continue
        inst = mi.group(1)
        p0 = k + mi.end() - 1
        p1 = balanced(src, p0)
        if p1 < 0 or not re.match(r"\s*;", src[p1 + 1:]):
            continue
        yield name, inst, ptext, src[p0 + 1:p1]


def main():
    defs = {}
    for f in FILES + LIB:
        defs.update(modules(strip(open(f).read())))
    seen = {}
    problems = 0
    for f in FILES:
        raw = open(f).read()
        s = strip(raw)
        rel = os.path.relpath(f, ROOT)
        msg = []
        for n, line in enumerate(raw.splitlines(), 1):  # a comment after a macro's line continuation ends the `define
            if re.search(r"\\\s*//", line):
                msg.append("line %d: comment after a macro line continuation" % n)
        words =re.findall(r"[A-Za-z_`$][\w$]*", s)
        cnt = {w: words.count(w) for w in ("begin", "end", "case", "casez", "endcase", "module", "endmodule",
                                           "function", "endfunction", "task", "endtask")}
        for a, b in (("begin", "end"), ("module", "endmodule"), ("function", "endfunction"), ("task", "endtask")):
            if cnt[a] != cnt[b]:
                msg.append("%s %d / %s %d" % (a, cnt[a], b, cnt[b]))
        if cnt["case"] + cnt["casez"] != cnt["endcase"]:
            msg.append("case %d / endcase %d" % (cnt["case"] + cnt["casez"], cnt["endcase"]))
        for o, c in ("()", "[]", "{}"):
            if s.count(o) != s.count(c):
                msg.append("%s %d / %s %d" % (o, s.count(o), c, s.count(c)))
        for name in re.findall(r"\bmodule\s+(\w+)", s):
            if name in seen:
                msg.append("module %s also defined in %s" % (name, seen[name]))
            seen[name] = rel
        local = decl_widths(s)                    # signal widths in this file (first declaration wins)
        for mm in re.finditer(r"\bmodule\s+(\w+)(.*?)\bendmodule\b", s, flags=re.S):
            body = mm.group(2)
            hdr = body.find(");")                     # end of the port list
            for d in re.finditer(r"^  (?:logic|wire)\b[^;=]*?((?:\w+\s*(?:\[[^\]]*\]\s*)*,\s*)*\w+)\s*(?:\[[^\]]*\]\s*)*[;=]",
                                 body[hdr:], flags=re.M):
                pos = hdr + d.start()
                for name in re.findall(r"\w+", re.sub(r"\[[^\]]*\]", "", d.group(1))):
                    above = re.sub(r"\b(task|function)\b.*?\bend\1\b", "", body[hdr:pos], flags=re.S)  # own scopes
                    use = re.search(r"(?<![.\w])" + name + r"\b", above)
                    if use:
                        msg.append("%s: %s used before its declaration" % (mm.group(1), name))
        ip_used = []
        for mod, inst, ptext, body in instances(s):
            if mod in IP:
                ip_used.append(mod)
                continue
            if mod not in defs:
                continue
            ports, params, pw = defs[mod]
            named = re.findall(r"\.(\w+)\s*\(", body)
            for n in named:
                if n not in ports:
                    msg.append("%s %s: no port %s" % (mod, inst, n))
            missing = ports - set(named)
            if missing:
                msg.append("%s %s: unconnected %s" % (mod, inst, ", ".join(sorted(missing))))
            for n, expr in re.findall(r"\.(\w+)\s*\(([^()]*)\)", body):
                expr = expr.strip()
                lit = re.fullmatch(r"(\d+)'[sS]?[bodhBODH][0-9a-fA-F_xXzZ]+", expr)
                got = int(lit.group(1)) if lit else local.get(expr) if re.fullmatch(r"\w+", expr) else None
                want = pw.get(n)
                if got and want and got != want:
                    msg.append("%s %s: port %s is %d bits, %s is %d" % (mod, inst, n, want, expr, got))
            for n in re.findall(r"\.(\w+)\s*\(", ptext):
                if n not in params:
                    msg.append("%s %s: no parameter %s" % (mod, inst, n))
        problems += len(msg)
        print("%-34s %s%s" % (rel, "OK" if not msg else "; ".join(msg),
                               ("   (IP: %s)" % ", ".join(sorted(set(ip_used)))) if ip_used else ""))
    print("\n%d problem(s)" % problems)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
