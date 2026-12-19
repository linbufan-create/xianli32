; T-M2-019c: all 16 Jcc conditions with operand-size override (66 0F 80..8F),
; i.e. rel32 in this bits-16 image, taken and not taken across six flag
; scenarios. Expected data only from m2_ref.py.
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
%macro PROBE32 1
    ; NASM 2.16.01 miscomputed the o32 near macro-local label target here
    ; (jumped to 0xC667F01C), so emit the architecturally defined bytes and
    ; let the assembler compute only the 32-bit displacement.
    db 0x66, 0x0F, (0x80 + %1)
    dd %%taken - ($ + 4)
    mov byte [edx], 0
    jmp short %%done
%%taken:
    mov byte [edx], 1
%%done:
    lea edx, [edx+2]
%endmacro
%macro ONE_SCENARIO 1
    %1
    PROBE32 0
    PROBE32 1
    PROBE32 2
    PROBE32 3
    PROBE32 4
    PROBE32 5
    PROBE32 6
    PROBE32 7
    PROBE32 8
    PROBE32 9
    PROBE32 10
    PROBE32 11
    PROBE32 12
    PROBE32 13
    PROBE32 14
    PROBE32 15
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
