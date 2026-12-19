; batch4b_s2_main.asm -- Batch 4B S2 directed self-test.
; CPL0 flat supervisor matrix with CR0.WP=0/1, CPL3 user read/write/fetch
; success and #PF error codes (U/S, RW, WP, two-level AND, I/D), COW / PTE
; repair + IRETD retry (ordinary mov, REP MOVSD partial completion, push,
; call), zero side effects of faulting instructions (GPR/EFLAGS/memory/ESP),
; #PF delivery from CPL3 through ring0 IDT/GDT/TSS/frame, software INT from
; CPL3 back to ring0, and outer IRETD return to CPL3.
; ASCII only. ORG 0x1000 flat image.
[BITS 16]
[ORG 0x1000]
%include "batch4b_s2_common.inc"

%define UV(lbl) (UCODE_BASE + (lbl) - user_src)
%define FLAGS_SENT 0x00000017

; K_OBS slots (0xB800..).
%define K_CR0_PG          (K_OBS + 0x00)
%define K_WP0_W_SUPRO     (K_OBS + 0x04)
%define K_WP0_W_USRRO     (K_OBS + 0x08)
%define K_WP0_W_PDERO     (K_OBS + 0x0C)
%define K_WP0_W_SUPRW     (K_OBS + 0x10)
%define K_WP0_R_SUPRO     (K_OBS + 0x14)
%define K_CR0_WP1         (K_OBS + 0x18)
%define K_WP1_W_SUPRO_RB  (K_OBS + 0x1C)
%define K_WP1_W_USRRO_RB  (K_OBS + 0x20)
%define K_WP1_W_PDERO_RB  (K_OBS + 0x24)
%define K_WP1_W_USRRW     (K_OBS + 0x28)
%define K_WP1_W_SUPRW     (K_OBS + 0x2C)
%define K_WP1_R_USRRO     (K_OBS + 0x30)
%define K_CR0_RESTORE     (K_OBS + 0x34)
%define K_SUP_CALL_USR    (K_OBS + 0x38)
%define K_RET_A_EAX       (K_OBS + 0x3C)
%define K_RET_A_EBX       (K_OBS + 0x40)
%define K_RET_A_CS        (K_OBS + 0x44)
%define K_RET_B_EAX       (K_OBS + 0x48)
%define K_RET_D_EAX       (K_OBS + 0x4C)
%define K_RET_D_CS        (K_OBS + 0x50)
%define K_RET_E_EAX       (K_OBS + 0x54)
%define K_RET_E_EIP       (K_OBS + 0x58)

; Expected saved-EIP table indices (EXPT_BASE, filled by kernel).
%define E_K1        0
%define E_K2        1
%define E_K3        2
%define E_ADD       3
%define E_INC       4
%define E_CMPXCHG   5
%define E_CMPXCHG8B 6
%define E_COW       7
%define E_WRSUP     8
%define E_WRSUPRO   9
%define E_RDSUP     10
%define E_RDSUPRO   11
%define E_RDPT2_1   12
%define E_WRPT2_1   13
%define E_PREP1     14
%define E_PUSHCOW   15
%define E_PREP2     16
%define E_CALLCOW   17
%define E_REP       18
%define E_PREP3     19
%define E_REPZ      20
%define E_B1        21
%define E_B2        22
%define E_B3        23
%define E_B4        24
%define E_D1        25
%define E_D2        26
%define E_D3        27
%define E_D4        28
%define E_CRET      29
%define E_CAFTER    30
%define E_IRET      31

%macro SETEXPT 2
    mov dword [EXPT_BASE + (%1)*4], %2
%endmacro

; Kernel-mode skip fault setup (resume = kernel identity label).
%macro KSET 1
    mov dword [K_CTL_ACTION], 0
    mov dword [K_CTL_RESUME], %1
    mov dword [K_CTL_FIXADDR], 0
    mov dword [K_CTL_FIXVAL], 0
    mov dword [K_CTL_PEEK], 1
%endmacro

; User-mode control macros (user alias U_CTL).
%macro USET_SKIP 1
    mov dword [U_CTL+0x00], 0
    mov dword [U_CTL+0x04], UV(%1)
    mov dword [U_CTL+0x08], 0
    mov dword [U_CTL+0x0C], 0
    mov dword [U_CTL+0x10], 1
%endmacro

%macro USET_SKIP_NP 1
    mov dword [U_CTL+0x00], 0
    mov dword [U_CTL+0x04], UV(%1)
    mov dword [U_CTL+0x08], 0
    mov dword [U_CTL+0x0C], 0
    ; cr2 page is not present: disable the handler's diagnostic peek so the
    ; Ring0 handler does not fault on [cr2&~3] itself.
    mov dword [U_CTL+0x10], 0
%endmacro

%macro USET_FIX 2
    mov dword [U_CTL+0x00], 1
    mov dword [U_CTL+0x08], %1
    mov dword [U_CTL+0x0C], %2
    mov dword [U_CTL+0x10], 1
%endmacro

%macro USET_PATCHSKIP 3
    mov dword [U_CTL+0x00], 0
    mov dword [U_CTL+0x04], UV(%1)
    mov dword [U_CTL+0x08], %2
    mov dword [U_CTL+0x0C], %3
    mov dword [U_CTL+0x10], 1
%endmacro

%macro SETSENT 0
    mov eax, 0xAAAA0001
    mov ebx, 0xBBBB0002
    mov ecx, 0xCCCC0003
    mov edx, 0xDDDD0004
    mov esi, 0xEEEE0005
    mov edi, 0xFFFF0006
    mov ebp, 0x12340007
    push dword FLAGS_SENT
    popfd
