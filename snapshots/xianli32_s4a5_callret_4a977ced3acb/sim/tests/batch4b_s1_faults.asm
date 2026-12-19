; batch4b_s1_faults.asm -- S1 directed: fault matrix, zero-commit, A/D
; immutability, conditional writes, INS/OUTS precheck, boundary fetch #PF,
; handler PTE-fix + IRETD retry. ASCII only. ORG 0x1000 flat image.
[BITS 16]
[ORG 0x1000]
%include "batch4b_s1_common.inc"

%define EXP_BASE       0x0000B900
%define F_EFL_PRE      0x0000B800
%define F_EFL_POST     0x0000B804
%define F_REG_ESP      0x0000B808
%define F_REG_EAX      0x0000B80C
%define F_REG_ECX      0x0000B810
%define F_REG_EDX      0x0000B814
%define F_REG_EBX      0x0000B818
%define F_REG_EBP      0x0000B81C
%define F_REG_ESI      0x0000B820
%define F_REG_EDI      0x0000B824
%define F_CMP1_ZF      0x0000B828
%define F_CMP1_EAX     0x0000B82C
%define F_CMP1_EDX     0x0000B830
%define F_CMP1_EBX     0x0000B834
%define F_CMP1_ECX     0x0000B838
%define F_CMP2_EAX     0x0000B83C
%define F_CMP2_EDX     0x0000B840
%define F_CMP2_EBX     0x0000B844
%define F_CMP2_ECX     0x0000B848
%define F_CMP2_MEMLO   0x0000B84C
%define F_CMP2_MEMHI   0x0000B850
%define F_CMP3_ZF      0x0000B854
%define F_CMP3_EAX     0x0000B858
%define F_CMP3_EDX     0x0000B85C
%define F_CMP3_MEMLO   0x0000B860
%define F_CMP3_MEMHI   0x0000B864
%define F_INS_EDI      0x0000B86C
%define F_OUTS_ESI     0x0000B870
%define F_READ_PDE_EAX 0x0000B874
%define F_BOUNDARY_FLT 0x0000B8A4
%define F_BOUNDARY_EAX 0x0000B8A8
%define F_BOUNDARY_P61 0x0000B8AC
%define F_BOUNDARY_P60 0x0000B8B0
%define F_RETRY_LIN    0x0000B880
%define F_RETRY_PHYS   0x0000B884
%define F_REP_ECX      0x0000B888
%define F_REP_ESI      0x0000B88C
%define F_REP_EDI      0x0000B890
%define F_PS_RD_EAX    0x0000B898
%define F_READ_PTE_EAX 0x0000B89C
%define F_RS_RD_EAX    0x0000B8A0

%macro FAULT_FAIL 2
%1:
    mov dword [OBS_SIG], %2
    jmp faults_fail_halt
%endmacro

S1_BOOT

    ; Clear observation block and handler scratch.
    mov edi, OBS_SIG
    xor eax, eax
    mov ecx, 0xA00 / 4
    rep stosd
    mov edi, ISR_VEC
    mov ecx, 32 / 4
    rep stosd

    MARK 0x00
    mov eax, cr0
    mov [0x0000B600], eax
    mov eax, cr2
    mov [0x0000B604], eax
    mov eax, cr3
    mov [0x0000B608], eax

    ; ---------------- physical page preparation (paging off) ----------------
    ZERO_PAGE PD_A
    ZERO_PAGE PT0
    ZERO_PAGE PT1
    ZERO_PAGE PD_B
    ZERO_PAGE PT_B
    ZERO_PAGE 0x00035000
    ZERO_PAGE 0x00036000
    ZERO_PAGE 0x00038000
    ZERO_PAGE 0x00039000
    ZERO_PAGE 0x0003A000
    ZERO_PAGE 0x0003B000

    mov edi, PT0
    xor ecx, ecx
