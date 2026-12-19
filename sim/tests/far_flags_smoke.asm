; far_flags_smoke.asm -- directed self-test for the Xianli-32 flags policy and
; far CALL/RETF slice. Real mode + ring-0 protected mode, ASCII only.
; Success path ends in a deliberate real-mode far CALL #SS (terminal): the TB
; checks the final EAX, exc_trace vector counts, the saved fault EIP and stack
; sentinels proving no partial far-CALL frame was written.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE   0x08
%define SEL_DATA   0x10
%define SEL_CODE3  0x18
%define SEL_RO     0x20
%define SEL_NP     0x28
%define SEL_DATA3  0x30
%define SEL_BASE   0x38
%define SEL_CODE16 0x40
%define SEL_CODE_NP 0x48
%define SEL_CONF   0x50

%macro fail 1
    mov eax, 0xBAD00000 + %1
    jmp halt
%endmacro

%macro check_fault 2
    cmp esp, ebp
    jne %%bad
    cmp dword [obs_count], 1
    jne %%bad
    mov ecx, [exp_vec]
    cmp ecx, [obs_vec]
    jne %%bad
    mov ecx, [exp_ecode]
    cmp ecx, [obs_ecode]
    jne %%bad
    mov ecx, [exp_eip]
    cmp ecx, [obs_eip]
    jne %%bad
    cmp dword [obs_cs], %2
    jne %%bad
    jmp %%ok
%%bad:
    fail %1
%%ok:
%endmacro

; Fail if the architectural CS register is not the expected selector.
%macro check_arch_cs 2
    mov ax, cs
    cmp ax, %2
    je %%ok
    fail %1
%%ok:
%endmacro

; Arm exception observation state; the faulting instruction must follow
; immediately after the macro invocation, and its resume label is %2.
%macro arm_fault 4
    mov dword [resume_eip], %2
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], %3
    mov dword [exp_ecode], %4
    mov dword [exp_eip], %1
%1:
%endmacro

; Far CALL ptr16:32 to a bad selector; %1 expvec, %2 expcode, %3 selector,
; %4 resume label.
%macro far_call_fault 4
    mov esp, 0x70000
    mov ebp, esp
    mov dword [resume_eip], %4
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], %1
    mov dword [exp_ecode], %2
    mov dword [exp_eip], %%insn
%%insn:
    db 0x9A
    dd 0x00001234
    dw %3
%endmacro

; Far CALL ptr16:16 (o16 9A) to a bad selector.
%macro far_call16_fault 4
    mov esp, 0x7000
    mov ebp, esp
    mov dword [resume_eip], %4
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], %1
    mov dword [exp_ecode], %2
    mov dword [exp_eip], %%insn
%%insn:
    db 0x66, 0x9A
    dw 0x1234
    dw %3
%endmacro

; RETF CB with a synthetic frame [esp]=0x2345 (EIP), [esp+4]=selector.
; %1 selector, %2 expvec, %3 expcode, %4 resume label.
%macro retf_fault 4
    mov esp, 0x70000
    push dword %1
    push dword 0x00002345
    mov ebp, esp
    mov dword [resume_eip], %4
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], %2
    mov dword [exp_ecode], %3
    mov dword [exp_eip], %%insn
%%insn:
    retf
%endmacro

; RETF imm16 CA 08 00 with the same synthetic frame.
%macro retf_imm_fault 4
    mov esp, 0x70000
    push dword %1
    push dword 0x00002345
    mov ebp, esp
    mov dword [resume_eip], %4
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], %2
    mov dword [exp_ecode], %3
    mov dword [exp_eip], %%insn
%%insn:
    retf 8
%endmacro

; ===========================================================================
[BITS 16]
start:
    cli
    ; Reset leaves EFLAGS = 0x00000002 (bit1 set, everything else clear).
    ; Check before any flag-setting instruction executes.
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .rst_ok
    fail 1
.rst_ok:
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x9000
    cmp esp, 0x9000
    je .rst_sp
    fail 2
.rst_sp:

    ; ---- Real-mode POPFD 0xFFFFFFFF: only low 0x0FD5 subset is writable ----
    mov esp, 0x9000
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00000FD7
    je .rm_a1
    fail 10
.rm_a1:
    cmp esp, 0x9000
    je .rm_a2
    fail 11
.rm_a2:

    ; ---- Real-mode PUSHFD: 4-byte push of zero-extended low flags ----
    mov esp, 0x9008
    mov dword [0x9000], 0xA5A5A5A5
    mov dword [0x9004], 0x5A5A5A5A
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    mov dword [0x9004], 0x5A5A5A5A
    pushfd
    cmp esp, 0x9004
    je .rm_b1
    fail 12
.rm_b1:
    cmp dword [esp], 0x00000FD7
    je .rm_b2
    fail 13
.rm_b2:
    cmp dword [0x9000], 0xA5A5A5A5
    je .rm_b3
    fail 14
.rm_b3:
    add esp, 4

    ; ---- Real-mode PUSHF (16-bit): 2-byte push, upper bytes untouched ----
    mov esp, 0x9008
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    mov dword [0x9004], 0xA5A55A5A
    pushf
    cmp esp, 0x9006
    je .rm_c1
    fail 15
.rm_c1:
    cmp word [esp], 0x0FD7
    je .rm_c2
    fail 16
.rm_c2:
    cmp dword [0x9004], 0x0FD75A5A
    je .rm_c3
    fail 17
.rm_c3:
    add esp, 2

    ; ---- Real-mode CLI/STI only affect IF; POPFD cannot set IOPL/NT ----
    mov eax, 0x0000F000
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .rm_d1
    fail 18
