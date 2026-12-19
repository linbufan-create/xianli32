; batch4a_neg_tss.asm -- Batch 4A independent negative tests for ring3->ring0
; software INT stack switching through the TSS (contract 3.2 / 3.6 item 7).
; One binary per CASE (assembled with -DCASE=n). Each run enters ring3 through
; a valid outer IRETD, then executes INT 0x80 at fixed EIP 0x3000. The delivery
; must fail in S_INTR before any stack write: first #TS(10, err), then the
; derived #TS delivery fails again -> #DF(0), and #DF delivery fails because
; intr_vec_q==8 -> terminal S_EXC_HALT with df_halt_q=1. Expected trace events:
;   EXC#0 vec=10 has_error=1 err=<case> saved_eip=0x3000
;   EXC#1 vec=8  has_error=1 err=0      saved_eip=0x3000
; No commit trace for the INT, CPL stays 3, CS/SS/ESP stay ring3 values, the
; TSS target stack and the user old stack sentinels are untouched.
; CASE 2 (short cached TR limit) is architecturally unreachable after the new
; LTR check; the isolated testbench deposits dut.tr_limit_q=0x60 after the
; marker write 0x57 and before ring3 entry (bench-only injection).
; ASCII only.
[BITS 16]
[ORG 0x1000]

%ifndef CASE
%define CASE 1
%endif

; ---- case table ----
%if CASE = 1                 ; TR never loaded
%define USE_LTR 0
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0010
%elif CASE = 2               ; LTR ok, then TB deposits cached tr_limit=0x60
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0010
%elif CASE = 3               ; SS0 null
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0000
%elif CASE = 4               ; SS0 RPL != 0 (0x13)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0013
%elif CASE = 5               ; SS0 TI bit set (0x1C)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x001C
%elif CASE = 6               ; SS0 index beyond GDT (0x200)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0200
%elif CASE = 7               ; SS0 descriptor not present (0x40)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0040
%elif CASE = 8               ; SS0 descriptor read-only (0x30)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0030
%elif CASE = 9               ; SS0 descriptor DPL3 != 0 (0x38)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0038
%elif CASE = 10              ; SS0 descriptor is code (0x48)
%define USE_LTR 1
%define TSS_ESP0 0x00088000
%define TSS_SS0  0x0048
%elif CASE = 11              ; ESP0 < 20
%define USE_LTR 1
%define TSS_ESP0 0x00000013
%define TSS_SS0  0x0010
%elif CASE = 12              ; ESP0-1 > SS0.limit (0x100000 > 0xFFFFF)
%define USE_LTR 1
%define TSS_ESP0 0x00100001
%define TSS_SS0  0x0010
%else
%error unsupported CASE
%endif

%define USER_ESP     0x00078000
%define SETUP_TOP    0x00090000
%define TSS_STACK_S  0x00087000     ; sentinel region 0x1040 bytes to 0x8803F
%define TSS_STACK_N  (0x1040 / 4)
%define USER_SENT_S  0x00077F00     ; sentinel region 0x140 bytes to 0x7803F
%define USER_SENT_N  (0x140 / 4)
%define TSS_BASE     0x0000A000
%define GDT_BASE     0x0000C000
%define IDT_BASE     0x0000D000
%define USER_INT_EIP 0x00003000

%define OBS_SIG      0x0000B000
%define OBS_MARKER   0x0000B004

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
    mov esp, SETUP_TOP

    ; Zero and initialize the 0x68-byte TSS at 0xA000.
    cld
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], TSS_ESP0
    mov dword [TSS_BASE + 8], TSS_SS0

    mov dword [OBS_SIG], 0
    mov dword [OBS_MARKER], 0

%if USE_LTR = 1
    mov ax, 0x28
    ltr ax
%endif

    ; TSS target stack sentinel: 0x87000..0x8803F = 0xA5A5A5A5.
    mov edi, TSS_STACK_S
    mov eax, 0xA5A5A5A5
    mov ecx, TSS_STACK_N
    rep stosd
    ; User old stack sentinel: 0x77F00..0x7803F = 0x5A5A5A5A.
    mov edi, USER_SENT_S
    mov eax, 0x5A5A5A5A
    mov ecx, USER_SENT_N
    rep stosd

    ; Benchmark hook: for CASE 2 the TB deposits tr_limit_q=0x60 when it sees
    ; OBS_MARKER==0x57. For all other cases this is just an ordinary store.
    mov dword [OBS_MARKER], 0x57

    ; ring3 flat data selectors 0x23 for DS/ES/FS/GS, then outer IRETD.
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    push dword 0x23
    push dword USER_ESP
    push dword 0x00003202
    push dword 0x001B
    push dword USER_INT_EIP
    iretd

; ------------------------- ring0 fault handlers ---------------------------
; None of these may be reached in a correct run: the TSS stack switch fails
; before any frame is pushed, and the derived deliveries fail the same way.
isr_df:
    mov dword [OBS_SIG], 0xBAD0A0D8
    jmp hang
isr_ts:
    mov dword [OBS_SIG], 0xBAD0A0D0
    jmp hang
isr_np:
    mov dword [OBS_SIG], 0xBAD0A0D1
    jmp hang
isr_ss:
    mov dword [OBS_SIG], 0xBAD0A0D2
    jmp hang
isr_gp:
    mov dword [OBS_SIG], 0xBAD0A0D3
    jmp hang
svc_entry:
    mov dword [OBS_SIG], 0xBAD0A080
hang:
    cli
    hlt
    jmp $

; ------------------------- ring3 user code at 0x3000 ---------------------
times (USER_INT_EIP - 0x1000 - ($ - $$)) db 0
[BITS 32]
user_start:
    int 0x80
    ; If INT had committed or returned, make that visible.
    mov dword [OBS_SIG], 0xBAD0A0C0
    cli
    hlt
    jmp $

; ------------------------------ static data ------------------------------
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
    dq 0x000F92000000FFFF      ; 2 0x10 data32 r0 RW, G=0 limit=0xFFFFF
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 RW flat
    dq 0x00008900A0000067      ; 5 0x28 TSS32 avail base A000 limit 0x67
    dq 0x00CF90000000FFFF      ; 6 0x30 data32 r0 read-only present
    dq 0x00CFF2000000FFFF      ; 7 0x38 data32 r3 RW present (DPL3)
    dq 0x00CF12000000FFFF      ; 8 0x40 data32 r0 RW NOT present
    dq 0x00CF9A000000FFFF      ; 9 0x48 code32 r0 present readable
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
idt_base:
    times 8 dq 0                     ; 0..7 absent
    gate32 0x8E, isr_df, 0x0008      ; 8 #DF
    times 1 dq 0                     ; 9 absent
    gate32 0x8E, isr_ts, 0x0008      ; 10 #TS
    gate32 0x8E, isr_np, 0x0008      ; 11 #NP
    gate32 0x8E, isr_ss, 0x0008      ; 12 #SS
    gate32 0x8E, isr_gp, 0x0008      ; 13 #GP
    times (0x80 - 14) dq 0           ; 14..0x7F absent
    gate32 0xEE, svc_entry, 0x0008   ; 0x80 interrupt gate DPL3 -> ring0
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
