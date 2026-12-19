; batch4a_tss.asm -- Batch 4A directed TSS LTR negative selftest (ring0).
; Covers contract 3.2: LTR accepts only present 32-bit available TSS (type 9)
; with limit >= 0x67. Short limit -> #TS(src&~3); type != 9 (16-bit type 1
; and busy type 0xB) -> #GP(src&~3); not present -> #NP(src&~3); all failures
; commit nothing (TR and descriptor access bytes unchanged). Valid LTR 0x28
; (TSS at 0xA000, limit 0x67, type 9) marks busy and loads TR. ASCII only.
[BITS 16]
[ORG 0x1000]

%define KERNEL_TOP 0x00090000
%define TSS_BASE   0x0000A000
%define GDT_BASE   0x0000C000
%define IDT_BASE   0x0000D000

%define OBS_SIG    0x0000B000
%define OBS_VEC    0x0000B004
%define OBS_ERR    0x0000B008
%define OBS_CNT    0x0000B00C
%define OBS_LOG    0x0000B100
%define OBS_BUSY   0x0000B800
%define OBS_TR     0x0000B804
%define OBS_TR_PRE 0x0000B808
%define VAR_RESUME 0x0000E000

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
    jmp dword 0x08:pm_entry

[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP

    ; Zero the 0x68-byte TSS at 0xA000 and set ESP0/SS0.
    cld
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10

    mov dword [OBS_CNT], 0
    mov dword [OBS_VEC], 0
    mov dword [OBS_ERR], 0
    mov dword [OBS_SIG], 0
    mov dword [OBS_TR], 0
    mov dword [OBS_TR_PRE], 0xFFFFFFFF

    ; 1) LTR 0x30: present TSS32 type9 but limit 0x60 < 0x67 -> #TS(0x30).
    mov dword [VAR_RESUME], after_short
    mov ax, 0x30
    ltr ax
    jmp fail_short
after_short:

    ; 2) LTR 0x38: present 16-bit available TSS type1 -> #GP(0x38).
    mov dword [VAR_RESUME], after_type1
    mov ax, 0x38
    ltr ax
    jmp fail_type1
after_type1:

    ; 3) LTR 0x40: present busy TSS32 type0xB -> #GP(0x40).
    mov dword [VAR_RESUME], after_busy
    mov ax, 0x40
    ltr ax
    jmp fail_busy
after_busy:

    ; 4) LTR 0x48: not-present TSS32 type9 -> #NP(0x48).
    mov dword [VAR_RESUME], after_np
    mov ax, 0x48
    ltr ax
    jmp fail_np
after_np:

    ; No failure may commit TR.
    xor eax, eax
    str ax
    mov [OBS_TR_PRE], eax
    cmp eax, 0
    jne fail_tr_pre

    ; 5) Valid LTR 0x28: present TSS32 type9 limit 0x67 -> success.
    mov ax, 0x28
    ltr ax
    mov eax, [GDT_BASE + 5*8 + 4]
    mov [OBS_BUSY], eax
    and eax, 0x0000FF00
    cmp eax, 0x00008B00
    jne fail_busybit
    xor eax, eax
    str ax
    mov [OBS_TR], eax
    cmp eax, 0x28
    jne fail_tr

    mov dword [OBS_SIG], 0x5A5A1234
    cli
    hlt
    jmp $

fail_short:
    mov dword [OBS_SIG], 0xBAD01001
    jmp fail0
fail_type1:
    mov dword [OBS_SIG], 0xBAD01002
    jmp fail0
fail_busy:
    mov dword [OBS_SIG], 0xBAD01003
    jmp fail0
fail_np:
    mov dword [OBS_SIG], 0xBAD01004
    jmp fail0
fail_tr_pre:
    mov dword [OBS_SIG], 0xBAD01005
    jmp fail0
fail_busybit:
    mov dword [OBS_SIG], 0xBAD01006
    jmp fail0
fail_tr:
    mov dword [OBS_SIG], 0xBAD01007
    jmp fail0
fail0:
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; Ring0 same-level exception handlers: CPU frame is EIP, CS, EFLAGS, err.
; Stub pushes vector; common logs (vector, error), then returns to VAR_RESUME.
; After three pushes (eax,ebx,edx) at entry S: [esp+12]=vec, +16=err, +20=EIP.
; ---------------------------------------------------------------------------
isr_ts:
    push dword 10
    jmp isr_common
isr_np:
    push dword 11
    jmp isr_common
isr_gp:
    push dword 13
    jmp isr_common

isr_common:
    push eax
    push ebx
    push edx
    mov edx, [OBS_CNT]
    cmp edx, 16
    jae isr_overflow
    mov ebx, edx
    shl ebx, 3
    add ebx, OBS_LOG
    mov eax, [esp+12]
    mov [ebx+0], eax
    mov [OBS_VEC], eax
    mov eax, [esp+16]
    mov [ebx+4], eax
    mov [OBS_ERR], eax
    inc edx
    mov [OBS_CNT], edx
    mov eax, [VAR_RESUME]
    mov [esp+20], eax
    pop edx
    pop ebx
    pop eax
    add esp, 8
    iretd

isr_overflow:
    mov dword [OBS_SIG], 0xBAD02000
    mov dword [OBS_CNT], edx
    pop edx
    pop ebx
    pop eax
    add esp, 8
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; Static data
; ---------------------------------------------------------------------------
%macro gate32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

times (TSS_BASE - 0x1000 - ($ - $$)) db 0
tss_area:
    times 0x68 db 0

times (GDT_BASE - 0x1000 - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0 0x00 null
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 flat RW
    dq 0x00008900A0000067      ; 5 0x28 TSS32 available base 0xA000 limit 0x67
    dq 0x00008900A0000060      ; 6 0x30 TSS32 type9 base 0xA000 limit 0x60 (short)
    dq 0x00008100A0000067      ; 7 0x38 TSS16 available type1 base 0xA000 limit 0x67
    dq 0x00008B00A0000067      ; 8 0x40 TSS32 busy type0xB base 0xA000 limit 0x67
    dq 0x00000900A0000067      ; 9 0x48 TSS32 type9 NOT present base 0xA000 limit 0x67
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
idt_base:
    times 10 dq 0                       ; 0..9 absent
    gate32 0x8E, isr_ts, 0x0008         ; 10 #TS
    gate32 0x8E, isr_np, 0x0008         ; 11 #NP
    dq 0                                ; 12 #SS absent
    gate32 0x8E, isr_gp, 0x0008         ; 13 #GP
    times (64 - 14) dq 0                ; 14..63 absent
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
