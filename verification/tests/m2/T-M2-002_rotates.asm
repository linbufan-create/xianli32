; T-M2-002: ROL/ROR/RCL/RCR across 8/16/32-bit registers and memory.
; Rotates touch only CF and (for effective count 1) OF. Count is masked to
; 5 bits first, then reduced modulo operand size for rotates. Count 0 leaves
; all flags unchanged. RCL/RCR consume and produce CF through STC/CLC.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; ---- 32-bit plain rotates ----
    mov eax, 0x80000001
    rol eax, 1                 ; 00000003, CF=1 OF=1
    ror eax, 1                 ; 80000001, CF=1 OF=1
    mov eax, 0x80000000
    rol eax, 1                 ; 00000001, CF=1 OF=1
    mov eax, 0x00000001
    ror eax, 1                 ; 80000000, CF=1 OF=1
    ; ---- 32-bit through carry ----
    clc
    mov eax, 0x80000000
    rcl eax, 1                 ; 00000000, CF=1 OF=1
    stc
    mov eax, 0x00000000
    rcl eax, 1                 ; 00000001, CF=0 OF=0
    stc
    mov eax, 0x00000001
    rcr eax, 1                 ; 80000000, CF=1 OF=1
    clc
    mov eax, 0x00000001
    rcr eax, 1                 ; 00000000, CF=1 OF=0
    ; ---- multi-bit via CL; OF undefined for count > 1 ----
    clc
    mov eax, 0x80000001
    mov cl, 2
    rol eax, cl                ; 00000006, CF=0
    stc
    mov eax, 0x80000001
    rcr eax, cl                ; E0000000, CF=0
    stc
    mov cl, 31
    mov eax, 0x00000001
    rcl eax, cl                ; 33-bit rotate by 31: result 80000000, CF=0
    ; ---- count masking: 32 -> 0 (unchanged flags), 33 -> 1 ----
    stc
    mov cl, 32
    mov eax, 0x12345678
    rol eax, cl                ; unchanged, CF stays 1 from STC
    mov eax, 0x12345678
    ror eax, cl                ; unchanged, CF stays 1
    mov cl, 33
    mov eax, 0x80000001
    ror eax, cl                ; effective 1 -> C0000000, CF=1 OF=1
    ; ---- 16-bit ----
    mov eax, 0x11118001
    mov ebx, 0x22220001
    rol ax, 1                  ; -> 0003, CF=1 OF=1, upper EAX untouched
    ror bx, 1                  ; -> 8000, CF=1 OF=1, upper EBX untouched
    stc
    mov ecx, 0x33330000
    mov edx, 0x44448000
    rcl cx, 1                  ; -> 0001, CF=0 OF=0
    clc
    rcr dx, 1                  ; -> 4000, CF=0 OF=0
    mov ax, 0x8001
    mov cl, 20
    rol ax, cl                 ; effective 4 -> 0018, CF=0, OF undefined
    stc
    mov cl, 17
    mov bx, 0x0001
    rcr bx, cl                 ; effective 1 -> CF=1, result 8000, OF=1
    ; ---- 8-bit ----
    mov eax, 0xAAAAAA81
    mov ebx, 0xBBBBBB01
    rol al, 1                  ; -> 03, CF=1 OF=1
    ror bl, 1                  ; -> 80, CF=1 OF=1
    stc
    mov ecx, 0xCCCCCC00
    mov edx, 0xDDDDDD01
    rcl cl, 1                  ; -> 01, CF=0 OF=0
    clc
    rcr dl, 1                  ; -> 00, CF=1 OF=0
    mov cl, 9
    mov al, 0x01
    rol al, cl                 ; effective 1 -> 02, CF=0 OF=0? MSB(res)=0 xor CF=0 -> OF=0
    ; ---- memory read-modify-write forms ----
    mov word [0x1010], 0x8001
    rol word [0x1010], 1       ; -> 0003, CF=1 OF=1
    mov byte [0x1012], 0x01
    ror byte [0x1012], 1       ; -> 80, CF=1 OF=1
    stc
    mov word [0x1014], 0x0000
    rcl word [0x1014], 1       ; -> 0001, CF=0 OF=0
    mov cl, 3
    mov byte [0x1018], 0x81
    rcr byte [0x1018], cl      ; 9-bit rotate right by 3, CF from old CF=0
    mov dword [0x1020], 0x12345678
    mov cl, 8
    rol dword [0x1020], cl     ; -> 34567812, CF=0 OF undefined
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