.rm_d1:
    mov eax, 0x0000F200
    push eax
    popfd
    cli
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .rm_d2
    fail 19
.rm_d2:
    mov eax, 0x0000F000
    push eax
    popfd
    sti
    pushfd
    pop eax
    cmp eax, 0x00000202
    je .rm_d3
    fail 20
.rm_d3:

    ; ---- Real-mode POPF16: 2-byte pop, cannot set IOPL/NT, high16 zero ----
    mov eax, 0x00000002
    push eax
    popfd
    mov esp, 0x9000
    mov word [0x9000], 0xFFFF
    popf
    pushfd
    pop eax
    cmp eax, 0x00000FD7
    je .rm_e2
    fail 22
.rm_e2:
    cmp esp, 0x9002
    je .rm_e1
    fail 21
.rm_e1:
    mov word [0x9002], 0xF000
    popf
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .rm_e4
    fail 24
.rm_e4:
    cmp esp, 0x9004
    je .rm_e3
    fail 23
.rm_e3:
    ; Real-mode POPF16 with 0x8000... only low16 used: 0x8002 -> 0x0002.
    mov word [0x9004], 0x8002
    popf
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .rm_e5
    fail 25
.rm_e5:
    cmp esp, 0x9006
    je .rm_e6
    fail 201
.rm_e6:

    ; ---- Real-mode far CALL 16-bit + RETF (CB) ----
    mov sp, 0x9000
    mov ebx, 0
    db 0x9A
    dw rc16_cb - 0x1000
    dw 0x0100
after_rc16_cb:
    cmp sp, 0x9000
    je .rm_f1
    fail 26
.rm_f1:
    mov ax, cs
    test ax, ax
    jz .rm_f2
    fail 27
.rm_f2:
    cmp ebx, 0x66660001
    je .rm_f3
    fail 28
.rm_f3:

    ; ---- Real-mode far CALL 16-bit + RETF imm16 (CA iw) ----
    mov sp, 0x9000
    mov ebx, 0
    mov ax, 0x1111
    push ax
    mov ax, 0x2222
    push ax
    db 0x9A
    dw rc16_cb4 - 0x1000
    dw 0x0100
after_rc16_cb4:
    cmp sp, 0x9000
    je .rm_g1
    fail 29
.rm_g1:
    cmp ebx, 0x66660002
    je .rm_g2
    fail 30
.rm_g2:

    ; ---- Real-mode far CALL ptr16:32 + RETF (o32 CB) ----
    mov sp, 0x9000
    mov ebx, 0
    db 0x66, 0x9A
    dd rc32_cb
    dw 0x0000
after_rc32_cb:
    cmp esp, 0x00009000
    je .rm_h1
    fail 31
.rm_h1:
    mov ax, cs
    test ax, ax
    jz .rm_h2
    fail 32
.rm_h2:
    cmp ebx, 0x66660003
    je .rm_h3
    fail 33
.rm_h3:

    ; ---- Real-mode far CALL ptr16:32 + RETF imm16 (o32 CA iw) ----
    mov sp, 0x9000
    mov ebx, 0
    mov eax, 0x11112222
    push eax
    mov eax, 0x33334444
    push eax
    db 0x66, 0x9A
    dd rc32_ca
    dw 0x0000
after_rc32_ca:
    cmp esp, 0x00009000
    je .rm_i1
    fail 34
.rm_i1:
    cmp ebx, 0x66660004
    je .rm_i2
    fail 35
.rm_i2:
    jmp rm_setup_pm

.rm_fbad:
    fail 39

; ===========================================================================
; Protected-mode setup from real mode.
; ===========================================================================
rm_setup_pm:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x9000
    mov dword [0x0F18], rm_after
    mov dword [0x0F10], 0
    mov dword [0x0F14], 0
    mov dword [0x0BE0], df_phase2
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    and eax, 1
    jz .rm_pe0
    fail 40
.rm_pe0:
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:pm_entry

