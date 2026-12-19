"""Python mirror of rtl/cpu/*.sv.

This is a clock-by-clock transliteration of the SystemVerilog CPU: same states,
same step numbers, same signal names. It exists so the design logic can be run
against the SingleStepTests vectors on a machine without a Verilog simulator.
It is NOT a substitute for simulating the RTL: it checks the algorithms and the
microsequences, not the SystemVerilog text. Keep the two in step when either
changes.
"""

M16 = 0xFFFF

# register numbers
R_AX, R_CX, R_DX, R_BX, R_SP, R_BP, R_SI, R_DI = range(8)
SR_ES, SR_CS, SR_SS, SR_DS = range(4)

F_CF, F_PF, F_AF, F_ZF, F_SF, F_TF, F_IF, F_DF, F_OF = 0, 2, 4, 6, 7, 8, 9, 10, 11
FLAG_BITS = 0x0FD5

# ALU operations
(ALU_ADD, ALU_OR, ALU_ADC, ALU_SBB, ALU_AND, ALU_SUB, ALU_XOR, ALU_CMP,
 ALU_ROL, ALU_ROR, ALU_RCL, ALU_RCR, ALU_SHL, ALU_SHR, ALU_SETMO, ALU_SAR,
 ALU_INC, ALU_DEC, ALU_NOT, ALU_NEG, ALU_TEST, ALU_DAA, ALU_DAS, ALU_AAA,
 ALU_AAS) = range(25)

OP_NONE, OP_RM, OP_REG, OP_ACC, OP_OPREG, OP_SREG, OP_IMM, OP_FLAGS = range(8)
IMM_NONE, IMM_8, IMM_8S, IMM_16, IMM_32, IMM_24 = range(6)   # IMM_24: ENTER's imm16 + imm8

(C_NOP, C_ALU, C_MOV, C_XCHG, C_XCHG_AX, C_LEA, C_LXS, C_PUSH, C_POP, C_JCC,
 C_JMP_REL, C_JMP_FAR, C_JMP_RM, C_JMP_FARM, C_CALL_REL, C_CALL_RM, C_CALL_FAR,
 C_CALL_FARM, C_RET, C_RETF, C_IRET, C_LOOP, C_JCXZ, C_INT3, C_INT, C_INTO,
 C_HLT, C_FLAGOP, C_CBW, C_CWD, C_SAHF, C_LAHF, C_SALC, C_XLAT, C_IN, C_OUT,
 C_SHIFT, C_MULDIV, C_AAM, C_AAD, C_MOVS, C_STOS, C_LODS, C_CMPS,
 C_SCAS,
 # 80186 / 80286 real-mode instructions (CPU186 = 1 only)
 C_PUSHA, C_POPA, C_BOUND, C_IMUL3, C_INS, C_OUTS, C_ENTER, C_LEAVE) = range(53)

(S_NEXT, S_FETCH, S_DECODE, S_MODRM, S_MODRM2, S_DISP, S_EA, S_IMM, S_OPER,
 S_EXEC, S_BUS, S_INTA, S_HALT) = range(13)

ST_TAIL = 15


def bit(v, n):
    return (v >> n) & 1


def setbit(v, n, b):
    return (v & ~(1 << n)) | ((b & 1) << n)


# ----------------------------------------------------------------------
# cpu8088_alu.sv
# ----------------------------------------------------------------------
def alu(op, w, a, b, flags_in):
    cin = bit(flags_in, F_CF)
    ain = bit(flags_in, F_AF)
    cf, pf, af = bit(flags_in, F_CF), bit(flags_in, F_PF), bit(flags_in, F_AF)
    zf, sf, ovf = bit(flags_in, F_ZF), bit(flags_in, F_SF), bit(flags_in, F_OF)

    am = a if w else (a & 0xFF)
    bm = b if w else (b & 0xFF)
    a_msb = bit(a, 15) if w else bit(a, 7)
    msb = 15 if w else 7

    r = am
    szp = 0
    szp_byte = 0
    al = a & 0xFF
    ah = (a >> 8) & 0xFF

    if op in (ALU_ADD, ALU_ADC, ALU_INC):
        x = am
        y = 1 if op == ALU_INC else bm
        ci = cin if op == ALU_ADC else 0
        s = (x + y + ci) & 0x1FFFF
        r = (s & 0xFFFF) if w else (s & 0xFF)
        af = bit(x, 4) ^ bit(y, 4) ^ bit(s, 4)
        ovf = int(bit(x, msb) == bit(y, msb) and bit(s, msb) != bit(x, msb))
        if op != ALU_INC:
            cf = bit(s, 16) if w else bit(s, 8)
        szp = 1
    elif op in (ALU_SUB, ALU_SBB, ALU_CMP, ALU_DEC, ALU_NEG):
        x = 0 if op == ALU_NEG else am
        y = am if op == ALU_NEG else (1 if op == ALU_DEC else bm)
        ci = cin if op == ALU_SBB else 0
        dif = (x - y - ci) & 0x1FFFF
        r = (dif & 0xFFFF) if w else (dif & 0xFF)
        af = bit(x, 4) ^ bit(y, 4) ^ bit(dif, 4)
        ovf = int(bit(x, msb) != bit(y, msb) and bit(dif, msb) != bit(x, msb))
        if op != ALU_DEC:
            cf = bit(dif, 16) if w else bit(dif, 8)
        szp = 1
    elif op in (ALU_AND, ALU_TEST):
        r = am & bm; cf = 0; ovf = 0; af = 0; szp = 1
    elif op == ALU_OR:
        r = am | bm; cf = 0; ovf = 0; af = 0; szp = 1
    elif op == ALU_XOR:
        r = am ^ bm; cf = 0; ovf = 0; af = 0; szp = 1
    elif op == ALU_NOT:
        r = (~am) & (0xFFFF if w else 0xFF)
    elif op == ALU_ROL:
        r = ((am << 1) | a_msb) & (0xFFFF if w else 0xFF)
        cf = a_msb
        ovf = bit(r, msb) ^ a_msb
    elif op == ALU_ROR:
        r = (am >> 1) | (bit(am, 0) << msb)
        cf = bit(am, 0)
        ovf = bit(r, msb) ^ bit(r, msb - 1)
    elif op == ALU_RCL:
        r = ((am << 1) | cin) & (0xFFFF if w else 0xFF)
        cf = a_msb
        ovf = bit(r, msb) ^ a_msb
    elif op == ALU_RCR:
        r = (am >> 1) | (cin << msb)
        cf = bit(am, 0)
        ovf = bit(r, msb) ^ bit(r, msb - 1)
    elif op == ALU_SHL:
        r = (am << 1) & (0xFFFF if w else 0xFF)
        cf = a_msb
        ovf = bit(r, msb) ^ a_msb
        af = bit(am, 3)
        szp = 1
    elif op == ALU_SHR:
        r = am >> 1
        cf = bit(am, 0)
        ovf = a_msb
        af = 0
        szp = 1
    elif op == ALU_SAR:
        r = (am >> 1) | (a_msb << msb)
        cf = bit(am, 0)
        ovf = 0
        af = 0
        szp = 1
    elif op == ALU_SETMO:
        r = 0xFFFF if w else 0xFF
        cf = 0; ovf = 0; af = 0; szp = 1
    elif op in (ALU_DAA, ALU_DAS):
        lo_adj = int((al & 0xF) > 9) | ain
        hi_adj = int(al > (0x9F if ain else 0x99)) | cin
        if op == ALU_DAA:
            al_n = (al + (6 if lo_adj else 0) + (0x60 if hi_adj else 0)) & 0xFF
        else:
            al_n = (al - (6 if lo_adj else 0) - (0x60 if hi_adj else 0)) & 0xFF
        r = al_n
        af = lo_adj
        cf = hi_adj
        szp = 1
        szp_byte = 1
    elif op in (ALU_AAA, ALU_AAS):
        lo_adj = int((al & 0xF) > 9) | ain
        if op == ALU_AAA:
            al_n = (al + 6) & 0xFF if lo_adj else al
            ah_n = (ah + 1) & 0xFF if lo_adj else ah
        else:
            al_n = (al - 6) & 0xFF if lo_adj else al
            ah_n = (ah - 1) & 0xFF if lo_adj else ah
        r = (ah_n << 8) | (al_n & 0x0F)
        af = lo_adj
        cf = lo_adj
    else:
        r = am

    wide = w and not szp_byte
    if szp:
        sf = bit(r, 15) if wide else bit(r, 7)
        zf = int(r == 0) if wide else int((r & 0xFF) == 0)
        pf = 1 ^ (bin(r & 0xFF).count("1") & 1)

    fo = flags_in
    for n, v in ((F_CF, cf), (F_PF, pf), (F_AF, af), (F_ZF, zf), (F_SF, sf), (F_OF, ovf)):
        fo = setbit(fo, n, v)
    return r, fo


