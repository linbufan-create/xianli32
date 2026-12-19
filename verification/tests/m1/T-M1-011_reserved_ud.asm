; T-M1-011: unsupported/reserved encoding raises #UD (vector 6), no register commit.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x11111111
    xor ebx, ebx
    db 0xFE, 0xF8              ; FE /7 is undefined in every x86 mode -> #UD in M1
    mov ecx, 0x22222222        ; must never execute
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
