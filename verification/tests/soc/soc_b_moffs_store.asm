; Minimal independent repro: legacy x86 MOV moffs32,EAX (opcode A3), generated
; by NASM for `mov [0x0E00], eax`. Intel SDM Vol.2: A3 stores EAX at the
; effective address in flat protected mode (DS base 0). Expected behaviour:
;   RAM[0x0E00] = 0x11223344, RAM[0x0E04] = 0x55667788,
;   RAM[0x0E08] = 0x99AABBCC, HLT reached, zero exceptions.
; Verification B observation test; not part of the peripheral pass/fail set.
[BITS 16]
[ORG 0x0000]
start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    lgdt [gdtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry
[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x0003F000
    mov dword [0x0E04], 0x55667788
    mov eax, 0x11223344
    mov [0x0E00], eax
    mov dword [0x0E08], 0x99AABBCC
    hlt
    jmp near $-1
align 8
gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt
