; T-M2-006h: unsigned 32-bit DIV quotient overflow: 2^32 / 1 -> 2^32.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x00000000
    mov edx, 0x00000001
    mov ebx, 0x00000001
    div ebx                    ; #DE
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