%endmacro

; Same register/EFLAGS sentinel as SETSENT (CF=PF=AF=1 -> EFLAGS 0x17) but
; without touching the stack, so a subsequent PUSH/CALL can be the very first
; instruction to fault on a read-only or COW stack page.
%macro SETSENT_NS 0
    mov eax, 0x00001500
    sahf
    mov eax, 0xAAAA0001
    mov ebx, 0xBBBB0002
    mov ecx, 0xCCCC0003
    mov edx, 0xDDDD0004
    mov esi, 0xEEEE0005
    mov edi, 0xFFFF0006
    mov ebp, 0x12340007
%endmacro

; Capture GPRs + EFLAGS + original ESP at a resume point without disturbing
; the state (pushad frame is read back, popad restores registers).
%macro CAPTURE 1
    pushad
    pushfd
    pop edx
    mov [URES + %1 + 0], edx
    mov eax, [esp + 28]
    mov [URES + %1 + 4], eax
    mov eax, [esp + 24]
    mov [URES + %1 + 8], eax
    mov eax, [esp + 20]
    mov [URES + %1 + 12], eax
    mov eax, [esp + 16]
    mov [URES + %1 + 16], eax
    mov eax, [esp + 8]
    mov [URES + %1 + 20], eax
    mov eax, [esp + 4]
    mov [URES + %1 + 24], eax
    mov eax, [esp + 0]
    mov [URES + %1 + 28], eax
    mov eax, [esp + 12]
    mov [URES + %1 + 32], eax
    popad
%endmacro

; ===========================================================================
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
    jmp dword SEL_KCODE:pm_entry

[BITS 32]
pm_entry:
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, KERNEL_TOP
    cld

    ; TSS: zero 0x68 bytes at 0xA000, set ESP0/SS0.
    mov edi, TSS_BASE
    xor eax, eax
    mov ecx, 0x68 / 4
    rep stosd
    mov dword [TSS_BASE + 4], ISR_STACK_TOP
    mov dword [TSS_BASE + 8], SEL_KDATA
    mov ax, SEL_TSS
    ltr ax

    ; Clear observation block (0xB000..0xBFFF) and log area (0x80000..0x83FFF).
    mov edi, 0x0000B000
    xor eax, eax
    mov ecx, 0x1000 / 4
    rep stosd
    mov edi, PFLOG
    mov ecx, (PFLOG_MAX * 64) / 4
    rep stosd

    ; Zero page tables and user physical pages (paging off, identity).
    mov edi, PD_PA
    xor eax, eax
    mov ecx, 4 * 1024 / 4
    rep stosd
    mov edi, 0x00030000
    mov ecx, 16 * 1024 / 4
    rep stosd

    ; Copy user code blob to physical 0x30000.
    mov esi, user_src
    mov edi, 0x00030000
    mov ecx, (user_end - user_src + 3) / 4
    rep movsd

    ; ---------------- page tables ----------------
    ; PT0: identity map phys 0..0xFFFFF, supervisor RW present.
    mov edi, PT0_PA
    xor ecx, ecx
pt0_loop:
    mov eax, ecx
    shl eax, 12
    or eax, 0x00000003
    mov [edi + ecx*4], eax
    inc ecx
    cmp ecx, 256
    jb pt0_loop
    ; GDT page (linear 0xC000) is user-readable so CPL3 can reload segment
    ; registers through the uniform two-level paging check.
    mov dword [PT0_PA + 12*4], 0x0000C007

    ; PD: [0] -> PT0 supervisor RW; [1] -> PT1 user RW; [2] -> PT2 (variable).
    ; PD[0] U/S=1 but PT0 entries stay supervisor except the GDT page above.
    mov dword [PD_PA + 0*4], 0x00021007
    mov dword [PD_PA + 1*4], 0x00022007
    mov dword [PD_PA + 2*4], 0x00023005

    ; PT1 entries (region A, user linear 0x00400000 + idx*0x1000).
    mov dword [PT1_PTE(I_CODE0)], 0x00030005
    mov dword [PT1_PTE(I_CODE1)], 0x00031005
    mov dword [PT1_PTE(I_CODE2)], 0x00032005
    mov dword [PT1_PTE(I_CTL)],   0x00033007
    mov dword [PT1_PTE(I_STACK)], 0x00034007
    mov dword [PT1_PTE(I_DATARO)],0x00035005
    mov dword [PT1_PTE(I_SUPRW)], 0x00036003
    mov dword [PT1_PTE(I_SUPRO)], 0x00037001
    mov dword [PT1_PTE(I_RES)],   0x00038007
    mov dword [PT1_PTE(I_REP1)],  0x00039007
    mov dword [PT1_PTE(I_REP2)],  0x0003A005
    mov dword [PT1_PTE(I_FUNC)],  0x0003B007
    mov dword [PT1_PTE(I_FRESHA)],0x0003C007
    mov dword [PT1_PTE(I_FRESHB)],0x0003D007
    ; idx 0x08 left non-present.

    ; PT2 entries (region B, linear 0x00800000 / 0x00801000).
    mov dword [PT2_PTE(0)], 0x0003E007
    mov dword [PT2_PTE(1)], 0x0003F003

    ; ---------------- physical data pages ----------------
    ; DATA_RO page phys 0x35000: pattern, first two dwords sentinels.
    mov edi, 0x00035000
    mov eax, 0xC0C0C0C0
    mov ecx, 1024
    rep stosd
    mov dword [0x00035000], 0xCAFEBABE
    mov dword [0x00035004], 0x0BADF00D
    ; SUP_RW phys 0x36000 first dword sentinel.
    mov dword [0x00036000], 0x51525354
    ; SUP_RO phys 0x37000 first dword sentinel (later 0xA1).
    mov dword [0x00037000], 0x66666666
    ; Stack phys 0x34000: fill 0x5A5A5A5A.
    mov edi, 0x00034000
    mov eax, 0x5A5A5A5A
    mov ecx, 1024
    rep stosd
    ; REP1 phys 0x39000: fill 0x39393939.
    mov edi, 0x00039000
    mov eax, 0x39393939
    mov ecx, 1024
    rep stosd
    ; REP2 phys 0x3A000: fill 0x3A3A3A3A.
    mov edi, 0x0003A000
    mov eax, 0x3A3A3A3A
    mov ecx, 1024
    rep stosd
    ; U_CTL/results page phys 0x38000: patterned scratch at +0x800 for REP source.
    mov dword [0x00038800], 0x11111111
    mov dword [0x00038804], 0x22222222
    mov dword [0x00038808], 0x33333333
    mov dword [0x0003880C], 0x44444444
    ; Region B data pages.
    mov dword [0x0003E000], 0x8E8E8E8E
    mov dword [0x0003F000], 0x9F9F9F9F
    ; USR_FUNC page phys 0x3B000: mov eax,0x1234 ; ret
    mov dword [0x0003B000], 0x001234B8
    mov byte  [0x0003B004], 0xC3

    ; ---------------- enable paging ----------------
    mov eax, PD_PA
    mov cr3, eax
    mov eax, cr0
    or eax, PG_BIT
    mov cr0, eax
    jmp short after_pg
