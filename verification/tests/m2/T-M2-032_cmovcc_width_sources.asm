; T-M2-032: CMOVcc operand-size and source-form audit.
; 32-bit true/false register and memory sources; 16-bit true/false register
; and memory sources. A true 16-bit move must rewrite only the low word.
; Every result is stored so final RAM checks do not depend only on traces.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000

    mov dword [0x1200], 0x89ABCDEF
    mov word [0x1204], 0xBEEF
    mov dword [0x1208], 0x0BADF00D

    ; 32-bit register source, true and false.
    mov edx, 0x76543210
    mov ecx, 0x11111111
    xor eax, eax                 ; ZF=1
    cmove ecx, edx               ; taken -> ECX=76543210
    mov [0x1000], ecx
    mov edx, 0x87654321
    mov ecx, 0x22222222
    mov eax, 1
    test eax, eax                ; ZF=0
    cmove ecx, edx               ; not taken -> ECX unchanged
    mov [0x1004], ecx

    ; 32-bit memory source, true and false (load is 32 bits).
    mov ecx, 0x33333333
    xor eax, eax
    cmove ecx, dword [0x1200]    ; taken -> 89ABCDEF
    mov [0x1008], ecx
    mov ecx, 0x44444444
    mov eax, 1
    test eax, eax
    cmove ecx, dword [0x1208]    ; not taken -> 44444444
    mov [0x100C], ecx

    ; 16-bit register source, true and false. High half stays A1B2C3D4/...
    mov edx, 0xDEAD1234
    mov ecx, 0xA1B2C3D4
    xor eax, eax                 ; ZF=1
    cmove cx, dx                 ; taken -> A1B21234
    mov [0x1010], ecx
    mov edx, 0xDEAD5678
    mov ecx, 0xA1B2C3D4
    mov eax, 1
    test eax, eax                ; ZF=0
    cmovg cx, dx                 ; not taken -> A1B2C3D4
    mov [0x1014], ecx
    ; OF=1,SF=0,ZF=0: G is true; destination low word only.
    mov edx, 0x5555ABCD
    mov ecx, 0x12345678
    mov eax, 0x80000000
    mov ebx, 1
    cmp eax, ebx
    cmovg cx, dx                 ; taken -> 1234ABCD
    mov [0x1018], ecx

    ; 16-bit memory source, true and false.
    mov ecx, 0x01020304
    xor eax, eax                 ; ZF=1
    cmove cx, word [0x1204]      ; taken -> 0102BEEF
    mov [0x101C], ecx
    mov ecx, 0xFEDCBA98
    mov eax, 1
    test eax, eax                ; ZF=0
    cmove cx, word [0x1204]      ; not taken -> FEDCBA98
    mov [0x1020], ecx

    ; A taken 16-bit CMOVNE with a memory source and distinct sentinel bytes.
    mov word [0x1206], 0x1357
    mov ecx, 0xAAAA5555
    mov eax, 1
    test eax, eax                ; ZF=0 -> NE true
    cmovne cx, word [0x1206]     ; ECX=AAAA1357
    mov [0x1024], ecx
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
