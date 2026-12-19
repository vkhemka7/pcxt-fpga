; cubejam.asm: the demo finale. Our GPU spins the lit, textured cube (as gputex.asm) while our FM synthesiser
; plays "In the Hall of the Mountain King" (as adplay.asm), and the picture follows the music:
;   - the cube spins faster each round, as the music speeds up (tempo 5, 4, 3, 2 ticks per eighth note)
;   - every bass drum hit kicks the cube toward the camera, and it eases back
;   - every snare hit flashes the background
; The music runs inside the frame loop without ever waiting: once per frame the BIOS tick count is checked
; and, when it has moved, the song advances one tick (key-on writes at the start of a row, key-off writes one
; tick before the next row, exactly like adplay.asm). Each frame waits until the previous one is on the
; screen (GPU status bit 3), so the picture is at most one frame (1/60 s) behind the sound.
; Without an AdLib card it says so and runs silently. Any key quits.
;
;   python3 tools/make_textures.py; python3 tools/make_song.py
;   nasm -f bin -o CUBEJAM.COM sw/dos/cubejam.asm         (run from the repository root)
;   python3 tools/run_opl_demo.py CUBEJAM.COM --gpu       (CPU + GPU + FM models: frames and a WAV)

        cpu     8086
        org     100h

GPU     equ     2C0h
ADLIB   equ     388h
ZOFF    equ     240             ; distance of the cube's centre
KICK    equ     60              ; how far a bass drum hit pulls the cube in
MESH_V  equ     0
MESH_T  equ     CVWORDS
DRAW    equ     1714h           ; draw mesh: cull, lit, textured

%macro  HI14 2
        shl     %2, 1
        rcl     %1, 1
        shl     %2, 1
        rcl     %1, 1
%endmacro

%macro  OUTW 1
        mov     ax, %1
        out     dx, ax
%endmacro

start:
        mov     dx, msg_title
        mov     ah, 9
        int     21h
        call    detect
        mov     [sound], al
        mov     dx, msg_found
        or      al, al
        jnz     .say
        mov     dx, msg_none
.say:   mov     ah, 9
        int     21h

        ; ---------------------------------------------------------- palette: background, flash, 8 ramps
        mov     dx, 3C8h
        xor     al, al
        out     dx, al
        inc     dx
        out     dx, al                  ; 0: dark blue
        out     dx, al
        mov     al, 10
        out     dx, al
        mov     al, 22                  ; 1: snare flash, dark violet
        out     dx, al
        mov     al, 6
        out     dx, al
        mov     al, 26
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

        ; ---------------------------------------------------------- GPU uploads, light, picture on
        mov     si, texwords
        xor     bx, bx
        mov     cx, TEXWORDS
        mov     di, 0020h
        call    upload
        mov     si, cverts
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
        OUTW    0013h
        OUTW    4730
        OUTW    -4730
        OUTW    4730
        OUTW    40
        mov     dx, GPU + 4
        mov     al, 1
        out     dx, al

        ; ---------------------------------------------------------- music on
        cmp     byte [sound], 0
        je      .nomus
        call    clear
        mov     si, init
        lodsb
        mov     cl, al
        xor     ch, ch
        call    pairs
.nomus: mov     word [mptr], song
        mov     byte [mwait], 1         ; the first row starts at the next tick
        mov     byte [mstate], 1
        push    es
        mov     ax, 40h
        mov     es, ax
        mov     ax, [es:6Ch]
        pop     es
        mov     [last_tick], ax

        ; ---------------------------------------------------------- one frame
frame:  call    music
        call    matrix
        mov     dx, GPU + 2
.shown: in      al, dx                  ; the previous frame is on the screen, and there is room
        test    al, 08h
        jnz     .shown
        test    al, 20h
        jz      .shown
        mov     dx, GPU
        OUTW    0001h                   ; clear: flash colour while a snare rings
        xor     ax, ax
        cmp     byte [flash], 0
        je      .bg
        inc     ax
        dec     byte [flash]
.bg:    out     dx, ax
        OUTW    0011h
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
        mov     ax, ZOFF
        sub     ax, [pulse]
        out     dx, ax
        OUTW    DRAW
        OUTW    MESH_V
        OUTW    CNVERT
        OUTW    MESH_T
        OUTW    CNTRI
        OUTW    0003h                   ; flip at the next vertical blank

        mov     ax, [pulse]             ; the kick eases back
        shr     ax, 1
        shr     ax, 1
        shr     ax, 1
        inc     ax
        cmp     ax, [pulse]
        jbe     .ease
        mov     ax, [pulse]
.ease:  sub     [pulse], ax
        mov     al, [speed]
        add     [ang_y], al
        shr     al, 1
        adc     al, 0
        add     [ang_x], al

        mov     ah, 1
        int     16h
        jnz     quit
        jmp     frame

quit:   xor     ah, ah
        int     16h
        cmp     byte [sound], 0
        je      .q
        call    clear
.q:     mov     dx, GPU + 4
        xor     al, al
        out     dx, al
        mov     ax, 0003h
        int     10h
        mov     ax, 4C00h
        int     21h

