; gpucube.asm: a spinning, flat-shaded cube drawn by our polygon GPU (stage 1b, docs/gpu_design.md).
; The 8088 rotates and projects the 8 corners (IMUL/IDIV); the GPU clears, draws 12 triangles with
; back-face culling, and flips at the vertical blank. Any key quits.
;
;   nasm -f bin -o GPUCUBE.COM sw/dos/gpucube.asm        (run from the repository root)
;   python3 tools/run_gpu_demo.py GPUCUBE.COM            (runs it on the Python CPU + GPU models, saves frames)

        cpu     8086
        org     100h

GPU     equ     2C0h            ; command words (OUT DX, AX); +2 status, +4 control
SIDE    equ     40              ; half the cube's side
ZOFF    equ     160             ; distance of the cube's centre
FOC     equ     160             ; projection scale
SHIFT14 equ     14

; 32-bit DX:AX (or CX:BX) >> 14, result in the high register: shift left twice, keep the high word.
%macro  HI14 2
        shl     %2, 1
        rcl     %1, 1
        shl     %2, 1
        rcl     %1, 1
%endmacro

start:
        ; ---------------------------------------------------------- palette
        ; 0: dark blue background. 16-111: six ramps of 16 shades, shade s = base * (s + 4) / 19.
        mov     dx, 3C8h
        xor     al, al
        out     dx, al
        inc     dx
        out     dx, al
        out     dx, al
        mov     al, 10
        out     dx, al
        dec     dx
        mov     al, 16
        out     dx, al
        inc     dx                      ; 3C9h, auto-increments through the entries
        mov     si, ramps
        mov     bp, 6
.ramp:  xor     bl, bl
.shade: mov     di, si
        mov     cx, 3
.comp:  mov     al, [di]
        mov     bh, bl
        add     bh, 4
        mul     bh                      ; AX = base * (shade + 4)
        mov     bh, 19
        div     bh                      ; AL = AX / 19, at most 63
        out     dx, al
        inc     di
        loop    .comp
        inc     bl
        cmp     bl, 16
        jb      .shade
        add     si, 3
        dec     bp
        jnz     .ramp

        mov     dx, GPU + 4             ; show the GPU picture
        mov     al, 1
        out     dx, al

        ; ---------------------------------------------------------- one frame
frame:  call    angles
        call    transform

        mov     dx, GPU + 2             ; wait for room: at least 512 free words (a frame is 98)
.room:  in      al, dx
        test    al, 20h
        jz      .room

        mov     dx, GPU
        mov     ax, 0001h               ; clear the back bank to colour 0
        out     dx, ax
        xor     ax, ax
        out     dx, ax

        mov     si, faces
        mov     cx, 6
.face:  push    cx
        mov     bl, [si + 4]            ; which rotated normal this face has
        xor     bh, bh
        shl     bx, 1
        mov     ax, [nz + bx]           ; its z (Q14): facing us when negative
        neg     ax
        jns     .lit
        xor     ax, ax
.lit:   mov     cl, 10
        shr     ax, cl                  ; brightness 0..16
        cmp     ax, 15
        jbe     .clamp
        mov     ax, 15
.clamp: mov     bl, al
        mov     al, [si + 5]            ; ramp
        mov     cl, 4
        shl     al, cl
        add     al, bl
        add     al, 16
        xor     ah, ah
        mov     [col], ax

        mov     ax, 0102h               ; triangle a b c, cull back faces
        out     dx, ax
        mov     bl, [si]
        call    emit
        mov     bl, [si + 1]
        call    emit
        mov     bl, [si + 2]
        call    emit
        mov     ax, [col]
        out     dx, ax
        mov     ax, 0102h               ; triangle a c d
        out     dx, ax
        mov     bl, [si]
        call    emit
        mov     bl, [si + 2]
        call    emit
        mov     bl, [si + 3]
        call    emit
        mov     ax, [col]
        out     dx, ax
        add     si, 6
        pop     cx
        loop    .face

        mov     ax, 0003h               ; flip at the next vertical blank
        out     dx, ax

        add     byte [ang_y], 2
        inc     byte [ang_x]

        mov     ah, 1                   ; key pressed?
        int     16h
        jz      frame
        xor     ah, ah
        int     16h

        mov     dx, GPU + 4             ; back to the normal picture and text mode
        xor     al, al
        out     dx, al
        mov     ax, 0003h
        int     10h
        mov     ax, 4C00h
        int     21h

; ------------------------------------------------------------------ helpers
emit:                                   ; send corner BL's screen x and y (DX = GPU)
        xor     bh, bh
        shl     bx, 1
        mov     ax, [px + bx]
        out     dx, ax
        mov     ax, [py + bx]
        out     dx, ax
        ret

