; BEEP.COM: PC speaker test for our PC/XT.
; Test 1: timer channel 2 at 1 kHz, gated through port 61h bits 0-1 (how Doom and the BIOS beep), 2 seconds.
; Test 2: port 61h bit 1 toggled by the CPU (timer gate off), 500 Hz-ish, 2 seconds.
; Timing from the BIOS tick count at 0040:006Ch (also shows whether the timer interrupt runs).
        org 100h
start:  mov  dx, msg1
        mov  ah, 9
        int  21h
        mov  al, 0B6h              ; channel 2, lo/hi byte, mode 3 (square wave)
        out  43h, al
        mov  ax, 1193              ; 1193182 / 1193 = 1 kHz
        out  42h, al
        mov  al, ah
        out  42h, al
        in   al, 61h
        or   al, 3                 ; gate on, speaker on
        out  61h, al
        mov  cx, 36                ; 36 ticks = 2 s
        call wait_ticks
        in   al, 61h
        and  al, 0FCh
        out  61h, al

        mov  dx, msg2
        mov  ah, 9
        int  21h
        push ds
        xor  ax, ax
        mov  ds, ax
        mov  bx, [046Ch]
        pop  ds
        add  bx, 36
.tog:   in   al, 61h
        xor  al, 2                 ; flip the speaker bit by hand
        and  al, 0FEh              ; timer gate off
        out  61h, al
        mov  cx, 800               ; short delay
.d:     loop .d
        push ds
        xor  ax, ax
        mov  ds, ax
        mov  ax, [046Ch]
        pop  ds
        cmp  ax, bx
        jne  .tog
        in   al, 61h
        and  al, 0FCh
        out  61h, al

        mov  dx, msg3
        mov  ah, 9
        int  21h
        mov  ax, 4C00h
        int  21h

wait_ticks:                        ; wait CX BIOS ticks; gives up after ~65000 polls x 50 if the tick never moves
        push ds
        xor  ax, ax
        mov  ds, ax
        mov  bx, [046Ch]
        add  bx, cx
        mov  dx, 50
.w:     xor  cx, cx
.w2:    cmp  [046Ch], bx
        je   .done
        loop .w2
        dec  dx
        jnz  .w
.done:  pop  ds
        ret

msg1 db 'Test 1: 2 s beep from timer channel 2 (like Doom and the BIOS)...', 13, 10, '$'
msg2 db 'Test 2: 2 s buzz from toggling port 61h bit 1 by hand...', 13, 10, '$'
msg3 db 'Done.', 13, 10, '$'
