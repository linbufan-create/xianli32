; T-M2-003: SHLD/SHRD 16/32-bit, imm8 and CL counts, count 0, masked counts
; 16/32/33, count == width, register and memory destinations.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov ebx, 0x9ABCDEF0
    ; ---- 32-bit imm8 ----
    mov eax, 0x12345678
    shld eax, ebx, 4           ; 23456789, CF=1, OF undefined
    mov eax, 0x12345678
    shrd eax, ebx, 4           ; 01234567, CF=1
    mov eax, 0x80000000
    shld eax, ebx, 1           ; 00000001, CF=1 OF=1
    mov eax, 0x80000000
    shrd eax, ebx, 1           ; 40000000, CF=0, OF=1
    mov eax, 0xFFFFFFFF
    shld eax, ebx, 31          ; low31 of dest shift left 31 -> bit31 from dest bit0=1, src bits fill low? result FFFFFFFF, CF=1
    mov eax, 0x80000000
    shrd eax, ebx, 31          ; src low31 shift left1 => 0x79BDE? computed by model
    ; ---- CL counts: zero, width, masks ----
    mov cl, 0
    mov eax, 0x11111111
    shld eax, ebx, cl          ; unchanged, flags untouched
    mov eax, 0x11111111
    shrd eax, ebx, cl          ; unchanged, flags untouched
    mov eax, 0x11111111
    mov ecx, 0x12345620        ; CL=0x20 -> effective 0 (mask 5 bits)
    shld eax, ebx, cl          ; unchanged
    mov eax, 0x11223344
    mov ecx, 0x00000020
    shrd eax, ebx, cl          ; unchanged
    mov ecx, 0x00000021        ; effective 1
    mov eax, 0x80000000
    shld eax, ebx, cl          ; 00000001, CF=1 OF=1
    mov ecx, 0x00000021
    mov eax, 0x80000000
    shrd eax, ebx, cl          ; 40000000, CF=0, OF=1
    mov cl, 32
    mov eax, 0x13579BDF
    shld eax, ebx, cl          ; count == width -> result = src
    mov eax, 0x13579BDF
    shrd eax, ebx, cl          ; count == width -> result = src
    ; ---- 16-bit ----
    mov eax, 0xAAAA1234
    mov ebx, 0xBBBBABCD
    shld ax, bx, 4             ; -> 234A, CF=1, upper EAX preserved
    mov eax, 0xAAAA1234
    shrd ax, bx, 4             ; -> D123, CF=0, SF=1
    mov eax, 0xAAAA1234
    shld ax, bx, 16            ; -> ABCD, CF=0, SF=1, PF=0
    mov eax, 0xAAAA8000
    mov ebx, 0xBBBB0001
    mov cl, 1
    shrd ax, bx, cl            ; -> C000, CF=0, SF=1, PF=1, OF=0
    mov ecx, 0xCCCC0020
    mov eax, 0xAAAA1234
    shld ax, bx, cl            ; effective 0 -> AX unchanged, upper preserved
    mov ecx, 0xCCCC0021
    mov eax, 0xAAAA1234
    shrd ax, bx, cl            ; effective 1: dest LSB=0 -> result 091A? src bit0=1 fills bit15
    ; ---- memory destination (word) ----
    mov word [0x1020], 0x8000
    mov dx, 0x0001
    shrd word [0x1020], dx, 1  ; -> C000, CF=0, SF=1, PF=1, OF=0
    mov dword [0x1024], 0x80000000
    mov ebx, 0x00000001
    shld dword [0x1024], ebx, 1 ; -> 00000001, CF=1 OF=1
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
