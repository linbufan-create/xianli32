; batch1_selftest.asm -- directed self-test for the first ISA gap batch.
; Covers CMOVcc, near indirect CALL/JMP (FF /2,/4), LEAVE/ENTER,
; PUSHA/POPA, LOOP/LOOPE/LOOPNE/JECXZ and multi-byte 0F 1F NOP forms.
; Flat 16-bit real mode loaded at physical 0x1000. EAX=0x600D0001 on
; success, EAX=0xBAD000nn on failure, then HLT. ASCII only.
[BITS 16]
[ORG 0x1000]

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp near halt
%endmacro

%macro expect_eq 3
    cmp %1, %2
    je %%ok
    fail %3
%%ok:
%endmacro

; flags, working source EAX, working destination EBX, expected EBX.
%macro cmovcheck 6
    push dword %2
    popfd
    mov eax, %3
    mov ebx, %4
    cmov%1 ebx, eax
    expect_eq ebx, %5, %6
%endmacro

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x00009000

; ---- CMOVcc: all 16 conditions, each true and false, register source ----
    cmovcheck o,   0x00000000, 0x22222222, 0x11111111, 0x11111111, 1
    cmovcheck o,   0x00000800, 0x22222222, 0x11111111, 0x22222222, 2
    cmovcheck no,  0x00000800, 0x22222222, 0x11111111, 0x11111111, 3
    cmovcheck no,  0x00000000, 0x22222222, 0x11111111, 0x22222222, 4
    cmovcheck b,   0x00000000, 0x22222222, 0x11111111, 0x11111111, 5
    cmovcheck b,   0x00000001, 0x22222222, 0x11111111, 0x22222222, 6
    cmovcheck ae,  0x00000001, 0x22222222, 0x11111111, 0x11111111, 7
    cmovcheck ae,  0x00000000, 0x22222222, 0x11111111, 0x22222222, 8
    cmovcheck e,   0x00000000, 0x22222222, 0x11111111, 0x11111111, 9
    cmovcheck e,   0x00000040, 0x22222222, 0x11111111, 0x22222222, 10
    cmovcheck ne,  0x00000040, 0x22222222, 0x11111111, 0x11111111, 11
    cmovcheck ne,  0x00000000, 0x22222222, 0x11111111, 0x22222222, 12
    cmovcheck be,  0x00000000, 0x22222222, 0x11111111, 0x11111111, 13
    cmovcheck be,  0x00000001, 0x22222222, 0x11111111, 0x22222222, 14
    cmovcheck a,   0x00000001, 0x22222222, 0x11111111, 0x11111111, 15
    cmovcheck a,   0x00000000, 0x22222222, 0x11111111, 0x22222222, 16
    cmovcheck s,   0x00000000, 0x22222222, 0x11111111, 0x11111111, 17
    cmovcheck s,   0x00000080, 0x22222222, 0x11111111, 0x22222222, 18
    cmovcheck ns,  0x00000080, 0x22222222, 0x11111111, 0x11111111, 19
    cmovcheck ns,  0x00000000, 0x22222222, 0x11111111, 0x22222222, 20
    cmovcheck p,   0x00000000, 0x22222222, 0x11111111, 0x11111111, 21
    cmovcheck p,   0x00000004, 0x22222222, 0x11111111, 0x22222222, 22
    cmovcheck np,  0x00000004, 0x22222222, 0x11111111, 0x11111111, 23
    cmovcheck np,  0x00000000, 0x22222222, 0x11111111, 0x22222222, 24
    cmovcheck l,   0x00000880, 0x22222222, 0x11111111, 0x11111111, 25
    cmovcheck l,   0x00000080, 0x22222222, 0x11111111, 0x22222222, 26
    cmovcheck ge,  0x00000080, 0x22222222, 0x11111111, 0x11111111, 27
    cmovcheck ge,  0x00000880, 0x22222222, 0x11111111, 0x22222222, 28
    cmovcheck le,  0x00000000, 0x22222222, 0x11111111, 0x11111111, 29
    cmovcheck le,  0x00000040, 0x22222222, 0x11111111, 0x22222222, 30
    cmovcheck g,   0x00000040, 0x22222222, 0x11111111, 0x11111111, 31
    cmovcheck g,   0x00000000, 0x22222222, 0x11111111, 0x22222222, 32

