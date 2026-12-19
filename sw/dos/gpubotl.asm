[map symbols botl.map]
; gpubotl.asm: GPUBOTL.COM, an interactive 3D water bottle on our polygon GPU (docs/gpu_design.md).
; Hold the arrow keys to tilt the bottle, Space shakes it, R resets, Esc quits.
; The 8088 runs the physics: the bottle tilt (springs), the water surface wanting to stay level (a lagging spring:
; the slosh), and ripples (a wave equation on 65 surface points). It then sends the GPU one rotation matrix and the
; 97 water vertices per frame; the GPU transforms, projects, lights, depth-sorts and draws the table, the back of the
; glass, the water and the glass highlights (texel 0 transparent).
; The reference is tools/bottle/bottle_design.py: this program sends the GPU exactly the words it computes.
;
;   python3 bottle_design.py          (makes botl_equ.inc and botl_data.inc)
;   nasm -f bin -o GPUBOTL.COM gpubotl.asm

        cpu     8086
        org     100h

%include "botl_equ.inc"

GPU     equ     2C0h

%macro  HI14 2                  ; 32-bit %1:%2 >> 14, result in %1 (floor)
        shl     %2, 1
        rcl     %1, 1
        shl     %2, 1
        rcl     %1, 1
%endmacro

%macro  SAT 2                   ; AX = min(max(AX, -%1... ), ...): clamp AX to [%1, %2] (signed)
        cmp     ax, %2
        jle     %%a
        mov     ax, %2
%%a:    cmp     ax, %1
        jge     %%b
        mov     ax, %1
%%b:
%endmacro

start:
        cld
        mov     dx, 3C8h                ; palette, all 256 entries
        xor     al, al
        out     dx, al
        inc     dx
        mov     si, pal
        mov     cx, 768
.pal:   lodsb
        out     dx, al
        loop    .pal

        xor     ax, ax                  ; our keyboard handler: a key-down table
        mov     es, ax
        cli
        mov     ax, [es:9*4]
        mov     [old9], ax
        mov     ax, [es:9*4+2]
        mov     [old9+2], ax
        mov     word [es:9*4], kbint
        mov     [es:9*4+2], cs
        sti
        push    ds
        pop     es                      ; ES = DS from here on (stosw into the frame buffer)

        mov     si, setup_words         ; meshes, texture, projection
        mov     cx, SETUP_N
        call    send
        mov     dx, GPU + 4             ; show the GPU picture
        mov     al, 1
        out     dx, al
        call    reset_state

frame:  call    physics
        call    build
        mov     si, fbuf
        call    send
        xor     byte [fpar], 1
        cmp     byte [keys + 01h], 0    ; Esc
        je      frame

        mov     dx, GPU + 4             ; picture off, keyboard back, text mode, exit
        xor     al, al
        out     dx, al
        xor     ax, ax
        mov     es, ax
        cli
        mov     ax, [old9]
        mov     [es:9*4], ax
        mov     ax, [old9+2]
        mov     [es:9*4+2], ax
        sti
        mov     ax, 0003h
        int     10h
        mov     ax, 4C00h
        int     21h

; ------------------------------------------------------------------ send CX words at DS:SI, 400 at a time
send:
.chunk: jcxz    .done
        mov     bp, cx
        cmp     bp, 400
        jbe     .room
        mov     bp, 400
.room:  mov     dx, GPU + 2             ; wait for half of the FIFO (512 words) to be free
.wait:  in      al, dx
        test    al, 20h
        jz      .wait
        mov     dx, GPU
        sub     cx, bp
.word:  lodsw
        out     dx, ax
        dec     bp
        jnz     .word
        jmp     .chunk
.done:  ret

; ------------------------------------------------------------------ keyboard: key-down table
kbint:  push    ax
        push    bx
        in      al, 60h
        mov     ah, al
        in      al, 61h                 ; acknowledge (pulse port B bit 7)
        or      al, 80h
        out     61h, al
        and     al, 7Fh
        out     61h, al
        cmp     ah, 0E0h
        je      .eoi
        mov     bl, ah
        and     bl, 7Fh
        xor     bh, bh
        mov     al, 1
        test    ah, 80h
        jz      .set
        xor     al, al
.set:   mov     [cs:keys + bx], al
.eoi:   mov     al, 20h
        out     20h, al
        pop     bx
        pop     ax
        iret

; ------------------------------------------------------------------ state
reset_state:
        xor     ax, ax
        mov     di, state_start
        mov     cx, (state_end - state_start) / 2
        rep     stosw
        mov     word [shake], 1
        ret