after_pg:
    mov eax, cr0
    mov [K_CR0_PG], eax

    ; ======================= KERNEL PHASE 1 =======================
    ; CR0.WP=0 supervisor flat matrix.
    KSET k_res_wp0_1
k_res_wp0_1:
    ; fallthrough dummy (no fault expected)
    jmp k_sup_wp0_go
k_sup_wp0_go:
    mov dword [SUP_RO], 0x000000A1
    mov eax, [SUP_RO]
    mov [K_WP0_W_SUPRO], eax
    mov [K_WP0_R_SUPRO], eax
    mov dword [DATA_RO], 0x000000A2
    mov eax, [DATA_RO]
    mov [K_WP0_W_USRRO], eax
    mov dword [B0_LIN], 0x000000A3
    mov eax, [B0_LIN]
    mov [K_WP0_W_PDERO], eax
    mov dword [SUP_RW + 0x100], 0x000000A4
    mov eax, [SUP_RW + 0x100]
    mov [K_WP0_W_SUPRW], eax

    ; Supervisor fetch from a user-accessible page (legacy rules allow it).
    xor eax, eax
    call USR_FUNC
    mov [K_SUP_CALL_USR], eax

    ; CR0.WP=1.
    mov eax, CR0_BASE_WP
    mov cr0, eax
    mov eax, cr0
    mov [K_CR0_WP1], eax

    ; K1: supervisor write to supervisor RO page (PTE RO, US=0) -> #PF(3).
    KSET k_res_wp1_1
k_fault_wp1_1:
    mov dword [SUP_RO], 0xDEAD0001
k_res_wp1_1:
    mov eax, [SUP_RO]
    mov [K_WP1_W_SUPRO_RB], eax

    ; K2: supervisor write to user RO page (PTE RO, US=1) -> #PF(3).
    KSET k_res_wp1_2
k_fault_wp1_2:
    mov dword [DATA_RO], 0xDEAD0002
k_res_wp1_2:
    mov eax, [DATA_RO]
    mov [K_WP1_W_USRRO_RB], eax

    ; K3: supervisor write where only PDE.RW=0 (PTE RW=1) -> #PF(3).
    KSET k_res_wp1_3
k_fault_wp1_3:
    mov dword [B0_LIN], 0xDEAD0003
