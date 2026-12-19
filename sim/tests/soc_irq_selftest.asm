; soc_irq_selftest.asm -- end-to-end interrupt self-test program for the
; Xianli-32 bring-up SoC (xianli32_soc: real core + real 8259A PIC pair +
; real 8254 PIT + real 16550 COM1 UART + bring-up RAM).
;
; Flow:
;   1. real-mode reset at physical 0: set up GDT/IDT, enter flat 32-bit
;      ring-0 protected mode;
;   2. initialize master PIC (ICW1/2/3/4 + OCW1 mask 0xFE) and slave PIC
;      (ICW1/2/3/4 + OCW1 mask 0xFF), read back both IMRs through port I/O;
;   3. program PIT channel 0 for mode 2 (rate generator), binary, count 128
;      (control word 0x34 on 0x43, low byte 0x80 then high byte 0x00 on 0x40).
;      With SoC PIT_TICK_DIV=4 the OUT0 period is 128 * 4 = 512 clk cycles;
;   4. STI and spin in a real main loop (increment main_loops) while real
;      PIC IRQ0 interrupts enter the vector 0x20 timer ISR. The ISR counts,
;      sends non-specific EOI (0x20 to 0x20) and executes IRETD. The main
;      loop waits until at least 4, then 6 timer interrupts have happened
;      and verifies that main_loops still makes progress between them;
;   5. initialize COM1 16550 (IER=0, DLAB divisor 1 -> 16 clk/bit, 8N1,
;      FCR=0x07, MCR=0x03), read back LCR/DLL/DLM/SCR, and poll LSR.THRE
;      to transmit the first 4 marker bytes "SOC-" (8N1, divisor 1);
;   6. wait for TEMT, then enable UART THRE+RDA interrupts (IER=0x03) and
;      unmask master PIC IRQ0+IRQ4 (OCW1=0xEE). Every THRE interrupt enters
;      the vector 0x24 UART ISR through real PIC IRQ4; the ISR reads IIR
;      (0xC2 expected: FIFO enabled, THRE identification) to clear the
;      source, writes exactly one remaining marker byte to THR, or on the
;      final interrupt disables THRE interrupts and sets uart_done. Every
;      ISR path ends with EOI (0x20) + IRETD. The remaining 9 bytes of the
;      marker are therefore transmitted entirely interrupt-driven;
;   7. main loop spins on uart_done (still counting main_loops and still
;      serving timer interrupts), checks UART ISR count = 10 and marker
;      pointer at end, polls LSR.TEMT so the last stop bit has left the pin,
;      checks timer_count progressed past 7, then halts with EAX=0x534F4351.
;
; On success the UART pin carries "SOC-IRQ PASS\n" (13 bytes: 4 polled +
; 9 interrupt-driven). Failure leaves EAX=0xBAD0000n (n = check id) and
; stores it in fail_code. RAM variables observed by the testbench:
;   timer_count, main_loops, loops_at_4, uart_isr_count, uart_tx_index,
;   uart_tx_ptr, uart_done, last_iir, fail_code, done_flag.
; ASCII only. All code/data stay below physical 0x1000.
[BITS 16]
[ORG 0x0000]

%define UART_BASE   0x03F8
%define PIC_M_CMD   0x0020
%define PIC_M_DATA  0x0021
%define PIC_S_CMD   0x00A0
%define PIC_S_DATA  0x00A1
%define PIT_CH0     0x0040
%define PIT_CMD     0x0043
%define PIT_COUNT   128
%define PREFETCH_LEN 4
%define MSG_LEN     13
%define EXPECTED_UART_ISRS 10

%macro fail 1
    mov eax, 0xBAD00000 + %1
    mov [fail_code], eax
    jmp fail_halt
%endmacro

%macro expect_al 2
    cmp al, %1
    je %%ok
    fail %2
%%ok:
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

