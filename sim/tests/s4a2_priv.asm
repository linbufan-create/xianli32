; s4a2_priv.asm -- S4a2-B ring3 CPL3 HLT precise #GP(0) and double-fault
; redirect directed test for the real xianli32_soc with WAKEABLE_HLT=1.
; Assemble with -DB2_MODE for B2 (IDT[13] not present) or without for B1
; (IDT[13] present interrupt gate). ASCII only.
;
; B1: ring3 executes HLT at hlt_user -> precise #GP(0), frame saved
;     EIP=hlt_user, CS=0x1B, user ESP/SS/EFLAGS and GPRs intact. The #GP
;     handler redirects the saved EIP to post_hlt_user; IRETD returns to
;     ring3; user records register/flag state and finishes through INT 0x80.
; B2: same ring3 HLT with IDT[13] absent -> #GP delivery fails, core escalates
;     to #DF(0) delivered via IDT[8], keeping saved EIP=hlt_user. The #DF
;     handler records its frame and parks; user post-HLT code never runs.
; PIT channel 0 is running (real tick pending, IRR0=1) while IF=0; no EOI
; is ever sent. The 8259 must never acknowledge IRQ0.
;
; Build: nasm -f bin -o s4a2_priv_b1.bin s4a2_priv.asm
;        nasm -f bin -DB2_MODE -o s4a2_priv_b2.bin s4a2_priv.asm
[BITS 16]
[ORG 0x1000]

%define USER_ESP     0x00078000
%define KERNEL_TOP   0x00090000
%define KERNEL_ENTRY (KERNEL_TOP - 24)
%define TSS_BASE     0x0000A000
%define GDT_BASE     0x0000C000
%define IDT_BASE     0x0000D000
%define PIC_M_CMD    0x20
%define PIT_BASE     0x40
%define PIT_COUNT    0x0300

%define SIG_B1_OK    0x0000B1A5
%define SIG_B2_OK    0x0000B2A5
%define SIG_B1_BAD   0xBAD0B1A5
%define SIG_B2_BAD   0xBAD0B2A5

; Observation / bookkeeping variables (flat physical, clear of code/tables).
%define V_COMPLETE       0x2000
%define V_FAIL_CODE      0x2004
%define V_GP_COUNT       0x2008
%define V_DF_COUNT       0x200C
%define V_INT80_COUNT    0x2010
%define V_INT80_SERVICE  0x2014
%define V_EXPECT_POST    0x2018
%define V_EXPECT_HLT     0x2020
%define V_USER_EFL       0x2024
%define V_USER_PRE       0x2028
%define V_USER_POST      0x202C
%define V_GP_ERR         0x2030
%define V_GP_EIP         0x2034
%define V_GP_CS          0x2038
%define V_GP_EFL         0x203C
%define V_GP_UESP        0x2040
%define V_GP_USS         0x2044
%define V_GP_HCS         0x2048
%define V_GP_HSS         0x204C
%define V_GP_HESP        0x2050
%define V_GP_PUSHAD_ESP  0x2054
%define V_GPR_EAX        0x2060
%define V_GPR_ECX        0x2064
%define V_GPR_EDX        0x2068
%define V_GPR_EBX        0x206C
%define V_GPR_EBP        0x2070
%define V_GPR_ESI        0x2074
%define V_GPR_EDI        0x2078
%define V_AFTER_EAX      0x2080
%define V_AFTER_EBX      0x2084
%define V_AFTER_ECX      0x2088
%define V_AFTER_EDX      0x208C
%define V_AFTER_ESI      0x2090
%define V_AFTER_EDI      0x2094
%define V_AFTER_EBP      0x2098
%define V_AFTER_ESP      0x209C
%define V_AFTER_EFL      0x20A0
%define V_DF_ERR         0x20B0
%define V_DF_EIP         0x20B4
%define V_DF_CS          0x20B8
%define V_DF_EFL         0x20BC
%define V_DF_UESP        0x20C0
%define V_DF_USS         0x20C4
%define V_DF_HCS         0x20C8
%define V_DF_HSS         0x20CC
%define V_DF_HESP        0x20D0
%define V_DF_PUSHAD_ESP  0x20D4
%define V_DF_GPR_EAX     0x20E0
%define V_DF_GPR_ECX     0x20E4
%define V_DF_GPR_EDX     0x20E8
%define V_DF_GPR_EBX     0x20EC
%define V_DF_GPR_EBP     0x20F0
%define V_DF_GPR_ESI     0x20F4
%define V_DF_GPR_EDI     0x20F8

