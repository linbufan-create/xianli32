; batch4b_s1_basic.asm -- S1 directed: Ring0 paging identity, CR3 roots,
; CR0 rules, WP/RO, A/D sentinel, CR2-only-#PF, CR2 write, remap exec/data/stack.
[BITS 16]
[ORG 0x1000]
%include "batch4b_s1_common.inc"

%define OBS_CR0_RESET     0xB600
%define OBS_CR2_RESET     0xB604
%define OBS_CR3_RESET     0xB608
%define OBS_CR0_PG        0xB60C
%define OBS_BASIC_SUM     0xB610
%define OBS_BASIC_STACK   0xB614
%define OBS_CR3_A         0xB618
%define OBS_DATA_A1       0xB61C
%define OBS_DATA_A2       0xB620
%define OBS_CR3_B         0xB624
%define OBS_DATA_B1       0xB628
%define OBS_DATA_B2       0xB62C
%define OBS_DATA_B3       0xB630
%define OBS_CR3_BAD       0xB634
%define OBS_CR3_MASK_RB   0xB638
%define OBS_CR3_BAD11     0xB63C
%define OBS_RO_WP0        0xB640
%define OBS_PTE_RO0       0xB644
%define OBS_CR0_WP1       0xB648
%define OBS_RO_READ1      0xB64C
%define OBS_RO_AFTERPF    0xB650
%define OBS_PTE_RO1       0xB654
%define OBS_CR0_WP0       0xB658
%define OBS_AD_READ       0xB65C
%define OBS_PTE_AD        0xB660
%define OBS_USER_READ     0xB664
%define OBS_PTE_USER      0xB668
%define OBS_USER_WP1      0xB66C
%define OBS_CR0_BAD1      0xB670
%define OBS_CR0_BAD2      0xB674
%define OBS_CR0_BAD3      0xB678
%define OBS_CR0_DIRECT_WP 0xB67C
%define OBS_CR0_NOPG      0xB680
%define OBS_NOPG_READ     0xB684
%define OBS_CR0_REPG      0xB688
%define OBS_DATA_A4       0xB68C
%define OBS_CR0_CLRWP     0xB690
%define OBS_CR0_LMSW      0xB694
%define OBS_CR0_LMSW2     0xB698
%define OBS_SMSW          0xB69C
%define OBS_CR0_FINAL     0xB6A0
%define OBS_CR2_AFTER_GP  0xB6A4
%define OBS_CR2_WR        0xB6A8
%define OBS_CR2_AFTER_GP2 0xB6AC
%define OBS_CR2_AFTER_PF2 0xB6B0
%define OBS_CR3_FINAL     0xB6B4
%define OBS_PTE_RO_FINAL  0xB6B8
%define OBS_AD_WR         0xB700
%define OBS_USER_WR       0xB704
%define OBS_CR0_FINAL_DATA 0xB708
%define OBS_RO2_AFTER     0xB70C
%define OBS_DATA_A3       0xB710

%define OBS_EXP_GP_CR3  0xB6C0
%define OBS_EXP_PF_RO1  0xB6C4
%define OBS_EXP_GP_C01  0xB6C8
%define OBS_EXP_GP_C02  0xB6CC
%define OBS_EXP_GP_C03  0xB6D0
%define OBS_EXP_GP_C04  0xB6D4
%define OBS_EXP_PF_RO2  0xB6D8
%define OBS_EXP_GP_CR3B 0xB6DC

%define REMAP_DATA  0x00420000
%define REMAP_STACK 0x00410000

S1_BOOT

    ; Clear observation block and handler scratch.
    mov edi, OBS_SIG
    xor eax, eax
    mov ecx, 0x700 / 4
    rep stosd
    mov edi, ISR_VEC
    mov ecx, 32 / 4
    rep stosd

    MARK 0x00
    mov eax, cr0
    mov [OBS_CR0_RESET], eax
    mov eax, cr2
    mov [OBS_CR2_RESET], eax
    mov eax, cr3
    mov [OBS_CR3_RESET], eax

    ; ---------------- build page tables (paging off) ----------------
    ZERO_PAGE PD_A
    ZERO_PAGE PT0
    ZERO_PAGE PT1
    ZERO_PAGE PD_B
    ZERO_PAGE PT_B

    mov edi, PT0
    xor ecx, ecx