; ---------------------------------------------------------------------------
[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x0003F000

    mov dword [timer_count], 0
    mov dword [main_loops], 0
    mov dword [loops_at_4], 0
    mov dword [uart_isr_count], 0
    mov dword [uart_tx_index], 0
    mov dword [uart_tx_ptr], msg
    mov dword [uart_done], 0
    mov dword [last_iir], 0
    mov dword [fail_code], 0
    mov dword [done_flag], 0

    ; ---- master 8259A: ICW1..ICW4, then OCW1 mask 0xFE (only IR0 open) ----
    mov dx, PIC_M_CMD
    mov al, 0x11                ; ICW1: edge triggered, ICW4 needed
    out dx, al
    mov dx, PIC_M_DATA
    mov al, 0x20                ; ICW2: master vectors 0x20..0x27
    out dx, al
    mov al, 0x04                ; ICW3: slave on IR2
    out dx, al
    mov al, 0x01                ; ICW4: 8086 mode, normal EOI
    out dx, al
    mov al, 0xFE                ; OCW1: mask all except IR0
    out dx, al
    in al, dx                   ; read IMR back
    expect_al 0xFE, 1

    ; ---- slave 8259A: ICW1..ICW4, then OCW1 mask 0xFF (no slave pins) ----
    mov dx, PIC_S_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_S_DATA
    mov al, 0x28                ; ICW2: slave vectors 0x28..0x2F
    out dx, al
    mov al, 0x02                ; ICW3: cascade identity 2
    out dx, al
    mov al, 0x01                ; ICW4: 8086 mode, normal EOI
    out dx, al
    mov al, 0xFF                ; OCW1: mask every slave input
    out dx, al
    in al, dx                   ; read IMR back
    expect_al 0xFF, 2

    ; ---- 8254 PIT channel 0: mode 2, lobyte/hibyte, binary, count 128 ----
    mov dx, PIT_CMD
    mov al, 0x34                ; ch0, access lobyte/hibyte, mode 2, binary
    out dx, al
    mov dx, PIT_CH0
    mov al, 0x80                ; low byte of 0x0080
    out dx, al
    xor al, al
    out dx, al                  ; high byte 0x00 -> count 128 loaded

    sti

    ; ---- phase 1: real timer IRQ0 via PIC vector 0x20, >= 4 interrupts ----
.wait_timer4:
    inc dword [main_loops]
    cmp dword [timer_count], 4
    jc .wait_timer4

    pushfd
    pop eax
    test eax, 0x200
    jnz .if_enabled
    fail 3
.if_enabled:
    mov edi, main_loops
    mov eax, [edi]
    mov edi, loops_at_4
    mov [edi], eax

    ; Main loop must keep running while two more timer interrupts arrive.
.wait_timer6:
    inc dword [main_loops]
    cmp dword [timer_count], 6
    jc .wait_timer6
    mov edi, main_loops
    mov eax, [edi]
    mov edi, loops_at_4
    mov ecx, [edi]
    sub eax, ecx
    jnz .loop_progress
    fail 4
.loop_progress:

    ; ---- initialize COM1 16550 (polling mode, divisor 1 -> 16 clk/bit) ----
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al                  ; IER = 0
    mov dx, UART_BASE + 3
    mov al, 0x80
    out dx, al                  ; LCR: DLAB = 1
    mov dx, UART_BASE + 0
    mov al, 0x01
    out dx, al                  ; DLL = 1
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al                  ; DLM = 0
    mov dx, UART_BASE + 3
    mov al, 0x03
    out dx, al                  ; LCR: 8N1, DLAB = 0
    mov dx, UART_BASE + 2
    mov al, 0x07
    out dx, al                  ; FCR: FIFO enable + clear RX/TX
    mov dx, UART_BASE + 4
    mov al, 0x03
    out dx, al                  ; MCR: DTR + RTS

    ; ---- UART register readback checks through byte port I/O ----
    mov dx, UART_BASE + 3
    in al, dx
    expect_al 0x03, 10
    mov al, 0x83
    out dx, al                  ; DLAB = 1 again
    mov dx, UART_BASE + 0
    in al, dx
    expect_al 0x01, 11          ; DLL
    mov dx, UART_BASE + 1
    in al, dx
    expect_al 0x00, 12          ; DLM
    mov dx, UART_BASE + 3
    mov al, 0x03
    out dx, al
    in al, dx
    expect_al 0x03, 13          ; LCR back to 8N1
    mov dx, UART_BASE + 7
    mov al, 0xA5
    out dx, al
    in al, dx
    expect_al 0xA5, 14          ; SCR
    mov al, 0x5A
    out dx, al
    in al, dx
    expect_al 0x5A, 15

    ; ---- polling phase: send the first 4 bytes "SOC-" by polling THRE ----
    mov esi, msg
    mov ecx, PREFETCH_LEN
.poll_tx:
    mov al, [esi]
.poll_thre:
    mov dx, UART_BASE + 5
    in al, dx
    test al, 0x20               ; LSR.THRE
    jz .poll_thre
    mov al, [esi]
    mov dx, UART_BASE + 0
    out dx, al                  ; THR
    inc esi
    dec ecx
    jnz .poll_tx

    ; Wait until the polled prefix has fully left the transmitter.
.poll_temt1:
    mov dx, UART_BASE + 5
    in al, dx
    test al, 0x40               ; LSR.TEMT
    jz .poll_temt1

    ; ---- interrupt phase: remaining 9 bytes driven by UART THRE IRQ4 ----
    mov dword [uart_tx_ptr], msg + PREFETCH_LEN
    mov dword [uart_tx_index], PREFETCH_LEN
    mov dx, UART_BASE + 1
    mov al, 0x03                ; IER: RDA + THRE enabled
    out dx, al
    in al, dx
    expect_al 0x03, 16

    mov dx, PIC_M_DATA
    mov al, 0xEE                ; OCW1: unmask IR0 and IR4
    out dx, al
    in al, dx
    expect_al 0xEE, 17

    ; ---- main keeps spinning, serving timer IRQ0 and UART IRQ4 ISRs ----
.wait_uart_done:
    inc dword [main_loops]
    cmp dword [uart_done], 0
    je .wait_uart_done

    mov edi, uart_isr_count
    mov eax, [edi]
    cmp eax, EXPECTED_UART_ISRS
    je .uart_isr_count_ok
    fail 18
.uart_isr_count_ok:
    mov edi, uart_tx_index
    mov eax, [edi]
    cmp eax, MSG_LEN
    je .uart_index_ok
    fail 19
.uart_index_ok:
    ; Drain the transmitter: wait until LSR.TEMT shows the stop bit is out.
.poll_temt2:
    mov dx, UART_BASE + 5
    in al, dx
    test al, 0x40
    jz .poll_temt2

    ; Timer interrupts must have kept firing during the UART phase.
    cmp dword [timer_count], 7
    jnc .timer_extra_ok
    fail 20
.timer_extra_ok:
    mov dword [done_flag], 1
    cli
    mov eax, 0x534F4351         ; "SOC-IRQ" self-test signature
    jmp success_halt

; ---------------------------------------------------------------------------
; Timer interrupt handler, vector 0x20 (master PIC IRQ0 <- PIT channel 0 OUT)
; ---------------------------------------------------------------------------
timer_isr:
    push eax
    push edx
    inc dword [timer_count]
    mov dx, PIC_M_CMD
    mov al, 0x20                ; non-specific EOI
    out dx, al
    pop edx
    pop eax
    iretd

; ---------------------------------------------------------------------------
; UART interrupt handler, vector 0x24 (master PIC IRQ4 <- 16550 irq_o)
; Reads IIR to clear the THRE source, then sends one byte from the message
; pointer or disables THRE interrupts when the message is finished.
; ---------------------------------------------------------------------------
uart_isr:
    push eax
    push ebx
    push ecx
    push edx
    push esi
    push edi
    xor eax, eax
    mov dx, UART_BASE + 2
    in al, dx                   ; IIR read (clears pending THRE)
    mov edi, last_iir
    mov [edi], eax
    and al, 0x0F
    cmp al, 0x02                ; identification = THRE?
    jne .isr_exit

    inc dword [uart_isr_count]
    mov edi, uart_tx_ptr
    mov esi, [edi]
    mov ebx, msg + MSG_LEN
    cmp esi, ebx
    jc .send_next               ; pointer < end -> send one byte

    ; Message fully queued: disable further THRE interrupts and flag done.
    mov dx, UART_BASE + 1
    xor al, al
    out dx, al                  ; IER = 0
    mov dword [uart_done], 1
    jmp .isr_exit

.send_next:
    mov al, [esi]
    mov dx, UART_BASE + 0
    out dx, al                  ; THR
    inc esi
    mov edi, uart_tx_ptr
    mov [edi], esi
    mov edi, uart_tx_index
    mov eax, [edi]
    inc eax
    mov [edi], eax

.isr_exit:
    mov dx, PIC_M_CMD
    mov al, 0x20                ; non-specific EOI
    out dx, al
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    pop eax
    iretd

; ---------------------------------------------------------------------------
fail_halt:
    cli
    hlt
    jmp near fail_halt

success_halt:
    hlt
    jmp near success_halt

; ---------------------------------------------------------------------------
; GDT / IDT
; ---------------------------------------------------------------------------
align 8
gdt:
    dq 0x0000000000000000       ; 0x00 null
    dq 0x00CF9A000000FFFF       ; 0x08 code32 flat ring0
    dq 0x00CF92000000FFFF       ; 0x10 data32 flat ring0
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

%macro gate 2
    ; Handlers live below 64 KiB (ORG 0 image < 0x1000), so offset high word is 0.
    dw (%2), 0x0008, (%1 << 8), 0x0000
%endmacro

align 8
idt:
    times 0x20 dq 0
    gate 0x8E, timer_isr        ; vector 0x20: timer IRQ0
    times 3 dq 0
    gate 0x8E, uart_isr         ; vector 0x24: UART IRQ4
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

; ---------------------------------------------------------------------------
; Observed RAM variables and the UART marker.
; The variable block is pinned at physical 0x0E00 so the testbench can read
; the same offsets without a symbol map. Layout (dword each):
;   0x0E00 timer_count     0x0E14 uart_tx_ptr
;   0x0E04 main_loops      0x0E18 uart_done
;   0x0E08 loops_at_4      0x0E1C last_iir
;   0x0E0C uart_isr_count  0x0E20 fail_code
;   0x0E10 uart_tx_index   0x0E24 done_flag
;   0x0E28 msg: "SOC-IRQ PASS", 10
; ---------------------------------------------------------------------------
align 4
times (0x0E00 - ($ - $$)) db 0x00
timer_count:    dd 0
main_loops:     dd 0
loops_at_4:     dd 0
uart_isr_count: dd 0
uart_tx_index:  dd 0
uart_tx_ptr:    dd 0
uart_done:      dd 0
last_iir:       dd 0
fail_code:      dd 0
done_flag:      dd 0

msg:            db "SOC-IRQ PASS", 10
image_end:
