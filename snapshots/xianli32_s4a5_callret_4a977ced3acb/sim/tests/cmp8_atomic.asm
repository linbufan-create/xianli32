; cmp8_atomic.asm -- directed CMPXCHG8B 64-bit store atomicity test.
; Ring-0 flat 32-bit protected mode. Five operands live at 0x5000..0x505A
; inside a 0xA5-filled guard region [0x4FF0,0x506F). The bench preloads the
; guard bytes and the old operand values before reset. A #MC handler (T1)
; and a #GP handler (misaligned T4/T5) record the saved machine state in an
; observation table and resume after the faulting CMPXCHG8B. Result blocks
; are read back by the testbench.
;
; Testbench-only fault injection: a dword store to 0x00007F00 arms/disarms
; the write-error window and bus monitor (bit0..1: 0=off, 1=poison
; [0x5004,0x5008), 2=poison [0x5045,0x5049); bit2=monitor armed bus reads).
; Armed poison makes any dmem WRITE transaction that touches the window
; return rsp.err=1 and commit zero bytes. The bench verifies that the
; misaligned cases issue zero bus reads/writes while armed and trap #GP(0).
;
; Success: EAX=0x600D8B01 then HLT. The bench performs the contract checks.
; ASCII only.
[BITS 16]
[ORG 0x1000]

%define SEL_CODE   0x08
%define SEL_DATA   0x10

%define T1         0x5000
%define T2         0x5010
%define T3         0x5020
%define T4         0x5041
%define T5         0x5053

%define GUARD_BASE 0x4FF0
%define GUARD_LEN  0x80

%define POISON_REG 0x7F00
%define RESUME_EIP 0x5FF8
%define OBS_COUNT  0x5FFC
%define OBS_BASE   0x6000
%define RES_BASE   0x6800

%define RES0       (RES_BASE + 0*64)
%define RES1       (RES_BASE + 1*64)
%define RES2       (RES_BASE + 2*64)
%define RES3       (RES_BASE + 3*64)
%define RES4       (RES_BASE + 4*64)

; Result block layout (dword slots):
;   +0 flags after resume, +4 EAX, +8 EBX, +12 ECX, +16 EDX,
;   +20 [target] readback, +24 [target+4] readback,
;   +28 expected faulting EIP label, +32 ESI, +36 EDI, +40 EBP.

%macro save_post 1
    pushfd
    pop dword [%1+0]
    mov [%1+4], eax
    mov [%1+8], ebx
    mov [%1+12], ecx
    mov [%1+16], edx
    mov [%1+32], esi
    mov [%1+36], edi
    mov [%1+40], ebp
%endmacro

%macro read_back 2
    mov eax, [%1]
    mov [%2+20], eax
    mov eax, [%1+4]
    mov [%2+24], eax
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

    ; Observation table, result blocks, guard bytes and old operand values
    ; are preloaded by the testbench. Nothing is stored here before case T1.

    ; =====================================================================
    ; Case T1: aligned, equal, high-dword write error injected.
    ; T1 = 0x5000, high dword at 0x5004 is inside poison window 1.
    ; =====================================================================
    mov dword [RESUME_EIP], t1_resume
    mov dword [RES0+28], t1_fault
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
    mov eax, 0x55667788
    mov ebx, 0xAAAAAAAA
    mov ecx, 0xBBBBBBBB
    mov edx, 0x11223344
    mov dword [POISON_REG], 1
    push dword 0x002
    popfd
t1_fault:
    cmpxchg8b [T1]
t1_resume:
    save_post RES0
    mov dword [POISON_REG], 0
    read_back T1, RES0

    ; =====================================================================
    ; Case T2: aligned, equal, no error. Must commit both dwords and set ZF.
    ; =====================================================================
    mov dword [RES1+28], 0
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
    mov eax, 0x55667788
    mov ebx, 0xDEADBEEF
    mov ecx, 0xCAFEBABE
    mov edx, 0x11223344
    push dword 0x002
    popfd
    cmpxchg8b [T2]
    save_post RES1
    read_back T2, RES1

    ; =====================================================================
    ; Case T3: aligned, not equal, no write. ZF cleared, EDX:EAX = m64.
    ; Pre-arm ZF=1 (0x046) so the cleared ZF is observable.
    ; =====================================================================
    mov dword [RES2+28], 0
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
    mov eax, 0x11111111
    mov ebx, 0x33333333
    mov ecx, 0x44444444
    mov edx, 0x22222222
    push dword 0x046
    popfd
    cmpxchg8b [T3]
    save_post RES2
    read_back T3, RES2

    ; =====================================================================
    ; Case T4: misaligned +1 (0x5041), equal. Contract: #GP(0) at the
    ; instruction start before any bus read or write, even though poison
    ; window 2 is armed and the memory operand matches EDX:EAX. No ZF, GPR
    ; or memory change; error code is 0; saved EIP is the instruction start.
    ; =====================================================================
    mov dword [RESUME_EIP], t4_resume
    mov dword [RES3+28], t4_fault
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
    mov eax, 0x55667788
    mov ebx, 0x12345678
    mov ecx, 0x9ABCDEF0
    mov edx, 0x11223344
    mov dword [POISON_REG], 6
    push dword 0x002
    popfd
