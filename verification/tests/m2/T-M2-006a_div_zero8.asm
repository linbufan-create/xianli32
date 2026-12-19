; T-M2-006a: 8-bit unsigned DIV by zero -> #DE, no architectural state change
; to the register file except preceding instructions.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0xDEAD1200
    mov ebx, 0x00000000
    div bl                     ; #DE: divide error (vector 0), saved EIP = this instruction
    nop                        ; must not commit after the exception
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
