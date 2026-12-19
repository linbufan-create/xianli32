// xianli32_decoder.sv -- byte-serial IA-32 decoder for the M1 real-mode core.
// Consumes instruction bytes one at a time (byte_req_o / byte_valid from the
// core fetch path), handles 66/67 and segment override prefixes, ModRM/SIB/
// displacement and immediate capture, then presents a registered control
// packet with done_o high for one cycle in D_DONE.
// Extended with REP/segment prefixes, 0F integer extensions, SETcc/BT/BSF,
// protected-mode system opcodes and a 6-byte immediate path for far pointers.
// d32_i selects 32-bit default operand/address size (CS.DB of a 32-bit
// protected-mode code segment); 0 keeps the legacy 16-bit real-mode default.
// ASCII only.

module xianli32_decoder
  import xianli32_pkg::*;
  import xianli32_dec_pkg::*;
(
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        start_i,
  input  logic        d32_i,
  output logic        byte_req_o,
  input  logic        byte_valid_i,
  input  logic [7:0]  byte_i,
  output xianli32_dec_t dec_o,
  output logic        done_o
);

  typedef enum logic [3:0] {
    D_PREFIX = 4'd0,
    D_OP2    = 4'd1,
    D_MODRM  = 4'd2,
    D_SIB    = 4'd3,
    D_DISP   = 4'd4,
    D_POST   = 4'd5,
    D_IMM    = 4'd6,
    D_DONE   = 4'd7,
    D_MOFFS  = 4'd8
  } dstate_e;

  dstate_e state_q;
  logic p66_q, p67_q, ovr_v_q, bad_pfx_q, rep_q, repne_q, lock_q;
  logic moffs_q;
  logic [2:0] ovr_q;
  logic [7:0] op1_q, op2_q, modrm_q, sib_q;
  logic [31:0] disp_q, disp_raw_q;
  logic [2:0] disp_shift_q;
  logic [4:0] disp_rem_q;
  logic [2:0] disp_nbytes_q;
  logic [47:0] imm_raw_q;
  logic [2:0] imm_shift_q;
  logic [4:0] imm_rem_q;
  logic [2:0] imm_nbytes_q;
  logic imm_sign_q;
  logic [31:0] imm2_q;

  xianli32_op_e op_q;
  xianli32_width_e width_q;
  logic [7:0] alu_q;
  logic [2:0] reg_q, rm_q;
  logic is_mem_q;
  logic [31:0] dec_imm_q;
  logic done_valid_q;

  // Effective address pieces after address-size and modrm/sib decode.
  logic [31:0] ea_disp_c;
  logic        ea_has_base_c, ea_has_index_c, ea_ss_default_c;
  logic [2:0]  ea_base_c, ea_index_c, seg_c;
  logic [1:0]  ea_scale_c;

  // Post-opcode decode outputs.
  xianli32_op_e post_op;
  xianli32_width_e post_width;
  logic [7:0] post_alu;
  logic [2:0] post_reg, post_rm;
  logic [3:0] post_imm_len;
  logic post_imm_sign;
  logic post_is_mem;
  logic post_lock;
  xianli32_width_e opw;
  logic [2:0] opw_bytes;

  // Address-generation helpers driven by the incoming byte.
  logic       mod_next_sib;
  logic [2:0] mod_next_disp_n;
  logic [2:0] sib_next_disp_n;

  logic [31:0] disp_next_raw;
  logic [47:0] imm_next_raw;
  logic        a32;
  assign a32 = p67_q ^ d32_i;

  function automatic logic need_modrm(input logic [7:0] op);
    begin
      if ((op <= 8'h3D) && (op[2:0] <= 3'd3)) begin
        need_modrm = 1'b1;
      end else begin
        case (op)
          8'h69, 8'h6B,
          8'h80, 8'h81, 8'h82, 8'h83, 8'h84, 8'h85, 8'h86, 8'h87,
          8'h88, 8'h89, 8'h8A, 8'h8B, 8'h8C, 8'h8D, 8'h8E, 8'h8F,
          8'hC0, 8'hC1, 8'hC6, 8'hC7, 8'hD0, 8'hD1, 8'hD2, 8'hD3,
          8'hF6, 8'hF7, 8'hFE, 8'hFF: need_modrm = 1'b1;
          default: need_modrm = 1'b0;
        endcase
      end
    end
  endfunction

  function automatic logic need_modrm_0f(input logic [7:0] op);
    begin
      case (op)
        8'h00, 8'h01, 8'h02, 8'h03, 8'h1F, 8'h20, 8'h21, 8'h22, 8'h23,
        8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47,
        8'h48, 8'h49, 8'h4A, 8'h4B, 8'h4C, 8'h4D, 8'h4E, 8'h4F,
        8'h90, 8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97,
        8'h98, 8'h99, 8'h9A, 8'h9B, 8'h9C, 8'h9D, 8'h9E, 8'h9F,
        8'hA3, 8'hA4, 8'hA5, 8'hAB, 8'hAC, 8'hAD, 8'hAF,
        8'hB0, 8'hB1, 8'hB2, 8'hB3, 8'hB4, 8'hB5, 8'hB6, 8'hB7,
        8'hBA, 8'hBB, 8'hBC, 8'hBD, 8'hBE, 8'hBF, 8'hC0, 8'hC1, 8'hC7:
        need_modrm_0f = 1'b1;
        default: need_modrm_0f = 1'b0;
      endcase
    end
  endfunction

  function automatic logic [31:0] sext_n(input logic [31:0] v, input logic [2:0] n, input logic sgn);
    begin
      if (!sgn) begin
        case (n)
          3'd1: sext_n = {24'd0, v[7:0]};
          3'd2: sext_n = {16'd0, v[15:0]};
          default: sext_n = v;
        endcase
      end else begin
        case (n)
          3'd1: sext_n = {{24{v[7]}}, v[7:0]};
          3'd2: sext_n = {{16{v[15]}}, v[15:0]};
          default: sext_n = v;
        endcase
      end
    end
  endfunction

  // --------------------------------------------------------------------------
  // Post-opcode classification (runs in D_POST).
  // --------------------------------------------------------------------------
  always_comb begin
    opw = (p66_q ^ d32_i) ? WIDTH_32 : WIDTH_16;
    opw_bytes = (p66_q ^ d32_i) ? 3'd4 : 3'd2;
    post_op = OP_UD;
    post_width = opw;
    post_alu = 8'd0;
    post_reg = modrm_q[5:3];
    post_rm = modrm_q[2:0];
    post_imm_len = 4'd0;
    post_imm_sign = 1'b0;
    post_is_mem = (modrm_q[7:6] != 2'b11);
    post_lock = lock_q;

    if (bad_pfx_q) begin
      post_op = OP_UD;
      post_is_mem = 1'b0;
    end else if (op1_q == 8'h0F) begin
      post_reg = modrm_q[5:3];
      post_rm = modrm_q[2:0];
      post_is_mem = (modrm_q[7:6] != 2'b11);
      post_width = opw;
      if ((op2_q >= 8'h40) && (op2_q <= 8'h4F)) begin
        post_op = OP_CMOVCC;
        post_width = opw;
        post_alu = {4'd0, op2_q[3:0]};
      end else if ((op2_q >= 8'h80) && (op2_q <= 8'h8F)) begin
        post_op = OP_JCC_REL;
        post_alu = {4'd0, op2_q[3:0]};
        post_imm_len = {1'b0, opw_bytes};
        post_imm_sign = 1'b1;
        post_is_mem = 1'b0; post_reg = 3'd0; post_rm = 3'd0;
      end else if ((op2_q >= 8'h90) && (op2_q <= 8'h9F)) begin
        post_op = OP_SETCC;
        post_width = WIDTH_8;
        post_alu = {4'd0, op2_q[3:0]};
      end else begin
        case (op2_q)
          8'h1F: begin
            // Multi-byte NOP: consume ModRM/SIB/displacement, no memory access.
            post_is_mem = 1'b0;
            post_reg = 3'd0;
            post_rm = 3'd0;
            if (modrm_q[5:3] == 3'd0) post_op = OP_NOP;
            else post_op = OP_UD;
          end
          8'h00: begin
            // 0F 00 group: SLDT/STR/LLDT/LTR/VERR/VERW, operand fixed 16.
            post_is_mem = (modrm_q[7:6] != 2'b11);
            post_reg = modrm_q[5:3];
            post_rm = modrm_q[2:0];
            post_width = WIDTH_16;
            case (modrm_q[5:3])
              3'd0: post_op = OP_SLDT;
              3'd1: post_op = OP_STR;
              3'd2: post_op = OP_LLDT;
              3'd3: post_op = OP_LTR;
              3'd4: post_op = OP_VERR;
              3'd5: post_op = OP_VERW;
              default: begin post_op = OP_UD; post_is_mem = 1'b0; end
            endcase
          end
          8'h01: begin
            post_is_mem = (modrm_q[7:6] != 2'b11);
            case (modrm_q[5:3])
              3'd0: begin
                if (post_is_mem) post_op = OP_SGDT;
                else begin post_op = OP_UD; post_is_mem = 1'b0; end
              end
              3'd1: begin
                if (post_is_mem) post_op = OP_SIDT;
                else begin post_op = OP_UD; post_is_mem = 1'b0; end
              end
              3'd2: begin
                if (post_is_mem) post_op = OP_LGDT;
                else begin post_op = OP_UD; post_is_mem = 1'b0; end
              end
              3'd3: begin
                if (post_is_mem) post_op = OP_LIDT;
                else begin post_op = OP_UD; post_is_mem = 1'b0; end
              end
              3'd4: begin
                // SMSW r/m16: a memory destination is always 16 bits; a
                // register destination uses the effective operand size so a
                // 32-bit form zero-extends into the full register.
                post_op = OP_SMSW;
                post_width = (modrm_q[7:6] != 2'b11) ? WIDTH_16 : opw;
              end
              3'd6: begin post_op = OP_LMSW; post_width = WIDTH_16; end
              3'd7: begin
                if (post_is_mem) post_op = OP_INVLPG;
                else begin post_op = OP_UD; post_is_mem = 1'b0; end
              end
              default: begin post_op = OP_UD; post_is_mem = 1'b0; end
            endcase
          end
          // ISA gap batch 2: CPUID, push/pop FS/GS, XADD, CMPXCHG,
          // CMPXCHG8B, LSS/LFS/LGS.
          8'hA2: begin
            post_op = OP_CPUID; post_width = WIDTH_32;
            post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          end
          8'hA0: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd4; post_reg = 0; post_rm = 0; post_is_mem = 0; end
          8'hA1: begin post_op = OP_POP_SEG;  post_width = opw; post_alu = 8'd4; post_reg = 0; post_rm = 0; post_is_mem = 0; end
          8'hA8: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd5; post_reg = 0; post_rm = 0; post_is_mem = 0; end
          8'hA9: begin post_op = OP_POP_SEG;  post_width = opw; post_alu = 8'd5; post_reg = 0; post_rm = 0; post_is_mem = 0; end
          8'hB0: begin post_op = OP_CMPXCHG; post_width = WIDTH_8; end
          8'hB1: begin post_op = OP_CMPXCHG; post_width = opw; end
          8'hC0: begin post_op = OP_XADD; post_width = WIDTH_8; end
          8'hC1: begin post_op = OP_XADD; post_width = opw; end
          8'hC7: begin
            if ((modrm_q[5:3] == 3'd1) && (modrm_q[7:6] != 2'b11)) begin
              post_op = OP_CMPXCHG8B; post_width = WIDTH_32;
            end else begin
              post_op = OP_UD; post_is_mem = 1'b0;
            end
          end
          8'hB2, 8'hB4, 8'hB5: begin
            // LSS / LFS / LGS: memory operand only; LSS cannot target ESP.
            if ((modrm_q[7:6] == 2'b11) ||
                ((op2_q == 8'hB2) && (modrm_q[5:3] == 3'd4) && (opw == WIDTH_32))) begin
              post_op = OP_UD; post_is_mem = 1'b0;
            end else begin
              post_op = (op2_q == 8'hB2) ? OP_LSS : ((op2_q == 8'hB4) ? OP_LFS : OP_LGS);
              post_width = opw;
            end
          end
          // ISA gap batch 3: LAR/LSL/CLTS and the other protected-mode
          // system opcodes merged below.
          8'h02: begin
            post_op = OP_LAR; post_width = opw;
            post_is_mem = (modrm_q[7:6] != 2'b11);
            post_reg = modrm_q[5:3]; post_rm = modrm_q[2:0];
          end
          8'h03: begin
            post_op = OP_LSL; post_width = opw;
            post_is_mem = (modrm_q[7:6] != 2'b11);
            post_reg = modrm_q[5:3]; post_rm = modrm_q[2:0];
          end
          8'h06: begin
            post_op = OP_CLTS; post_width = WIDTH_32;
            post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          end
          8'h20, 8'h22: begin
            // MOV r32, CRn / MOV CRn, r32: mod=11, reg selects CRn.
            post_reg = modrm_q[5:3];
            post_rm = modrm_q[2:0];
            post_is_mem = 1'b0;
            if ((modrm_q[7:6] != 2'b11) ||
                !((modrm_q[5:3] == 3'd0) || (modrm_q[5:3] == 3'd2) ||
                  (modrm_q[5:3] == 3'd3) || (modrm_q[5:3] == 3'd4))) begin
              post_op = OP_UD;
            end else begin
              post_op = OP_MOV_CR;
              post_width = WIDTH_32;
              post_alu = (op2_q == 8'h22) ? 8'd1 : 8'd0;
            end
          end
          8'h21, 8'h23: begin
            // MOV r32, DRn / MOV DRn, r32: mod=11, reg selects DRn.
            post_reg = modrm_q[5:3];
            post_rm = modrm_q[2:0];
            post_is_mem = 1'b0;
            if (modrm_q[7:6] != 2'b11) begin
              post_op = OP_UD;
            end else begin
              post_op = OP_MOV_DR;
              post_width = WIDTH_32;
              post_alu = (op2_q == 8'h23) ? 8'd1 : 8'd0;
            end
          end
          8'h30: begin
            post_op = OP_WRMSR; post_width = WIDTH_32;
            post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          end
          8'h31: begin
            post_op = OP_RDTSC; post_width = WIDTH_32;
            post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          end
          8'h32: begin
            post_op = OP_RDMSR; post_width = WIDTH_32;
            post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          end
          8'hA3: begin post_op = OP_BT_RM_REG; post_alu = 8'd0; post_width = opw; end
          8'hAB: begin post_op = OP_BT_RM_REG; post_alu = 8'd1; post_width = opw; end
          8'hB3: begin post_op = OP_BT_RM_REG; post_alu = 8'd2; post_width = opw; end
          8'hBB: begin post_op = OP_BT_RM_REG; post_alu = 8'd3; post_width = opw; end
          8'hBA: begin
            post_width = opw;
            case (modrm_q[5:3])
              3'd4: begin post_op = OP_BT_RM_IMM; post_alu = 8'd0; post_imm_len = 4'd1; end
              3'd5: begin post_op = OP_BT_RM_IMM; post_alu = 8'd1; post_imm_len = 4'd1; end
              3'd6: begin post_op = OP_BT_RM_IMM; post_alu = 8'd2; post_imm_len = 4'd1; end
              3'd7: begin post_op = OP_BT_RM_IMM; post_alu = 8'd3; post_imm_len = 4'd1; end
              default: begin post_op = OP_UD; post_is_mem = 1'b0; end
            endcase
          end
          8'hBC: begin post_op = OP_BITSCAN; post_alu = 8'd0; post_width = opw; end
          8'hBD: begin post_op = OP_BITSCAN; post_alu = 8'd1; post_width = opw; end
          8'hA4: begin post_op = OP_SHLD_RM_REG; post_imm_len = 4'd1; end
          8'hA5: begin post_op = OP_SHLD_RM_REG; post_alu = 8'h08; end
          8'hAC: begin post_op = OP_SHRD_RM_REG; post_imm_len = 4'd1; end
          8'hAD: begin post_op = OP_SHRD_RM_REG; post_alu = 8'h08; end
          8'hAF: begin post_op = OP_IMUL_R_RM; end
          8'hB6: begin post_op = OP_MOVZX; post_alu = 8'd0; end
          8'hB7: begin post_op = OP_MOVZX; post_alu = 8'd1; end
          8'hBE: begin post_op = OP_MOVSX; post_alu = 8'd0; end
          8'hBF: begin post_op = OP_MOVSX; post_alu = 8'd1; end
          8'hC8, 8'hC9, 8'hCA, 8'hCB, 8'hCC, 8'hCD, 8'hCE, 8'hCF: begin
            post_op = OP_BSWAP; post_width = WIDTH_32; post_reg = op2_q[2:0];
            post_rm = 3'd0; post_is_mem = 1'b0;
          end
          default: begin post_op = OP_UD; post_is_mem = 1'b0; end
        endcase
      end
    end else if ((op1_q <= 8'h3D) && (op1_q[2:0] <= 3'd5)) begin
      post_alu = {5'd0, op1_q[5:3]};
      case (op1_q[2:0])
        3'd0: begin post_op = OP_ALU_RM_REG; post_width = WIDTH_8; end
        3'd1: begin post_op = OP_ALU_RM_REG; post_width = opw; end
        3'd2: begin post_op = OP_ALU_REG_RM; post_width = WIDTH_8; end
        3'd3: begin post_op = OP_ALU_REG_RM; post_width = opw; end
        3'd4: begin
          post_op = OP_ALU_ACC_IMM; post_width = WIDTH_8;
          post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          post_imm_len = 4'd1;
        end
        3'd5: begin
          post_op = OP_ALU_ACC_IMM; post_width = opw;
          post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b0;
          post_imm_len = {1'b0, opw_bytes};
        end
        default: post_op = OP_UD;
      endcase
    end else begin
      case (op1_q)
        8'h06: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h0E: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h16: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd2; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h1E: begin post_op = OP_PUSH_SEG; post_width = opw; post_alu = 8'd3; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h07: begin post_op = OP_POP_SEG; post_width = opw; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h17: begin post_op = OP_POP_SEG; post_width = opw; post_alu = 8'd2; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h1F: begin post_op = OP_POP_SEG; post_width = opw; post_alu = 8'd3; post_reg = 0; post_rm = 0; post_is_mem = 0; end

        8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47: begin
          post_op = OP_UNARY_REG; post_width = opw; post_alu = 8'd0; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0;
        end
        8'h48, 8'h49, 8'h4A, 8'h4B, 8'h4C, 8'h4D, 8'h4E, 8'h4F: begin
          post_op = OP_UNARY_REG; post_width = opw; post_alu = 8'd1; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0;
        end
        8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57: begin
          post_op = OP_PUSH_REG; post_width = opw; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0;
        end
        8'h58, 8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F: begin
          post_op = OP_POP_REG; post_width = opw; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0;
        end
        8'h68: begin post_op = OP_PUSH_IMM; post_width = opw; post_imm_len = {1'b0, opw_bytes}; post_is_mem = 0; end
        8'h60: begin post_op = OP_PUSHA; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h61: begin post_op = OP_POPA; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h6A: begin post_op = OP_PUSH_IMM; post_width = opw; post_imm_len = 4'd1; post_imm_sign = 1'b1; post_is_mem = 0; end
        8'h69: begin post_op = OP_IMUL_R_RM_IMM; post_width = opw; post_imm_len = {1'b0, opw_bytes}; post_imm_sign = 1'b1; end
        8'h6B: begin post_op = OP_IMUL_R_RM_IMM; post_width = opw; post_imm_len = 4'd1; post_imm_sign = 1'b1; end
        8'h6C: begin post_op = OP_IO_STRING; post_width = WIDTH_8; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h6D: begin post_op = OP_IO_STRING; post_width = opw; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h6E: begin post_op = OP_IO_STRING; post_width = WIDTH_8; post_alu = 8'd1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h6F: begin post_op = OP_IO_STRING; post_width = opw; post_alu = 8'd1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h70, 8'h71, 8'h72, 8'h73, 8'h74, 8'h75, 8'h76, 8'h77,
        8'h78, 8'h79, 8'h7A, 8'h7B, 8'h7C, 8'h7D, 8'h7E, 8'h7F: begin
          post_op = OP_JCC_REL; post_width = opw; post_alu = {4'd0, op1_q[3:0]}; post_imm_len = 4'd1; post_imm_sign = 1'b1; post_is_mem = 0;
        end
        8'h80, 8'h82: begin post_op = OP_ALU_RM_IMM; post_width = WIDTH_8; post_alu = {5'd0, modrm_q[5:3]}; post_imm_len = 4'd1; end
        8'h81: begin post_op = OP_ALU_RM_IMM; post_width = opw; post_alu = {5'd0, modrm_q[5:3]}; post_imm_len = {1'b0, opw_bytes}; end
        8'h83: begin post_op = OP_ALU_RM_IMM; post_width = opw; post_alu = {5'd0, modrm_q[5:3]}; post_imm_len = 4'd1; post_imm_sign = 1'b1; end
        8'h84: begin post_op = OP_TEST_RM_REG; post_width = WIDTH_8; end
        8'h85: begin post_op = OP_TEST_RM_REG; post_width = opw; end
        8'h86: begin post_op = OP_XCHG_RM_REG; post_width = WIDTH_8; end
        8'h87: begin post_op = OP_XCHG_RM_REG; post_width = opw; end
        8'h88: begin post_op = OP_MOV_RM_REG; post_width = WIDTH_8; end
        8'h89: begin post_op = OP_MOV_RM_REG; post_width = opw; end
        8'h8A: begin post_op = OP_MOV_REG_RM; post_width = WIDTH_8; end
        8'h8B: begin post_op = OP_MOV_REG_RM; post_width = opw; end
        8'h8C: begin
          if (modrm_q[5:3] > 3'd5) begin post_op = OP_UD; post_is_mem = 0; end
          else begin
            // MOV r/m16,Sreg: memory destination is always a 16-bit store;
            // register destination uses the effective operand size (32-bit
            // form zero-extends, 16-bit form preserves the upper half).
            post_op = OP_MOV_RM_SREG;
            post_width = (modrm_q[7:6] != 2'b11) ? WIDTH_16 : opw;
            post_alu = {5'd0, modrm_q[5:3]};
          end
        end
        8'h8D: begin
          if (modrm_q[7:6] == 2'b11) begin post_op = OP_UD; post_is_mem = 0; end
          else begin post_op = OP_LEA; post_width = opw; end
        end
        8'h8E: begin
          if ((modrm_q[5:3] > 3'd5) || (modrm_q[5:3] == 3'd1)) begin post_op = OP_UD; post_is_mem = 0; end
          else begin post_op = OP_MOV_SREG_RM; post_width = WIDTH_16; post_alu = {5'd0, modrm_q[5:3]}; end
        end
        8'h8F: begin
          if (modrm_q[5:3] == 3'd0) begin post_op = OP_POP_RM; post_width = opw; end
          else begin post_op = OP_UD; post_is_mem = 0; end
        end
        8'h90: begin post_op = OP_NOP; post_is_mem = 0; post_reg = 0; post_rm = 0; end
        8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97: begin
          post_op = OP_XCHG_REG; post_width = opw; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0;
        end
        8'h98: begin post_op = OP_CBW_CWDE; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h99: begin post_op = OP_CWD_CDQ; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h9C: begin post_op = OP_PUSHF; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h9D: begin post_op = OP_POPF; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h9E: begin post_op = OP_SAHF; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'h9F: begin post_op = OP_LAHF; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hA8: begin post_op = OP_TEST_ACC_IMM; post_width = WIDTH_8; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hA9: begin post_op = OP_TEST_ACC_IMM; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = {1'b0, opw_bytes}; end

        8'hB0, 8'hB1, 8'hB2, 8'hB3, 8'hB4, 8'hB5, 8'hB6, 8'hB7: begin
          post_op = OP_MOV_REG_IMM; post_width = WIDTH_8; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1;
        end
        8'hB8, 8'hB9, 8'hBA, 8'hBB, 8'hBC, 8'hBD, 8'hBE, 8'hBF: begin
          post_op = OP_MOV_REG_IMM; post_width = opw; post_reg = op1_q[2:0]; post_rm = 0; post_is_mem = 0; post_imm_len = {1'b0, opw_bytes};
        end
        8'hC2: begin post_op = OP_RET_IMM; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd2; end
        8'hC3: begin post_op = OP_RET; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hCA: begin post_op = OP_RETF_IMM; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd2; end
        8'hCB: begin post_op = OP_RETF; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hC8: begin
          // ENTER imm16, imm8: D_IMM packs raw bytes little-endian, so
          // dec.imm[15:0] is the allocation size and dec.imm[23:16] is the
          // nesting-level byte (effective level is its low 5 bits).
          post_op = OP_ENTER; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0;
          post_imm_len = 4'd3; post_imm_sign = 1'b0;
        end
        8'hC9: begin post_op = OP_LEAVE; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hCC: begin post_op = OP_INT3; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hCD: begin post_op = OP_INT; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hCE: begin post_op = OP_INTO; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hCF: begin post_op = OP_IRET; post_width = opw; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hC0: begin post_op = OP_SHIFT_RM; post_width = WIDTH_8; post_alu = {5'd0, modrm_q[5:3]}; post_imm_len = 4'd1; end
        8'hC1: begin post_op = OP_SHIFT_RM; post_width = opw; post_alu = {5'd0, modrm_q[5:3]}; post_imm_len = 4'd1; end
        8'hC6: begin
          if (modrm_q[5:3] == 3'd0) begin post_op = OP_MOV_RM_IMM; post_width = WIDTH_8; post_imm_len = 4'd1; end
          else begin post_op = OP_UD; post_is_mem = 0; end
        end
        8'hC7: begin
          if (modrm_q[5:3] == 3'd0) begin post_op = OP_MOV_RM_IMM; post_width = opw; post_imm_len = {1'b0, opw_bytes}; end
          else begin post_op = OP_UD; post_is_mem = 0; end
        end
        8'h9A: begin
          post_op = OP_CALL_FAR; post_width = opw;
          post_imm_len = {1'b0, opw_bytes} + 4'd2;
          post_imm_sign = 1'b0; post_reg = 0; post_rm = 0; post_is_mem = 0;
        end
        8'hEA: begin
          post_op = OP_JMP_FAR; post_width = opw;
          post_imm_len = {1'b0, opw_bytes} + 4'd2;
          post_imm_sign = 1'b0; post_reg = 0; post_rm = 0; post_is_mem = 0;
        end
        8'hD0: begin post_op = OP_SHIFT_RM; post_width = WIDTH_8; post_alu = {3'b000, 1'b1, 1'b0, modrm_q[5:3]}; end
        8'hD1: begin post_op = OP_SHIFT_RM; post_width = opw; post_alu = {3'b000, 1'b1, 1'b0, modrm_q[5:3]}; end
        8'hD2: begin post_op = OP_SHIFT_RM; post_width = WIDTH_8; post_alu = {4'd0, 1'b1, modrm_q[5:3]}; end
        8'hD3: begin post_op = OP_SHIFT_RM; post_width = opw; post_alu = {4'd0, 1'b1, modrm_q[5:3]}; end
        8'hD7: begin post_op = OP_XLAT; post_width = WIDTH_8; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hA4: begin post_op = OP_STRING; post_width = WIDTH_8; post_alu = {5'd0, STR_MOVS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hA5: begin post_op = OP_STRING; post_width = opw; post_alu = {5'd0, STR_MOVS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hA6: begin post_op = OP_STRING; post_width = WIDTH_8; post_alu = {5'd0, STR_CMPS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hA7: begin post_op = OP_STRING; post_width = opw; post_alu = {5'd0, STR_CMPS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        // Accumulator direct-offset moves. Reg field 0 is AL/AX/EAX; the
        // literal moffs is an address-size offset, not a ModRM displacement.
        8'hA0: begin post_op = OP_MOV_REG_RM; post_width = WIDTH_8; post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b1; end
        8'hA1: begin post_op = OP_MOV_REG_RM; post_width = opw; post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b1; end
        8'hA2: begin post_op = OP_MOV_RM_REG; post_width = WIDTH_8; post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b1; end
        8'hA3: begin post_op = OP_MOV_RM_REG; post_width = opw; post_reg = 3'd0; post_rm = 3'd0; post_is_mem = 1'b1; end
        8'hAA: begin post_op = OP_STRING; post_width = WIDTH_8; post_alu = {5'd0, STR_STOS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hAB: begin post_op = OP_STRING; post_width = opw; post_alu = {5'd0, STR_STOS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hAC: begin post_op = OP_STRING; post_width = WIDTH_8; post_alu = {5'd0, STR_LODS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hAD: begin post_op = OP_STRING; post_width = opw; post_alu = {5'd0, STR_LODS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hAE: begin post_op = OP_STRING; post_width = WIDTH_8; post_alu = {5'd0, STR_SCAS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hAF: begin post_op = OP_STRING; post_width = opw; post_alu = {5'd0, STR_SCAS}; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hE4: begin post_op = OP_IN; post_width = WIDTH_8; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hE5: begin post_op = OP_IN; post_width = opw; post_alu = 8'd0; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hE6: begin post_op = OP_OUT; post_width = WIDTH_8; post_alu = 8'd1; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hE7: begin post_op = OP_OUT; post_width = opw; post_alu = 8'd1; post_reg = 0; post_rm = 0; post_is_mem = 0; post_imm_len = 4'd1; end
        8'hEC: begin post_op = OP_IN; post_width = WIDTH_8; post_alu = 8'd2; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hED: begin post_op = OP_IN; post_width = opw; post_alu = 8'd2; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hEE: begin post_op = OP_OUT; post_width = WIDTH_8; post_alu = 8'd3; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hEF: begin post_op = OP_OUT; post_width = opw; post_alu = 8'd3; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hE8: begin post_op = OP_CALL_REL; post_width = opw; post_imm_len = {1'b0, opw_bytes}; post_imm_sign = 1'b1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hE9: begin post_op = OP_JMP_REL; post_width = opw; post_imm_len = {1'b0, opw_bytes}; post_imm_sign = 1'b1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hEB: begin post_op = OP_JMP_REL; post_width = opw; post_imm_len = 4'd1; post_imm_sign = 1'b1; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hE0, 8'hE1, 8'hE2, 8'hE3: begin
          post_op = OP_LOOP; post_width = opw; post_alu = {6'd0, op1_q[1:0]};
          post_imm_len = 4'd1; post_imm_sign = 1'b1; post_reg = 0; post_rm = 0; post_is_mem = 0;
        end
        8'hF4: begin post_op = OP_HLT; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hF5: begin post_op = OP_CMC; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hF6: begin
          post_width = WIDTH_8;
          case (modrm_q[5:3])
            3'd0, 3'd1: begin post_op = OP_TEST_RM_IMM; post_imm_len = 4'd1; end
            3'd2: begin post_op = OP_UNARY_RM; post_alu = 8'd2; end
            3'd3: begin post_op = OP_UNARY_RM; post_alu = 8'd3; end
            3'd4: begin post_op = OP_MUL_RM; end
            3'd5: begin post_op = OP_IMUL_RM; end
            3'd6: begin post_op = OP_DIV_RM; end
            3'd7: begin post_op = OP_IDIV_RM; end
            default: begin post_op = OP_UD; post_is_mem = 0; end
          endcase
        end
        8'hF7: begin
            post_width = opw;
          case (modrm_q[5:3])
            3'd0, 3'd1: begin post_op = OP_TEST_RM_IMM; post_imm_len = {1'b0, opw_bytes}; end
            3'd2: begin post_op = OP_UNARY_RM; post_alu = 8'd2; end
            3'd3: begin post_op = OP_UNARY_RM; post_alu = 8'd3; end
            3'd4: begin post_op = OP_MUL_RM; end
            3'd5: begin post_op = OP_IMUL_RM; end
            3'd6: begin post_op = OP_DIV_RM; end
            3'd7: begin post_op = OP_IDIV_RM; end
            default: begin post_op = OP_UD; post_is_mem = 0; end
          endcase
        end
        8'hF8: begin post_op = OP_CLC; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hF9: begin post_op = OP_STC; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hFA: begin post_op = OP_CLI; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hFB: begin post_op = OP_STI; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hFC: begin post_op = OP_CLD; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hFD: begin post_op = OP_STD; post_reg = 0; post_rm = 0; post_is_mem = 0; end
        8'hFE: begin
          post_width = WIDTH_8;
          if (modrm_q[5:3] == 3'd0) begin post_op = OP_UNARY_RM; post_alu = 8'd0; end
          else if (modrm_q[5:3] == 3'd1) begin post_op = OP_UNARY_RM; post_alu = 8'd1; end
          else begin post_op = OP_UD; post_is_mem = 0; end
        end
        8'hFF: begin
          post_width = opw;
          case (modrm_q[5:3])
            3'd0: begin post_op = OP_UNARY_RM; post_alu = 8'd0; end
            3'd1: begin post_op = OP_UNARY_RM; post_alu = 8'd1; end
            3'd2: begin post_op = OP_CALL_RM; end
            3'd4: begin post_op = OP_JMP_RM; end
            3'd6: begin post_op = OP_PUSH_RM; end
            default: begin post_op = OP_UD; post_is_mem = 0; end
          endcase
        end
        default: begin
          post_op = OP_UD;
          post_is_mem = 1'b0;
        end
      endcase
    end
    // LOCK (F0) legality: accepted only on the architecturally lockable
    // read-modify-write instructions with a memory destination (Intel SDM
    // lockable list): ADD/ADC/SUB/SBB/AND/OR/XOR (not CMP), NOT/NEG/INC/DEC,
    // XCHG, XADD, CMPXCHG, CMPXCHG8B and BTS/BTR/BTC with a register source.
    // Shifts, SHLD/SHRD, BT (read-only), BT/BTS/BTR/BTC with immediate source,
    // register forms, non-RMW ops and unsupported opcodes decode to #UD
    // before any operand access or architectural change.
    if (post_lock) begin
      case (post_op)
        OP_XADD, OP_CMPXCHG: begin
          if (!post_is_mem) post_op = OP_UD;
        end
        OP_CMPXCHG8B: begin
        end
        OP_ALU_RM_REG, OP_ALU_RM_IMM: begin
          if (!post_is_mem || (post_alu[2:0] == 3'd7)) post_op = OP_UD;
        end
        OP_UNARY_RM, OP_XCHG_RM_REG: begin
          if (!post_is_mem) post_op = OP_UD;
        end
        OP_BT_RM_REG: begin
          if (!post_is_mem || (post_alu < 8'd1) || (post_alu > 8'd3)) post_op = OP_UD;
        end
        // LOCK with an immediate bit-test form (BT/BTS/BTR/BTC r/m,imm8)
        // is #UD; only the memory + register forms are lockable.
        OP_BT_RM_IMM: begin
          post_op = OP_UD;
        end
        default: post_op = OP_UD;
      endcase
      if (post_op == OP_UD) begin
        post_is_mem = 1'b0;
        post_reg = 3'd0;
        post_rm = 3'd0;
        post_alu = 8'd0;
        post_imm_len = 4'd0;
      end
    end
  end

  // --------------------------------------------------------------------------
  // Effective address pieces and segment selection.
  // --------------------------------------------------------------------------
  always_comb begin
    ea_disp_c = disp_q;
    ea_has_base_c = 1'b0;
    ea_base_c = 3'd0;
    ea_has_index_c = 1'b0;
    ea_index_c = 3'd0;
    ea_scale_c = 2'd0;
    ea_ss_default_c = 1'b0;
    if (is_mem_q && moffs_q) begin
      // A0-A3: moffs is already a zero-extended 16/32-bit offset in DS.
      ea_has_base_c = 1'b0;
      ea_has_index_c = 1'b0;
      ea_ss_default_c = 1'b0;
    end else if (is_mem_q && !a32) begin
      case (modrm_q[2:0])
        3'd0: begin ea_has_base_c = 1; ea_base_c = 3'd3; ea_has_index_c = 1; ea_index_c = 3'd6; end
        3'd1: begin ea_has_base_c = 1; ea_base_c = 3'd3; ea_has_index_c = 1; ea_index_c = 3'd7; end
        3'd2: begin ea_has_base_c = 1; ea_base_c = 3'd5; ea_has_index_c = 1; ea_index_c = 3'd6; ea_ss_default_c = 1; end
        3'd3: begin ea_has_base_c = 1; ea_base_c = 3'd5; ea_has_index_c = 1; ea_index_c = 3'd7; ea_ss_default_c = 1; end
        3'd4: begin ea_has_index_c = 1; ea_index_c = 3'd6; end
        3'd5: begin ea_has_index_c = 1; ea_index_c = 3'd7; end
        3'd6: begin
          if (modrm_q[7:6] == 2'b00) begin
            ea_has_base_c = 0; ea_has_index_c = 0;
          end else begin
            ea_has_base_c = 1; ea_base_c = 3'd5; ea_ss_default_c = 1;
          end
        end
        default: begin ea_has_base_c = 1; ea_base_c = 3'd3; end
      endcase
    end else if (is_mem_q && a32) begin
      if (modrm_q[2:0] == 3'd4) begin
        ea_scale_c = sib_q[7:6];
        if (sib_q[5:3] != 3'd4) begin
          ea_has_index_c = 1'b1;
          ea_index_c = sib_q[5:3];
        end
        if (!((modrm_q[7:6] == 2'b00) && (sib_q[2:0] == 3'd5))) begin
          ea_has_base_c = 1'b1;
          ea_base_c = sib_q[2:0];
          if ((sib_q[2:0] == 3'd5) || (sib_q[2:0] == 3'd4)) ea_ss_default_c = 1'b1;
        end
      end else if (!((modrm_q[7:6] == 2'b00) && (modrm_q[2:0] == 3'd5))) begin
        ea_has_base_c = 1'b1;
        ea_base_c = modrm_q[2:0];
        if (modrm_q[2:0] == 3'd5) ea_ss_default_c = 1'b1;
      end
    end
    if (!is_mem_q) begin
      ea_disp_c = 32'd0;
      ea_has_base_c = 1'b0; ea_has_index_c = 1'b0;
      ea_base_c = 3'd0; ea_index_c = 3'd0; ea_scale_c = 2'd0;
      ea_ss_default_c = 1'b0;
    end
    seg_c = ovr_v_q ? ovr_q : ((moffs_q || !ea_ss_default_c) ? 3'd3 : 3'd2);
  end

  // ModRM/SIB displacement length helpers.
  always_comb begin
    mod_next_sib = 1'b0;
    mod_next_disp_n = 3'd0;
    if (byte_i[7:6] != 2'b11) begin
      if (a32) begin
        if (byte_i[2:0] == 3'd4) begin
          mod_next_sib = 1'b1;
        end else if ((byte_i[7:6] == 2'b00) && (byte_i[2:0] == 3'd5)) begin
          mod_next_disp_n = 3'd4;
        end else if (byte_i[7:6] == 2'b01) begin
          mod_next_disp_n = 3'd1;
        end else if (byte_i[7:6] == 2'b10) begin
          mod_next_disp_n = 3'd4;
        end
      end else begin
        if ((byte_i[7:6] == 2'b00) && (byte_i[2:0] == 3'd6)) begin
          mod_next_disp_n = 3'd2;
        end else if (byte_i[7:6] == 2'b01) begin
          mod_next_disp_n = 3'd1;
        end else if (byte_i[7:6] == 2'b10) begin
          mod_next_disp_n = 3'd2;
        end
      end
    end
  end

  always_comb begin
    sib_next_disp_n = 3'd0;
    if ((modrm_q[7:6] == 2'b00) && (byte_i[2:0] == 3'd5)) begin
      sib_next_disp_n = 3'd4;
    end else if (modrm_q[7:6] == 2'b01) begin
      sib_next_disp_n = 3'd1;
    end else if (modrm_q[7:6] == 2'b10) begin
      sib_next_disp_n = 3'd4;
    end
  end

  assign disp_next_raw = disp_raw_q | ({24'd0, byte_i} << (8 * disp_shift_q));
  assign imm_next_raw  = imm_raw_q  | ({40'd0, byte_i} << (8 * imm_shift_q));

  // Byte request and done flags.
  always_comb begin
    byte_req_o = 1'b0;
    case (state_q)
      D_PREFIX, D_OP2, D_MODRM, D_SIB, D_DISP, D_IMM, D_MOFFS: byte_req_o = 1'b1;
      default: byte_req_o = 1'b0;
    endcase
  end
  assign done_o = (state_q == D_DONE) && done_valid_q;

  assign dec_o.op = op_q;
  assign dec_o.width = width_q;
  assign dec_o.alu_sel = alu_q;
  assign dec_o.reg_f = reg_q;
  assign dec_o.rm_f = rm_q;
  assign dec_o.imm = dec_imm_q;
  assign dec_o.is_mem = is_mem_q;
  assign dec_o.addr32 = a32;
  assign dec_o.ea_disp = ea_disp_c;
  assign dec_o.ea_has_base = ea_has_base_c;
  assign dec_o.ea_base = ea_base_c;
  assign dec_o.ea_has_index = ea_has_index_c;
  assign dec_o.ea_index = ea_index_c;
  assign dec_o.ea_scale = ea_scale_c;
  assign dec_o.ea_ss_default = ea_ss_default_c;
  assign dec_o.seg = seg_c;
  assign dec_o.rep = rep_q;
  assign dec_o.repne = repne_q;
  assign dec_o.lock = lock_q;
  assign dec_o.imm2 = imm2_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= D_DONE;
      done_valid_q <= 1'b0;
      p66_q <= 1'b0; p67_q <= 1'b0; ovr_v_q <= 1'b0; bad_pfx_q <= 1'b0; rep_q <= 1'b0; repne_q <= 1'b0; lock_q <= 1'b0;
      moffs_q <= 1'b0;
      ovr_q <= 3'd0; op1_q <= 8'd0; op2_q <= 8'd0; modrm_q <= 8'd0; sib_q <= 8'd0;
      disp_q <= 32'd0; disp_raw_q <= 32'd0; disp_shift_q <= 3'd0; disp_rem_q <= 5'd0; disp_nbytes_q <= 3'd0;
      imm_raw_q <= 48'd0; imm_shift_q <= 3'd0; imm_rem_q <= 5'd0; imm_nbytes_q <= 3'd0; imm_sign_q <= 1'b0;
      imm2_q <= 32'd0;
      op_q <= OP_UD; width_q <= WIDTH_16; alu_q <= 8'd0; reg_q <= 3'd0; rm_q <= 3'd0; is_mem_q <= 1'b0; dec_imm_q <= 32'd0;
    end else if (start_i) begin
      state_q <= D_PREFIX;
      done_valid_q <= 1'b0;
      p66_q <= 1'b0; p67_q <= 1'b0; ovr_v_q <= 1'b0; bad_pfx_q <= 1'b0; rep_q <= 1'b0; repne_q <= 1'b0; lock_q <= 1'b0; ovr_q <= 3'd0;
      moffs_q <= 1'b0;
      op1_q <= 8'd0; op2_q <= 8'd0; modrm_q <= 8'd0; sib_q <= 8'd0;
      disp_q <= 32'd0; disp_raw_q <= 32'd0; disp_shift_q <= 3'd0; disp_rem_q <= 5'd0; disp_nbytes_q <= 3'd0;
      imm_raw_q <= 48'd0; imm_shift_q <= 3'd0; imm_rem_q <= 5'd0; imm_nbytes_q <= 3'd0; imm_sign_q <= 1'b0;
      imm2_q <= 32'd0;
      op_q <= OP_UD; width_q <= WIDTH_16; alu_q <= 8'd0; reg_q <= 3'd0; rm_q <= 3'd0; is_mem_q <= 1'b0; dec_imm_q <= 32'd0;
    end else if (state_q == D_DONE) begin
      // done_o is a one-cycle pulse; it must be gone before the next start.
      done_valid_q <= 1'b0;
    end else if (byte_valid_i) begin
      case (state_q)
        D_PREFIX: begin
          case (byte_i)
            8'h66: p66_q <= 1'b1;
            8'h67: p67_q <= 1'b1;
            8'h26: begin ovr_v_q <= 1'b1; ovr_q <= 3'd0; end
            8'h2E: begin ovr_v_q <= 1'b1; ovr_q <= 3'd1; end
            8'h36: begin ovr_v_q <= 1'b1; ovr_q <= 3'd2; end
            8'h3E: begin ovr_v_q <= 1'b1; ovr_q <= 3'd3; end
            8'h64: begin ovr_v_q <= 1'b1; ovr_q <= 3'd4; end
            8'h65: begin ovr_v_q <= 1'b1; ovr_q <= 3'd5; end
            8'hF2: begin rep_q <= 1'b0; repne_q <= 1'b1; end
            8'hF3: begin rep_q <= 1'b1; repne_q <= 1'b0; end
            8'hF0: lock_q <= 1'b1;
            default: begin
              op1_q <= byte_i;
              if (byte_i == 8'h0F) state_q <= D_OP2;
              else if (need_modrm(byte_i)) state_q <= D_MODRM;
              else state_q <= D_POST;
            end
          endcase
        end
        D_OP2: begin
          op2_q <= byte_i;
          if (need_modrm_0f(byte_i)) state_q <= D_MODRM;
          else state_q <= D_POST;
        end
        D_MODRM: begin
          modrm_q <= byte_i;
          if (byte_i[7:6] == 2'b11) begin
            disp_q <= 32'd0;
            state_q <= D_POST;
          end else if (mod_next_sib) begin
            state_q <= D_SIB;
          end else if (mod_next_disp_n != 3'd0) begin
            disp_raw_q <= 32'd0;
            disp_shift_q <= 3'd0;
            disp_rem_q <= {2'd0, mod_next_disp_n};
            disp_nbytes_q <= mod_next_disp_n;
            disp_q <= 32'd0;
            state_q <= D_DISP;
          end else begin
            disp_q <= 32'd0;
            state_q <= D_POST;
          end
        end
        D_SIB: begin
          sib_q <= byte_i;
          if (sib_next_disp_n != 3'd0) begin
            disp_raw_q <= 32'd0;
            disp_shift_q <= 3'd0;
            disp_rem_q <= {2'd0, sib_next_disp_n};
            disp_nbytes_q <= sib_next_disp_n;
            disp_q <= 32'd0;
            state_q <= D_DISP;
          end else begin
            disp_q <= 32'd0;
            state_q <= D_POST;
          end
        end
        D_DISP: begin
          disp_raw_q <= disp_next_raw;
          if (disp_rem_q == 5'd1) begin
            disp_q <= sext_n(disp_next_raw, disp_nbytes_q, 1'b1);
            state_q <= D_POST;
          end else begin
            disp_shift_q <= disp_shift_q + 3'd1;
            disp_rem_q <= disp_rem_q - 5'd1;
          end
        end
        D_POST: begin
          op_q <= post_op;
          width_q <= post_width;
          alu_q <= post_alu;
          reg_q <= post_reg;
          rm_q <= post_rm;
          is_mem_q <= post_is_mem;
          dec_imm_q <= 32'd0;
          imm2_q <= 32'd0;
          if (((post_op == OP_MOV_REG_RM) || (post_op == OP_MOV_RM_REG)) && moffs_q == 1'b0 &&
              ((op1_q == 8'hA0) || (op1_q == 8'hA1) || (op1_q == 8'hA2) || (op1_q == 8'hA3))) begin
            // First pass: capture the literal offset using address size.
            disp_raw_q <= 32'd0;
            disp_shift_q <= 3'd0;
            disp_rem_q <= a32 ? 5'd4 : 5'd2;
            disp_nbytes_q <= a32 ? 3'd4 : 3'd2;
            disp_q <= 32'd0;
            state_q <= D_MOFFS;
          end else if (post_imm_len != 4'd0) begin
            imm_nbytes_q <= post_imm_len[2:0];
            imm_sign_q <= post_imm_sign;
            imm_raw_q <= 48'd0;
            imm_shift_q <= 3'd0;
            imm_rem_q <= {1'b0, post_imm_len};
            state_q <= D_IMM;
          end else begin
            done_valid_q <= 1'b1;
            state_q <= D_DONE;
          end
        end
        D_MOFFS: begin
          disp_raw_q <= disp_next_raw;
          if (disp_rem_q == 5'd1) begin
            disp_q <= a32 ? disp_next_raw : {16'd0, disp_next_raw[15:0]};
            moffs_q <= 1'b1;
            state_q <= D_POST;
          end else begin
            disp_shift_q <= disp_shift_q + 3'd1;
            disp_rem_q <= disp_rem_q - 5'd1;
          end
        end
        D_IMM: begin
          imm_raw_q <= imm_next_raw;
          if (imm_rem_q == 5'd1) begin
            dec_imm_q <= sext_n(imm_next_raw[31:0], imm_nbytes_q, imm_sign_q);
            imm2_q <= {16'd0, imm_next_raw[47:32]};
            done_valid_q <= 1'b1;
            state_q <= D_DONE;
          end else begin
            imm_shift_q <= imm_shift_q + 3'd1;
            imm_rem_q <= imm_rem_q - 5'd1;
          end
        end
        D_DONE: begin
          // Hold outputs until the core pulses start_i for the next instruction.
        end
        default: state_q <= D_DONE;
      endcase
    end
  end

endmodule : xianli32_decoder