faults_pt0_loop:
    mov eax, ecx
    shl eax, 12
    or eax, 0x00000003
    mov [edi + ecx*4], eax
    inc ecx
    cmp ecx, 256
    jb faults_pt0_loop

    ; PD_A: [0] PT0, [1] PT1, [2] P=0, [3] P=1 RW PS=1 aligned,
    ;       [4] P=1 RW PS=1 unaligned reserved
    mov dword [PD_A + 0*4], 0x00021003
    mov dword [PD_A + 1*4], 0x00022003
    mov dword [PD_A + 2*4], 0x00000080
    mov dword [PD_A + 3*4], 0x00000083
    mov dword [PD_A + 4*4], 0x00035083
    ; PD_B: [0] PT0, [1] PT_B
    mov dword [PD_B + 0*4], 0x00021003
    mov dword [PD_B + 1*4], 0x00025003
    mov dword [PT_B + 0x20*4], 0x00033003

    ; PT1 entries for linear 0x00400000..0x004FFFFF
    mov dword [PT1 + 0x00*4], 0x00030003
    mov dword [PT1 + 0x10*4], 0x00031003
    mov dword [PT1 + 0x20*4], 0x00032003
    mov dword [PT1 + 0x30*4], 0x00034063
    mov dword [PT1 + 0x40*4], 0x00034080
    mov dword [PT1 + 0x41*4], 0x00034083
    mov dword [PT1 + 0x42*4], 0x00034081
    mov dword [PT1 + 0x43*4], 0x00039007
    mov dword [PT1 + 0x50*4], 0x00035021
    mov dword [PT1 + 0x60*4], 0x0003A003
    mov dword [PT1 + 0x62*4], 0x00035001
    ; linear 0x00470000..0x00470FFF -> phys 0x36000 (present RW, RW=1)
    mov dword [PT1 + 0x70*4], 0x00036003

    ; physical data pages
    mov edi, 0x00032000
    mov eax, 0xAAAAAAAA
    mov ecx, 1024
    rep stosd
    mov edi, 0x00033000
    mov eax, 0xBBBBBBBB
    mov ecx, 1024
    rep stosd
    mov edi, 0x00034000
    mov eax, 0x13579BDF
    mov ecx, 1024
    rep stosd
    mov edi, 0x00035000
    mov eax, 0xCCCCCCCC
    mov ecx, 1024
    rep stosd
    mov dword [0x00035000], 0x11223344
    mov dword [0x00035004], 0x55667788
    mov dword [0x00039000], 0x0000C0DE

    ; 0x36000 RW page sentinels for zero-commit checks
    mov dword [0x00036000], 0x51515151
    mov dword [0x00036004], 0x52525252
    mov dword [0x00036008], 0x53535353
    mov dword [0x0003600C], 0x54545454
    mov dword [0x00036FF8], 0x22222222
    mov dword [0x00036FFC], 0xA5A5A5A5

    ; REP MOVSD source pattern at physical/linear 0x10000
    mov dword [0x00010000], 0x33333331
    mov dword [0x00010004], 0x33333332
    mov dword [0x00010008], 0x33333333
    mov dword [0x0001000C], 0x33333334

    ; boundary-fetch code: mov eax,0x12345678 split across two pages,
    ; then a far jump back to identity code.
    mov byte [0x0003AFFE], 0xB8
    mov byte [0x0003AFFF], 0x78
    mov byte [0x0003B000], 0x56
    mov byte [0x0003B001], 0x34
    mov byte [0x0003B002], 0x12
    cld
    mov esi, boundary_tail_src
    mov edi, 0x0003B003
    mov ecx, boundary_tail_end - boundary_tail_src
    rep movsb

    ; ---------------- enable paging ----------------
    mov eax, PD_A
    mov cr3, eax
    mov eax, CR0_BASE_PG
    mov cr0, eax
    MARK 0x01

    ; ================= 1. cross-page store: zero commit =================
    mov dword [ISR_RESUME], faults_after_cross
    mov dword [EXP_BASE + 0*4], faults_store_instr
faults_store_instr:
    ; 0x00410FFE..0x00411001: PTE 0x10 present (phys 0x31000), PTE 0x11 absent.
    ; (0x470FFE is avoided here because the later REP MOVSD test legitimately
    ; overwrites 0x470FF8..0x470FFF.)
    mov dword [0x00410FFE], 0x11223344
    jmp faults_fail_store
faults_after_cross:

    ; ================= 2. PUSHAD multi-push: zero commit =================
    pushfd
    pop eax
    mov [F_EFL_PRE], eax
    mov eax, 0xAAAA0001
    mov ecx, 0xCCCC0003
    mov edx, 0xDDDD0004
    mov ebx, 0xBBBB0002
    mov ebp, 0x12340007
    mov esi, 0xEEEE0005
    mov edi, 0xFFFF0006
    mov esp, 0x00470014
    mov dword [ISR_RESUME], faults_after_pushad
    mov dword [EXP_BASE + 1*4], faults_pushad_instr