; ===========================================================================
[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00070000

    ; ---- PM POPFD 0xFFFFFFFF: IOPL/NT/IF and arithmetic bits writable ----
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00007FD7
    je .f_a1
    fail 50
.f_a1:
    cmp esp, 0x00070000
    je .f_a2
    fail 51
.f_a2:

    ; ---- PM PUSHFD stack step + sentinel ----
    mov esp, 0x70000
    mov dword [0x6FFF8], 0xA5A5A5A5
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    pushfd
    cmp esp, 0x0006FFFC
    je .f_b1
    fail 52
.f_b1:
    cmp dword [esp], 0x00007FD7
    je .f_b2
    fail 53
.f_b2:
    cmp dword [0x6FFF8], 0xA5A5A5A5
    je .f_b3
    fail 54
.f_b3:
    popfd
    cmp esp, 0x00070000
    je .f_b4
    fail 55
.f_b4:

    ; ---- PM POPFD masks reserved/high bits: 0xFFFF0000 -> 0x00000002 ----
    mov eax, 0xFFFF0000
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .f_c1
    fail 56
.f_c1:

    ; ---- PM CLI/STI only affect IF; IOPL/NT untouched ----
    mov eax, 0x00007002
    push eax
    popfd
    cli
    pushfd
    pop eax
    cmp eax, 0x00007002
    je .f_c2
    fail 57
.f_c2:
    mov eax, 0x00007002
    push eax
    popfd
    sti
    pushfd
    pop eax
    cmp eax, 0x00007202
    je .f_c3
    fail 58
.f_c3:

    ; ---- PM PUSHF16: 2-byte push at stack offset, upper bytes untouched ----
    mov esp, 0x00001008
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    mov dword [0x1004], 0xA5A55A5A
    db 0x66, 0x9C
    cmp esp, 0x00001006
    je .f_d1
    fail 59
.f_d1:
    cmp word [esp], 0x7FD7
    je .f_d2
    fail 60
.f_d2:
    cmp dword [0x1004], 0x7FD75A5A
    je .f_d3
    fail 61
.f_d3:
    add esp, 2

    ; ---- PM POPF16 (o16): updates low16 only, high16 preserved (zero) ----
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    mov esp, 0x00001000
    mov word [0x1000], 0x0002
    db 0x66, 0x9D
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .f_e2
    fail 63
.f_e2:
    cmp esp, 0x00001002
    je .f_e1
    fail 62
.f_e1:

    ; ---- PM POPF16 can write IOPL/NT/IF in CPL0 ----
    mov eax, 0x00000002
    push eax
    popfd
    mov esp, 0x00001000
    mov word [0x1000], 0xFFFF
    db 0x66, 0x9D
    pushfd
    pop eax
    cmp eax, 0x00007FD7
    je .f_e4
    fail 65
.f_e4:
    cmp esp, 0x00001002
    je .f_e3
    fail 64
.f_e3:

    ; ---- White-box high16 preservation across PM POPF16 ----
    mov dword [0x0F10], inject_marker
    mov dword [0x0F14], check_marker
    mov esp, 0x00001000
    mov word [0x1000], 0xFFFF
inject_marker:
    nop
    db 0x66, 0x9D
check_marker:
    nop
    pushfd
    pop eax
    cmp eax, 0x00007FD7
    je .f_e5
    fail 66
.f_e5:
    cmp esp, 0x00001002
    je .f_e6
    fail 67
.f_e6:
    mov esp, 0x70000
    mov eax, 0x00000002
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .f_e7
    fail 68
.f_e7:

    ; ---- Software INT commits with trace.eip = next sequential EIP ----
    mov dword [0x0F1C], after_int80
    mov ebx, 0
    int 0x80
after_int80:
    nop
    cmp ebx, 0x8080ABCD
    je .s80_ok
    fail 69
.s80_ok:

    ; ======================================================================
    ; PM far CALL / RETF normal paths
    ; ======================================================================
    ; 1) 32-bit CALL ptr16:32 + RETF (CB)
    mov esp, 0x70000
    mov ebx, 0
    db 0x9A
    dd pm32_callee_cb
    dw SEL_CODE
after_c32_cb:
    cmp esp, 0x00070000
    je .c1a
    fail 70
.c1a:
    cmp ebx, 0x1111AAAA
    je .c1b
    fail 71
.c1b:
    check_arch_cs 72, SEL_CODE

    ; 2) 32-bit CALL ptr16:32 + RETF imm16 (CA 08 00)
    mov esp, 0x70000
    push dword 0x11112222
    push dword 0x33334444
    mov ebx, 0
    db 0x9A
    dd pm32_callee_ca
    dw SEL_CODE
after_c32_ca:
    cmp esp, 0x00070000
    je .c2a
    fail 73
.c2a:
    cmp ebx, 0x2222BBBB
    je .c2b
    fail 74
.c2b:
    check_arch_cs 75, SEL_CODE

    ; 3) 16-bit CALL 66 9A sel0x40 (DB=0 target) + RETF (o16 CB)
    mov esp, 0x7000
    mov ebx, 0
    db 0x66, 0x9A
    dw pm16_callee_cb
    dw SEL_CODE16
after_c16_cb:
    cmp esp, 0x00007000
    je .c3a
    fail 76
.c3a:
    cmp ebx, 0x3333CCCC
    je .c3b
    fail 77
.c3b:
    check_arch_cs 78, SEL_CODE

    ; 4) 16-bit CALL 66 9A sel0x40 + RETF imm16 (o16 CA 04 00)
    mov esp, 0x7000
    mov ax, 0xAAAA
    push ax
    mov ax, 0xBBBB
    push ax
    mov ebx, 0
    db 0x66, 0x9A
    dw pm16_callee_ca
    dw SEL_CODE16
after_c16_ca:
    cmp esp, 0x00007000
    je .c4a
    fail 79
.c4a:
    cmp ebx, 0x4444DDDD
    je .c4b
    fail 80
.c4b:
    check_arch_cs 81, SEL_CODE

    ; 5) 16-bit CALL 66 9A to 32-bit target + RETF o16 (66 CB in 32-bit code)
    mov esp, 0x7000
    mov ebx, 0
    db 0x66, 0x9A
    dw pm32_callee_retf16
    dw SEL_CODE
after_c66cb:
    cmp esp, 0x00007000
    je .c5a
    fail 82
.c5a:
    cmp ebx, 0x77771001
    je .c5b
    fail 83
.c5b:
    check_arch_cs 84, SEL_CODE

    ; 6) 16-bit CALL 66 9A to 32-bit target + RETF imm16 o16 (66 CA 04 00)
    mov esp, 0x7000
    mov ax, 0xAAAA
    push ax
    mov ax, 0xBBBB
    push ax
    mov ebx, 0
    db 0x66, 0x9A
    dw pm32_callee_ca16
    dw SEL_CODE
after_c66ca:
    cmp esp, 0x00007000
    je .c6a
    fail 85
.c6a:
    cmp ebx, 0x77771002
    je .c6b
    fail 86
