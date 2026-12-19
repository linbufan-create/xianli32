; T-M2-020: implemented real-mode opcodes with no student coverage before
; T-M2-018/019: XCHG accumulator and r/m forms, SAHF/LAHF, CMC/CLC/STC,
; PUSHA/POPA and PUSHAD/POPAD, LOOP/LOOPE/LOOPNE, JCXZ/JECXZ, and the
; immediate-count shift group C0/C1. Golden values are from m2_ref.py with
; hand-checked vectors in ref/test_m2_ref.py.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000

    ; ---- XCHG accumulator short forms 91..97 (16 and 32 bit) ----
    mov eax, 0x11223344
    mov ebx, 0x55667788
    xchg eax, ebx               ; 66 93 -> EAX=55667788 EBX=11223344
    xchg ax, bx                 ; 93 -> AX=3344 BX=7788, highs preserved
    mov ecx, 0xCAFEBABE
    xchg eax, ecx               ; 66 91 -> EAX=CAFEBABE ECX=55663344
    mov edx, 0x01020304
    xchg edx, esi               ; 66 96 -> EDX=0 (ESI reset), ESI=01020304
    mov edx, 0xA1B2C3D4
    xchg dx, si                 ; 96 -> DX=0304 SI=C3D4

    ; ---- XCHG r/m forms 86/87: reg/reg and memory, operand sizes ----
    mov eax, 0xAABBCCDD
    mov ebx, 0x11223344
    xchg dl, bl                 ; 86 DA -> DL=44 BL=DD
    mov byte [0x1300], 0x5A
    mov dl, 0xA5
    mov ebx, 0x00001300
    xchg dl, byte [bx]          ; DL=5A, [1300]=A5
    mov word [0x1302], 0xBEEF
    mov dx, 0x1234
    xchg dx, word [bx+2]        ; DX=BEEF, [1302]=1234
    mov dword [0x1304], 0x89ABCDEF
    mov ecx, 0x76543210
    xchg ecx, dword [bx+4]      ; ECX=89ABCDEF, [1304]=76543210
    mov eax, 0xAAAABBBB
    mov ecx, 0xCCCCDDDD
    xchg ax, cx                 ; 86? 87 C8 with 66? 16-bit 87 C8: AX=DDDD CX=BBBB

    ; ---- SAHF / LAHF / CMC / CLC / STC ----
    mov eax, 0x12345678
    mov ah, 0xD7
    sahf                        ; flags low byte = D7: SF ZF AF PF CF =1
    mov ah, 0x55                ; sentinel differs from LAHF result
    lahf                        ; AH = D7 (bit1 fixed one), EAX=1234D778; AL=78
    mov eax, 0x12345678
    mov ah, 0x00
    sahf                        ; flags low byte = 02 (bit1 only)
    mov ah, 0x55                ; sentinel again
    lahf                        ; AH = 02, AL stays 78: EAX=12340278
    mov eax, 0x12345678
    mov ah, 0xD7
    sahf
    mov ah, 0x55                ; avoid observing a no-op write of same AH
    cmc                         ; CF 1->0, low byte D6
    lahf                        ; AH=D6, AL=78 -> EAX=1234D678
    stc                         ; CF=1, D7
    lahf                        ; AH=D7, AL=78 -> EAX=1234D778
    clc                         ; CF=0, D6
    lahf                        ; AH=D6, AL=78 -> EAX=1234D678
    cmc                         ; CF=1, D7
    lahf                        ; AH=D7, AL=78 -> EAX=1234D778
    cld
    std                         ; affects DF, not observable in AH via LAHF
    pushfd
    pop ebx                     ; observable DF=1 in pushed EFLAGS
    cld

    ; ---- PUSHA / POPA (16-bit default): saved SP slot discarded ----
    mov esp, 0x00008000
    mov eax, 0x11111111
    mov ebx, 0x22222222
    mov ecx, 0x33333333
    mov edx, 0x44444444
    mov esi, 0x55555555
    mov edi, 0x66666666
    mov ebp, 0x77777777
    pusha                       ; 60: AX,CX,DX,BX,original SP,BP,SI,DI as words
    mov eax, 0xAAAAAAAA
    mov ebx, 0xBBBBBBBB
    mov ecx, 0xCCCCCCCC
    mov edx, 0xDDDDDDDD
    mov esi, 0xEEEEEEEE
    mov edi, 0xFFFFFFFF
    mov ebp, 0x99999999
    popa                        ; 61: restores all but SP; upper halves stay clobbered

    ; ---- PUSHAD / POPAD (66 60 / 66 61): full dwords, original ESP restored ----
    mov esp, 0x00008000
    mov eax, 0x01020304
    mov ebx, 0x11121314
    mov ecx, 0x21222324
    mov edx, 0x31323334
    mov esi, 0x41424344
    mov edi, 0x51525354
    mov ebp, 0x61626364
    db 0x66, 0x60               ; pushad
    mov eax, 0xAAAAAAAA
    mov ebx, 0xBBBBBBBB
    mov ecx, 0xCCCCCCCC
    mov edx, 0xDDDDDDDD
    mov esi, 0xEEEEEEEE
    mov edi, 0xFFFFFFFF
    mov ebp, 0x99999999
    db 0x66, 0x61               ; popad

    ; ---- LOOP / LOOPE / LOOPNE: taken, terminating, early exit ----
    mov ecx, 3
    mov ebx, 0