k_res_wp1_3:
    mov eax, [B0_LIN]
    mov [K_WP1_W_PDERO_RB], eax

    ; Positive WP=1 supervisor writes: both levels RW=1.
    mov dword [URES + 0x200], 0xC0FFEE01
    mov eax, [URES + 0x200]
    mov [K_WP1_W_USRRW], eax
    mov dword [SUP_RW + 0x100], 0xC0FFEE02
    mov eax, [SUP_RW + 0x100]
    mov [K_WP1_W_SUPRW], eax
    ; Positive WP=1 supervisor read of user RO page.
    mov eax, [DATA_RO]
    mov [K_WP1_R_USRRO], eax

    ; Restore CR0.WP=0 and pristine data.
    mov eax, CR0_BASE_PG
    mov cr0, eax
    mov eax, cr0
    mov [K_CR0_RESTORE], eax
    mov dword [DATA_RO], 0xCAFEBABE
    mov dword [DATA_RO + 4], 0x0BADF00D
    mov dword [B0_LIN], 0x8E8E8E8E
    ; PDE[2] user RW for session A.
    mov dword [PD_PA + 2*4], 0x00023007

    ; ---------------- expected-EIP table for the TB ----------------
    SETEXPT E_K1, k_fault_wp1_1
    SETEXPT E_K2, k_fault_wp1_2
    SETEXPT E_K3, k_fault_wp1_3
    SETEXPT E_ADD, UV(f_add)
    SETEXPT E_INC, UV(f_inc)
    SETEXPT E_CMPXCHG, UV(f_cmpxchg)
    SETEXPT E_CMPXCHG8B, UV(f_cmpxchg8b)
    SETEXPT E_COW, UV(f_cow)
    SETEXPT E_WRSUP, UV(f_wrsup)
    SETEXPT E_WRSUPRO, UV(f_wrsupro)
    SETEXPT E_RDSUP, UV(f_rdsup)
    SETEXPT E_RDSUPRO, UV(f_rdsupro)
    SETEXPT E_RDPT2_1, UV(f_rdpt2_1)
    SETEXPT E_WRPT2_1, UV(f_wrpt2_1)
    SETEXPT E_PREP1, UV(f_prep1)
    SETEXPT E_PUSHCOW, UV(f_pushcow)
    SETEXPT E_PREP2, UV(f_prep2)
    SETEXPT E_CALLCOW, UV(f_callcow)
    SETEXPT E_REP, UV(f_rep)
    SETEXPT E_PREP3, UV(f_prep3)
    SETEXPT E_REPZ, UV(f_repz)
    SETEXPT E_B1, UV(b_rd_pde)
    SETEXPT E_B2, UV(b_wr_pde)
    SETEXPT E_B3, UV(b_rd_pte)
    SETEXPT E_B4, UV(b_wr_pte)
    SETEXPT E_D1, UV(d_push)
    SETEXPT E_D2, UV(d_pushad)
    SETEXPT E_D3, UV(d_call)
    SETEXPT E_D4, UV(d_pushfd)
    SETEXPT E_CRET, UV(call_retry_after)
    SETEXPT E_CAFTER, UV(call_retry_after)
    SETEXPT E_IRET, iret_outer_instr

    ; ---------------- enter user session A ----------------
    push dword SEL_UDATA
    push dword U_STACK_TOP
    push dword 0x00000002
    push dword SEL_UCODE
    push dword UV(user_a_entry)
    iretd

; ======================= KERNEL RETURN STUBS =======================
kern_ret_a:
    mov esp, KERNEL_TOP
    ; Record the CPL3-returned EAX/EBX before loading AX clobbers EAX[15:0].
    mov [K_RET_A_EAX], eax
    mov [K_RET_A_EBX], ebx
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov ax, cs
    movzx eax, ax
    mov [K_RET_A_CS], eax
    ; Session B: PDE[2] present RW supervisor-only (US=0), PT2[0] user RW.
    mov dword [PD_PA + 2*4], 0x00023003
    mov dword [PT2_PTE(0)], 0x0003E007
    mov dword [PT2_PTE(1)], 0x0003F003
    ; ---- TLB adaptation: PD[2] changed -> full flush via CR3 reload ----
    mov eax, cr3
    mov cr3, eax
    mov dword [0x0003E000], 0x8E8E8E8E
    mov dword [0x0003F000], 0x9F9F9F9F
    push dword SEL_UDATA
    push dword U_STACK_TOP
    push dword 0x00000002
    push dword SEL_UCODE
    push dword UV(user_b_entry)
    iretd

kern_ret_b:
    mov esp, KERNEL_TOP
    mov [K_RET_B_EAX], eax
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    ; Session D: user stack mapped RO to the original phys page, sentinel slot.
    mov dword [PT1_PTE(I_STACK)], 0x00034005
    ; ---- TLB adaptation: stack PTE changed -> invalidate 0x00411xxx ----
    mov eax, U_STACK_TOP
    invlpg [eax]
    mov dword [0x00034EFC], 0xEEEE1111
    push dword SEL_UDATA
    push dword U_STACK_TOP
    push dword 0x00000002
    push dword SEL_UCODE
    push dword UV(user_d_entry)
    iretd

kern_ret_d:
    mov esp, KERNEL_TOP
    mov [K_RET_D_EAX], eax
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov ax, cs
    movzx eax, ax
    mov [K_RET_D_CS], eax
    jmp iret_outer_prepare

; ======================= SESSION E: outer IRETD page fault =================
; Ring0 -> Ring3 IRETD whose 5-dword frame straddles a page boundary.
; Frame at 0x0041FFF4: EIP, CS, EFLAGS live in the present supervisor RW page
; 0x0041F000 (PT1[0x1F]); oldESP (0x00420000) and oldSS (0x00420004) live in
; PT1[0x20], initially non-present. The first three stack reads land only in
; internal iret_*_q temps. The fourth read (oldESP) raises #PF in the OLD CPL0
; context: err=0 (P=0,W/R=0,U=0), CR2=0x00420000, saved CS:EIP=0x08:the IRET
; instruction. The handler maps PT1[0x20]=phys 0x3B000|P|RW and retries IRET
; from its start; all of CS/SS/ESP/EIP/EFLAGS/CPL commit together at phase 7.
iret_outer_prepare:
    mov dword [K_RET_E_EIP], UV(user_e_entry)
    ; Frame page phys 0x3D000 mapped at linear 0x0041F000, supervisor RW.
    mov dword [PT1_PTE(0x1F)], 0x0003D003
    mov dword [PT1_PTE(0x20)], 0x00000000
    mov dword [0x0003D000], 0
    mov dword [0x0003D004], 0
    mov dword [0x0041FFF4], UV(user_e_entry)
    mov dword [0x0041FFF8], SEL_UCODE
    mov dword [0x0041FFFC], 0x00000002
    ; Second frame page phys 0x3B000: oldESP/oldSS contents used after repair.
    mov dword [0x0003B000], U_STACK_TOP
    mov dword [0x0003B004], SEL_UDATA
    ; User stack back on the COW page so user_e can pushfd.
    mov dword [PT1_PTE(I_STACK)], 0x0003C007
    ; ---- TLB adaptation: invalidate the three rewritten PT1 pages ----
    mov eax, 0x0041F000
    invlpg [eax]
    mov eax, 0x00420000
    invlpg [eax]
    mov eax, U_STACK_TOP
    invlpg [eax]
    ; Ask the #PF handler to repair PT1[0x20] and retry the IRET instruction.
    mov dword [K_CTL_ACTION], 1
    mov dword [K_CTL_RESUME], 0
    mov dword [K_CTL_FIXADDR], PT1_PTE(0x20)
    mov dword [K_CTL_FIXVAL], 0x0003B003
    mov dword [K_CTL_PEEK], 0
    SETSENT
    ; The IRETD frame is read from the CURRENT kernel ESP. SETSENT's own
    ; push/pop used KERNEL_TOP-4 and restored ESP; point ESP at the 5-dword
    ; frame straddling 0x0041FFF4..0x00420007.
    mov esp, 0x0041FFF4
