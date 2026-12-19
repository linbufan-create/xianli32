; batch2_neg.asm -- negative and fault-ordering tests for ISA gap batch 2.
; Runs in 32-bit ring-0 protected mode with flat GDT/IDT. Every fault case
; records vector, error code, saved EIP and saved EFLAGS through the IDT
; handlers, resumes after the faulting instruction, and verifies that all
; general registers, flags and memory sentinels are unchanged. Covers:
;   - illegal LOCK encodings/forms (#UD before any memory side effect)
;   - CMPXCHG8B register/wrong-/reg forms (#UD)
;   - LSS/LFS/LGS register forms, LSS ESP, null/OOB/non-present/RO/DPL faults
;   - INS/OUTS segment-limit checks (#GP before any I/O or register update)
; plus a few positive FS/GS/LSS/LFS/LGS checks in protected mode.
; Success: EAX=0x600DB002 then HLT. Failure: EAX=0xBAD10000+code.
; ASCII only. All code/data stay below physical 0x8000 (stack at 0x80000).
[BITS 16]

%define SEL_CODE   0x08
%define SEL_DATA   0x10
%define SEL_RO     0x20
%define SEL_NP     0x28
%define SEL_DATA3  0x30
%define SEL_BASE   0x38
%define SEL_OOB    0x48

%macro fail 1
    mov eax, 0xBAD10000 + (%1)
    jmp halt
%endmacro

; Set known EFLAGS: bit1=1, PF=1, ZF=1, everything else 0 (0x00000046).
%macro arm 1
    mov dword [resume_eip], %1
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_eflags], 0
    push dword 0x046
    popfd
%endmacro

; Check that exactly one fault was taken with the given vector, error code,
; saved EIP, and saved/restored EFLAGS low bits == 0x044.
%macro expect_fault 4
    push ecx
    push edx
    cmp dword [obs_count], 1
    jne %%bad
    mov ecx, [obs_vec]
    cmp ecx, %1
    jne %%bad
    mov ecx, [obs_ecode]
    cmp ecx, %2
    jne %%bad
    mov ecx, [obs_eip]
    cmp ecx, %3
    jne %%bad
    mov ecx, [obs_eflags]
    and ecx, 0xCD5
    cmp ecx, 0x044
    jne %%bad
    pushfd
    pop edx
    and edx, 0xCD5
    cmp edx, 0x044
    jne %%bad
    pop edx
    pop ecx
    jmp %%ok
%%bad:
    pop edx
    pop ecx
    fail %4
%%ok:
%endmacro

%macro set_regs 0
    mov eax, 0x11223344
    mov ebx, 0x55667788
    mov ecx, 0x99AABBCC
    mov edx, 0xDDEEFF00
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
%endmacro

%macro chk_regs 1
    cmp eax, 0x11223344
    je %%r1
    fail %1
%%r1:
    cmp ebx, 0x55667788
    je %%r2
    fail (%1)+1
%%r2:
    cmp ecx, 0x99AABBCC
    je %%r3
    fail (%1)+2
%%r3:
    cmp edx, 0xDDEEFF00
    je %%r4
    fail (%1)+3
%%r4:
    cmp esi, 0x01020304
    je %%r5
    fail (%1)+4
%%r5:
    cmp edi, 0x05060708
    je %%r6
    fail (%1)+5
%%r6:
    cmp ebp, 0x0A0B0C0D
    je %%r7
    fail (%1)+6
%%r7:
%endmacro

%macro chk_reg 3
    cmp %1, %2
    je %%ok
    fail %3
%%ok:
%endmacro

%macro chk_mem_d 3
    cmp dword [%1], %2
    je %%ok
    fail %3
%%ok:
%endmacro

%macro chk_ss 1
    push eax
    xor eax, eax
    mov ax, ss
    cmp eax, SEL_DATA
    je %%ok
    pop eax
    fail %1
%%ok:
    pop eax
%endmacro

%macro chk_fs 2
    push eax
    xor eax, eax
    mov ax, fs
    cmp eax, %1
    je %%ok
    pop eax
    fail %2
%%ok:
    pop eax
%endmacro

%macro chk_gs 2
    push eax
    xor eax, eax
    mov ax, gs
    cmp eax, %1
    je %%ok
    pop eax
    fail %2
%%ok:
    pop eax
%endmacro

%macro set_es 1
    push eax
    mov ax, %1
    mov es, ax
    pop eax
%endmacro

%macro set_ds 1
    push eax
    mov ax, %1
    mov ds, ax
    pop eax
%endmacro

%macro chk_ds 1
    push eax
    xor eax, eax
    mov ax, ds
    cmp eax, SEL_DATA
    je %%ok
    pop eax
    fail %1
%%ok:
    pop eax
%endmacro

%macro chk_flags 1
    pushfd
    pop eax
    and eax, 0xCD5
    cmp eax, 0x044
    je %%ok
    fail %1
%%ok:
    mov eax, 0x11223344
%endmacro

[ORG 0x1000]
start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword SEL_CODE:pm_entry

[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00080000

    ; ---- Positive: FS/GS push/pop (32-bit operand size) ----
    xor eax, eax
    push fs
    pop eax
    chk_reg eax, 0x00000010, 1
    xor ebx, ebx
    push gs
    pop ebx
    chk_reg ebx, 0x00000010, 2
    ; ---- Positive: FS/GS push/pop (16-bit operand size) ----
    ; NASM drops the 66 prefix on "push word fs/gs", so encode explicitly.
    xor eax, eax
    db 0x66, 0x0F, 0xA0
    pop ax
    chk_reg eax, 0x00000010, 3
    mov ax, 0
    mov fs, ax
    mov gs, ax
    push word 0x0010
    db 0x66, 0x0F, 0xA1
    push word 0x0010
    db 0x66, 0x0F, 0xA9
    chk_fs SEL_DATA, 4
    chk_gs SEL_DATA, 5
    ; ---- Positive: LSS/LFS/LGS good loads and FS null selector ----
    mov eax, 0x11223344
    mov ebx, 0
    mov esi, 0
    push dword 0x046
    popfd
    lss ebx, [rec_good]
    chk_reg ebx, 0x01020304, 6
    chk_ss 7
    chk_flags 8
    lgs esi, [rec_good]
    chk_reg esi, 0x01020304, 9
    chk_gs SEL_DATA, 10
    chk_flags 11
    mov ebx, 0
    lfs ebx, [rec_null]
    chk_reg ebx, 0x0000BEEF, 12
    chk_fs 0x0000, 13
    chk_flags 14
    set_es SEL_DATA
    chk_fs 0x0000, 15
    set_ds SEL_DATA
    mov ax, SEL_DATA
    mov fs, ax
    mov gs, ax
    mov es, ax
    chk_fs SEL_DATA, 16

    ; =====================================================================
    ; Audit hotfix-directed tests: D1 (8C widths), D2/O2 (SMSW/LMSW),
    ; O1 (SS load rules).
    ; =====================================================================
    ; ---- D1: MOV r/m16,Sreg register destinations ----
    mov ax, SEL_BASE
    mov fs, ax                 ; FS = 0x38 (distinct from DS/ES/SS/GS=0x10)
    mov eax, 0x11223344
    mov eax, fs                ; 32-bit register form: zero-extend selector
    chk_reg eax, 0x00000038, 490
    mov ebx, 0x11223344
    mov bx, fs                 ; 16-bit register form: preserve upper half
    chk_reg ebx, 0x11220038, 491
    mov ecx, 0xDEADBEEF
    mov cx, gs
    chk_reg ecx, 0xDEAD0010, 492
    mov edx, 0xCAFEBABE
    mov edx, cs
    chk_reg edx, 0x00000008, 493
    mov esi, 0x01020304
    mov esi, ds
    chk_reg esi, 0x00000010, 494
    mov edi, 0x05060708
    mov edi, ss
    chk_reg edi, 0x00000010, 495
    mov ebp, 0x0A0B0C0D
    mov bp, es
    chk_reg ebp, 0x0A0B0010, 496
    ; memory destination: always exactly 2 bytes, regardless of 66 prefix
    mov dword [sreg_slot], 0xAABBCCDD
    mov dword [sreg_slot+4], 0x11223344
    mov [sreg_slot], fs
    mov [sreg_slot+4], gs
    chk_mem_d sreg_slot, 0xAABB0038, 497
    chk_mem_d sreg_slot+4, 0x11220010, 498
    mov dword [sreg_slot], 0xAABBCCDD
    db 0x66, 0x8C, 0x24, 0x25
    dd sreg_slot              ; mov [sreg_slot], fs with 66 prefix
    chk_mem_d sreg_slot, 0xAABB0038, 499
    mov ax, SEL_DATA
    mov fs, ax
    chk_fs SEL_DATA, 500

    ; ---- D2/O2: SMSW/LMSW bit-exact behavior ----
    ; CR0 reads as 0x6000xxxx (CD/NW high bits set, ET=0x10): LMSW only
    ; writes bits 3:1 and can set PE, so bits 31:16 and 15:4 must survive.
    mov eax, cr0
    mov [cr0_full], eax
    and eax, 0xFFFF0000
    cmp eax, 0x60000000
    je d2hi_ok
    fail 500
d2hi_ok:
    mov eax, cr0
    movzx eax, ax
    mov [cr0_shadow], eax
    ; SMSW r32: zero-extends the low 16 bits of CR0
    mov edx, 0xDEADBEEF
    smsw edx
    cmp edx, [cr0_shadow]
    je d2a_ok
    fail 501
d2a_ok:
    ; SMSW r16: preserves the upper half of the register
    mov ebx, 0x11223344
    smsw bx
    mov ecx, ebx
    and ecx, 0xFFFF0000
    cmp ecx, 0x11220000
    je d2b_ok
    fail 502
d2b_ok:
    push eax
    mov ax, [cr0_shadow]
    cmp bx, ax
    pop eax
    je d2c_ok
    fail 503
d2c_ok:
    ; SMSW m16: writes exactly 2 bytes, upper bytes untouched
    mov dword [cr0_mem], 0xAABBCCDD
    smsw word [cr0_mem]
    mov eax, [cr0_shadow]
    or eax, 0xAABB0000
    cmp [cr0_mem], eax
    je d2d_ok
    fail 504
d2d_ok:
    ; LMSW 0x000F -> bits 3:1 = 111, PE stays set, bits 15:4 unchanged,
    ; bits 31:16 preserved (full CR0 = 0x6000xxxx, not 0x0000xxxx).
    mov ebx, [cr0_shadow]
    and ebx, 0xFFF0
    or ebx, 0x000F
    mov edx, [cr0_full]
    and edx, 0xFFFF0000
    or edx, ebx
    mov ecx, 0xFFFF000F
    lmsw cx
    mov eax, cr0
    cmp eax, edx
    je d2e_ok
    fail 505
d2e_ok:
    ; LMSW 0x0000 -> bits 3:1 cleared, PE cannot be cleared, high preserved
    mov ebx, [cr0_shadow]
    and ebx, 0xFFF0
    or ebx, 0x0001
    mov edx, [cr0_full]
    and edx, 0xFFFF0000
    or edx, ebx
    xor ecx, ecx
    lmsw cx
    mov eax, cr0
    cmp eax, edx
    je d2f_ok
    fail 506
d2f_ok:
    ; LMSW m16 0x0006 -> bits 3:1 = 011, PE stays set, bits 15:4 unchanged,
    ; bits 31:16 preserved (0x60000017-style full value).
    mov edx, [cr0_full]
    and edx, 0xFFFF0000
    mov ebx, [cr0_shadow]
    and ebx, 0xFFF0
    or ebx, 0x0007
    or edx, ebx
    lmsw word [lmsw_val]
    mov eax, cr0
    cmp eax, edx
    je d2g_ok
    fail 507
d2g_ok:
    ; O2 directed contract values: LMSW 0x000D -> CR0 = 0x6000001D exactly
    ; (bits 31:16 preserved, bits 15:4 preserved, TS/EM/PE set).
    mov cx, 0x000D
    lmsw cx
    mov eax, cr0
    cmp eax, 0x6000001D
    je d2i_ok
    fail 540
d2i_ok:
    ; LMSW 0x0002 -> 0x60000013 (MP set, PE sticky, high bits kept).
    mov cx, 0x0002
    lmsw cx
    mov eax, cr0
    cmp eax, 0x60000013
    je d2j_ok
    fail 541
d2j_ok:
    ; restore CR0 and confirm the full 32-bit value
    mov eax, [cr0_full]
    mov cr0, eax
    mov edx, cr0
    cmp edx, eax
    je d2h_ok
    fail 508
d2h_ok:

    ; ---- O1: SS load rules ----
    ; expand-down writable data segment (selector 0x40) is accepted
    mov ax, 0x0040
    mov ss, ax
    xor eax, eax
    mov ax, ss
    chk_reg eax, 0x00000040, 510
    lss ebx, [rec_exp]
    chk_reg ebx, 0x12345678, 511
    xor eax, eax
    mov ax, ss
    chk_reg eax, 0x00000040, 512
    mov ax, SEL_DATA
    mov ss, ax
    chk_ss 513
    ; MOV SS with present read-only data -> #GP(0x20), SS/regs unchanged
    set_regs
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_eflags], 0
    mov dword [resume_eip], s13.rs
    mov ax, SEL_RO            ; EAX = 0x11220020
    push dword 0x046
    popfd
s13:
.f:
    mov ss, ax
.rs:
    expect_fault 13, 0x20, s13.f, 519
    chk_reg eax, 0x11220020, 514
    chk_reg ebx, 0x55667788, 515
    chk_reg esi, 0x01020304, 516
    chk_reg edi, 0x05060708, 517
    chk_ss 518

    ; =====================================================================
    ; LOCK illegal encodings / forms. All must #UD(0) with no change.
    ; =====================================================================
    ; L1: F0 90 lock nop
    set_regs
    arm t1.rs
t1:
.f:
    db 0xF0, 0x90
.rs:
    expect_fault 6, 0xEEEEEEEE, t1.f, 19
    chk_regs 10

    ; L2: F0 89 D8 lock mov eax, ebx (register form, not lockable)
    set_regs
    arm t2.rs
t2:
.f:
    db 0xF0, 0x89, 0xD8
.rs:
    expect_fault 6, 0xEEEEEEEE, t2.f, 29
    chk_regs 20

    ; L3: F0 8B 05 lock mov eax, [neg_d] (MOV is not lockable)
    set_regs
    arm t3.rs
t3:
.f:
    db 0xF0, 0x8B, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t3.f, 39
    chk_regs 30
    chk_mem_d neg_d, 0xA5A5A5A5, 37

    ; L4: F0 89 05 lock mov [neg_d], eax (memory destination still not lockable)
    set_regs
    arm t4.rs
t4:
.f:
    db 0xF0, 0x89, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t4.f, 49
    chk_regs 40
    chk_mem_d neg_d, 0xA5A5A5A5, 47

    ; L5: F0 C7 05 lock mov dword [neg_d], imm32
    set_regs
    arm t5.rs
t5:
.f:
    db 0xF0, 0xC7, 0x05
    dd neg_d
    dd 0x12345678
.rs:
    expect_fault 6, 0xEEEEEEEE, t5.f, 59
    chk_regs 50
    chk_mem_d neg_d, 0xA5A5A5A5, 57

    ; L6: F0 8C 1D lock mov [neg_d], ds
    set_regs
    arm t6.rs
t6:
.f:
    db 0xF0, 0x8C, 0x1D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t6.f, 69
    chk_regs 60
    chk_mem_d neg_d, 0xA5A5A5A5, 67

    ; L7: F0 8E 1D lock mov ds, [neg_d]
    set_regs
    arm t7.rs
t7:
.f:
    db 0xF0, 0x8E, 0x1D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t7.f, 79
    chk_regs 70
    chk_mem_d neg_d, 0xA5A5A5A5, 77

    ; L8: F0 8D 05 lock lea eax, [neg_d]
    set_regs
    arm t8.rs
t8:
.f:
    db 0xF0, 0x8D, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t8.f, 89
    chk_regs 80

    ; L9: F0 93 lock xchg eax, ebx (register XCHG not lockable)
    set_regs
    arm t9.rs
t9:
.f:
    db 0xF0, 0x93
.rs:
    expect_fault 6, 0xEEEEEEEE, t9.f, 99
    chk_regs 90

    ; L10: F0 01 D8 lock add eax, ebx (register destination)
    set_regs
    arm t10.rs
t10:
.f:
    db 0xF0, 0x01, 0xD8
.rs:
    expect_fault 6, 0xEEEEEEEE, t10.f, 109
    chk_regs 100

    ; L11: F0 11 D8 lock adc eax, ebx (register destination)
    set_regs
    arm t11.rs
t11:
.f:
    db 0xF0, 0x11, 0xD8
.rs:
    expect_fault 6, 0xEEEEEEEE, t11.f, 119
    chk_regs 110

    ; L12: F0 39 05 lock cmp [neg_d], eax (CMP is not lockable)
    set_regs
    arm t12.rs
t12:
.f:
    db 0xF0, 0x39, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t12.f, 129
    chk_regs 120
    chk_mem_d neg_d, 0xA5A5A5A5, 127

    ; L13: F0 85 05 lock test [neg_d], eax (TEST is not lockable)
    set_regs
    arm t13.rs
t13:
.f:
    db 0xF0, 0x85, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t13.f, 139
    chk_regs 130
    chk_mem_d neg_d, 0xA5A5A5A5, 137

    ; L14: F0 0F C1 D8 lock xadd eax, ebx (register destination)
    set_regs
    arm t14.rs
t14:
.f:
    db 0xF0, 0x0F, 0xC1, 0xD8
.rs:
    expect_fault 6, 0xEEEEEEEE, t14.f, 149
    chk_regs 140

    ; L15: F0 0F C0 D8 lock xadd al, bl (register destination)
    set_regs
    arm t15.rs
t15:
.f:
    db 0xF0, 0x0F, 0xC0, 0xD8
.rs:
    expect_fault 6, 0xEEEEEEEE, t15.f, 159
    chk_regs 150

    ; L16: F0 0F B1 CB lock cmpxchg ebx, ecx (register destination)
    set_regs
    arm t16.rs
t16:
.f:
    db 0xF0, 0x0F, 0xB1, 0xCB
.rs:
    expect_fault 6, 0xEEEEEEEE, t16.f, 169
    chk_regs 160

    ; L17: F0 0F B0 CB lock cmpxchg bl, cl (register destination)
    set_regs
    arm t17.rs
t17:
.f:
    db 0xF0, 0x0F, 0xB0, 0xCB
.rs:
    expect_fault 6, 0xEEEEEEEE, t17.f, 179
    chk_regs 170

    ; L18: F0 0F A3 05 lock bt [neg_d], eax (BT read-only, not lockable)
    set_regs
    arm t18.rs
t18:
.f:
    db 0xF0, 0x0F, 0xA3, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t18.f, 189
    chk_regs 180
    chk_mem_d neg_d, 0xA5A5A5A5, 187

    ; L19: F0 0F BA 2D lock bts [neg_d], 1 (immediate bit-test not lockable)
    set_regs
    arm t19.rs
t19:
.f:
    db 0xF0, 0x0F, 0xBA, 0x2D
    dd neg_d
    db 0x01
.rs:
    expect_fault 6, 0xEEEEEEEE, t19.f, 199
    chk_regs 190
    chk_mem_d neg_d, 0xA5A5A5A5, 197

    ; L20: F0 0F BA 35 lock btr [neg_d], 2 (immediate form)
    set_regs
    arm t20.rs
t20:
.f:
    db 0xF0, 0x0F, 0xBA, 0x35
    dd neg_d
    db 0x02
.rs:
    expect_fault 6, 0xEEEEEEEE, t20.f, 209
    chk_regs 200
    chk_mem_d neg_d, 0xA5A5A5A5, 207

    ; L21: F0 0F BA 3D lock btc [neg_d], 3 (immediate form)
    set_regs
    arm t21.rs
t21:
.f:
    db 0xF0, 0x0F, 0xBA, 0x3D
    dd neg_d
    db 0x03
.rs:
    expect_fault 6, 0xEEEEEEEE, t21.f, 219
    chk_regs 210
    chk_mem_d neg_d, 0xA5A5A5A5, 217

    ; L22: F0 D1 25 lock shl dword [neg_d], 1 (shifts not lockable)
    set_regs
    arm t22.rs
t22:
.f:
    db 0xF0, 0xD1, 0x25
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t22.f, 229
    chk_regs 220
    chk_mem_d neg_d, 0xA5A5A5A5, 227

    ; L23: F0 D3 2D lock shr dword [neg_d], cl
    set_regs
    arm t23.rs
t23:
.f:
    db 0xF0, 0xD3, 0x2D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t23.f, 239
    chk_regs 230
    chk_mem_d neg_d, 0xA5A5A5A5, 237

    ; L24: F0 0F A4 05 lock shld dword [neg_d], eax, 1
    set_regs
    arm t24.rs
t24:
.f:
    db 0xF0, 0x0F, 0xA4, 0x05
    dd neg_d
    db 0x01
.rs:
    expect_fault 6, 0xEEEEEEEE, t24.f, 249
    chk_regs 240
    chk_mem_d neg_d, 0xA5A5A5A5, 247

    ; L25: F0 0F AD 0D lock shrd dword [neg_d], ecx, cl
    set_regs
    arm t25.rs
t25:
.f:
    db 0xF0, 0x0F, 0xAD, 0x0D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t25.f, 259
    chk_regs 250
    chk_mem_d neg_d, 0xA5A5A5A5, 257

    ; L26: F0 F7 25 lock mul dword [neg_d] (MUL not lockable)
    set_regs
    arm t26.rs
t26:
.f:
    db 0xF0, 0xF7, 0x25
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t26.f, 269
    chk_regs 260
    chk_mem_d neg_d, 0xA5A5A5A5, 267

    ; L27: F0 F7 2D lock imul dword [neg_d]
    set_regs
    arm t27.rs
t27:
.f:
    db 0xF0, 0xF7, 0x2D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t27.f, 279
    chk_regs 270
    chk_mem_d neg_d, 0xA5A5A5A5, 277

    ; L28: F0 F7 35 lock div dword [neg_d]
    set_regs
    arm t28.rs
t28:
.f:
    db 0xF0, 0xF7, 0x35
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t28.f, 289
    chk_regs 280
    chk_mem_d neg_d, 0xA5A5A5A5, 287

    ; L29: F0 F7 3D lock idiv dword [neg_d]
    set_regs
    arm t29.rs
t29:
.f:
    db 0xF0, 0xF7, 0x3D
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t29.f, 299
    chk_regs 290
    chk_mem_d neg_d, 0xA5A5A5A5, 297

    ; L30: F0 0F 94 05 lock setz byte [neg_b] (SETcc not lockable)
    set_regs
    arm t30.rs
t30:
.f:
    db 0xF0, 0x0F, 0x94, 0x05
    dd neg_b
.rs:
    expect_fault 6, 0xEEEEEEEE, t30.f, 309
    chk_regs 300
    cmp byte [neg_b], 0xA5
    je t30.bok
    fail 307
t30.bok:

    ; L31: F0 8F 05 lock pop dword [neg_d]
    set_regs
    arm t31.rs
t31:
.f:
    db 0xF0, 0x8F, 0x05
    dd neg_d
.rs:
    expect_fault 6, 0xEEEEEEEE, t31.f, 319
    chk_regs 310
    chk_mem_d neg_d, 0xA5A5A5A5, 317

    ; =====================================================================
    ; CMPXCHG8B illegal forms (all #UD, flags/memory unchanged).
    ; =====================================================================
    ; C1: 0F C7 C8 cmpxchg8b eax (register operand)
    set_regs
    arm c1.rs
c1:
.f:
    db 0x0F, 0xC7, 0xC8
.rs:
    expect_fault 6, 0xEEEEEEEE, c1.f, 329
    chk_regs 320

    ; C2: 0F C7 05 mem /0 (wrong /reg)
    set_regs
    arm c2.rs
c2:
.f:
    db 0x0F, 0xC7, 0x05
    dd neg_q
.rs:
    expect_fault 6, 0xEEEEEEEE, c2.f, 339
    chk_regs 330
    cmp dword [neg_q], 0x55667788
    jne c2.bad
    cmp dword [neg_q + 4], 0x11223344
    je c2.ok
c2.bad:
    fail 337
c2.ok:

    ; C3: 0F C7 35 mem /6 (wrong /reg)
    set_regs
    arm c3.rs
c3:
.f:
    db 0x0F, 0xC7, 0x35
    dd neg_q
.rs:
    expect_fault 6, 0xEEEEEEEE, c3.f, 349
    chk_regs 340
    cmp dword [neg_q], 0x55667788
    jne c3.bad
    cmp dword [neg_q + 4], 0x11223344
    je c3.ok
c3.bad:
    fail 347
c3.ok:

    ; C4: 0F C7 3D mem /7 (wrong /reg)
    set_regs
    arm c4.rs
c4:
.f:
    db 0x0F, 0xC7, 0x3D
    dd neg_q
.rs:
    expect_fault 6, 0xEEEEEEEE, c4.f, 359
    chk_regs 350
    cmp dword [neg_q], 0x55667788
    jne c4.bad
    cmp dword [neg_q + 4], 0x11223344
    je c4.ok
c4.bad:
    fail 357
c4.ok:

    ; C5: F0 0F C7 05 lock cmpxchg8b mem with wrong /0
    set_regs
    arm c5.rs
c5:
.f:
    db 0xF0, 0x0F, 0xC7, 0x05
    dd neg_q
.rs:
    expect_fault 6, 0xEEEEEEEE, c5.f, 369
    chk_regs 360
    cmp dword [neg_q], 0x55667788
    jne c5.bad
    cmp dword [neg_q + 4], 0x11223344
    je c5.ok
c5.bad:
    fail 367
c5.ok:

    ; C6..C9: LOCK BT/BTS/BTR/BTC r/m32,imm8 -> #UD (immediate-source
    ; bit-test forms are not lockable); memory and registers unchanged.
    set_regs
    arm c6.rs
c6:
.f:
    lock bt dword [neg_q], 5
.rs:
    expect_fault 6, 0xEEEEEEEE, c6.f, 617
    chk_regs 600
    cmp dword [neg_q], 0x55667788
    jne c6.bad
    cmp dword [neg_q+4], 0x11223344
    je c6.ok
c6.bad:
    fail 608
c6.ok:

    set_regs
    arm c7.rs
c7:
.f:
    lock bts dword [neg_q], 5
.rs:
    expect_fault 6, 0xEEEEEEEE, c7.f, 619
    chk_regs 610
    cmp dword [neg_q], 0x55667788
    jne c7.bad
    cmp dword [neg_q+4], 0x11223344
    je c7.ok
c7.bad:
    fail 618
c7.ok:

    set_regs
    arm c8.rs
c8:
.f:
    lock btr dword [neg_q], 5
.rs:
    expect_fault 6, 0xEEEEEEEE, c8.f, 629
    chk_regs 620
    cmp dword [neg_q], 0x55667788
    jne c8.bad
    cmp dword [neg_q+4], 0x11223344
    je c8.ok
c8.bad:
    fail 628
c8.ok:

    set_regs
    arm c9.rs
c9:
.f:
    lock btc dword [neg_q], 5
.rs:
    expect_fault 6, 0xEEEEEEEE, c9.f, 639
    chk_regs 630
    cmp dword [neg_q], 0x55667788
    jne c9.bad
    cmp dword [neg_q+4], 0x11223344
    je c9.ok
c9.bad:
    fail 638
c9.ok:

    ; =====================================================================
    ; LSS / LFS / LGS faults and illegal forms.
    ; =====================================================================
    ; S1: lss esp, [rec_null] (32-bit LSS to ESP is #UD)
    set_regs
    arm s1.rs
s1:
.f:
    lss esp, [rec_null]
.rs:
    expect_fault 6, 0xEEEEEEEE, s1.f, 379
    chk_regs 370
    chk_ss 377
    chk_reg  esp, 0x00080000, 378

    ; S2: lss eax, ebx (register operand #UD)
    set_regs
    arm s2.rs
s2:
.f:
    db 0x0F, 0xB2, 0xC3
.rs:
    expect_fault 6, 0xEEEEEEEE, s2.f, 389
    chk_regs 380

    ; S3: lfs eax, ebx (#UD)
    set_regs
    arm s3.rs
s3:
.f:
    db 0x0F, 0xB4, 0xC3
.rs:
    expect_fault 6, 0xEEEEEEEE, s3.f, 399
    chk_regs 390

    ; S4: lgs eax, ebx (#UD)
    set_regs
    arm s4.rs
s4:
.f:
    db 0x0F, 0xB5, 0xC3
.rs:
    expect_fault 6, 0xEEEEEEEE, s4.f, 409
    chk_regs 400

    ; S5: lss ebx, [rec_null] (null selector for SS -> #GP(0))
    set_regs
    arm s5.rs
s5:
.f:
    lss ebx, [rec_null]
.rs:
    expect_fault 13, 0, s5.f, 419
    chk_regs 410
    chk_ss 417

    ; S6: lss ebx, [rec_oob] (selector 0x48 beyond GDT -> #GP(0x48))
    set_regs
    arm s6.rs
s6:
.f:
    lss ebx, [rec_oob]
.rs:
    expect_fault 13, 0x48, s6.f, 429
    chk_regs 420
    chk_ss 427

    ; S7: lss ebx, [rec_np] (selector 0x28 non-present -> #SS(0x28))
    set_regs
    arm s7.rs
s7:
.f:
    lss ebx, [rec_np]
.rs:
    expect_fault 12, 0x28, s7.f, 439
    chk_regs 430
    chk_ss 437

    ; S8: lss ebx, [rec_ro] (selector 0x20 present read-only data -> #GP(0x20))
    set_regs
    arm s8.rs
s8:
.f:
    lss ebx, [rec_ro]
.rs:
    expect_fault 13, 0x20, s8.f, 449
    chk_regs 440
    chk_ss 447

    ; S9: lss ebx, [rec_dpl3] (selector 0x30 DPL3 -> #GP(0x30))
    set_regs
    arm s9.rs
s9:
.f:
    lss ebx, [rec_dpl3]
.rs:
    expect_fault 13, 0x30, s9.f, 459
    chk_regs 450
    chk_ss 457

    ; S10: lfs ebx, [rec_np] (selector 0x28 non-present -> #NP(0x28))
    set_regs
    arm s10.rs
s10:
.f:
    lfs ebx, [rec_np]
.rs:
    expect_fault 11, 0x28, s10.f, 469
    chk_regs 460
    chk_fs SEL_DATA, 467

    ; S11: lgs ebx, [rec_oob] (selector 0x48 -> #GP(0x48))
    set_regs
    arm s11.rs
s11:
.f:
    lgs ebx, [rec_oob]
.rs:
    expect_fault 13, 0x48, s11.f, 479
    chk_regs 470
    chk_gs SEL_DATA, 477

    ; S12: 16-bit lss sp, [rec_null] (legal encoding, null SS -> #GP(0))
    mov dword [resume_eip], s12.rs
    mov dword [obs_count], 0
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_eflags], 0
    mov ebx, 0x55667788
    push dword 0x046
    popfd
s12:
.f:
    lss sp, [rec_null]
.rs:
    expect_fault 13, 0, s12.f, 489
    chk_reg ebx, 0x55667788, 480
    chk_ss 487
    chk_reg esp, 0x00080000, 488

    ; =====================================================================
    ; INS / OUTS segment-limit faults: #GP(0) with no I/O and no register
    ; update (bench asserts zero I/O transactions for the whole test).
    ; =====================================================================
    ; I1: rep insb with ES limit 0xFFF, EDI=0x1000 (outside limit)
    set_regs
    mov ecx, 2
    mov edx, 0x00000280
    mov edi, 0x00001000
    arm i1.rs
    set_es SEL_BASE
i1:
.f:
    rep insb
.rs:
    set_es SEL_DATA
    expect_fault 13, 0, i1.f, 499
    chk_reg eax, 0x11223344, 490
    chk_reg ebx, 0x55667788, 491
    chk_reg ecx, 0x00000002, 492
    chk_reg edx, 0x00000280, 493
    chk_reg esi, 0x01020304, 494
    chk_reg edi, 0x00001000, 495
    chk_reg ebp, 0x0A0B0C0D, 496

    ; I2: insw at EDI=0xFFF crosses the ES limit (bytes 0xFFF,0x1000)
    set_regs
    mov ecx, 1
    mov edx, 0x00000280
    mov edi, 0x00000FFF
    arm i2.rs
    set_es SEL_BASE
i2:
.f:
    insw
.rs:
    set_es SEL_DATA
    expect_fault 13, 0, i2.f, 509
    chk_reg eax, 0x11223344, 500
    chk_reg ebx, 0x55667788, 501
    chk_reg ecx, 0x00000001, 502
    chk_reg edx, 0x00000280, 503
    chk_reg esi, 0x01020304, 504
    chk_reg edi, 0x00000FFF, 505
    chk_reg ebp, 0x0A0B0C0D, 506

    ; O1: rep outsb with DS limit 0xFFF, ESI=0x1000 (outside limit)
    set_regs
    mov ecx, 2
    mov edx, 0x00000280
    mov esi, 0x00001000
    arm o1.rs
    set_ds SEL_BASE
o1:
.f:
    rep outsb
.rs:
    set_ds SEL_DATA
    expect_fault 13, 0, o1.f, 519
    chk_reg eax, 0x11223344, 510
    chk_reg ebx, 0x55667788, 511
    chk_reg ecx, 0x00000002, 512
    chk_reg edx, 0x00000280, 513
    chk_reg esi, 0x00001000, 514
    chk_reg edi, 0x05060708, 515
    chk_reg ebp, 0x0A0B0C0D, 516

    ; O2: outsw at ESI=0xFFF crosses the DS limit (bytes 0xFFF,0x1000)
    set_regs
    mov ecx, 1
    mov edx, 0x00000280
    mov esi, 0x00000FFF
    arm o2.rs
    set_ds SEL_BASE
o2:
.f:
    outsw
.rs:
    set_ds SEL_DATA
    expect_fault 13, 0, o2.f, 529
    chk_reg eax, 0x11223344, 520
    chk_reg ebx, 0x55667788, 521
    chk_reg ecx, 0x00000001, 522
    chk_reg edx, 0x00000280, 523
    chk_reg esi, 0x00000FFF, 524
    chk_reg edi, 0x05060708, 525
    chk_reg ebp, 0x0A0B0C0D, 526

    ; =====================================================================
    ; D3: selector error codes keep TI (bit 2) and clear RPL (bits 1:0),
    ; i.e. the pushed error code is (selector & 0xFFFC). Covers MOV Sreg
    ; (DS), LFS/LSS (LSS/LFS fault paths), and POP Sreg.
    ; =====================================================================
    ; D3a: MOV DS,0x0013 (index 2 DPL0 RW data, RPL3) -> #GP(0x0010)
    mov eax, 0x11223344
    mov ebx, 0x55667788
    mov ax, 0x0013
    arm d3a.rs
d3a:
.f:
    mov ds, ax
.rs:
    expect_fault 13, 0x0010, d3a.f, 700
    chk_reg eax, 0x11220013, 701
    chk_reg ebx, 0x55667788, 702
    chk_ds 703

    ; D3b: MOV DS,0x001F (TI=1, index 3, RPL3) -> #GP(0x001C) (TI kept)
    mov eax, 0x11223344
    mov ax, 0x001F
    arm d3b.rs
d3b:
.f:
    mov ds, ax
.rs:
    expect_fault 13, 0x001C, d3b.f, 710
    chk_reg eax, 0x1122001F, 711
    chk_ds 712

    ; D3c: MOV DS,0x002B (index 5 non-present, RPL3) -> #NP(0x0028)
    mov eax, 0x11223344
    mov ax, 0x002B
    arm d3c.rs
d3c:
.f:
    mov ds, ax
.rs:
    expect_fault 11, 0x0028, d3c.f, 720
    chk_reg eax, 0x1122002B, 721
    chk_ds 722

    ; D3d: LFS EBX,[rec_rpl_ro3] (selector 0x0023, RPL3, read-only data)
    ; -> #GP(0x0020); EBX and FS unchanged (no partial commit).
    set_regs
    arm d3d.rs
d3d:
.f:
    lfs ebx, [rec_rpl_ro3]
.rs:
    expect_fault 13, 0x0020, d3d.f, 730
    chk_reg ebx, 0x55667788, 731
    chk_fs SEL_DATA, 732
    chk_regs 733

    ; D3e: LSS EBX,[rec_rpl_ro3] (selector 0x0023, RPL3, read-only data)
    ; -> #GP(0x0020); EBX and SS unchanged.
    set_regs
    arm d3e.rs
d3e:
.f:
    lss ebx, [rec_rpl_ro3]
.rs:
    expect_fault 13, 0x0020, d3e.f, 740
    chk_reg ebx, 0x55667788, 741
    chk_ss 742

    ; D3f: POP FS with stack selector 0x002F (TI=1, RPL3) -> #GP(0x002C);
    ; ESP is not advanced and FS is unchanged on the fault. A following
    ; good POP FS verifies the pending-pop state was cleared by the fault.
    push dword 0x0000002F
    arm d3f.rs
d3f:
.f:
    pop fs
.rs:
    expect_fault 13, 0x002C, d3f.f, 750
    chk_reg esp, 0x0007FFFC, 751
    chk_fs SEL_DATA, 752
    add esp, 4
    push dword 0x00000010
    pop fs
    chk_reg esp, 0x00080000, 753
    chk_fs SEL_DATA, 754
    ; D3g: LGS EBX,[rec_rpl_ro3] (selector 0x0023) -> #GP(0x0020)
    set_regs
    arm d3g.rs
d3g:
.f:
    lgs ebx, [rec_rpl_ro3]
.rs:
    expect_fault 13, 0x0020, d3g.f, 760
    chk_reg ebx, 0x55667788, 761
    chk_gs SEL_DATA, 762
    chk_regs 763

    ; D3h: MOV SS,0x0013 (index 2 = present writable DPL0 data, RPL3)
    ; -> #GP(0x0010) at S_DESC step 0 because DK_SS requires RPL==0; SS,
    ; ESP and all GPRs stay unchanged.
    set_regs
    mov ax, 0x0013
    arm d3h.rs
d3h:
.f:
    mov ss, ax
.rs:
    expect_fault 13, 0x0010, d3h.f, 770
    chk_reg eax, 0x11220013, 771
    chk_reg ebx, 0x55667788, 772
    chk_reg esp, 0x00080000, 773
    chk_ss 774

    ; D3i: LSS EBX,[rec_rpl_rw3] (selector 0x0013 RPL3 -> present writable
    ; DPL0 data) -> #GP(0x0010); EBX and SS unchanged (no partial commit).
    set_regs
    arm d3i.rs
d3i:
.f:
    lss ebx, [rec_rpl_rw3]
.rs:
    expect_fault 13, 0x0010, d3i.f, 780
    chk_reg ebx, 0x55667788, 781
    chk_ss 782
    chk_regs 783

    ; Verify memory sentinels untouched by every lock/cmpxchg8b case.
    chk_mem_d neg_d, 0xA5A5A5A5, 600
    cmp dword [neg_q], 0x55667788
    jne .q_bad
    cmp dword [neg_q + 4], 0x11223344
    je .q_ok
.q_bad:
    fail 601
.q_ok:
    mov eax, 0x600DB002
halt:
    hlt
    jmp near halt

; ---------------------------------------------------------------------------
; Exception handlers (same frame conventions as protected_smoke.asm).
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

; ---------------------------------------------------------------------------
%macro gate 2
    dw (%2), 0x0008, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0 0x00: null
    dq 0x00CF9A000000FFFF      ; 1 0x08: code32 flat ring0
    dq 0x00CF92000000FFFF      ; 2 0x10: data32 flat ring0 RW
    dq 0x00CFFA000000FFFF      ; 3 0x18: code32 flat ring0 DPL3
    dq 0x00CF90000000FFFF      ; 4 0x20: data32 ring0 read-only
    dq 0x00CF12000000FFFF      ; 5 0x28: data32 ring0 present=0
    dq 0x00CFF2000000FFFF      ; 6 0x30: data32 ring0 DPL3 RW
    dq 0x0040920040000FFF      ; 7 0x38: data32 base 0x4000 limit 0x0FFF
    dq 0x0040960000000FFF      ; 8 0x40: data32 expand-down RW ring0 limit 0xFFF
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 6 dq 0
    gate 0x8E, exc_ud
    times 4 dq 0
    gate 0x8E, exc_np
    gate 0x8E, exc_ss
    gate 0x8E, exc_gp
    times (256 - 14) dq 0
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt

align 4
neg_d:      dd 0xA5A5A5A5
neg_q:      dd 0x55667788, 0x11223344
neg_b:      db 0xA5
            times 3 db 0
rec_null:   dd 0x0000BEEF
            dw 0x0000
rec_oob:    dd 0xDEADBEEF
            dw 0x0048
rec_np:     dd 0xCAFEBABE
            dw 0x0028
rec_ro:     dd 0x11112222
            dw 0x0020
rec_dpl3:   dd 0x33334444
            dw 0x0030
rec_good:   dd 0x01020304
            dw 0x0010
rec_exp:    dd 0x12345678
            dw 0x0040
rec_rpl_ro3: dd 0xDEAD0001
            dw 0x0023
rec_rpl_rw3: dd 0xCAFE1234
            dw 0x0013
cr0_shadow: dd 0
cr0_full:   dd 0
cr0_mem:    dd 0xAABBCCDD
lmsw_val:   dw 0x0006
            dw 0
sreg_slot:  dd 0xAABBCCDD, 0x11223344

resume_eip: dd 0
obs_eip:    dd 0
obs_cs:     dd 0
obs_eflags: dd 0
obs_ecode:  dd 0
obs_vec:    dd 0
obs_count:  dd 0
