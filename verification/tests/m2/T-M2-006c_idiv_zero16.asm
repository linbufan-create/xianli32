; T-M2-006c: 16-bit signed IDIV by zero -> #DE.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x00000064
    mov edx, 0x0000FFFF
    mov ebx, 0xCAFE0000
    idiv bx                    ; #DE
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
