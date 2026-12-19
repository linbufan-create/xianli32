; soc_b_uart_variant.asm -- verification-B independent SoC test T2.
; UART 16550 THRE interrupt on master IRQ4, plus masked-timer pending check.
; Different from the designer self-test:
;   * master PIC base 0x50 (IR0 -> 0x50, IR4 -> 0x54), slave base 0x58
;   * UART divisor 3 (designer used 1), prefix of 3 polled bytes, 10 driven
;     bytes, 13-byte message "U2:uart-B-ok\n"
;   * only IR4 unmasked (IMR 0xEF); specific EOI 0x64 for IR4, 0x60 for IR0
;   * PIT channel 0 mode 2 count 300 runs while IR0 is masked; the request
;     must stay latched in IRR0 and be delivered exactly once (vector 0x50)
;     when IR0 is later unmasked; the timer ISR masks IR0 immediately.
;   * LCR/DLL/DLM/SCR/IER/IMR readbacks are checked too.
; Expected values derived by hand / independent Python model.
; ASCII only. Variables pinned at physical 0x0E00.
[BITS 16]
[ORG 0x0000]

%define PIC_M_CMD   0x0020
%define PIC_M_DATA  0x0021
%define PIC_S_CMD   0x00A0
%define PIC_S_DATA  0x00A1
%define PIT_CH0     0x0040
%define PIT_CMD     0x0043
%define PIT_COUNT   300
%define PIT_SUPPRESSED 0
%define SIGNATURE   0x42320002
%define MSG_LEN     13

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
    mov ebp, uart_isr_count
    mov [ebp], eax
    mov ebp, last_iir
    mov [ebp], eax
    mov ebp, tx_index
    mov [ebp], eax
    mov ebp, uart_tx_ptr
    mov [ebp], eax
    mov ebp, uart_done
    mov [ebp], eax
    mov ebp, bad_count
    mov [ebp], eax
    mov ebp, irr_masked
    mov [ebp], eax
    mov ebp, imr_ir4
    mov [ebp], eax
    mov ebp, timer_count
    mov [ebp], eax
    mov ebp, imr_timer_readback
    mov [ebp], eax
    mov ebp, loops
    mov [ebp], eax
    mov ebp, fail_code
    mov [ebp], eax
    mov ebp, done_flag
    mov [ebp], eax
    mov ebp, timer_final_isr
    mov [ebp], eax
    mov ebp, uart_eoi_count
    mov [ebp], eax
    mov ebp, timer_eoi_count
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
    mov ebp, ier_final_rb
    mov [ebp], eax
    mov ebp, imr_all_rb
    mov [ebp], eax
    mov ebp, isr_masked_rb
    mov [ebp], eax
    mov ebp, imr_after_timer
    mov [ebp], eax

    ; ---- master 8259A: vector base 0x50, cascade IR2, IMR 0xEF (IR4 only)
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_DATA
    mov al, 0x50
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
    mov ebp, imr_ir4
    mov [ebp], ebx
    cmp al, 0xEF
    je .m_ok
    fail 1
.m_ok:

    ; ---- slave 8259A: vector base 0x58, cascade identity 2, IMR 0xFF
    mov dx, PIC_S_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_S_DATA
    mov al, 0x58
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

    ; ---- PIT channel 0: mode 2, lobyte/hibyte, count 300 = 0x012C
    mov dx, PIT_CMD
    mov al, 0x34
    out dx, al
    mov dx, PIT_CH0
    mov al, 0x2C
    out dx, al
    mov al, 0x01
    out dx, al

    ; ---- UART: IER=0, DLAB, divisor 3, 8N1, FIFO on, MCR OUT2|DTR
    mov dx, 0x3F9
    xor al, al
    out dx, al

    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    mov al, 0x03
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

    ; readbacks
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
    cmp al, 0x03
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
    mov al, 0xA5
    out dx, al
    mov dx, 0x3FF
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, scr_rb
    mov [ebp], ebx
    cmp al, 0xA5
    je .rb_scr
    fail 6
.rb_scr:

    ; ---- polled prefix: first 3 bytes of msg ("U2:")
    mov esi, msg
    mov ecx, 3
.poll_thre:
    mov dx, 0x3FD
    in al, dx
    xor ebx, ebx
    mov bl, al
    and al, 0x20
    cmp al, 0x20
    je .poll_send
    jmp .poll_thre
.poll_send:
    mov al, [esi]
    mov dx, 0x3F8
    out dx, al
    inc esi
    dec ecx
    cmp ecx, 0
    jne .poll_thre
.poll_temt:
    mov dx, 0x3FD
    in al, dx
    and al, 0x40
    cmp al, 0x40
    je .poll_done
    jmp .poll_temt
.poll_done:
    ; esi now points at msg+3
    mov ebp, uart_tx_ptr
    mov [ebp], esi
    mov dword [tx_index], 3

    ; enable THRE interrupt only
    mov dx, 0x3F9
    mov al, 0x02
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, ier_rb
    mov [ebp], ebx
    cmp al, 0x02
    je .ier_ok
    fail 7
.ier_ok:

    sti
.wait_uart:
    inc dword [loops]
    cmp dword [uart_done], 0
    je .wait_uart
    cli

    ; wait until the last byte left the shift register
.wait_temt:
    mov dx, 0x3FD
    in al, dx
    and al, 0x40
    cmp al, 0x40
    jne .wait_temt

    cmp dword [uart_isr_count], 11
    je .c1
    fail 8
.c1:
    cmp dword [tx_index], 13
    je .c2
    fail 9
