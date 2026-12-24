// Shared 32-step multiplier and restoring divider for the FPGA candidate.
// Pulse start_i when idle. Only consume outputs during the done_o cycle.
// Opcode 0..3 and result semantics follow xianli32_muldiv. No vendor IP.
`ifndef XIANLI32_MULDIV_ITER_SV
`define XIANLI32_MULDIV_ITER_SV
module xianli32_muldiv_iter (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        start_i,
  input  logic [1:0]  op_i,
  input  logic [1:0]  width_i,
  input  logic [31:0] a_i,
  input  logic [31:0] b_i,
  input  logic [31:0] hi_i,
  output logic        busy_o,
  output logic        done_o,
  output logic [31:0] lo_o,
  output logic [31:0] hi_o,
  output logic        overflow_o,
  output logic        div_error_o
);
  typedef enum logic [2:0] {S_IDLE, S_PREP, S_STEP, S_SIGN, S_DONE} state_e;
  state_e state_q;
  logic [1:0] width_q;
  logic div_q, signed_q, neg_q, rem_neg_q, error_q;
  logic [4:0] count_q;
  logic [63:0] work_q;
  logic [31:0] rhs_q;
  logic [63:0] lhs_c;
  logic [31:0] rhs_c;
  logic [32:0] sum_c;
  logic [31:0] limit_c, mask_c, sign_c;
  logic [31:0] mul_hi_c;
  logic neg_lhs_c, neg_rhs_c;

  assign busy_o = (state_q != S_IDLE);
  assign done_o = (state_q == S_DONE);

  // Construct signed operands before taking magnitudes, including INT64_MIN.
  always_comb begin
    case (width_i)
      2'd0: begin
        lhs_c = op_i[1] ? {{48{op_i[0] && hi_i[7]}}, hi_i[7:0], a_i[7:0]} :
                          {{56{op_i[0] && a_i[7]}}, a_i[7:0]};
        rhs_c = {{24{op_i[0] && b_i[7]}}, b_i[7:0]};
      end
      2'd1: begin
        lhs_c = op_i[1] ? {{32{op_i[0] && hi_i[15]}}, hi_i[15:0], a_i[15:0]} :
                          {{48{op_i[0] && a_i[15]}}, a_i[15:0]};
        rhs_c = {{16{op_i[0] && b_i[15]}}, b_i[15:0]};
      end
      default: begin
        lhs_c = op_i[1] ? {hi_i, a_i} : {{32{op_i[0] && a_i[31]}}, a_i};
        rhs_c = b_i;
      end
    endcase
    neg_lhs_c = op_i[0] && lhs_c[63];
    neg_rhs_c = op_i[0] && rhs_c[31];
  end

  always_comb begin
    case (width_q)
      2'd0: begin
        mask_c = 32'h0000_00FF;
        sign_c = 32'h0000_0080;
        mul_hi_c = {24'd0, work_q[15:8]};
      end
      2'd1: begin
        mask_c = 32'h0000_FFFF;
        sign_c = 32'h0000_8000;
        mul_hi_c = {16'd0, work_q[31:16]};
      end
      default: begin
        mask_c = 32'hFFFF_FFFF;
        sign_c = 32'h8000_0000;
        mul_hi_c = work_q[63:32];
      end
    endcase
    limit_c = signed_q ? (neg_q ? sign_c : (sign_c - 32'd1)) : mask_c;
    // Division subtracts the divisor from a 33-bit trial remainder. The
    // previous remainder is less than the divisor, so bit 32 denotes borrow.
    if (div_q) sum_c = work_q[63:31] - {1'b0, rhs_q};
    else sum_c = {1'b0, work_q[63:32]} + {1'b0, work_q[0] ? rhs_q : 32'd0};
    div_error_o = div_q && error_q;
    lo_o = div_error_o ? 32'd0 : (work_q[31:0] & mask_c);
    hi_o = div_error_o ? 32'd0 : (div_q ? (work_q[63:32] & mask_c) : mul_hi_c);
    overflow_o = !div_q && (mul_hi_c != ((signed_q && |(lo_o & sign_c)) ? mask_c : 32'd0));
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= S_IDLE;
      width_q <= 2'd0;
      div_q <= 1'b0;
      signed_q <= 1'b0;
      neg_q <= 1'b0;
      rem_neg_q <= 1'b0;
      error_q <= 1'b0;
      count_q <= 5'd0;
      work_q <= 64'd0;
      rhs_q <= 32'd0;
    end else begin
      case (state_q)
        S_IDLE: begin
          if (start_i) begin
            width_q <= width_i;
            div_q <= op_i[1];
            signed_q <= op_i[0];
            neg_q <= neg_lhs_c ^ neg_rhs_c;
            rem_neg_q <= neg_lhs_c;
            work_q <= neg_lhs_c ? (64'd0 - lhs_c) : lhs_c;
            rhs_q <= neg_rhs_c ? (32'd0 - rhs_c) : rhs_c;
            count_q <= 5'd0;
            error_q <= 1'b0;
            state_q <= S_PREP;
          end
        end
        S_PREP: begin
          // A high half >= divisor implies at least 2^32, or a zero divisor.
          if (div_q && (work_q[63:32] >= rhs_q)) begin
            error_q <= 1'b1;
            state_q <= S_DONE;
          end else begin
            state_q <= S_STEP;
          end
        end
        S_STEP: begin
          if (div_q) begin
            work_q <= {sum_c[32] ? work_q[62:31] : sum_c[31:0], work_q[30:0], !sum_c[32]};
          end else begin
            work_q <= {sum_c, work_q[31:1]};
          end
          count_q <= count_q + 5'd1;
          if (count_q == 5'd31) state_q <= S_SIGN;
        end
        S_SIGN: begin
          if (div_q) begin
            error_q <= (work_q[31:0] > limit_c);
            if (rem_neg_q) work_q[63:32] <= 32'd0 - work_q[63:32];
            if (neg_q) work_q[31:0] <= 32'd0 - work_q[31:0];
          end else if (neg_q) begin
            work_q <= 64'd0 - work_q;
          end
          state_q <= S_DONE;
        end
        default: state_q <= S_IDLE;
      endcase
    end
  end
endmodule : xianli32_muldiv_iter
`endif