faults_pushad_instr:
    pushad
    jmp faults_fail_pushad
faults_after_pushad:
    mov [F_REG_ESP], esp
    mov [F_REG_EAX], eax
    mov [F_REG_ECX], ecx
    mov [F_REG_EDX], edx
    mov [F_REG_EBX], ebx
    mov [F_REG_EBP], ebp
    mov [F_REG_ESI], esi
    mov [F_REG_EDI], edi
    mov esp, KERNEL_TOP
    pushfd
    pop eax
    mov [F_EFL_POST], eax

    ; ================= 3. REP MOVSD: per-iteration commit =================
    mov esi, 0x00010000
    mov edi, 0x00470FF8
    mov ecx, 4
    cld
    mov dword [ISR_RESUME], faults_after_rep
    mov dword [EXP_BASE + 2*4], faults_rep_instr
faults_rep_instr:
    rep movsd
    jmp faults_fail_rep
faults_after_rep:
    mov [F_REP_ECX], ecx
    mov [F_REP_ESI], esi
    mov [F_REP_EDI], edi
    MARK 0x02

    ; ================= 4. CMPXCHG8B =================
    mov eax, CR0_BASE_WP
    mov cr0, eax
    ; (a) unequal: read-only check only, no fault even under WP=1
    mov edx, 0x11111111
    mov eax, 0x22222222
    mov ecx, 0x99999999
    mov ebx, 0x88888888
    cmpxchg8b [0x00450000]
    mov [F_CMP1_EAX], eax
    mov [F_CMP1_EDX], edx
    mov [F_CMP1_EBX], ebx
    mov [F_CMP1_ECX], ecx
    pushfd
    pop esi
    and esi, 0x40
    mov [F_CMP1_ZF], esi
    ; (b) equal under WP=1: write fault, no partial update
    mov eax, 0x11223344
    mov edx, 0x55667788
    mov ebx, 0xCAFEBABE
    mov ecx, 0x0BADF00D
    mov dword [ISR_RESUME], faults_after_cmpx_wp1
    mov dword [EXP_BASE + 3*4], faults_cmpx_wp1_instr
faults_cmpx_wp1_instr:
    cmpxchg8b [0x00450000]
    jmp faults_fail_cmpx1
faults_after_cmpx_wp1:
    mov [F_CMP2_EAX], eax
    mov [F_CMP2_EDX], edx
    mov [F_CMP2_EBX], ebx
    mov [F_CMP2_ECX], ecx
    mov esi, [0x00035000]
    mov [F_CMP2_MEMLO], esi
    mov esi, [0x00035004]
    mov [F_CMP2_MEMHI], esi
    ; (c) equal under WP=0: atomic 64-bit write succeeds
    mov eax, CR0_BASE_PG
    mov cr0, eax
    mov eax, 0x11223344
    mov edx, 0x55667788
    mov ebx, 0xCAFEBABE
    mov ecx, 0x0BADF00D
    cmpxchg8b [0x00450000]
    mov [F_CMP3_EAX], eax
    mov [F_CMP3_EDX], edx
    pushfd
    pop esi
    and esi, 0x40
    mov [F_CMP3_ZF], esi
    mov esi, [0x00035000]
    mov [F_CMP3_MEMLO], esi
    mov esi, [0x00035004]
    mov [F_CMP3_MEMHI], esi
    mov eax, CR0_BASE_WP
    mov cr0, eax
    MARK 0x03

    ; ================= 5. INS precheck before port handshake =================
    mov edi, 0x00450000
    mov edx, 0x000003F8
    mov dword [ISR_RESUME], faults_after_insb
    mov dword [EXP_BASE + 4*4], faults_insb_instr
faults_insb_instr:
    insb
    jmp faults_fail_insb
faults_after_insb:
    mov [F_INS_EDI], edi

    ; ================= 6. OUTS source read fault before port write =========
    mov esi, 0x00440000
    mov edx, 0x000003F8
    mov dword [ISR_RESUME], faults_after_outsb
    mov dword [EXP_BASE + 5*4], faults_outsb_instr
faults_outsb_instr:
    outsb
    jmp faults_fail_outsb