# ----------------------------------------------------------------------
# cpu8088_muldiv.sv  (same datapath; returns the registered outputs)
# ----------------------------------------------------------------------
def muldiv(op, w, a, b, flip=0):
    """Returns (err, ovf, res_lo, res_hi)."""
    sgn = op & 1
    is_div = (op >> 1) & 1

    def ext(v):
        if w:
            return v & M16
        if sgn:
            v &= 0xFF
            return v | 0xFF00 if v & 0x80 else v
        return v & 0xFF

    mul_a = ext(a & M16)
    b_ext = ext(b)
    a_neg = sgn & bit(mul_a, 15)
    b_neg = sgn & bit(b_ext, 15)
    mul_a_mag = (-mul_a) & M16 if a_neg else mul_a
    b_mag = (-b_ext) & M16 if b_neg else b_ext

    if w:
        dvd = a & 0xFFFFFFFF
    elif sgn:
        dvd = a & M16
        if dvd & 0x8000:
            dvd |= 0xFFFF0000
    else:
        dvd = a & M16
    dvd_neg = sgn & bit(dvd, 31)
    dvd_mag = (-dvd) & 0xFFFFFFFF if dvd_neg else dvd
    start_err = (dvd_mag >> 16) >= b_mag

    m = b_mag
    if is_div:
        hi = dvd_mag >> 16
        lo = dvd_mag & M16
        neg_res = dvd_neg ^ b_neg ^ flip
        neg_rem = dvd_neg
        if start_err:
            return 1, 0, 0, 0
    else:
        hi = 0
        lo = mul_a_mag
        neg_res = a_neg ^ b_neg
        neg_rem = 0

    for _ in range(16):
        if is_div:
            div_sh = ((hi & M16) << 1) | bit(lo, 15)
            if div_sh >= m:
                hi = div_sh - m
                lo = ((lo << 1) | 1) & M16
            else:
                hi = div_sh
                lo = (lo << 1) & M16
        else:
            mul_sum = (hi & M16) + (m if lo & 1 else 0)
            hi = mul_sum >> 1
            lo = ((mul_sum & 1) << 15) | (lo >> 1)

    if is_div:
        quo = lo
        remn = hi & M16
        quo_fix = (-quo) & M16 if neg_res else quo
        rem_fix = (-remn) & M16 if neg_rem else remn
        if sgn:
            quo_max = 0x7FFF if w else 0x7F
        else:
            quo_max = 0xFFFF if w else 0xFF
        err = int(quo > quo_max)
        if w:
            return err, 0, quo_fix, rem_fix
        return err, 0, ((rem_fix & 0xFF) << 8) | (quo_fix & 0xFF), 0

    prod = ((hi & M16) << 16) | lo
    prod_fix = (-prod) & 0xFFFFFFFF if neg_res else prod
    lo16 = prod_fix & M16
    hi16 = prod_fix >> 16
    if sgn:
        if w:
            ovf = int(hi16 != (0xFFFF if lo16 & 0x8000 else 0))
        else:
            ovf = int(((lo16 >> 8) & 0xFF) != (0xFF if lo16 & 0x80 else 0))
    else:
        ovf = int(hi16 != 0) if w else int((lo16 >> 8) != 0)
    return 0, ovf, lo16, hi16


# ----------------------------------------------------------------------
# cpu8088_ea.sv
# ----------------------------------------------------------------------
def ea_calc(modrm, disp, bx, bp, si, di):
    mode = modrm >> 6
    rm = modrm & 7
    direct = mode == 0 and rm == 6
    if mode == 1:
        disp_len = 1
    elif mode == 2 or direct:
        disp_len = 2
    else:
        disp_len = 0
    base, index = {
        0: (bx, si), 1: (bx, di), 2: (bp, si), 3: (bp, di),
        4: (0, si), 5: (0, di), 6: (0 if direct else bp, 0), 7: (bx, 0),
    }[rm]
    d = 0 if disp_len == 0 else disp
    ea = (base + index + d) & M16
    use_ss = rm in (2, 3) or (rm == 6 and not direct)
    return disp_len, ea, use_ss


# ----------------------------------------------------------------------
# cpu8088_decode.sv
# ----------------------------------------------------------------------
class Dec:
    __slots__ = ("prefix", "modrm", "moffs", "rd_rm", "w", "imm", "cls", "alu", "dst", "src")


def _m(opcode, pat):
    for i, ch in enumerate(pat):
        if ch == "?":
            continue
        if ((opcode >> (7 - i)) & 1) != int(ch):
            return False
    return True


_DECODE_CACHE = {}


def decode(opcode, modrm, c186=0):
    key = (c186 << 16) | (opcode << 8) | modrm
    d = _DECODE_CACHE.get(key)
    if d is None:
        d = _DECODE_CACHE[key] = _decode(opcode, modrm, c186)
    return d


def _decode186(o, reg3, d):
    """The 80186/80286 real-mode additions (CPU186 = 1). Returns True if o is one of them."""
    if o == 0x60:
        d.cls = C_PUSHA; d.w = 1
    elif o == 0x61:
        d.cls = C_POPA; d.w = 1
    elif o == 0x62:
        d.cls = C_BOUND; d.modrm = 1; d.rd_rm = 1; d.w = 1
    elif o in (0x68, 0x6A):
        d.cls = C_PUSH; d.src = OP_IMM; d.w = 1; d.imm = IMM_16 if o == 0x68 else IMM_8S
    elif o in (0x69, 0x6B):
        d.cls = C_IMUL3; d.modrm = 1; d.rd_rm = 1; d.w = 1; d.imm = IMM_16 if o == 0x69 else IMM_8S
    elif o in (0x6C, 0x6D):
        d.cls = C_INS
    elif o in (0x6E, 0x6F):
        d.cls = C_OUTS
    elif o in (0xC0, 0xC1):                          # shift group by imm8; /6 is SAL (= SHL) on the 186/286
        d.cls = C_SHIFT; d.alu = ALU_SHL if reg3 == 6 else 8 + reg3
        d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM; d.imm = IMM_8
    elif (o & 0xFC) == 0xD0 and reg3 == 6:          # D0-D3 /6: SAL too (the 8088's SETMO is gone)
        d.cls = C_SHIFT; d.alu = ALU_SHL; d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM
    elif o == 0xC8:
        d.cls = C_ENTER; d.imm = IMM_24; d.w = 1
    elif o == 0xC9:
        d.cls = C_LEAVE; d.w = 1
    else:
        return False
    return True