basic_pt0_loop:
    mov eax, ecx
    shl eax, 12
    or eax, 0x00000003
    mov [edi + ecx*4], eax
    inc ecx
    cmp ecx, 256
    jb basic_pt0_loop

    ; PT1: linear 0x00400000..0x004FFFFF
    mov dword [PT1 + 0x00*4], 0x00030003
    mov dword [PT1 + 0x10*4], 0x00031003
    mov dword [PT1 + 0x20*4], 0x00032003
    mov dword [PT1 + 0x30*4], 0x00034063
    mov dword [PT1 + 0x40*4], 0x00034080
    mov dword [PT1 + 0x41*4], 0x00034083
    mov dword [PT1 + 0x42*4], 0x00034081
    mov dword [PT1 + 0x43*4], 0x00039007
    mov dword [PT1 + 0x50*4], 0x00035021
    mov dword [PT1 + 0x60*4], 0x00036003
    mov dword [PT1 + 0x70*4], 0x00036003
    mov dword [PT1 + 0x71*4], 0x00000000
    mov dword [PT1 + 0x6F*4], 0x00000000

    mov dword [PD_A + 0*4], 0x00021003
    mov dword [PD_A + 1*4], 0x00022003
    mov dword [PD_A + 2*4], 0x00000080
    mov dword [PD_A + 3*4], 0x00000083
    mov dword [PD_A + 4*4], 0x00035083

    mov dword [PD_B + 0*4], 0x00021003
    mov dword [PD_B + 1*4], 0x00025003
    mov dword [PT_B + 0x20*4], 0x00033003

    ; ---------------- initialize physical data pages ----------------
    ; pattern source/dest for basic REP MOVSD under paging
    mov edi, 0x00010000
    mov eax, 0x10203040
    mov ecx, 8
basic_pat_src:
    mov [edi], eax
    add eax, 0x01010101
    add edi, 4
    dec ecx
    jnz basic_pat_src
    mov edi, 0x00010100
    xor eax, eax
    mov ecx, 8
    rep stosd

    ; remap blob -> physical 0x30000
    mov esi, remap_src
    mov edi, 0x00030000
    mov ecx, (remap_end - remap_src + 3) / 4
    rep movsd

    ; data page A (phys 0x32000)
    mov dword [0x00032000], 0xAAAAAAAA
    mov dword [0x00032004], 0x00000000
    mov dword [0x00032010], 0x00000000
    mov dword [0x00032014], 0x00000000
    mov dword [0x00032018], 0x00000000
    ; data page B (phys 0x33000)
    mov dword [0x00033000], 0xBBBBBBBB
    mov dword [0x00033004], 0x00000000
    ; A/D preset data page (phys 0x34000)
    mov dword [0x00034000], 0x13579BDF
    mov dword [0x00034004], 0x00000000
    mov dword [0x00034008], 0x00000000
    ; RO page (phys 0x35000): fill 0xCC then preset 64-bit value
    mov edi, 0x00035000
    mov eax, 0xCCCCCCCC
    mov ecx, 1024
    rep stosd
    mov dword [0x00035000], 0x11223344
    mov dword [0x00035004], 0x55667788
    ; RW page (phys 0x36000) zero
    mov edi, 0x00036000
    xor eax, eax
    mov ecx, 1024
    rep stosd
    ; user page (phys 0x39000)
    mov dword [0x00039000], 0x0000C0DE
    mov dword [0x00039004], 0x00000000
    mov dword [0x00039008], 0x00000000

    ; ---------------- enable paging ----------------
    mov eax, PD_A
    mov cr3, eax
    mov eax, cr0
    or eax, PG_BIT
    mov cr0, eax
    jmp short basic_after_pg
