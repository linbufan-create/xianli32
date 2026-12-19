; batch4a_neg_gate.asm -- Batch 4A execute-only code target negatives found by
; independent verification. Covers:
;   A) ring3 software INT 0x80 through a present DPL3 interrupt gate whose
;      target CS=0x33 names a present DPL3 readable=0 execute-only code
;      descriptor (access 0xF8). Must raise #GP(target&~3=0x30) during gate
;      target validation with saved EIP=the INT instruction, zero commit, no
;      entry at the gate target. Delivered #GP is logged by the ring0 handler.
;   B) ring3 same-level IRETD with CS=0x33 execute-only. Must raise #GP(0x30)
;      with saved EIP=the IRETD instruction; CPL/CS/SS/ESP/EFLAGS/GPRs and the
;      three-dword candidate frame unchanged (no partial commit), then return
;      to ring3 via the ring0 handler.
; Success: OBS_SIG=0x5A5A1234 written by ring0 svc_done via INT 0x81.
; Failure: OBS_SIG=0xBAD0E0xx and CLI/HLT in ring0 (or a bug-path marker).
; ASCII only.
[BITS 16]
[ORG 0x1000]

%define USER_ESP     0x00078000
%define KERNEL_TOP   0x00090000
%define TSS_BASE     0x0000A000
%define GDT_BASE     0x0000C000
%define IDT_BASE     0x0000D000
%define USER_CODE    0x00003000
%define CAND_ESP     (USER_ESP - 12)

; Observation area
%define OBS_SIG      0x0000B000
%define FAULT_CNT    0x0000B010
%define VAR_RESUME   0x0000B020
%define FLT_LOG      0x0000B100     ; 32-byte records: vec,err,eip,cs,efl,oldesp,oldss
%define SNAP_A       0x0000B200
%define SNAP_B       0x0000B240

%define SENT_EAX 0x11111111
%define SENT_ECX 0x22222222
%define SENT_EDX 0x33333333
%define SENT_EBX 0x44444444
%define SENT_EBP 0x55555555
%define SENT_ESI 0x66666666
%define SENT_EDI 0x77777777

%macro fail0 1
    mov dword [OBS_SIG], 0xBAD0E000 + %1
    cli
    hlt
    jmp $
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
    mov esp, KERNEL_TOP

    ; TSS at 0xA000: zero 0x68 bytes, ESP0=KERNEL_TOP, SS0=0x10.
    cld
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10

    mov dword [OBS_SIG], 0
    mov dword [FAULT_CNT], 0

    ; LTR 0x28 valid present 32-bit available TSS, limit 0x67.
    mov ax, 0x28
    ltr ax

    ; User stack sentinel 0x77E00..0x7803F = 0x5A5A5A5A. Subtest B builds a
    ; legitimate three-dword candidate frame at 0x77FF4..0x77FFF.
    mov edi, 0x00077E00
    mov eax, 0x5A5A5A5A
    mov ecx, (0x240 / 4)
    rep stosd

    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Outer IRETD ring0 -> ring3 entry at USER_CODE, EFLAGS IOPL3+IF1.
    push dword 0x23
    push dword USER_ESP
    push dword 0x00003202
    push dword 0x001B
    push dword USER_CODE
    iretd

; ------------------------------ ring0 handlers ---------------------------
isr_gp:
    push dword 13
    push eax
    push ebx
    push edx
    mov edx, [FAULT_CNT]
    cmp edx, 8
    jae handler_overflow
    mov ebx, edx
    shl ebx, 5
    add ebx, FLT_LOG
    mov eax, [esp + 12]
    mov [ebx + 0], eax
    mov eax, [esp + 16]
    mov [ebx + 4], eax
    mov eax, [esp + 20]
    mov [ebx + 8], eax
    mov eax, [esp + 24]
    mov [ebx + 12], eax
    mov eax, [esp + 28]
    mov [ebx + 16], eax
    mov eax, [esp + 32]
    mov [ebx + 20], eax
    mov eax, [esp + 36]
    mov [ebx + 24], eax
    inc edx
    mov [FAULT_CNT], edx
    mov eax, [VAR_RESUME]
    mov [esp + 20], eax
    pop edx
    pop ebx
    pop eax
    add esp, 8
    iretd

