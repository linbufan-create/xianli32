; T-M2-006b: 32-bit DIV with zero divisor and a huge dividend -> #DE.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0xFFFFFFFF
    mov edx, 0xFFFFFFFF
    mov ebx, 0
    div ebx                    ; #DE; EAX/EDX/EBX keep their pre-instruction values
    inc eax                    ; must not commit
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