t4_fault:
    cmpxchg8b [T4]
t4_resume:
    mov dword [POISON_REG], 0
    save_post RES3
    read_back T4, RES3

    ; =====================================================================
    ; Case T5: misaligned +3 (0x5053), equal. Contract: #GP(0) before any
    ; bus read or write (bus monitor armed), no ZF/GPR/memory change.
    ; =====================================================================
    mov dword [RESUME_EIP], t5_resume
    mov dword [RES4+28], t5_fault
    mov esi, 0x01020304
    mov edi, 0x05060708
    mov ebp, 0x0A0B0C0D
    mov eax, 0x55667788
    mov ebx, 0x13579BDF
    mov ecx, 0x2468ACE0
    mov edx, 0x11223344
    mov dword [POISON_REG], 4
    push dword 0x002
    popfd
t5_fault:
    cmpxchg8b [T5]
t5_resume:
    mov dword [POISON_REG], 0
    save_post RES4
    read_back T5, RES4

    ; Done: magic completion value, then halt.
    mov eax, 0x600D8B01
    hlt
    jmp $

; =========================================================================
; #MC (vector 18, no error code) handler: records fault-time machine state
; and resumes.
; =========================================================================
exc_mc:
    pushad
    ; After pushad: [esp+0]=EDI +4=ESI +8=EBP +12=origESP +16=EBX
    ;               +20=EDX +24=ECX +28=EAX +32=EIP +36=CS +40=EFLAGS
    mov eax, [OBS_COUNT]
    cmp eax, 2
    jae .mc_done
    mov ebx, eax
    shl ebx, 6
    add ebx, OBS_BASE
    mov dword [ebx+0], 18
    mov edx, [esp+32]
    mov [ebx+4], edx
    mov edx, [esp+40]
    mov [ebx+8], edx
    mov edx, [esp+28]
    mov [ebx+12], edx
    mov edx, [esp+16]
    mov [ebx+16], edx
    mov edx, [esp+24]
    mov [ebx+20], edx
    mov edx, [esp+20]
    mov [ebx+24], edx
    mov edx, [esp+4]
    mov [ebx+28], edx
    mov edx, [esp+0]
    mov [ebx+32], edx
    mov edx, [esp+8]
    mov [ebx+36], edx
    mov edx, [esp+12]
    add edx, 12
    mov [ebx+40], edx
    mov dword [ebx+44], 0
    inc eax
    mov [OBS_COUNT], eax
.mc_done:
    mov edx, [RESUME_EIP]
    mov [esp+32], edx
    popad
    iretd

; #GP (vector 13, error code) handler: same observation layout, plus the
; error code at +44. Frame after pushad: +32=error code, +36=EIP, +40=CS,
; +44=EFLAGS; the pushad-saved ESP is 16 bytes below the interrupted ESP.
exc_gp:
    pushad
    mov eax, [OBS_COUNT]
    cmp eax, 2
    jae .gp_done
    mov ebx, eax
    shl ebx, 6
    add ebx, OBS_BASE
    mov dword [ebx+0], 13
    mov edx, [esp+36]
    mov [ebx+4], edx
    mov edx, [esp+44]
    mov [ebx+8], edx
    mov edx, [esp+28]
    mov [ebx+12], edx
    mov edx, [esp+16]
    mov [ebx+16], edx
    mov edx, [esp+24]
    mov [ebx+20], edx
    mov edx, [esp+20]
    mov [ebx+24], edx
    mov edx, [esp+4]
    mov [ebx+28], edx
    mov edx, [esp+0]
    mov [ebx+32], edx
    mov edx, [esp+8]
    mov [ebx+36], edx
    mov edx, [esp+12]
    add edx, 16
    mov [ebx+40], edx
    mov edx, [esp+32]
    mov [ebx+44], edx
    inc eax
    mov [OBS_COUNT], eax
.gp_done:
    mov edx, [RESUME_EIP]
    mov [esp+36], edx
    popad
    add esp, 4
    iretd

; =========================================================================
%macro gate 2
    dw (%2), 0x0008, ((%1 & 0xFF) << 8), 0x0000
%endmacro

align 8
gdt:
    dq 0x0000000000000000      ; 0x00 null
    dq 0x00CF9A000000FFFF      ; 0x08 code32 flat ring0
    dq 0x00CF92000000FFFF      ; 0x10 data32 flat ring0 RW
gdt_end:

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

align 8
idt:
    times 13 dq 0
    gate 0x8E, exc_gp          ; vector 13 (#GP)
    times 4 dq 0
    gate 0x8E, exc_mc          ; vector 18 (#MC)
    times (256 - 19) dq 0
idt_end:

idtr_desc:
    dw idt_end - idt - 1
    dd idt