.c2:
    cmp dword [last_iir], 0xC2
    je .c3
    fail 10
.c3:
    cmp dword [bad_count], 0
    je .c4
    fail 11
.c4:
    cmp dword [uart_done], 1
    je .c5
    fail 12
.c5:
    ; IER must have been zeroed by the final THRE interrupt
    mov dx, 0x3F9
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, ier_final_rb
    mov [ebp], ebx
    cmp al, 0x00
    je .c6
    fail 13
.c6:
    ; master IRR: IR0 latched pending while masked, IR4 idle -> 0x01
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, irr_masked
    mov [ebp], ebx
    cmp al, 0x01
    je .c7
    fail 14
.c7:
    ; master ISR: nothing in service after all specific EOIs -> 0x00
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, isr_masked_rb
    mov [ebp], ebx
    cmp al, 0x00
    je .c8
    fail 15
.c8:
    ; mask everything, read back 0xFF
    mov dx, PIC_M_DATA
    mov al, 0xFF
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_all_rb
    mov [ebp], ebx
    cmp al, 0xFF
    je .c9
    fail 16
.c9:
    ; unmask IR0 only, read back, then enable CPU interrupts:
    ; the one latched IR0 request must be delivered now.
    mov dx, PIC_M_DATA
    mov al, 0xFE
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_timer_readback
    mov [ebp], ebx
    cmp al, 0xFE
    je .c10
    fail 17
.c10:
    sti
.wait_timer:
    inc dword [loops]
    cmp dword [timer_count], 1
    je .timer_seen
    jmp .wait_timer
.timer_seen:
    cli

    cmp dword [timer_count], 1
    je .c11
    fail 18
.c11:
    cmp dword [timer_eoi_count], 1
    je .c12
    fail 19
.c12:
    ; timer ISR masked IR0 first; IMR readback must be 0xFF
    mov dx, PIC_M_DATA
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_after_timer
    mov [ebp], ebx
    cmp al, 0xFF
    je .c13
    fail 20
.c13:
    ; after the timer's specific EOI the in-service register is 0
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, timer_final_isr
    mov [ebp], ebx
    cmp al, 0x00
    je .c14
    fail 21
.c14:
    mov dword [done_flag], 1
    mov eax, SIGNATURE
    jmp success_halt

; ---- UART ISR, vector 0x54 (master IRQ4) ----
uart_isr:
    push eax
    push ebx
    push edx
    push esi
    push edi
    xor eax, eax
    mov dx, 0x3FA
    in al, dx
    mov ebp, last_iir
    mov [ebp], eax
    and al, 0x0F
    cmp al, 0x02
    jne .bad
    inc dword [uart_isr_count]
    mov esi, [uart_tx_ptr]
    cmp esi, msg + MSG_LEN
    jc .send
    ; no more bytes: disable THRE interrupt, mark done
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dword [uart_done], 1
    jmp .eoi
.send:
    mov al, [esi]
    mov dx, 0x3F8
    out dx, al
    inc esi
    mov ebp, uart_tx_ptr
    mov [ebp], esi
    inc dword [tx_index]
    jmp .eoi
.bad:
    inc dword [bad_count]
.eoi:
    inc dword [uart_eoi_count]
    mov dx, PIC_M_CMD
    mov al, 0x64
    out dx, al
    pop edi
    pop esi
    pop edx
    pop ebx
    pop eax
    iretd

; ---- timer ISR, vector 0x50 (master IRQ0) ----
timer_isr:
    push eax
    push edx
    inc dword [timer_count]
    ; mask all sources first so no further timer edge is delivered
    mov dx, PIC_M_DATA
    mov al, 0xFF
    out dx, al
    inc dword [timer_eoi_count]
    ; specific EOI for IR0
    mov dx, PIC_M_CMD
    mov al, 0x60
    out dx, al
    pop edx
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
    times 0x50 dq 0
    gate 0x8E, timer_isr        ; vector 0x50: master IRQ0
    times 3 dq 0
    gate 0x8E, uart_isr         ; vector 0x54: master IRQ4
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
times (0x0E00 - ($ - $$)) db 0x00
uart_isr_count:    dd 0   ; 0E00
last_iir:          dd 0   ; 0E04
tx_index:          dd 0   ; 0E08
uart_tx_ptr:       dd 0   ; 0E0C
uart_done:         dd 0   ; 0E10
bad_count:         dd 0   ; 0E14
irr_masked:        dd 0   ; 0E18
imr_ir4:           dd 0   ; 0E1C
timer_count:       dd 0   ; 0E20
imr_timer_readback: dd 0  ; 0E24
loops:             dd 0   ; 0E28
fail_code:         dd 0   ; 0E2C
done_flag:         dd 0   ; 0E30
timer_final_isr:   dd 0   ; 0E34
uart_eoi_count:    dd 0   ; 0E38
timer_eoi_count:   dd 0   ; 0E3C
msg:               db "U2:uart-B-ok", 0x0A
                   times (13 - ($ - msg)) db 0
                   times (0x0E50 - ($ - $$)) db 0
lcr_rb:            dd 0   ; 0E50
dll_rb:            dd 0   ; 0E54
dlm_rb:            dd 0   ; 0E58
scr_rb:            dd 0   ; 0E5C
ier_rb:            dd 0   ; 0E60
ier_final_rb:      dd 0   ; 0E64
imr_all_rb:        dd 0   ; 0E68
isr_masked_rb:     dd 0   ; 0E6C
imr_after_timer:   dd 0   ; 0E70
