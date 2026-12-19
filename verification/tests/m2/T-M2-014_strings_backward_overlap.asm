; T-M2-014: direction/count edge cases for repeated string operations.
; Covers DF=1 REP MOVSB on overlapping regions (backward copy is required
; for memmove-style correctness), DF=1 REP STOSW and REP LODSB, CX=1 REP
; MOVSD, and preservation of upper ESI/EDI/ECX halves with 16-bit addresses.
; CF is set before the moves and must stay set; DF is checked via final CLD.
; All touched addresses are inside the verified RAM window [1000h,10FFh],
; so the golden memory image actually observes every store below.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000

    ; ---- overlapping backward REP MOVSB: src=[1020..1027] -> dst=[1023..102A] ----
    ; Poked bytes at 1020h: 11 22 33 44 55 66 77 88 | EE at 1028h..102Fh
    mov dword [0x1020], 0x44332211
    mov dword [0x1024], 0x88776655
    mov dword [0x1028], 0xEEEEEEEE
    mov dword [0x102C], 0xEEEEEEEE
    std
    stc                        ; CF must survive MOVS/STOS/LODS/CLD
    mov esi, 0xAAAA1027        ; start at highest source byte 88h
    mov edi, 0xBBBB102A        ; highest destination byte
    mov ecx, 0x12340008        ; count CX=8, upper ECX kept
    rep movsb
    ; Backward result [1020..102A] = 11 22 33 11 22 33 44 55 66 77 88
    ; (a forward copy would instead duplicate 11h through the overlap)
    ; As dwords: [1020]=11332211 [1024]=55443322 [1028]=EE887766 [102C]=EEEEEEEE
    ; ESI=AAAA101F, EDI=BBBB1022, ECX=12340000, DF=1, CF=1

    ; ---- backward REP STOSW fills descending word addresses ----
    mov dword [0x1040], 0xEEEEEEEE
    mov dword [0x1044], 0xEEEEEEEE
    mov eax, 0xDEADBEEF
    mov edi, 0xCCCC1046        ; words written at 1046,1044,1042,1040
    mov ecx, 0x56780004
    rep stosw
    ; [1040]=BEEFBEEF [1044]=BEEFBEEF (bytes EF BE EF BE EF BE EF BE)
    ; EDI=CCCC103E, ECX=56780000, EAX unchanged DEADBEEF, DF=1, CF=1

    ; ---- backward REP LODSB reads descending byte addresses ----
    ; bytes at 1050h: AA BB CC 00
    mov dword [0x1050], 0x00CCBBAA
    mov eax, 0xDEAD0000
    mov esi, 0xAAAA1052        ; AL sequence: CCh, BBh, AAh
    mov ecx, 0x99990003
    rep lodsb
    ; final EAX=DEAD00AA, ESI=AAAA104F, ECX=99990000, CF still 1
    cld

    ; ---- count=1 boundary for REP MOVSD, forward ----
    mov dword [0x1060], 0x11223344
    mov dword [0x1064], 0x55667788
    mov dword [0x1070], 0xEEEEEEEE
    mov dword [0x1074], 0xEEEEEEEE
    mov esi, 0xAAAA1060
    mov edi, 0xBBBB1070
    mov ecx, 0xFFFF0001
    rep movsd
    ; exactly one dword copied: [1070]=11223344, [1074] stays EEEEEEEE
    ; ESI=AAAA1064, EDI=BBBB1074, ECX=FFFF0000, DF=0, CF=1
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