basic_after_pg:
    mov eax, cr0
    mov [OBS_CR0_PG], eax
    MARK 0x01

    ; ---------------- basic identity-mapped execution ----------------
    xor eax, eax
    mov ecx, 1
basic_sum_loop:
    add eax, ecx
    inc ecx
    cmp ecx, 11
    jb basic_sum_loop
    mov [OBS_BASIC_SUM], eax
    call basic_helper
    mov [OBS_BASIC_STACK], ebx
    mov esi, 0x00010000
    mov edi, 0x00010100
    mov ecx, 8
    rep movsd
    MARK 0x02

    ; ---------------- CR3 roots ----------------
    mov eax, cr3
    mov [OBS_CR3_A], eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_A1], eax
    mov eax, PD_A
    mov cr3, eax
    mov cr3, eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_A2], eax
    mov eax, PD_B
    mov cr3, eax
    mov eax, cr3
    mov [OBS_CR3_B], eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_B1], eax
    mov eax, PD_B
    mov cr3, eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_B2], eax
    mov dword [REMAP_DATA + 4], 0x0B0B0B0B
    invlpg [REMAP_DATA]
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_B3], eax

    ; CR3 reserved bit5 -> #GP(0), state unchanged
    mov dword [ISR_RESUME], basic_after_cr3_bad5
    mov dword [OBS_EXP_GP_CR3], basic_cr3_bad5_instr
    mov eax, 0x00024020
basic_cr3_bad5_instr:
    mov cr3, eax
    jmp basic_fail_cr3_bad5
basic_after_cr3_bad5:
    mov eax, cr3
    mov [OBS_CR3_BAD], eax
    ; CR3 reserved bit11 -> #GP(0)
    mov dword [ISR_RESUME], basic_after_cr3_bad11
    mov dword [OBS_EXP_GP_CR3B], basic_cr3_bad11_instr
    mov eax, 0x00024800
basic_cr3_bad11_instr:
    mov cr3, eax
    jmp basic_fail_cr3_bad11
basic_after_cr3_bad11:
    mov eax, cr3
    mov [OBS_CR3_BAD11], eax       ; must still be 0x00024000 here
    ; low bits 4:3 are stored, root aligned
    mov eax, 0x00020008
    mov cr3, eax
    mov eax, cr3
    mov [OBS_CR3_MASK_RB], eax     ; expect 0x00020008
    mov eax, PD_A
    mov cr3, eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_A3], eax
    MARK 0x03

    ; ---------------- WP / RO page / A-D sentinel ----------------
    mov dword [0x00450010], 0xAABBCCDD
    mov eax, [0x00450010]
    mov [OBS_RO_WP0], eax
    mov eax, [PT1 + 0x50*4]
    mov [OBS_PTE_RO0], eax
    mov eax, cr0
    or eax, WP_BIT
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_WP1], eax
    mov eax, [0x00450010]
    mov [OBS_RO_READ1], eax
    ; write to user RW page (P,RW,U/S) as ring0 under WP=1 succeeds
    mov dword [0x00443008], 0x12345678
    mov eax, [0x00443008]
    mov [OBS_USER_WP1], eax
    ; faulting write to RO page under WP=1
    mov dword [ISR_RESUME], basic_after_ro_fault
    mov dword [OBS_EXP_PF_RO1], basic_ro_write_instr
    MARK 0x04
basic_ro_write_instr:
    mov dword [0x00450010], 0xDEADBEEF
    jmp basic_fail_ro_fault
