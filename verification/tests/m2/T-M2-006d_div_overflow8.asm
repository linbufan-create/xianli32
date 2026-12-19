; T-M2-006d: 8-bit unsigned DIV quotient overflow (AX=0x1000, BL=1).
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x12341000
    mov ebx, 0x00000001
    div bl                     ; quotient 0x1000 > 0xFF -> #DE
    nop
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
