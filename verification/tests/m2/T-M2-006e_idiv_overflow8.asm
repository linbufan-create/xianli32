; T-M2-006e: signed 8-bit IDIV overflow: -32768 / -1 = +32768 > +127.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0xAAAA8000
    mov ebx, 0xBBBB00FF
    idiv bl                    ; #DE
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