.c6b:
    check_arch_cs 87, SEL_CODE

    ; 7) 32-bit CALL ptr16:32 to DB=0 target sel0x40 + RETF o32 (66 CB)
    mov esp, 0x70000
    mov ebx, 0
    db 0x9A
    dd pm16_db0_callee
    dw SEL_CODE16
after_db0:
    cmp esp, 0x00070000
    je .c7a
    fail 88
.c7a:
    cmp ebx, 0x77771003
    je .c7b
    fail 89
.c7b:
    check_arch_cs 90, SEL_CODE

    ; ======================================================================
    ; PM far CALL faults: precise, no pending stack write, ESP/CS unchanged
    ; ======================================================================
    mov esp, 0x70000
    mov dword [0x6FFE0], 0x11223344
    mov dword [0x6FFE4], 0x55667788
    mov dword [0x6FFE8], 0x99AABBCC
    mov dword [0x6FFEC], 0xDDEEFF00
    mov dword [0x6FFF0], 0x0A0B0C0D
    mov dword [0x6FFF4], 0x1A1B1C1D
    mov dword [0x6FFF8], 0xDEADBEEF
    mov dword [0x6FFFC], 0xCAFEBABE
    mov dword [0x6FFD0], 0x13572468

    far_call_fault 11, 0x28, SEL_NP, .fc1r
.fc1r:
    check_fault 100, SEL_CODE
    check_arch_cs 101, SEL_CODE
    far_call_fault 11, 0x48, SEL_CODE_NP, .fc2r
.fc2r:
    check_fault 102, SEL_CODE
    check_arch_cs 103, SEL_CODE
    far_call_fault 13, 0x10, SEL_DATA, .fc3r
.fc3r:
    check_fault 104, SEL_CODE
    check_arch_cs 105, SEL_CODE
    far_call_fault 13, 0x18, SEL_CODE3, .fc4r
.fc4r:
    check_fault 106, SEL_CODE
    check_arch_cs 107, SEL_CODE
    far_call_fault 13, 0x50, SEL_CONF, .fc5r
.fc5r:
    check_fault 108, SEL_CODE
    check_arch_cs 109, SEL_CODE
    far_call_fault 13, 0x58, 0x58, .fc6r
.fc6r:
    check_fault 110, SEL_CODE
    check_arch_cs 111, SEL_CODE
    far_call_fault 13, 0x0C, 0x000C, .fc7r
.fc7r:
    check_fault 112, SEL_CODE
    check_arch_cs 113, SEL_CODE
    far_call_fault 13, 0x00, 0x0000, .fc8r
.fc8r:
    check_fault 114, SEL_CODE
    check_arch_cs 115, SEL_CODE

    ; Sentinels below the two CALL frame slots (ESP-4/ESP-8) must still
    ; hold their original values. 0x6FFE4..0x6FFFC are legitimately used by
    ; the hardware exception frame plus the handler's push eax/ebx/ecx.
    cmp dword [0x6FFF0], 0x00000000
    je .fc_s1
    fail 160
.fc_s1:
    cmp dword [0x6FFE0], 0x11223344
    je .fc_s5
    fail 164
.fc_s5:
    cmp dword [0x6FFD0], 0x13572468
    je .fc_s6
    fail 165
.fc_s6:
    ; Top slots must contain the exception frame (CS in slot ESP-8), never
    ; a CALL return frame (old CS would sit at ESP-4 = 0x6FFFC).
    cmp dword [0x6FFF8], SEL_CODE
    je .fc_s7
    fail 166
.fc_s7:
    cmp dword [0x6FFFC], 0xCAFEBABE
    jne .fc_s8
    fail 167
.fc_s8:

    ; 16-bit far CALL faults: no 2-byte slot written either. With ESP=0x7000
    ; the hardware exception frame puts EFLAGS at 0x6FFC, CS at 0x6FF8, EIP
    ; at 0x6FF4 and the error code at 0x6FF0; the handler's push eax/ebx/ecx
    ; use 0x6FEC..0x6FE4 (a 16-bit CALL frame would have written CS at
    ; 0x6FFC and EIP at 0x6FFE). Sentinels sit well below all of that.
    mov dword [0x6FEC0], 0x55667788
    mov dword [0x6FEC4], 0xA1B2C3D4
    far_call16_fault 13, 0x10, SEL_DATA, .fc16r
.fc16r:
    check_fault 121, SEL_CODE
    check_arch_cs 122, SEL_CODE
    cmp dword [0x6FEC0], 0x55667788
    je .fc16_s1
    fail 123
.fc16_s1:
    cmp dword [0x6FEC4], 0xA1B2C3D4
    je .fc16_s2
    fail 124
.fc16_s2:
    cmp dword [0x6FF8], SEL_CODE
    je .fc16_s3
    fail 125
.fc16_s3:
    cmp dword [0x6FFC], 0x00000008
    jne .fc16_s4
    fail 126
.fc16_s4:
    cmp dword [0x6FF0], 0x00000010
    je .fc16_s5
    fail 127
.fc16_s5:

    ; ======================================================================
    ; PM RETF faults: precise, ESP/CS/EIP unchanged
    ; ======================================================================
    retf_fault SEL_NP, 11, 0x28, .rf1r
.rf1r:
    check_fault 130, SEL_CODE
    check_arch_cs 131, SEL_CODE
    retf_fault SEL_CODE_NP, 11, 0x48, .rf2r
.rf2r:
    check_fault 132, SEL_CODE
    check_arch_cs 133, SEL_CODE
    retf_fault SEL_DATA, 13, 0x10, .rf3r
.rf3r:
    check_fault 134, SEL_CODE
    check_arch_cs 135, SEL_CODE
    retf_fault SEL_CODE3, 13, 0x18, .rf4r
