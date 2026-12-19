; soc_b_uart_rx.asm -- verification-B independent SoC test T3.
; External serial input on the SoC top-level uart_rxd_i pin (driven by the
; monitor bench, not by loopback): one 8N1 byte 0x96 at divisor 2.
;   * master PIC base 0x60 (IR4 -> vector 0x64), IMR 0xEF (IR4 only)
;   * UART divisor 2, FIFO on, IER=0x01 (RDA only), OUT2 on
;   * the received-byte-available interrupt must fire exactly once
;   * ISR reads IIR (expect 0xC4 = FIFO+RDA), RBR (expect 0x96), LSR
;     (expect 0x60), clears IER, specific EOI 0x64
;   * checks initial LSR (0x60), LCR/DLL/DLM/SCR/IER/IMR readbacks,
;     final IER=0, final master ISR=0 and IRR=0.
; Expected values derived by hand / independent Python model.
; ASCII only. Variables pinned at physical 0x0E00.
[BITS 16]
[ORG 0x0000]

%define PIC_M_CMD   0x0020
%define PIC_M_DATA  0x0021
%define PIC_S_CMD   0x00A0
%define PIC_S_DATA  0x00A1
%define SIGNATURE   0x42330003
%define RX_BYTE     0x96

%macro fail 1
    mov eax, 0xBAD00000 + %1
    mov ebp, fail_code
    mov [ebp], eax
    jmp fail_halt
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

