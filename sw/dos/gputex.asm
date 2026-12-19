; gputex.asm: a spinning, lit, texture-mapped cube drawn by our GPU (stage 4, docs/gpu_design.md).
; Six faces, six 64x64 textures from one 256x128 atlas (bricks, checker, wood, "ECE", "385", "8088").
; At start the 32 KB atlas is uploaded once into GPU texture memory and the cube (24 corners with face
; normals, 12 textured triangles) into mesh memory. Each frame the 8088 builds one rotation matrix and
; sends 21 words; the GPU transforms, lights, culls and draws the textures, shading every texel by the
; light (affine mapping, like the PlayStation). Any key quits.
;
;   python3 tools/make_textures.py                        (makes sw/dos/cubetex.inc)
;   nasm -f bin -o GPUTEX.COM sw/dos/gputex.asm           (run from the repository root)
;   python3 tools/run_gpu_demo.py GPUTEX.COM              (runs it on the Python CPU + GPU models)

        cpu     8086
        org     100h

GPU     equ     2C0h
ZOFF    equ     230             ; distance of the cube's centre
MESH_V  equ     0               ; mesh memory: corners at 0, triangles after them
MESH_T  equ     CVWORDS
DRAW    equ     1714h           ; draw mesh: cull, lit, textured (no dither: the texels carry the detail)

%macro  HI14 2                  ; 32-bit DX:AX >> 14, result in the high register
        shl     %2, 1
        rcl     %1, 1
        shl     %2, 1
        rcl     %1, 1
%endmacro

%macro  OUTW 1                  ; send one command word (DX = GPU)
        mov     ax, %1
        out     dx, ax
%endmacro

start:
        ; ---------------------------------------------------------- palette: 8 ramps of 16 shades at 16..143
        mov     dx, 3C8h
        xor     al, al
        out     dx, al
        inc     dx
        out     dx, al                  ; colour 0: dark blue background
        out     dx, al
        mov     al, 10
        out     dx, al
        dec     dx
        mov     al, 16
        out     dx, al
        inc     dx
        mov     si, ramps
        mov     bp, 8
.ramp:  xor     bl, bl
.shade: mov     di, si
        mov     cx, 3
.comp:  mov     al, [di]                ; component * (level + 4) / 19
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

        ; ---------------------------------------------------------- uploads, light, picture on
        mov     si, texwords            ; the atlas into texture memory
        xor     bx, bx
        mov     cx, TEXWORDS
        mov     di, 0020h
        call    upload
        mov     si, cverts              ; the cube into mesh memory
        mov     bx, MESH_V
        mov     cx, CVWORDS
        mov     di, 0010h
        call    upload
        mov     si, ctris
        mov     bx, MESH_T
        mov     cx, CTWORDS
        mov     di, 0010h
        call    upload

        mov     dx, GPU
        OUTW    0013h                   ; light down-right-away, half strength: shade 40..168 (128 = texels as stored)
        OUTW    4730
        OUTW    -4730
        OUTW    4730
        OUTW    40

        mov     dx, GPU + 4
        mov     al, 1
        out     dx, al

        ; ---------------------------------------------------------- one frame
frame:  call    matrix
        mov     dx, GPU + 2
.room:  in      al, dx
        test    al, 20h
        jz      .room
        mov     dx, GPU
        OUTW    0001h                   ; clear to colour 0
        OUTW    0
        OUTW    0011h                   ; rotation (rows) and translation
        OUTW    [mat00]
        OUTW    0
        OUTW    [mat02]
        OUTW    0
        OUTW    [mat10]
        OUTW    [mat11]
        OUTW    [mat12]
        OUTW    0
        OUTW    [mat20]
        OUTW    [mat21]
        OUTW    [mat22]
        OUTW    ZOFF
        OUTW    DRAW                    ; the whole cube
        OUTW    MESH_V
        OUTW    CNVERT
        OUTW    MESH_T
        OUTW    CNTRI
        OUTW    0003h                   ; flip at the next vertical blank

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
upload:                                 ; DS:SI words to GPU memory at BX with opcode DI (10h mesh, 20h texture),
.chunk: jcxz    .done                   ; CX words, in commands of <= 400 words
        mov     bp, cx
        cmp     bp, 400
        jbe     .room
        mov     bp, 400
.room:  mov     dx, GPU + 2
.wait:  in      al, dx
        test    al, 20h
        jz      .wait
        mov     dx, GPU
        mov     ax, di
        out     dx, ax
        mov     ax, bx
        out     dx, ax
        mov     ax, bp
        out     dx, ax
        sub     cx, bp
        add     bx, bp
.word:  lodsw
        out     dx, ax
        dec     bp
        jnz     .word
        jmp     .chunk
.done:  ret

matrix:                                 ; rows of Rx * Ry in Q14 (the same rotation as gputorus.asm)
        mov     bl, [ang_y]
        xor     bh, bh
        shl     bx, 1
        mov     ax, [sintab + bx]
        mov     [sin_y], ax
        mov     ax, [sintab + bx + 128]
        mov     [cos_y], ax
        mov     bl, [ang_x]
        xor     bh, bh
        shl     bx, 1
        mov     ax, [sintab + bx]
        mov     [sin_x], ax
        mov     ax, [sintab + bx + 128]
        mov     [cos_x], ax
        ; row 0: cy, 0, sy
        mov     ax, [cos_y]
        mov     [mat00], ax
        mov     ax, [sin_y]
        mov     [mat02], ax
        ; row 1: sy*sx, cx, -sx*cy
        mov     ax, [sin_y]
        imul    word [sin_x]
        HI14    dx, ax
        mov     [mat10], dx
        mov     ax, [cos_x]
        mov     [mat11], ax
        mov     ax, [sin_x]
        imul    word [cos_y]
        HI14    dx, ax
        neg     dx
        mov     [mat12], dx
        ; row 2: -sy*cx, sx, cy*cx
        mov     ax, [sin_y]
        imul    word [cos_x]
        HI14    dx, ax
        neg     dx
        mov     [mat20], dx
        mov     ax, [sin_x]
        mov     [mat21], ax
        mov     ax, [cos_y]
        imul    word [cos_x]
        HI14    dx, ax
        mov     [mat22], dx
        ret

; ------------------------------------------------------------------ data
ramps:  db      63, 20, 20              ; 1 red      (palette 16-31)
        db      20, 63, 20              ; 2 green    (32-47)
        db      20, 30, 63              ; 3 blue     (48-63)
        db      63, 63, 20              ; 4 yellow   (64-79)
        db      63, 20, 63              ; 5 magenta  (80-95)
        db      20, 63, 63              ; 6 cyan     (96-111)
        db      63, 63, 63              ; 7 grey     (112-127)
        db      63, 40, 16              ; 8 brown    (128-143)

sintab:
%include "sw/dos/sintab.inc"

ang_x:  db      0
ang_y:  db      0
sin_x:  dw      0
cos_x:  dw      0
sin_y:  dw      0
cos_y:  dw      0
mat00:  dw      0
mat02:  dw      0
mat10:  dw      0
mat11:  dw      0
mat12:  dw      0
mat20:  dw      0
mat21:  dw      0
mat22:  dw      0

%include "sw/dos/cubetex.inc"