faults_after_outsb:
    mov [F_OUTS_ESI], esi

    ; ================= 7. PDE faults =================
    mov eax, 0xDEADBEEF
    mov dword [ISR_RESUME], faults_after_pde_rd
    mov dword [EXP_BASE + 6*4], faults_pde_rd_instr
faults_pde_rd_instr:
    mov eax, [0x00800000]
    jmp faults_fail_pde_rd
faults_after_pde_rd:
    mov [F_READ_PDE_EAX], eax

    mov dword [ISR_RESUME], faults_after_pde_wr
    mov dword [EXP_BASE + 7*4], faults_pde_wr_instr
faults_pde_wr_instr:
    mov dword [0x00800000], 0x12345678
    jmp faults_fail_pde_wr
faults_after_pde_wr:

    mov dword [ISR_RESUME], faults_after_pde_fetch
    ; jmp to 0x00800000: target instruction fetch faults, saved EIP = target
    mov dword [EXP_BASE + 8*4], 0x00800000
faults_pde_fetch_instr:
    jmp 0x00800000
    jmp faults_fail_pde_fetch
faults_after_pde_fetch:

    ; PDE.PS=1 aligned: read/write/fetch -> RSVD priority
    mov eax, 0xA1B2C3D4
    mov dword [ISR_RESUME], faults_after_ps_rd
    mov dword [EXP_BASE + 9*4], faults_ps_rd_instr
faults_ps_rd_instr:
    mov eax, [0x00C00000]
    jmp faults_fail_ps_rd
faults_after_ps_rd:
    mov [F_PS_RD_EAX], eax

    mov dword [ISR_RESUME], faults_after_ps_wr
    mov dword [EXP_BASE + 10*4], faults_ps_wr_instr
faults_ps_wr_instr:
    mov dword [0x00C00004], 0x55667788
    jmp faults_fail_ps_wr
faults_after_ps_wr:

    mov dword [ISR_RESUME], faults_after_ps_fetch
    mov dword [EXP_BASE + 11*4], 0x00C00000
faults_ps_fetch_instr:
    jmp 0x00C00000
    jmp faults_fail_ps_fetch
faults_after_ps_fetch:

    ; PDE.PS=1 unaligned reserved
    mov dword [ISR_RESUME], faults_after_ps_unal
    mov dword [EXP_BASE + 12*4], faults_ps_unal_instr
faults_ps_unal_instr:
    mov eax, [0x01000000]
    jmp faults_fail_ps_unal
faults_after_ps_unal:
    MARK 0x04

    ; ================= 8. PTE.P=0 (other bits ignored when P=0) =============
    mov eax, 0x13572468
    mov dword [ISR_RESUME], faults_after_ptep_rd
    mov dword [EXP_BASE + 13*4], faults_ptep_rd_instr
faults_ptep_rd_instr:
    mov eax, [0x00440124]
    jmp faults_fail_ptep_rd
faults_after_ptep_rd:
    mov [F_READ_PTE_EAX], eax

    mov dword [ISR_RESUME], faults_after_ptep_wr
    mov dword [EXP_BASE + 14*4], faults_ptep_wr_instr
faults_ptep_wr_instr:
    mov dword [0x00440124], 0xCAFEBABE
    jmp faults_fail_ptep_wr
faults_after_ptep_wr:

    mov dword [ISR_RESUME], faults_after_ptep_fetch
    mov dword [EXP_BASE + 15*4], 0x00440124
faults_ptep_fetch_instr:
    jmp 0x00440124
    jmp faults_fail_ptep_fetch
faults_after_ptep_fetch:

    ; ================= 9. PTE bit7 reserved (P=1) =================
    mov eax, 0x24681357
    mov dword [ISR_RESUME], faults_after_rs_rd
    mov dword [EXP_BASE + 16*4], faults_rs_rd_instr
faults_rs_rd_instr:
    mov eax, [0x00441000]
    jmp faults_fail_rs_rd
faults_after_rs_rd:
    mov [F_RS_RD_EAX], eax

    mov dword [ISR_RESUME], faults_after_rs_wr
    mov dword [EXP_BASE + 17*4], faults_rs_wr_instr
faults_rs_wr_instr:
    mov dword [0x00441004], 0x0BADF00D
    jmp faults_fail_rs_wr
