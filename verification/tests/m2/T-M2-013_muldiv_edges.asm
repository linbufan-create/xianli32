; T-M2-013: boundary values for MUL/IMUL and valid extremes for DIV/IDIV.
; Complements T-M2-004/005 with min*min signed corners, max*max unsigned,
; multiply by zero clearing CF/OF, max representable quotients, and signed
; minimum dividend divided by 2. Every case is architecturally valid (#DE
; cases live in T-M2-006* and the no-partial-write check is T-M2-015).
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- MUL 8: zero and unsigned maximum ----
    mov eax, 0xDEAD0000
    mov bl, 0xFF
    mul bl                     ; 0*255=0 -> AX=0000, EAX=DEAD0000, CF=OF=0
    mov eax, 0xBEEF00FF
    mov bl, 0xFF
    mul bl                     ; 0xFE01 -> EAX=BEEFFE01, CF=OF=1

    ; ---- IMUL 8: min*min overflows; min*1 fits; 0*min clears CF/OF ----
    mov eax, 0x12340080
    mov bl, 0x80
    imul bl                    ; (-128)*(-128)=+16384=4000h -> AX=4000, CF=OF=1
    mov eax, 0x55550080
    mov bl, 0x01
    imul bl                    ; (-128)*1=-128=FF80h -> AX=FF80, CF=OF=0
    mov eax, 0x77770000
    mov bl, 0x80
    imul bl                    ; 0 -> AX=0000, CF=OF=0

    ; ---- MUL 16: max*max and zero clearing overflow flags ----
    mov eax, 0xDEADFFFF
    mov edx, 0xBEEF0000
    mov bx, 0xFFFF
    mul bx                     ; FFFF*FFFF = FFFE0001h -> DX:AX=FFFE:0001
                               ; EDX=BEEFFFFE, EAX=DEAD0001, upper halves kept
    mov eax, 0xCAFE0000
    mov edx, 0xFEED0000
    mov bx, 0x1234
    mul bx                     ; DX=0 AX=0, EDX=FEED0000 EAX=CAFE0000, CF=OF=0

    ; ---- IMUL 16: min*min overflows; min*1 fits ----
    mov eax, 0x11118000
    mov edx, 0x22220000
    mov bx, 0x8000
    imul bx                    ; (-32768)^2=+40000000h -> DX:AX=4000:0000
                               ; EDX=22224000, EAX=11110000, CF=OF=1
    mov eax, 0x33338000
    mov edx, 0x44440000
    mov bx, 0x0001
    imul bx                    ; -32768 -> DX=FFFF AX=8000, uppers kept, CF=OF=0

    ; ---- MUL 32: max*max, max*0, zero*max ----
    mov eax, 0xFFFFFFFF
    mov ebx, 0xFFFFFFFF
    mul ebx                    ; low=00000001, high=FFFFFFFE, CF=OF=1
    mov eax, 0xFFFFFFFF
    xor ebx, ebx
    mul ebx                    ; 0 -> EAX=EDX=0, CF=OF=0 (clears prior flags)
    xor eax, eax
    mov ebx, 0xFFFFFFFF
    mul ebx                    ; 0 -> EAX=EDX=0, CF=OF=0

    ; ---- IMUL 32 one-operand: min*min overflow, min*1 fits, max*(-1) fits ----
    mov eax, 0x80000000
    mov ebx, 0x80000000
    imul ebx                   ; (+2^62) -> high=40000000 low=00000000, CF=OF=1
    mov eax, 0x80000000
    mov ebx, 1
    imul ebx                   ; -2^31 -> EDX=FFFFFFFF EAX=80000000, CF=OF=0
    mov eax, 0x7FFFFFFF
    mov ebx, 0xFFFFFFFF
    imul ebx                   ; -2147483647 -> EDX=FFFFFFFF EAX=80000001, CF=OF=0

    ; ---- DIV 8/16/32 exact maxima and remainders ----
    mov eax, 0xCAFEFE01
    mov bl, 0xFF
    div bl                     ; FE01/FF: q=FF r=00 -> AX=00FF, EAX=CAFE00FF
    mov eax, 0xDEAD0001
    mov edx, 0xBEEFFFFE
    mov bx, 0xFFFF
    div bx                     ; FFFE0001/FFFF: q=FFFF r=0000 -> DX=0000 AX=FFFF
    mov eax, 0xFFFFFFFF
    mov edx, 0xFFFFFFFE
    mov ebx, 0xFFFFFFFF
    div ebx                    ; (2^64-2^33+1)/(2^32-1): q=FFFFFFFF r=0
    mov eax, 7
    xor edx, edx
    mov ebx, 0xFFFFFFFF
    div ebx                    ; small dividend < divisor: q=0 r=7 -> EDX=7 EAX=0

    ; ---- IDIV signed minimum dividend / 2, sign of remainder, exact negative ----
    mov eax, 0x1234FF80
    mov bl, 2
    idiv bl                    ; -128/2: q=-64=C0h r=0 -> AX=00C0, EAX=123400C0
    mov eax, 0x11118000
    mov edx, 0x2222FFFF
    mov bx, 2
    idiv bx                    ; -32768/2: q=-16384=C000h r=0 -> DX=0000 AX=C000
    mov eax, 0x80000000
    mov edx, 0xFFFFFFFF
    mov ebx, 2
    idiv ebx                   ; -2^31/2: q=C0000000 r=0 -> EDX=00000000
    mov eax, 0xFFFFFFF9
    mov edx, 0xFFFFFFFF
    mov ebx, 2
    idiv ebx                   ; -7/2: q=-3=FFFFFFFD, r=-1=FFFFFFFF
    mov eax, 7
    xor edx, edx
    mov ebx, 0xFFFFFFFE
    idiv ebx                   ; 7/(-2): q=-3=FFFFFFFD, r=+1=00000001
    mov eax, 0xFFFFFFF9
    mov edx, 0xFFFFFFFF
    mov ebx, 0xFFFFFFFE
    idiv ebx                   ; (-7)/(-2): q=+3=00000003, r=-1=FFFFFFFF
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