.loop1:
    lea ebx, [ebx+1]            ; flags preserved
    loop .loop1                 ; ECX=0, EBX=3
    mov ecx, 0x00010003         ; 16-bit address size decrements only CX
    mov ebp, 0
.loop2:
    lea ebp, [ebp+1]
    loop .loop2                 ; ECX=0x00010000, EBP=3
    xor eax, eax                ; ZF=1
    mov ecx, 2
    mov esi, 0
.loope1:
    lea esi, [esi+1]            ; ZF remains1
    loope .loope1               ; two iterations -> ESI=2 ECX=0
    xor eax, eax
    inc eax                     ; ZF=0
    mov ecx, 3
    mov edi, 0
.loopne1:
    lea edi, [edi+1]
    loopne .loopne1             ; three iterations -> EDI=3 ECX=0
    mov eax, 1
    mov ecx, 4
    mov ebx, 0
.loopne_early:
    lea ebx, [ebx+1]
    sub eax, 1                  ; second pass makes ZF=1
    loopne .loopne_early        ; ECX=2, EBX=2, EAX=0
    mov eax, 1
    mov ecx, 4
    mov ebp, 0
.loope_early:
    lea ebp, [ebp+1]
    sub eax, 1                  ; second pass makes ZF=0
    loope .loope_early          ; ECX=2, EBP=2, EAX=FFFFFFFF

    ; ---- JCXZ (addr16) vs JECXZ (67 addr32) ----
    mov edx, 0x00001320
    mov ecx, 0x00010000         ; CX=0 but ECX!=0
    jcxz .cx_zero1
    mov byte [edx], 0
    jmp short .after1
.cx_zero1:
    mov byte [edx], 1
.after1:
    inc edx
    mov ecx, 0x00010000
    jecxz .ecx_zero1             ; 67 E3: not taken
    mov byte [edx], 0
    jmp short .after2
.ecx_zero1:
    mov byte [edx], 1
.after2:
    inc edx
    mov ecx, 0
    jecxz .ecx_zero2            ; taken
    mov byte [edx], 0
    jmp short .after3
.ecx_zero2:
    mov byte [edx], 1
.after3:
    inc edx
    mov ecx, 0x00010000
    jcxz .cx_zero2              ; taken on CX only
    mov byte [edx], 0
    jmp short .after4
.cx_zero2:
    mov byte [edx], 1
.after4:

    ; ---- C0/C1 immediate-count shifts/rotates ----
    mov eax, 0x11223381
    shl al, 2                   ; C0 E0 02: 81<<2=04, CF=1 OF=0? model computes
    cmp eax, eax                ; re-establish all status flags (OF undefined above)
    mov eax, 0x11223381
    shr al, 1                   ; D0 E8? count1 uses D0 family already covered
    cmp eax, eax
    mov eax, 0x00000081
    sar al, 2                   ; C0 F8 02
    cmp eax, eax
    mov eax, 0x12345678
    rol ax, 4                   ; 66 C1 C0 04
    cmp eax, eax
    mov eax, 0x12345678
    ror eax, 8                  ; C1 C8 08
    cmp eax, eax
    mov eax, 0x00000001
    stc
    rcl al, 3                   ; C0 D0 03
    cmp eax, eax
    mov eax, 0x80000000
    stc
    rcr eax, 4                  ; C1 D8 04
    cmp eax, eax
    mov eax, 0x89ABCDEF
    shl ax, 5                   ; 66 C1 E0 05
    cmp eax, eax
    mov eax, 0x89ABCDEF
    shr eax, 9                  ; C1 E8 09
    cmp eax, eax
    mov eax, 0x80000001
    sar eax, 7                  ; C1 F8 07
    cmp eax, eax
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