faults_after_rs_wr:

    mov dword [ISR_RESUME], faults_after_rs_fetch
    mov dword [EXP_BASE + 18*4], 0x00441000
faults_rs_fetch_instr:
    jmp 0x00441000
    jmp faults_fail_rs_fetch
faults_after_rs_fetch:

    ; RSVD has priority over RW permission: WP=1 write to RW=0 bit7 page
    mov dword [ISR_RESUME], faults_after_prio_wr
    mov dword [EXP_BASE + 19*4], faults_prio_wr_instr
faults_prio_wr_instr:
    mov dword [0x00442000], 0x11223344
    jmp faults_fail_prio_wr
faults_after_prio_wr:
    MARK 0x05

    ; ================= 10. fetch crossing 16B line: 2nd line #PF ==========
    mov eax, 0xDEADBEEF
    mov dword [ISR_RESUME], faults_after_boundary_fault
    mov dword [EXP_BASE + 20*4], 0x00460FFE
faults_boundary_jmp_instr:
    jmp 0x00460FFE
    jmp faults_fail_boundary
faults_after_boundary_fault:
    mov [F_BOUNDARY_FLT], eax
    ; map the second page and retry the same fetch
    mov dword [PT1 + 0x61*4], 0x0003B003
    jmp 0x00460FFE

boundary_done_identity:
    mov [F_BOUNDARY_EAX], eax
    mov eax, [PT1 + 0x61*4]
    mov [F_BOUNDARY_P61], eax
    mov eax, [PT1 + 0x60*4]
    mov [F_BOUNDARY_P60], eax
    MARK 0x06

    ; ================= 11. handler patches PTE and IRETD retries ==========
    mov dword [ISR_RESUME], faults_fail_retry_resume
    mov dword [ISR_FIXFLAG], 1
    mov dword [ISR_FIXPTE], PT1 + 0x40*4
    mov dword [EXP_BASE + 21*4], faults_retry_instr
faults_retry_instr:
    mov dword [0x00440000], 0xCAFEBABE
    mov eax, [0x00440000]
    mov [F_RETRY_LIN], eax
    mov eax, [0x00038000]
    mov [F_RETRY_PHYS], eax
    MARK 0x07

    mov dword [OBS_SIG], 0x5A5A1234
    MARK 0xEE
    cli
    hlt
    jmp $

    ; ---------------- failure stubs ----------------
FAULT_FAIL faults_fail_store, 0xBAD0F001
FAULT_FAIL faults_fail_pushad, 0xBAD0F002
FAULT_FAIL faults_fail_rep, 0xBAD0F003
FAULT_FAIL faults_fail_cmpx1, 0xBAD0F004
FAULT_FAIL faults_fail_insb, 0xBAD0F005
FAULT_FAIL faults_fail_outsb, 0xBAD0F006
FAULT_FAIL faults_fail_pde_rd, 0xBAD0F007
FAULT_FAIL faults_fail_pde_wr, 0xBAD0F008
FAULT_FAIL faults_fail_pde_fetch, 0xBAD0F009
FAULT_FAIL faults_fail_ps_rd, 0xBAD0F00A
FAULT_FAIL faults_fail_ps_wr, 0xBAD0F00B
FAULT_FAIL faults_fail_ps_fetch, 0xBAD0F00C
FAULT_FAIL faults_fail_ps_unal, 0xBAD0F00D
FAULT_FAIL faults_fail_ptep_rd, 0xBAD0F00E
FAULT_FAIL faults_fail_ptep_wr, 0xBAD0F00F
FAULT_FAIL faults_fail_ptep_fetch, 0xBAD0F010
FAULT_FAIL faults_fail_rs_rd, 0xBAD0F011
FAULT_FAIL faults_fail_rs_wr, 0xBAD0F012
FAULT_FAIL faults_fail_rs_fetch, 0xBAD0F013
FAULT_FAIL faults_fail_prio_wr, 0xBAD0F014
FAULT_FAIL faults_fail_boundary, 0xBAD0F015
FAULT_FAIL faults_fail_retry_resume, 0xBAD0F016
faults_fail_halt:
    MARK 0xDE
    cli
    hlt
    jmp $

    ; Tail bytes copied to physical 0x3B003 (second half of split fetch).
boundary_tail_src:
    jmp dword 0x08:boundary_done_identity
boundary_tail_end:

S1_EXC_HANDLERS
S1_DATA_SECTION