def _decode(opcode, modrm, c186=0):
    d = Dec()
    reg3 = (modrm >> 3) & 7
    d.prefix = 0; d.modrm = 0; d.moffs = 0; d.rd_rm = 0
    d.w = opcode & 1
    d.imm = IMM_NONE; d.cls = C_NOP; d.alu = ALU_ADD; d.dst = OP_NONE; d.src = OP_NONE
    o = opcode
    o0, o1, o3 = o & 1, (o >> 1) & 1, (o >> 3) & 1

    if c186 and _decode186(o, reg3, d):
        return d
    if _m(o, "00???0??"):
        d.cls = C_ALU; d.alu = (o >> 3) & 7; d.modrm = 1; d.rd_rm = 1
        d.dst = OP_REG if o1 else OP_RM
        d.src = OP_RM if o1 else OP_REG
    elif _m(o, "00???10?"):
        d.cls = C_ALU; d.alu = (o >> 3) & 7; d.dst = OP_ACC; d.src = OP_IMM
        d.imm = IMM_16 if o0 else IMM_8
    elif _m(o, "000??110"):
        d.cls = C_PUSH; d.src = OP_SREG; d.w = 1
    elif _m(o, "000??111"):
        d.cls = C_POP; d.dst = OP_SREG; d.w = 1
    elif _m(o, "001??110"):
        d.prefix = 1
    elif _m(o, "001??111"):
        d.cls = C_ALU; d.dst = OP_ACC
        d.alu, d.w = ((ALU_DAA, 0), (ALU_DAS, 0), (ALU_AAA, 1), (ALU_AAS, 1))[(o >> 3) & 3]
    elif _m(o, "0100????"):
        d.cls = C_ALU; d.alu = ALU_DEC if o3 else ALU_INC; d.dst = OP_OPREG; d.w = 1
    elif _m(o, "01010???"):
        d.cls = C_PUSH; d.src = OP_OPREG; d.w = 1
    elif _m(o, "01011???"):
        d.cls = C_POP; d.dst = OP_OPREG; d.w = 1
    elif _m(o, "011?????"):
        d.cls = C_JCC; d.imm = IMM_8S; d.w = 1
    elif _m(o, "100000??"):
        d.cls = C_ALU; d.alu = reg3; d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM; d.src = OP_IMM
        d.imm = {1: IMM_16, 3: IMM_8S}.get(o & 3, IMM_8)
    elif _m(o, "1000010?"):
        d.cls = C_ALU; d.alu = ALU_TEST; d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM; d.src = OP_REG
    elif _m(o, "1000011?"):
        d.cls = C_XCHG; d.modrm = 1; d.rd_rm = 1
    elif _m(o, "1000100?"):
        d.cls = C_MOV; d.modrm = 1; d.dst = OP_RM; d.src = OP_REG
    elif _m(o, "1000101?"):
        d.cls = C_MOV; d.modrm = 1; d.rd_rm = 1; d.dst = OP_REG; d.src = OP_RM
    elif o == 0x8C:
        d.cls = C_MOV; d.modrm = 1; d.w = 1; d.dst = OP_RM; d.src = OP_SREG
    elif o == 0x8D:
        d.cls = C_LEA; d.modrm = 1; d.w = 1
    elif o == 0x8E:
        d.cls = C_MOV; d.modrm = 1; d.rd_rm = 1; d.w = 1; d.dst = OP_SREG; d.src = OP_RM
    elif o == 0x8F:
        d.cls = C_POP; d.modrm = 1; d.w = 1; d.dst = OP_RM
    elif _m(o, "10010???"):
        d.cls = C_XCHG_AX; d.w = 1
    elif o == 0x98:
        d.cls = C_CBW
    elif o == 0x99:
        d.cls = C_CWD
    elif o == 0x9A:
        d.cls = C_CALL_FAR; d.imm = IMM_32; d.w = 1
    elif o == 0x9B:
        d.cls = C_NOP
    elif o == 0x9C:
        d.cls = C_PUSH; d.src = OP_FLAGS; d.w = 1
    elif o == 0x9D:
        d.cls = C_POP; d.dst = OP_FLAGS; d.w = 1
    elif o == 0x9E:
        d.cls = C_SAHF
    elif o == 0x9F:
        d.cls = C_LAHF
    elif _m(o, "1010000?"):
        d.cls = C_MOV; d.moffs = 1; d.rd_rm = 1; d.imm = IMM_16; d.dst = OP_ACC; d.src = OP_RM
    elif _m(o, "1010001?"):
        d.cls = C_MOV; d.moffs = 1; d.imm = IMM_16; d.dst = OP_RM; d.src = OP_ACC
    elif _m(o, "1010010?"):
        d.cls = C_MOVS
    elif _m(o, "1010011?"):
        d.cls = C_CMPS; d.alu = ALU_CMP
    elif _m(o, "1010100?"):
        d.cls = C_ALU; d.alu = ALU_TEST; d.dst = OP_ACC; d.src = OP_IMM
        d.imm = IMM_16 if o0 else IMM_8
    elif _m(o, "1010101?"):
        d.cls = C_STOS
    elif _m(o, "1010110?"):
        d.cls = C_LODS
    elif _m(o, "1010111?"):
        d.cls = C_SCAS; d.alu = ALU_CMP
    elif _m(o, "1011????"):
        d.cls = C_MOV; d.w = o3; d.dst = OP_OPREG; d.src = OP_IMM
        d.imm = IMM_16 if o3 else IMM_8
    elif _m(o, "1100?000"):
        d.cls = C_RETF if o3 else C_RET; d.imm = IMM_16; d.w = 1
    elif _m(o, "1100?010"):
        d.cls = C_RETF if o3 else C_RET; d.imm = IMM_16; d.w = 1
    elif _m(o, "1100?0?1"):
        d.cls = C_RETF if o3 else C_RET; d.w = 1
    elif _m(o, "1100010?"):
        d.cls = C_LXS; d.modrm = 1; d.rd_rm = 1; d.w = 1
    elif _m(o, "1100011?"):
        d.cls = C_MOV; d.modrm = 1; d.dst = OP_RM; d.src = OP_IMM
        d.imm = IMM_16 if o0 else IMM_8
    elif o == 0xCC:
        d.cls = C_INT3
    elif o == 0xCD:
        d.cls = C_INT; d.imm = IMM_8
    elif o == 0xCE:
        d.cls = C_INTO
    elif o == 0xCF:
        d.cls = C_IRET; d.w = 1
    elif _m(o, "110100??"):
        d.cls = C_SHIFT; d.alu = 8 + reg3; d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM
    elif o == 0xD4:
        d.cls = C_AAM; d.alu = ALU_OR; d.imm = IMM_8; d.w = 0
    elif o == 0xD5:
        d.cls = C_AAD; d.alu = ALU_ADD; d.imm = IMM_8; d.w = 0
    elif o == 0xD6:
        d.cls = C_SALC
    elif o == 0xD7:
        d.cls = C_XLAT
    elif _m(o, "11011???"):
        d.cls = C_NOP; d.modrm = 1
    elif _m(o, "111000??"):
        d.cls = C_JCXZ if (o & 3) == 3 else C_LOOP; d.imm = IMM_8S; d.w = 1
    elif _m(o, "1110010?"):
        d.cls = C_IN; d.imm = IMM_8
    elif _m(o, "1110011?"):
        d.cls = C_OUT; d.imm = IMM_8
    elif o == 0xE8:
        d.cls = C_CALL_REL; d.imm = IMM_16; d.w = 1
    elif o == 0xE9:
        d.cls = C_JMP_REL; d.imm = IMM_16; d.w = 1
    elif o == 0xEA:
        d.cls = C_JMP_FAR; d.imm = IMM_32; d.w = 1
    elif o == 0xEB:
        d.cls = C_JMP_REL; d.imm = IMM_8S; d.w = 1
    elif _m(o, "1110110?"):
        d.cls = C_IN
    elif _m(o, "1110111?"):
        d.cls = C_OUT
    elif _m(o, "111100??"):
        d.prefix = 1
    elif o == 0xF4:
        d.cls = C_HLT
    elif o == 0xF5:
        d.cls = C_FLAGOP
    elif _m(o, "1111011?"):
        d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM
        if reg3 in (0, 1):
            d.cls = C_ALU; d.alu = ALU_TEST; d.src = OP_IMM
            d.imm = IMM_16 if o0 else IMM_8
        elif reg3 == 2:
            d.cls = C_ALU; d.alu = ALU_NOT
        elif reg3 == 3:
            d.cls = C_ALU; d.alu = ALU_NEG
        else:
            d.cls = C_MULDIV
    elif o in (0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFD):
        d.cls = C_FLAGOP
    elif o == 0xFE:
        d.modrm = 1; d.rd_rm = 1; d.dst = OP_RM; d.w = 0
        if reg3 == 0:
            d.cls = C_ALU; d.alu = ALU_INC
        elif reg3 == 1:
            d.cls = C_ALU; d.alu = ALU_DEC
        else:
            d.cls = C_NOP
    elif o == 0xFF:
        d.modrm = 1; d.rd_rm = 1; d.w = 1
        if reg3 == 0:
            d.cls = C_ALU; d.alu = ALU_INC; d.dst = OP_RM
        elif reg3 == 1:
            d.cls = C_ALU; d.alu = ALU_DEC; d.dst = OP_RM
        elif reg3 == 2:
            d.cls = C_CALL_RM
        elif reg3 == 3:
            d.cls = C_CALL_FARM
        elif reg3 == 4:
            d.cls = C_JMP_RM
        elif reg3 == 5:
            d.cls = C_JMP_FARM
        else:
            d.cls = C_PUSH; d.src = OP_RM
    return d


