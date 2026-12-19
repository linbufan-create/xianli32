; T-M2-007: LEA (16/32-bit addressing, negative displacement, wrap),
; MOVZX/MOVSX 8/16->16/32, CBW/CWDE/CWD/CDQ, BSWAP r32. None of these
; instructions may modify flags; the final EFLAGS is checked exactly.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; establish a recognizable flag pattern first
    mov eax, 0x80000000
    cmp eax, 1                 ; CF=1 SF=1 PF=1 OF=0 AF=1? (undefined AF for CMP? ignore via compare)
    ; ---- LEA: 32-bit addressing via 67 prefix ----
    mov ebx, 0x12345678
    mov ecx, 0x00000010
    lea eax, [ebx+ecx*4+0x100] ; 0x12345678 + 0x40 + 0x100 = 0x123457B8
    lea esi, [ebx+ebx*8-0x100] ; 0x12345678*9 - 0x100 = A3D? model computed
    lea edi, [ebx+0x0]         ; plain base -> EBX value
    mov edx, 0x0000FFF0
    lea ebp, [edx*4+0x20]      ; with no base, disp32 plus scaled index
    ; ---- LEA: 16-bit addressing, wrap and high-half preservation ----
    mov ebx, 0xABCD1234
    mov esi, 0x11110010
    lea eax, [bx+si+0x10]      ; 0x1234+0x10+0x10=0x1254, zero-extended to EAX
    lea dx, [bx+si-0x40]       ; 0x1204, upper EDX untouched
    mov eax, 0xAAAAFFF0
    mov edi, 0x77770040
    lea ax, [bx+di]            ; 0xFFF0+0x0040 wraps to 0x0030; upper EAX preserved
    lea bp, [bx+0x7FFF]        ; 0x1234+0x7FFF=0x9233
    lea si, [bx-0x7FFF]        ; 0x9235
    ; ---- memory source bytes for MOVZX/MOVSX ----
    mov byte [0x1000], 0xFF
    mov word [0x1002], 0x8001
    ; ---- MOVZX ----
    mov eax, 0xFFFFFFFF
    mov ebx, 0xDEAD8180
    movzx eax, bl              ; EAX=00000080
    movzx edx, bx              ; EDX=00008180
    movzx ecx, byte [0x1000]   ; [0x1000]=0xFF -> ECX=0x000000FF
    movzx esi, word [0x1002]   ; [0x1002]=0x8001 -> ESI=0x00008001
    mov eax, 0xFFFFFFFF
    movzx ax, bl               ; 16-bit dest: AX=0080, upper EAX stays FFFF
    movzx dx, byte [0x1000]    ; DX=00FF, upper EDX (0 from prior movzx edx) stays 0
    ; ---- MOVSX ----
    mov eax, 0x12345678
    movsx eax, bl              ; BL=0x80 -> FFFFFF80
    movsx edx, bx              ; BX=0x8180 -> FFFF8180
    movsx ecx, byte [0x1000]   ; FF -> FFFFFFFF
    movsx esi, word [0x1002]   ; 8001 -> FFFF8001
    mov eax, 0xAAAA0000
    movsx ax, bl               ; 16-bit: AX=FF80, upper EAX preserved -> AAAAFF80
    mov ebx, 0xBBBB0000
    movsx dx, byte [0x1000]    ; DX=FFFF, upper EDX stays FFFF from previous movsx edx
    mov ebx, 0xBBBB0007
    movsx ax, bl               ; positive: AX=0007, upper EAX preserved
    ; ---- CBW / CWDE / CWD / CDQ ----
    mov eax, 0xDEAD1280
    cbw                        ; AX=FF80 -> EAX=DEADFF80
    mov ax, 0x8000
    cwde                       ; EAX=FFFF8000
    mov eax, 0x00007FFF
    cwde                       ; EAX=00007FFF
    mov eax, 0x12348000
    mov edx, 0xABCD0000
    cwd                        ; DX=FFFF, EAX unchanged, upper EDX preserved -> ABCDFFFF
    mov eax, 0x12347FFF
    mov edx, 0xABCD5555
    cwd                        ; DX=0000 -> EDX=ABCD0000
    mov eax, 0x80000000
    mov edx, 0x12345678
    cdq                        ; EDX=FFFFFFFF
    mov eax, 0x7FFFFFFF
    mov edx, 0xDEADBEEF
    cdq                        ; EDX=00000000
    ; ---- BSWAP (32-bit only, 66 prefix selects it in 16-bit code) ----
    mov eax, 0x12345678
    bswap eax                  ; 78563412
    mov ebx, 0x00000001
    bswap ebx                  ; 01000000
    mov ecx, 0xDEADBEEF
    bswap ecx                  ; EFBEADDE
    mov edx, 0x80FF7F00
    bswap edx                  ; 007FFF80
    ; prove no flag changed since the initial CMP by performing a known flag-setter
    ; and recording its exact mask too
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
