// xianli32_alu.sv -- combinational 32-bit integer ALU, M0 first-batch leaf.
// Supports 8/16/32-bit operand widths. For widths below 32 the result is
// masked to the operand width (upper bits zero); the register writeback path
// merges it into the architectural 32-bit register.
//
// carry_in_i is the carry-in for ADC, the borrow-in for SBB, and the previous
// CF for INC_A/DEC_A (their output CF is the preserved incoming CF).
// CMP is SUB (flags only, result ignored by decode); TEST is AND.
// Flags that are architecturally undefined for logic ops are driven to 0.
// Arithmetic right shift, rotates, MUL/DIV and bit operations are NOT here;
// they live in xianli32_shifter / xianli32_muldiv in later milestones.
// ASCII only.

module xianli32_alu
  import xianli32_pkg::*;
(
  input  xianli32_alu_op_e     op_i,
  input  xianli32_width_e      width_i,
  input  logic [31:0]      a_i,
  input  logic [31:0]      b_i,
  input  logic             carry_in_i,
  output logic [31:0]      result_o,
  output xianli32_alu_flags_t  flags_o
);

  logic [31:0] mask;
  logic [31:0] min_val;   // most-negative signed value for the width
  logic [31:0] max_val;   // most-positive signed value for the width
  logic [31:0] a_m;
  logic [31:0] b_m;
  logic [31:0] res;
  logic [31:0] msb_mask;
  logic        a_sign;
  logic        b_sign;
  logic        r_sign;
  logic [32:0] add_wide;
  logic [32:0] sub_wide;
  logic [4:0]  add_nib;
  logic [4:0]  sub_nib;
  logic        add_af;    // carry out of low nibble for ADD
  logic        sub_af;    // borrow out of low nibble for SUB
  logic [31:0] sh_b;      // effective B operand for the selected operation
  logic        cin_add;
  logic        cin_sub;

  logic        f_cf;
  logic        f_pf;
  logic        f_af;
  logic        f_zf;
  logic        f_sf;
  logic        f_of;

  always_comb begin
    case (width_i)
      WIDTH_8: begin
        mask     = 32'h0000_00FF;
        min_val  = 32'h0000_0080;
        max_val  = 32'h0000_007F;
        msb_mask = 32'h0000_0080;
      end
      WIDTH_16: begin
        mask     = 32'h0000_FFFF;
        min_val  = 32'h0000_8000;
        max_val  = 32'h0000_7FFF;
        msb_mask = 32'h0000_8000;
      end
      default: begin
        mask     = 32'hFFFF_FFFF;
        min_val  = 32'h8000_0000;
        max_val  = 32'h7FFF_FFFF;
        msb_mask = 32'h8000_0000;
      end
    endcase
  end

  assign a_m = a_i & mask;
  assign b_m = b_i & mask;
  assign a_sign = |(a_m & msb_mask);
  assign b_sign = |(b_m & msb_mask);
  assign r_sign = |(res & msb_mask);

  // Operand selection and shared add/subtract datapaths.
  always_comb begin
    sh_b    = b_m;
    cin_add = 1'b0;
    cin_sub = 1'b0;
    case (op_i)
      ALU_ADC: begin
        cin_add = carry_in_i;
      end
      ALU_SBB: begin
        cin_sub = carry_in_i;
      end
      ALU_INC_A: begin
        sh_b    = 32'd1;
        cin_add = 1'b0;
      end
      ALU_DEC_A: begin
        sh_b    = 32'd1;
        cin_sub = 1'b0;
      end
      default: begin
      end
    endcase
  end

  assign add_wide = {1'b0, a_m} + {1'b0, sh_b} + {32'd0, cin_add};
  assign sub_wide = {1'b0, a_m} - {1'b0, sh_b} - {32'd0, cin_sub};
  assign add_nib  = {1'b0, a_m[3:0]} + {1'b0, sh_b[3:0]} + {4'd0, cin_add};
  assign sub_nib  = {1'b0, a_m[3:0]} - {1'b0, sh_b[3:0]} - {4'd0, cin_sub};
  // 5-bit sums are 0..31 for ADD and 16..31 for a nibble borrow on SUB.
  assign add_af   = (add_nib >= 5'd16);
  assign sub_af   = (sub_nib >= 5'd16);

  always_comb begin
    res    = 32'd0;
    f_cf   = 1'b0;
    f_af   = 1'b0;
    f_of   = 1'b0;

    case (op_i)
      ALU_ADD, ALU_ADC: begin
        res  = add_wide[31:0] & mask;
        f_cf = (width_i == WIDTH_8)  ? add_wide[8]  :
               (width_i == WIDTH_16) ? add_wide[16] : add_wide[32];
        f_af = add_af;
        f_of = (a_sign == b_sign) && (r_sign != a_sign);
      end
      ALU_SUB, ALU_SBB: begin
        res  = sub_wide[31:0] & mask;
        f_cf = sub_wide[32];
        f_af = sub_af;
        f_of = (a_sign != b_sign) && (r_sign != a_sign);
      end
      ALU_AND: begin
        res = (a_m & b_m) & mask;
      end
      ALU_OR: begin
        res = (a_m | b_m) & mask;
      end
      ALU_XOR: begin
        res = (a_m ^ b_m) & mask;
      end
      ALU_PASS_A: begin
        res = a_m;
      end
      ALU_PASS_B: begin
        res = b_m;
      end
      ALU_NOT_A: begin
        res = (~a_m) & mask;
      end
      ALU_NEG_A: begin
        // NEG is 0 - a_m (not a_m - 0): CF=1 and AF=1 iff the operand is
        // nonzero in the corresponding nibble, OF=1 iff result is min_val.
        res  = (32'd0 - a_m) & mask;
        f_cf = (a_m != 32'd0);
        f_af = (a_m[3:0] != 4'd0);
        f_of = (res == min_val);
      end
      ALU_INC_A: begin
        res  = add_wide[31:0] & mask;
        f_cf = carry_in_i;            // INC preserves CF
        f_af = add_af;
        f_of = (res == min_val);
      end
      ALU_DEC_A: begin
        res  = sub_wide[31:0] & mask;
        f_cf = carry_in_i;            // DEC preserves CF
        f_af = sub_af;
        f_of = (res == max_val);
      end
      default: begin
        res = 32'd0;
      end
    endcase
  end

  // Flags: PF/ZF/SF come from the masked result. CF/AF/OF were computed in
  // the operation case above. Logic ops leave CF=OF=AF=0.
  always_comb begin
    f_sf = r_sign;
    f_zf = (res == 32'd0);
    f_pf = ~(^res[7:0]);
    flags_o.cf = f_cf;
    flags_o.pf = f_pf;
    flags_o.af = f_af;
    flags_o.zf = f_zf;
    flags_o.sf = f_sf;
    flags_o.of = f_of;
  end

  assign result_o = res;

endmodule : xianli32_alu
