; T-M2-005: unsigned DIV and signed IDIV, 8/16/32-bit, positive/negative
; quotients and remainders, large 32-bit quotients, upper-half preservation,
; memory divisors. All cases are representable; #DE lives in T-M2-006*.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- DIV 8-bit ----
    mov eax, 0xCAFE0205
    mov bl, 0x10
    div bl                     ; 0x0205/0x10: AL=20 AH=05 -> EAX=CAFE0520
    mov eax, 0x1111FE01
    mov bl, 0xFF
    div bl                     ; max quotient 255: AX=00FF
    ; ---- DIV 16-bit ----
    mov eax, 0xAAAA86A0
    mov edx, 0xBBBB0001
    mov bx, 0x2710
    div bx                     ; 100000/10000: AX=000A DX=0000
    mov eax, 0xCCCCFFFF
    mov edx, 0xDDDD0000
    mov bx, 0x0100
    div bx                     ; 65535/256: AX=00FF DX=00FF
    ; ---- DIV 32-bit ----
    xor eax, eax
    mov edx, 1
    mov ebx, 2
    div ebx                    ; 2^32/2: EAX=80000000 EDX=0
    mov eax, 3
    mov edx, 2
    mov ebx, 0x00010000
    div ebx                    ; 0x200000003: EAX=00020000 EDX=3
    ; ---- IDIV 8-bit ----
    mov eax, 0x1234FF9C
    mov bl, 7
    idiv bl                    ; -100/7: AL=F2 AH=FE -> EAX=1234FEF2
    mov eax, 0xABCD0064
    mov bl, 0xF9
    idiv bl                    ; 100/-7: AL=F2 AH=02 -> EAX=ABCD02F2
    mov eax, 0x5555FF9C
    mov bl, 0xF9
    idiv bl                    ; -100/-7: AL=0E AH=FE -> EAX=5555FE0E
    ; ---- IDIV 16-bit ----
    mov eax, 0x1111FF9C
    mov edx, 0x2222FFFF
    mov bx, 7
    idiv bx                    ; -100/7: AX=FFF2 DX=FFFE
    mov eax, 0x33330064
    mov edx, 0x22220000
    mov bx, 0xFFF9
    idiv bx                    ; 100/-7: AX=FFF2 DX=0002
    ; ---- IDIV 32-bit ----
    mov eax, 0xFFFFFF9C
    mov edx, 0xFFFFFFFF
    mov ebx, 7
    idiv ebx                   ; -100/7: EAX=FFFFFFF2 EDX=FFFFFFFE
    mov eax, 100
    xor edx, edx
    mov ebx, -7
    idiv ebx                   ; 100/-7: EAX=FFFFFFF2 EDX=2
    mov eax, 0x80000000
    mov edx, 0xFFFFFFFF
    mov ebx, 1
    idiv ebx                   ; INT_MIN/1 valid: EAX=80000000 EDX=0
    ; ---- memory operands ----
    mov dword [0x1000], 7
    mov eax, 100
    xor edx, edx
    div dword [0x1000]         ; EAX=14 EDX=2
    mov word [0x1002], 0xFFF9
    mov eax, 0x9999FF9C
    mov edx, 0x8888FFFF
    idiv word [0x1002]         ; -100/-7: AX=000E DX=FFFE, uppers preserved
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
