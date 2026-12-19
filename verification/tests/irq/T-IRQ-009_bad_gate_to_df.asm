; T-IRQ-009: external vector 0x82 has a non-present IDT gate. Acceptance
; pulses ack, then gate failure attempts #DF(0) through the valid IDT[8].
; Only #DF appears on the exception trace. Its handler captures the frame:
; saved EIP must be the interrupted boundary, CS=8, EFLAGS has pre-IRQ IF,
; error code=0, entry ESP=0x1250, and IF is clear inside the handler.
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
    ; Vector 0x82 remains all zero: present bit is clear (bad gate).
    times 0x08*8 db 0
    dw handler08
    dw 0x0018
    db 0
    db 0x8E
    dw 0
    times (0x100-0x09)*8 db 0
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
    mov esp, 0x1260
    sti
    nop
    mov dword [0x1F00], 0x82
irq_return_point:
    mov dword [0x1204], 0xBAD00999
    hlt
handler08:
    mov edi, 0x1210
    mov eax, [esp+4]
    mov [edi], eax
    mov eax, [esp+8]
    mov [edi+4], eax
    mov eax, [esp+12]
    mov [edi+8], eax
    mov eax, [esp]
    mov [edi+12], eax
    mov eax, esp
    mov [edi+16], eax
    pushfd
    pop eax
    mov [edi+20], eax
    mov dword [0x1200], 0xA0090001
    hlt
times 0xFFF0-($-$$) db 0
bits 16
    jmp near real_entry
times 0x10000-($-$$) db 0
