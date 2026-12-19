; disk_rom.asm - option ROM at C8000h: INT 13h floppy and hard disk services backed by our sector device
;   drive 00h (A:) = 1.44 MB floppy image, sectors 0-2879 of the image area in DDR3
;   drive 80h (C:) = 16 MB hard disk image, 32 cylinders x 16 heads x 63 sectors, sectors 4096-36351
; It also hooks INT 10h for our VGA mode 13h card (rtl/video/vga13.sv): mode 13h set, VGA detection,
; DAC palette calls and pixel calls are answered here; everything else goes on to the BIOS (saved in INT 6Dh,
; the vector a real VGA BIOS uses for the same purpose).
; ECE 385 PC/XT project. Assemble: nasm -f bin -o disk_rom.bin disk_rom.asm
; then tools/romsum.py fixes the checksum byte.
;
; Hardware (rtl/disk/xt_disk.sv):
;   I/O 300h-302h  LBA bits 7-0, 15-8, 23-16 (read/write)
;   I/O 303h       write: 1 = read sector into the window, 2 = write the window to the sector
;                  read:  status, bit 7 busy, bit 6 image ready, bit 0 error (LBA past the end)
;   I/O 304h-305h  image size in sectors (read only)
;   C800:0E00h     the 512-byte sector window (RAM, outside the declared ROM size)

        cpu     8086
        org     0

DISK_PORT   equ 300h
STATUS_PORT equ 303h
BUF_OFF     equ 0E00h
SPT         equ 18                          ; 1.44 MB geometry: 18 sectors, 2 heads, 80 cylinders
HEADS       equ 2
CYLS        equ 80
HSPT        equ 63                          ; hard disk geometry: 63 sectors, 16 heads, 32 cylinders = 32256 sectors
HHEADS      equ 16
HCYLS       equ 32
HDD_BASE    equ 4096                        ; first hard disk sector in the device (after the floppy)
HDD_SIZE    equ HCYLS * HHEADS * HSPT
BDA_HDCOUNT equ 475h                        ; 0040:0075 number of hard disks
VGA_MODE    equ 3C3h                        ; our card: write 13h = mode 13h picture, other = CGA; read 13h/00h
DAC_RINDEX  equ 3C7h
DAC_WINDEX  equ 3C8h
DAC_DATA    equ 3C9h
FB_SEG      equ 0A000h
BDA_STATUS  equ 441h                        ; 0040:0041 last diskette status (absolute in segment 0)
BDA_EQUIP   equ 410h                        ; 0040:0010 equipment word
BDA_ROWS    equ 484h                        ; 0040:0084 screen rows - 1 (EGA/VGA field; XT BIOSes leave it 0)

ST_OK       equ 00h
ST_BADCMD   equ 01h
ST_NOTFOUND equ 04h
ST_TIMEOUT  equ 80h

        db      55h, 0AAh                   ; option ROM signature
        db      7                           ; size: 7 x 512 = 3.5 KB (the window above is not part of it)
        jmp     init                        ; the BIOS calls offset 3 with a far call

banner  db      'XT disk ROM: A: = 1.44 MB, C: = 16 MB, images in DDR3. VGA mode 13h', 13, 10, 0

; the 16 CGA colours for the mode 13h default palette (6-bit R, G, B); entries 16-255 are a grey ramp
cga_pal db       0, 0, 0,   0, 0,42,   0,42, 0,   0,42,42,  42, 0, 0,  42, 0,42,  42,21, 0,  42,42,42
        db      21,21,21,  21,21,63,  21,63,21,  21,63,63,  63,21,21,  63,21,63,  63,63,21,  63,63,63

; diskette parameter table for 1.44 MB (INT 1Eh points here)
dpt     db      0DFh, 02h, 25h, 02h, SPT, 1Bh, 0FFh, 6Ch, 0F6h, 0Fh, 08h