%define POISON 0xDEADBEEF

; ---------------------------------------------------------------------------
; Real-mode entry at 0x1000 (the SoC reset stub far-jumps to 0000:1000).
; ---------------------------------------------------------------------------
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

; ---------------------------------------------------------------------------
[BITS 32]
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP

    ; Zero TSS at 0xA000, install ESP0/SS0, load TR=0x38.
    cld
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], KERNEL_TOP
    mov dword [TSS_BASE + 8], 0x10
    mov ax, 0x38
    ltr ax

    ; Initialize observation variables.
    mov dword [V_COMPLETE], 0
    mov dword [V_FAIL_CODE], 0
    mov dword [V_GP_COUNT], 0
    mov dword [V_DF_COUNT], 0
    mov dword [V_INT80_COUNT], 0
    mov dword [V_EXPECT_HLT], hlt_user
    mov dword [V_EXPECT_POST], post_hlt_user
    mov dword [V_USER_EFL], 0
    mov dword [V_USER_PRE], 0
    mov dword [V_USER_POST], POISON
    mov dword [V_AFTER_EAX], POISON
    mov dword [V_AFTER_EBX], POISON
    mov dword [V_AFTER_ECX], POISON
    mov dword [V_AFTER_EDX], POISON
    mov dword [V_AFTER_ESI], POISON
    mov dword [V_AFTER_EDI], POISON
    mov dword [V_AFTER_EBP], POISON
    mov dword [V_AFTER_ESP], POISON
    mov dword [V_AFTER_EFL], POISON

    ; Program PIT channel 0 first (mode 2, count 0x0300). Its programming
    ; glitches happen before the PIC is initialized. IF stays 0 throughout.
    mov dx, PIT_BASE + 3
    mov al, 0x34
    out dx, al
    mov dx, PIT_BASE + 0
    mov al, PIT_COUNT & 0xFF
    out dx, al
    mov al, (PIT_COUNT >> 8) & 0xFF
    out dx, al

    ; Master 8259A: ICW1 clears IRR/ISR; vector base 0x20; unmask IRQ0 only.
    mov dx, PIC_M_CMD
    mov al, 0x11
    out dx, al
    mov dx, PIC_M_CMD + 1
    mov al, 0x20
    out dx, al
    mov al, 0x04
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFE
    out dx, al

    ; Slave 8259A: all inputs masked.
    mov dx, 0xA0
    mov al, 0x11
    out dx, al
    mov dx, 0xA1
    mov al, 0x28
    out dx, al
    mov al, 0x02
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0xFF
    out dx, al

    ; Enter ring3 with IF=0, IOPL=3 (EFLAGS=0x3002).
    push dword 0x23
    push dword USER_ESP
    push dword 0x00003002
    push dword 0x1B
    push dword user_start
    iretd

; ---------------------------------------------------------------------------
; ring3 user code
; ---------------------------------------------------------------------------
user_start:
    mov ax, 0x23
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Poll the master PIC IRR (OCW3=0x0A) until the real PIT tick is latched.
    ; IOPL=3 allows IN/OUT at CPL3; IF=0 keeps the pending IRQ0 undelivered.
    mov dx, PIC_M_CMD
    mov al, 0x0A
    out dx, al
