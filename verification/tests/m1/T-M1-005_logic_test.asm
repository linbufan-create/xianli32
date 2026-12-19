; T-M1-005: AND/OR/XOR/TEST logical flags, TEST preserves destination.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0xF0F0F0F0
    mov ebx, 0x0FF00FF0
    and eax, ebx               ; eax=0x00F000F0
    or eax, 0x8000000F         ; eax=0x80F000FF
    xor eax, 0xFFFFFFFF        ; eax=0x7F0FFF00
    mov ecx, 0
    test ecx, ecx              ; ZF=PF=1
    mov edx, 0x80000000
    test edx, edx              ; SF=PF=1
    test ecx, edx              ; 0 & 0x80000000 = 0 -> ZF=PF=1
    mov al, 0x0F
    and al, 0xF0               ; al=0 -> ZF=PF=1
    or al, 0x80                ; al=0x80 -> SF=1
    xor al, 0xFF               ; al=0x7F
    test al, 0x80              ; zero result, AL remains 0x7F
    mov esi, 0xAAAAAAAA
    mov edi, 0x55555555
    or esi, edi                ; esi=0xFFFFFFFF
    and esi, 0xFFFF0000        ; esi=0xFFFF0000
    xor esi, 0x80008000        ; esi=0x7FFF8000
    mov byte [0x1048], 0x80
    test byte [0x1048], 0x80   ; memory, imm8: nonzero negative
    test byte [0x1048], 0x7F   ; memory, imm8: zero
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