; ---------------------------------------------------------------------------
; init: called once by the BIOS option ROM scan
; ---------------------------------------------------------------------------
init:
        push    ax
        push    bx
        push    si
        push    ds
        xor     ax, ax
        mov     ds, ax                      ; DS = interrupt vector table
        cli
        mov     word [13h*4], int13         ; INT 13h -> our disk services
        mov     [13h*4+2], cs
        mov     word [19h*4], int19         ; INT 19h -> our boot routine
        mov     [19h*4+2], cs
        mov     word [1Eh*4], dpt           ; INT 1Eh -> diskette parameter table
        mov     [1Eh*4+2], cs
        mov     byte [BDA_HDCOUNT], 1       ; one hard disk (drive 80h)
        mov     ax, cs                      ; INT 10h already ours (a warm start that kept the vectors)?
        cmp     [10h*4+2], ax
        je      .vga_hooked                 ; then INT 6Dh already holds the BIOS: do not chain to ourselves
        mov     ax, [10h*4]                 ; keep the BIOS video services in INT 6Dh
        mov     [6Dh*4], ax
        mov     ax, [10h*4+2]
        mov     [6Dh*4+2], ax
        mov     word [10h*4], int10         ; INT 10h -> our VGA layer
        mov     [10h*4+2], cs
.vga_hooked:
        push    dx
        mov     dx, VGA_MODE                ; picture: CGA
        xor     al, al
        out     dx, al
        pop     dx
        sti
        push    cs
        pop     ds
        mov     si, banner                  ; show that the ROM is installed
.print:
        lodsb
        or      al, al
        jz      .done
        mov     ah, 0Eh                     ; teletype output
        mov     bx, 0007h
        int     10h
        jmp     .print
.done:
        pop     ds
        pop     si
        pop     bx
        pop     ax
        retf

; ---------------------------------------------------------------------------
; INT 10h: our VGA mode 13h layer in front of the BIOS video services
; ---------------------------------------------------------------------------
int10:
        sti
        cmp     ah, 00h
        je      .setmode
        cmp     ah, 1Ah
        je      .dcc
        cmp     ah, 12h
        je      .alt
        cmp     ah, 10h
        je      .pal
        push    ax                          ; in mode 13h some calls are ours too
        push    dx
        mov     dx, VGA_MODE
        in      al, dx
        cmp     al, 13h
        pop     dx
        pop     ax
        jne     .chain
        cmp     ah, 0Fh
        je      .getmode
        cmp     ah, 0Ch
        je      .putpix
        cmp     ah, 0Dh
        je      .getpix
        cmp     ah, 03h
        je      .getcur
        cmp     ah, 02h                     ; cursor and text calls: nothing to do in mode 13h
        je      .done
        cmp     ah, 09h
        je      .done
        cmp     ah, 0Ah
        je      .done
        cmp     ah, 0Eh
        je      .done
        cmp     ah, 13h
        je      .done
.chain:
        int     6Dh                         ; the BIOS
.done:
        iret

.setmode:                                   ; AH=00h: AL = mode (bit 7 = keep the screen contents)
        push    ax
        and     al, 7Fh
        cmp     al, 13h
        pop     ax
        je      .mode13
        push    ax                          ; any other mode: CGA picture, the BIOS sets it up
        push    dx
        mov     dx, VGA_MODE
        xor     al, al
        out     dx, al
        pop     dx
        pop     ax
        jmp     .chain

.mode13:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    ds
        push    es
        mov     bl, al                      ; BL bit 7: keep the framebuffer
        mov     dx, VGA_MODE
        mov     al, 13h
        out     dx, al
        mov     dx, DAC_WINDEX              ; default palette from entry 0
        xor     al, al
        out     dx, al
        inc     dx                          ; 3C9h
        mov     si, cga_pal
        mov     cx, 48
.p16:
        mov     al, [cs:si]
        out     dx, al
        inc     si
        loop    .p16
        xor     ah, ah                      ; entries 16-255: grey (i - 16) / 4
.pgrey:
        mov     al, ah
        shr     al, 1
        shr     al, 1
        out     dx, al
        out     dx, al
        out     dx, al
        inc     ah
        cmp     ah, 240
        jb      .pgrey
        test    bl, 80h
        jnz     .keep
        mov     ax, FB_SEG                  ; clear the framebuffer
        mov     es, ax
        xor     di, di
        xor     ax, ax
        mov     cx, 32768
        rep     stosw
