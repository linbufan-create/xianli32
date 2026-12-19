; T-M1-003: MOV reg/mem forms 88/89/8A/8B/C6/C7, little-endian and byte enables.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov eax, 0x11223344
    mov ebx, 0x11223344
    mov [0x1000], ebx          ; 89 /r: 44 33 22 11 (non-accumulator avoids A3 moffs form)
    mov dword [0x1004], 0xA1B2C3D4   ; C7 /0
    mov ecx, [0x1000]          ; 8B /r -> 11223344
    mov edx, [0x1004]          ; -> A1B2C3D4
    mov al, 0x5A
    mov ah, 0xA5
    mov bl, al                 ; 88: AL -> BL
    mov bh, ah                 ; 88: AH -> BH
    mov [0x1008], bl           ; byte store, low byte enable at offset 8
    mov [0x1009], bh           ; byte store, byte lane 1
    mov ecx, 0
    mov cl, [0x1008]           ; 8A byte load -> CL
    mov ch, [0x1009]           ; 8A byte load -> CH
    mov byte [0x100A], 0x7E    ; C6 /0
    mov dword [0x100C], 0xDEADBEEF
    mov ebx, 0x55667788
    mov [0x1010], ebx          ; 89 /r memory destination
    mov ebp, 0
    mov ebp, [0x1010]          ; 8B /r memory source
    mov [0x1014], dl           ; low byte of EDX (D4) at byte lane 0
    mov [0x1015], dh           ; high byte of EDX (C3) at byte lane 1
    mov esi, eax               ; 89 register destination
    mov edi, esi               ; 89 register destination
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
