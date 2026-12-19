; T-M2-037: 0F 1F with ModRM.reg != 0 is #UD (opcode is NOP only for /0).
; ModRM C8 = mod3, reg=001, rm=000. It must not commit as a NOP, and the
; preceding architectural state must remain intact at the #UD boundary.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x13579BDF
    mov ebx, 0x2468ACE0
    mov ecx, 0x11223344
    mov edx, 0x55667788
    mov ebp, 0xC0DEC0DE
    mov esi, 0x12345678
    mov edi, 0x9ABCDEF0
    stc
    db 0x0F, 0x1F, 0xC8          ; reg field 001: invalid, #UD saved here
    mov eax, 0x600D0001          ; must never execute or appear in trace
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
