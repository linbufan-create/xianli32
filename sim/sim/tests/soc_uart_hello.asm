; soc_uart_hello.asm -- real-mode COM1 16550 bring-up program for the
; Xianli-32 SoC (xianli32_soc + real xianli32_core + xianli32_uart16550).
; Loaded at physical 0x0000; the testbench reset stump at FFFFFFF0 only
; performs a far jump 0000:0000 after setting up real-mode segments.
;
; The program:
;   1. initializes COM1 (0x3F8-0x3FF) in the standard 16550 sequence:
;      IER=0, LCR=0x80 (DLAB), DLL=1, DLM=0, LCR=0x03 (8N1, DLAB=0),
;      FCR=0x07 (FIFO enable + clear RX/TX), MCR=0x03 (DTR+RTS, no loopback);
;   2. reads back DLAB/DLL/DLM/LCR and writes/reads the scratch register
;      through 8-bit IN/OUT to prove both register read and write paths;
;   3. polls LSR.THRE (bit5) before every byte and writes the marker bytes
;      to THR with 8-bit OUT (dx,al);
;   4. polls LSR.TEMT (bit6) so the final stop bit has fully left the chip
;      before halting.
;
; UART divisor is 1: bit time = 16 * divisor = 16 clk_i cycles, 8N1 frame
; = start(0) + 8 data bits LSB first + stop(1) = 10 bit times.
; The testbench decodes the marker from the real uart_txd_o pin with this
; 8N1 timing. Success leaves EAX = 0x55415254 ("UART"); failures leave
; EAX = 0xBAD0000n where n is the failing check number.
; The same source also builds the optional boot ROM image with -DBOOTROM:
; in that mode the program runs from offsets 0x0000.. of the reset CS base
; 0xFFFF0000 without DS/stack accesses (characters are emitted from
; immediates), and a reset stub is placed at offset 0xFFF0 so that reset
; at FFFFFFF0 executes `cli; jmp near 0x0000`. The resulting 64 KiB image
; is what rtl/xianli32_boot_rom.sv stores as line constants.
; ASCII only.
[BITS 16]
[ORG 0x0000]

%define UART_BASE 0x03F8

start:
    cli
%ifndef BOOTROM
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
%endif

; ---- standard 16550 COM1 initialization ----
    mov dx, UART_BASE + 1       ; IER
    xor al, al
    out dx, al                  ; disable all UART interrupts

    mov dx, UART_BASE + 3       ; LCR
    mov al, 0x80
    out dx, al                  ; DLAB=1: next writes go to divisor latches

    mov dx, UART_BASE + 0       ; DLL
    mov al, 0x01
    out dx, al                  ; divisor low = 1 -> 16 clk per bit
    mov dx, UART_BASE + 1       ; DLM
    xor al, al
    out dx, al                  ; divisor high = 0

    mov dx, UART_BASE + 3       ; LCR
    mov al, 0x03
    out dx, al                  ; 8N1, DLAB=0, break off

    mov dx, UART_BASE + 2       ; FCR (write) / IIR (read)
    mov al, 0x07
    out dx, al                  ; FIFO enable, clear RX FIFO, clear TX FIFO
                                ; (bits 7:6 trigger level ignored by chip)

    mov dx, UART_BASE + 4       ; MCR
    mov al, 0x03
    out dx, al                  ; DTR=1, RTS=1, OUT2=0, loopback=0 -> TX pin

; ---- read-back checks through the 8-bit port path ----
    mov dx, UART_BASE + 3       ; LCR
    in al, dx
    cmp al, 0x03
    jne fail_1

    mov al, 0x83                ; DLAB=1 again to read divisor latches
    out dx, al
    mov dx, UART_BASE + 0       ; DLL
    in al, dx
    cmp al, 0x01
    jne fail_2
    mov dx, UART_BASE + 1       ; DLM
    in al, dx
    cmp al, 0x00
    jne fail_3
    mov dx, UART_BASE + 3       ; back to 8N1 with DLAB=0
    mov al, 0x03
    out dx, al
    in al, dx
    cmp al, 0x03
    jne fail_4

    mov dx, UART_BASE + 7       ; SCR scratch register
    mov al, 0xA5
    out dx, al
    in al, dx
    cmp al, 0xA5
    jne fail_5
    mov al, 0x5A
    out dx, al
    in al, dx
    cmp al, 0x5A
    jne fail_6

; ---- send the identify marker by polling LSR.THRE before each byte ----
%ifdef BOOTROM
; ROM build: no data-segment accesses; each character is an immediate.
%macro txchar 1
%%poll:
    mov dx, UART_BASE + 5       ; LSR
    in al, dx
    test al, 0x20               ; THRE
    jz %%poll
    mov dx, UART_BASE + 0       ; THR
    mov al, %1
    out dx, al
%endmacro
    txchar 'X'
    txchar 'I'
    txchar 'A'
    txchar 'N'
    txchar 'L'
    txchar 'I'
    txchar '3'
    txchar '2'
    txchar '-'
    txchar 'S'
    txchar 'O'
    txchar 'C'
    txchar '-'
    txchar 'P'
    txchar 'A'
    txchar 'S'
    txchar 'S'
    txchar 13
    txchar 10
%else
    mov si, msg
send_loop:
    mov al, [si]
    test al, al
    jz send_done
poll_thre:
    mov dx, UART_BASE + 5       ; LSR
    in al, dx
    test al, 0x20               ; THRE: THR empty
    jz poll_thre
    mov al, [si]                ; reload character clobbered by LSR read
    mov dx, UART_BASE + 0       ; THR
    out dx, al
    add si, 1
    jmp send_loop

send_done:
%endif
; ---- wait until transmitter (including shift register) is empty ----
poll_temt:
    mov dx, UART_BASE + 5       ; LSR
    in al, dx
    test al, 0x40               ; TEMT: transmitter empty
    jz poll_temt
    test al, 0x20               ; LSR snapshot should also show THRE
    jz fail_7

    mov eax, 0x55415254         ; "UART"
    jmp halt

fail_1:
    mov eax, 0xBAD00001
    jmp halt
fail_2:
    mov eax, 0xBAD00002
    jmp halt
fail_3:
    mov eax, 0xBAD00003
    jmp halt
fail_4:
    mov eax, 0xBAD00004
    jmp halt
fail_5:
    mov eax, 0xBAD00005
    jmp halt
fail_6:
    mov eax, 0xBAD00006
    jmp halt
fail_7:
    mov eax, 0xBAD00007
    jmp halt

halt:
    hlt
    jmp halt

%ifndef BOOTROM
msg: db "XIANLI32-SOC-PASS", 13, 10, 0
%else
; Reset vector line at FFFFFFF0: cli; jmp near 0x0000 (offset wraps
; 0xFFF0 + 3 + 0x000D = 0x10000 -> 0x0000 with the reset CS base intact).
    times (0xFFF0 - ($ - $$)) db 0x90
reset_vector:
    cli
    jmp near start
    times (0x10000 - ($ - $$)) db 0x90
%endif