iret_outer_instr:
    iretd

kern_ret_e:
    mov esp, KERNEL_TOP
    mov [K_RET_E_EAX], eax
    mov ax, SEL_KDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    jmp kernel_phase2

; ======================= KERNEL PHASE 2 =======================
kernel_phase2:
    mov eax, [OBS_PFCNT]
    cmp eax, 34
    jne kfail1
    cmp dword [URES + H_CS], 3
    jne kfail2
    cmp dword [URES + H_RO_RD1], 0x12345678
    jne kfail3
    cmp dword [URES + H_CALLRET_EAX], 0x00001234
    jne kfail4
    cmp dword [0x0003A000], 0x33333333
    jne kfail5
    cmp dword [0x00036000], 0x51525354
    jne kfail6
    mov dword [OBS_SIG], 0x5A5A1234
    mov dword [0x0000BFF0], 0x000000EE
    cli
    hlt
    jmp $
kfail1:
    mov dword [OBS_SIG], 0xBAD0F001
    jmp kfail_halt
kfail2:
    mov dword [OBS_SIG], 0xBAD0F002
    jmp kfail_halt
kfail3:
    mov dword [OBS_SIG], 0xBAD0F003
    jmp kfail_halt
kfail4:
    mov dword [OBS_SIG], 0xBAD0F004
    jmp kfail_halt
kfail5:
    mov dword [OBS_SIG], 0xBAD0F005
    jmp kfail_halt
kfail6:
    mov dword [OBS_SIG], 0xBAD0F006
    jmp kfail_halt
kfail_halt:
    cli
    hlt
    jmp $

; ======================= #PF HANDLER =======================
; Entered through a present DPL0 interrupt gate. Frame at entry:
;   [esp] err, [esp+4] eip, [esp+8] cs, [esp+12] eflags,
;   [esp+16] oldesp, [esp+20] oldss (outer / CPL3 origin only).
; Logs 16 dwords per fault at PFLOG + n*64 and optionally patches one page
; table entry, then resumes at CTL_RESUME (ACTION=0) or retries the saved
; EIP (ACTION=1). All GPRs/EFLAGS are restored through popad/iretd.
pf_isr:
    pushad
    mov eax, [OBS_PFCNT]
    cmp eax, PFLOG_MAX
    jae pf_overflow
    mov ebx, eax
    shl ebx, 6
    add ebx, PFLOG
    mov ecx, [esp + 32]
    mov [ebx + 0], ecx
    mov ecx, cr2
    mov [ebx + 4], ecx
    mov ecx, [esp + 36]
    mov [ebx + 8], ecx
    mov ecx, [esp + 40]
    mov [ebx + 12], ecx
    mov ecx, [esp + 44]
    mov [ebx + 16], ecx
    mov ecx, [esp + 40]
    and ecx, 3
    cmp ecx, 3
    jne .same_cpl
    mov ecx, [esp + 48]
    mov [ebx + 20], ecx
    mov ecx, [esp + 52]
    mov [ebx + 24], ecx
    jmp .peek
.same_cpl:
    mov dword [ebx + 20], 0xFFFFFFFF
    mov dword [ebx + 24], 0xFFFFFFFF
.peek:
    mov esi, cr2
    mov dword [ebx + 28], 0xEEEEEEEE
    cmp dword [K_CTL_PEEK], 0
    je .nopeek
    and esi, 0xFFFFFFFC
    mov edx, [esi]
    mov [ebx + 28], edx
.nopeek:
    mov ecx, [esp + 28]
    mov [ebx + 32], ecx
    mov ecx, [esp + 24]
    mov [ebx + 36], ecx
    mov ecx, [esp + 20]
    mov [ebx + 40], ecx
    mov ecx, [esp + 16]
    mov [ebx + 44], ecx
    mov ecx, [esp + 8]
    mov [ebx + 48], ecx
    mov ecx, [esp + 4]
    mov [ebx + 52], ecx
    mov ecx, [esp + 0]
    mov [ebx + 56], ecx
    mov ecx, [esp + 12]
    mov [ebx + 60], ecx
    mov eax, [OBS_PFCNT]
    inc eax
    mov [OBS_PFCNT], eax
    ; Optional single page-table / memory patch.
    mov edx, [K_CTL_FIXADDR]
    test edx, edx
    jz .no_fix
    mov ecx, [K_CTL_FIXVAL]
    mov [edx], ecx
    ; ---- TLB adaptation: explicit invalidation after the PTE repair ----
    ; K_CTL_FIXADDR always points at a PT1 entry in this test:
    ; VA = 0x00400000 + ((FIXADDR - PT1_PA) / 4) * 0x1000.
    sub edx, PT1_PA
    shl edx, 10
    add edx, 0x00400000
    invlpg [edx]