.rf4r:
    check_fault 136, SEL_CODE
    check_arch_cs 137, SEL_CODE
    retf_fault SEL_CONF, 13, 0x50, .rf5r
.rf5r:
    check_fault 138, SEL_CODE
    check_arch_cs 139, SEL_CODE
    retf_fault 0x58, 13, 0x58, .rf6r
.rf6r:
    check_fault 140, SEL_CODE
    check_arch_cs 141, SEL_CODE
    retf_fault 0x000C, 13, 0x0C, .rf7r
.rf7r:
    check_fault 142, SEL_CODE
    check_arch_cs 143, SEL_CODE
    retf_fault 0x0000, 13, 0x00, .rf8r
.rf8r:
    check_fault 144, SEL_CODE
    check_arch_cs 145, SEL_CODE
    retf_fault SEL_CODE16, 13, 0x40, .rf9r
.rf9r:
    check_fault 146, SEL_CODE
    check_arch_cs 147, SEL_CODE
    retf_imm_fault SEL_NP, 11, 0x28, .rf10r
.rf10r:
    check_fault 148, SEL_CODE
    check_arch_cs 149, SEL_CODE

    ; ======================================================================
    ; PM RETF #SS(0): second frame slot crosses the SS limit
    ; ======================================================================
    mov dword [0x4FFC], 0x00000008
    mov dword [resume_eip], .ss_ret
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_vec], 12
    mov dword [exp_ecode], 0
    mov dword [exp_eip], .ss_insn
    mov ax, SEL_BASE
    mov ss, ax
    mov esp, 0x00000FFC
    mov ebp, esp
.ss_insn:
    retf
.ss_ret:
    cmp esp, ebp
    je .ss_1
    fail 150
.ss_1:
    mov ax, SEL_DATA
    mov ss, ax
    mov esp, 0x70000
    mov ebp, esp
    check_fault 151, SEL_CODE
    check_arch_cs 152, SEL_CODE

    ; ======================================================================
    ; FF /3 (far CALL r/m) stays #UD(0), no error code, no side effects
    ; ======================================================================
    mov esp, 0x70000
    mov ebp, esp
    mov eax, 0x11223344
    arm_fault .ud_insn, .ud_ret, 6, 0xEEEEEEEE
.ud_insn:
    db 0xFF, 0xD8
    jmp .ud_bad
.ud_ret:
    check_fault 153, SEL_CODE
    ; cmp eax before check_arch_cs, which uses AX (mov ax, cs) as scratch.
    cmp eax, 0x11223344
    je .ud_1
    fail 155
.ud_1:
    check_arch_cs 154, SEL_CODE
    jmp .leave_pm
.ud_bad:
    fail 156

    ; ======================================================================
    ; Leave PM with IOPL/NT set; leave_pm_f must clear bits 15:12 and high16
    ; ======================================================================
.leave_pm:
    mov esp, 0x70000
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    mov eax, cr0
    and eax, 0xFFFFFFFE
    mov cr0, eax
[BITS 16]
    jmp 0x0000:rm_after

; ===========================================================================
; Protected-mode callees (BITS32 code unless noted)
; ===========================================================================
[BITS 32]
pm32_callee_cb:
    mov ax, cs
    cmp ax, SEL_CODE
    jne pm_bad_callee
    cmp esp, 0x0006FFF8
    jne pm_bad_callee
    cmp dword [esp], after_c32_cb
    jne pm_bad_callee
    cmp dword [esp+4], SEL_CODE
    jne pm_bad_callee
    mov ebx, 0x1111AAAA
    retf

pm32_callee_ca:
    mov ax, cs
    cmp ax, SEL_CODE
    jne pm_bad_callee
    cmp esp, 0x0006FFF0
    jne pm_bad_callee
    cmp dword [esp], after_c32_ca
    jne pm_bad_callee
    cmp dword [esp+4], SEL_CODE
    jne pm_bad_callee
    cmp dword [esp+8], 0x33334444
    jne pm_bad_callee
    cmp dword [esp+12], 0x11112222
    jne pm_bad_callee
    mov ebx, 0x2222BBBB
    retf 8

pm32_callee_retf16:
    mov ax, cs
    cmp ax, SEL_CODE
    jne pm_bad_callee
    cmp esp, 0x00006FFC
    jne pm_bad_callee
    cmp word [esp], after_c66cb
    jne pm_bad_callee
    cmp word [esp+2], SEL_CODE
    jne pm_bad_callee
    mov ebx, 0x77771001
    db 0x66, 0xCB

pm32_callee_ca16:
    mov ax, cs
    cmp ax, SEL_CODE
    jne pm_bad_callee
    cmp esp, 0x00006FF8
    jne pm_bad_callee
    cmp word [esp], after_c66ca
    jne pm_bad_callee
    cmp word [esp+2], SEL_CODE
    jne pm_bad_callee
    cmp word [esp+4], 0xBBBB
    jne pm_bad_callee
    cmp word [esp+6], 0xAAAA
    jne pm_bad_callee
    mov ebx, 0x77771002
    db 0x66, 0xCA, 0x04, 0x00

pm_bad_callee:
    fail 50

; ===========================================================================
; 16-bit protected-mode callees (DB=0 segment sel 0x40)
; ===========================================================================
[BITS 16]
pm16_callee_cb:
    mov ax, cs
    cmp ax, SEL_CODE16
    jne pm_bad_callee
    mov eax, esp
    cmp eax, 0x00006FFC
    jne pm_bad_callee
    a32 cmp word [esp], after_c16_cb
    jne pm_bad_callee
    a32 cmp word [esp+2], SEL_CODE
    jne pm_bad_callee
    mov ebx, 0x3333CCCC
    retf