.wait_irr:
    in al, dx
    test al, 0x01
    jz .wait_irr

    ; Establish deterministic arithmetic flags (SF,OF,AF,PF set; CF,ZF clear)
    ; and capture the user-visible EFLAGS value for the frame comparison.
    mov eax, 0x7FFFFFFF
    add eax, 1
    pushfd
    pop eax
    mov [V_USER_EFL], eax

    ; Distinct GPR sentinels; none of the following MOVs alters EFLAGS.
    mov eax, 0x11111111
    mov ebx, 0x22222222
    mov ecx, 0x33333333
    mov edx, 0x44444444
    mov esi, 0x55555555
    mov edi, 0x66666666
    mov ebp, 0x77777777
    mov dword [V_USER_PRE], 0xCAFEBABE
    mov esp, USER_ESP
hlt_user:
    hlt
post_hlt_user:
    ; Only reached in B1, via the #GP handler redirecting the saved EIP.
    mov dword [V_USER_POST], 0x12345678
    mov [V_AFTER_EAX], eax
    mov [V_AFTER_EBX], ebx
    mov [V_AFTER_ECX], ecx
    mov [V_AFTER_EDX], edx
    mov [V_AFTER_ESI], esi
    mov [V_AFTER_EDI], edi
    mov [V_AFTER_EBP], ebp
    mov [V_AFTER_ESP], esp
    pushfd
    pop eax
    mov [V_AFTER_EFL], eax
    mov eax, 0x80
    int 0x80
.hang:
    jmp near .hang

; ---------------------------------------------------------------------------
; B1: #GP(0) handler, entered from ring3 via TSS stack switch.
; Entry ESP = KERNEL_TOP - 24: [esp+0]=err, +4=EIP, +8=CS, +12=EFLAGS,
; +16=old ESP, +20=old SS. After pushad add 32 to each offset; saved
; registers at [esp+28]=EAX,+24=ECX,+20=EDX,+16=EBX,+12=origESP,+8=EBP,
; +4=ESI,+0=EDI.
; ---------------------------------------------------------------------------
exc_gp:
    pushad
    mov eax, [esp+32]
    mov [V_GP_ERR], eax
    mov eax, [esp+36]
    mov [V_GP_EIP], eax
    mov eax, [esp+40]
    mov [V_GP_CS], eax
    mov eax, [esp+44]
    mov [V_GP_EFL], eax
    mov eax, [esp+48]
    mov [V_GP_UESP], eax
    mov eax, [esp+52]
    mov [V_GP_USS], eax
    mov eax, [esp+28]
    mov [V_GPR_EAX], eax
    mov eax, [esp+24]
    mov [V_GPR_ECX], eax
    mov eax, [esp+20]
    mov [V_GPR_EDX], eax
    mov eax, [esp+16]
    mov [V_GPR_EBX], eax
    mov eax, [esp+12]
    mov [V_GP_PUSHAD_ESP], eax
    mov eax, [esp+8]
    mov [V_GPR_EBP], eax
    mov eax, [esp+4]
    mov [V_GPR_ESI], eax
    mov eax, [esp]
    mov [V_GPR_EDI], eax
    xor eax, eax
    mov ax, cs
    mov [V_GP_HCS], eax
    xor eax, eax
    mov ax, ss
    mov [V_GP_HSS], eax
    mov eax, esp
    add eax, 32
    mov [V_GP_HESP], eax
    mov dword [V_GP_COUNT], 1

    ; Self-check key frame fields before redirecting.
    cmp dword [V_GP_ERR], 0
    jne .bad1
    mov eax, [V_EXPECT_HLT]
    cmp [V_GP_EIP], eax
    jne .bad2
    cmp dword [V_GP_CS], 0x1B
    jne .bad3
    cmp dword [V_GP_USS], 0x23
    jne .bad4
    cmp dword [V_GP_UESP], USER_ESP
    jne .bad5
    cmp dword [V_GP_HCS], 0x08
    jne .bad6
    cmp dword [V_GP_HSS], 0x10
    jne .bad7
    cmp dword [V_GP_HESP], KERNEL_ENTRY
    jne .bad8

    ; Redirect the ring3 return EIP to post_hlt_user, restore user GPRs,
    ; discard the hardware error code and IRETD back to ring3.
    mov dword [esp+36], post_hlt_user
    popad
    add esp, 4
    iretd