# ----------------------------------------------------------------------
# cpu8088_core.sv + cpu8088_regs.sv
# ----------------------------------------------------------------------
class R:
    """Control registers (struct core_reg_t)."""
    FIELDS = ("state step opcode modrm disp imm imm2 fcnt pfx_seg_en pfx_seg pfx_rep "
              "pfx_repz ea_off ea_seg ta tb mdr b_seg b_off b_wdat b_w b_wr b_io b_hi "
              "b_last bus_idle cnt in_int int_vec nmi_q nmi_pend inhibit trap_arm "
              "ip_start").split()
    def __init__(self):
        for f in self.FIELDS:
            setattr(self, f, 0)

    def copy(self):
        n = R.__new__(R)
        n.__dict__ = self.__dict__.copy()
        return n


class Cpu:
    def __init__(self, bus_gap=1, c186=0):
        self.bus_gap = bus_gap
        self.c186 = c186                             # CPU186 parameter: 80186/80286 real-mode instructions
        self.reset()

    def reset(self):
        self.r = R()
        self.gpr = [0] * 8
        self.sreg = [0, 0xFFFF, 0, 0]
        self.ip = 0
        self.flags = 0xF002
        # muldiv unit: results appear one clock after start (the RTL takes ~19)
        self.md_pending = None
        self.md_done = 0
        self.md_out = (0, 0, 0, 0)

    def load(self, gpr, sreg, ip, flags):
        self.r = R()
        self.gpr = list(gpr)
        self.sreg = list(sreg)
        self.ip = ip & M16
        self.flags = (flags & FLAG_BITS) | 0xF002
        self.md_pending = None
        self.md_done = 0

    def rd_gpr(self, word, idx):
        if word:
            return self.gpr[idx]
        if idx & 4:
            return (self.gpr[idx & 3] >> 8) & 0xFF
        return self.gpr[idx & 3] & 0xFF

    def bus_out(self):
        """Bus outputs of cpu8088_core for the current state (before the clock edge).

        Returns (addr, rd, wr, io, inta, wdata). Strobes are 0/1.
        """
        r = self.r
        st_code = r.state in (S_FETCH, S_MODRM, S_DISP, S_IMM)
        st_bus = r.state == S_BUS
        st_inta = r.state == S_INTA
        bus_act = (st_code or st_bus or st_inta) and not r.bus_idle
        if st_bus:
            data_off = (r.b_off + r.b_hi) & M16
            addr = data_off if r.b_io else (((r.b_seg << 4) + data_off) & 0xFFFFF)
        else:
            addr = ((self.sreg[SR_CS] << 4) + self.ip) & 0xFFFFF
        rd = int(bool(bus_act and (st_code or (st_bus and not r.b_wr))))
        wr = int(bool(bus_act and st_bus and r.b_wr))
        io = int(bool(st_bus and r.b_io))
        inta = int(bool(bus_act and st_inta))
        wdata = (r.b_wdat >> 8) & 0xFF if r.b_hi else r.b_wdat & 0xFF
        return addr, rd, wr, io, inta, wdata

    # One clock. bus_read(addr, io, inta) -> byte, bus_write(addr, io, byte).
    def clock(self, bus_read, bus_write, ready=1, intr=0, nmi=0, dbg_hold=0):
        r = self.r
        rn = r.copy()
        gpr, sreg, ip, flags = self.gpr, self.sreg, self.ip, self.flags
        ax, cx, dx, bx, sp, bp, si, di = gpr
        es, cs, ss = sreg[SR_ES], sreg[SR_CS], sreg[SR_SS]

        d = decode(r.opcode, r.modrm, self.c186)
        ea_disp_len, ea_val, ea_use_ss = ea_calc(r.modrm, r.disp, bx, bp, si, di)
        alu_res, alu_flags = alu(d.alu, d.w, r.ta, r.tb, flags)

        # muldiv inputs
        if d.cls == C_AAM:
            md_op, md_w, md_a, md_b = 2, 0, ax & 0xFF, r.imm
            md_flip = 0
        elif d.cls == C_IMUL3:                          # IMUL r16, r/m16, imm: signed 16 x 16
            md_op, md_w, md_a, md_b = 1, 1, r.ta, r.imm
            md_flip = 0
        elif d.cls == C_AAD:
            md_op, md_w, md_a, md_b = 0, 0, (ax >> 8) & 0xFF, r.imm
            md_flip = 0
        else:
            md_op, md_w, md_a, md_b = (r.modrm >> 3) & 3, d.w, (dx << 16) | ax, r.ta
            md_flip = int(bool(r.pfx_rep) and ((r.modrm >> 3) & 3) == 3)
        md_done = self.md_done
        md_err, md_ovf, md_lo, md_hi = self.md_out

        # operand values
        f_rm = r.modrm & 7
        f_reg = (r.modrm >> 3) & 7
        f_opreg = r.opcode & 7
        rm_is_mem = d.moffs | (d.modrm & int((r.modrm >> 6) != 3))
        dseg = r.pfx_seg if r.pfx_seg_en else SR_DS
        dsegv = sreg[dseg]
        eff_off = r.imm if d.moffs else r.ea_off
        eff_seg = dseg if d.moffs else r.ea_seg
        eff_segv = sreg[eff_seg]
        sreg_idx = ((r.modrm >> 3) & 3) if d.modrm else ((r.opcode >> 3) & 3)
        rm_val = r.mdr if rm_is_mem else self.rd_gpr(d.w, f_rm)
        reg_val = self.rd_gpr(d.w, f_reg)
        acc_val = self.rd_gpr(d.w, R_AX)
        opreg_val = self.rd_gpr(d.w, f_opreg)
        sreg_val = sreg[sreg_idx]

        def opval(sel):
            return {OP_RM: rm_val, OP_REG: reg_val, OP_ACC: acc_val, OP_OPREG: opreg_val,
                    OP_SREG: sreg_val, OP_IMM: r.imm, OP_FLAGS: flags}.get(sel, 0)

        dst_val = opval(d.dst)
        src_val = opval(d.src)
        sp_m2 = (sp - 2) & M16
        sp_p2 = (sp + 2) & M16
        src_is_sp = (d.src == OP_OPREG and f_opreg == R_SP) or \
                    (d.src == OP_RM and not rm_is_mem and f_rm == R_SP)
        push_val = sp_m2 if src_is_sp else src_val
        str_delta = {(0, 0): 1, (0, 1): 2, (1, 0): 0xFFFF, (1, 1): 0xFFFE}[(bit(flags, F_DF), d.w)]
        ip_rel = (ip + r.imm) & M16
        jb = [bit(flags, F_OF), bit(flags, F_CF), bit(flags, F_ZF),
              bit(flags, F_CF) | bit(flags, F_ZF), bit(flags, F_SF), bit(flags, F_PF),
              bit(flags, F_SF) ^ bit(flags, F_OF),
              bit(flags, F_ZF) | (bit(flags, F_SF) ^ bit(flags, F_OF))][(r.opcode >> 1) & 7]
        jcc_take = jb ^ (r.opcode & 1)
        irq_pend = r.nmi_pend | (intr & bit(flags, F_IF)) | r.trap_arm
        io_port = dx if (r.opcode >> 3) & 1 else (r.imm & 0xFF)
        alu_wr = d.alu != ALU_CMP and d.alu != ALU_TEST
        vec_off = (r.int_vec << 2) & M16
        xlat_off = (bx + (ax & 0xFF)) & M16

        # bus outputs
        st_code = r.state in (S_FETCH, S_MODRM, S_DISP, S_IMM)
        st_bus = r.state == S_BUS
        st_inta = r.state == S_INTA
        bus_act = (st_code or st_bus or st_inta) and not r.bus_idle
        xfer_done = int(bool(bus_act and ready))
        data_off = (r.b_off + r.b_hi) & M16
        if st_bus:
            addr = data_off if r.b_io else (((r.b_seg << 4) + data_off) & 0xFFFFF)
        else:
            addr = ((cs << 4) + ip) & 0xFFFFF
        rd = bus_act and (st_code or (st_bus and not r.b_wr))
        wr = bus_act and st_bus and r.b_wr
        io = st_bus and r.b_io
        inta = bus_act and st_inta
        wdata = (r.b_wdat >> 8) & 0xFF if r.b_hi else r.b_wdat & 0xFF
        rdata = 0
        if xfer_done:
            if rd or inta:
                rdata = bus_read(addr, int(io), int(inta)) & 0xFF
            elif wr:
                bus_write(addr, int(io), wdata)

        # register file write commands
        W = {"wa_en": 0, "wa_w": 1, "wa_idx": R_AX, "wa_data": 0,
             "wb_en": 0, "wb_idx": R_SP, "wb_data": 0,
             "ws_en": 0, "ws_idx": SR_CS, "ws_data": 0,
             "wip_en": 0, "wip_data": (ip + 1) & M16,
             "wf_en": 0, "wf_data": flags}
        md_start = 0
        wdst_en = 0
        wdst_sel = d.dst
        wdst_val = 0
        is_cmp_str = d.cls in (C_CMPS, C_SCAS)

        def bus(segv, off, word, write, iosp, data, last):
            rn.b_seg = segv & M16; rn.b_off = off & M16; rn.b_w = int(word); rn.b_wr = write
            rn.b_io = iosp; rn.b_wdat = data & M16; rn.b_last = last; rn.b_hi = 0
            rn.state = S_BUS

        def mem_rd(segv, off, word):
            bus(segv, off, word, 0, 0, 0, 0)

        def mem_wr(segv, off, word, data, last):
            bus(segv, off, word, 1, 0, data, last)

        def push(data, last):
            W["wb_en"] = 1; W["wb_idx"] = R_SP; W["wb_data"] = sp_m2
            bus(ss, sp_m2, 1, 1, 0, data, last)

        def pop():
            W["wb_en"] = 1; W["wb_idx"] = R_SP; W["wb_data"] = sp_p2
            bus(ss, sp, 1, 0, 0, 0, 0)

        def cpu_int(vec):
            rn.in_int = 1; rn.int_vec = vec & 0xFF; rn.step = 0; rn.state = S_EXEC

        def wa(w_, idx, data):
            W["wa_en"] = 1; W["wa_w"] = int(w_); W["wa_idx"] = idx; W["wa_data"] = data & M16

        def wb(idx, data):
            W["wb_en"] = 1; W["wb_idx"] = idx; W["wb_data"] = data & M16

        def ws(idx, data):
            W["ws_en"] = 1; W["ws_idx"] = idx; W["ws_data"] = data & M16

        def wip(data):
            W["wip_en"] = 1; W["wip_data"] = data & M16

        def wf(data):
            W["wf_en"] = 1; W["wf_data"] = data & M16

        rn.bus_idle = xfer_done if (self.bus_gap or st_inta) else 0
        rn.nmi_q = nmi
        if nmi and not r.nmi_q:
            rn.nmi_pend = 1

        st = r.state
        if st == S_NEXT:
            if not dbg_hold:
                rn.pfx_seg_en = 0; rn.pfx_rep = 0; rn.pfx_repz = 0
                rn.step = 0; rn.fcnt = 0; rn.in_int = 0; rn.inhibit = 0
                rn.ip_start = ip
                if not r.inhibit and r.trap_arm:
                    rn.trap_arm = 0
                    cpu_int(1)
                elif not r.inhibit and r.nmi_pend:
                    rn.nmi_pend = 0
                    cpu_int(2)
                elif not r.inhibit and intr and bit(flags, F_IF):
                    rn.state = S_INTA
                else:
                    rn.trap_arm = bit(flags, F_TF)
                    rn.state = S_FETCH

        elif st == S_INTA:
            if xfer_done:
                if r.fcnt == 0:
                    rn.fcnt = 1
                else:
                    cpu_int(rdata)

        elif st == S_FETCH:
            if xfer_done:
                rn.opcode = rdata
                W["wip_en"] = 1
                rn.state = S_DECODE

        elif st == S_DECODE:
            rn.step = 0; rn.fcnt = 0
            if d.prefix:
                if (r.opcode >> 5) == 1:
                    rn.pfx_seg_en = 1
                    rn.pfx_seg = (r.opcode >> 3) & 3
                elif (r.opcode >> 1) & 1:
                    rn.pfx_rep = 1
                    rn.pfx_repz = r.opcode & 1
                rn.state = S_FETCH
            elif d.modrm:
                rn.state = S_MODRM
            elif d.imm != IMM_NONE:
                rn.state = S_IMM
            else:
                rn.state = S_EXEC

        elif st == S_MODRM:
            if xfer_done:
                rn.modrm = rdata
                W["wip_en"] = 1
                rn.state = S_MODRM2

        elif st == S_MODRM2:
            rn.fcnt = 0; rn.disp = 0
            rn.state = S_DISP if ea_disp_len != 0 else S_EA

        elif st == S_DISP:
            if xfer_done:
                W["wip_en"] = 1
                if r.fcnt == 0:
                    if ea_disp_len == 1:
                        rn.disp = rdata | (0xFF00 if rdata & 0x80 else 0)
                        rn.state = S_EA
                    else:
                        rn.disp = (r.disp & 0xFF00) | rdata
                        rn.fcnt = 1
                else:
                    rn.disp = (r.disp & 0x00FF) | (rdata << 8)
                    rn.state = S_EA

        elif st == S_EA:
            rn.ea_off = ea_val
            rn.ea_seg = r.pfx_seg if r.pfx_seg_en else (SR_SS if ea_use_ss else SR_DS)
            rn.fcnt = 0
            rn.state = S_IMM if d.imm != IMM_NONE else S_OPER

        elif st == S_IMM:
            if xfer_done:
                W["wip_en"] = 1
                if r.fcnt == 0:
                    if d.imm == IMM_8:
                        rn.imm = rdata; rn.state = S_OPER
                    elif d.imm == IMM_8S:
                        rn.imm = rdata | (0xFF00 if rdata & 0x80 else 0); rn.state = S_OPER
                    else:
                        rn.imm = (r.imm & 0xFF00) | rdata; rn.fcnt = 1
                elif r.fcnt == 1:
                    rn.imm = (r.imm & 0x00FF) | (rdata << 8)
                    if d.imm in (IMM_32, IMM_24):
                        rn.fcnt = 2
                    else:
                        rn.state = S_OPER
                elif r.fcnt == 2:
                    if d.imm == IMM_24:
                        rn.imm2 = rdata; rn.state = S_OPER
                    else:
                        rn.imm2 = (r.imm2 & 0xFF00) | rdata; rn.fcnt = 3
                else:
                    rn.imm2 = (r.imm2 & 0x00FF) | (rdata << 8); rn.state = S_OPER

        elif st == S_OPER:
            rn.step = 0
            if d.rd_rm and rm_is_mem:
                mem_rd(eff_segv, eff_off, d.w)
            else:
                rn.state = S_EXEC

        elif st == S_BUS:
            if xfer_done:
                if not r.b_wr:
                    if not r.b_hi:
                        rn.mdr = rdata
                    else:
                        rn.mdr = (r.mdr & 0x00FF) | (rdata << 8)
                if r.b_w and not r.b_hi:
                    rn.b_hi = 1
                else:
                    rn.state = S_NEXT if r.b_last else S_EXEC

        elif st == S_HALT:
            if r.nmi_pend or (intr and bit(flags, F_IF)) or r.trap_arm:
                rn.state = S_NEXT

        elif st == S_EXEC:
            c = d.cls
            if r.in_int:
                if r.step == 0:
                    push(flags, 0); rn.step = 1
                elif r.step == 1:
                    wf(setbit(setbit(flags, F_IF, 0), F_TF, 0))
                    push(cs, 0); rn.step = 2
                elif r.step == 2:
                    push(ip, 0); rn.step = 3
                elif r.step == 3:
                    mem_rd(0, vec_off, 1); rn.step = 4
                elif r.step == 4:
                    rn.ta = r.mdr
                    mem_rd(0, vec_off + 2, 1); rn.step = 5
                else:
                    wip(r.ta); ws(SR_CS, r.mdr); rn.in_int = 0; rn.state = S_NEXT

            elif c == C_ALU:
                if r.step == 0:
                    rn.ta = dst_val; rn.tb = src_val; rn.step = 1
                else:
                    wf(alu_flags)
                    if alu_wr:
                        wdst_en = 1; wdst_val = alu_res
                    else:
                        rn.state = S_NEXT

            elif c == C_MOV:
                wdst_en = 1; wdst_val = src_val

            elif c == C_XCHG:
                if r.step == 0:
                    rn.ta = reg_val; rn.tb = rm_val; rn.step = 1
                elif r.step == 1:
                    wa(d.w, f_reg, r.tb); rn.step = 2
                else:
                    wdst_en = 1; wdst_sel = OP_RM; wdst_val = r.ta

            elif c == C_XCHG_AX:
                wa(1, R_AX, opreg_val); wb(f_opreg, ax); rn.state = S_NEXT

            elif c == C_LEA:
                wa(1, f_reg, r.ea_off); rn.state = S_NEXT

            elif c == C_LXS:
                if r.step == 0:
                    rn.ta = r.mdr
                    mem_rd(eff_segv, eff_off + 2, 1); rn.step = 1
                else:
                    wa(1, f_reg, r.ta)
                    ws(SR_DS if r.opcode & 1 else SR_ES, r.mdr)
                    rn.state = S_NEXT

            elif c == C_PUSH:
                push(push_val, 1)

            elif c == C_POP:
                if r.step == 0:
                    pop(); rn.step = 1
                else:
                    wdst_en = 1; wdst_val = r.mdr

            elif c == C_JCC:
                if jcc_take:
                    wip(ip_rel)
                rn.state = S_NEXT

            elif c == C_JMP_REL:
                wip(ip_rel); rn.state = S_NEXT

            elif c == C_JMP_FAR:
                wip(r.imm); ws(SR_CS, r.imm2); rn.state = S_NEXT

            elif c == C_JMP_RM:
                wip(rm_val); rn.state = S_NEXT

            elif c == C_JMP_FARM:
                if r.step == 0:
                    rn.ta = r.mdr
                    mem_rd(eff_segv, eff_off + 2, 1); rn.step = 1
                else:
                    wip(r.ta); ws(SR_CS, r.mdr); rn.state = S_NEXT

            elif c == C_CALL_REL:
                push(ip, 1); wip(ip_rel)

            elif c == C_CALL_RM:
                push(ip, 1); wip(rm_val)

            elif c == C_CALL_FAR:
                if r.step == 0:
                    push(cs, 0); rn.step = 1
                else:
                    push(ip, 1); wip(r.imm); ws(SR_CS, r.imm2)

            elif c == C_CALL_FARM:
                if r.step == 0:
                    rn.ta = r.mdr
                    mem_rd(eff_segv, eff_off + 2, 1); rn.step = 1
                elif r.step == 1:
                    push(cs, 0); rn.step = 2
                else:
                    push(ip, 1); wip(r.ta); ws(SR_CS, r.mdr)

            elif c == C_RET:
                if r.step == 0:
                    pop(); rn.step = 1
                else:
                    wip(r.mdr)
                    if d.imm == IMM_16:
                        wb(R_SP, sp + r.imm)
                    rn.state = S_NEXT

            elif c == C_RETF:
                if r.step == 0:
                    pop(); rn.step = 1
                elif r.step == 1:
                    wip(r.mdr); pop(); rn.step = 2
                else:
                    ws(SR_CS, r.mdr)
                    if d.imm == IMM_16:
                        wb(R_SP, sp + r.imm)
                    rn.state = S_NEXT

            elif c == C_IRET:
                if r.step == 0:
                    pop(); rn.step = 1
                elif r.step == 1:
                    wip(r.mdr); pop(); rn.step = 2
                elif r.step == 2:
                    ws(SR_CS, r.mdr); pop(); rn.step = 3
                else:
                    wf(r.mdr); rn.state = S_NEXT

            elif c == C_LOOP:
                wa(1, R_CX, cx - 1)
                if cx != 1 and (((r.opcode >> 1) & 1) or bit(flags, F_ZF) == (r.opcode & 1)):
                    wip(ip_rel)
                rn.state = S_NEXT

            elif c == C_JCXZ:
                if cx == 0:
                    wip(ip_rel)
                rn.state = S_NEXT

            elif c == C_INT3:
                cpu_int(3)
            elif c == C_INT:
                cpu_int(r.imm & 0xFF)
            elif c == C_INTO:
                if bit(flags, F_OF):
                    cpu_int(4)
                else:
                    rn.state = S_NEXT
            elif c == C_HLT:
                rn.state = S_HALT

            elif c == C_FLAGOP:
                n = r.opcode & 0xF
                f = flags
                if n == 0x5:
                    f = setbit(f, F_CF, 1 ^ bit(flags, F_CF))
                elif n == 0x8:
                    f = setbit(f, F_CF, 0)
                elif n == 0x9:
                    f = setbit(f, F_CF, 1)
                elif n == 0xA:
                    f = setbit(f, F_IF, 0)
                elif n == 0xB:
                    f = setbit(f, F_IF, 1); rn.inhibit = 1
                elif n == 0xC:
                    f = setbit(f, F_DF, 0)
                else:
                    f = setbit(f, F_DF, 1)
                wf(f); rn.state = S_NEXT

            elif c == C_CBW:
                wa(1, R_AX, (ax & 0xFF) | (0xFF00 if ax & 0x80 else 0)); rn.state = S_NEXT
            elif c == C_CWD:
                wa(1, R_DX, 0xFFFF if ax & 0x8000 else 0); rn.state = S_NEXT
            elif c == C_SAHF:
                wf((flags & 0xFF00) | ((ax >> 8) & 0xFF)); rn.state = S_NEXT
            elif c == C_LAHF:
                wa(0, 4, flags & 0xFF); rn.state = S_NEXT
            elif c == C_SALC:
                wa(0, 0, 0xFF if bit(flags, F_CF) else 0); rn.state = S_NEXT

            elif c == C_XLAT:
                if r.step == 0:
                    mem_rd(dsegv, xlat_off, 0); rn.step = 1
                else:
                    wa(0, 0, r.mdr); rn.state = S_NEXT

            elif c == C_IN:
                if r.step == 0:
                    bus(0, io_port, d.w, 0, 1, 0, 0); rn.step = 1
                else:
                    wa(d.w, 0, r.mdr); rn.state = S_NEXT

            elif c == C_OUT:
                bus(0, io_port, d.w, 1, 1, ax, 1)

            elif c == C_SHIFT:
                if r.step == 0:
                    rn.ta = rm_val
                    if not (r.opcode >> 4) & 1:              # C0/C1: count from the immediate, 5 bits
                        rn.cnt = r.imm & 0x1F
                    elif (r.opcode >> 1) & 1:                # D2/D3: count from CL (5 bits on the 186/286)
                        rn.cnt = (cx & 0x1F) if self.c186 else (cx & 0xFF)
                    else:
                        rn.cnt = 1
                    rn.step = 1
                elif r.step == 1:
                    if r.cnt == 0:
                        rn.step = 2
                    else:
                        rn.ta = alu_res; wf(alu_flags); rn.cnt = r.cnt - 1
                else:
                    wdst_en = 1; wdst_sel = OP_RM; wdst_val = r.ta

            elif c == C_MULDIV:
                is_div = (r.modrm >> 4) & 1
                if r.step == 0:
                    rn.ta = rm_val; rn.step = 1
                elif r.step == 1:
                    md_start = 1; rn.step = 2
                else:
                    if md_done:
                        if is_div and md_err:
                            cpu_int(0)
                        else:
                            wa(1, R_AX, md_lo)
                            if d.w:
                                wb(R_DX, md_hi)
                            if not is_div:
                                wf(setbit(setbit(flags, F_CF, md_ovf), F_OF, md_ovf))
                            rn.state = S_NEXT

            elif c == C_AAM:
                if r.step == 0:
                    md_start = 1; rn.step = 1
                elif r.step == 1:
                    if md_done:
                        if md_err:
                            wf(setbit(setbit(setbit(flags, F_SF, 0), F_ZF, 1), F_PF, 1))
                            cpu_int(0)
                        else:
                            wa(1, R_AX, ((md_lo & 0xFF) << 8) | (md_lo >> 8))
                            rn.ta = md_lo >> 8; rn.tb = 0; rn.step = 2
                else:
                    wf(alu_flags); rn.state = S_NEXT

            elif c == C_AAD:
                if r.step == 0:
                    md_start = 1; rn.step = 1
                elif r.step == 1:
                    if md_done:
                        rn.ta = ax & 0xFF; rn.tb = md_lo & 0xFF; rn.step = 2
                else:
                    wa(1, R_AX, alu_res & 0xFF); wf(alu_flags); rn.state = S_NEXT

            elif c == C_PUSHA:                           # push AX CX DX BX (old SP) BP SI DI
                if r.step == 0:
                    rn.ta = sp
                    push(ax, 0); rn.step = 1
                else:
                    v = r.ta if r.step == 4 else gpr[r.step]
                    push(v, int(r.step == 7)); rn.step = r.step + 1

            elif c == C_POPA:                            # pop DI SI BP (skip) BX DX CX AX
                if r.step == 0:
                    pop(); rn.step = 1
                elif r.step < 8:
                    idx = 8 - r.step
                    if idx != R_SP:
                        wa(1, idx, r.mdr)
                    pop(); rn.step = r.step + 1
                else:
                    wa(1, R_AX, r.mdr); rn.state = S_NEXT

            elif c == C_BOUND:                           # INT 5 if reg is outside [lower, upper] (signed)
                if r.step == 0:
                    if not rm_is_mem:                    # register operand: invalid opcode, INT 6
                        wip(r.ip_start); cpu_int(6)
                    else:
                        rn.ta = r.mdr
                        mem_rd(eff_segv, eff_off + 2, 1); rn.step = 1
                else:
                    def sx(v):
                        return v - 0x10000 if v & 0x8000 else v
                    if sx(reg_val) < sx(r.ta) or sx(reg_val) > sx(r.mdr):
                        wip(r.ip_start); cpu_int(5)
                    else:
                        rn.state = S_NEXT

            elif c == C_IMUL3:                           # reg = r/m * imm, CF = OF = result did not fit
                if r.step == 0:
                    rn.ta = rm_val; rn.step = 1
                elif r.step == 1:
                    md_start = 1; rn.step = 2
                elif md_done:
                    wa(1, f_reg, md_lo)
                    wf(setbit(setbit(flags, F_CF, md_ovf), F_OF, md_ovf))
                    rn.state = S_NEXT

            elif c == C_ENTER:                           # ENTER alloc (imm), level (imm2 mod 32)
                if r.step == 0:
                    rn.cnt = r.imm2 & 0x1F
                    rn.tb = sp_m2                        # the new frame pointer
                    rn.disp = bp                         # walks down the old frame's display
                    push(bp, 0); rn.step = 1
                elif r.step == 1:
                    if r.cnt == 0:
                        wa(1, R_BP, r.tb); wb(R_SP, sp - r.imm); rn.state = S_NEXT
                    elif r.cnt == 1:
                        push(r.tb, 0); rn.step = 3
                    else:
                        rn.disp = (r.disp - 2) & M16
                        mem_rd(ss, r.disp - 2, 1); rn.step = 2
                elif r.step == 2:
                    push(r.mdr, 0); rn.cnt = r.cnt - 1; rn.step = 1
                else:
                    wa(1, R_BP, r.tb); wb(R_SP, sp - r.imm); rn.state = S_NEXT

            elif c == C_LEAVE:                           # SP = BP, pop BP
                if r.step == 0:
                    wb(R_SP, bp); rn.step = 1
                elif r.step == 1:
                    pop(); rn.step = 2
                else:
                    wa(1, R_BP, r.mdr); rn.state = S_NEXT

            elif c in (C_MOVS, C_STOS, C_LODS, C_CMPS, C_SCAS, C_INS, C_OUTS):
                if r.step == ST_TAIL:
                    if not r.pfx_rep:
                        rn.state = S_NEXT
                    else:
                        wa(1, R_CX, cx - 1)
                        if is_cmp_str and bit(flags, F_ZF) != r.pfx_repz:
                            rn.state = S_NEXT
                        elif cx == 1:
                            rn.state = S_NEXT
                        elif irq_pend:
                            wip(r.ip_start); rn.state = S_NEXT
                        else:
                            rn.step = 0
                elif r.step == 0 and r.pfx_rep and cx == 0:
                    rn.state = S_NEXT
                elif c == C_MOVS:
                    if r.step == 0:
                        mem_rd(dsegv, si, d.w); rn.step = 1
                    else:
                        mem_wr(es, di, d.w, r.mdr, 0)
                        wa(1, R_SI, si + str_delta); wb(R_DI, di + str_delta)
                        rn.step = ST_TAIL
                elif c == C_STOS:
                    mem_wr(es, di, d.w, ax, 0)
                    wb(R_DI, di + str_delta); rn.step = ST_TAIL
                elif c == C_INS:                         # port DX -> ES:DI
                    if r.step == 0:
                        bus(0, dx, d.w, 0, 1, 0, 0); rn.step = 1
                    else:
                        mem_wr(es, di, d.w, r.mdr, 0)
                        wb(R_DI, di + str_delta); rn.step = ST_TAIL
                elif c == C_OUTS:                        # DS:SI (or override) -> port DX
                    if r.step == 0:
                        mem_rd(dsegv, si, d.w); wb(R_SI, si + str_delta); rn.step = 1
                    else:
                        bus(0, dx, d.w, 1, 1, r.mdr, 0); rn.step = ST_TAIL
                elif c == C_LODS:
                    if r.step == 0:
                        mem_rd(dsegv, si, d.w); wb(R_SI, si + str_delta); rn.step = 1
                    else:
                        wa(d.w, 0, r.mdr); rn.step = ST_TAIL
                elif c == C_CMPS:
                    if r.step == 0:
                        mem_rd(dsegv, si, d.w); wb(R_SI, si + str_delta); rn.step = 1
                    elif r.step == 1:
                        rn.ta = r.mdr
                        mem_rd(es, di, d.w); wb(R_DI, di + str_delta); rn.step = 2
                    elif r.step == 2:
                        rn.tb = r.mdr; rn.step = 3
                    else:
                        wf(alu_flags); rn.step = ST_TAIL
                else:
                    if r.step == 0:
                        mem_rd(es, di, d.w); wb(R_DI, di + str_delta); rn.step = 1
                    elif r.step == 1:
                        rn.ta = acc_val; rn.tb = r.mdr; rn.step = 2
                    else:
                        wf(alu_flags); rn.step = ST_TAIL
            else:
                rn.state = S_NEXT
        else:
            rn.state = S_NEXT

        # common destination write
        inhibit_set = 0
        if wdst_en:
            rn.state = S_NEXT
            if wdst_sel == OP_RM:
                if rm_is_mem:
                    mem_wr(eff_segv, eff_off, d.w, wdst_val, 1)
                else:
                    wa(d.w, f_rm, wdst_val)
            elif wdst_sel == OP_REG:
                wa(d.w, f_reg, wdst_val)
            elif wdst_sel == OP_ACC:
                wa(d.w, 0, wdst_val)
            elif wdst_sel == OP_OPREG:
                wa(d.w, f_opreg, wdst_val)
            elif wdst_sel == OP_SREG:
                ws(sreg_idx, wdst_val); rn.inhibit = 1
            elif wdst_sel == OP_FLAGS:
                wf(wdst_val)

        # ---- clock edge: muldiv unit ----
        self.md_done = 0
        if self.md_pending is not None:
            self.md_out = self.md_pending
            self.md_pending = None
            self.md_done = 1
        if md_start:
            self.md_pending = muldiv(md_op, md_w, md_a, md_b, md_flip)

        # ---- clock edge: register file ----
        if W["wa_en"]:
            idx, data = W["wa_idx"], W["wa_data"]
            if W["wa_w"]:
                self.gpr[idx] = data & M16
            elif idx & 4:
                self.gpr[idx & 3] = (self.gpr[idx & 3] & 0x00FF) | ((data & 0xFF) << 8)
            else:
                self.gpr[idx & 3] = (self.gpr[idx & 3] & 0xFF00) | (data & 0xFF)
        if W["wb_en"]:
            self.gpr[W["wb_idx"]] = W["wb_data"] & M16
        if W["ws_en"]:
            self.sreg[W["ws_idx"]] = W["ws_data"] & M16
        if W["wip_en"]:
            self.ip = W["wip_data"] & M16
        if W["wf_en"]:
            self.flags = (W["wf_data"] & FLAG_BITS) | 0xF002

        self.r = rn