pm16_callee_ca:
    mov ax, cs
    cmp ax, SEL_CODE16
    jne pm_bad_callee
    mov eax, esp
    cmp eax, 0x00006FF8
    jne pm_bad_callee
    a32 cmp word [esp], after_c16_ca
    jne pm_bad_callee
    a32 cmp word [esp+2], SEL_CODE
    jne pm_bad_callee
    a32 cmp word [esp+4], 0xBBBB
    jne pm_bad_callee
    a32 cmp word [esp+6], 0xAAAA
    jne pm_bad_callee
    mov ebx, 0x4444DDDD
    retf 4

pm16_db0_callee:
    mov ax, cs
    cmp ax, SEL_CODE16
    jne pm_bad_callee
    mov eax, esp
    cmp eax, 0x0006FFF8
    jne pm_bad_callee
    a32 cmp dword [esp], after_db0
    jne pm_bad_callee
    a32 cmp dword [esp+4], SEL_CODE
    jne pm_bad_callee
    mov ebx, 0x77771003
    db 0x66, 0xCB

; ===========================================================================
; Real-mode callees (called through segment 0x0100, base 0x1000)
; ===========================================================================
rc16_cb:
    mov ax, cs
    cmp ax, 0x0100
    jne rm_callee_bad
    mov bp, sp
    cmp bp, 0x8FFC
    jne rm_callee_bad
    cmp word [bp+2], 0x0000
    jne rm_callee_bad
    cmp word [bp], after_rc16_cb
    jne rm_callee_bad
    mov ebx, 0x66660001
    retf

rc16_cb4:
    mov ax, cs
    cmp ax, 0x0100
    jne rm_callee_bad
    mov bp, sp
    cmp bp, 0x8FF8
    jne rm_callee_bad
    cmp word [bp+2], 0x0000
    jne rm_callee_bad
    cmp word [bp], after_rc16_cb4
    jne rm_callee_bad
    cmp word [bp+4], 0x2222
    jne rm_callee_bad
    cmp word [bp+6], 0x1111
    jne rm_callee_bad
    mov ebx, 0x66660002
    retf 4

rc32_cb:
    mov ax, cs
    test ax, ax
    jnz rm_callee_bad
    mov eax, esp
    cmp eax, 0x00008FF8
    jne rm_callee_bad
    a32 mov eax, [esp]
    cmp eax, after_rc32_cb
    jne rm_callee_bad
    a32 cmp dword [esp+4], 0
    jne rm_callee_bad
    mov ebx, 0x66660003
    db 0x66, 0xCB

rc32_ca:
    mov ax, cs
    test ax, ax
    jnz rm_callee_bad
    mov eax, esp
    cmp eax, 0x00008FF0
    jne rm_callee_bad
    a32 mov eax, [esp]
    cmp eax, after_rc32_ca
    jne rm_callee_bad
    a32 cmp dword [esp+4], 0
    jne rm_callee_bad
    a32 cmp dword [esp+8], 0x33334444
    jne rm_callee_bad
    a32 cmp dword [esp+12], 0x11112222
    jne rm_callee_bad
    mov ebx, 0x66660004
    db 0x66, 0xCA, 0x08, 0x00

rm_callee_bad:
    fail 45

; ===========================================================================
; Return to real mode, verify flags state, then terminal real-mode far CALL #SS
; ===========================================================================
rm_after:
    nop
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x9000
    mov eax, 0xFFFFFFFF
    push eax
    popfd
    pushfd
    pop eax
    cmp eax, 0x00000FD7
    je .rm2_a
    fail 160
.rm2_a:
    ; Sentinels around the target physical stack slots 0xFFFF and 0x10000.
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov byte [0xFFFF], 0x5A
    mov ax, 0x1000
    mov es, ax
    mov byte [es:0], 0xA5
    xor ax, ax
    mov es, ax
    mov dword [0x0F00], rm_ss_fault
    mov eax, 0x5A5A1234
    mov esp, 1
rm_ss_fault:
    db 0x9A
    dw 0x0000
    dw 0x0000
rm_sink:
    hlt
.rm2_bad:
    fail 161

; ===========================================================================
; Exception handlers (ring 0)
; ===========================================================================
[BITS 32]
exc_gp:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_ecode], ecx
    mov ecx, [esp+16]
    mov [obs_eip], ecx
    mov ecx, [esp+20]
    mov [obs_cs], ecx
    mov ecx, [esp+24]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 13
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

exc_np:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_ecode], ecx
    mov ecx, [esp+16]
    mov [obs_eip], ecx
    mov ecx, [esp+20]
    mov [obs_cs], ecx
    mov ecx, [esp+24]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 11
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

exc_ss:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_ecode], ecx
    mov ecx, [esp+16]
    mov [obs_eip], ecx
    mov ecx, [esp+20]
    mov [obs_cs], ecx
    mov ecx, [esp+24]
    mov [obs_eflags], ecx
    mov dword [obs_vec], 12
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+16], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

exc_ud:
    push eax
    push ebx
    push ecx
    mov ax, ds
    mov bx, ax
    mov ax, SEL_DATA
    mov ds, ax
    mov ecx, [esp+12]
    mov [obs_eip], ecx
    mov ecx, [esp+16]
    mov [obs_cs], ecx
    mov ecx, [esp+20]
    mov [obs_eflags], ecx
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_vec], 6
    inc dword [obs_count]
    mov ecx, [resume_eip]
    mov [esp+12], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    iretd