; ------------------------------------------------------------------ physics (bottle_design.py, Sim.step)
physics:
        xor     bx, bx                  ; target tilts while keys are held
        cmp     byte [keys + K_LEFT], 0
        je      .a1
        add     bx, TMAX
.a1:    cmp     byte [keys + K_RIGHT], 0
        je      .a2
        sub     bx, TMAX
.a2:    mov     [tz], bx
        xor     bx, bx
        cmp     byte [keys + K_UP], 0
        je      .a3
        add     bx, TMAX
.a3:    cmp     byte [keys + K_DOWN], 0
        je      .a4
        sub     bx, TMAX
.a4:    mov     [tx], bx

        mov     al, [keys + K_SPACE]    ; Space pressed now: shake
        mov     ah, [space_was]
        mov     [space_was], al
        test    al, al
        jz      .noshake
        test    ah, ah
        jnz     .noshake
        mov     ax, 1000
        imul    word [shake]
        add     [vaz], ax
        mov     ax, 700
        imul    word [shake]
        sub     [vax], ax
        neg     word [shake]
        mov     ax, 160
        imul    word [shake]
        add     [vv + 49*2], ax
        add     [vv + 53*2], ax
        add     [vv + 57*2], ax
        add     [vv + 61*2], ax
.noshake:
        cmp     byte [keys + K_R], 0
        je      .noreset
        call    reset_state
.noreset:

        mov     cl, 4                   ; tilt springs: v += ((target - a) >> 4) - (v >> 3);  a = sat(a + v)
        mov     ax, [tz]
        sub     ax, [az]
        sar     ax, cl
        mov     bx, [vaz]
        mov     dx, bx
        sar     dx, 1
        sar     dx, 1
        sar     dx, 1
        add     ax, bx
        sub     ax, dx
        mov     [vaz], ax
        add     ax, [az]
        SAT     -7000, 7000
        mov     [az], ax
        mov     ax, [tx]
        sub     ax, [ax_]
        sar     ax, cl
        mov     bx, [vax]
        mov     dx, bx
        sar     dx, 1
        sar     dx, 1
        sar     dx, 1
        add     ax, bx
        sub     ax, dx
        mov     [vax], ax
        add     ax, [ax_]
        SAT     -7000, 7000
        mov     [ax_], ax

        mov     cl, 6                   ; sines: index = (a >> 6) & 1023
        mov     ax, [ax_]
        sar     ax, cl
        and     ax, 1023
        shl     ax, 1
        mov     si, ax
        mov     ax, [sintab + si]
        mov     [s_a], ax
        mov     ax, [sintab + si + 512]
        mov     [c_a], ax
        mov     ax, [az]
        sar     ax, cl
        and     ax, 1023
        shl     ax, 1
        mov     si, ax
        mov     ax, [sintab + si]
        mov     [s_b], ax
        mov     ax, [sintab + si + 512]
        mov     [c_b], ax

        ; R = Rz(b) Rx(a): [[cb, -sb ca, sb sa], [sb, cb ca, -cb sa], [0, sa, ca]]
        mov     ax, [c_b]
        mov     [rm00], ax
        mov     ax, [s_b]
        imul    word [c_a]
        HI14    dx, ax
        neg     dx
        mov     [rm01], dx
        mov     ax, [s_b]
        imul    word [s_a]
        HI14    dx, ax
        mov     [rm02], dx
        mov     ax, [s_b]
        mov     [rm10], ax
        mov     ax, [c_b]
        imul    word [c_a]
        HI14    dx, ax
        mov     [rm11], dx
        mov     ax, [c_b]
        imul    word [s_a]
        HI14    dx, ax
        neg     dx
        mov     [rm12], dx
        mov     word [rm20], 0
        mov     ax, [s_a]
        mov     [rm21], ax
        mov     ax, [c_a]
        mov     [rm22], ax

        mov     ax, [rm10]               ; the level surface in bottle space: slope = -(R1x / R11)
        mov     cx, 16384
        imul    cx
        idiv    word [rm11]
        neg     ax
        mov     [tsx], ax
        mov     ax, [rm12]
        imul    cx
        idiv    word [rm11]
        neg     ax
        mov     [tsz], ax

        mov     cl, 3                   ; slosh springs: v += ((t - s) >> 3) - (v >> 3);  s = sat(s + v)
        mov     ax, [tsx]
        sub     ax, [sx]
        sar     ax, cl
        mov     bx, [vsx]
        mov     dx, bx
        sar     dx, cl
        add     ax, bx
        sub     ax, dx
        mov     [vsx], ax
        add     ax, [sx]
        SAT     -12000, 12000
        mov     [sx], ax
        mov     ax, [tsz]
        sub     ax, [sz]
        sar     ax, cl
        mov     bx, [vsz]
        mov     dx, bx
        sar     dx, cl
        add     ax, bx
        sub     ax, dx
        mov     [vsz], ax
        add     ax, [sz]
        SAT     -12000, 12000
        mov     [sz], ax

        ; ripples: the centre from the average of ring 1, every other point from its 4 neighbours
        xor     ax, ax
        mov     si, hh + 2
        mov     cx, 16
