; T-M2-034: LOOP/LOOPE/LOOPNE and JCXZ/JECXZ counter and flag boundaries.
; 21 cases: 16-bit CX and 32-bit ECX address size, count 1/2/5, conditional
; early exit and full completion, decrement-only (never subtract from flags),
; and JCXZ checks CX==0 without decrement. Marker EBX changes only in bodies.
; LOOPcc is do-while: it decrements first, then tests; count zero is therefore
; a 65536-iteration corner for unconditional LOOP and is not run exhaustively.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
%macro RECORD 1
    pushfd
    pop esi
    mov [0x1000 + %1*12], ecx
    mov [0x1004 + %1*12], esi
    mov [0x1008 + %1*12], ebx
%endmacro
    ; 00: LOOP CX=5, completes to CX=0, ECX high word preserved.
    mov ebx, 0x00000011
    mov ecx, 0x00030005
    stc
loop01:
    mov ebx, 0x00000011
    loop loop01
    RECORD 0

    ; 01: LOOP CX=1, exactly one iteration.
    mov ebx, 0x00000022
    mov ecx, 0xABCD0001
    stc
loop02:
    mov ebx, 0x00000012
    loop loop02
    RECORD 1

    ; 02: LOOP CX=2, exactly two iterations; high ECX word preserved.
    mov ebx, 0x00000022
    mov ecx, 0x12340002
    stc
loop03:
    mov ebx, 0x00000023
    loop loop03
    RECORD 2

    ; 03: JCXZ sees low CX==0 even though ECX!=0; ECX is not changed.
    mov ebx, 0x00000031
    mov ecx, 0x00070000
    stc
    jcxz jcxz_taken1
    mov ebx, 0x00000BAD
    jmp jcxz_after1
jcxz_taken1:
    mov ebx, 0x00000032
jcxz_after1:
    RECORD 3

    ; 04: JCXZ with CX=1 falls through.
    mov ebx, 0x00000033
    mov ecx, 0x00080001
    stc
    jcxz jcxz_bad4
    mov ebx, 0x00000034
    jmp jcxz_after4
jcxz_bad4:
    mov ebx, 0x00000BAD
jcxz_after4:
    RECORD 4

    ; 05: JCXZ with CX=0 and high ECX zero; ECX remains zero.
    mov ebx, 0x00000035
    mov ecx, 0x00000000
    stc
    jcxz jcxz_taken5
    mov ebx, 0x00000BAD
    jmp jcxz_after5
jcxz_taken5:
    mov ebx, 0x00000036
jcxz_after5:
    RECORD 5

    ; 06: JECXZ with full ECX==0 is taken, ECX stays zero.
    mov ebx, 0x00000041
    mov ecx, 0x00000000
    stc
    o32 jecxz jecxz_taken6
    mov ebx, 0x00000BAD
    jmp jecxz_after6
jecxz_taken6:
    mov ebx, 0x00000042
jecxz_after6:
    RECORD 6

    ; 07: JECXZ sees ECX=00010000 as nonzero although CX=0.
    mov ebx, 0x00000043
    mov ecx, 0x00010000
    stc
    o32 jecxz jecxz_bad7
    mov ebx, 0x00000044
    jmp jecxz_after7
jecxz_bad7:
    mov ebx, 0x00000BAD
jecxz_after7:
    RECORD 7

    ; 08: JECXZ with ECX=1 falls through.
    mov ebx, 0x00000045
    mov ecx, 0x00000001
    stc
    o32 jecxz jecxz_bad8
    mov ebx, 0x00000046
    jmp jecxz_after8
jecxz_bad8:
    mov ebx, 0x00000BAD
jecxz_after8:
    RECORD 8

    ; 09: o32 LOOP with ECX=5 completes at full 32-bit zero.
    mov ebx, 0x00000051
    mov ecx, 0x00000005
    stc
loop09:
    mov ebx, 0x00000051
    o32 loop loop09
    RECORD 9

    ; 10: o32 LOOP with ECX=1, exactly one iteration.
    mov ebx, 0x00000052
    mov ecx, 0x00000001
    stc
loop10:
    mov ebx, 0x00000052
    o32 loop loop10
    RECORD 10

    ; 11: o32 LOOPE with ZF=0 exits after one 32-bit decrement.
    ; ECX=00010003 -> 00010002 proves upper 16 bits participate.
    mov ebx, 0x00000061
    mov ecx, 0x00010003
    mov eax, 1
    test eax, eax                 ; ZF=0
loop11:
    mov ebx, 0x00000061
    o32 loope loop11
    RECORD 11

    ; 12: o32 LOOPNE with ZF=1 exits after one 32-bit decrement.
    mov ebx, 0x00000062
    mov ecx, 0x00020003
    xor eax, eax                  ; ZF=1
loop12:
    mov ebx, 0x00000062
    o32 loopne loop12
    RECORD 12

    ; 13: o32 LOOPE with ZF=1 completes ECX=3..1..0.
    mov ebx, 0x00000063
    mov ecx, 0x00000003
    xor eax, eax                  ; ZF=1
loop13:
    mov ebx, 0x00000063
    o32 loope loop13
    RECORD 13

    ; 14: o32 LOOPNE with ZF=0 completes ECX=3..1..0.
    mov ebx, 0x00000064
    mov ecx, 0x00000003
    mov eax, 1
    test eax, eax                 ; ZF=0
loop14:
    mov ebx, 0x00000064
    o32 loopne loop14
    RECORD 14

    ; 15: 16-bit LOOPE with ZF=1 and CX=3 completes, high ECX preserved.
    mov ebx, 0x00000071
    mov ecx, 0x5A5A0003
    xor eax, eax                  ; ZF=1,CF=0
    stc                           ; CF=1
loop15:
    mov ebx, 0x00000071
    loope loop15
    RECORD 15

    ; 16: 16-bit LOOPE with ZF=0 stops after first decrement (CX=2).
    mov ebx, 0x00000072
    mov ecx, 0x5A5A0003
    mov eax, 1
    test eax, eax                 ; ZF=0
loop16:
    mov ebx, 0x00000072
    loope loop16
    RECORD 16

    ; 17: LOOPE decrements CX=0000 to FFFF BEFORE testing ZF/ECX.
    ; ZF=0 so it exits after one body execution, high half still 5A5A.
    mov ebx, 0x00000073
    mov ecx, 0x5A5A0000
    mov eax, 1
    test eax, eax                 ; ZF=0
loope17:
    mov ebx, 0x00000077
    loope loope17
    RECORD 17

    ; 18: 16-bit LOOPNE with ZF=0 and CX=3 completes to zero.
    mov ebx, 0x00000074
    mov ecx, 0x12340003
    mov eax, 1
    test eax, eax                 ; ZF=0
loop18:
    mov ebx, 0x00000074
    loopne loop18
    RECORD 18

    ; 19: 16-bit LOOPNE with ZF=1 stops after first decrement (CX=2).
    mov ebx, 0x00000075
    mov ecx, 0x12340003
    xor eax, eax                  ; ZF=1
loop19:
    mov ebx, 0x00000075
    loopne loop19
    RECORD 19

    ; 20: LOOPNE decrements CX=0000 to FFFF before testing ZF/ECX.
    ; ZF=1 so it exits after one body execution with low word FFFF.
    mov ebx, 0x00000076
    mov ecx, 0x12340000
    xor eax, eax                  ; ZF=1
loopne20:
    mov ebx, 0x00000078
    loopne loopne20
    RECORD 20

    mov eax, 0x600D0001
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
