; batch3_selftest.asm -- ISA gap batch 3 directed self-test (xianli32 core).
; Boots in real mode at 0x1000, copies GDT/IDT/LDT/TSS templates to fixed
; physical addresses (GDT 0x20000 limit 0xB7, IDT 0x21000 limit 0x6F,
; LDT 0x22000 limit 0x3F, TSS 0x23000), enters flat 32-bit ring-0 protected
; mode and exercises:
;   0F 00 /0../5 SLDT STR LLDT LTR VERR VERW (reg/mem, prefix ignored)
;   0F 01 /0 SGDT /1 SIDT /7 INVLPG (+ invalid forms #UD)
;   0F 02 LAR, 0F 03 LSL (r32/r16, reg/mem16 source, ZF/destination rules)
;   0F 06 CLTS, 0F 20/22 MOV CR0/2/3/4, 0F 21/23 MOV DR0-3/6/7 (+DE alias)
;   0F 30/31/32 WRMSR/RDTSC/RDMSR with only MSR 0x10 (TSC) implemented
; Success: EAX=0x600D3B03 and magic at 0xC0F0 then HLT.
; Failure: EAX=0xBAD3nnnn (nnnn = check id) then HLT.
; Scratch observation area for the testbench is physical 0xC000..0xC0FF.
; ASCII only.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE    0x08
%define SEL_DATA    0x10
%define SEL_CODE16  0x18
%define SEL_RO      0x20
%define SEL_DATA3   0x28
%define SEL_DPL1    0x30
%define SEL_LDT     0x38
%define SEL_NPDATA  0x40
%define SEL_TSS32   0x48
%define SEL_TSS16   0x50
%define SEL_TSSBUSY 0x58
%define SEL_CALLG   0x60
%define SEL_INTG    0x68
%define SEL_LIM1    0x70
%define SEL_LIM2    0x78
%define SEL_CONF    0x80
%define SEL_CODEB   0x88
%define SEL_SYS4    0x90
%define SEL_DPL2    0x98
%define SEL_CODE3   0xA0
%define SEL_LDTNP   0xA8
%define SEL_TSSNP   0xB0
%define SEL_OOB     0xB8

%define SCRATCH     0xC000

%macro fail 1
    mov eax, 0xBAD30000 + %1
    jmp halt
%endmacro

%macro expect_eax 2
    cmp eax, %2
    je %%ok
    fail %1
%%ok:
    inc dword [pass_count]
%endmacro

%macro chk_dword 3
    cmp dword [%2], %3
    je %%ok
    fail %1
%%ok:
    inc dword [pass_count]
%endmacro

%macro chk_word 3
    cmp word [%2], %3
    je %%ok
    fail %1
%%ok:
    inc dword [pass_count]
%endmacro

%macro clear_obs 0
    mov dword [obs_count], 0
%endmacro

%macro no_fault 1
    cmp dword [obs_count], 0
    je %%ok
    fail %1
%%ok:
    inc dword [pass_count]
%endmacro

%macro chk_zf 2
    setz al
    movzx eax, al
    cmp eax, %2
    je %%ok
    fail %1
%%ok:
    inc dword [pass_count]
%endmacro

%macro arm_fault 2
    mov dword [resume_eip], %2
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %1
%1:
%endmacro

%macro check_fault 1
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
    cmp dword [obs_cs], SEL_CODE
    je %%ok
%%bad:
    fail %1
%%ok:
    ; Consume the observation so a following no_fault only sees new faults.
    mov dword [obs_count], 0
    inc dword [pass_count]
%endmacro

; Expect #UD (vector 6, no error code) for a raw 3-byte or 7-byte encoding.
%macro ud3 4
    mov dword [exp_vec], 6
    mov dword [exp_ecode], 0xEEEEEEEE
    mov dword [resume_eip], %%resume
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %%fault
%%fault:
    db %2, %3, %4
%%resume:
    check_fault %1
%endmacro

%macro ud7 8
    mov dword [exp_vec], 6
    mov dword [exp_ecode], 0xEEEEEEEE
    mov dword [resume_eip], %%resume
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %%fault
%%fault:
    db %2, %3, %4, %5, %6, %7, %8
%%resume:
    check_fault %1
%endmacro

; System instruction with a memory operand faulting while DS has a small
; limit (SEL_LIM1: base 0, byte limit 0x12345). Restores DS before checking.
%macro dslimit_fault 4
    mov ax, SEL_LIM1
    mov ds, ax
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0x00000000
    mov word [exp_eip], 0
    mov dword [resume_eip], %%resume
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %%fault
%%fault:
    %3
%%resume:
    mov ax, SEL_DATA
    mov ds, ax
    check_fault %4
%endmacro

; Generic #GP(sel) / #NP(sel) on a register-operand system instruction.
%macro exc_sel_fault 5
    mov dword [exp_vec], %2
    mov dword [exp_ecode], %3
    mov ax, %4
    mov dword [resume_eip], %%resume
    mov dword [obs_vec], 0xFFFFFFFF
    mov dword [obs_ecode], 0xEEEEEEEE
    mov dword [obs_eip], 0
    mov dword [obs_cs], 0
    mov dword [obs_count], 0
    mov dword [exp_eip], %%fault
%%fault:
    %5 ax
%%resume:
    check_fault %1
%endmacro

; VERR/VERW reg form: selector in AX from %3, expected ZF %4.
%macro vv 4
    mov ax, %3
    %2 ax
    chk_zf %1, %4
%endmacro

; LAR/LSL r32, r32: EAX=0xDEADBEEF before, selector in EDX. On failure EAX
; must remain 0xDEADBEEF; on success ZF=1 and EAX=%5 (zero-extended).
%macro dd32 5
    mov eax, 0xDEADBEEF
    mov edx, %3
    %2 eax, edx
    setz cl
    movzx ecx, cl
    cmp ecx, %4
    jne %%bad
    cmp eax, %5
    jne %%bad
    inc dword [pass_count]
    jmp %%done
%%bad:
    mov [0xC110], eax
    mov [0xC114], ecx
    fail %1
%%done:
%endmacro

; LAR/LSL r16, r16: EAX=0xDEADBEEF before, selector in DX. 16-bit writeback
; must zero-extend into EAX on success and leave EAX untouched on failure.
%macro dd16 5
    mov eax, 0xDEADBEEF
    mov edx, %3
    %2 ax, dx
    setz cl
    movzx ecx, cl
    cmp ecx, %4
    jne %%bad
    cmp eax, %5
    jne %%bad
    inc dword [pass_count]
    jmp %%done
%%bad:
    fail %1
%%done:
%endmacro

; LAR/LSL r32, m16: EAX=0xDEADBEEF before, selector word read from SCRATCH+%3.
%macro ddmem 5
    mov eax, 0xDEADBEEF
    %2 eax, [SCRATCH + %3]
    setz cl
    movzx ecx, cl
    cmp ecx, %4
    jne %%bad
    cmp eax, %5
    jne %%bad
    inc dword [pass_count]
    jmp %%done
%%bad:
    fail %1
%%done:
%endmacro

; Prefill 12 bytes at SCRATCH+%1 with 0xCC to observe 6-byte SGDT/SIDT stores.
%macro pref 1
    mov dword [SCRATCH + %1], 0xCCCCCCCC
    mov dword [SCRATCH + %1 + 4], 0xCCCCCCCC
    mov dword [SCRATCH + %1 + 8], 0xCCCCCCCC
%endmacro

; 32-bit operand-size SGDT/SIDT observation.
%macro chk_sys32 4
    chk_word %1, SCRATCH + %2, %3
    chk_dword %1, SCRATCH + %2 + 2, %4
    chk_dword %1, SCRATCH + %2 + 6, 0xCCCCCCCC
%endmacro

; ---------------------------------------------------------------------------
start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x8000
    cld
    ; Copy descriptor templates to their fixed physical homes.
    mov ax, 0x2000
    mov es, ax
    mov si, gdt_template
    xor di, di
    mov cx, (gdt_template_end - gdt_template) / 2
    rep movsw
    mov ax, 0x2100
    mov es, ax
    mov si, idt_template
    xor di, di
    mov cx, (idt_template_end - idt_template) / 2
    rep movsw
    mov ax, 0x2200
    mov es, ax
    mov si, ldt_template
    xor di, di
    mov cx, (ldt_template_end - ldt_template) / 2
    rep movsw
    xor ax, ax
    mov es, ax
    lgdt [gdtr_desc]
    lidt [idtr_desc]
    mov eax, cr0
    and eax, 1
    jz .rm_pe0
    fail 1
.rm_pe0:
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword SEL_CODE:pm_entry

; ---------------------------------------------------------------------------
[BITS 32]
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x00090000
    clear_obs

    ; =====================================================================
    ; 1. CR0 sanity and SLDT/STR with LDTR/TR still invalid
    ; =====================================================================
    mov eax, cr0
    expect_eax 10, 0x60000011

    mov eax, 0x12345678
    sldt ax
    expect_eax 11, 0x12340000
    mov eax, 0x9ABCDEF0
    str ax
    expect_eax 12, 0x9ABC0000

    mov dword [SCRATCH + 0x80], 0xAABBCCDD
    sldt word [SCRATCH + 0x80]
    chk_dword 13, SCRATCH + 0x80, 0xAABB0000
    clear_obs
    mov dword [SCRATCH + 0x88], 0x11223344
    str word [SCRATCH + 0x88]
    chk_dword 14, SCRATCH + 0x88, 0x11220000

    ; Operand-size prefix is ignored: these are raw 66 0F 00 /r encodings.
    mov eax, 0xFFFFFFFF
    db 0x66, 0x0F, 0x00, 0xC0    ; sldt ax
    expect_eax 15, 0xFFFF0000
    mov eax, 0xFFFFFFFF
    db 0x66, 0x0F, 0x00, 0xC8    ; str ax
    expect_eax 16, 0xFFFF0000
    no_fault 17

    ; =====================================================================
    ; 2. SGDT/SIDT 32-bit and 16-bit operand-size forms, alt and real tables
    ; =====================================================================
    lgdt [gdtr_alt]
    pref 0x00
    sgdt [SCRATCH + 0x00]
    chk_sys32 20, 0x00, 0x01FF, 0x12345678
    pref 0x10
    o16 sgdt [SCRATCH + 0x10]
    chk_word 21, SCRATCH + 0x10, 0x01FF
    chk_dword 22, SCRATCH + 0x12, 0x00345678
    chk_dword 23, SCRATCH + 0x16, 0xCCCCCCCC
    lgdt [gdtr_desc]
    pref 0x20
    sgdt [SCRATCH + 0x20]
    chk_sys32 24, 0x20, 0x00B7, 0x00020000
    pref 0x30
    o16 sgdt [SCRATCH + 0x30]
    chk_word 25, SCRATCH + 0x30, 0x00B7
    chk_dword 26, SCRATCH + 0x32, 0x00020000
    chk_dword 27, SCRATCH + 0x36, 0xCCCCCCCC
    no_fault 28

    lidt [idtr_alt]
    pref 0x40
    sidt [SCRATCH + 0x40]
    chk_sys32 29, 0x40, 0x03FF, 0x89ABCDEF
    pref 0x50
    o16 sidt [SCRATCH + 0x50]
    chk_word 30, SCRATCH + 0x50, 0x03FF
    chk_dword 31, SCRATCH + 0x52, 0x00ABCDEF
    chk_dword 32, SCRATCH + 0x56, 0xCCCCCCCC
    lidt [idtr_desc]
    pref 0x60
    sidt [SCRATCH + 0x60]
    chk_sys32 33, 0x60, 0x006F, 0x00021000
    pref 0x70
    o16 sidt [SCRATCH + 0x70]
    chk_word 34, SCRATCH + 0x70, 0x006F
    chk_dword 35, SCRATCH + 0x72, 0x00021000
    chk_dword 36, SCRATCH + 0x76, 0xCCCCCCCC
    no_fault 37

    ; =====================================================================
    ; 3. LAR/LSL on GDT descriptors (LDTR invalid, only GDT selectors)
    ; =====================================================================
    clear_obs
    dd32 201, lar, SEL_CODE,    1, 0x00CF9A00
    dd32 202, lar, SEL_DATA,    1, 0x00CF9200
    dd32 203, lar, SEL_CODE16,  1, 0x008F9A00
    dd32 204, lar, SEL_RO,      1, 0x00CF9000
    dd32 205, lar, SEL_DATA3,   1, 0x00CFF200
    dd32 206, lar, SEL_DPL1,    1, 0x00CFB200
    dd32 207, lar, SEL_LDT,     1, 0x00008200
    dd32 208, lar, SEL_NPDATA,  0, 0xDEADBEEF
    dd32 209, lar, SEL_TSS32,   1, 0x00008900
    dd32 210, lar, SEL_TSS16,   1, 0x00008100
    dd32 211, lar, SEL_TSSBUSY, 1, 0x00008B00
    dd32 212, lar, SEL_CALLG,   1, 0x00008C00
    dd32 213, lar, SEL_INTG,    0, 0xDEADBEEF
    dd32 214, lar, SEL_LIM1,    1, 0x00419200
    dd32 215, lar, SEL_LIM2,    1, 0x00C19200
    dd32 216, lar, SEL_CONF,    1, 0x00CF9F00
    dd32 217, lar, SEL_CODEB,   1, 0x00CF9B00
    dd32 218, lar, SEL_SYS4,    1, 0x00008400
    dd32 219, lar, SEL_DPL2,    1, 0x00CFD200
    dd32 220, lar, SEL_CODE3,   1, 0x00CFFA00
    dd32 221, lar, 0x0000,      0, 0xDEADBEEF
    dd32 222, lar, SEL_OOB,     0, 0xDEADBEEF
    dd32 223, lar, 0x0013,      0, 0xDEADBEEF
    dd32 224, lar, 0x0083,      1, 0x00CF9F00
    dd32 225, lar, 0x008B,      0, 0xDEADBEEF
    dd32 226, lar, 0x009B,      0, 0xDEADBEEF
    dd32 227, lar, 0x002B,      1, 0x00CFF200
    dd32 228, lar, SEL_LDTNP,   0, 0xDEADBEEF
    dd32 229, lar, SEL_TSSNP,   0, 0xDEADBEEF
    dd32 230, lar, 0x00A3,      1, 0x00CFFA00

    ; Source register: only bits 15:0 of EDX are used.
    mov eax, 0xDEADBEEF
    mov edx, 0xABCD0010
    lar eax, edx
    setz cl
    movzx ecx, cl
    cmp ecx, 1
    jne .lar_hi_bad
    cmp eax, 0x00CF9200
    jne .lar_hi_bad
    inc dword [pass_count]
    jmp .lar_hi_done
.lar_hi_bad:
    fail 231
.lar_hi_done:

    dd16 232, lar, SEL_DATA,   1, 0x00009200
    dd16 233, lar, SEL_NPDATA, 0, 0xDEADBEEF
    dd16 234, lar, SEL_DPL1,   1, 0x0000B200

    dd32 240, lsl, SEL_CODE,    1, 0xFFFFFFFF
    dd32 241, lsl, SEL_DATA,    1, 0xFFFFFFFF
    dd32 242, lsl, SEL_CODE16,  1, 0xFFFFFFFF
    dd32 243, lsl, SEL_RO,      1, 0xFFFFFFFF
    dd32 244, lsl, SEL_LDT,     1, 0x0000003F
    dd32 245, lsl, SEL_NPDATA,  0, 0xDEADBEEF
    dd32 246, lsl, SEL_TSS32,   1, 0x00000067
    dd32 247, lsl, SEL_TSS16,   1, 0x00000067
    dd32 248, lsl, SEL_TSSBUSY, 1, 0x00000067
    dd32 249, lsl, SEL_CALLG,   0, 0xDEADBEEF
    dd32 250, lsl, SEL_INTG,    0, 0xDEADBEEF
    dd32 251, lsl, SEL_LIM1,    1, 0x00012345
    dd32 252, lsl, SEL_LIM2,    1, 0x12345FFF
    dd32 253, lsl, SEL_CONF,    1, 0xFFFFFFFF
    dd32 254, lsl, SEL_CODEB,   1, 0xFFFFFFFF
    dd32 255, lsl, SEL_SYS4,    0, 0xDEADBEEF
    dd32 256, lsl, SEL_DPL2,    1, 0xFFFFFFFF
    dd32 257, lsl, SEL_CODE3,   1, 0xFFFFFFFF
    dd32 258, lsl, 0x0000,      0, 0xDEADBEEF
    dd32 259, lsl, SEL_OOB,     0, 0xDEADBEEF
    dd32 260, lsl, 0x0013,      0, 0xDEADBEEF
    dd32 261, lsl, 0x0083,      1, 0xFFFFFFFF
    dd32 262, lsl, 0x008B,      0, 0xDEADBEEF
    dd32 263, lsl, 0x009B,      0, 0xDEADBEEF
    dd32 264, lsl, SEL_LDTNP,   0, 0xDEADBEEF
    dd32 265, lsl, SEL_TSSNP,   0, 0xDEADBEEF
    dd32 266, lsl, 0x00A3,      1, 0xFFFFFFFF
    dd16 267, lsl, SEL_LIM2,    1, 0x00005FFF
    dd16 268, lsl, SEL_LIM1,    1, 0x00002345
    dd16 269, lsl, SEL_CALLG,   0, 0xDEADBEEF
    dd16 270, lsl, SEL_DATA,    1, 0x0000FFFF
    no_fault 199

    ; =====================================================================
    ; 4. VERR/VERW on GDT descriptors (CPL0)
    ; =====================================================================
    clear_obs
    vv 301, verr, SEL_CODE,    1
    vv 302, verw, SEL_CODE,    0
    vv 303, verr, SEL_DATA,    1
    vv 304, verw, SEL_DATA,    1
    vv 305, verr, SEL_CODE16,  1
    vv 306, verw, SEL_CODE16,  0
    vv 307, verr, SEL_RO,      1
    vv 308, verw, SEL_RO,      0
    vv 309, verr, SEL_DATA3,   1
    vv 310, verw, SEL_DATA3,   1
    vv 311, verr, 0x002B,      1
    vv 312, verw, 0x002B,      1
    vv 313, verr, SEL_DPL1,    1
    vv 314, verw, SEL_DPL1,    1
    vv 315, verr, 0x0033,      0
    vv 316, verw, 0x0033,      0
    vv 317, verr, 0x0032,      0
    vv 318, verw, 0x0032,      0
    vv 319, verr, SEL_LDT,     0
    vv 320, verw, SEL_LDT,     0
    vv 321, verr, SEL_NPDATA,  0
    vv 322, verw, SEL_NPDATA,  0
    vv 323, verr, SEL_TSS32,   0
    vv 324, verw, SEL_TSS32,   0
    vv 325, verr, SEL_CALLG,   0
    vv 326, verw, SEL_CALLG,   0
    vv 327, verr, SEL_CONF,    1
    vv 328, verw, SEL_CONF,    0
    vv 329, verr, 0x0083,      1
    vv 330, verw, 0x0083,      0
    vv 331, verr, SEL_CODEB,   1
    vv 332, verw, SEL_CODEB,   0
    vv 333, verr, 0x008B,      0
    vv 334, verw, 0x008B,      0
    vv 335, verr, SEL_DPL2,    1
    vv 336, verw, SEL_DPL2,    1
    vv 337, verr, 0x009B,      0
    vv 338, verw, 0x009B,      0
    vv 339, verr, 0x00A3,      1
    vv 340, verw, 0x00A3,      0
    vv 341, verr, 0x0000,      0
    vv 342, verw, 0x0000,      0
    vv 343, verr, SEL_OOB,     0
    vv 344, verw, SEL_OOB,     0
    vv 345, verr, 0x002A,      1
    vv 346, verw, 0x002A,      1
    vv 347, verr, SEL_LDTNP,   0
    vv 348, verw, SEL_TSSNP,   0
    no_fault 399

    ; Memory operand forms: only the low 16 bits of the memory operand count.
    mov dword [SCRATCH + 0x90], 0xFFFF0010
    verr word [SCRATCH + 0x90]
    chk_zf 350, 1
    verw word [SCRATCH + 0x90]
    chk_zf 351, 1
    mov dword [SCRATCH + 0x94], 0xFFFF0020
    verr word [SCRATCH + 0x94]
    chk_zf 352, 1
    verw word [SCRATCH + 0x94]
    chk_zf 353, 0
    mov dword [SCRATCH + 0x98], 0xABCD0040
    verr word [SCRATCH + 0x98]
    chk_zf 354, 0
    mov ax, 0x0010
    db 0x66, 0x0F, 0x00, 0xE0    ; 66 verr ax
    chk_zf 355, 1
    mov ax, 0x0020
    db 0x66, 0x0F, 0x00, 0xE8    ; 66 verw ax
    chk_zf 356, 0
    no_fault 398

    ; =====================================================================
    ; 5. LLDT valid load and LDT-based LAR/LSL/VERR/VERW
    ; =====================================================================
    clear_obs
    mov ax, SEL_LDT
    lldt ax
    no_fault 400
    sldt cx
    movzx eax, cx
    expect_eax 401, 0x00000038
    mov dword [SCRATCH + 0x80], 0xAABBCCDD
    sldt word [SCRATCH + 0x80]
    chk_dword 402, SCRATCH + 0x80, 0xAABB0038

    dd32 403, lar, 0x000C, 1, 0x00CF9200
    dd32 404, lar, 0x0014, 1, 0x00CF9F00
    dd32 405, lar, 0x001C, 0, 0xDEADBEEF
    dd32 406, lar, 0x0024, 1, 0x004B9200
    dd32 407, lar, 0x002C, 1, 0x00008C00
    dd32 408, lar, 0x0034, 1, 0x00CFFB00
    dd32 409, lar, 0x003C, 1, 0x00CF9200
    dd32 410, lar, 0x0017, 1, 0x00CF9F00
    dd32 411, lar, 0x0037, 1, 0x00CFFB00
    dd32 412, lar, 0x0038, 1, 0x00008200
    dd32 413, lar, 0x0004, 0, 0xDEADBEEF
    dd32 414, lar, 0x0044, 0, 0xDEADBEEF
    dd32 415, lar, 0x000F, 0, 0xDEADBEEF

    dd32 420, lsl, 0x000C, 1, 0xFFFFFFFF
    dd32 421, lsl, 0x0014, 1, 0xFFFFFFFF
    dd32 422, lsl, 0x001C, 0, 0xDEADBEEF
    dd32 423, lsl, 0x0024, 1, 0x000BBEEF
    dd32 424, lsl, 0x002C, 0, 0xDEADBEEF
    dd32 425, lsl, 0x0034, 1, 0xFFFFFFFF
    dd32 426, lsl, 0x003C, 1, 0xFFFFFFFF
    dd32 427, lsl, 0x0017, 1, 0xFFFFFFFF
    dd32 428, lsl, 0x0004, 0, 0xDEADBEEF
    dd32 429, lsl, 0x0044, 0, 0xDEADBEEF
    dd32 430, lsl, 0x0013, 0, 0xDEADBEEF
    dd32 431, lsl, 0x0037, 1, 0xFFFFFFFF
    dd32 432, lsl, 0x000F, 0, 0xDEADBEEF

    vv 440, verr, 0x000C, 1
    vv 441, verw, 0x000C, 1
    vv 442, verr, 0x0014, 1
    vv 443, verw, 0x0014, 0
    vv 444, verr, 0x0017, 1
    vv 445, verw, 0x0017, 0
    vv 446, verr, 0x001C, 0
    vv 447, verw, 0x001C, 0
    vv 448, verr, 0x0024, 1
    vv 449, verw, 0x0024, 1
    vv 450, verr, 0x002C, 0
    vv 451, verw, 0x002C, 0
    vv 452, verr, 0x0034, 1
    vv 453, verw, 0x0034, 0
    vv 454, verr, 0x0037, 1
    vv 455, verw, 0x0037, 0
    vv 456, verr, 0x003C, 1
    vv 457, verw, 0x003C, 1
    vv 458, verr, 0x0004, 0
    vv 459, verw, 0x0004, 0
    vv 460, verr, 0x0044, 0
    vv 461, verw, 0x0044, 0
    vv 462, verr, 0x000F, 0
    vv 463, verw, 0x000F, 0
    no_fault 468

    ; Memory operand forms of LAR/LSL (r/m16 read, 32-bit and 16-bit dest).
    mov dword [SCRATCH + 0x9C], 0xFFFF0010
    ddmem 470, lar, 0x9C, 1, 0x00CF9200
    ddmem 471, lsl, 0x9C, 1, 0xFFFFFFFF
    ddmem 472, lar, 0x98, 0, 0xDEADBEEF
    ddmem 473, lsl, 0x98, 0, 0xDEADBEEF
    ddmem 474, lar, 0x90, 1, 0x00CF9200
    ddmem 475, lsl, 0x90, 1, 0xFFFFFFFF
    ; 16-bit dest, memory source.
    mov eax, 0xDEADBEEF
    lsl ax, [SCRATCH + 0x94]
    setz cl
    movzx ecx, cl
    cmp ecx, 1
    jne .lsl16m_bad
    cmp eax, 0x0000FFFF
    jne .lsl16m_bad
    inc dword [pass_count]
    jmp .lsl16m_done
.lsl16m_bad:
    fail 476
.lsl16m_done:
    mov eax, 0xDEADBEEF
    lar ax, [SCRATCH + 0x94]
    setz cl
    movzx ecx, cl
    cmp ecx, 1
    jne .lar16m_bad
    cmp eax, 0x00009000
    jne .lar16m_bad
    inc dword [pass_count]
    jmp .lar16m_done
.lar16m_bad:
    fail 477
.lar16m_done:
    mov eax, 0xDEADBEEF
    lar ax, [SCRATCH + 0x90]
    setz cl
    movzx ecx, cl
    cmp ecx, 1
    jne .lar16m2_bad
    cmp eax, 0x00009200
    jne .lar16m2_bad
    inc dword [pass_count]
    jmp .lar16m2_done
.lar16m2_bad:
    fail 478
.lar16m2_done:
    no_fault 479

    ; =====================================================================
    ; 6. LLDT null clears LDTR and invalidates the LDT cache; LLDT faults
    ; =====================================================================
    xor ax, ax
    lldt ax
    no_fault 480
    sldt cx
    movzx eax, cx
    expect_eax 481, 0x00000000
    clear_obs
    dd32 482, lar, 0x000C, 0, 0xDEADBEEF
    dd32 483, lsl, 0x000C, 0, 0xDEADBEEF
    vv 484, verr, 0x000C, 0
    vv 485, verw, 0x000C, 0
    dd32 486, lar, 0x0004, 0, 0xDEADBEEF
    no_fault 488

    exc_sel_fault 490, 13, 0x0000000C, 0x000C, lldt
    exc_sel_fault 491, 13, 0x000000B8, SEL_OOB, lldt
    exc_sel_fault 492, 13, 0x00000010, SEL_DATA, lldt
    exc_sel_fault 493, 13, 0x00000060, SEL_CALLG, lldt
    exc_sel_fault 494, 13, 0x00000048, SEL_TSS32, lldt
    exc_sel_fault 495, 11, 0x000000A8, SEL_LDTNP, lldt
    ; Hotfix D3 on the batch3 selector-error paths: the pushed error code
    ; clears RPL bits [1:0] and keeps index/TI. These selectors carry RPL != 0.
    exc_sel_fault 4601, 13, 0x00000010, 0x0013, lldt         ; data type, RPL3
    exc_sel_fault 4602, 13, 0x0000003C, 0x003F, lldt         ; TI=1 for index 7, error keeps TI
    exc_sel_fault 4603, 13, 0x00000058, 0x005B, lldt         ; busy TSS type, RPL3
    exc_sel_fault 4604, 13, 0x00000038, 0x003B, ltr          ; LDT type, RPL3
    exc_sel_fault 4605, 13, 0x00000058, 0x005B, ltr          ; busy TSS, RPL3
    exc_sel_fault 4606, 11, 0x000000B0, 0x00B3, ltr          ; not-present TSS32, RPL3
    exc_sel_fault 4607, 11, 0x00000000, 0x0003, ltr          ; Batch 4A: null LTR source -> #NP(0)
    ; LLDT memory operand with DS limit 0x12345: address 0xC080 is outside.
    dslimit_fault 496, .r_lldt_ds, lldt word [SCRATCH + 0x10080], 497
    sldt cx
    movzx eax, cx
    expect_eax 498, 0x00000000

    clear_obs
    mov ax, SEL_LDT
    lldt ax
    no_fault 499
    sldt cx
    movzx eax, cx
    expect_eax 400, 0x00000038

    ; =====================================================================
    ; 7. LTR faults, valid TSS loads, busy-bit writeback, STR
    ; =====================================================================
    clear_obs
    mov eax, 0x5555AAAA
    str ax
    expect_eax 500, 0x55550000
    no_fault 5001

    ; Batch 4A LTR contract: null / non-GDT / out-of-limit source -> #NP,
    ; present descriptor with a non-available-32-bit-TSS type -> #GP.
    exc_sel_fault 501, 11, 0x00000000, 0x0000, ltr
    exc_sel_fault 502, 11, 0x0000000C, 0x000C, ltr
    exc_sel_fault 503, 11, 0x000000B8, SEL_OOB, ltr
    exc_sel_fault 504, 13, 0x00000010, SEL_DATA, ltr
    exc_sel_fault 505, 13, 0x00000038, SEL_LDT, ltr
    exc_sel_fault 506, 13, 0x00000058, SEL_TSSBUSY, ltr
    exc_sel_fault 507, 11, 0x000000B0, SEL_TSSNP, ltr
    mov word [SCRATCH + 0x84], SEL_TSS32
    dslimit_fault 508, .r_ltr_ds, ltr word [SCRATCH + 0x10040], 509
    ; TR must still be invalid after all rejected loads.
    mov eax, 0x6666CCCC
    str ax
    expect_eax 510, 0x66660000

    clear_obs
    mov ax, SEL_TSS32
    ltr ax
    no_fault 511
    mov eax, 0x7777BBBB
    str ax
    expect_eax 512, 0x77770048
    dd32 513, lar, SEL_TSS32, 1, 0x00008B00
    dd32 514, lsl, SEL_TSS32, 1, 0x00000067
    ; Second load of the now-busy TSS must #GP(0x48) and leave TR unchanged.
    exc_sel_fault 515, 13, 0x00000048, SEL_TSS32, ltr
    mov eax, 0x8888DDDD
    str ax
    expect_eax 516, 0x88880048

    clear_obs
    ; Batch 4A: only present 32-bit available TSS (type 9) loads via LTR;
    ; the 16-bit type 1 TSS descriptor is rejected with #GP(0x50).
    exc_sel_fault 517, 13, 0x00000050, SEL_TSS16, ltr
    mov eax, 0x9999EEEE
    str ax
    expect_eax 518, 0x99990048
    dd32 519, lar, SEL_TSS16, 1, 0x00008100
    mov eax, 0xAAA0FFFF
    str ax
    expect_eax 521, 0xAAA00048
    mov dword [SCRATCH + 0x88], 0x11223344
    str word [SCRATCH + 0x88]
    chk_dword 522, SCRATCH + 0x88, 0x11220048
    no_fault 523

    ; =====================================================================
    ; 8. MOV CR0/CR2/CR3/CR4 and invalid CR encodings
    ; =====================================================================
    clear_obs
    mov eax, cr0
    expect_eax 600, 0x60000011
    mov eax, cr2
    expect_eax 601, 0x00000000
    mov eax, 0xDEADBEEF
    mov cr2, eax
    mov eax, cr2
    expect_eax 602, 0xDEADBEEF
    mov eax, 0x00000000
    mov cr2, eax
    mov eax, cr2
    expect_eax 603, 0x00000000
    mov eax, 0xDEADBEEF
    mov cr2, eax

    mov eax, cr3
    expect_eax 604, 0x00000000
    mov eax, 0x00321007
    mov cr3, eax
    mov eax, cr3
    expect_eax 605, 0x00321000
    mov eax, 0x0032101F
    mov cr3, eax
    mov eax, cr3
    expect_eax 606, 0x00321018
    mov eax, 0x00321020
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr3_b5, .r_cr3_b5
    mov cr3, eax
.r_cr3_b5:
    check_fault 607
    mov eax, cr3
    expect_eax 608, 0x00321018
    mov eax, 0x00321800
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr3_b11, .r_cr3_b11
    mov cr3, eax
.r_cr3_b11:
    check_fault 609
    mov eax, cr3
    expect_eax 610, 0x00321018
    mov eax, 0xFFFFFFFF
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr3_all, .r_cr3_all
    mov cr3, eax
.r_cr3_all:
    check_fault 611
    mov eax, 0x00321000
    mov cr3, eax
    mov eax, cr3
    expect_eax 612, 0x00321000

    mov eax, cr4
    expect_eax 615, 0x00000000
    mov eax, 0x00000048
    mov cr4, eax
    mov eax, cr4
    expect_eax 616, 0x00000048
    mov eax, 0x00000000
    mov cr4, eax
    mov eax, cr4
    expect_eax 617, 0x00000000
    ; Reserved CR4 bits: PSE(4), PGE(7), PCE(8), all-ones -> #GP(0), state kept.
    mov eax, 0x00000010
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr4_pse, .r_cr4_pse
    mov cr4, eax
.r_cr4_pse:
    check_fault 618
    mov eax, 0x00000080
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr4_pge, .r_cr4_pge
    mov cr4, eax
.r_cr4_pge:
    check_fault 619
    mov eax, 0x00000100
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr4_pce, .r_cr4_pce
    mov cr4, eax
.r_cr4_pce:
    check_fault 620
    mov eax, 0xFFFFFFFF
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr4_all, .r_cr4_all
    mov cr4, eax
.r_cr4_all:
    check_fault 621
    mov eax, cr4
    expect_eax 622, 0x00000000
    mov eax, 0x00000008
    mov cr4, eax
    mov eax, cr4
    expect_eax 623, 0x00000008
    mov eax, 0x00000040
    mov cr4, eax
    mov eax, cr4
    expect_eax 624, 0x00000040

    ; CR0 reserved bit28 write is still #GP(0); CR0 unchanged.
    ; (Batch 4B S1 makes PG bit31 legal; the reserved-bit negative case moves
    ;  to bit28 so the #GP(0) path stays covered.)
    mov eax, 0x90000011
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_cr0_b31, .r_cr0_b31
    mov cr0, eax
.r_cr0_b31:
    check_fault 625
    mov eax, cr0
    expect_eax 626, 0x60000011

    ; Invalid CR encodings: CR1/CR5/CR6/CR7 and non-register ModRM -> #UD.
    mov eax, 0x13579BDF
    ud3 630, 0x0F, 0x20, 0xC8    ; mov eax, cr1
    expect_eax 631, 0x13579BDF
    ud3 632, 0x0F, 0x20, 0xE8    ; mov eax, cr5
    ud3 633, 0x0F, 0x20, 0xF0    ; mov eax, cr6
    ud3 634, 0x0F, 0x20, 0xF8    ; mov eax, cr7
    ud3 635, 0x0F, 0x22, 0xC8    ; mov cr1, eax
    ud3 636, 0x0F, 0x22, 0xE8    ; mov cr5, eax
    ud3 637, 0x0F, 0x22, 0xF0    ; mov cr6, eax
    ud3 638, 0x0F, 0x22, 0xF8    ; mov cr7, eax
    ud3 639, 0x0F, 0x20, 0x00    ; mov eax, cr0 (mem form)
    ud3 640, 0x0F, 0x22, 0x00    ; mov cr0, eax (mem form)
    mov dword [SCRATCH + 0xB0], 0x44332211
    ud7 641, 0x0F, 0x20, 0x05, 0xB0, 0xC0, 0x00, 0x00
    chk_dword 642, SCRATCH + 0xB0, 0x44332211
    mov eax, cr2
    expect_eax 643, 0xDEADBEEF
    mov eax, cr3
    expect_eax 644, 0x00321000
    mov eax, cr4
    expect_eax 645, 0x00000040
    no_fault 646

    ; =====================================================================
    ; 9. MOV DR: DR0-DR3, DR6, DR7 storage; DR4/DR5 #UD unless CR4.DE=1
    ; =====================================================================
    clear_obs
    mov eax, dr6
    expect_eax 700, 0xFFFF0FF0
    mov eax, dr7
    expect_eax 701, 0x00000400
    mov eax, 0x11111111
    mov dr0, eax
    mov eax, 0x22222222
    mov dr1, eax
    mov eax, 0x33333333
    mov dr2, eax
    mov eax, 0x44444444
    mov dr3, eax
    mov eax, 0xFFFF0FF1
    mov dr6, eax
    mov eax, 0x00000401
    mov dr7, eax
    mov eax, dr0
    expect_eax 702, 0x11111111
    mov eax, dr1
    expect_eax 703, 0x22222222
    mov eax, dr2
    expect_eax 704, 0x33333333
    mov eax, dr3
    expect_eax 705, 0x44444444
    mov eax, dr6
    expect_eax 706, 0xFFFF0FF1
    mov eax, dr7
    expect_eax 707, 0x00000401
    no_fault 708

    ; DR1 is a real debug address register and reads back its stored value.
    mov eax, dr1
    expect_eax 710, 0x22222222
    mov eax, 0xCAFEBABE
    ud3 712, 0x0F, 0x21, 0xE0    ; mov eax, dr4 (DE=0)
    expect_eax 713, 0xCAFEBABE
    ud3 714, 0x0F, 0x21, 0xE8    ; mov eax, dr5 (DE=0)
    ud3 715, 0x0F, 0x21, 0x00    ; mov eax, dr0 (mem form)
    mov dr1, eax                  ; mov dr1, eax: valid DR1 write
    mov eax, dr1
    expect_eax 716, 0xCAFEBABE
    ud3 717, 0x0F, 0x23, 0xE0    ; mov dr4, eax (DE=0)
    ud3 718, 0x0F, 0x23, 0xE8    ; mov dr5, eax (DE=0)
    ud3 719, 0x0F, 0x23, 0x00    ; mov dr0, eax (mem form)
    mov eax, dr6
    expect_eax 720, 0xFFFF0FF1
    mov eax, dr7
    expect_eax 721, 0x00000401

    ; Enable CR4.DE: DR4->DR6 and DR5->DR7 aliases become accessible.
    mov eax, 0x00000048
    mov cr4, eax
    mov eax, 0xAAAA5555
    mov dr4, eax
    mov eax, dr6
    expect_eax 722, 0xAAAA5555
    mov eax, dr4
    expect_eax 723, 0xAAAA5555
    mov eax, 0x00000402
    mov dr5, eax
    mov eax, dr7
    expect_eax 724, 0x00000402
    mov eax, dr5
    expect_eax 725, 0x00000402
    mov eax, 0x5555AAAA
    mov dr6, eax
    mov eax, dr4
    expect_eax 726, 0x5555AAAA
    mov eax, 0x00000405
    mov dr7, eax
    mov eax, dr5
    expect_eax 727, 0x00000405
    ; DR1 remains an ordinary register with DE=1; memory forms stay #UD.
    mov eax, dr1
    expect_eax 728, 0xCAFEBABE
    ud3 729, 0x0F, 0x21, 0x00
    mov eax, 0x12345678
    mov dr1, eax
    mov eax, dr1
    expect_eax 730, 0x12345678
    ud3 731, 0x0F, 0x23, 0x00

    ; Clear DE again: DR4/DR5 reads and writes are #UD, DR6/DR7 retained.
    mov eax, 0x00000040
    mov cr4, eax
    ud3 732, 0x0F, 0x21, 0xE0
    ud3 733, 0x0F, 0x23, 0xE8
    ud3 734, 0x0F, 0x21, 0xE8
    ud3 735, 0x0F, 0x23, 0xE0
    mov eax, dr6
    expect_eax 736, 0x5555AAAA
    mov eax, dr7
    expect_eax 737, 0x00000405
    no_fault 738

    ; =====================================================================
    ; 10. RDTSC / RDMSR / WRMSR with single implemented MSR 0x10 (TSC)
    ; =====================================================================
    clear_obs
    rdtsc
    cmp edx, 0
    jne .tsc_hi_bad
    test eax, eax
    jz .tsc_hi_bad
    mov esi, eax
    nop
    nop
    nop
    nop
    rdtsc
    cmp edx, 0
    jne .tsc_hi_bad
    cmp eax, esi
    jbe .tsc_hi_bad
    inc dword [pass_count]
    jmp .tsc_mono_done
.tsc_hi_bad:
    fail 800
.tsc_mono_done:

    ; WRMSR 0x10 = 0 then RDMSR must return EDX=0 and a small nonzero EAX.
    xor eax, eax
    xor edx, edx
    mov ecx, 0x10
    wrmsr
    mov ecx, 0x10
    rdmsr
    cmp edx, 0
    jne .tsc_zero_bad
    test eax, eax
    jz .tsc_zero_bad
    cmp eax, 0x00100000
    jae .tsc_zero_bad
    inc dword [pass_count]
    jmp .tsc_zero_done
.tsc_zero_bad:
    fail 801
.tsc_zero_done:

    ; High half in EDX=5, low half 0x1000: low advances, high preserved.
    mov eax, 0x00001000
    mov edx, 0x00000005
    mov ecx, 0x10
    wrmsr
    nop
    nop
    mov ecx, 0x10
    rdmsr
    cmp edx, 5
    jne .tsc_split_bad
    cmp eax, 0x00001000
    jbe .tsc_split_bad
    cmp eax, 0x00100000
    jae .tsc_split_bad
    inc dword [pass_count]
    jmp .tsc_split_done
.tsc_split_bad:
    fail 802
.tsc_split_done:

    ; Carry from low to high: start at 0x5_FFFFFFF0, wait > 16 cycles.
    mov eax, 0xFFFFFFF0
    mov edx, 0x00000005
    mov ecx, 0x10
    wrmsr
    mov ecx, 64
.wait_wrap:
    dec ecx
    jnz .wait_wrap
    mov ecx, 0x10
    rdmsr
    cmp edx, 6
    jne .tsc_wrap_bad
    cmp eax, 0x00010000
    jae .tsc_wrap_bad
    inc dword [pass_count]
    jmp .tsc_wrap_done
.tsc_wrap_bad:
    fail 803
.tsc_wrap_done:
    no_fault 804

    ; RDMSR unsupported indices -> #GP(0); EDX:EAX unchanged.
    mov ecx, 0x11
    mov eax, 0x11112222
    mov edx, 0x33334444
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_rdmsr_11, .r_rdmsr_11
    rdmsr
.r_rdmsr_11:
    check_fault 810
    expect_eax 811, 0x11112222
    cmp edx, 0x33334444
    je .rdmsr_11_ok
    fail 812
.rdmsr_11_ok:
    inc dword [pass_count]

    mov ecx, 0x1B
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_rdmsr_1b, .r_rdmsr_1b
    rdmsr
.r_rdmsr_1b:
    check_fault 813
    mov ecx, 0xFFFFFFFF
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_rdmsr_ff, .r_rdmsr_ff
    rdmsr
.r_rdmsr_ff:
    check_fault 814
    mov ecx, 0x00000110
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_rdmsr_110, .r_rdmsr_110
    rdmsr
.r_rdmsr_110:
    check_fault 815

    ; WRMSR unsupported indices -> #GP(0); TSC keeps counting normally.
    mov ecx, 0x11
    mov eax, 0x12345678
    mov edx, 0x9ABCDEF0
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_wrmsr_11, .r_wrmsr_11
    wrmsr
.r_wrmsr_11:
    check_fault 816
    mov ecx, 0x10
    rdmsr
    ; High half is still 6 from the wrap test; WRMSR 0x11 must not alter it.
    cmp edx, 6
    jne .wrmsr_11_bad
    jmp .wrmsr_11_ok
.wrmsr_11_bad:
    fail 817
.wrmsr_11_ok:
    inc dword [pass_count]

    mov ecx, 0xC0000080
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_wrmsr_efer, .r_wrmsr_efer
    wrmsr
.r_wrmsr_efer:
    check_fault 818
    mov ecx, 0xFFFFFFFF
    mov dword [exp_vec], 13
    mov dword [exp_ecode], 0
    arm_fault .f_wrmsr_ff, .r_wrmsr_ff
    wrmsr
.r_wrmsr_ff:
    check_fault 819
    mov ecx, 0x10
    rdmsr
    cmp edx, 6
    jne .wrmsr_ff_bad
    jmp .wrmsr_ff_ok
.wrmsr_ff_bad:
    fail 820
.wrmsr_ff_ok:
    inc dword [pass_count]

    ; =====================================================================
    ; 11. CLTS
    ; =====================================================================
    mov eax, cr0
    or eax, 0x00000008
    mov cr0, eax
    mov eax, cr0
    expect_eax 850, 0x60000019
    clts
    mov eax, cr0
    expect_eax 851, 0x60000011
    no_fault 852

    ; =====================================================================
    ; 12. Invalid encodings (#UD) and INVLPG
    ; =====================================================================
    clear_obs
    ud3 900, 0x0F, 0x00, 0xF0    ; 0F 00 /6 reg
    ud3 901, 0x0F, 0x00, 0xF8    ; 0F 00 /7 reg
    ud7 902, 0x0F, 0x00, 0x35, 0x00, 0xC0, 0x00, 0x00 ; /6 mem
    ud3 903, 0x0F, 0x01, 0xE8    ; 0F 01 /5 reg
    ud7 904, 0x0F, 0x01, 0x2D, 0x00, 0xC0, 0x00, 0x00 ; /5 mem
    ud3 905, 0x0F, 0x01, 0xF8    ; 0F 01 /7 reg
    ud3 906, 0x0F, 0x01, 0xC0  ; SGDT reg form
    ud3 907, 0x0F, 0x01, 0xC8  ; SIDT reg form
    ud3 908, 0x0F, 0x01, 0xD0  ; LGDT reg form
    ud3 909, 0x0F, 0x01, 0xD8  ; LIDT reg form
    no_fault 910

    ; Valid INVLPG memory forms: no fault, no register/memory side effects.
    mov eax, 0x00123000
    mov ebx, 0x44556677
    invlpg [eax]
    invlpg [SCRATCH + 0x00]
    expect_eax 911, 0x00123000
    mov eax, ebx
    expect_eax 912, 0x44556677
    chk_dword 913, SCRATCH + 0x00, 0x567801FF
    no_fault 914

    ; INVLPG with DS limit 0x12345: address 0xC000 is outside -> #GP(0).
    dslimit_fault 915, .r_invlpg_ds, invlpg [SCRATCH + 0x10000], 916

    ; INVLPG real-mode #UD is covered by the testbench real-mode phases.
    ; A final INVLPG in protected mode still leaves tables intact.
    invlpg [SCRATCH + 0x20]
    pref 0xA8
    sgdt [SCRATCH + 0xA8]
    chk_sys32 917, 0xA8, 0x00B7, 0x00020000
    no_fault 918

    ; =====================================================================
    ; 13. Final architectural state for independent testbench dbg checks
    ; =====================================================================
    mov eax, 0xDEADBEEF
    mov cr2, eax
    mov eax, 0x00321000
    mov cr3, eax
    mov eax, 0x00000040
    mov cr4, eax
    mov ax, SEL_LDT
    lldt ax
    clear_obs
    no_fault 990
    sldt cx
    movzx eax, cx
    expect_eax 991, 0x00000038
    mov eax, 0x12345678
    str ax
    expect_eax 992, 0x12340048
    clear_obs
    no_fault 993
    ; Publish independently checkable counters: signature, total delivered
    ; fault-handler entries, and a zero guard word.
    mov eax, [fault_total]
    mov [SCRATCH + 0xF4], eax
    mov dword [SCRATCH + 0xF8], 0
    mov dword [SCRATCH + 0xF0], 0x600D3B03
    mov eax, 0x600D3B03
    jmp halt

halt:
    mov [final_eax], eax
    hlt
    jmp halt

; ---------------------------------------------------------------------------
; Exception handlers (ring 0). GP/NP/SS frame: [esp]=ecode, +4 EIP, +8 CS,
; +12 EFLAGS. UD frame: [esp]=EIP, +4 CS, +8 EFLAGS. Handler data accesses use
; DS=SEL_DATA; old DS is restored before IRETD.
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
    inc dword [fault_total]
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
    inc dword [fault_total]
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
    inc dword [fault_total]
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
    inc dword [fault_total]
    mov ecx, [resume_eip]
    mov [esp+12], ecx
    mov ds, bx
    pop ecx
    pop ebx
    pop eax
    iretd

; ---------------------------------------------------------------------------
; Templates copied to fixed physical addresses at boot.
%macro gate 2
    dw (%2), SEL_CODE, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt_template:
    dq 0x0000000000000000      ; 0  null
    dq 0x00CF9A000000FFFF      ; 1  0x08 code32 nonconf RX DPL0 flat
    dq 0x00CF92000000FFFF      ; 2  0x10 data32 RW DPL0 flat
    dq 0x008F9A000000FFFF      ; 3  0x18 code16 (D=0) G=1 flat DPL0
    dq 0x00CF90000000FFFF      ; 4  0x20 data32 RO DPL0 flat
    dq 0x00CFF2000000FFFF      ; 5  0x28 data32 RW DPL3 flat
    dq 0x00CFB2000000FFFF      ; 6  0x30 data32 RW DPL1 flat (AR=0xB2: P=1,DPL=1,S=1,type=2)
    dq 0x000082022000003F      ; 7  0x38 LDT base 0x22000 limit 0x3F
    dq 0x00CF12000000FFFF      ; 8  0x40 data32 RW present=0 DPL0
    dq 0x0000890030000067      ; 9  0x48 TSS32 available P DPL0 base 0x3000 lim 0x67
    dq 0x0000810030000067      ; 10 0x50 TSS16 available P DPL0 base 0x3000 lim 0x67
    dq 0x00008B0030000067      ; 11 0x58 TSS32 busy P DPL0 base 0x3000 lim 0x67
    dq 0x00008C0000000000      ; 12 0x60 32-bit call gate P DPL0
    dq 0x00008E0000000000      ; 13 0x68 32-bit interrupt gate P DPL0
    dq 0x0041920000002345      ; 14 0x70 data32 RW D=1 G=0 limit 0x12345
    dq 0x00C1920000002345      ; 15 0x78 data32 RW D=1 G=1 limit 0x12345 -> 0x12345FFF
    dq 0x00CF9F000000FFFF      ; 16 0x80 code32 conforming R=1 DPL0 flat
    dq 0x00CF9B000000FFFF      ; 17 0x88 code32 nonconf RX DPL0 flat
    dq 0x0000840000000000      ; 18 0x90 system type 4 (286 call gate) P DPL0
    dq 0x00CFD2000000FFFF      ; 19 0x98 data32 RW DPL2 flat
    dq 0x00CFFA000000FFFF      ; 20 0xA0 code32 nonconf RX DPL3 flat
    dq 0x000002022000003F      ; 21 0xA8 LDT-type present=0 DPL0 base 0x22000 lim 0x3F
    dq 0x0000090030000067      ; 22 0xB0 TSS32 available present=0 DPL0 base 0x3000 lim 0x67
gdt_template_end:
; 23 entries -> GDT limit 0xB7. Selector 0xB8 (index 23) is out of bounds.

ldt_template:
    dq 0x0000000000000000      ; 0  null
    dq 0x00CF92000000FFFF      ; 1  0x0C data32 RW DPL0 flat
    dq 0x00CF9F000000FFFF      ; 2  0x14 code32 conforming R=1 DPL0 flat
    dq 0x00CF12000000FFFF      ; 3  0x1C data32 RW present=0 DPL0
    dq 0x004B92000000BEEF      ; 4  0x24 data32 RW D=1 G=0 limit 0xBBEEF (limit[19:16]=B)
    dq 0x00008C0000000000      ; 5  0x2C 32-bit call gate P DPL0
    dq 0x00CFFB000000FFFF      ; 6  0x34 code32 nonconf RX DPL3 flat
    dq 0x00CF92000000FFFF      ; 7  0x3C data32 RW DPL0 flat
ldt_template_end:
; 8 entries -> LDT limit 0x3F. Selector 0x44 (index 8, TI=1) is out of bounds.

align 8
idt_template:
    times 6 dq 0
    gate 0x8E, exc_ud         ; vector 6
    times 4 dq 0              ; vectors 7..10
    gate 0x8E, exc_np         ; vector 11
    gate 0x8E, exc_ss         ; vector 12
    gate 0x8E, exc_gp         ; vector 13
idt_template_end:
; 14 entries -> IDT limit 0x6F.

align 8
gdtr_desc:
    dw gdt_template_end - gdt_template - 1
    dd 0x00020000
gdtr_alt:
    dw 0x01FF
    dd 0x12345678
idtr_desc:
    dw idt_template_end - idt_template - 1
    dd 0x00021000
idtr_alt:
    dw 0x03FF
    dd 0x89ABCDEF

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
fault_total: dd 0
pass_count:  dd 0
final_eax:   dd 0