[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x0003F000

    xor eax, eax
    mov ebp, rx_isr_count
    mov [ebp], eax
    mov ebp, last_iir
    mov [ebp], eax
    mov ebp, rx_byte
    mov [ebp], eax
    mov ebp, lsr_idle
    mov [ebp], eax
    mov ebp, lsr_after
    mov [ebp], eax
    mov ebp, bad_count
    mov [ebp], eax
    mov ebp, rx_done
    mov [ebp], eax
    mov ebp, loops
    mov [ebp], eax
    mov ebp, fail_code
    mov [ebp], eax
    mov ebp, done_flag
    mov [ebp], eax
    mov ebp, lcr_rb
    mov [ebp], eax
    mov ebp, dll_rb
    mov [ebp], eax
    mov ebp, dlm_rb
    mov [ebp], eax
    mov ebp, scr_rb
    mov [ebp], eax
    mov ebp, ier_rb
    mov [ebp], eax
    mov ebp, imr_rb
    mov [ebp], eax
    mov ebp, ier_final_rb
    mov [ebp], eax
    mov ebp, final_isr
    mov [ebp], eax
    mov ebp, final_irr
    mov [ebp], eax

    ; ---- master 8259A: vector base 0x60, cascade IR2, IMR 0xEF (IR4 only)
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_DATA
    mov al, 0x60
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xEF
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_rb
    mov [ebp], ebx
    cmp al, 0xEF
    je .m_ok
    fail 1
.m_ok:

    ; ---- slave 8259A: vector base 0x68, cascade identity 2, IMR 0xFF
    mov dx, PIC_S_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_S_DATA
    mov al, 0x68
    out dx, al
    mov al, 0x02
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFF
    out dx, al
    in al, dx
    cmp al, 0xFF
    je .s_ok
    fail 2
.s_ok:

    ; ---- UART init: IER=0, DLAB, divisor 2, 8N1, FIFO on, MCR OUT2|DTR
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    mov al, 0x02
    out dx, al
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x03
    out dx, al
    mov dx, 0x3FA
    mov al, 0x07
    out dx, al
    mov dx, 0x3FC
    mov al, 0x03
    out dx, al

    ; readbacks: LCR, DLL, DLM, SCR
    mov dx, 0x3FB
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, lcr_rb
    mov [ebp], ebx
    cmp al, 0x03
    je .rb_lcr
    fail 3
.rb_lcr:
    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, dll_rb
    mov [ebp], ebx
    cmp al, 0x02
    je .rb_dll
    fail 4
.rb_dll:
    mov dx, 0x3F9
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, dlm_rb
    mov [ebp], ebx
    cmp al, 0x00
    je .rb_dlm
    fail 5
.rb_dlm:
    mov dx, 0x3FB
    mov al, 0x03
    out dx, al
    mov dx, 0x3FF
    mov al, 0x3C
    out dx, al
    mov dx, 0x3FF
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, scr_rb
    mov [ebp], ebx
    cmp al, 0x3C
    je .rb_scr
    fail 6
.rb_scr:

    ; LSR with idle receiver and idle transmitter: THRE|TEMT = 0x60
    mov dx, 0x3FD
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, lsr_idle
    mov [ebp], ebx
    cmp al, 0x60
    je .lsr_ok
    fail 7
.lsr_ok:

    ; enable RDA interrupt only
    mov dx, 0x3F9
    mov al, 0x01
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, ier_rb
    mov [ebp], ebx
    cmp al, 0x01
    je .ier_ok
    fail 8
.ier_ok:

    sti
.wait_rx:
    inc dword [loops]
    cmp dword [rx_done], 0
    je .wait_rx
    cli

    cmp dword [rx_isr_count], 1
    je .c1
    fail 9
.c1:
    cmp dword [rx_byte], RX_BYTE
    je .c2
    fail 10
.c2:
    cmp dword [last_iir], 0xC4
    je .c3
    fail 11
.c3:
    cmp dword [lsr_after], 0x60
    je .c4
    fail 12
.c4:
    cmp dword [bad_count], 0
    je .c5
    fail 13
.c5:
    cmp dword [rx_done], 1
    je .c6
    fail 14
.c6:
    mov dx, 0x3F9
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, ier_final_rb
    mov [ebp], ebx
    cmp al, 0x00
    je .c7
    fail 15
.c7:
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, final_isr
    mov [ebp], ebx
    cmp al, 0x00
    je .c8
    fail 16
.c8:
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, final_irr
    mov [ebp], ebx
    cmp al, 0x00
    je .c9
    fail 17
.c9:
    mov dword [done_flag], 1
    mov eax, SIGNATURE
    jmp success_halt

; ---- UART ISR, vector 0x64 (master IRQ4) ----
uart_isr:
    push eax
    push ebx
    push edx
    xor eax, eax
    mov dx, 0x3FA
    in al, dx
    mov ebp, last_iir
    mov [ebp], eax
    and al, 0x0F
    cmp al, 0x04
    jne .bad
    inc dword [rx_isr_count]
    mov dx, 0x3F8
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, rx_byte
    mov [ebp], ebx
    mov dx, 0x3FD
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, lsr_after
    mov [ebp], ebx
    ; disable RDA interrupt
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dword [rx_done], 1
    jmp .eoi
.bad:
    inc dword [bad_count]
.eoi:
    mov dx, PIC_M_CMD
    mov al, 0x64
    out dx, al
    pop edx
    pop ebx
    pop eax
    iretd

fail_halt:
    cli
    hlt
    jmp near fail_halt

success_halt:
    cli
    hlt
    jmp near success_halt

align 8
gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

%macro gate 2
    dw (%2), 0x0008, (%1 << 8), 0x0000
%endmacro

align 8
idt:
    times 0x64 dq 0
    gate 0x8E, uart_isr         ; vector 0x64: master IRQ4
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
times (0x0E00 - ($ - $$)) db 0x00
rx_isr_count:   dd 0   ; 0E00
last_iir:       dd 0   ; 0E04
rx_byte:        dd 0   ; 0E08
lsr_idle:       dd 0   ; 0E0C
lsr_after:      dd 0   ; 0E10
bad_count:      dd 0   ; 0E14
rx_done:        dd 0   ; 0E18
loops:          dd 0   ; 0E1C
fail_code:      dd 0   ; 0E20
done_flag:      dd 0   ; 0E24
lcr_rb:         dd 0   ; 0E28
dll_rb:         dd 0   ; 0E2C
dlm_rb:         dd 0   ; 0E30
scr_rb:         dd 0   ; 0E34
ier_rb:         dd 0   ; 0E38
imr_rb:         dd 0   ; 0E3C
ier_final_rb:   dd 0   ; 0E40
final_isr:      dd 0   ; 0E44
final_irr:      dd 0   ; 0E48