basic_after_ro_fault:
    mov eax, [0x00450010]
    mov [OBS_RO_AFTERPF], eax
    mov eax, [PT1 + 0x50*4]
    mov [OBS_PTE_RO1], eax
    mov eax, cr0
    and eax, ~WP_BIT
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_WP0], eax

    ; A/D preset entry works, stays unchanged
    mov eax, [0x00430000]
    mov [OBS_AD_READ], eax
    mov dword [0x00430008], 0x600DF00D
    mov eax, [0x00430008]
    mov [OBS_AD_WR], eax
    mov eax, [PT1 + 0x30*4]
    mov [OBS_PTE_AD], eax
    ; U/S=1 page accessible from ring0; A=D=0 entry unchanged
    mov eax, [0x00443000]
    mov [OBS_USER_READ], eax
    mov dword [0x00443004], 0x0000BEEF
    mov eax, [0x00443004]
    mov [OBS_USER_WR], eax
    mov eax, [PT1 + 0x43*4]
    mov [OBS_PTE_USER], eax
    MARK 0x05

    ; ---------------- CR0 exact write rules ----------------
    ; (a) reserved bit6 -> #GP(0), state unchanged
    mov dword [ISR_RESUME], basic_after_cr0_bad1
    mov dword [OBS_EXP_GP_C01], basic_cr0_bad1_instr
    mov eax, 0xE0000051
basic_cr0_bad1_instr:
    mov cr0, eax
    jmp basic_fail_cr0_bad1
basic_after_cr0_bad1:
    mov eax, cr0
    mov [OBS_CR0_BAD1], eax
    ; (b) new.PG=1 && new.PE=0 -> #GP(0)
    mov dword [ISR_RESUME], basic_after_cr0_bad2
    mov dword [OBS_EXP_GP_C02], basic_cr0_bad2_instr
    mov eax, 0x80000010
basic_cr0_bad2_instr:
    mov cr0, eax
    jmp basic_fail_cr0_bad2
basic_after_cr0_bad2:
    mov eax, cr0
    mov [OBS_CR0_BAD2], eax
    ; (c) old.PG=1 && new.PE=0 -> #GP(0), state unchanged
    mov dword [ISR_RESUME], basic_after_cr0_bad3
    mov dword [OBS_EXP_GP_C03], basic_cr0_bad3_instr
    mov eax, 0x60000010
basic_cr0_bad3_instr:
    mov cr0, eax
    jmp basic_fail_cr0_bad3
basic_after_cr0_bad3:
    mov eax, cr0
    mov [OBS_CR0_BAD3], eax
    ; CR2 must still hold the last #PF address (0x00450010) across #GPs
    mov eax, cr2
    mov [OBS_CR2_AFTER_GP], eax
    ; (d) legal direct write with WP=1 while old PG=1
    mov eax, CR0_BASE_WP
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_DIRECT_WP], eax
    ; (e) legal clear PG, keeping WP
    mov eax, 0x60010011
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_NOPG], eax
    mov dword [0x00010200], 0x0F0F0F0F
    mov eax, [0x00010200]
    mov [OBS_NOPG_READ], eax
    ; re-enable paging (WP still set)
    mov eax, cr0
    or eax, PG_BIT
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_REPG], eax
    mov eax, [REMAP_DATA]
    mov [OBS_DATA_A4], eax
    ; (f) legal clear WP by direct write
    mov eax, CR0_BASE_PG
    mov cr0, eax
    mov eax, cr0
    mov [OBS_CR0_CLRWP], eax
    ; (g) LMSW only updates PE/bits3:1, preserves bit4 and bits15:4, PG, WP
    mov ax, 0x0005
    lmsw ax
    mov eax, cr0
    mov [OBS_CR0_LMSW], eax
    mov ax, 0x0000
    lmsw ax
    mov eax, cr0
    mov [OBS_CR0_LMSW2], eax
    smsw eax
    mov [OBS_SMSW], eax
    mov eax, cr0
    mov [OBS_CR0_FINAL], eax
    ; verify paging still active after LMSW
    mov eax, [REMAP_DATA]
    mov [OBS_CR0_FINAL_DATA], eax
    MARK 0x06

    ; ---------------- MOV CR2 storage, only #PF updates CR2 ----------------
    mov eax, 0x12345678
    mov cr2, eax
    mov eax, cr2
    mov [OBS_CR2_WR], eax
    ; #GP via bad CR0 write must not change CR2
    mov dword [ISR_RESUME], basic_after_cr0_bad4
    mov dword [OBS_EXP_GP_C04], basic_cr0_bad4_instr
    mov eax, 0xE0000051