.keep:
        xor     ax, ax                      ; tell the BIOS data area
        mov     ds, ax
        mov     byte [449h], 13h            ; mode
        mov     word [44Ah], 40             ; columns
        mov     word [44Ch], 0FA00h         ; page size
        mov     word [44Eh], 0              ; page start
        mov     word [450h], 0              ; cursor
        mov     byte [462h], 0              ; page
        mov     byte [484h], 24             ; rows - 1
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        mov     al, 20h                     ; what a VGA BIOS returns after a mode set
        iret

.getmode:                                   ; AH=0Fh in mode 13h: AL mode, AH columns, BH page
        mov     ax, 2813h
        xor     bh, bh
        iret

.getcur:                                    ; AH=03h in mode 13h: cursor at 0,0, no cursor shape
        xor     dx, dx
        mov     cx, 2000h
        iret

.putpix:                                    ; AH=0Ch: AL colour, CX column, DX row
        push    ax
        push    bx
        push    dx
        push    di
        push    es
        mov     bl, al
        mov     ax, 320
        mul     dx                          ; row * 320 (DX:AX, AX is enough)
        add     ax, cx
        mov     di, ax
        mov     ax, FB_SEG
        mov     es, ax
        mov     [es:di], bl
        pop     es
        pop     di
        pop     dx
        pop     bx
        pop     ax
        iret

.getpix:                                    ; AH=0Dh: CX column, DX row -> AL colour
        push    bx
        push    dx
        push    di
        push    es
        mov     bx, ax                      ; keep AH
        mov     ax, 320
        mul     dx
        add     ax, cx
        mov     di, ax
        mov     ax, FB_SEG
        mov     es, ax
        mov     al, [es:di]
        mov     ah, bh
        pop     es
        pop     di
        pop     dx
        pop     bx
        iret

.dcc:                                       ; AH=1Ah: display combination code -> VGA with colour analog display
        cmp     al, 00h
        jne     .dcc_set
        mov     bx, 0008h                   ; BL = 08h active display, BH = 00h no second display
.dcc_set:
        mov     al, 1Ah                     ; "function supported"
        iret

.alt:                                       ; AH=12h: only BL=10h (EGA/VGA information) matters
        cmp     bl, 10h
        jne     .alt_other
        mov     bx, 0003h                   ; BH = 0 colour, BL = 3 (256 KB)
        mov     cx, 0009h                   ; switch settings
        iret
.alt_other:
        mov     al, 12h                     ; "function supported"
        iret

.pal:                                       ; AH=10h: palette
        cmp     al, 10h
        je      .set1
        cmp     al, 12h
        je      .setblk
        cmp     al, 15h
        je      .get1
        cmp     al, 17h
        je      .getblk
        jmp     .chain                      ; attribute palette, border, blink: the BIOS

.set1:                                      ; AX=1010h: BX entry, DH red, CH green, CL blue
        push    ax
        push    dx
        mov     al, bl
        mov     dx, DAC_WINDEX
        out     dx, al
        pop     ax                          ; AH = red (old DH)
        push    ax
        mov     dx, DAC_DATA
        mov     al, ah
        out     dx, al
        mov     al, ch
        out     dx, al
        mov     al, cl
        out     dx, al
        pop     dx
        pop     ax
        iret

.setblk:                                    ; AX=1012h: BX first entry, CX count, ES:DX table of R, G, B
        push    ax
        push    cx
        push    dx
        push    si
        mov     si, dx
        mov     al, bl
        mov     dx, DAC_WINDEX
        out     dx, al
        inc     dx                          ; 3C9h
        mov     ax, cx                      ; bytes = count * 3
        shl     cx, 1
        add     cx, ax
        jcxz    .sb_end
.sb_loop:
        mov     al, [es:si]
        out     dx, al
        inc     si
        loop    .sb_loop