; ---- CMOVcc with memory source, true/false, and flag preservation ----
    mov dword [cmov_src], 0x55667788
    push dword 0x00000040
    popfd
    mov ebx, 0xAAAAAAAA
    cmove ebx, dword [cmov_src]
    expect_eq ebx, 0x55667788, 33
    push dword 0x00000040
    popfd
    mov ebx, 0xAAAAAAAA
    cmovne ebx, dword [cmov_src]
    expect_eq ebx, 0xAAAAAAAA, 34
    push dword 0x00000080
    popfd
    mov ebx, 0
    cmovl ebx, dword [cmov_src]
    expect_eq ebx, 0x55667788, 35
    push dword 0x00000080
    popfd
    mov ebx, 0x11111111
    cmovg ebx, dword [cmov_src]
    expect_eq ebx, 0x11111111, 36
    push dword 0x00000000
    popfd
    mov ebx, 0x22222222
    cmovb ebx, dword [cmov_src]
    expect_eq ebx, 0x22222222, 37
    push dword 0x00000000
    popfd
    mov ebx, 0
    cmovae ebx, dword [cmov_src]
    expect_eq ebx, 0x55667788, 38
    push dword 0x00000040
    popfd
    mov ebx, 0
    cmove ebx, dword [cmov_src]
    pushfd
    pop ecx
    test ecx, 0x00000040
    jne .cmov_flags_ok
    fail 39
.cmov_flags_ok:

; ---- FF /4 near indirect JMP: r/m16 and r/m32 forms ----
    mov bx, 0x1111
    mov ax, .jmp_ax_target
    jmp ax
    fail 40
.jmp_ax_target:
    expect_eq bx, 0x1111, 41

    mov bx, 0x2222
    mov eax, .jmp_eax_target
    jmp eax
    fail 42
.jmp_eax_target:
    expect_eq bx, 0x2222, 43

    mov ax, .jmp_m16_target
    mov word [jmp_ptr16], ax
    mov bx, 0x3333
    jmp word [jmp_ptr16]
    fail 44
.jmp_m16_target:
    expect_eq bx, 0x3333, 45

    mov eax, .jmp_m32_target
    mov dword [jmp_ptr32], eax
    mov bx, 0x4444
    jmp dword [jmp_ptr32]
    fail 46
.jmp_m32_target:
    expect_eq bx, 0x4444, 47
    expect_eq esp, 0x00009000, 48

; ---- FF /2 near indirect CALL: r/m16 and r/m32 forms ----
    mov esp, 0x00009000
    xor ebx, ebx
    mov ax, func_inc16_a
    call ax
    expect_eq ebx, 1, 50
    expect_eq esp, 0x00009000, 51

    mov eax, func_inc32_a
    call eax
    expect_eq ebx, 2, 52
    expect_eq esp, 0x00009000, 53

    mov ax, func_inc16_b
    mov word [call_ptr16], ax
    call word [call_ptr16]
    expect_eq ebx, 3, 54
    expect_eq esp, 0x00009000, 55

    mov eax, func_inc32_a
    mov dword [call_ptr32], eax
    call dword [call_ptr32]
    expect_eq ebx, 4, 56
    expect_eq esp, 0x00009000, 57