handler_overflow:
    mov dword [OBS_SIG], 0xBAD0E0FF
    pop edx
    pop ebx
    pop eax
    add esp, 8
    cli
    hlt
    jmp $

svc_done:
    mov dword [OBS_SIG], 0x5A5A1234
    cli
    hlt
    jmp $

; ------------------------------ ring3 code --------------------------------
times (USER_CODE - 0x1000 - ($ - $$)) db 0
[BITS 32]
user_start:
    ; ================= subtest A: INT gate execute-only target ============
    mov esp, USER_ESP
    mov dword [VAR_RESUME], resume_A
    mov eax, SENT_EAX
    mov ecx, SENT_ECX
    mov edx, SENT_EDX
    mov ebx, SENT_EBX
    mov ebp, SENT_EBP
    mov esi, SENT_ESI
    mov edi, SENT_EDI
int_a:
    int 0x80
    ; Bug path: with the acc[1] check missing the gate is accepted and the
    ; CPU enters bug_gate_target with CS=0x33 instead of faulting.
    jmp bug_gate_target

resume_A:
    mov [SNAP_A + 0], eax
    mov [SNAP_A + 4], ecx
    mov [SNAP_A + 8], edx
    mov [SNAP_A + 12], ebx
    mov [SNAP_A + 16], ebp
    mov [SNAP_A + 20], esi
    mov [SNAP_A + 24], edi
    mov [SNAP_A + 28], esp
    pushfd
    pop eax
    mov [SNAP_A + 32], eax
    xor eax, eax
    mov ax, cs
    mov [SNAP_A + 36], eax
    xor eax, eax
    mov ax, ss
    mov [SNAP_A + 40], eax
    xor eax, eax
    mov ax, cs
    and eax, 3
    mov [SNAP_A + 44], eax

    ; Subtest A must have logged exactly one #GP(0x30) with saved EIP=int_a,
    ; frame CS=0x1B, EFLAGS=0x3202, old ESP=USER_ESP, old SS=0x23.
    cmp dword [FAULT_CNT], 1
    jne near fail_a_count
    cmp dword [FLT_LOG + 0], 13
    jne near fail_a_vec
    cmp dword [FLT_LOG + 4], 0x00000030
    jne near fail_a_err
    cmp dword [FLT_LOG + 8], int_a
    jne near fail_a_eip
    cmp dword [FLT_LOG + 12], 0x0000001B
    jne near fail_a_cs
    cmp dword [FLT_LOG + 16], 0x00003202
    jne near fail_a_efl
    cmp dword [FLT_LOG + 20], USER_ESP
    jne near fail_a_oesp
    cmp dword [FLT_LOG + 24], 0x00000023
    jne near fail_a_oss

    ; ================= subtest B: same-level IRETD execute-only ==========
    mov esp, USER_ESP
    mov dword [VAR_RESUME], resume_B
    mov eax, SENT_EAX
    mov ecx, SENT_ECX
    mov edx, SENT_EDX
    mov ebx, SENT_EBX
    mov ebp, SENT_EBP
    mov esi, SENT_ESI
    mov edi, SENT_EDI
    push dword 0x00003202          ; canonical IOPL3/IF1 flags after resume_A's checks
    popfd
    push dword 0x00000002          ; popped EFLAGS image (IF0)
    push dword 0x00000033          ; CS execute-only RPL3/DPL3
    push dword bug_same_target     ; popped EIP
iretd_B:
    iretd
    ; Bug path: accepted IRETD jumps to bug_same_target with CS=0x33.
    jmp fail_same_accepted

