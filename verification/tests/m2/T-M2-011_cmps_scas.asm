; T-M2-011: REPE/REPNE CMPS/SCAS early termination and exhaustion,
; CMPSD with 66 operand size, SCASB with DF=1 (STD), non-REP CMPSB/SCASB,
; flags after each last comparison and ESI/EDI/ECX updates. 16-bit address
; size: SI/DI/CX used and high halves preserved; final DF cleared back to 0.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
    ; source dwords/words
    mov dword [0x1020], 0x44332211   ; bytes 11 22 33 44
    mov dword [0x1024], 0x88776655   ; bytes 55 66 77 88
    mov dword [0x1028], 0x00CCBBAA   ; bytes AA BB CC 00
    ; CMPSB destination [1040..]: 11 22 33 44 55 77 DD DD
    mov dword [0x1040], 0x44332211
    mov dword [0x1044], 0xDDDD7755
    ; all-unequal REPNE CMPSW destination words 1111 2222 3333
    mov word [0x1060], 0x1111
    mov word [0x1062], 0x2222
    mov word [0x1064], 0x3333
    ; equal bytes AA BB CC for REPE CMPSB exhaustion
    mov dword [0x1068], 0x00CCBBAA
    ; bytes for backward SCASB: [1070]=CC [1071]=BB [1072]=99 [1073]=22
    mov dword [0x1070], 0x2299BBCC
    cld
    ; ---- 1) REPE CMPSB stops on 6th comparison (66 vs 77), CX=2 left ----
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1040
    mov ecx, 0x12340008
    repe cmpsb
    ; expected: ESI=AAAA1026 EDI=BBBB1046 ECX=12340002, flags from 66h-77h=EFh
    ; ---- 2) REPNE SCASB finds 77h on 6th comparison, CX=1 left ----
    mov al, 0x77
    mov edi, 0xBBBB1040
    mov ecx, 0x12340007
    repne scasb
    ; expected: EDI=BBBB1046 ECX=12340001, flags from 77h-77h=00h (ZF=PF=1)
    ; ---- 3) REPE SCASB stops on 1st mismatch (77h vs 11h), CX=2 left ----
    mov al, 0x77
    mov edi, 0xCCCC1040
    mov ecx, 0x56780003
    repe scasb
    ; expected: EDI=CCCC1041 ECX=56780002, flags from 77h-11h=66h
    ; ---- 4) REPNE CMPSW exhausts count=3 with all unequal ----
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1060
    mov ecx, 0x00010003
    repne cmpsw
    ; expected: ESI=AAAA1026 EDI=BBBB1066 ECX=00010000
    ;           flags from last 6655h-3333h=3322h (ZF=0 PF=1)
    ; ---- 5) REPE CMPSB exhausts count=3 with all equal AA BB CC ----
    mov esi, 0xAAAA1028
    mov edi, 0xBBBB1068
    mov ecx, 0x22220003
    repe cmpsb
    ; expected: ESI=AAAA102B EDI=BBBB106B ECX=22220000, ZF=PF=1 from AA-AA? last CC-CC=0
    ; ---- 6) STD + REPNE SCASB backward: first [1073]=22h != 99h, second [1072]=99h found ----
    std
    mov al, 0x99
    mov edi, 0xDDDD1073
    mov ecx, 0x33330003
    repne scasb
    ; expected: EDI=DDDD1071 ECX=33330001, ZF=1, flags 0x46 on equality
    cld
    ; ---- 7) REPE CMPSD (66 operand size, default address size) compares one equal dword ----
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1020
    mov ecx, 0xABCD0001
    repe cmpsd
    ; expected: ESI=AAAA1024 EDI=BBBB1024 ECX=ABCD0000, ZF=PF=1 from 44332211-44332211=0
    ; ---- 8) non-REP CMPSB and SCASB ----
    mov esi, 0xAAAA1020
    mov edi, 0xBBBB1040
    cmpsb                      ; src[1020]=11h, dest[1040]=11h -> equal: ZF=PF=1
                               ; ESI=AAAA1021 EDI=BBBB1041, flags trace rep=0
    mov al, 0x77
    mov edi, 0xBBBB1041
    scasb                      ; AL=77h - [1041]=22h = 55h: ZF=0 PF=1 CF=0
                               ; EDI=BBBB1042
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
