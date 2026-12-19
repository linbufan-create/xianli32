; T-M1-002: MOV imm32 to all GPRs, then MOV imm8 to all 8/16-bit byte names.
bits 16
org 0
times 0xF000 db 0
start:
    mov eax, 0x11223344
    mov ecx, 0x55667788
    mov edx, 0x99AABBCC
    mov ebx, 0xDDEEFF00
    mov esp, 0x00008000
    mov ebp, 0xCAFEBABE
    mov esi, 0x0BADF00D
    mov edi, 0x13579BDF
    mov al, 0x11
    mov cl, 0x22
    mov dl, 0x33
    mov bl, 0x44
    mov ah, 0x55
    mov ch, 0x66
    mov dh, 0x77
    mov bh, 0x88
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