angles:                                 ; sin/cos of both angles, and the rotated normals' z
        mov     bl, [ang_y]
        xor     bh, bh
        shl     bx, 1
        mov     ax, [sintab + bx]
        mov     [sin_y], ax
        mov     ax, [sintab + bx + 128] ; cos = sin(a + 64)
        mov     [cos_y], ax
        mov     bl, [ang_x]
        xor     bh, bh
        shl     bx, 1
        mov     ax, [sintab + bx]
        mov     [sin_x], ax
        mov     ax, [sintab + bx + 128]
        mov     [cos_x], ax
        ; z row of the rotation (Y first, then X): R20 = -sy*cx, R21 = sx, R22 = cy*cx.
        ; Normals in order +X, -X, +Y, -Y, +Z, -Z.
        mov     ax, [sin_y]
        imul    word [cos_x]
        HI14    dx, ax
        mov     [nz + 2], dx            ; -X:  sy*cx
        neg     dx
        mov     [nz + 0], dx            ; +X: -sy*cx
        mov     ax, [sin_x]
        mov     [nz + 4], ax            ; +Y:  sx
        neg     ax
        mov     [nz + 6], ax            ; -Y: -sx
        mov     ax, [cos_y]
        imul    word [cos_x]
        HI14    dx, ax
        mov     [nz + 8], dx            ; +Z:  cy*cx
        neg     dx
        mov     [nz + 10], dx           ; -Z: -cy*cx
        ret

transform:                              ; rotate the 8 corners about Y then X, project to px/py
        mov     si, verts
        xor     di, di
.v:     ; x1 = (x*cy + z*sy) >> 14
        mov     ax, [si]
        imul    word [cos_y]
        mov     bx, ax
        mov     cx, dx
        mov     ax, [si + 4]
        imul    word [sin_y]
        add     ax, bx
        adc     dx, cx
        HI14    dx, ax
        mov     [x1], dx
        ; z1 = (z*cy - x*sy) >> 14
        mov     ax, [si + 4]
        imul    word [cos_y]
        mov     bx, ax
        mov     cx, dx
        mov     ax, [si]
        imul    word [sin_y]
        sub     bx, ax
        sbb     cx, dx
        HI14    cx, bx
        mov     [z1], cx
        ; y1 = (y*cx - z1*sx) >> 14
        mov     ax, [si + 2]
        imul    word [cos_x]
        mov     bx, ax
        mov     cx, dx
        mov     ax, [z1]
        imul    word [sin_x]
        sub     bx, ax
        sbb     cx, dx
        HI14    cx, bx
        mov     [y1], cx
        ; z2 = (y*sx + z1*cx) >> 14, then the distance
        mov     ax, [si + 2]
        imul    word [sin_x]
        mov     bx, ax
        mov     cx, dx
        mov     ax, [z1]
        imul    word [cos_x]
        add     ax, bx
        adc     dx, cx
        HI14    dx, ax
        add     dx, ZOFF
        mov     bx, dx
        ; px = 160 + x1*FOC/depth, py = 100 - y1*FOC/depth
        mov     cx, FOC
        mov     ax, [x1]
        imul    cx
        idiv    bx
        add     ax, 160
        mov     [px + di], ax
        mov     ax, [y1]
        imul    cx
        idiv    bx
        neg     ax
        add     ax, 100
        mov     [py + di], ax
        add     si, 6
        add     di, 2
        cmp     di, 16
        jb      .v
        ret

; ------------------------------------------------------------------ data
; Corner i: bit 0 = x, bit 1 = y, bit 2 = z (0 = -SIDE, 1 = +SIDE).
verts:  dw      -SIDE, -SIDE, -SIDE,   SIDE, -SIDE, -SIDE,  -SIDE,  SIDE, -SIDE,   SIDE,  SIDE, -SIDE
        dw      -SIDE, -SIDE,  SIDE,   SIDE, -SIDE,  SIDE,  -SIDE,  SIDE,  SIDE,   SIDE,  SIDE,  SIDE

; Faces: 4 corners, clockwise as seen from outside (the GPU draws clockwise-on-screen triangles
; when culling), the normal's index in nz, and the colour ramp.
faces:  db      1, 3, 7, 5,  0, 0       ; +X
        db      4, 6, 2, 0,  1, 1       ; -X
        db      2, 6, 7, 3,  2, 2       ; +Y
        db      1, 5, 4, 0,  3, 3       ; -Y
        db      5, 7, 6, 4,  4, 4       ; +Z
        db      0, 2, 3, 1,  5, 5       ; -Z

ramps:  db      63, 20, 20              ; red
        db      20, 63, 20              ; green
        db      20, 30, 63              ; blue
        db      63, 63, 20              ; yellow
        db      63, 20, 63              ; magenta
        db      20, 63, 63              ; cyan

sintab:
%include "sw/dos/sintab.inc"

ang_x:  db      0
ang_y:  db      0
sin_x:    dw      0
cos_x:    dw      0
sin_y:    dw      0
cos_y:    dw      0
nz:     times 6 dw 0
x1:     dw      0
y1:     dw      0
z1:     dw      0
col:    dw      0
px:     times 8 dw 0
py:     times 8 dw 0
