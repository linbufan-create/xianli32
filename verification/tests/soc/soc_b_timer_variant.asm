; soc_b_timer_variant.asm -- verification-B independent SoC test T1.
; Timer IRQ0 only, different from the designer self-test in every knob:
;   * master PIC base 0x30 (vector 0x30 instead of 0x20), slave base 0x38
;   * PIT channel 0 mode 2, count 400 (OUT period 400*4 = 1600 clk)
;   * IR0 unmasked only (IMR 0xFE); IR4/UART never initialized
;   * specific EOI 0x60 for IR0 instead of non-specific 0x20
;   * ISR reads the in-service register (OCW3 0x0B) and request register
;     (OCW3 0x0A) on every entry; expects ISR=0x01, IRR=0x00
;   * main stops at 11 interrupts, disables interrupts, checks all counters
;     and the ISR/IMR readback values, halts with EAX=0x42310001.
; Expected values are derived by hand / by the independent Python model.
; ASCII only. Variables pinned at physical 0x0E00.
[BITS 16]
[ORG 0x0000]

%define PIC_M_CMD   0x0020
%define PIC_M_DATA  0x0021
%define PIC_S_CMD   0x00A0
%define PIC_S_DATA  0x00A1
%define PIT_CH0     0x0040
%define PIT_CMD     0x0043
%define PIT_COUNT   400
%define TARGET_IRQS 11
%define SIGNATURE   0x42310001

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
    mov ebp, timer_count
    mov [ebp], eax
    mov ebp, eoi_count
    mov [ebp], eax
    mov ebp, isr_sample
    mov [ebp], eax
    mov ebp, irr_in_isr
    mov [ebp], eax
    mov ebp, bad_count
    mov [ebp], eax
    mov ebp, imr_first
    mov [ebp], eax
    mov ebp, imr_final
    mov [ebp], eax
    mov ebp, final_isr
    mov [ebp], eax
    mov ebp, fail_code
    mov [ebp], eax
    mov ebp, done_flag
    mov [ebp], eax
    mov ebp, loops
    mov [ebp], eax

    ; ---- master 8259A: vector base 0x30, cascade IR2, 8086 mode, IMR 0xFE
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_DATA
    mov al, 0x30
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFE
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_first
    mov [ebp], ebx
    cmp al, 0xFE
    je .m_imr_ok
    fail 1
.m_imr_ok:

    ; ---- slave 8259A: vector base 0x38, cascade identity 2, IMR 0xFF
    mov dx, PIC_S_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_S_DATA
    mov al, 0x38
    out dx, al
    mov al, 0x02
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFF
    out dx, al
    in al, dx
    cmp al, 0xFF
    je .s_imr_ok
    fail 2
.s_imr_ok:

    ; ---- PIT channel 0: mode 2, lobyte/hibyte, binary, count 400 = 0x0190
    mov dx, PIT_CMD
    mov al, 0x34
    out dx, al
    mov dx, PIT_CH0
    mov al, 0x90
    out dx, al
    mov al, 0x01
    out dx, al

    sti

.wait_11:
    inc dword [loops]
    cmp dword [timer_count], TARGET_IRQS
    jc .wait_11
    cli

    cmp dword [timer_count], TARGET_IRQS
    je .c1
    fail 3
.c1:
    cmp dword [eoi_count], TARGET_IRQS
    je .c2
    fail 4
.c2:
    cmp dword [bad_count], 0
    je .c3
    fail 5
.c3:
    cmp dword [isr_sample], 0x01
    je .c4
    fail 6
.c4:
    cmp dword [irr_in_isr], 0x00
    je .c5
    fail 7
.c5:
    ; IMR must still be 0xFE before the final mask
    mov dx, PIC_M_DATA
    in al, dx
    cmp al, 0xFE
    je .c6
    fail 8
.c6:
    ; after all EOIs the in-service register must read back 0
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, final_isr
    mov [ebp], ebx
    cmp al, 0x00
    je .c7
    fail 9
.c7:
    ; final mask all, read back 0xFF
    mov dx, PIC_M_DATA
    mov al, 0xFF
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    mov ebp, imr_final
    mov [ebp], ebx
    cmp al, 0xFF
    je .c8
    fail 10
.c8:
    mov dword [done_flag], 1
    mov eax, SIGNATURE
    jmp success_halt

; ---- timer ISR, vector 0x30 (master IRQ0) ----
timer_isr:
    push eax
    push ebx
    push edx
    inc dword [timer_count]

    ; read ISR via OCW3 0x0B
    mov dx, PIC_M_CMD
    mov al, 0x0B
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    cmp ebx, 0x01
    je .isr_val_ok
    inc dword [bad_count]
.isr_val_ok:
    cmp dword [eoi_count], 0
    jne .no_store_isr
    mov ebp, isr_sample
    mov [ebp], ebx
.no_store_isr:

    ; read IRR via OCW3 0x0A (should be 0: the edge was acknowledged)
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
    in al, dx
    xor ebx, ebx
    mov bl, al
    cmp ebx, 0x00
    je .irr_val_ok
    inc dword [bad_count]
.irr_val_ok:
    cmp dword [eoi_count], 0
    jne .no_store_irr
    mov ebp, irr_in_isr
    mov [ebp], ebx
.no_store_irr:

    ; specific EOI for IR0: OCW2 = 011 00 000 = 0x60
    mov dx, PIC_M_CMD
    mov al, 0x60
    out dx, al
    inc dword [eoi_count]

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
    times 0x30 dq 0
    gate 0x8E, timer_isr        ; vector 0x30: master IRQ0
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
times (0x0E00 - ($ - $$)) db 0x00
timer_count: dd 0     ; 0x0E00
eoi_count:   dd 0     ; 0x0E04
isr_sample:  dd 0     ; 0x0E08
irr_in_isr:  dd 0     ; 0x0E0C
bad_count:   dd 0     ; 0x0E10
imr_first:   dd 0     ; 0x0E14
imr_final:   dd 0     ; 0x0E18
final_isr:   dd 0     ; 0x0E1C
fail_code:   dd 0     ; 0x0E20
done_flag:   dd 0     ; 0x0E24
loops:       dd 0     ; 0x0E28
