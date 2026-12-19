; gpuball.asm: a spinning beach-ball sphere with Gouraud shading and ordered dithering, drawn by our
; polygon GPU (stage 2, docs/gpu_design.md). 62 corners and 120 triangles per frame.
; The 8088 rotates and projects every corner (IMUL/IDIV) and lights it from the viewer; the GPU
; culls the far side, interpolates the shade across each triangle, dithers it, and flips at the
; vertical blank. Any key quits.
;
;   python3 tools/make_sphere.py                          (makes sw/dos/sphere.inc)
;   nasm -f bin -o GPUBALL.COM sw/dos/gpuball.asm         (run from the repository root)
;   python3 tools/run_gpu_demo.py GPUBALL.COM             (runs it on the Python CPU + GPU models)

        cpu     8086
        org     100h

GPU     equ     2C0h            ; command words (OUT DX, AX); +2 status, +4 control
ZOFF    equ     200             ; distance of the sphere's centre
FOC     equ     200             ; projection scale
GTRI    equ     0304h           ; Gouraud triangle, cull back faces, dither

; 32-bit DX:AX (or CX:BX) >> 14, result in the high register.
%macro  HI14 2
        shl     %2, 1
        rcl     %1, 1
        shl     %2, 1
        rcl     %1, 1
%endmacro

start:
        ; ---------------------------------------------------------- palette (as in gpucube.asm)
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
        inc     dx
        mov     si, ramps
        mov     bp, 6
.ramp:  xor     bl, bl
.shade: mov     di, si
        mov     cx, 3
.comp:  mov     al, [di]
        mov     bh, bl
        add     bh, 4
        mul     bh
        mov     bh, 19
        div     bh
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

        mov     dx, GPU + 2
.room0: in      al, dx
        test    al, 20h
        jz      .room0
        mov     dx, GPU
        mov     ax, 0001h               ; clear the back bank to colour 0
        out     dx, ax
        xor     ax, ax
        out     dx, ax

        mov     si, stris
        mov     cx, NTRI
.tri:   test    cl, 31                  ; every 32 triangles (288 words): wait for 512 free words
        jnz     .send
        mov     dx, GPU + 2
.room:  in      al, dx
        test    al, 20h
        jz      .room
        mov     dx, GPU
.send:  mov     ax, GTRI
        out     dx, ax
        mov     bl, [si]
        call    emit
        mov     bl, [si + 1]
        call    emit
        mov     bl, [si + 2]
        call    emit
        xor     bh, bh                  ; (s1 << 8) | s0
        mov     bl, [si]
        mov     al, [shd + bx]
        mov     bl, [si + 1]
        mov     ah, [shd + bx]
        out     dx, ax
        mov     bl, [si + 2]            ; (base << 8) | s2
        mov     al, [shd + bx]
        mov     ah, [si + 3]
        out     dx, ax
        add     si, 4
        loop    .tri

        mov     ax, 0003h               ; flip at the next vertical blank
        out     dx, ax

        add     byte [ang_y], 2
        inc     byte [ang_x]

        mov     ah, 1                   ; key pressed?
        int     16h
        jz      frame
        xor     ah, ah
        int     16h

        mov     dx, GPU + 4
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

angles:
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
        ret

transform:                              ; rotate about Y then X, project, light: shade = -z * 4 (radius 64)
        mov     si, sverts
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
        ; z2 = (y*sx + z1*cx) >> 14
        mov     ax, [si + 2]
        imul    word [sin_x]
        mov     bx, ax
        mov     cx, dx
        mov     ax, [z1]
        imul    word [cos_x]
        add     ax, bx
        adc     dx, cx
        HI14    dx, ax
        ; light: the normal is the position / 64, the viewer is at -z, so shade = -z2 * 4, 0..255
        mov     ax, dx
        neg     ax
        jns     .lit
        xor     ax, ax
.lit:   shl     ax, 1
        shl     ax, 1
        cmp     ax, 255
        jbe     .sok
        mov     ax, 255
.sok:   mov     bx, di
        shr     bx, 1
        mov     [shd + bx], al
        ; project
        add     dx, ZOFF
        mov     bx, dx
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
        cmp     di, NVERT * 2
        jb      .v
        ret

; ------------------------------------------------------------------ data
ramps:  db      63, 20, 20              ; 0 red      (palette 16-31)
        db      20, 63, 20              ; 1 green    (32-47)
        db      20, 30, 63              ; 2 blue     (48-63)
        db      63, 63, 20              ; 3 yellow   (64-79)
        db      63, 20, 63              ; 4 magenta  (80-95)
        db      20, 63, 63              ; 5 cyan     (96-111)

%include "sw/dos/sphere.inc"

sintab:
%include "sw/dos/sintab.inc"

ang_x:  db      0
ang_y:  db      0
sin_x:  dw      0
cos_x:  dw      0
sin_y:  dw      0
cos_y:  dw      0
x1:     dw      0
y1:     dw      0
z1:     dw      0
px:     times NVERT dw 0
py:     times NVERT dw 0
shd:    times NVERT db 0
