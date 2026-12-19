; adplay.asm: plays our AdLib arrangement of "In the Hall of the Mountain King" (Grieg) on any AdLib-compatible
; FM card, including our own (rtl/audio/opl2.sv, docs/sound_design.md). Any key stops it.
; First the usual AdLib detection through the chip's timers, then all registers are cleared, the
; instruments loaded, and the song (sw/dos/song.inc) played row by row, paced by the BIOS timer tick.
;
;   python3 tools/make_song.py                            (makes sw/dos/song.inc)
;   nasm -f bin -o ADPLAY.COM sw/dos/adplay.asm           (run from the repository root)
;   python3 tools/run_opl_demo.py ADPLAY.COM              (runs it on the Python CPU + FM models, makes a WAV)

        cpu     8086
        org     100h

ADLIB   equ     388h

start:
        mov     dx, msg_title
        mov     ah, 9
        int     21h

        ; ---------------------------------------------------------- detection (timer 1 must overflow)
        mov     ax, 6004h               ; reg 4 = 60h: mask both timers
        call    wr
        mov     ax, 8004h               ; reg 4 = 80h: reset the flags
        call    wr
        mov     dx, ADLIB
        in      al, dx
        mov     bl, al                  ; status before
        mov     ax, 0FF02h              ; timer 1 preset FFh: overflow after 80 us
        call    wr
        mov     ax, 2104h               ; start timer 1
        call    wr
        mov     cx, 400                 ; wait well over 80 us
        mov     dx, ADLIB
.wait:  in      al, dx
        loop    .wait
        mov     bh, al                  ; status after
        mov     ax, 6004h
        call    wr
        mov     ax, 8004h
        call    wr
        and     bx, 0E0E0h
        cmp     bx, 0C000h              ; before 00h, after C0h
        je      found
        mov     dx, msg_none
        mov     ah, 9
        int     21h
        mov     ax, 4C01h
        int     21h

found:  mov     dx, msg_found
        mov     ah, 9
        int     21h
        call    clear
        mov     si, init                ; instruments, rhythm mode
        lodsb
        mov     cl, al
        xor     ch, ch
        call    pairs

        ; ---------------------------------------------------------- play
replay: mov     si, song
row:    lodsb                           ; ticks for this row
        or      al, al
        jz      replay
        mov     [ticks], al
        lodsb                           ; key-on writes
        mov     cl, al
        xor     ch, ch
        call    pairs
        mov     cl, [ticks]
        dec     cl
        call    waitt
        jc      quit
        lodsb                           ; key-off writes
        mov     cl, al
        xor     ch, ch
        call    pairs
        mov     cl, 1
        call    waitt
        jc      quit
        jmp     row

quit:   xor     ah, ah                  ; take the key
        int     16h
        call    clear
        mov     dx, msg_bye
        mov     ah, 9
        int     21h
        mov     ax, 4C00h
        int     21h

; ------------------------------------------------------------------ helpers
wr:                                     ; write AH to register AL (keeps BX, CX, SI)
        push    cx
        push    dx
        mov     dx, ADLIB
        out     dx, al
        mov     cx, 6                   ; the chip wants 3.3 us after the register number
.d1:    in      al, dx
        loop    .d1
        inc     dx
        mov     al, ah
        out     dx, al
        dec     dx
        mov     cx, 35                  ; and 23 us after the value
.d2:    in      al, dx
        loop    .d2
        pop     dx
        pop     cx
        ret

pairs:                                  ; CX pairs (register, value) at DS:SI
        jcxz    .done
.next:  lodsw                           ; AL = register, AH = value
        call    wr
        loop    .next
.done:  ret

clear:                                  ; every register 01h-F5h to 0: all notes off, rhythm off
        mov     al, 1
.reg:   xor     ah, ah
        push    ax
        call    wr
        pop     ax
        inc     al
        cmp     al, 0F6h
        jb      .reg
        ret

waitt:                                  ; wait CL timer ticks (CL may be 0); CF set if a key is waiting
        or      cl, cl
        jz      .ok
        push    es
        mov     ax, 40h
        mov     es, ax
.tick:  mov     dx, [es:6Ch]
.same:  mov     ah, 1
        int     16h
        jnz     .key
        cmp     dx, [es:6Ch]
        je      .same
        dec     cl
        jnz     .tick
        pop     es
.ok:    clc
        ret
.key:   pop     es
        stc
        ret

; ------------------------------------------------------------------ data
msg_title:  db  "ADPLAY - In the Hall of the Mountain King (Grieg), our AdLib arrangement", 13, 10, "$"
msg_found:  db  "AdLib found at 388h. Playing; any key stops.", 13, 10, "$"
msg_none:   db  "No AdLib found at 388h.", 13, 10, "$"
msg_bye:    db  "Stopped.", 13, 10, "$"
ticks:      db  0

%include "sw/dos/song.inc"
