; T-M1-012: NEG/NOT 8/32-bit register and memory forms, flag preservation rules.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0
    neg eax                    ; eax=0 CF=OF=0, ZF=PF=1
    mov eax, 1
    neg eax                    ; eax=FFFFFFFF CF=PF=AF=SF=1
    mov eax, 0x80000000
    neg eax                    ; eax=80000000 CF=OF=SF=PF=1, AF=0
    not eax                    ; eax=7FFFFFFF, flags unchanged
    mov ebx, 0xFFFFFFFF
    not ebx                    ; ebx=0, flags unchanged
    mov al, 0x80               ; eax=7FFFFF80
    neg al                     ; al=80, CF=OF=SF=1, PF=AF=ZF=0
    not al                     ; al=7F, flags unchanged
    mov bl, 0x01
    neg bl                     ; bl=FF, CF=PF=AF=SF=1
    mov dword [0x1040], 1
    neg dword [0x1040]         ; memory -> FFFFFFFF, same flags as neg(1)
    mov byte [0x1044], 0x0F
    not byte [0x1044]          ; memory -> F0, flags unchanged
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
