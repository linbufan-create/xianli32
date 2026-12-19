; batch4a_neg_iret_outer.asm -- Batch 4A independent negative tests for
; protected-mode 32-bit outer IRETD (contract 3.4 / 3.6 item 4 & 9).
; Runs at CPL0. Each case builds a five-dword candidate frame at FRAME
; (EIP, CS, EFLAGS, newESP, newSS), loads sentinel GPRs, sets EFLAGS=0x202,
; then executes IRETD. The bad target must raise the exact #GP/#NP/#SS on the
; current ring0 stack with saved EIP == the IRETD instruction address and must
; commit nothing: after the ring0 fault handler returns to the resume label,
; pushad+pushfd snapshot must show the original GPRs/EFLAGS, CS=0x08, SS=0x10,
; CPL=0; the five candidate slots must be byte-for-byte unchanged; the ring3
; target stack sentinel must remain 0x5A5A5A5A. Fault log record per case is
; (vector, error, saved_eip, frame_cs, frame_eflags) at FAULT_LOG.
; Success: OBS_SIG == 0x5A5A1234. ASCII only.
[BITS 16]
[ORG 0x1000]

%define SETUP_TOP    0x00090000
%define FRAME        0x0008F000     ; candidate frame lives at [ESP..ESP+19]
%define GDT_BASE     0x0000C000
%define IDT_BASE     0x0000D000
%define USER_SENT_S  0x00077F00     ; 0x140 bytes to 0x7803F
%define USER_SENT_N  (0x140 / 4)

%define OBS_SIG      0x0000B000
%define REC_BASE     0x00020000     ; 64 bytes per case
%define FAULT_CNT    0x00021000
%define VAR_RESUME   0x00021F00
%define FAULT_LOG    0x00030000     ; 32 bytes per fault

%define SENT_EAX 0x11111111
%define SENT_ECX 0x22222222
%define SENT_EDX 0x33333333
%define SENT_EBX 0x44444444
%define SENT_EBP 0x55555555
%define SENT_ESI 0x66666666
%define SENT_EDI 0x77777777
%define BASE_EFL 0x00000202

; RUN_CASE id, target_eip, cs_sel, new_esp, new_ss, expected_vec, expected_err
%macro RUN_CASE 7
%assign RECOFF ((%1 - 1) * 64)
%assign LOGOFF ((%1 - 1) * 32)
    mov esp, FRAME
    mov dword [esp + 0], %2
    mov dword [esp + 4], %3
    mov dword [esp + 8], 0x00003202
    mov dword [esp + 12], %4
    mov dword [esp + 16], %5
    mov dword [VAR_RESUME], resume_%1
    mov eax, SENT_EAX
    mov ecx, SENT_ECX
    mov edx, SENT_EDX
    mov ebx, SENT_EBX
    mov ebp, SENT_EBP
    mov esi, SENT_ESI
    mov edi, SENT_EDI
    push dword BASE_EFL
    popfd
iretd_%1:
    iretd
resume_%1:
    pushad
    pushfd
    mov esi, esp
    mov edi, REC_BASE + RECOFF
    mov ecx, 9
    cld
    rep movsd
    mov esp, SETUP_TOP
    xor eax, eax
    mov ax, cs
    mov [REC_BASE + RECOFF + 36], eax
    xor eax, eax
    mov ax, ss
    mov [REC_BASE + RECOFF + 40], eax
    xor eax, eax
    mov ax, ds
    mov [REC_BASE + RECOFF + 44], eax
    xor eax, eax
    mov ax, cs
    and eax, 3
    mov [REC_BASE + RECOFF + 48], eax
    ; candidate five-dword frame must be byte-for-byte unchanged
    cmp dword [FRAME + 0], %2
    jne near fail_frame
    cmp dword [FRAME + 4], %3
    jne near fail_frame
    cmp dword [FRAME + 8], 0x00003202
    jne near fail_frame
    cmp dword [FRAME + 12], %4
    jne near fail_frame
    cmp dword [FRAME + 16], %5
    jne near fail_frame
    ; fault log must show exactly one new entry for this IRETD
    cmp dword [FAULT_CNT], %1
    jne near fail_log
    cmp dword [FAULT_LOG + LOGOFF + 0], %6
    jne near fail_log
    cmp dword [FAULT_LOG + LOGOFF + 4], %7
    jne near fail_log
    cmp dword [FAULT_LOG + LOGOFF + 8], iretd_%1
    jne near fail_log
    cmp dword [FAULT_LOG + LOGOFF + 12], 0x00000008
    jne near fail_log
    cmp dword [FAULT_LOG + LOGOFF + 16], BASE_EFL
    jne near fail_log
