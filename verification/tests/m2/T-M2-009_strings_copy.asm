; T-M2-009: MOVSB/MOVSW/MOVSD forward and backward (CLD/STD), 16-bit
; address-size wraparound-free SI/DI updates with upper halves preserved,
; a32 STOSD (EDI/ECX), REPNE-prefixed MOVSD as unconditional repeat, and
; proof that MOVS/STOS leave EFLAGS (CF set beforehand) untouched.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; source dwords [0x1020..0x102B] = 11 22 33 44 55 66 77 88 AA BB CC 00
    mov dword [0x1020], 0x44332211
    mov dword [0x1024], 0x88776655
    mov dword [0x1028], 0x00CCBBAA
    ; poison destinations
    mov dword [0x1040], 0xEEEEEEEE
    mov dword [0x1044], 0xEEEEEEEE
    mov dword [0x1048], 0xEEEEEEEE
    mov dword [0x1050], 0xEEEEEEEE
    mov dword [0x1054], 0xEEEEEEEE
    mov dword [0x1070], 0xEEEEEEEE
    mov dword [0x1074], 0xEEEEEEEE
    mov dword [0x1078], 0xEEEEEEEE
    mov dword [0x107C], 0xEEEEEEEE
    mov dword [0x1080], 0xEEEEEEEE
    mov dword [0x1090], 0xEEEEEEEE
    mov dword [0x1094], 0xEEEEEEEE
    ; ---- forward MOVSD x2 + MOVSB, 16-bit address size ----
    cld
    stc                        ; must survive all string moves below
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1040
    movsd                      ; [1040]=44332211, ESI=AAAA1024 EDI=BBBB1044
    movsd                      ; [1044]=88776655, ESI=AAAA1028 EDI=BBBB1048
    movsb                      ; [1048]=AA,       ESI=AAAA1029 EDI=BBBB1049
    ; ---- STD: backward MOVSW x2, 16-bit address size ----
    std
    mov esi, 0xCCCC102A        ; points at word 00CC
    mov edi, 0xDDDD1058        ; first (highest) destination word
    movsw                      ; [1058]=00CC, ESI=CCCC1028 EDI=DDDD1056
    movsw                      ; [1056]=BBAA, ESI=CCCC1026 EDI=DDDD1054
    cld
    ; ---- a32 REP STOSD: uses full EDI and ECX ----
    mov edi, 0x00001070        ; full EDI is used in a32 mode (must stay in RAM)
    mov ecx, 5
    mov eax, 0x11223344
    a32 rep stosd              ; [1070..1083]=11223344 x5, EDI=00001084, ECX=0
    ; ---- F2 (REPNE encoding) on MOVSD is still unconditional repeat ----
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1090
    mov ecx, 0xCCCC0002        ; address size 16 -> count = CX = 2
    repne movsd                ; copy two dwords: [1090]=44332211 [1094]=88776655
                               ; ESI=AAAA1028 EDI=BBBB1098 ECX=CCCC0000
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
