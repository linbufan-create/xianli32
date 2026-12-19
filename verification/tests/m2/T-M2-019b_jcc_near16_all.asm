; T-M2-019b: all 16 Jcc conditions for near rel16 (0F 80..8F) with both
; outcomes, six flag scenarios. Expected data only from m2_ref.py.
bits 16
org 0
times 0xF000 db 0
%macro SET_A 0
    xor eax, eax
%endmacro
%macro SET_B 0
    mov al, 1
    or al, 1
%endmacro
%macro SET_C 0
    xor eax, eax
    stc
%endmacro
%macro SET_D 0
    mov al, 0x80
    sub al, 1
%endmacro
%macro SET_E 0
    mov al, 0x7F
    add al, 1
%endmacro
%macro SET_F 0
    mov al, 0x80
    and al, 0x80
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
%macro ONE_SCENARIO 1
    %1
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