int80_handler:
    mov dword [obs_vec], 0x80
    mov ebx, 0x8080ABCD
    iretd

; Failure landing pads (both operand sizes reach the same HLT).
halt:
    hlt
    jmp near halt

; ===========================================================================
; Phase 2: #DF delivery tests. The TB resets the core after phase 1 and
; patches the FFFF0 reset trampoline to jump here (offset published at 0x0BE0).
;   Scenario A : hardware #NP(0x28) with IDT[11] absent -> #DF(0) caught via
;                IDT[8], frame + EFLAGS checks, handler redirects EIP and
;                IRETDs back to df_resume_a; core continues.
;   Scenario C1: software INT 0x80 with IDT[0x80] absent -> #NP (sync, ext=0)
;                caught through IDT[11] with error code (0x80<<3)|2 = 0x402.
;                (Batch 4A contract 3.3: a not-present gate is #NP(gatecode).)
;   Scenario C2: same bad INT with IDT[11] also absent -> the derived #NP
;                delivery fails -> one #DF(0) via IDT[8], saved EIP = the INT
;                instruction; recovers.
;   Scenario B : hardware #NP(0x28) with IDT[11] AND IDT[8] absent -> the
;                failed #DF delivery terminates the core (df_halt_q=1).
; ===========================================================================
[BITS 16]
df_phase2:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x9000
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:df_pm_entry

[BITS 32]
df_pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00070000
    mov dword [obs_count], 0
    mov dword [obs_vec], 0
    mov dword [obs_ecode], 0
    mov dword [obs_eip], 0
    mov dword [df_seen_count], 0
    mov dword [df_seen_ecode], 0xFFFFFFFF
    mov dword [df_seen_eip], 0
    mov dword [df_seen_cs], 0
    mov dword [df_seen_eflags], 0
    mov dword [df_seen_curflags], 0xFFFFFFFF

    ; Save original IDT gates that are temporarily disabled (base-register forms).
    mov esi, idt + 11*8
    mov eax, [esi]
    mov edi, idt11_save
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax
    mov esi, idt + 13*8
    mov eax, [esi]
    mov edi, idt13_save
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax
    mov esi, idt + 0x80*8
    mov eax, [esi]
    mov edi, idt80_save
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax

    ; ---- Scenario A ----
    mov dword [idt + 11*8], 0
    mov dword [idt + 11*8 + 4], 0
    mov dword [exp_eip], df_call_a
    mov dword [df_recover_eip], df_resume_a
    mov eax, 0x00007302
    push eax
    popfd
df_call_a:
    db 0x9A
    dd df_callee_never
    dw SEL_NP
    fail 100
df_resume_a:
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .a1
    fail 101
.a1:
    mov ax, cs
    cmp ax, SEL_CODE
    je .a2
    fail 102
.a2:
    mov eax, esp
    cmp eax, 0x00070000
    je .a3
    fail 103
.a3:
    cmp dword [df_seen_count], 1
    je .a4
    fail 104
.a4:
    cmp dword [df_seen_ecode], 0
    je .a5
    fail 105
.a5:
    cmp dword [df_seen_eip], df_call_a
    je .a6
    fail 106
.a6:
    cmp dword [df_seen_cs], SEL_CODE
    je .a7
    fail 107
.a7:
    cmp dword [df_seen_eflags], 0x00007302
    je .a8
    fail 108
.a8:
    test dword [df_seen_curflags], 0x00004300
    jz .a9
    fail 109
.a9:
    mov esi, idt11_save
    mov edi, idt + 11*8
    mov eax, [esi]
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax
    mov dword [0x0BF0], 0xDF00000A

    ; ---- Scenario C1 ----
    mov dword [idt + 0x80*8], 0
    mov dword [idt + 0x80*8 + 4], 0
    mov dword [resume_eip], df_c1_after
    mov dword [obs_count], 0
    mov dword [obs_vec], 0
df_c1_int:
    int 0x80
df_c1_after:
    nop
    cmp dword [obs_vec], 11
    je .c1a
    fail 110
.c1a:
    cmp dword [obs_count], 1
    je .c1b
    fail 111
.c1b:
    cmp dword [obs_ecode], 0x00000402
    je .c1c
    fail 112
.c1c:
    cmp dword [obs_eip], df_c1_int
    je .c1d
    fail 113
.c1d:
    cmp dword [obs_cs], SEL_CODE
    je .c1e
    fail 114
.c1e:
    mov eax, esp
    cmp eax, 0x00070000
    je .c1f
    fail 115
.c1f:
    mov dword [0x0BF4], 0xDF00000B

    ; ---- Scenario C2 ----
    mov dword [idt + 11*8], 0
    mov dword [idt + 11*8 + 4], 0
    mov dword [df_seen_count], 0
    mov dword [df_seen_ecode], 0xFFFFFFFF
    mov dword [df_seen_eip], 0
    mov dword [df_seen_eflags], 0
    mov dword [df_seen_curflags], 0xFFFFFFFF
    mov dword [obs_count], 0
    mov dword [exp_eip], df_c2_int
    mov dword [df_recover_eip], df_resume_c2
    mov eax, 0x00007302
    push eax
    popfd
df_c2_int:
    int 0x80
    fail 116
df_resume_c2:
    pushfd
    pop eax
    cmp eax, 0x00000002
    je .c2a
    fail 117
.c2a:
    mov ax, cs
    cmp ax, SEL_CODE
    je .c2b
    fail 118
.c2b:
    mov eax, esp
    cmp eax, 0x00070000
    je .c2c
    fail 119
.c2c:
    cmp dword [df_seen_count], 1
    je .c2d
    fail 120
.c2d:
    cmp dword [df_seen_ecode], 0
    je .c2e
    fail 121
.c2e:
    cmp dword [df_seen_eip], df_c2_int
    je .c2f
    fail 122
.c2f:
    cmp dword [df_seen_eflags], 0x00007302
    je .c2g
    fail 123
.c2g:
    test dword [df_seen_curflags], 0x00004300
    jz .c2h
    fail 124
.c2h:
    cmp dword [obs_count], 0
    je .c2i
    fail 125
.c2i:
    mov dword [0x0BF8], 0xDF00000C

    ; Restore the original IDT gates.
    mov esi, idt13_save
    mov edi, idt + 13*8
    mov eax, [esi]
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax
    mov esi, idt80_save
    mov edi, idt + 0x80*8
    mov eax, [esi]
    mov [edi], eax
    mov eax, [esi + 4]
    mov [edi + 4], eax

    ; ---- Scenario B: terminal #DF (IDT[11] and IDT[8] both absent) ----
    mov dword [idt + 11*8], 0
    mov dword [idt + 11*8 + 4], 0
    mov dword [idt + 8*8], 0
    mov dword [idt + 8*8 + 4], 0
    mov dword [0x0006FFF0], 0xA5A5A5A5
    mov dword [0x0006FFF4], 0xA5A5A5A5
    mov dword [0x0006FFF8], 0xA5A5A5A5
    mov dword [0x0006FFFC], 0xA5A5A5A5
    mov dword [exp_eip], df_call_b
    mov eax, 0xDFDF0002
    mov esp, 0x00070000
df_call_b:
    db 0x9A
    dd df_callee_never
    dw SEL_NP
    fail 126

df_callee_never:
    fail 127

; ---------------------------------------------------------------------------
; #DF handler (IDT[8], 32-bit interrupt gate 0x8E, ring0 flat code segment).
; Entry frame at ESP: [esp]=error code 0, [esp+4]=EIP, [esp+8]=CS,
; [esp+12]=EFLAGS. Records the frame, writes fixed frame/registers to zero
; and IRETDs to [df_recover_eip] with EFLAGS=2.
; ---------------------------------------------------------------------------
exc_df:
    mov eax, esp
    cmp eax, 0x0006FFF0
    je .h0
    fail 80
.h0:
    push eax
    push ebx
    push ecx
    push edx
    pushfd
    pop edx
    mov [df_seen_curflags], edx
    mov eax, [esp+16]
    mov esi, df_seen_ecode
    mov [esi], eax
    mov eax, [esp+20]
    mov esi, df_seen_eip
    mov [esi], eax
    mov eax, [esp+24]
    mov esi, df_seen_cs
    mov [esi], eax
    mov eax, [esp+28]
    mov esi, df_seen_eflags
    mov [esi], eax
    inc dword [df_seen_count]
    cmp dword [df_seen_ecode], 0
    je .h1
    fail 81
.h1:
    mov esi, exp_eip
    mov eax, [esi]
    cmp [df_seen_eip], eax
    je .h2
    fail 82
.h2:
    cmp dword [df_seen_cs], SEL_CODE
    je .h3
    fail 83
.h3:
    cmp dword [df_seen_eflags], 0x00007302
    je .h4
    fail 84
.h4:
    test dword [df_seen_curflags], 0x00004300
    jz .h5
    fail 85
.h5:
    mov esi, df_recover_eip
    mov eax, [esi]
    mov [esp+20], eax
    mov dword [esp+28], 0x00000002
    pop edx
    pop ecx
    pop ebx
    pop eax
    add esp, 4
    iretd

; ===========================================================================
; GDT / IDT and data
; ===========================================================================
%macro gate 2
    dw (%2), 0x0008, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0 0x00 null
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 flat ring0 P S non-conforming
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 flat ring0 RW
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 flat DPL3
    dq 0x00CF90000000FFFF      ; 4 0x20 data32 flat ring0 RO
    dq 0x00CF12000000FFFF      ; 5 0x28 data32 flat present=0
    dq 0x00CFF2000000FFFF      ; 6 0x30 data32 flat DPL3
    dq 0x0040920040000FFF      ; 7 0x38 data32 base 0x4000 limit 0x0FFF
    dq 0x008F9A000000FFFF      ; 8 0x40 code16 flat ring0 DB=0
    dq 0x00CF1A000000FFFF      ; 9 0x48 code32 flat ring0 present=0
    dq 0x00CF9E000000FFFF      ; 10 0x50 code32 conforming readable ring0
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 3 dq 0
    times 3 dq 0
    gate 0x8E, exc_ud
    dq 0
    gate 0x8E, exc_df
    times 2 dq 0
    gate 0x8E, exc_np
    gate 0x8E, exc_ss
    gate 0x8E, exc_gp
    times (0x80 - 14) dq 0
    gate 0x8F, int80_handler
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

resume_eip:  dd 0
exp_eip:     dd 0
exp_vec:     dd 0
exp_ecode:   dd 0
obs_eip:     dd 0
obs_cs:      dd 0
obs_eflags:  dd 0
obs_ecode:   dd 0
obs_vec:     dd 0
obs_count:   dd 0
df_recover_eip:   dd 0
df_seen_count:    dd 0
df_seen_ecode:    dd 0
df_seen_eip:      dd 0
df_seen_cs:       dd 0
df_seen_eflags:   dd 0
df_seen_curflags: dd 0
idt11_save:       dd 0, 0
idt13_save:       dd 0, 0
idt80_save:       dd 0, 0
