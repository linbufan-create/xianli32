; T-IRQ-008: POPFD changing IF from 0 to 1 also creates a one-instruction
; interrupt shadow. The IRQ is already pending when POPFD commits, but the
; following store must commit before the IRQ is accepted. The handler reads
; [0x1204] and records the value it saw, so the expected result is 1.
bits 16
org 0
times 0x2000-($-$$) db 0
gdt_base:
    dq 0x0000000000000000
    dq 0x00CF9A0F0000FFFF
    dq 0x00CF92000000FFFF
    dq 0x00CF9A0F0000FFFF
times 0x2100-($-$$) db 0
idt_base:
    times 0x82*8 db 0
    dw handler82
    dw 0x0018
    db 0
    db 0x8E
    dw 0
    times (0x100-0x83)*8 db 0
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
    ; Seed EFLAGS for POPFD with IF=1, plus reserved bit 1.
    mov dword [0x1280], 0x00000202
    mov esp, 0x1280
    ; Pending is armed while IF is still 0. Reset clears IF.
    mov dword [0x1F00], 0x82
    popfd
shadowed_store:
    mov dword [0x1204], 0x00000001
after_shadow:
    mov dword [0x1214], 0xB0080002
    hlt
handler82:
    mov edi, 0x1204
    mov eax, [edi]
    mov edi, 0x1210
    mov [edi], eax
    mov dword [0x1208], 0xA0080001
    iretd
times 0xFFF0-($-$$) db 0
bits 16
    jmp near real_entry
times 0x10000-($-$$) db 0