; ---- C9 LEAVE, 32-bit and 16-bit operand forms ----
    mov esp, 0x00009000
    mov dword [0x8FFC], 0xA1B2C3D4
    mov ebp, 0x00008FFC
    o32 leave
    expect_eq ebp, 0xA1B2C3D4, 60
    expect_eq esp, 0x00009000, 61

    mov dword [0x8FFC], 0xCCCC7788
    mov ebp, 0xDEAD8FFC
    mov esp, 0x00009000
    leave
    expect_eq ebp, 0xDEAD7788, 62
    expect_eq esp, 0x00008FFE, 63

; ---- C8 ENTER: level 0, 1, 2, 3 and masked imm8 nesting ----
    mov dword [0x8FFC], 0xEEEEEEEE
    mov ebp, 0x12345678
    mov esp, 0x00009000
    o32 enter 0x10, 0
    expect_eq ebp, 0x00008FFC, 65
    expect_eq esp, 0x00008FEC, 66
    expect_eq dword [0x8FFC], 0x12345678, 67

    mov dword [0x8FF8], 0xDEADBEEF
    mov ebp, 0x12345678
    mov esp, 0x00009000
    o32 enter 0x10, 1
    expect_eq ebp, 0x00008FFC, 68
    expect_eq esp, 0x00008FE8, 69
    expect_eq dword [0x8FFC], 0x12345678, 70
    expect_eq dword [0x8FF8], 0x00008FFC, 71

    mov dword [0x6FFC], 0xCAFEBABE
    mov ebp, 0x00007000
    mov esp, 0x00009000
    o32 enter 0x20, 2
    expect_eq ebp, 0x00008FFC, 72
    expect_eq esp, 0x00008FD4, 73
    expect_eq dword [0x8FFC], 0x00007000, 74
    expect_eq dword [0x8FF8], 0xCAFEBABE, 75
    expect_eq dword [0x8FF4], 0x00008FFC, 76
    o32 leave
    expect_eq ebp, 0x00007000, 77
    expect_eq esp, 0x00009000, 78

    mov dword [0x6FFC], 0x11112222
    mov dword [0x6FF8], 0x33334444
    mov ebp, 0x00007000
    mov esp, 0x00009000
    o32 enter 0x08, 3
    expect_eq ebp, 0x00008FFC, 79
    expect_eq esp, 0x00008FE8, 80
    expect_eq dword [0x8FFC], 0x00007000, 81
    expect_eq dword [0x8FF8], 0x11112222, 82
    expect_eq dword [0x8FF4], 0x33334444, 83
    expect_eq dword [0x8FF0], 0x00008FFC, 84
    o32 leave
    expect_eq ebp, 0x00007000, 85
    expect_eq esp, 0x00009000, 86

    mov ebp, 0x12345678
    mov esp, 0x00009000
    o32 enter 0x04, 0x21
    expect_eq ebp, 0x00008FFC, 87
    expect_eq esp, 0x00008FF4, 88
    expect_eq dword [0x8FFC], 0x12345678, 89
    expect_eq dword [0x8FF8], 0x00008FFC, 90

    mov dword [0x8FFC], 0xCCCCBBBB
    mov ebp, 0xABCD1234
    mov esp, 0x00009000
    enter 0x10, 1
    expect_eq ebp, 0xABCD8FFE, 91
    expect_eq esp, 0x00008FEC, 92
    expect_eq word [0x8FFE], 0x1234, 93
    expect_eq word [0x8FFC], 0x8FFE, 94
    leave
    expect_eq ebp, 0xABCD1234, 95
    expect_eq esp, 0x00009000, 96

