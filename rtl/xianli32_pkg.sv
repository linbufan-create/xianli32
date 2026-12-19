// xianli32_pkg.sv -- shared types and constants for the XIANLI32 IA-32 soft core.
// Status: M0 design-start package. Field names are part of the core/verif
// contract; encodings may grow while the design is being implemented.
// ASCII only. Keep this file free of RTL behaviour.

package xianli32_pkg;

  // ---------------------------------------------------------------------------
  // Basic geometry
  // ---------------------------------------------------------------------------
  localparam int unsigned XLEN                = 32;
  localparam int unsigned MAX_INSN_BYTES      = 15;
  localparam int unsigned PREFETCH_BYTES      = 32;
  localparam int unsigned FETCH_LINE_BYTES    = 16;
  localparam int unsigned PAGE_BYTES          = 4096;
  localparam int unsigned UCODE_ENTRIES       = 512;
  localparam int unsigned UCODE_PC_W          = 9;

  // Reset state: real mode, CS.base = 0xFFFF0000, EIP = 0x0000FFF0.
  localparam logic [31:0] RESET_CS_BASE       = 32'hFFFF_0000;
  localparam logic [31:0] RESET_EIP           = 32'h0000_FFF0;
  localparam logic [31:0] RESET_VECTOR        = 32'hFFFF_FFF0;
  localparam logic [31:0] RESET_CR0           = 32'h6000_0010;
  localparam logic [31:0] RESET_EFLAGS        = 32'h0000_0002;

  // Architectural GPR numbers follow the ModRM/ModRM.SIB encoding order.
  localparam logic [3:0] REG_EAX = 4'd0;
  localparam logic [3:0] REG_ECX = 4'd1;
  localparam logic [3:0] REG_EDX = 4'd2;
  localparam logic [3:0] REG_EBX = 4'd3;
  localparam logic [3:0] REG_ESP = 4'd4;
  localparam logic [3:0] REG_EBP = 4'd5;
  localparam logic [3:0] REG_ESI = 4'd6;
  localparam logic [3:0] REG_EDI = 4'd7;
  // Microcode temporaries T0..T6 occupy encodings 8..14. 15 means "none".
  localparam logic [3:0] REG_T0   = 4'd8;
  localparam logic [3:0] REG_T1   = 4'd9;
  localparam logic [3:0] REG_T2   = 4'd10;
  localparam logic [3:0] REG_T3   = 4'd11;
  localparam logic [3:0] REG_T4   = 4'd12;
  localparam logic [3:0] REG_T5   = 4'd13;
  localparam logic [3:0] REG_T6   = 4'd14;
  // Renamed from REG_NONE: windows.h (pulled in by Verilator's C++ runtime)
  // defines REG_NONE as a macro, which breaks builds using --public-flat-rw.
  // The register-file module keeps its own private REG_NONE localparam.
  localparam logic [3:0] REG_NONE_IDX = 4'd15;

  // EFLAGS bit positions.
  localparam int unsigned FLAG_CF_BIT   = 0;
  localparam int unsigned FLAG_PF_BIT   = 2;
  localparam int unsigned FLAG_AF_BIT   = 4;
  localparam int unsigned FLAG_ZF_BIT   = 6;
  localparam int unsigned FLAG_SF_BIT   = 7;
  localparam int unsigned FLAG_TF_BIT   = 8;
  localparam int unsigned FLAG_IF_BIT   = 9;
  localparam int unsigned FLAG_DF_BIT   = 10;
  localparam int unsigned FLAG_OF_BIT   = 11;
  localparam int unsigned FLAG_IOPL_LSB = 12;
  localparam int unsigned FLAG_NT_BIT   = 14;
  localparam int unsigned FLAG_RF_BIT   = 16;
  localparam int unsigned FLAG_VM_BIT   = 17;
  localparam int unsigned FLAG_AC_BIT   = 18;
  localparam int unsigned FLAG_VIF_BIT  = 19;
  localparam int unsigned FLAG_VIP_BIT  = 20;
  localparam int unsigned FLAG_ID_BIT   = 21;

  // ---------------------------------------------------------------------------
  // Exceptions (vector numbers match the x86 IDT layout)
  // ---------------------------------------------------------------------------
  localparam logic [7:0] EXC_DE = 8'd0;   // divide error
  localparam logic [7:0] EXC_DB = 8'd1;   // debug
  localparam logic [7:0] EXC_NMI = 8'd2;  // non-maskable interrupt
  localparam logic [7:0] EXC_BP = 8'd3;   // breakpoint (int3)
  localparam logic [7:0] EXC_OF = 8'd4;   // overflow (into)
  localparam logic [7:0] EXC_BR = 8'd5;   // bound range
  localparam logic [7:0] EXC_UD = 8'd6;   // invalid opcode
  localparam logic [7:0] EXC_NM = 8'd7;   // device not available (no x87)
  localparam logic [7:0] EXC_DF = 8'd8;   // double fault (error code 0)
  localparam logic [7:0] EXC_TS = 8'd10;  // invalid TSS
  localparam logic [7:0] EXC_NP = 8'd11;  // segment not present
  localparam logic [7:0] EXC_SS = 8'd12;  // stack-segment fault
  localparam logic [7:0] EXC_GP = 8'd13;  // general protection
  localparam logic [7:0] EXC_PF = 8'd14;  // page fault
  localparam logic [7:0] EXC_MF = 8'd16;  // x87 FP error (never generated in v1)
  localparam logic [7:0] EXC_AC = 8'd17;  // alignment check (never generated)
  localparam logic [7:0] EXC_MC = 8'd18;  // machine check: physical bus error (no error code)
  localparam logic [7:0] EXC_DEFAULT_IRQ = 8'h20; // typical PIC remap base

  // True when the CPU pushes an error code for this exception vector.
  function automatic logic exc_has_error(input logic [7:0] vec);
    case (vec)
      EXC_DF, EXC_TS, EXC_NP, EXC_SS, EXC_GP, EXC_PF, EXC_AC: exc_has_error = 1'b1;
      default:                                                exc_has_error = 1'b0;
    endcase
  endfunction

  // ---------------------------------------------------------------------------
  // ALU
  // ---------------------------------------------------------------------------
  typedef enum logic [3:0] {
    ALU_ADD  = 4'd0,
    ALU_ADC  = 4'd1,
    ALU_SUB  = 4'd2,
    ALU_SBB  = 4'd3,
    ALU_AND  = 4'd4,
    ALU_OR   = 4'd5,
    ALU_XOR  = 4'd6,
    ALU_PASS_A = 4'd7,
    ALU_PASS_B = 4'd8,
    ALU_NOT_A  = 4'd9,
    ALU_NEG_A  = 4'd10,
    ALU_INC_A  = 4'd11,
    ALU_DEC_A  = 4'd12
  } xianli32_alu_op_e;

  typedef enum logic [1:0] {
    WIDTH_8  = 2'd0,
    WIDTH_16 = 2'd1,
    WIDTH_32 = 2'd2,
    WIDTH_64 = 2'd3   // atomic 8-byte write only (CMPXCHG8B m64 commit)
  } xianli32_width_e;

  // Packed order is {cf, pf, af, zf, sf, of}.
  typedef struct packed {
    logic cf;
    logic pf;
    logic af;
    logic zf;
    logic sf;
    logic of;
  } xianli32_alu_flags_t;

  // ---------------------------------------------------------------------------
  // Uop / microcode format (logical layout; final RTL encoder frozen at M1/M2)
  // ---------------------------------------------------------------------------
  typedef enum logic [4:0] {
    UOP_NOP       = 5'd0,
    UOP_ALU       = 5'd1,
    UOP_MOV       = 5'd2,
    UOP_LOAD      = 5'd3,
    UOP_STORE     = 5'd4,
    UOP_LEA       = 5'd5,
    UOP_JMP       = 5'd6,
    UOP_JCC       = 5'd7,
    UOP_CALL      = 5'd8,
    UOP_RET       = 5'd9,
    UOP_PUSH      = 5'd10,
    UOP_POP       = 5'd11,
    UOP_SHIFT     = 5'd12,
    UOP_MULDIV    = 5'd13,
    UOP_SYSTEM    = 5'd14,
    UOP_IRET      = 5'd15,
    UOP_INT       = 5'd16,
    UOP_HLT       = 5'd17,
    UOP_MICROCODE = 5'd18,
    UOP_COMMIT    = 5'd19
  } xianli32_uop_op_e;

  // Operand sources. A K_SPECIAL operand selects a special register through
  // the low bits of imm; see xianli32_special_e.
  localparam logic [1:0] K_REG     = 2'd0;
  localparam logic [1:0] K_IMM     = 2'd1;
  localparam logic [1:0] K_SPECIAL = 2'd2;
  localparam logic [1:0] K_ZERO    = 2'd3;

  typedef enum logic [5:0] {
    SPEC_NONE   = 6'd0,
    SPEC_EIP    = 6'd1,
    SPEC_EFLAGS = 6'd2,
    SPEC_CS     = 6'd3,
    SPEC_DS     = 6'd4,
    SPEC_ES     = 6'd5,
    SPEC_SS     = 6'd6,
    SPEC_FS     = 6'd7,
    SPEC_GS     = 6'd8,
    SPEC_CR0    = 6'd9,
    SPEC_CR2    = 6'd10,
    SPEC_CR3    = 6'd11,
    SPEC_CR4    = 6'd12,
    SPEC_DR0    = 6'd13,
    SPEC_DR1    = 6'd14,
    SPEC_DR2    = 6'd15,
    SPEC_DR3    = 6'd16,
    SPEC_DR6    = 6'd17,
    SPEC_DR7    = 6'd18,
    SPEC_TR     = 6'd19,
    SPEC_LDTR   = 6'd20,
    SPEC_GDTR_BASE  = 6'd21,
    SPEC_GDTR_LIMIT = 6'd22,
    SPEC_IDTR_BASE  = 6'd23,
    SPEC_IDTR_LIMIT = 6'd24
  } xianli32_special_e;

  // 94 bits of fields; tools pad the packed struct to 96 bits.
  typedef struct packed {
    xianli32_uop_op_e    op;        // operation class
    logic [3:0]      alu_sel;   // ALU/shift/condition sub-operation
    xianli32_width_e     width;     // operand width
    logic [3:0]      dst;       // destination register index (GPR/temp)
    logic [3:0]      src_a;     // source A register index
    logic [3:0]      src_b;     // source B register index
    logic [3:0]      src_c;     // source C (store data) register index
    logic [1:0]      dst_kind;  // K_*
    logic [1:0]      a_kind;    // K_*
    logic [1:0]      b_kind;    // K_*
    logic [1:0]      c_kind;    // K_*
    logic [31:0]     imm;       // immediate, displacement, or special index
    logic [4:0]      flags_r;   // EFLAGS read mask
    logic [4:0]      flags_w;   // EFLAGS write mask (CF PF AF ZF SF OF)
    logic [2:0]      seq;       // microcode sequencing mode
    logic            last;      // last uop of the macro-instruction
    logic            serialize; // front-end must stop after this macro-op
    logic [UCODE_PC_W-1:0] ucode_pc; // next microcode address / entry
    logic [2:0]      cond;      // microcode condition selector
  } xianli32_uop_t;

  // ---------------------------------------------------------------------------
  // Physical memory and port-I/O contracts at the xianli32_core boundary
  // ---------------------------------------------------------------------------
  // Request: master asserts valid until req_ready_i is high for one cycle.
  // Response: slave pulses rsp.valid (may be same cycle as accept or later);
  // only one request per port may be outstanding.
  // Line request: addr is 16-byte aligned, one 16-byte little-endian line
  // is returned with byte 0 at rsp.data[7:0].
  // rsp.err = 1: bus error on code fetch. The bad line is only marked; the
  // error is raised as machine check (#MC, vector 18, no error code) if and
  // when control actually reaches an instruction starting in that line.
  // saved_eip is that instruction's start EIP.
  typedef struct packed {
    logic        valid;
    logic [31:0] addr;    // physical, addr[3:0] == 0
    logic        bypass;  // cache/fill bypass request (CR0.CD or walker)
  } xianli32_imem_req_t;

  typedef struct packed {
    logic         valid;
    logic [127:0] data;
    logic         err;
  } xianli32_imem_rsp_t;

  // Data request: naturally aligned units. addr must be aligned to size.
  // size encoding: 0 = 1 byte, 1 = 2 bytes, 2 = 4 bytes. be is one-hot-able
  // within the aligned word; bits outside [size] must be zero.
  // addr is the aligned physical byte address; wdata is right-justified.
  // Responses carry right-justified, zero-extended rdata.
  // rsp.err = 1: bus error on data access, raised as machine check (#MC,
  // vector 18, no error code). The faulting macro-instruction makes no
  // architectural commit: no register/flag update beyond completed REP
  // iterations, no memory write on the failed access, saved_eip points at
  // the faulting instruction. Delivery rules are in docs/architecture.md.
  typedef struct packed {
    logic        valid;
    logic        write;
    logic [1:0]  size;    // 0:1B 1:2B 2:4B 3:atomic 8B write (see below)
    logic [3:0]  be;      // lanes inside the addressed dword; 4'hF for size=3
    logic [31:0] addr;    // physical, aligned to size; size=3 requires addr[2:0]==0
    logic [31:0] wdata;   // low dword / right-justified for size 0..2
    logic [31:0] wdata_hi;// high dword, used only when size=3 and write=1
    logic        bypass;  // page walker / uncached access
  } xianli32_dmem_req_t;

  // size=2'b11 is a single-transaction atomic 64-bit write:
  //   - write=1, addr[2:0]==3'b000, be==4'hF (both dwords, all byte lanes);
  //   - wdata is the low dword at addr, wdata_hi the high dword at addr+4;
  //   - the slave commits both dwords on one clock edge or, if it reports
  //     err=1, changes no byte at all; it must never split the request into
  //     two 32-bit transactions and must not synthesize a successful commit
  //     for an unsupported (read / misaligned / partial-be) size=3 request.
  //   - cores issue it only for an 8-byte-aligned linear address that fits
  //     in the 32-bit physical space and passes the 8-byte segment check.

  typedef struct packed {
    logic        valid;
    logic [31:0] rdata;
    logic        err;
  } xianli32_dmem_rsp_t;

  // Port-mapped I/O. addr is the 16-bit x86 I/O port address. Request held
  // until io_req_ready_i; slave pulses io_rsp_i.done. rdata right-justified.
  typedef struct packed {
    logic        valid;
    logic        write;
    logic [15:0] addr;
    logic [1:0]  size;    // 0=1B, 1=2B, 2=4B
    logic [31:0] wdata;
  } xianli32_io_req_t;

  typedef struct packed {
    logic        done;
    logic [31:0] rdata;
  } xianli32_io_rsp_t;

  // ---------------------------------------------------------------------------
  // Commit trace and debug read-only register port
  // ---------------------------------------------------------------------------
  // TRACE_LEVEL: 0 = none (outputs tied zero), 1 = compact (eip/len/eflags/
  // rep/iter_last and exception trace; wide snapshot fields tied zero),
  // 2 = full simulation snapshot (adds GPRs, segment selectors/bases, CRs).
  localparam int unsigned TRACE_NONE    = 0;
  localparam int unsigned TRACE_COMPACT = 1;
  localparam int unsigned TRACE_FULL    = 2;

  // gpr layout: EAX [31:0], ECX [63:32], EDX [95:64], EBX [127:96],
  // ESP [159:128], EBP [191:160], ESI [223:192], EDI [255:224].
  // seg_sel layout: CS [15:0], DS [31:16], ES [47:32], SS [63:48],
  // FS [79:64], GS [95:80].
  // One commit event per architectural step. EIP rules (frozen for M1):
  //   normal instruction : eip = start EIP of the instruction
  //   REP iteration      : eip = start EIP of the REP instruction while
  //                        iter_last=0; on the final iteration iter_last=1
  //                        and eip = EIP of the instruction after the REP
  //                        (M1 does not implement REP; rule is for M2+).
  //   HLT                : one event when entering the halted state, with
  //                        eip pointing after the HLT instruction
  //   exception/interrupt: no normal trace event; see xianli32_exc_trace_t:
  //                        fault saved_eip = faulting instruction start,
  //                        trap / external interrupt saved_eip = next
  //                        not-yet-executed instruction EIP.
  typedef struct packed {
    logic          valid;
    logic [31:0]   eip;
    logic [119:0]  instr;     // up to 15 bytes, first byte at [7:0]
    logic [3:0]    len;
    logic [255:0]  gpr;
    logic [31:0]   eflags;
    logic [31:0]   cr0;
    logic [31:0]   cr2;
    logic [31:0]   cr3;
    logic [95:0]   seg_sel;
    logic [31:0]   cs_base;
    logic [31:0]   ss_base;
    logic          rep;
    logic          iter_last;
  } xianli32_trace_t;

  // Emitted when an exception or external interrupt is accepted for delivery.
  // Mutually exclusive with xianli32_trace_t.valid. saved_eip is the value pushed
  // as return EIP (fault: faulting instruction; trap: following instruction;
  // external interrupt: next not-yet-executed instruction). error_code is
  // meaningful only when has_error=1; it is the value pushed on the stack.
  typedef struct packed {
    logic          valid;
    logic [7:0]    vector;
    logic [31:0]   error_code;
    logic          has_error;
    logic [31:0]   saved_eip;
  } xianli32_exc_trace_t;

  // Read-only debug register selectors (dbg_reg_i -> dbg_data_o).
  localparam logic [5:0] DBG_EAX        = 6'd0;
  localparam logic [5:0] DBG_ECX        = 6'd1;
  localparam logic [5:0] DBG_EDX        = 6'd2;
  localparam logic [5:0] DBG_EBX        = 6'd3;
  localparam logic [5:0] DBG_ESP        = 6'd4;
  localparam logic [5:0] DBG_EBP        = 6'd5;
  localparam logic [5:0] DBG_ESI        = 6'd6;
  localparam logic [5:0] DBG_EDI        = 6'd7;
  localparam logic [5:0] DBG_EIP        = 6'd8;
  localparam logic [5:0] DBG_EFLAGS     = 6'd9;
  localparam logic [5:0] DBG_CR0        = 6'd10;
  localparam logic [5:0] DBG_CR2        = 6'd11;
  localparam logic [5:0] DBG_CR3        = 6'd12;
  localparam logic [5:0] DBG_CR4        = 6'd13;
  localparam logic [5:0] DBG_CS         = 6'd14;
  localparam logic [5:0] DBG_DS         = 6'd15;
  localparam logic [5:0] DBG_ES         = 6'd16;
  localparam logic [5:0] DBG_SS         = 6'd17;
  localparam logic [5:0] DBG_FS         = 6'd18;
  localparam logic [5:0] DBG_GS         = 6'd19;
  localparam logic [5:0] DBG_CS_BASE    = 6'd20;
  localparam logic [5:0] DBG_SS_BASE    = 6'd21;
  localparam logic [5:0] DBG_GDTR_BASE  = 6'd22;
  localparam logic [5:0] DBG_GDTR_LIMIT = 6'd23;
  localparam logic [5:0] DBG_IDTR_BASE  = 6'd24;
  localparam logic [5:0] DBG_IDTR_LIMIT = 6'd25;
  localparam logic [5:0] DBG_TR         = 6'd26;
  localparam logic [5:0] DBG_LDTR       = 6'd27;

endpackage : xianli32_pkg
