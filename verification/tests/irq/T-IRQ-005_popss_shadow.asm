; T-IRQ-005: after STI's shadow is consumed by POP SS, the successful POP SS
; arms another shadow. Request remains held and returns to nop_resume after
; the one suppressed instruction following POP SS.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000
    dq 0x00CF9A0F0000FFFF
    dq 0x00CF92000000FFFF
    dq 0x00CF9A0F0000FFFF
%macro GATE 2
    dw %1
    dw 0x0018
    db 0
    db %2
    dw 0
%endmacro
times 0x2100-($-$$) db 0
idt_base:
    times 0x82*8 db 0
    GATE handler82, 0x8E
    GATE handler83, 0x8F
    times (0x100-0x84)*8 db 0
times 0xF000-($-$$) db 0x90
real_entry:
    mov word [0x0800], 0x001F
    mov word [0x0802], 0x2000
    mov word [0x0804], 0x000F
    mov word [0x0808], 0x07FF
    mov word [0x080A], 0x2100
    mov word [0x080C], 0x000F
    lgdt [0x0800]
    lidt [0x0808]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x0008:pm_entry
bits 32
pm_entry:
    mov eax, 0x0010
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x0800
    mov dword [0x1250], seed_return
    mov dword [0x1254], 0x00000008
    mov dword [0x1258], 0x00000202
    mov esp, 0x1250
    iretd
seed_return:
    mov esp, 0x0800
    mov eax, 0x0010
    push eax
    cli
    mov dword [0x1F00], 0x82
    sti
    pop ss
nop_shadowed:
    nop
nop_resume:
    nop
    mov dword [0x1204], 0xB0050002
    hlt
handler82:
    mov dword [0x1200], 0xA0050001
    iretd
handler83:
    mov dword [0x1200], 0xBAD08300
    iretd
times 0xFFF0-($-$$) db 0
bits 16
    jmp near real_entry
times 0x10000-($-$$) db 0
