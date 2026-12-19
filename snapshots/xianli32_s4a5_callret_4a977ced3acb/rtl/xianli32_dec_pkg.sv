// xianli32_dec_pkg.sv -- internal decoder-to-core control packet (M1).
// ASCII only. Not part of the external verification contract; the contract
// boundary is xianli32_core and xianli32_pkg.
package xianli32_dec_pkg;
  import xianli32_pkg::*;

  typedef enum logic [7:0] {
    OP_UD = 8'd0,
    OP_NOP,
    OP_HLT,
    OP_MOV_RM_REG,
    OP_MOV_REG_RM,
    OP_MOV_REG_IMM,
    OP_MOV_RM_IMM,
    OP_MOV_RM_SREG,
    OP_MOV_SREG_RM,
    OP_LEA,
    OP_ALU_RM_REG,
    OP_ALU_REG_RM,
    OP_ALU_RM_IMM,
    OP_ALU_ACC_IMM,
    OP_TEST_RM_REG,
    OP_TEST_ACC_IMM,
    OP_TEST_RM_IMM,
    OP_UNARY_RM,
    OP_UNARY_REG,
    OP_JMP_REL,
    OP_JCC_REL,
    OP_CALL_REL,
    OP_RET,
    OP_RET_IMM,
    OP_PUSH_REG,
    OP_POP_REG,
    OP_PUSH_RM,
    OP_POP_RM,
    OP_PUSH_IMM,
    OP_PUSH_SEG,
    OP_POP_SEG,
    OP_XCHG_REG,
    OP_XCHG_RM_REG,
    OP_CLC,
    OP_STC,
    OP_CMC,
    OP_CLD,
    OP_STD,
    OP_CLI,
    OP_STI,
    OP_LAHF,
    OP_SAHF,
    OP_PUSHF,
    OP_POPF,
    OP_CBW_CWDE,
    OP_CWD_CDQ,
    OP_JMP_FAR,
    // M2 arithmetic / bit / string / port-I/O extension slice.
    OP_SHIFT_RM,
    OP_SHLD_RM_REG,
    OP_SHRD_RM_REG,
    OP_IMUL_R_RM,
    OP_IMUL_R_RM_IMM,
    OP_MUL_RM,
    OP_IMUL_RM,
    OP_DIV_RM,
    OP_IDIV_RM,
    OP_MOVZX,
    OP_MOVSX,
    OP_BSWAP,
    OP_STRING,
    OP_IN,
    OP_OUT,
    // M2 correctness extension: SETcc / bit test / bit scan.
    OP_SETCC,
    OP_BT_RM_REG,
    OP_BT_RM_IMM,
    OP_BITSCAN,
    // Protected-mode system instruction slice.
    OP_LGDT,
    OP_LIDT,
    OP_SMSW,
    OP_LMSW,
    OP_MOV_CR,
    OP_INT,
    OP_INT3,
    OP_INTO,
    OP_IRET,
    OP_CALL_FAR,
    OP_RETF,
    OP_RETF_IMM,
    // ISA gap batch 1: integer baseline completion.
    OP_CMOVCC,
    OP_CALL_RM,
    OP_JMP_RM,
    OP_LEAVE,
    OP_ENTER,
    OP_PUSHA,
    OP_POPA,
    OP_LOOP,
    OP_XLAT,
    // ISA gap batch 2: CPUID, locked RMW, FS/GS, far pointer loads, string I/O.
    OP_CPUID,
    OP_XADD,
    OP_CMPXCHG,
    OP_CMPXCHG8B,
    OP_LSS,
    OP_LFS,
    OP_LGS,
    OP_IO_STRING,
    // ISA gap batch 3: protected-mode system instructions, control/debug
    // registers, timestamp counter and the small MSR subset.
    OP_SLDT,
    OP_STR,
    OP_LLDT,
    OP_LTR,
    OP_VERR,
    OP_VERW,
    OP_SGDT,
    OP_SIDT,
    OP_INVLPG,
    OP_LAR,
    OP_LSL,
    OP_MOV_DR,
    OP_RDTSC,
    OP_RDMSR,
    OP_WRMSR,
    OP_CLTS
  } xianli32_op_e;

  // String operation sub-codes carried in alu_sel[2:0].
  localparam logic [2:0] STR_MOVS = 3'd0;
  localparam logic [2:0] STR_CMPS = 3'd1;
  localparam logic [2:0] STR_STOS = 3'd2;
  localparam logic [2:0] STR_LODS = 3'd3;
  localparam logic [2:0] STR_SCAS = 3'd4;

  typedef struct packed {
    xianli32_op_e    op;
    xianli32_width_e width;
    logic [7:0]  alu_sel;     // ALU digit / unary code / Jcc cc / sreg index
    logic [2:0]  reg_f;       // ModRM.reg or embedded reg code
    logic [2:0]  rm_f;        // ModRM.rm
    logic [31:0] imm;         // sign/zero-extended per opcode
    // Effective address pieces. Core registers the final offset using GPRs.
    logic        is_mem;
    logic        addr32;      // 67 override: 32-bit addressing
    logic [31:0] ea_disp;
    logic        ea_has_base;
    logic [2:0]  ea_base;
    logic        ea_has_index;
    logic [2:0]  ea_index;
    logic [1:0]  ea_scale;
    logic        ea_ss_default;
    logic [2:0]  seg;         // 0 ES,1 CS,2 SS,3 DS,4 FS,5 GS
    logic        rep;         // F3 prefix (string iteration)
    logic        repne;       // F2 prefix (CMPS/SCAS repeat while not equal)
    logic        lock;        // F0 prefix (validated as legal for this op/form)
    logic [31:0] imm2;        // upper immediate bytes (far pointer selector)
  } xianli32_dec_t;

endpackage : xianli32_dec_pkg