.bad1:
    mov dword [V_FAIL_CODE], 0xB101
    jmp .badpark
.bad2:
    mov dword [V_FAIL_CODE], 0xB102
    jmp .badpark
.bad3:
    mov dword [V_FAIL_CODE], 0xB103
    jmp .badpark
.bad4:
    mov dword [V_FAIL_CODE], 0xB104
    jmp .badpark
.bad5:
    mov dword [V_FAIL_CODE], 0xB105
    jmp .badpark
.bad6:
    mov dword [V_FAIL_CODE], 0xB106
    jmp .badpark
.bad7:
    mov dword [V_FAIL_CODE], 0xB107
    jmp .badpark
.bad8:
    mov dword [V_FAIL_CODE], 0xB108
.badpark:
    mov eax, SIG_B1_BAD
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; B2: #DF(0) handler. The failed #GP delivery escalates to #DF(0) with the
; original ring3 saved state; entry stack has the same six-dword layout as
; any error-code exception from ring3.
; ---------------------------------------------------------------------------
exc_df:
    pushad
    mov eax, [esp+32]
    mov [V_DF_ERR], eax
    mov eax, [esp+36]
    mov [V_DF_EIP], eax
    mov eax, [esp+40]
    mov [V_DF_CS], eax
    mov eax, [esp+44]
    mov [V_DF_EFL], eax
    mov eax, [esp+48]
    mov [V_DF_UESP], eax
    mov eax, [esp+52]
    mov [V_DF_USS], eax
    mov eax, [esp+28]
    mov [V_DF_GPR_EAX], eax
    mov eax, [esp+24]
    mov [V_DF_GPR_ECX], eax
    mov eax, [esp+20]
    mov [V_DF_GPR_EDX], eax
    mov eax, [esp+16]
    mov [V_DF_GPR_EBX], eax
    mov eax, [esp+12]
    mov [V_DF_PUSHAD_ESP], eax
    mov eax, [esp+8]
    mov [V_DF_GPR_EBP], eax
    mov eax, [esp+4]
    mov [V_DF_GPR_ESI], eax
    mov eax, [esp]
    mov [V_DF_GPR_EDI], eax
    xor eax, eax
    mov ax, cs
    mov [V_DF_HCS], eax
    xor eax, eax
    mov ax, ss
    mov [V_DF_HSS], eax
    mov eax, esp
    add eax, 32
    mov [V_DF_HESP], eax
    mov dword [V_DF_COUNT], 1

    cmp dword [V_DF_ERR], 0
    jne .bad1
    mov eax, [V_EXPECT_HLT]
    cmp [V_DF_EIP], eax
    jne .bad2
    cmp dword [V_DF_CS], 0x1B
    jne .bad3
    cmp dword [V_DF_USS], 0x23
    jne .bad4
    cmp dword [V_DF_UESP], USER_ESP
    jne .bad5
    cmp dword [V_DF_HCS], 0x08
    jne .bad6
    cmp dword [V_DF_HSS], 0x10
    jne .bad7
    cmp dword [V_DF_HESP], KERNEL_ENTRY
    jne .bad8

    ; Success: mark completion, publish signature, park in ring0 with IF=0.
    mov dword [V_COMPLETE], 1
    mov eax, SIG_B2_OK
    cli
    hlt
    jmp $

.bad1:
    mov dword [V_FAIL_CODE], 0xB201
    jmp .badpark
.bad2:
    mov dword [V_FAIL_CODE], 0xB202
    jmp .badpark
