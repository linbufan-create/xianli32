; T-M2-006f: signed 16-bit IDIV overflow: -2147483648 / -1 -> +2147483648.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x00008000
    mov edx, 0x0000FFFF
    mov ebx, 0xCCCCFFFF
    idiv bx                    ; #DE
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