; ---- PUSHA/POPA, 32-bit operand form ----
    mov eax, 0x11111111
    mov ecx, 0x22222222
    mov edx, 0x33333333
    mov ebx, 0x44444444
    mov ebp, 0x66666666
    mov esi, 0x77777777
    mov edi, 0x88888888
    mov esp, 0x00009000
    pushad
    expect_eq esp, 0x00008FE0, 100
    expect_eq dword [0x8FFC], 0x11111111, 101
    expect_eq dword [0x8FF8], 0x22222222, 102
    expect_eq dword [0x8FF4], 0x33333333, 103
    expect_eq dword [0x8FF0], 0x44444444, 104
    expect_eq dword [0x8FEC], 0x00009000, 105
    expect_eq dword [0x8FE8], 0x66666666, 106
    expect_eq dword [0x8FE4], 0x77777777, 107
    expect_eq dword [0x8FE0], 0x88888888, 108
    mov eax, 0xAAAAAAAA
    mov ecx, 0xBBBBBBBB
    mov edx, 0xCCCCCCCC
    mov ebx, 0xDDDDDDDD
    mov ebp, 0xEEEEEEEE
    mov esi, 0x99999999
    mov edi, 0x12345678
    popad
    expect_eq eax, 0x11111111, 109
    expect_eq ecx, 0x22222222, 110
    expect_eq edx, 0x33333333, 111
    expect_eq ebx, 0x44444444, 112
    expect_eq ebp, 0x66666666, 113
    expect_eq esi, 0x77777777, 114
    expect_eq edi, 0x88888888, 115
    expect_eq esp, 0x00009000, 116

; ---- PUSHA/POPA, 16-bit operand form ----
    mov eax, 0xAAAA1111
    mov ecx, 0xBBBB2222
    mov edx, 0xCCCC3333
    mov ebx, 0xDDDD4444
    mov ebp, 0xEEEE6666
    mov esi, 0xFFFF7777
    mov edi, 0x99998888
    mov esp, 0x00009000
    pusha
    expect_eq sp, 0x8FF0, 120
    expect_eq word [0x8FFE], 0x1111, 121
    expect_eq word [0x8FFC], 0x2222, 122
    expect_eq word [0x8FFA], 0x3333, 123
    expect_eq word [0x8FF8], 0x4444, 124
    expect_eq word [0x8FF6], 0x9000, 125
    expect_eq word [0x8FF4], 0x6666, 126
    expect_eq word [0x8FF2], 0x7777, 127
    expect_eq word [0x8FF0], 0x8888, 128
    mov ax, 0x0101
    mov cx, 0x0202
    mov dx, 0x0303
    mov bx, 0x0404
    mov bp, 0x0505
    mov si, 0x0606
    mov di, 0x0707
    popa
    expect_eq eax, 0xAAAA1111, 129
    expect_eq ecx, 0xBBBB2222, 130
    expect_eq edx, 0xCCCC3333, 131
    expect_eq ebx, 0xDDDD4444, 132
    expect_eq ebp, 0xEEEE6666, 133
    expect_eq esi, 0xFFFF7777, 134
    expect_eq edi, 0x99998888, 135
    expect_eq esp, 0x00009000, 136

; ---- LOOP/LOOPE/LOOPNE/JECXZ with address-size 32 ----
    mov ecx, 5
    xor eax, eax
.loop_taken:
    inc eax
    a32 loop .loop_taken
    expect_eq eax, 5, 140
    expect_eq ecx, 0, 141

    mov ecx, 0
    a32 loop .loop_wrap
    fail 142
.loop_wrap:
    expect_eq ecx, 0xFFFFFFFF, 143

    mov ecx, 0
    xor edx, edx
    jecxz .jecxz_taken
    fail 144
.jecxz_taken:
    inc edx
    mov ecx, 1
    jecxz .jecxz_bad
    inc edx
    jmp short .jecxz_done
.jecxz_bad:
    fail 145
.jecxz_done:
    expect_eq edx, 2, 146

    mov ecx, 3
    xor eax, eax
    xor ebx, ebx
    push dword 0x00000040
    popfd
.loope_taken:
    lea eax, [eax + 1]
    a32 loope .loope_taken
    expect_eq eax, 3, 147
    expect_eq ecx, 0, 148

    mov ecx, 5
    xor eax, eax
    push dword 0x00000040
    popfd
