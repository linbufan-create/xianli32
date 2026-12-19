; batch4b_s2_common.inc -- constants/macros for the S2 paging-protection
; directed self-test (CPL3 page protection, CR0.WP, COW repair + retry,
; zero-side-effect faults, delivery from CPL3, IRET outer return).
; ASCII only. Flat binary loaded at 0x1000 by tb_xianli32_batch4b_s2.
%ifndef BATCH4B_S2_COMMON_INC
%define BATCH4B_S2_COMMON_INC

%define KERNEL_TOP     0x00090000
%define ISR_STACK_TOP  0x00098000

%define TSS_BASE       0x0000A000
%define GDT_BASE       0x0000C000
%define IDT_BASE       0x0000D000

; Kernel observation block (page 0xB000, identity mapped supervisor RW).
%define OBS_SIG        0x0000B000
%define OBS_PFCNT      0x0000B004
%define K_OBS          0x0000B800
%define EXPT_BASE      0x0000B600
%define PFLOG          0x00080000
%define PFLOG_MAX      96

; Kernel variable aliases of the user control page (phys 0x33000).
%define K_CTL          0x00033000
%define K_CTL_ACTION   (K_CTL + 0x00)
%define K_CTL_RESUME   (K_CTL + 0x04)
%define K_CTL_FIXADDR  (K_CTL + 0x08)
%define K_CTL_FIXVAL   (K_CTL + 0x0C)
%define K_CTL_PEEK     (K_CTL + 0x10)

; Physical pages.
%define PD_PA          0x00020000
%define PT0_PA         0x00021000
%define PT1_PA         0x00022000
%define PT2_PA         0x00023000
%define PT1_PTE(i)     (PT1_PA + (i)*4)
%define PT2_PTE(i)     (PT2_PA + (i)*4)

%define PG_BIT         0x80000000
%define CR0_BASE_PG    0xE0000011
%define CR0_BASE_WP    0xE0010011

; PT1 index map (region A, linear 0x00400000 + idx*0x1000).
%define UCODE_BASE     0x00400000
%define I_CODE0        0x00
%define I_CODE1        0x01
%define I_CODE2        0x02
%define I_CTL          0x10
%define I_STACK        0x11
%define I_DATARO       0x12
%define I_SUPRW        0x13
%define I_SUPRO        0x14
%define I_RES          0x15
%define I_REP1         0x16
%define I_REP2         0x17
%define I_FUNC         0x18
%define I_FRESHA       0x19
%define I_FRESHB       0x1A

; User virtual addresses (region A).
%define U_CTL          0x00410000
%define U_STACK_TOP    0x00411F00
%define DATA_RO        0x00412000
%define SUP_RW         0x00413000
%define SUP_RO         0x00414000
%define URES           0x00415000
%define REP_DEST_A     0x00416FF8
%define REP_DEST_B     0x00417000
%define USR_FUNC       UV(user_func)

; Region B (PDE[2] -> PT2 at 0x23000), linear 0x00800000 + idx*0x1000.
%define B0_LIN         0x00800000
%define B1_LIN         0x00801000

; User result page URES (linear 0x00415000, phys 0x38000) header slots.
%define H_CS           0x00
%define H_EFL          0x04
%define H_SS           0x08
%define H_DS           0x0C
%define H_RDRO         0x10
%define H_RWRW         0x14
%define H_CALLFUNC     0x18
%define H_PUSHPOP      0x1C
%define H_ESP          0x20
%define H_MARK1        0x24
%define H_RO_RD1       0x28
%define H_RO_RD2       0x2C
%define H_MARK2        0x30
%define H_RO_RD3       0x34
%define H_RO_RD4       0x38
%define H_PUSHRET      0x3C
%define H_POPRET       0x40
%define H_CALLRET_EAX  0x44
%define H_CALLRET_ESP  0x48
%define H_CALLRET_MEM  0x4C
%define H_REP0         0x50
%define H_REP1         0x54
%define H_REP2         0x58
%define H_REP3         0x5C
%define H_Z_RO0        0x60
%define H_Z_RO1        0x64
%define H_TWO_RD0      0x68
%define H_TWO_RD1      0x6C
%define H_D1           0x70
%define H_D2           0x90
%define H_D3_EAX       0xB0
%define H_D3_ESP       0xB4
%define H_D4_ESP       0xB8
%define H_MARKB        0xC0
%define H_MARKD        0xC4
%define H_MARKA_END    0xC8
; Session E: outer IRETD retried after old-CPL #PF on the old-ESP frame read.
%define H_E_CS         0xD0
%define H_E_SS         0xD4
%define H_E_ESP        0xD8
%define H_E_EFL        0xDC
%define H_E_MAGIC      0xE0

; Capture blocks: 9 dwords = EFLAGS,EAX,ECX,EDX,EBX,EBP,ESI,EDI,ESP.
%define CAP_T3         0x100
%define CAP_T4         0x124
%define CAP_T5         0x148
%define CAP_T6         0x16C
%define CAP_T1         0x190
%define CAP_T2         0x1B4
%define CAP_T2B        0x1D8
%define CAP_TRDSUPRW   0x1FC
%define CAP_TRDSUPRO   0x220
%define CAP_TRD2_0     0x244
%define CAP_TRD2_1     0x268
%define CAP_TWR2_1     0x28C
%define CAP_TSTACK     0x2B0
%define CAP_TREP       0x2D4
%define CAP_TREPZ      0x2F8
%define REP_SRC        0x00415800

; GDT selectors.
%define SEL_KCODE      0x08
%define SEL_KDATA      0x10
%define SEL_UCODE      0x1B
%define SEL_UDATA      0x23
%define SEL_TSS        0x28

%macro GATE32 3
    dw %2
    dw %3
    db 0x00
    db %1
    dw 0x0000
%endmacro

%endif