.sb_end:
        pop     si
        pop     dx
        pop     cx
        pop     ax
        iret

.get1:                                      ; AX=1015h: BX entry -> DH red, CH green, CL blue
        push    ax
        push    dx                          ; DL must come back unchanged
        mov     al, bl
        mov     dx, DAC_RINDEX
        out     dx, al
        mov     dx, DAC_DATA
        in      al, dx
        mov     ah, al                      ; red, into DH below
        in      al, dx
        mov     ch, al
        in      al, dx
        mov     cl, al
        pop     dx
        mov     dh, ah
        pop     ax
        iret

.getblk:                                    ; AX=1017h: BX first entry, CX count -> ES:DX table
        push    ax
        push    cx
        push    dx
        push    di
        mov     di, dx
        mov     al, bl
        mov     dx, DAC_RINDEX
        out     dx, al
        mov     dx, DAC_DATA
        mov     ax, cx
        shl     cx, 1
        add     cx, ax
        jcxz    .gb_end
.gb_loop:
        in      al, dx
        mov     [es:di], al
        inc     di
        loop    .gb_loop
.gb_end:
        pop     di
        pop     dx
        pop     cx
        pop     ax
        iret

; ---------------------------------------------------------------------------
; INT 19h: boot from drive A: (our image)
; ---------------------------------------------------------------------------
int19:
        sti
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     al, [BDA_EQUIP]
        or      al, 01h                     ; a diskette drive is installed
        and     al, 3Fh                     ; bits 7-6 = 00: one drive
        mov     [BDA_EQUIP], al
        mov     byte [BDA_ROWS], 24         ; 25 rows: FreeDOS tools (vecho) read this, an XT BIOS never sets it
        mov     byte [BDA_HDCOUNT], 1       ; the BIOS POST may have rewritten it
        mov     cx, 3                       ; up to 3 tries
.try:
        push    cx
        mov     ax, 0201h                   ; read 1 sector
        mov     bx, 7C00h                   ; to 0000:7C00
        mov     cx, 0001h                   ; cylinder 0, sector 1
        xor     dx, dx                      ; head 0, drive 0
        int     13h
        pop     cx
        jnc     .boot
        loop    .try
        int     18h                         ; no boot: let the BIOS report it
.boot:
        xor     dx, dx                      ; DL = boot drive 0
        jmp     0000h:7C00h

; ---------------------------------------------------------------------------
; INT 13h: diskette services for drive 0
; ---------------------------------------------------------------------------
int13:
        sti
        cld
        cmp     dl, 80h
        je      .hdd
        or      dl, dl
        jz      .drive0
        cmp     ah, 15h                     ; disk type of another drive: "not present"
        jne     .nodrive
        xor     ah, ah
        jmp     ok_ret
.nodrive:
        mov     ah, ST_TIMEOUT              ; no such drive
        jmp     err_ret

.hdd:                                       ; ---- drive 80h: the hard disk
        cmp     ah, 00h
        je      .reset
        cmp     ah, 01h
        je      .status
        cmp     ah, 02h
        je      .hrw
        cmp     ah, 03h
        je      .hrw
        cmp     ah, 04h
        je      .verify
        cmp     ah, 08h
        je      .hparams
        cmp     ah, 15h
        je      .htype
        cmp     ah, 09h                     ; 09 init parameters, 0C seek, 0D alternate reset,
        je      .reset                      ; 10 test ready, 11 recalibrate, 14 diagnostics: all fine
        cmp     ah, 0Ch
        je      .reset
        cmp     ah, 0Dh
        je      .reset
        cmp     ah, 10h
        je      .reset
        cmp     ah, 11h
        je      .reset
        cmp     ah, 14h
        je      .reset
        mov     ah, ST_BADCMD               ; includes 41h (no LBA extensions): DOS then uses CHS
        jmp     err_ret

.hparams:                                   ; AH=08h: CH/CL last cylinder and sectors, DH last head, DL drives
        xor     ax, ax
        mov     ch, (HCYLS-1) & 0FFh
        mov     cl, HSPT | (((HCYLS-1) >> 8) << 6)
        mov     dh, HHEADS-1
        mov     dl, 1
        jmp     ok_ret