.no_fix:
    cmp dword [K_CTL_ACTION], 1
    je .retry
    mov edx, [K_CTL_RESUME]
    mov [esp + 36], edx
.retry:
    popad
    add esp, 4
    iretd

pf_overflow:
    mov dword [OBS_SIG], 0xBAD0F00D
    cli
    hlt
    jmp $

; Unexpected exception panics.
exc_de:
    mov dword [OBS_SIG], 0xBAD00000
    jmp exc_halt
exc_ud:
    mov dword [OBS_SIG], 0xBAD00006
    jmp exc_halt
exc_df:
    mov dword [OBS_SIG], 0xBAD00008
    jmp exc_halt
exc_gp:
    mov dword [OBS_SIG], 0xBAD0000D
    jmp exc_halt
exc_spurious:
    mov dword [OBS_SIG], 0xBAD000FF
exc_halt:
    cli
    hlt
    jmp $

; ===========================================================================
; USER CODE BLOB: copied to physical 0x30000, executed at linear 0x00400000
; with CPL3. UV(label) gives its user virtual address.
; ===========================================================================
user_src:
[BITS 32]
user_a_entry:
    mov ax, SEL_UDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov eax, cs
    and eax, 3
    mov [URES + H_CS], eax
    mov eax, ss
    and eax, 0xFFFF
    mov [URES + H_SS], eax
    mov eax, ds
    and eax, 0xFFFF
    mov [URES + H_DS], eax
    pushfd
    pop eax
    mov [URES + H_EFL], eax

    ; ---- A2: successful user accesses ----
    mov eax, [DATA_RO]
    mov [URES + H_RDRO], eax
    ; Scratch slot kept above the capture blocks (CAP_TREPZ reaches 0x31C).
    mov dword [URES + 0x400], 0x11112222
    mov eax, [URES + 0x400]
    mov [URES + H_RWRW], eax
    call user_func
    mov [URES + H_CALLFUNC], eax
    push dword 0x55667788
    pop eax
    mov [URES + H_PUSHPOP], eax
    mov [URES + H_ESP], esp

    ; ---- AF1: ADD [DATA_RO],eax (RO user page) -> #PF(7), zero side effects
    USET_SKIP f_add_after
    SETSENT
f_add:
    add dword [DATA_RO], eax
f_add_after:
    CAPTURE CAP_T3
    mov eax, [DATA_RO]
    mov [URES + H_RO_RD3], eax

    ; ---- AF2: INC dword [DATA_RO] -> #PF(7)
    USET_SKIP f_inc_after
    SETSENT
f_inc:
    inc dword [DATA_RO]
f_inc_after:
    CAPTURE CAP_T4
    mov eax, [DATA_RO]
    mov [URES + H_RO_RD4], eax

    ; ---- AF3: CMPXCHG equal (would write EBX + set ZF) -> #PF(7)
    USET_SKIP f_cmpxchg_after
    SETSENT
    mov eax, 0xCAFEBABE
f_cmpxchg:
    cmpxchg dword [DATA_RO], ebx
f_cmpxchg_after:
    CAPTURE CAP_T5

    ; ---- AF4: CMPXCHG8B equal (would write EBX:ECX + set ZF) -> #PF(7)
    USET_SKIP f_cmpxchg8b_after
    SETSENT
    mov eax, 0xCAFEBABE
    mov edx, 0x0BADF00D
f_cmpxchg8b:
    cmpxchg8b [DATA_RO]
f_cmpxchg8b_after:
    CAPTURE CAP_T6
    mov eax, [DATA_RO]
    mov [URES + H_RO_RD1], eax
    mov eax, [DATA_RO + 4]
    mov [URES + H_RO_RD2], eax

    ; ---- AF5: COW-style PTE repair + retry of ordinary MOV ----
    USET_FIX PT1_PTE(I_DATARO), 0x00035007
    SETSENT
f_cow:
    mov dword [DATA_RO], 0x12345678
    CAPTURE CAP_T1
    mov eax, [DATA_RO]
    mov [URES + H_RO_RD1], eax
    mov eax, [DATA_RO + 4]
    mov [URES + H_RO_RD2], eax
    mov dword [URES + H_MARK1], 0xC0DE0001

    ; ---- AF6: user write to supervisor RW page -> #PF(7)
    USET_SKIP f_wrsup_after
    SETSENT
f_wrsup:
    mov dword [SUP_RW], eax
f_wrsup_after:
    CAPTURE CAP_T2
    mov dword [URES + H_MARK2], 0xC0DE0002

    ; ---- AF7: user write to supervisor RO page -> #PF(7)
    USET_SKIP f_wrsupro_after
    SETSENT
f_wrsupro:
    mov dword [SUP_RO], eax
f_wrsupro_after:
    CAPTURE CAP_T2B

    ; ---- AF8: user read of supervisor RW page -> #PF(5)
    USET_SKIP f_rdsup_after
    SETSENT
f_rdsup:
    mov eax, [SUP_RW]
f_rdsup_after:
    CAPTURE CAP_TRDSUPRW

    ; ---- AF9: user read of supervisor RO page -> #PF(5)
    USET_SKIP f_rdsupro_after
    SETSENT
f_rdsupro:
    mov eax, [SUP_RO]
f_rdsupro_after:
    CAPTURE CAP_TRDSUPRO

    ; ---- AF10: user fetch from supervisor RW page -> #PF(0x15 = P|U|I/D)
    USET_SKIP f_fetchsup_after
    SETSENT
    ; Register-indirect: the blob is position-shifted, direct absolute E9 via
    ; NASM bin would use the file ORG and jump to the wrong linear address.
    mov eax, 0x00413000
    jmp eax