.bad3:
    mov dword [V_FAIL_CODE], 0xB203
    jmp .badpark
.bad4:
    mov dword [V_FAIL_CODE], 0xB204
    jmp .badpark
.bad5:
    mov dword [V_FAIL_CODE], 0xB205
    jmp .badpark
.bad6:
    mov dword [V_FAIL_CODE], 0xB206
    jmp .badpark
.bad7:
    mov dword [V_FAIL_CODE], 0xB207
    jmp .badpark
.bad8:
    mov dword [V_FAIL_CODE], 0xB208
.badpark:
    mov eax, SIG_B2_BAD
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; INT 0x80 completion service (DPL3 interrupt gate). B1 only.
; Entry stack from ring3 (no error code): after pushad [esp+28]=user EAX.
; ---------------------------------------------------------------------------
int80_handler:
    pushad
    mov eax, [esp+28]
    mov [V_INT80_SERVICE], eax
    mov dword [V_INT80_COUNT], 1
    cmp eax, 0x80
    jne .bad
    mov dword [V_COMPLETE], 1
    mov eax, SIG_B1_OK
    cli
    hlt
    jmp $
.bad:
    mov dword [V_FAIL_CODE], 0xB180
    mov eax, SIG_B1_BAD
    cli
    hlt
    jmp $

; ---------------------------------------------------------------------------
; Static tables
; ---------------------------------------------------------------------------
%define GDT_LIMIT (19*8 - 1)

times (TSS_BASE - 0x1000 - ($ - $$)) db 0
tss_area:
    times 0x68 db 0
times (GDT_BASE - 0x1000 - ($ - $$)) db 0
gdt:
    dq 0x0000000000000000      ; 0 0x00 null
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 flat RW (SS 0x23)
    dq 0x00CF12000000FFFF      ; 5 0x28 data32 r0 present=0
    dq 0x00CFF2000000FFFF      ; 6 0x30 data32 r3 flat RW (0x33)
    dq 0x00008900A0000067      ; 7 0x38 TSS32 available base 0xA000 limit 0x67
    dq 0x00CF7A000000FFFF      ; 8 0x40 code32 r3 present=0
    dq 0x00CF1A000000FFFF      ; 9 0x48 code32 r0 present=0
    dq 0x00CF92000000FFFF      ; 10 0x50 data32 r0 flat RW
    dq 0x00CF90000000FFFF      ; 11 0x58 data32 r0 flat RO
    dq 0x00CF72000000FFFF      ; 12 0x60 data32 r3 present=0 RW
    dq 0x00CFF0000000FFFF      ; 13 0x68 data32 r3 flat RO
    dq 0x00CF9A000000FFFF      ; 14 0x70 code32 r0 flat
    dq 0x0000000000000000      ; 15 0x78 null
    dq 0x0040FA00000000FF      ; 16 0x80 code32 r3 limit 0xFF DB=1
    dq 0x0000FA000000FFFF      ; 17 0x88 code16 r3 DB=0
    dq 0x0040920000000FFF      ; 18 0x90 data32 r0 limit 0xFFF DB=1
gdt_end:
gdtr_desc:
    dw gdt_end - gdt - 1
    dd GDT_BASE
    dd 0

%macro gate32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
idt_base:
    times 8 dq 0                    ; 0..7 absent
    gate32 0x8E, exc_df, 0x0008     ; 8 #DF present interrupt gate
    times 4 dq 0                    ; 9..12 absent
%ifdef B2_MODE
    dq 0                            ; 13 #GP gate NOT PRESENT
%else
    gate32 0x8E, exc_gp, 0x0008     ; 13 #GP present interrupt gate
%endif
    times (0x80 - 14) dq 0          ; 14..0x7F absent
    gate32 0xEE, int80_handler, 0x0008 ; 0x80 DPL3 interrupt gate
idt_end:
idtr_desc:
    dw idt_end - idt_base - 1
    dd IDT_BASE
    dd 0