resume_B:
    mov [SNAP_B + 0], eax
    mov [SNAP_B + 4], ecx
    mov [SNAP_B + 8], edx
    mov [SNAP_B + 12], ebx
    mov [SNAP_B + 16], ebp
    mov [SNAP_B + 20], esi
    mov [SNAP_B + 24], edi
    mov [SNAP_B + 28], esp
    pushfd
    pop eax
    mov [SNAP_B + 32], eax
    xor eax, eax
    mov ax, cs
    mov [SNAP_B + 36], eax
    xor eax, eax
    mov ax, ss
    mov [SNAP_B + 40], eax
    xor eax, eax
    mov ax, cs
    and eax, 3
    mov [SNAP_B + 44], eax

    ; Candidate three-dword frame at CAND_ESP must be untouched.
    cmp dword [CAND_ESP + 0], bug_same_target
    jne near fail_b_frame0
    cmp dword [CAND_ESP + 4], 0x00000033
    jne near fail_b_frame1
    cmp dword [CAND_ESP + 8], 0x00000002
    jne near fail_b_frame2

    ; Second logged fault: #GP(0x30), saved EIP=iretd_B, frame CS=0x1B,
    ; EFLAGS=0x3202, old ESP=CAND_ESP, old SS=0x23.
    cmp dword [FAULT_CNT], 2
    jne near fail_b_count
    cmp dword [FLT_LOG + 32 + 0], 13
    jne near fail_b_vec
    cmp dword [FLT_LOG + 32 + 4], 0x00000030
    jne near fail_b_err
    cmp dword [FLT_LOG + 32 + 8], iretd_B
    jne near fail_b_eip
    cmp dword [FLT_LOG + 32 + 12], 0x0000001B
    jne near fail_b_cs
    cmp dword [FLT_LOG + 32 + 16], 0x00003202
    jne near fail_b_efl
    cmp dword [FLT_LOG + 32 + 20], CAND_ESP
    jne near fail_b_oesp
    cmp dword [FLT_LOG + 32 + 24], 0x00000023
    jne near fail_b_oss

    ; Ask ring0 to record success and halt.
    mov dword [VAR_RESUME], 0
    int 0x81
    jmp fail_done

; ---- bug-path markers (only reachable if the RTL wrongly accepts 0x33) ----
bug_gate_target:
    mov dword [OBS_SIG], 0xBAD0E0A1
    cli
    hlt
    jmp $
bug_same_target:
    mov dword [OBS_SIG], 0xBAD0E0B1
    cli
    hlt
    jmp $

fail_a_count:
    fail0 0xA1
fail_a_vec:
    fail0 0xA2
fail_a_err:
    fail0 0xA3
fail_a_eip:
    fail0 0xA4
fail_a_cs:
    fail0 0xA5
fail_a_efl:
    fail0 0xA6
fail_a_oesp:
    fail0 0xA7
fail_a_oss:
    fail0 0xA8
fail_same_accepted:
    fail0 0xB0
fail_b_frame0:
    fail0 0xB1
fail_b_frame1:
    fail0 0xB2
fail_b_frame2:
    fail0 0xB3
fail_b_count:
    fail0 0xB4
fail_b_vec:
    fail0 0xB5
fail_b_err:
    fail0 0xB6
fail_b_eip:
    fail0 0xB7
fail_b_cs:
    fail0 0xB8
fail_b_efl:
    fail0 0xB9
fail_b_oesp:
    fail0 0xBA
fail_b_oss:
    fail0 0xBB
fail_done:
    fail0 0xBF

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
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat valid
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 RW valid
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat valid handler return
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 RW valid handler return
    dq 0x00008900A0000067      ; 5 0x28 TSS32 available base A000 limit 0x67
    dq 0x00CFF8000000FFFF      ; 6 0x30 code32 r3 exec-only (readable=0)
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
idt_base:
    times 13 dq 0                    ; 0..12 absent
    gate32 0x8E, isr_gp, 0x0008      ; 13 #GP ring0 interrupt gate
    times (0x80 - 14) dq 0           ; 14..0x7F absent
    gate32 0xEE, bug_gate_target, 0x0033 ; 0x80 DPL3 gate, exec-only target CS
    gate32 0xEE, svc_done, 0x0008    ; 0x81 DPL3 gate, valid ring0 target
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