f_fetchsup_after:

    ; ---- AF11: user fetch from non-present page -> #PF(0x14)
    USET_SKIP_NP f_fetchnp_after
    SETSENT
    mov eax, 0x00408000
    jmp eax
f_fetchnp_after:

    ; ---- two-level positive: PDE[2] user RW, PT2[0] user RW ----
    USET_SKIP f_tworw_after
    SETSENT
    mov eax, [B0_LIN]
    mov [URES + H_TWO_RD0], eax
    mov dword [B0_LIN], 0x77778888
    mov eax, [B0_LIN]
    mov [URES + H_TWO_RD1], eax
f_tworw_after:
    CAPTURE CAP_TRD2_0

    ; ---- AF13: PDE U/S=1, PTE U/S=0: user read -> #PF(5)
    USET_SKIP f_rdpt2_1_after
    SETSENT
f_rdpt2_1:
    mov eax, [B1_LIN]
f_rdpt2_1_after:
    CAPTURE CAP_TRD2_1

    ; ---- AF14: PDE U/S=1, PTE U/S=0 RW: user write -> #PF(7)
    USET_SKIP f_wrpt2_1_after
    SETSENT
f_wrpt2_1:
    mov dword [B1_LIN], eax
f_wrpt2_1_after:
    CAPTURE CAP_TWR2_1

    ; ---- AF15: patch-and-skip fault: make the user stack page RO ----
    USET_PATCHSKIP f_prep1_after, PT1_PTE(I_STACK), 0x00034005
    SETSENT
f_prep1:
    mov dword [SUP_RW], eax
f_prep1_after:

    ; ---- AF16: PUSH faults on RO stack; COW remap to fresh page + retry ----
    USET_FIX PT1_PTE(I_STACK), 0x0003C007
    SETSENT_NS
f_pushcow:
    push dword 0x89ABCDEF
    ; stack mapping now idx I_STACK -> phys 0x3C000 RW
    pop eax
    mov [URES + H_PUSHRET], eax
    mov [URES + H_POPRET], esp
    CAPTURE CAP_TSTACK

    ; ---- prep2: make the (new) stack page RO again ----
    USET_PATCHSKIP f_prep2_after, PT1_PTE(I_STACK), 0x0003C005
    SETSENT
f_prep2:
    mov dword [SUP_RW], eax
f_prep2_after:

    ; ---- AF17: CALL faults on RO stack; repair PTE + retry succeeds ----
    USET_FIX PT1_PTE(I_STACK), 0x0003C007
    SETSENT_NS
f_callcow:
    call user_func
call_retry_after:
    mov [URES + H_CALLRET_EAX], eax
    mov [URES + H_CALLRET_ESP], esp
    mov eax, [0x00411EFC]
    mov [URES + H_CALLRET_MEM], eax

    ; ---- AF18: REP MOVSD partially completes then faults; repair + retry ----
    USET_FIX PT1_PTE(I_REP2), 0x0003A007
    SETSENT
    mov esi, REP_SRC
    mov edi, REP_DEST_A
    mov ecx, 4
    cld
f_rep:
    rep movsd
    CAPTURE CAP_TREP
    mov eax, [REP_DEST_B]
    mov [URES + H_REP0], eax
    mov eax, [REP_DEST_B + 4]
    mov [URES + H_REP1], eax
    mov eax, [0x00416FF8]
    mov [URES + H_REP2], eax
    mov eax, [0x00416FFC]
    mov [URES + H_REP3], eax

    ; ---- prep3: make DATA_RO (idx 0x12) RO again ----
    USET_PATCHSKIP f_prep3_after, PT1_PTE(I_DATARO), 0x00035005
    SETSENT
f_prep3:
    mov dword [SUP_RW], eax
f_prep3_after:

    ; ---- AF20: REP STOSD on RO page: zero iterations commit, skip ----
    USET_SKIP f_repz_after
    SETSENT
    mov edi, DATA_RO
    mov ecx, 8
    mov eax, 0xDEADBEEF
f_repz:
    rep stosd
f_repz_after:
    CAPTURE CAP_TREPZ
    mov eax, [DATA_RO]
    mov [URES + H_Z_RO0], eax
    mov eax, [DATA_RO + 4]
    mov [URES + H_Z_RO1], eax

    ; ---- end of session A: software INT 0x30 from CPL3 to ring0 ----
    mov dword [URES + H_MARKA_END], 0xC0DE00A1
    mov eax, 0xC0DE00A0
    mov ebx, 0xC0DE00B0
    int 0x30

; ---------------- session B: PDE U/S=0 / PTE U/S=0 matrix ----------------
user_b_entry:
    mov ax, SEL_UDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    USET_SKIP b_rd_pde_after
    mov eax, 0xAAAA0001
b_rd_pde:
    mov eax, [B0_LIN]
b_rd_pde_after:
    USET_SKIP b_wr_pde_after
    mov eax, 0xAAAA0001
b_wr_pde:
    mov dword [B0_LIN], eax
b_wr_pde_after:
    USET_SKIP b_rd_pte_after
    mov eax, 0xAAAA0001
b_rd_pte:
    mov eax, [B1_LIN]
b_rd_pte_after:
    USET_SKIP b_wr_pte_after
    mov eax, 0xAAAA0001
b_wr_pte:
    mov dword [B1_LIN], eax
b_wr_pte_after:
    USET_SKIP b_fetch_pde_after
    mov eax, B0_LIN
    jmp eax
b_fetch_pde_after:
    USET_SKIP b_fetch_pte_after
    mov eax, B1_LIN
    jmp eax
