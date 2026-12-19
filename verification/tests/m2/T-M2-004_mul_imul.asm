; T-M2-004: MUL and IMUL forms across 8/16/32-bit: one-operand MUL/IMUL,
; two-operand 0F AF, three-operand 69/6B, signed overflow boundary, memory
; operands, upper-half preservation on 8/16-bit destinations.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- MUL 8-bit ----
    mov eax, 0xDEAD000A
    mov bl, 0x07
    mul bl                     ; AX=0046, upper EAX DEAD preserved, CF=OF=0
    mov eax, 0xBEEF0080
    mov bl, 0x02
    mul bl                     ; AX=0100, CF=OF=1
    ; ---- MUL 16-bit ----
    mov eax, 0x1234FFFF
    mov edx, 0x56780000
    mov bx, 0xFFFF
    mul bx                     ; DX:AX=FFFE:0001, CF=OF=1, uppers preserved
    mov eax, 0xAAAA0010
    mov edx, 0xBBBB0000
    mov bx, 0x0100
    mul bx                     ; 0x1000 -> DX=0 AX=1000, CF=OF=0
    ; ---- MUL 32-bit ----
    mov eax, 0xFFFFFFFF
    mov ebx, 2
    mul ebx                    ; EDX:EAX=1:FFFFFFFE, CF=OF=1
    mov eax, 0x00010000
    mov ebx, 0x0000FFFF
    mul ebx                    ; EDX:EAX=0:FFFF0000, CF=OF=0
    mov word [0x1000], 0x0003
    mov eax, 0x11117000
    mov edx, 0x22220000
    mul word [0x1000]          ; 0x15000 -> DX=1, AX=5000, CF=OF=1
    ; ---- IMUL one-operand 8-bit ----
    mov eax, 0x123400FF
    mov bl, 0x7F
    imul bl                    ; (-1)*127 = -127 = FF81, CF=OF=0
    mov eax, 0xCAFE0080
    mov bl, 0x02
    imul bl                    ; (-128)*2 = -256 = FF00, CF=OF=1
    ; ---- IMUL one-operand 16-bit ----
    mov eax, 0x00008000
    mov edx, 0x77770000
    mov bx, 0xFFFF
    imul bx                    ; (-32768)*(-1)=+32768 = 0000:8000, CF=OF=1
    mov eax, 0x0000FFFE
    mov edx, 0x77770000
    mov bx, 0x0003
    imul bx                    ; (-2)*3=-6 -> DX=FFFF, AX=FFFA, CF=OF=0
    ; ---- IMUL one-operand 32-bit ----
    mov eax, 0xFFFFFFF9
    mov ebx, 6
    imul ebx                   ; -42 -> EDX=FFFFFFFF EAX=FFFFFFD6, CF=OF=0
    ; ---- IMUL two-operand 32-bit ----
    mov eax, 7
    mov ecx, -3
    imul eax, ecx              ; -21 = FFFFFFEB, CF=OF=0
    mov eax, 0x00010000
    mov ebx, 0x00010000
    imul eax, ebx              ; low=0, overflow CF=OF=1
    xor eax, eax
    mov eax, 0x7FFFFFFF
    imul eax, eax              ; 0x7FFFFFFF^2 low=1, CF=OF=1
    ; ---- IMUL two-operand 16-bit ----
    mov eax, 0xDEADFFF9
    mov ecx, 0x12340006
    imul ax, cx                ; AX=FFD6, upper EAX preserved, CF=OF=0
    ; ---- IMUL three-operand ----
    mov eax, 0x7FFFFFFF
    imul ecx, eax, -2          ; ECX=2, CF=OF=1
    mov eax, 0x11110010
    imul dx, ax, 100           ; DX=0640, CF=OF=0
    mov ebx, 1000
    imul esi, ebx, 0x00100000  ; ESI=3E800000, CF=OF=0
    mov ebx, 0xAAAAFFFF
    imul di, bx, 0x8000        ; (-1)*(-32768)=+32768 -> DI=8000, CF=OF=1
    mov dword [0x1004], 0xFFFFFFFE
    mov eax, 3
    imul eax, dword [0x1004]   ; -6 = FFFFFFFA, CF=OF=0
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
