#!/usr/bin/env python3
"""A small 8086 interpreter: enough of the instruction set for the GPU demo programs (16-bit real mode, no
prefetch, no timing). Ports go to callbacks. Unknown opcodes raise, so nothing is silently wrong."""

REGS16 = ["ax", "cx", "dx", "bx", "sp", "bp", "si", "di"]
SEGS = ["es", "cs", "ss", "ds"]


class Cpu:
    def __init__(self, mem, port_in, port_out):
        self.m = mem
        self.port_in, self.port_out = port_in, port_out
        self.r = [0] * 8
        self.s = [0] * 4
        self.ip = 0
        self.cf = self.zf = self.sf = self.of = self.df = self.iflag = self.pf = self.af = 0
        self.icount = 0
        self.muldiv = 0
        self.mem_ops = 0
        self.halted = False

    # ---------------------------------------------------------------- memory
    def rb(self, seg, off):
        self.mem_ops += 1
        return self.m[((self.s[seg] << 4) + (off & 0xFFFF)) & 0xFFFFF]

    def wb(self, seg, off, v):
        self.mem_ops += 1
        self.m[((self.s[seg] << 4) + (off & 0xFFFF)) & 0xFFFFF] = v & 0xFF

    def rw(self, seg, off):
        return self.rb(seg, off) | (self.rb(seg, off + 1) << 8)

    def ww(self, seg, off, v):
        self.wb(seg, off, v)
        self.wb(seg, off + 1, v >> 8)

    def fetch(self):
        b = self.m[((self.s[1] << 4) + self.ip) & 0xFFFFF]
        self.ip = (self.ip + 1) & 0xFFFF
        self.mem_ops += 1
        return b

    def fetchw(self):
        return self.fetch() | (self.fetch() << 8)

    # ---------------------------------------------------------------- registers
    def g8(self, i):
        return (self.r[i & 3] >> 8) & 0xFF if i & 4 else self.r[i] & 0xFF

    def s8(self, i, v):
        v &= 0xFF
        if i & 4:
            self.r[i & 3] = (self.r[i & 3] & 0x00FF) | (v << 8)
        else:
            self.r[i] = (self.r[i] & 0xFF00) | v

    # ---------------------------------------------------------------- ModRM
    def modrm(self):
        b = self.fetch()
        mod, reg, rm = b >> 6, (b >> 3) & 7, b & 7
        if mod == 3:
            return reg, ("r", rm)
        base = [lambda: self.r[3] + self.r[6], lambda: self.r[3] + self.r[7], lambda: self.r[5] + self.r[6],
                lambda: self.r[5] + self.r[7], lambda: self.r[6], lambda: self.r[7], lambda: self.r[5],
                lambda: self.r[3]]
        seg = 2 if rm in (2, 3, 6) else 3
        if mod == 0 and rm == 6:
            off = self.fetchw()
            seg = 3
        else:
            off = base[rm]()
            if mod == 1:
                d = self.fetch()
                off += d - 256 if d & 0x80 else d
            elif mod == 2:
                off += self.fetchw()
        if self.seg_ovr is not None:
            seg = self.seg_ovr
        return reg, ("m", seg, off & 0xFFFF)

    def rd(self, ea, w):
        if ea[0] == "r":
            return self.r[ea[1]] if w else self.g8(ea[1])
        return self.rw(ea[1], ea[2]) if w else self.rb(ea[1], ea[2])

    def wr(self, ea, w, v):
        if ea[0] == "r":
            if w:
                self.r[ea[1]] = v & 0xFFFF
            else:
                self.s8(ea[1], v)
        elif w:
            self.ww(ea[1], ea[2], v)
        else:
            self.wb(ea[1], ea[2], v)

    # ---------------------------------------------------------------- flags
    def szp(self, v, w):
        m = 0xFFFF if w else 0xFF
        v &= m
        self.zf = int(v == 0)
        self.sf = int(bool(v & (0x8000 if w else 0x80)))
        self.pf = int(bin(v & 0xFF).count("1") % 2 == 0)
        return v

    def alu(self, op, a, b, w):
        m = 0xFFFF if w else 0xFF
        top = 0x8000 if w else 0x80
        if op in (0, 2):                                   # add, adc
            c = self.cf if op == 2 else 0
            r = a + b + c
            self.cf = int(r > m)
            self.of = int(bool((~(a ^ b) & (a ^ r)) & top))
        elif op in (5, 3, 7):                              # sub, sbb, cmp
            c = self.cf if op == 3 else 0
            r = a - b - c
            self.cf = int(r < 0)
            self.of = int(bool(((a ^ b) & (a ^ r)) & top))
        else:                                              # or, and, xor
            r = {1: a | b, 4: a & b, 6: a ^ b}[op]
            self.cf = self.of = 0
        return self.szp(r, w)

    def push(self, v):
        self.r[4] = (self.r[4] - 2) & 0xFFFF
        self.ww(2, self.r[4], v)

    def pop(self):
        v = self.rw(2, self.r[4])
        self.r[4] = (self.r[4] + 2) & 0xFFFF
        return v

    def cond(self, c):
        t = [self.of, self.cf, self.zf, self.cf or self.zf, self.sf, self.pf, self.sf != self.of,
             (self.sf != self.of) or self.zf][c >> 1]
        return bool(t) ^ bool(c & 1)

    @staticmethod
    def sx(v, w):
        return v - (0x10000 if w else 0x100) if v & (0x8000 if w else 0x80) else v

    # ---------------------------------------------------------------- one instruction
    def step(self):
        self.seg_ovr = None
        rep = None
        while True:
            op = self.fetch()
            if op in (0x26, 0x2E, 0x36, 0x3E):
                self.seg_ovr = (op >> 3) & 3
            elif op in (0xF2, 0xF3):
                rep = op
            else:
                break
        self.icount += 1
        if op < 0x40 and (op & 7) < 6:                     # ALU r/m, reg, imm forms
            alu = op >> 3
            form = op & 7
            if form < 4:
                w = form & 1
                reg, ea = self.modrm()
                a, b = self.rd(ea, w), (self.r[reg] if w else self.g8(reg))
                if form & 2:
                    res = self.alu(alu, b, a, w)
                    if alu != 7:
                        if w:
                            self.r[reg] = res
                        else:
                            self.s8(reg, res)
                else:
                    res = self.alu(alu, a, b, w)
                    if alu != 7:
                        self.wr(ea, w, res)
            else:
                w = form & 1
                imm = self.fetchw() if w else self.fetch()
                a = self.r[0] if w else self.g8(0)
                res = self.alu(alu, a, imm, w)
                if alu != 7:
                    if w:
                        self.r[0] = res
                    else:
                        self.s8(0, res)
        elif op in (0x06, 0x0E, 0x16, 0x1E):
            self.push(self.s[(op >> 3) & 3])
        elif op in (0x07, 0x17, 0x1F):
            self.s[(op >> 3) & 3] = self.pop()
        elif 0x40 <= op < 0x50:
            i = op & 7
            a = self.r[i]
            cf = self.cf
            if op < 0x48:
                self.r[i] = self.alu(0, a, 1, 1)
            else:
                self.r[i] = self.alu(5, a, 1, 1)
            self.cf = cf
        elif 0x50 <= op < 0x58:
            self.push(self.r[op & 7] if op != 0x54 else self.r[4])
        elif 0x58 <= op < 0x60:
            self.r[op & 7] = self.pop()
        elif 0x70 <= op < 0x80:
            d = self.fetch()
            if self.cond(op & 15):
                self.ip = (self.ip + self.sx(d, 0)) & 0xFFFF
        elif op in (0x80, 0x81, 0x83):
            w = int(op != 0x80)
            reg, ea = self.modrm()
            if op == 0x81:
                imm = self.fetchw()
            else:
                imm = self.fetch()
                if op == 0x83:
                    imm = self.sx(imm, 0) & 0xFFFF
            res = self.alu(reg, self.rd(ea, w), imm, w)
            if reg != 7:
                self.wr(ea, w, res)
        elif op in (0x84, 0x85):
            w = op & 1
            reg, ea = self.modrm()
            self.alu(4, self.rd(ea, w), self.r[reg] if w else self.g8(reg), w)
        elif op in (0x86, 0x87):
            w = op & 1
            reg, ea = self.modrm()
            a = self.rd(ea, w)
            b = self.r[reg] if w else self.g8(reg)
            self.wr(ea, w, b)
            if w:
                self.r[reg] = a
            else:
                self.s8(reg, a)
        elif 0x88 <= op <= 0x8B:
            w = op & 1
            reg, ea = self.modrm()
            if op & 2:
                v = self.rd(ea, w)
                if w:
                    self.r[reg] = v
                else:
                    self.s8(reg, v)
            else:
                self.wr(ea, w, self.r[reg] if w else self.g8(reg))
        elif op == 0x8C:
            reg, ea = self.modrm()
            self.wr(ea, 1, self.s[reg & 3])
        elif op == 0x8D:
            reg, ea = self.modrm()
            self.r[reg] = ea[2]
        elif op == 0x8E:
            reg, ea = self.modrm()
            self.s[reg & 3] = self.rd(ea, 1)
        elif op == 0x98:
            self.r[0] = (self.r[0] & 0xFF) | (0xFF00 if self.r[0] & 0x80 else 0)
        elif op == 0x99:
            self.r[2] = 0xFFFF if self.r[0] & 0x8000 else 0
        elif 0xA0 <= op <= 0xA3:
            off = self.fetchw()
            seg = self.seg_ovr if self.seg_ovr is not None else 3
            w = op & 1
            if op < 0xA2:
                v = self.rw(seg, off) if w else self.rb(seg, off)
                if w:
                    self.r[0] = v
                else:
                    self.s8(0, v)
            else:
                if w:
                    self.ww(seg, off, self.r[0])
                else:
                    self.wb(seg, off, self.g8(0))
        elif op in (0xA4, 0xA5, 0xAA, 0xAB, 0xAC, 0xAD):
            w = op & 1
            n = self.r[1] if rep else 1
            step = (-1 if self.df else 1) * (2 if w else 1)
            src = self.seg_ovr if self.seg_ovr is not None else 3
            for _ in range(n):
                if op in (0xA4, 0xA5):
                    v = self.rw(src, self.r[6]) if w else self.rb(src, self.r[6])
                    if w:
                        self.ww(0, self.r[7], v)
                    else:
                        self.wb(0, self.r[7], v)
                    self.r[6] = (self.r[6] + step) & 0xFFFF
                    self.r[7] = (self.r[7] + step) & 0xFFFF
                elif op in (0xAA, 0xAB):
                    if w:
                        self.ww(0, self.r[7], self.r[0])
                    else:
                        self.wb(0, self.r[7], self.g8(0))
                    self.r[7] = (self.r[7] + step) & 0xFFFF
                else:
                    v = self.rw(src, self.r[6]) if w else self.rb(src, self.r[6])
                    if w:
                        self.r[0] = v
                    else:
                        self.s8(0, v)
                    self.r[6] = (self.r[6] + step) & 0xFFFF
            if rep:
                self.r[1] = 0
        elif op in (0xA8, 0xA9):
            w = op & 1
            imm = self.fetchw() if w else self.fetch()
            self.alu(4, self.r[0] if w else self.g8(0), imm, w)
        elif 0xB0 <= op < 0xB8:
            self.s8(op & 7, self.fetch())
        elif 0xB8 <= op < 0xC0:
            self.r[op & 7] = self.fetchw()
        elif op == 0xC3:
            self.ip = self.pop()
        elif op in (0xC6, 0xC7):
            w = op & 1
            reg, ea = self.modrm()
            self.wr(ea, w, self.fetchw() if w else self.fetch())
        elif op == 0xCD:
            n = self.fetch()
            self.push(self.flags())
            self.push(self.s[1])
            self.push(self.ip)
            self.iflag = 0
            self.ip = self.rw_abs(n * 4)
            self.s[1] = self.rw_abs(n * 4 + 2)
        elif op == 0xCF:
            self.ip = self.pop()
            self.s[1] = self.pop()
            self.set_flags(self.pop())
        elif op in (0xD0, 0xD1, 0xD2, 0xD3):
            w = op & 1
            reg, ea = self.modrm()
            n = (self.r[1] & 0xFF) if op & 2 else 1
            v = self.rd(ea, w)
            bits = 16 if w else 8
            m = (1 << bits) - 1
            for _ in range(n):
                if reg == 4:                                # shl
                    self.cf = (v >> (bits - 1)) & 1
                    v = (v << 1) & m
                elif reg == 5:                              # shr
                    self.cf = v & 1
                    v >>= 1
                elif reg == 7:                              # sar
                    self.cf = v & 1
                    v = (v >> 1) | (v & (1 << (bits - 1)))
                elif reg == 2:                              # rcl
                    c = self.cf
                    self.cf = (v >> (bits - 1)) & 1
                    v = ((v << 1) | c) & m
                elif reg == 0:                              # rol
                    self.cf = (v >> (bits - 1)) & 1
                    v = ((v << 1) | self.cf) & m
                else:
                    raise NotImplementedError("shift /%d" % reg)
            if n:
                self.szp(v, w)
            self.wr(ea, w, v)
        elif op in (0xE0, 0xE1, 0xE2, 0xE3):
            d = self.sx(self.fetch(), 0)
            if op == 0xE3:
                if self.r[1] == 0:
                    self.ip = (self.ip + d) & 0xFFFF
            else:
                self.r[1] = (self.r[1] - 1) & 0xFFFF
                ok = self.r[1] != 0
                if op == 0xE1:
                    ok = ok and self.zf
                if op == 0xE0:
                    ok = ok and not self.zf
                if ok:
                    self.ip = (self.ip + d) & 0xFFFF
        elif op in (0xE4, 0xE5, 0xEC, 0xED):
            port = self.fetch() if op < 0xE8 else self.r[2]
            if op & 1:
                self.r[0] = self.port_in(port) | (self.port_in(port + 1) << 8)
            else:
                self.s8(0, self.port_in(port))
        elif op in (0xE6, 0xE7, 0xEE, 0xEF):
            port = self.fetch() if op < 0xE8 else self.r[2]
            self.port_out(port, self.r[0] & 0xFF)
            if op & 1:
                self.port_out(port + 1, self.r[0] >> 8)
        elif op == 0xE8:
            d = self.fetchw()
            self.push(self.ip)
            self.ip = (self.ip + d) & 0xFFFF
        elif op == 0xE9:
            d = self.fetchw()
            self.ip = (self.ip + d) & 0xFFFF
        elif op == 0xEB:
            d = self.sx(self.fetch(), 0)
            self.ip = (self.ip + d) & 0xFFFF
        elif op == 0xF4:
            self.halted = True
        elif op in (0xF6, 0xF7):
            w = op & 1
            reg, ea = self.modrm()
            v = self.rd(ea, w)
            if reg == 0:
                self.alu(4, v, self.fetchw() if w else self.fetch(), w)
            elif reg == 2:
                self.wr(ea, w, ~v)
            elif reg == 3:
                self.wr(ea, w, self.alu(5, 0, v, w))
                self.cf = int(v != 0)
            elif reg in (4, 5):                             # mul, imul
                self.muldiv += 1
                if w:
                    a, b = self.r[0], v
                    if reg == 5:
                        a, b = self.sx(a, 1), self.sx(b, 1)
                    p = (a * b) & 0xFFFFFFFF
                    self.r[0], self.r[2] = p & 0xFFFF, p >> 16
                else:
                    a, b = self.g8(0), v
                    if reg == 5:
                        a, b = self.sx(a, 0), self.sx(b, 0)
                    self.r[0] = (a * b) & 0xFFFF
            elif reg in (6, 7):                             # div, idiv
                self.muldiv += 1
                if w:
                    n = (self.r[2] << 16) | self.r[0]
                    d = v
                    if reg == 7:
                        n = n - (1 << 32) if n & 0x80000000 else n
                        d = self.sx(d, 1)
                    if d == 0:
                        raise ZeroDivisionError("divide by zero at %04x" % self.ip)
                    q = abs(n) // abs(d)
                    if (n < 0) != (d < 0):
                        q = -q
                    rmd = n - q * d
                    if not (-32768 <= q <= (32767 if reg == 7 else 65535)):
                        raise OverflowError("divide overflow at %04x" % self.ip)
                    self.r[0], self.r[2] = q & 0xFFFF, rmd & 0xFFFF
                else:
                    n = self.r[0]
                    d = v
                    if reg == 7:
                        n, d = self.sx(n, 1), self.sx(d, 0)
                    q = abs(n) // abs(d)
                    if (n < 0) != (d < 0):
                        q = -q
                    rmd = n - q * d
                    self.r[0] = (q & 0xFF) | ((rmd & 0xFF) << 8)
            else:
                raise NotImplementedError("F7 /%d" % reg)
        elif op == 0xF8:
            self.cf = 0
        elif op == 0xF9:
            self.cf = 1
        elif op == 0xFA:
            self.iflag = 0
        elif op == 0xFB:
            self.iflag = 1
        elif op == 0xFC:
            self.df = 0
        elif op == 0xFD:
            self.df = 1
        elif op in (0xFE, 0xFF):
            w = op & 1
            reg, ea = self.modrm()
            if reg in (0, 1):
                cf = self.cf
                self.wr(ea, w, self.alu(0 if reg == 0 else 5, self.rd(ea, w), 1, w))
                self.cf = cf
            elif reg == 2:
                t = self.rd(ea, 1)
                self.push(self.ip)
                self.ip = t
            elif reg == 4:
                self.ip = self.rd(ea, 1)
            elif reg == 6:
                self.push(self.rd(ea, 1))
            else:
                raise NotImplementedError("FF /%d" % reg)
        else:
            raise NotImplementedError("opcode %02x at %04x:%04x" % (op, self.s[1], (self.ip - 1) & 0xFFFF))

    def rw_abs(self, a):
        return self.m[a] | (self.m[a + 1] << 8)

    def flags(self):
        return (self.cf | (self.pf << 2) | (self.af << 4) | (self.zf << 6) | (self.sf << 7) | (self.iflag << 9)
                | (self.df << 10) | (self.of << 11) | 0xF002)

    def set_flags(self, f):
        self.cf, self.pf, self.af = f & 1, (f >> 2) & 1, (f >> 4) & 1
        self.zf, self.sf, self.iflag = (f >> 6) & 1, (f >> 7) & 1, (f >> 9) & 1
        self.df, self.of = (f >> 10) & 1, (f >> 11) & 1