; ------------------------------------------------------------------ music (never waits)
music:  push    es
        mov     ax, 40h
        mov     es, ax
        mov     ax, [es:6Ch]
        pop     es
        cmp     ax, [last_tick]
        je      .done
        inc     word [last_tick]        ; one tick at a time (a late frame catches up on the next ones)
        dec     byte [mwait]
        jnz     .done
        cmp     byte [mstate], 0
        jne     .row
        mov     si, [moff]              ; one tick before the next row: key-offs
        lodsb
        mov     cl, al
        xor     ch, ch
        call    spairs
        mov     byte [mwait], 1
        mov     byte [mstate], 1
.done:  ret
.row:   mov     si, [mptr]              ; a new row
.again: lodsb
        or      al, al
        jnz     .go
        mov     si, song                ; end of the song: loop
        jmp     .again
.go:    mov     ah, 6                   ; spin speed follows the tempo: 6 - ticks per row (1..4)
        sub     ah, al
        cmp     ah, 1
        jge     .spd
        mov     ah, 1
.spd:   mov     [speed], ah
        dec     al
        mov     [mwait], al
        lodsb
        mov     cl, al
        xor     ch, ch
        call    spairs                  ; key-ons (and the drum hits the picture reacts to)
        mov     [moff], si
        lodsb                           ; skip the key-offs for now
        xor     ah, ah
        shl     ax, 1
        add     si, ax
        mov     [mptr], si
        mov     byte [mstate], 0
        cmp     byte [mwait], 0
        jne     .done2
        mov     byte [mwait], 1         ; a one-tick row: key-offs at the next tick
.done2: ret

spairs:                                 ; CX pairs at DS:SI: watch the drums, then write (if there is sound)
        jcxz    .done
.next:  lodsw
        cmp     al, 0BDh
        jne     .wr
        test    ah, 10h                 ; bass drum
        jz      .sd
        mov     word [pulse], KICK
.sd:    test    ah, 08h                 ; snare
        jz      .wr
        mov     byte [flash], 4
.wr:    cmp     byte [sound], 0
        je      .skip
        call    wr
.skip:  loop    .next
.done:  ret

; ------------------------------------------------------------------ AdLib
detect:                                 ; AL = 1 if an AdLib answers at 388h
        mov     ax, 6004h
        call    wr
        mov     ax, 8004h
        call    wr
        mov     dx, ADLIB
        in      al, dx
        mov     bl, al
        mov     ax, 0FF02h
        call    wr
        mov     ax, 2104h
        call    wr
        mov     cx, 400
        mov     dx, ADLIB
.wait:  in      al, dx
        loop    .wait
        mov     bh, al
        mov     ax, 6004h
        call    wr
        mov     ax, 8004h
        call    wr
        and     bx, 0E0E0h
        xor     al, al
        cmp     bx, 0C000h
        jne     .no
        inc     al
.no:    ret

wr:                                     ; register AL = AH (keeps BX, CX, SI)
        push    cx
        push    dx
        mov     dx, ADLIB
        out     dx, al
        mov     cx, 6
.d1:    in      al, dx
        loop    .d1
        inc     dx
        mov     al, ah
        out     dx, al
        dec     dx
        mov     cx, 35
.d2:    in      al, dx
        loop    .d2
        pop     dx
        pop     cx
        ret

pairs:
        jcxz    .done
.next:  lodsw
        call    wr
        loop    .next
.done:  ret

clear:
        mov     al, 1
.reg:   xor     ah, ah
        push    ax
        call    wr
        pop     ax
        inc     al
        cmp     al, 0F6h
        jb      .reg
        ret

; ------------------------------------------------------------------ GPU helpers (as gputex.asm)
upload:
.chunk: jcxz    .done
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

matrix:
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
        mov     ax, [cos_y]
        mov     [mat00], ax
        mov     ax, [sin_y]
        mov     [mat02], ax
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
msg_title:  db  "CUBEJAM - our GPU and our FM synthesiser together. Any key quits.", 13, 10, "$"
msg_found:  db  "AdLib found at 388h.", 13, 10, "$"
msg_none:   db  "No AdLib found at 388h: running without sound.", 13, 10, "$"

ramps:  db      63, 20, 20
        db      20, 63, 20
        db      20, 30, 63
        db      63, 63, 20
        db      63, 20, 63
        db      20, 63, 63
        db      63, 63, 63
        db      63, 40, 16

sound:      db  0
speed:      db  1
flash:      db  0
mwait:      db  0
mstate:     db  0                       ; 1: next event is a new row; 0: next event is the key-offs
pulse:      dw  0
last_tick:  dw  0
mptr:       dw  0
moff:       dw  0
ang_x:      db  0
ang_y:      db  0
sin_x:      dw  0
cos_x:      dw  0
sin_y:      dw  0
cos_y:      dw  0
mat00:      dw  0
mat02:      dw  0
mat10:      dw  0
mat11:      dw  0
mat12:      dw  0
mat20:      dw  0
mat21:      dw  0
mat22:      dw  0

sintab:
%include "sw/dos/sintab.inc"
%include "sw/dos/song.inc"
%include "sw/dos/cubetex.inc"