.htype:                                     ; AH=15h: fixed disk, CX:DX = number of sectors
        mov     ah, 03h
        mov     cx, HDD_SIZE >> 16
        mov     dx, HDD_SIZE & 0FFFFh
        jmp     ok_ret

.hrw:                                       ; read/write: same stack frame as .rw, then the shared transfer loop
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ax
        mov     bp, sp
        mov     di, bx                      ; ES:DI = caller buffer
        mov     bx, ax                      ; BH = function, BL = sectors left
        or      al, al
        jz      .rw_done
        mov     al, cl                      ; sector number must be 1..HSPT
        and     al, 3Fh
        jz      .badsec
        cmp     al, HSPT
        ja      .badsec
        dec     al
        xor     ah, ah
        mov     si, ax                      ; SI = sector - 1
        cmp     dh, HHEADS-1
        ja      .badsec
        mov     al, ch                      ; AX = cylinder (CL bits 7-6 are cylinder bits 9-8)
        mov     ah, cl
        rol     ah, 1
        rol     ah, 1
        and     ah, 03h
        cmp     ax, HCYLS
        jae     .badsec
        mov     cl, 4                       ; cylinder * 16 heads (sector and cylinder are already out of CX)
        shl     ax, cl
        add     al, dh                      ; + head
        adc     ah, 0
        mov     cx, HSPT
        mul     cx                          ; (cylinder * 16 + head) * 63 fits in AX
        add     ax, si
        add     ax, HDD_BASE
        mov     bp, ax                      ; BP = device sector
        jmp     .next

.drive0:
        cmp     ah, 00h
        je      .reset
        cmp     ah, 01h
        je      .status
        cmp     ah, 02h
        je      .rw
        cmp     ah, 03h
        je      .rw
        cmp     ah, 04h
        je      .verify
        cmp     ah, 05h
        je      .reset
        cmp     ah, 08h
        je      .params
        cmp     ah, 15h
        je      .type
        cmp     ah, 16h
        je      .reset                      ; change line: "not changed"
        cmp     ah, 17h
        je      .reset
        cmp     ah, 18h
        je      .media
        mov     ah, ST_BADCMD
        jmp     err_ret

.reset:
        xor     ah, ah
        jmp     ok_ret

.status:
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ah, [BDA_STATUS]            ; last status, then clear it
        mov     byte [BDA_STATUS], 0
        pop     ds
        or      ah, ah
        jnz     err_ret_nostore
        jmp     ok_ret

.verify:
        xor     ah, ah                      ; nothing can be wrong with the image; AL unchanged
        jmp     ok_ret

.type:
        mov     ah, 01h                     ; diskette, no change line
        jmp     ok_ret

.params:                                    ; AH=08h: BX, CX, DX, ES:DI are outputs
        xor     ax, ax
        mov     bx, 0004h                   ; 1.44 MB drive
        mov     cx, ((CYLS-1) << 8) | SPT   ; CH = last cylinder, CL = sectors per track
        mov     dx, ((HEADS-1) << 8) | 1    ; DH = last head, DL = 1 drive
        push    cs
        pop     es
        mov     di, dpt
        jmp     ok_ret

.media:                                     ; AH=18h: ES:DI = parameter table
        push    cs
        pop     es
        mov     di, dpt
        xor     ah, ah
        jmp     ok_ret