basic_cr0_bad4_instr:
    mov cr0, eax
    jmp basic_fail_cr0_bad4
basic_after_cr0_bad4:
    mov eax, cr2
    mov [OBS_CR2_AFTER_GP2], eax
    ; enable WP=1, then #PF write to RO page at 0x00450020
    mov eax, CR0_BASE_WP
    mov cr0, eax
    mov dword [ISR_RESUME], basic_after_ro2_fault
    mov dword [OBS_EXP_PF_RO2], basic_ro_write2_instr
basic_ro_write2_instr:
    mov dword [0x00450020], 0x0BADF00D
    jmp basic_fail_ro2_fault
basic_after_ro2_fault:
    mov eax, cr2
    mov [OBS_CR2_AFTER_PF2], eax
    mov eax, [0x00450020]
    mov [OBS_RO2_AFTER], eax
    mov eax, CR0_BASE_PG
    mov cr0, eax
    mov eax, [PT1 + 0x50*4]
    mov [OBS_PTE_RO_FINAL], eax
    mov eax, cr3
    mov [OBS_CR3_FINAL], eax
    MARK 0x07

    ; ---------------- non-identity remap execution ----------------
    ; physical 0x30000 blob executed at linear 0x00400000; data at
    ; linear 0x00420000 (phys 0x32000); stack at linear 0x00410000.
    mov esp, 0x00410020
    jmp dword 0x08:0x00400000

remap_done_identity:
    mov esp, KERNEL_TOP
    mov eax, [0x00032010]
    mov [0x0000B6E0], eax          ; expect 0xBBBBCCCC
    mov eax, [0x00032014]
    mov [0x0000B6E4], eax          ; expect 0x55667788
    mov eax, [0x00032018]
    mov [0x0000B6E8], eax          ; expect 0x00410020
    mov eax, [0x0003101C]
    mov [0x0000B6EC], eax          ; phys stack write 0x55667788
    MARK 0x08

    mov dword [OBS_SIG], 0x5A5A1234
    MARK 0xEE
    cli
    hlt
    jmp $

basic_helper:
    push ebx
    push ecx
    mov ebx, 0x11223344
    pop ecx
    pop ebx
    mov ebx, 0x22334455
    ret

basic_fail_cr3_bad5:
    mov dword [OBS_SIG], 0xBAD00001
    jmp basic_fail_halt
basic_fail_cr3_bad11:
    mov dword [OBS_SIG], 0xBAD00002
    jmp basic_fail_halt
basic_fail_ro_fault:
    mov dword [OBS_SIG], 0xBAD00003
    jmp basic_fail_halt
basic_fail_cr0_bad1:
    mov dword [OBS_SIG], 0xBAD00004
    jmp basic_fail_halt
basic_fail_cr0_bad2:
    mov dword [OBS_SIG], 0xBAD00005
    jmp basic_fail_halt
basic_fail_cr0_bad3:
    mov dword [OBS_SIG], 0xBAD00006
    jmp basic_fail_halt
basic_fail_cr0_bad4:
    mov dword [OBS_SIG], 0xBAD00007
    jmp basic_fail_halt
basic_fail_ro2_fault:
    mov dword [OBS_SIG], 0xBAD00008
basic_fail_halt:
    MARK 0xDE
    cli
    hlt
    jmp $

; Remap blob: position-independent relative control flow, absolute linear
; references into the remapped data/stack pages. Far jump returns to identity.
remap_src:
    mov eax, [0x00420000]
    mov ebx, 0x11112222
    add eax, ebx
    mov [0x00420010], eax
    push dword 0x55667788
    pop ecx
    mov [0x00420014], ecx
    mov [0x00420018], esp
    jmp dword 0x08:remap_done_identity
remap_end:

S1_EXC_HANDLERS
S1_DATA_SECTION