b_fetch_pte_after:
    mov dword [URES + H_MARKB], 0xC0DE00B1
    mov eax, 0xC0DE00B0
    mov ebx, 0xC0DE00BB
    int 0x31

; ---------------- session D: push/pushad/call/pushfd on RO stack ----------------
user_d_entry:
    mov ax, SEL_UDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; D1: PUSH eax on RO stack -> #PF(7), skip, no side effect
    USET_SKIP d_push_after
    mov eax, 0xAAAA0001
    mov ebx, 0xBBBB0002
    mov ecx, 0xCCCC0003
    mov edx, 0xDDDD0004
    mov esi, 0xEEEE0005
    mov edi, 0xFFFF0006
    mov ebp, 0x12340007
d_push:
    push eax
d_push_after:
    mov [URES + H_D1 + 0], eax
    mov [URES + H_D1 + 4], ebx
    mov [URES + H_D1 + 8], ecx
    mov [URES + H_D1 + 12], edx
    mov [URES + H_D1 + 16], esi
    mov [URES + H_D1 + 20], edi
    mov [URES + H_D1 + 24], ebp
    mov [URES + H_D1 + 28], esp

    ; D2: PUSHAD on RO stack -> first push faults, skip, no side effect
    USET_SKIP d_pushad_after
    mov eax, 0xAAAA0001
    mov ebx, 0xBBBB0002
    mov ecx, 0xCCCC0003
    mov edx, 0xDDDD0004
    mov esi, 0xEEEE0005
    mov edi, 0xFFFF0006
    mov ebp, 0x12340007
d_pushad:
    pushad
d_pushad_after:
    mov [URES + H_D2 + 0], eax
    mov [URES + H_D2 + 4], ebx
    mov [URES + H_D2 + 8], ecx
    mov [URES + H_D2 + 12], edx
    mov [URES + H_D2 + 16], esi
    mov [URES + H_D2 + 20], edi
    mov [URES + H_D2 + 24], ebp
    mov [URES + H_D2 + 28], esp

    ; D3: CALL rel32 on RO stack -> push faults, skip, target not entered
    USET_SKIP d_call_after
    mov eax, 0xAAAA0001
    mov esp, 0x00411F00
d_call:
    call user_func
d_call_after:
    mov [URES + H_D3_EAX], eax
    mov [URES + H_D3_ESP], esp

    ; D4: PUSHFD on RO stack -> #PF(7), skip, ESP unchanged
    USET_SKIP d_pushfd_after
d_pushfd:
    pushfd
d_pushfd_after:
    mov [URES + H_D4_ESP], esp

    mov dword [URES + H_MARKD], 0xC0DE00D1
    mov eax, 0xC0DE00D0
    mov ebx, 0xC0DE00DD
    int 0x32
user_func:
    mov eax, 0x1234
    ret

; Session E: reached only if the outer IRETD retry completed and committed
; CS=0x1B, SS=0x23, ESP=0x411F00, EIP=this label, EFLAGS=0x2, CPL=3 together.
user_e_entry:
    mov ax, SEL_UDATA
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov eax, cs
    and eax, 3
    mov [URES + H_E_CS], eax
    mov eax, ss
    and eax, 0xFFFF
    mov [URES + H_E_SS], eax
    mov [URES + H_E_ESP], esp
    pushfd
    pop eax
    mov [URES + H_E_EFL], eax
    mov eax, 0x45454545
    mov [URES + H_E_MAGIC], eax
    int 0x33
user_end:

; ===========================================================================
; DATA: GDT / IDT / descriptors
; ===========================================================================
times (GDT_BASE - 0x1000 - ($ - $$)) db 0
s2_gdt:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF      ; 1 0x08 code32 r0 flat
    dq 0x00CF92000000FFFF      ; 2 0x10 data32 r0 flat RW
    dq 0x00CFFA000000FFFF      ; 3 0x18 code32 r3 flat (0x1B)
    dq 0x00CFF2000000FFFF      ; 4 0x20 data32 r3 flat RW (0x23)
    dq 0x00008900A0000067      ; 5 0x28 TSS32 available base 0xA000 limit 0x67
s2_gdt_end:
gdtr_desc:
    dw s2_gdt_end - s2_gdt - 1
    dd GDT_BASE

times (IDT_BASE - 0x1000 - ($ - $$)) db 0
s2_idt:
%assign v 0
%rep 256
  %if v == 0
    GATE32 0x8E, exc_de, SEL_KCODE
  %elif v == 6
    GATE32 0x8E, exc_ud, SEL_KCODE
  %elif v == 8
    GATE32 0x8E, exc_df, SEL_KCODE
  %elif v == 13
    GATE32 0x8E, exc_gp, SEL_KCODE
  %elif v == 14
    GATE32 0x8E, pf_isr, SEL_KCODE
  %elif v == 0x30
    GATE32 0xEE, kern_ret_a, SEL_KCODE
  %elif v == 0x31
    GATE32 0xEE, kern_ret_b, SEL_KCODE
  %elif v == 0x32
    GATE32 0xEE, kern_ret_d, SEL_KCODE
  %elif v == 0x33
    GATE32 0xEE, kern_ret_e, SEL_KCODE
  %else
    GATE32 0x8E, exc_spurious, SEL_KCODE
  %endif
  %assign v v+1
%endrep
s2_idt_end:
idtr_desc:
    dw s2_idt_end - s2_idt - 1
    dd IDT_BASE

; Pad so user_src sits at address 0xF000 (file offset 0xE000).
times (0xF000 - 0x1000 - ($ - $$)) db 0
