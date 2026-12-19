; T-M2-031: every CMOVcc condition (0F 40..4F), each taken and not taken.
; Independent values chosen for four CMP flag patterns:
;   equal 5,5            -> ZF=1 CF=0 SF=0 OF=0 PF=1
;   3,5                  -> ZF=0 CF=1 SF=1 OF=0 PF=0
;   80000000h,1          -> ZF=0 CF=0 SF=0 OF=1 PF=1
;   2,0                  -> ZF=0 CF=0 SF=0 OF=0 PF=0
; CMOV must preserve all flags and leave the destination alone when false.
bits 16
org 0
times 0xF000 db 0
start:
    mov esp, 0x00008000
%macro CMOV_CASE 6
    mov eax, %3
    mov ebx, %4
    cmp eax, ebx
    mov ecx, %5
    mov edx, %6
    cmov%2 ecx, edx
    mov [0x1000 + %1*4], ecx
    pushfd
    pop esi
    mov [0x1080 + %1*4], esi
%endmacro
    ; cc  pattern  A          B          dest-init    source
    CMOV_CASE 0,  o,  0x80000000, 0x00000001, 0xC0DE0000, 0x5A5A0001   ; O true
    CMOV_CASE 1,  o,  5,          5,          0xC0DE0001, 0x5A5A0002   ; O false
    CMOV_CASE 2,  no, 5,          5,          0xC0DE0002, 0x5A5A0003   ; NO true
    CMOV_CASE 3,  no, 0x80000000, 0x00000001, 0xC0DE0003, 0x5A5A0004   ; NO false
    CMOV_CASE 4,  b,  3,          5,          0xC0DE0004, 0x5A5A0005   ; B true
    CMOV_CASE 5,  b,  5,          5,          0xC0DE0005, 0x5A5A0006   ; B false
    CMOV_CASE 6,  ae, 5,          5,          0xC0DE0006, 0x5A5A0007   ; AE true
    CMOV_CASE 7,  ae, 3,          5,          0xC0DE0007, 0x5A5A0008   ; AE false
    CMOV_CASE 8,  e,  5,          5,          0xC0DE0008, 0x5A5A0009   ; E true
    CMOV_CASE 9,  e,  3,          5,          0xC0DE0009, 0x5A5A000A   ; E false
    CMOV_CASE 10, ne, 3,          5,          0xC0DE000A, 0x5A5A000B   ; NE true
    CMOV_CASE 11, ne, 5,          5,          0xC0DE000B, 0x5A5A000C   ; NE false
    CMOV_CASE 12, be, 5,          5,          0xC0DE000C, 0x5A5A000D   ; BE true
    CMOV_CASE 13, be, 0x80000000, 0x00000001, 0xC0DE000D, 0x5A5A000E   ; BE false
    CMOV_CASE 14, a,  0x80000000, 0x00000001, 0xC0DE000E, 0x5A5A000F   ; A true
    CMOV_CASE 15, a,  5,          5,          0xC0DE000F, 0x5A5A0010   ; A false
    CMOV_CASE 16, s,  3,          5,          0xC0DE0010, 0x5A5A0011   ; S true
    CMOV_CASE 17, s,  5,          5,          0xC0DE0011, 0x5A5A0012   ; S false
    CMOV_CASE 18, ns, 5,          5,          0xC0DE0012, 0x5A5A0013   ; NS true
    CMOV_CASE 19, ns, 3,          5,          0xC0DE0013, 0x5A5A0014   ; NS false
    CMOV_CASE 20, p,  5,          5,          0xC0DE0014, 0x5A5A0015   ; P true
    CMOV_CASE 21, p,  2,          0,          0xC0DE0015, 0x5A5A0016   ; P false
    CMOV_CASE 22, np, 2,          0,          0xC0DE0016, 0x5A5A0017   ; NP true
    CMOV_CASE 23, np, 5,          5,          0xC0DE0017, 0x5A5A0018   ; NP false
    CMOV_CASE 24, l,  3,          5,          0xC0DE0018, 0x5A5A0019   ; L true
    CMOV_CASE 25, l,  5,          5,          0xC0DE0019, 0x5A5A001A   ; L false
    CMOV_CASE 26, ge, 5,          5,          0xC0DE001A, 0x5A5A001B   ; GE true
    CMOV_CASE 27, ge, 3,          5,          0xC0DE001B, 0x5A5A001C   ; GE false
    CMOV_CASE 28, le, 5,          5,          0xC0DE001C, 0x5A5A001D   ; LE true
    CMOV_CASE 29, le, 0x80000000, 0x00000001, 0xC0DE001D, 0x5A5A001E   ; LE false
    CMOV_CASE 30, g,  0x80000000, 0x00000001, 0xC0DE001E, 0x5A5A001F   ; G true
    CMOV_CASE 31, g,  5,          5,          0xC0DE001F, 0x5A5A0020   ; G false
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