.loope_stop:
    lea eax, [eax + 1]
    cmp eax, 1
    a32 loope .loope_stop
    expect_eq eax, 2, 149
    expect_eq ecx, 3, 150

    mov ecx, 5
    xor eax, eax
.loopne_stop:
    lea eax, [eax + 1]
    cmp eax, 2
    a32 loopne .loopne_stop
    expect_eq eax, 2, 151
    expect_eq ecx, 3, 152

    mov ecx, 3
    xor eax, eax
.loopne_taken:
    inc eax
    a32 loopne .loopne_taken
    expect_eq eax, 3, 153
    expect_eq ecx, 0, 154

; ---- Address-size 16: LOOP/JCXZ touch only CX and keep ECX high half ----
    mov ecx, 0x00010003
    xor eax, eax
.loop16:
    inc eax
    loop .loop16
    expect_eq ecx, 0x00010000, 155
    expect_eq eax, 3, 156

    mov ecx, 0x00010000
    xor edx, edx
    jcxz .jcxz_taken
    fail 157
.jcxz_taken:
    inc edx
    jecxz .jecxz_bad2
    inc edx
    jmp short .jcxz_done
.jecxz_bad2:
    fail 158
.jcxz_done:
    expect_eq edx, 2, 159

; ---- 0F 1F multi-byte NOP forms: consume ModRM/SIB/disp, no state change ----
    mov eax, 0x13579BDF
    mov ebx, 0x2468ACE0
    push dword 0x00000CD5
    popfd
    pushfd
    pop edx
    db 0x0F, 0x1F, 0xC0                                  ; nop eax
    db 0x0F, 0x1F, 0x00                                  ; nop [bx+si]
    db 0x0F, 0x1F, 0x40, 0x7F                            ; nop [bx+si+0x7f]
    db 0x67, 0x0F, 0x1F, 0x80, 0x78, 0x56, 0x34, 0x12    ; nop [eax+0x12345678]
    db 0x0F, 0x1F, 0x06, 0x34, 0x12                      ; nop [0x1234]
    db 0x67, 0x0F, 0x1F, 0x84, 0x88, 0x78, 0x56, 0x34, 0x12 ; nop [eax+ecx*4+disp32]
    db 0x67, 0x0F, 0x1F, 0x04, 0x8D, 0x78, 0x56, 0x34, 0x12 ; nop [ecx*4+disp32]
    pushfd
    pop ecx
    expect_eq ecx, edx, 160
    expect_eq eax, 0x13579BDF, 161
    expect_eq ebx, 0x2468ACE0, 162
    inc eax
    expect_eq eax, 0x13579BE0, 163

; ---- LAHF/SAHF bidirectional check: LAHF writes AH only, SAHF reads AH ----
    mov eax, 0x12345678
    push dword 0x00000CD5
    popfd
    lahf
    pushfd
    pop ebx
    expect_eq eax, 0x1234D778, 164
    expect_eq ebx, 0x00000CD7, 165

    mov eax, 0xFFFF5678
    push dword 0x00000002
    popfd
    lahf
    expect_eq eax, 0xFFFF0278, 166

    push dword 0x00000C02
    popfd
    mov eax, 0x0000D578
    sahf
    pushfd
    pop ebx
    expect_eq ebx, 0x00000CD7, 167
    mov eax, 0x00000278
    sahf
    pushfd
    pop ebx
    expect_eq ebx, 0x00000402, 168
    expect_eq eax, 0x00000278, 169

    mov eax, 0x600D0001
halt:
    cli
    hlt

; ---- leaf routines used by FF /2 ----
func_inc16_a:
    inc ebx
    ret
func_inc16_b:
    inc ebx
    ret
func_inc32_a:
    inc ebx
    db 0x66, 0xC3                 ; o32 near RET

; ---- writable scratch ----
jmp_ptr16:  dw 0
call_ptr16: dw 0
jmp_ptr32:  dd 0
call_ptr32: dd 0
cmov_src:   dd 0