.tot:   add     ax, [si]
        add     si, 2
        loop    .tot
        mov     cl, 4
        sar     ax, cl
        sub     ax, [hh]
        sar     ax, 1
        add     ax, [vv]
        mov     dx, ax
        sar     dx, cl
        sub     ax, dx
        mov     [vv], ax

        mov     si, nbr
        mov     di, 2
        mov     cx, 64
.node:  mov     bx, [si]
        mov     ax, [hh + bx]
        mov     bx, [si + 2]
        add     ax, [hh + bx]
        mov     bx, [si + 4]
        add     ax, [hh + bx]
        mov     bx, [si + 6]
        add     ax, [hh + bx]
        sar     ax, 1
        sar     ax, 1
        sub     ax, [hh + di]
        sar     ax, 1
        add     ax, [vv + di]
        mov     dx, ax
        sar     dx, 1
        sar     dx, 1
        sar     dx, 1
        sar     dx, 1
        sub     ax, dx
        mov     [vv + di], ax
        add     si, 8
        add     di, 2
        loop    .node

        xor     di, di
        mov     cx, 65
.ht:    mov     ax, [hh + di]
        add     ax, [vv + di]
        SAT     -160, 160
        mov     [hh + di], ax
        add     di, 2
        loop    .ht

        ; M = C R: row 0 = R row 0; rows 1, 2 from R rows 1 and 2
        xor     si, si
.mcol:  mov     ax, C11
        imul    word [rm10 + si]
        HI14    dx, ax
        mov     bx, dx
        mov     ax, C12
        imul    word [rm20 + si]
        HI14    dx, ax
        add     bx, dx
        mov     [m10 + si], bx
        mov     ax, C21
        imul    word [rm10 + si]
        HI14    dx, ax
        mov     bx, dx
        mov     ax, C22
        imul    word [rm20 + si]
        HI14    dx, ax
        add     bx, dx
        mov     [m20 + si], bx
        add     si, 2
        cmp     si, 6
        jb      .mcol
        ret

; ------------------------------------------------------------------ the frame's command words (bottle_design.py, frame_words)
build:
        mov     di, fbuf
        mov     si, kc1                  ; clear, camera matrix, table light and draw
        mov     cx, KC1N
        rep     movsw
        mov     ax, 0011h               ; the bottle's matrix
        stosw
        mov     ax, [rm00]
        stosw
        mov     ax, [rm01]
        stosw
        mov     ax, [rm02]
        stosw
        mov     ax, T0
        stosw
        mov     ax, [m10]
        stosw
        mov     ax, [m11]
        stosw
        mov     ax, [m12]
        stosw
        mov     ax, T1
        stosw
        mov     ax, [m20]
        stosw
        mov     ax, [m21]
        stosw
        mov     ax, [m22]
        stosw
        mov     ax, T2
        stosw
        mov     si, kc2                  ; light, back of the glass
        mov     cx, KC2N
        rep     movsw

        mov     bx, WV0                 ; water vertices, alternating between two buffers
        cmp     byte [fpar], 0
        je      .wb
        mov     bx, WV1
.wb:    mov     [wbase], bx
        mov     ax, 0010h
        stosw
        mov     ax, bx
        stosw
        mov     ax, CHUNK
        stosw
        mov     word [vcount], 0

        ; the 65 surface points
        mov     si, nodes
        xor     bp, bp                  ; byte offset of the point in hh
.surf:  mov     ax, [sx]                ; y = sat(H0 + sx x >> 14 + sz z >> 14 + h >> 4)
        imul    word [si]
        HI14    dx, ax
        mov     bx, dx
        mov     ax, [sz]
        imul    word [si + 2]
        HI14    dx, ax
        add     bx, dx
        mov     ax, [hh + bp]
        mov     cl, 4
        sar     ax, cl
        add     ax, bx
        add     ax, H0
        SAT     YW0 + 2, YMAX
        mov     [ys + bp], ax
        mov     [vy], ax

        mov     bx, [si + 10]           ; q = sat((h[outer] - h[inner]) * 54)
        mov     ax, [hh + bx]
        mov     bx, [si + 8]
        sub     ax, [hh + bx]
        mov     cx, 54
        imul    cx
        SAT     -8000, 8000
        mov     [q], ax
        imul    word [si + 4]           ; gx = sat(sx + q cos >> 14)
        HI14    dx, ax
        mov     ax, dx
        add     ax, [sx]
        SAT     -16000, 16000
        mov     [gx], ax
        mov     ax, [q]                 ; gz = sat(sz + q sin >> 14)
        imul    word [si + 6]
        HI14    dx, ax
        mov     ax, dx
        add     ax, [sz]
        SAT     -16000, 16000
        mov     [gz], ax

        imul    ax                      ; s2 = min(16383, gx^2 >> 14 + gz^2 >> 14)
        HI14    dx, ax
        mov     bx, dx
        mov     ax, [gx]
        imul    ax
        HI14    dx, ax
        add     bx, dx
        cmp     bx, 16383
        jle     .s2
        mov     bx, 16383