%endmacro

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
    cld
    mov dword [OBS_SIG], 0
    mov dword [FAULT_CNT], 0
    ; Ring3 target stack sentinel 0x77F00..0x7803F = 0x5A5A5A5A.
    mov edi, USER_SENT_S
    mov eax, 0x5A5A5A5A
    mov ecx, USER_SENT_N
    rep stosd

    ; ---- CS negatives (newSS/newESP valid unless the case tests priority) ----
    RUN_CASE 1,  0x00001800, 0x0000, 0x00078000, 0x0023, 13, 0x00000000  ; CS=0 -> #GP(0)
    RUN_CASE 2,  0x00001800, 0x0003, 0x00078000, 0x0023, 13, 0x00000000  ; CS null RPL3 -> #GP(0)
    RUN_CASE 3,  0x00001800, 0x0083, 0x00078000, 0x0023, 13, 0x00000080  ; CS OOB -> #GP(0x80)
    RUN_CASE 4,  0x00001800, 0x001F, 0x00078000, 0x0023, 13, 0x0000001C  ; CS TI -> #GP(0x1C)
    RUN_CASE 5,  0x00001800, 0x002B, 0x00078000, 0x0023, 11, 0x00000028  ; CS not present -> #NP(0x28)
    RUN_CASE 6,  0x00001800, 0x000B, 0x00078000, 0x0023, 13, 0x00000008  ; CS RPL3/DPL0 mismatch -> #GP(8)
    RUN_CASE 7,  0x00001800, 0x0013, 0x00078000, 0x0023, 13, 0x00000010  ; data segment as CS -> #GP(0x10)
    RUN_CASE 8,  0x00001800, 0x0033, 0x00078000, 0x0023, 13, 0x00000030  ; execute-only CS -> #GP(0x30)
    RUN_CASE 9,  0x00001800, 0x003B, 0x00078000, 0x0023, 13, 0x00000038  ; conforming CS -> #GP(0x38)
    RUN_CASE 10, 0x00001800, 0x0043, 0x00078000, 0x0023, 13, 0x00000040  ; CS DB=0 -> #GP(0x40)
    RUN_CASE 11, 0x00000100, 0x004B, 0x00078000, 0x0023, 13, 0x00000048  ; EIP>CS.limit -> #GP(0x48)
    RUN_CASE 12, 0x00001800, 0x0083, 0x00078000, 0x0000, 13, 0x00000080  ; CS bad and SS bad: CS checked first

    ; ---- SS negatives (CS=0x1B ring3 code and EIP are valid) ----
    RUN_CASE 13, 0x00001800, 0x001B, 0x00078000, 0x0000, 12, 0x00000000  ; newSS=0 -> #SS(0)
    RUN_CASE 14, 0x00001800, 0x001B, 0x00078000, 0x0007, 12, 0x00000000  ; newSS null+TI+RPL3 -> #SS(0)
    RUN_CASE 15, 0x00001800, 0x001B, 0x00078000, 0x0083, 12, 0x00000080  ; newSS OOB -> #SS(0x80)
    RUN_CASE 16, 0x00001800, 0x001B, 0x00078000, 0x0027, 12, 0x00000024  ; newSS TI -> #SS(0x24)
    RUN_CASE 17, 0x00001800, 0x001B, 0x00078000, 0x0053, 12, 0x00000050  ; newSS not present -> #SS(0x50)
    RUN_CASE 18, 0x00001800, 0x001B, 0x00078000, 0x005B, 12, 0x00000058  ; newSS read-only -> #SS(0x58)
    RUN_CASE 19, 0x00001800, 0x001B, 0x00078000, 0x001B, 12, 0x00000018  ; newSS is code -> #SS(0x18)
    RUN_CASE 20, 0x00001800, 0x001B, 0x00078000, 0x0013, 12, 0x00000010  ; newSS DPL0 -> #SS(0x10)
    RUN_CASE 21, 0x00001800, 0x001B, 0x00078000, 0x0020, 12, 0x00000020  ; newSS RPL0 -> #SS(0x20)
    RUN_CASE 22, 0x00001800, 0x001B, 0x00100000, 0x0023, 12, 0x00000020  ; newESP > SS.limit -> #SS(0x20)

    cmp dword [FAULT_CNT], 22
    jne near fail_log
    xor eax, eax
    str ax
    mov [REC_BASE + 60], eax      ; TR observation (never loaded)
    mov dword [OBS_SIG], 0x5A5A1234
    cli
    hlt
    jmp $

