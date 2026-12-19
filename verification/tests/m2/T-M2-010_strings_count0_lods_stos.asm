; T-M2-010: LODSB/W/D partial-register writes, REP LODSD and REP STOSW
; (16-bit address size, upper ESI/EDI/ECX preserved), F2-prefixed LODSD as
; unconditional repeat, and REP/REPE/REPNE with count 0 as a single
; non-iteration commit (trace rep=0, iter_last=0, EIP=next instruction,
; no register/memory/flag change). CF is set beforehand and must survive.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    mov dword [0x1020], 0x44332211
    mov dword [0x1024], 0x88776655
    mov dword [0x1028], 0xAABBCCDD
    mov dword [0x10A0], 0xEEEEEEEE
    mov dword [0x10A4], 0xEEEEEEEE
    mov dword [0x10B0], 0xEEEEEEEE
    mov dword [0x10B4], 0xEEEEEEEE
    cld
    stc                        ; final flags must still show CF=1
    ; ---- LODSD/LODSW/LODSB, 16-bit address size ----
    mov eax, 0xDEADBEEF
    mov esi, 0xAAAA1020
    lodsd                      ; EAX=44332211, ESI=AAAA1024
    lodsw                      ; AX=6655 -> EAX=44336655, ESI=AAAA1026
    lodsb                      ; AL=77 -> EAX=44336677, ESI=AAAA1027
    ; ---- REP LODSD: CX=2, high ECX preserved ----
    mov esi, 0xBBBB1020
    mov ecx, 0x12340002
    rep lodsd                  ; iter1 EAX=44332211 ESI=BBBB1024 ECX=12340001
                               ; iter2 EAX=88776655 ESI=BBBB1028 ECX=12340000
    ; ---- F2 on LODSD is also unconditional repeat ----
    mov esi, 0xDDDD1028
    mov ecx, 0xABCD0001
    repne lodsd                ; EAX=AABBCCDD, ESI=DDDD102C, ECX=ABCD0000
    ; ---- REP STOSW: CX=3, high ECX/EDI preserved ----
    mov eax, 0xDEAD7788
    mov edi, 0xCCCC10A0
    mov ecx, 0x56780003
    rep stosw                  ; [10A0]=[10A2]=[10A4]=7788, EDI=CCCC10A6
                               ; ECX=56780000; AX source 7788
    ; ---- single STOSB ----
    mov eax, 0x12345699
    mov edi, 0x432110A8
    stosb                      ; [10A8]=99, EDI=432110A9
    ; ---- count zero: no iterations, no state change ----
    mov eax, 0x13572468
    mov ebx, 0x12345678
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB10B0
    mov ecx, 0x99990000        ; CX=0
    rep movsd                  ; single commit, trace rep=0 iter_last=0, eip=next
                               ; [10B0] stays EEEEEEEE, ESI/EDI/ECX unchanged
    mov edi, 0xCCCC10B4
    mov ecx, 0x88880000        ; CX=0 (16-bit address size)
    rep stosd                  ; single commit; [10B4] stays EEEEEEEE, EAX/EDI/ECX unchanged
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB10B0
    mov ecx, 0x77770000        ; CX=0
    repe cmpsb                 ; single commit; flags stay 0x003, ESI/EDI/ECX unchanged
    mov edi, 0xBBBB10B0
    mov ecx, 0x66660000        ; CX=0
    repne scasb                ; single commit; flags stay 0x003, EDI/ECX unchanged
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