.s2:    mov     ax, bx                  ; f = 16384 - (3 s2 >> 3)
        shl     ax, 1
        add     ax, bx
        mov     cl, 3
        shr     ax, cl
        neg     ax
        add     ax, 16384
        mov     [ff], ax

        call    vhead                   ; upload header before vertex 66
        mov     ax, [si]                ; x y z, -gx f >> 14, f, -gz f >> 14
        stosw
        mov     ax, [vy]
        stosw
        mov     ax, [si + 2]
        stosw
        mov     ax, [gx]
        imul    word [ff]
        HI14    dx, ax
        neg     dx
        mov     ax, dx
        stosw
        mov     ax, [ff]
        stosw
        mov     ax, [gz]
        imul    word [ff]
        HI14    dx, ax
        neg     dx
        mov     ax, dx
        stosw
        add     si, 12
        add     bp, 2
        cmp     bp, 65 * 2
        jb      .surf

        ; side tops (surface edge height) and side bottoms, normals pointing out
        mov     si, nodes + 49 * 12
        mov     bp, 49 * 2
.top:   call    vhead
        mov     ax, [si]
        stosw
        mov     ax, [ys + bp]
        stosw
        mov     ax, [si + 2]
        stosw
        mov     ax, [si + 4]
        stosw
        xor     ax, ax
        stosw
        mov     ax, [si + 6]
        stosw
        add     si, 12
        add     bp, 2
        cmp     bp, 65 * 2
        jb      .top
        mov     si, nodes + 49 * 12
        mov     bp, 49 * 2
.bot:   call    vhead
        mov     ax, [si]
        stosw
        mov     ax, YW0
        stosw
        mov     ax, [si + 2]
        stosw
        mov     ax, [si + 4]
        stosw
        xor     ax, ax
        stosw
        mov     ax, [si + 6]
        stosw
        add     si, 12
        add     bp, 2
        cmp     bp, 65 * 2
        jb      .bot

        mov     si, kc3                  ; light, draw the water (from this frame's buffer), glass front, flip
        mov     cx, KC3N
        rep     movsw
        mov     ax, [wbase]
        stosw
        mov     si, kc4
        mov     cx, KC4N
        rep     movsw
        mov     cx, di                  ; CX = words in the buffer
        sub     cx, fbuf
        shr     cx, 1
        ret

vhead:                                  ; before vertex 66: the second upload command
        cmp     word [vcount], 66
        jne     .no
        mov     ax, 0010h
        stosw
        mov     ax, [wbase]
        add     ax, CHUNK
        stosw
        mov     ax, NWV * 6 - CHUNK
        stosw
.no:    inc     word [vcount]
        ret

; ------------------------------------------------------------------ data
old9    dd      0
fpar    db      0
keys    times 128 db 0

state_start:
ax_     dw      0                       ; tilt about x and z (1/64 of 1/1024 turn), and their speeds
az      dw      0
vax     dw      0
vaz     dw      0
sx      dw      0                       ; water surface slope (Q14) and speeds
sz      dw      0
vsx     dw      0
vsz     dw      0
shake   dw      0
space_was db    0
        db      0
hh      times 65 dw 0                   ; ripple heights (1/16 unit) and speeds
vv      times 65 dw 0
state_end:

tz      dw      0
tx      dw      0
s_a     dw      0
c_a     dw      0
s_b     dw      0
c_b     dw      0
rm00     dw      0
rm01     dw      0
rm02     dw      0
rm10     dw      0
rm11     dw      0
rm12     dw      0
rm20     dw      0
rm21     dw      0
rm22     dw      0
m10     dw      0
m11     dw      0
m12     dw      0
m20     dw      0
m21     dw      0
m22     dw      0
tsx     dw      0
tsz     dw      0
q       dw      0
gx      dw      0
gz      dw      0
ff      dw      0
vy      dw      0
wbase   dw      0
vcount  dw      0
ys      times 65 dw 0

%include "botl_data.inc"

fbuf    times 720 dw 0