fail_frame:
    mov dword [OBS_SIG], 0xBAD0F001
    jmp fail_halt
fail_log:
    mov eax, [FAULT_CNT]
    mov dword [OBS_SIG], 0xBAD0F002
    mov [REC_BASE + 56], eax
    jmp fail_halt
fail_halt:
    cli
    hlt
    jmp $

; ---------------------- ring0 same-level fault handlers -------------------
isr_df:
    push dword 8
    jmp isr_common
isr_ts:
    push dword 10
    jmp isr_common
isr_np:
    push dword 11
    jmp isr_common
isr_ss:
    push dword 12
    jmp isr_common
isr_gp:
    push dword 13
    jmp isr_common

isr_common:
    push eax
    push ebx
    push edx
    mov edx, [FAULT_CNT]
    cmp edx, 64
    jae isr_overflow
    mov ebx, edx
    shl ebx, 5
    add ebx, FAULT_LOG
    mov eax, [esp + 12]           ; vector pushed by stub
    mov [ebx + 0], eax
    mov eax, [esp + 16]           ; CPU error code
    mov [ebx + 4], eax
    mov eax, [esp + 20]           ; saved EIP
    mov [ebx + 8], eax
    mov eax, [esp + 24]           ; frame CS
    mov [ebx + 12], eax
    mov eax, [esp + 28]           ; frame EFLAGS
    mov [ebx + 16], eax
    inc edx
    mov [FAULT_CNT], edx
    mov eax, [VAR_RESUME]
    mov [esp + 20], eax
    pop edx
    pop ebx
    pop eax
    add esp, 8
    iretd

isr_overflow:
    mov dword [OBS_SIG], 0xBAD0F0FF
    pop edx
    pop ebx
    pop eax
    add esp, 8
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

times (GDT_BASE - 0x1000 - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0 0x00 null
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat readable
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 RW flat
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat valid target
    dq 0x004FF2000000FFFF      ; 4 0x20 data32 r3 RW limit 0xFFFFF (G=0, D/B=1)
    dq 0x00CF7A000000FFFF      ; 5 0x28 code32 r3 NOT present
    dq 0x00CFF8000000FFFF      ; 6 0x30 code32 r3 execute-only (no read)
    dq 0x00CFFE000000FFFF      ; 7 0x38 code32 r3 conforming readable
    dq 0x0000FA000000FFFF      ; 8 0x40 code32 r3 DB=0 (16-bit) readable
    dq 0x0040FA00000000FF      ; 9 0x48 code32 r3 DB=1 limit=0xFF G=0
    dq 0x00CF72000000FFFF      ; 10 0x50 data32 r3 RW NOT present
    dq 0x00CFF0000000FFFF      ; 11 0x58 data32 r3 read-only present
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
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