; ---- read (AH=2) / write (AH=3): AL sectors, CH/CL cylinder and sector, DH head, ES:BX buffer
.rw:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ax                          ; [bp+0] after the mov below: original AX (AL = count)
        mov     bp, sp
        mov     di, bx                      ; ES:DI = caller buffer
        mov     bx, ax                      ; BH = function, BL = sectors left

        or      al, al                      ; zero sectors: nothing to do
        jz      .rw_done

        mov     al, cl                      ; sector number must be 1..SPT
        and     al, 3Fh
        jz      .badsec
        cmp     al, SPT
        ja      .badsec
        dec     al
        xor     ah, ah
        mov     si, ax                      ; SI = sector - 1
        cmp     dh, HEADS-1
        ja      .badsec
        mov     al, ch                      ; AX = cylinder (CL bits 7-6 are cylinder bits 9-8)
        mov     ah, cl
        rol     ah, 1
        rol     ah, 1
        and     ah, 03h
        cmp     ax, CYLS
        jae     .badsec
        shl     ax, 1                       ; (cylinder * HEADS + head) * SPT + sector - 1
        add     al, dh
        adc     ah, 0
        mov     cx, SPT
        mul     cx                          ; DX:AX (DX = 0 for a floppy)
        add     ax, si
        mov     bp, ax                      ; BP = LBA (BP no longer points at the stack)

.next:
        mov     dx, DISK_PORT
        mov     ax, bp
        out     dx, al                      ; 300h: LBA 7-0
        inc     dx
        mov     al, ah
        out     dx, al                      ; 301h: LBA 15-8
        inc     dx
        xor     al, al
        out     dx, al                      ; 302h: LBA 23-16
        inc     dx                          ; 303h
        cmp     bh, 03h
        je      .write1

        mov     al, 1                       ; read sector into the window
        out     dx, al
        call    wait_done
        jc      .ioerr
        push    ds
        push    cs
        pop     ds
        mov     si, BUF_OFF                 ; window -> caller buffer
        mov     cx, 256
        rep     movsw
        pop     ds
        jmp     .advance

.write1:
        push    ds
        push    es
        push    es
        pop     ds
        mov     si, di                      ; caller buffer -> window
        push    cs
        pop     es
        mov     di, BUF_OFF
        mov     cx, 256
        rep     movsw
        mov     di, si                      ; caller pointer moves on by 512
        pop     es
        pop     ds
        mov     al, 2                       ; write the window to the sector
        out     dx, al
        call    wait_done
        jc      .ioerr

.advance:
        inc     bp                          ; next LBA
        dec     bl
        jnz     .next

.rw_done:
        pop     ax                          ; AL = sectors requested = sectors done
        xor     ah, ah
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        jmp     ok_ret

.badsec:
        mov     ah, ST_NOTFOUND
        jmp     .rw_err
.ioerr:
        mov     ah, ST_TIMEOUT
.rw_err:
        mov     bp, sp
        mov     al, [bp]                    ; sectors requested
        sub     al, bl                      ; minus sectors left = sectors done
        add     sp, 2                       ; drop saved AX
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        jmp     err_ret

; ---------------------------------------------------------------------------
; wait_done: DX = 303h. Waits while busy. CF = 1 on error, not ready or timeout.
; ---------------------------------------------------------------------------
wait_done:
        push    cx
        xor     cx, cx                      ; 65536 polls
.poll:
        in      al, dx
        test    al, 80h
        jz      .idle
        loop    .poll
        jmp     .fail                       ; still busy: give up
.idle:
        test    al, 40h                     ; image must be loaded
        jz      .fail
        test    al, 01h                     ; LBA past the end of the image
        jnz     .fail
        pop     cx
        clc
        ret
.fail:
        pop     cx
        stc
        ret

; ---------------------------------------------------------------------------
; common returns: AH = status, CF in the caller's flags
; ---------------------------------------------------------------------------
ok_ret:
        push    ds
        push    ax
        xor     ax, ax
        mov     ds, ax
        pop     ax
        mov     [BDA_STATUS], ah
        pop     ds
        clc
        retf    2                           ; return without restoring the old flags (keeps CF)

err_ret:
        push    ds
        push    ax
        xor     ax, ax
        mov     ds, ax
        pop     ax
        mov     [BDA_STATUS], ah
        pop     ds
err_ret_nostore:
        stc
        retf    2

        times   (7*512 - 1) - ($ - $$) db 0 ; pad the ROM part
        db      0                           ; checksum byte, set by tools/romsum.py
        times   512 db 0                    ; the window area (RAM in hardware) keeps the image 4 KB
