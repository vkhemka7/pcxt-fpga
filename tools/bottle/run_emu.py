import sys, time
sys.path.insert(0, '.')
import bottle_design as bd
from emu8086 import Cpu

NFR = int(sys.argv[1]) if len(sys.argv) > 1 else 110
prog = open('GPUBOTL.COM', 'rb').read()
SEG = 0x1000
mem = bytearray(1 << 20)
mem[SEG * 16 + 0x100: SEG * 16 + 0x100 + len(prog)] = prog
words, lo = [], [None]
def pin(p):
    if p == 0x2C2: return 0x24
    if p == 0x2C3: return 0
    return 0xFF
def pout(p, v):
    if p == 0x2C0: lo[0] = v
    elif p == 0x2C1: words.append(lo[0] | (v << 8))
cpu = Cpu(mem, pin, pout)
cpu.s = [SEG] * 4
cpu.ip = 0x100
cpu.r[4] = 0xFFFE
KEYS, FRAME = 0x718, 0x146
n = -1
marks, icounts = [], []
t0 = time.time()
while True:
    if cpu.ip == FRAME:
        n += 1
        marks.append(len(words)); icounts.append((cpu.icount, cpu.muldiv, cpu.mem_ops))
        if n == NFR: break
        base = SEG * 16 + KEYS
        for i in range(128): mem[base + i] = 0
        for k, v in bd.demo_script(n).items(): mem[base + k] = 0x80 if v else 0
    if mem[SEG*16 + cpu.ip] == 0xCD and cpu.ip > 0x146:
        print('int at', hex(cpu.ip)); break
    cpu.step()
print('emu time %.1fs' % (time.time() - t0))
ref = list(bd.SETUP)
sim = bd.Sim()
fr = []
for i in range(NFR):
    fw = bd.frame_words(sim, bd.demo_script(i), i)
    fr.append(len(ref)); ref += fw
ok = True
if words[:len(bd.SETUP)] != bd.SETUP:
    i = next(i for i,(a,b) in enumerate(zip(words, bd.SETUP)) if a != b) if any(a!=b for a,b in zip(words,bd.SETUP)) else min(len(words),len(bd.SETUP))
    print('SETUP mismatch at', i, len(words), len(bd.SETUP)); ok = False
for i in range(NFR):
    a = words[marks[i]:marks[i+1]]
    b = ref[fr[i]: fr[i]+ (fr[i+1]-fr[i] if i+1 < NFR else len(ref)-fr[i])]
    if a != b:
        j = next((j for j,(x,y) in enumerate(zip(a,b)) if x != y), min(len(a),len(b)))
        print('frame', i, 'mismatch at word', j, 'len', len(a), len(b), 'emu', [hex(x) for x in a[j:j+6]], 'ref', [hex(x) for x in b[j:j+6]])
        ok = False
        break
print('OK' if ok else 'FAIL')
d = [(icounts[i+1][0]-icounts[i][0], icounts[i+1][1]-icounts[i][1], icounts[i+1][2]-icounts[i][2]) for i in range(len(icounts)-1)]
print('per frame instr/muldiv/memops: first', d[:2], 'max', max(d))
import pickle; pickle.dump((words, marks), open('/tmp/emu_words.pkl','wb'))
