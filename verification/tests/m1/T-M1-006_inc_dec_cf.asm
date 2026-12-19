; T-M1-006: INC/DEC 8/32-bit, CF preserved from both CF=0 and CF=1 entries.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0xFFFFFFFF
    mov ebx, 0x00000001
    add eax, ebx               ; eax=0, CF=1
    mov ecx, 0x7FFFFFFF
    inc ecx                    ; ecx=0x80000000, CF stays 1
    dec ecx                    ; ecx=0x7FFFFFFF, CF stays 1
    mov edx, 0xFFFFFFFF
    inc edx                    ; edx=0, CF stays 1
    dec edx                    ; edx=0xFFFFFFFF, CF stays 1
    ; Clear CF with a zero-producing ADD, then exercise CF=0 entries.
    mov eax, 0
    add eax, eax               ; CF=0
    mov esi, 0xFFFFFFFF
    inc esi                    ; esi=0, CF stays 0
    dec esi                    ; esi=0xFFFFFFFF, CF stays 0
    mov edi, 0x7FFFFFFF
    inc edi                    ; edi=0x80000000, CF stays 0
    dec edi                    ; edi=0x7FFFFFFF, CF stays 0
    ; 8-bit register forms (FE /0, FE /1).
    mov ebx, 0
    add ebx, ebx               ; CF=0
    mov al, 0x7F
    inc al                     ; al=0x80, CF=0
    mov cl, 0x80
    dec cl                     ; cl=0x7F, CF=0
    ; Establish CF=1 again, then 8-bit INC/DEC must preserve it.
    mov eax, 0xFFFFFFFF
    add eax, 1                 ; EAX=0, CF=1
    mov dl, 0xFF
    inc dl                     ; dl=0, CF=1
    dec dl                     ; dl=0xFF, CF=1
    ; Memory operand forms of FE/FF groups.
    mov dword [0x1030], 0xFFFFFFFF
    inc dword [0x1030]         ; -> 0, CF stays 1
    dec dword [0x1030]         ; -> 0xFFFFFFFF
    mov byte [0x1034], 0xFF
    inc byte [0x1034]          ; -> 0, CF stays 1
    dec byte [0x1034]          ; -> 0xFF
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
