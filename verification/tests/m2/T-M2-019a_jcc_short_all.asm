; T-M2-019a: all 16 Jcc condition codes, taken and not taken, for short rel8.
; Six flag scenarios
; make every condition occur both ways. Each probe writes 0/1 to RAM at
; 0x1200..; expected trace and RAM are frozen only from m2_ref.py.
bits 16
org 0
times 0xF000 db 0

%macro SET_A 0
    xor eax, eax                ; ZF=1 PF=1 SF=0 CF=0 OF=0
%endmacro
%macro SET_B 0
    mov al, 1
    or al, 1                    ; ZF=0 PF=0 SF=0 CF=0 OF=0
%endmacro
%macro SET_C 0
    xor eax, eax
    stc                         ; ZF=1 PF=1 SF=0 CF=1 OF=0
%endmacro
%macro SET_D 0
    mov al, 0x80
    sub al, 1                   ; 7F: CF=1 PF=0 SF=0 ZF=0 OF=1
%endmacro
%macro SET_E 0
    mov al, 0x7F
    add al, 1                   ; 80: CF=0 PF=0 SF=1 ZF=0 OF=1
%endmacro
%macro SET_F 0
    mov al, 0x80
    and al, 0x80                ; 80: CF=0 OF=0 SF=1 ZF=0 PF=0
%endmacro

%macro PROBE8 1
    j%1 short %%taken
    mov byte [edx], 0
    jmp short %%done
%%taken:
    mov byte [edx], 1
%%done:
    lea edx, [edx+2]
%endmacro

%macro PROBE16 1
    j%1 near %%taken
    mov byte [edx], 0
    jmp short %%done
%%taken:
    mov byte [edx], 1
%%done:
    lea edx, [edx+2]
%endmacro

%macro PROBE32 1
    o32 j%1 near %%taken
    mov byte [edx], 0
    jmp short %%done
%%taken:
    mov byte [edx], 1
%%done:
    lea edx, [edx+2]
%endmacro

%macro ALL16_8 0
    PROBE8 o
    PROBE8 no
    PROBE8 b
    PROBE8 ae
    PROBE8 e
    PROBE8 ne
    PROBE8 be
    PROBE8 a
    PROBE8 s
    PROBE8 ns
    PROBE8 p
    PROBE8 np
    PROBE8 l
    PROBE8 ge
    PROBE8 le
    PROBE8 g
%endmacro

%macro ALL16_16 0
    PROBE16 o
    PROBE16 no
    PROBE16 b
    PROBE16 ae
    PROBE16 e
    PROBE16 ne
    PROBE16 be
    PROBE16 a
    PROBE16 s
    PROBE16 ns
    PROBE16 p
    PROBE16 np
    PROBE16 l
    PROBE16 ge
    PROBE16 le
    PROBE16 g
%endmacro

%macro ALL16_32 0
    PROBE32 o
    PROBE32 no
    PROBE32 b
    PROBE32 ae
    PROBE32 e
    PROBE32 ne
    PROBE32 be
    PROBE32 a
    PROBE32 s
    PROBE32 ns
    PROBE32 p
    PROBE32 np
    PROBE32 l
    PROBE32 ge
    PROBE32 le
    PROBE32 g
%endmacro

%macro ONE_SCENARIO 1
    %1
    ALL16_8
%endmacro

start:
    mov esp, 0x00008000
    mov edx, 0x00001200
    ONE_SCENARIO SET_A
    ONE_SCENARIO SET_B
    ONE_SCENARIO SET_C
    ONE_SCENARIO SET_D
    ONE_SCENARIO SET_E
    ONE_SCENARIO SET_F
    hlt
times 0xFFF0-($-$$) db 0x90
reset_stub:
    jmp near 0xF000
times 0x10000-($-$$) db 0
