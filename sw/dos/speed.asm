; SPEED.COM: CPU speed in MIPS for our PC/XT, compared with the original IBM PC (8088 at 4.77 MHz, about 0.33 MIPS).
; Runs a fixed mix of 10 instructions (memory read and write, ALU, shift, compare, branches) for 36 BIOS ticks
; (36 / 18.2065 Hz = 1.977 s) and counts how many it did.  Try it with SW1 up (4.77 MHz pace) and down (full speed).
        org 100h
INNER   equ 4096                    ; loop iterations between looks at the clock
start:  mov  dx, msg_run
        mov  ah, 9
        int  21h
        xor  ax, ax
        mov  es, ax                 ; ES:046Ch = BIOS tick count
        mov  ax, [es:046Ch]
.sync:  cmp  ax, [es:046Ch]         ; start on a tick edge
        je   .sync
        mov  si, [es:046Ch]
        add  si, 36                 ; stop 36 ticks later
        xor  bp, bp                 ; outer count
.outer: mov  cx, INNER
.l:     mov  ax, [buf]              ; 1  memory read
        add  ax, bx                 ; 2
        mov  [buf], ax              ; 3  memory write
        inc  bx                     ; 4
        xor  dx, ax                 ; 5
        shl  dx, 1                  ; 6
        cmp  ax, dx                 ; 7
        jne  .n                     ; 8  (lands on the next instruction either way)
.n:     dec  cx                     ; 9
        jnz  .l                     ; 10
        inc  bp
        cmp  si, [es:046Ch]
        jne  .outer

        ; MIPS x 100 = outer x INNER x 10 x 18.2065 / 36 / 10000 = outer x 2.0715
        mov  ax, bp
        mov  cx, 2072
        mul  cx                     ; DX:AX = outer x 2072
        mov  cx, 1000
        div  cx                     ; AX = MIPS x 100
        mov  [mips100], ax

        mov  dx, msg_res
        mov  ah, 9
        int  21h
        mov  ax, [mips100]
        call print_x100             ; "n.nn"
        mov  dx, msg_mips
        mov  ah, 9
        int  21h

        mov  ax, [mips100]          ; times IBM PC x 10 = MIPS x 100 x 10 / 33
        mov  cx, 10
        mul  cx
        mov  cx, 33
        div  cx
        call print_x10              ; "n.n"
        mov  dx, msg_xt
        mov  ah, 9
        int  21h
        mov  ax, 4C00h
        int  21h

print_x100:                         ; AX / 100 with two decimals
        xor  dx, dx
        mov  cx, 100
        div  cx
        push dx
        call print_u
        mov  dl, '.'
        mov  ah, 2
        int  21h
        pop  ax
        cmp  ax, 10
        jae  .two
        push ax
        mov  dl, '0'
        mov  ah, 2
        int  21h
        pop  ax
.two:   call print_u
        ret

print_x10:                          ; AX / 10 with one decimal
        xor  dx, dx
        mov  cx, 10
        div  cx
        push dx
        call print_u
        mov  dl, '.'
        mov  ah, 2
        int  21h
        pop  ax
        call print_u
        ret

print_u:                            ; unsigned AX in decimal
        xor  cx, cx
        mov  bx, 10
.d:     xor  dx, dx
        div  bx
        push dx
        inc  cx
        test ax, ax
        jnz  .d
.p:     pop  dx
        add  dl, '0'
        mov  ah, 2
        int  21h
        loop .p
        ret

msg_run  db 'Measuring CPU speed for 2 seconds...', 13, 10, '$'
msg_res  db 'Our 8088: $'
msg_mips db ' MIPS  =  $'
msg_xt   db ' x the original IBM PC (8088 at 4.77 MHz, 0.33 MIPS)', 13, 10, '$'
buf      dw 0
mips100  dw 0
