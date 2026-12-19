// xianli32_muldiv.sv -- purely combinational IA-32 MUL/IMUL/DIV/IDIV unit.
// ASCII only, synthesizable SystemVerilog, no vendor IP.
//
// op_i:    0 = MUL (unsigned one-operand), 1 = IMUL (signed one-operand),
//          2 = DIV (unsigned),               3 = IDIV (signed)
// width_i: 0 = 8-bit, 1 = 16-bit, 2 = 32-bit
// a_i:     accumulator / multiplicand (AL/AX/EAX or full dividend low half)
// b_i:     r/m operand (zero-extended to 32 bits)
// hi_i:    high half of dividend for DIV/IDIV (AH/DX/EDX, zero-extended)
// lo_o:    result low half, right justified and zero-extended above the width
// hi_o:    result high half, right justified and zero-extended above the width
// flags_o: {CF,PF,AF,ZF,SF,OF}; MUL/IMUL set CF=OF=overflow and zero the rest;
//          DIV/IDIV flags are architecturally undefined and driven to 0
// div_error_o: #DE for DIV/IDIV (divisor zero or quotient out of range)
//
// IMPLEMENTATION NOTE: this is a functional baseline. The 64-bit signed
// magnitude conversions and the 64-bit `/` and `%` operators below are
// written as plain combinational expressions so simulation and formal
// semantics stay obvious. Synthesis tools will build large divider arrays;
// area and critical-path timing are a known risk to be replaced later by an
// iterative or pipelined divider at the core integration level.

module xianli32_muldiv (
  input  logic [3:0]  op_i,
  input  logic [1:0]  width_i,
  input  logic [31:0] a_i,
  input  logic [31:0] b_i,
  input  logic [31:0] hi_i,
  output logic [31:0] lo_o,
  output logic [31:0] hi_o,
  output logic [5:0]  flags_o,
  output logic        div_error_o
);

  logic signed [63:0] ma, mb, mp;
  logic [63:0]        prod;
  logic [63:0]        ua, ub, sa, sb;

  logic [63:0]        dvd_bits, dvs_bits;
  logic [63:0]        sdvd, sdvs;
  logic [63:0]        dvd_abs, dvs_abs, safe_dvs_abs;
  logic [63:0]        q_mag, q_bits;
  logic [31:0]        r_mag, r_bits;
  logic [63:0]        chk_trunc;
  logic               q_in_range;
  logic               is_signed_op;
  logic               is_div_op;

  always_comb begin
    // ------------------------------------------------------------------
    // Decode the one-hot-free 4-bit opcode. Encodings 4..15 are outside the
    // IA-32 contract and fall back to unsigned MUL (no error, no side effect).
    // ------------------------------------------------------------------
    case (op_i)
      4'd0: begin is_div_op = 1'b0; is_signed_op = 1'b0; end
      4'd1: begin is_div_op = 1'b0; is_signed_op = 1'b1; end
      4'd2: begin is_div_op = 1'b1; is_signed_op = 1'b0; end
      4'd3: begin is_div_op = 1'b1; is_signed_op = 1'b1; end
      default: begin is_div_op = 1'b0; is_signed_op = 1'b0; end
    endcase

    // ------------------------------------------------------------------
    // MUL / IMUL datapath: 64-bit operands, single 64-bit product.
    // Unsigned operands are zero-extended and therefore always fit as
    // non-negative signed 64-bit values; signed operands are sign-extended.
    // ------------------------------------------------------------------
    case (width_i)
      2'd0: begin
        ua = {56'd0, a_i[7:0]};
        ub = {56'd0, b_i[7:0]};
        sa = {{56{a_i[7]}}, a_i[7:0]};
        sb = {{56{b_i[7]}}, b_i[7:0]};
      end
      2'd1: begin
        ua = {48'd0, a_i[15:0]};
        ub = {48'd0, b_i[15:0]};
        sa = {{48{a_i[15]}}, a_i[15:0]};
        sb = {{48{b_i[15]}}, b_i[15:0]};
      end
      default: begin
        ua = {32'd0, a_i};
        ub = {32'd0, b_i};
        sa = {{32{a_i[31]}}, a_i};
        sb = {{32{b_i[31]}}, b_i};
      end
    endcase

    ma   = is_signed_op ? $signed(sa) : $signed(ua);
    mb   = is_signed_op ? $signed(sb) : $signed(ub);
    mp   = ma * mb;
    prod = mp;

    // ------------------------------------------------------------------
    // DIV / IDIV datapath.
    // First form the raw integer bit patterns from the width-selected
    // halves, then sign-extend them to 64 bits when the opcode is signed.
    // ------------------------------------------------------------------
    case (width_i)
      2'd0: begin
        dvd_bits = {48'd0, hi_i[7:0], a_i[7:0]};
        dvs_bits = {56'd0, b_i[7:0]};
        sdvd     = {{48{dvd_bits[15]}}, dvd_bits[15:0]};
        sdvs     = {{56{dvs_bits[7]}},  dvs_bits[7:0]};
      end
      2'd1: begin
        dvd_bits = {32'd0, hi_i[15:0], a_i[15:0]};
        dvs_bits = {48'd0, b_i[15:0]};
        sdvd     = {{32{dvd_bits[31]}}, dvd_bits[31:0]};
        sdvs     = {{48{dvs_bits[15]}}, dvs_bits[15:0]};
      end
      default: begin
        dvd_bits = {hi_i, a_i};
        dvs_bits = {32'd0, b_i};
        sdvd     = dvd_bits;
        sdvs     = {{32{dvs_bits[31]}}, dvs_bits[31:0]};
      end
    endcase

    // Signed division is done on unsigned magnitudes so that the single
    // overflowing case (INT64_MIN / -1) never reaches a signed divider.
    dvd_abs = (is_signed_op && sdvd[63]) ? (~sdvd + 64'd1) : (is_signed_op ? sdvd : dvd_bits);
    dvs_abs = (is_signed_op && sdvs[63]) ? (~sdvs + 64'd1) : (is_signed_op ? sdvs : dvs_bits);

    // Guard the divisor so `/` and `%` are always evaluated with a nonzero
    // operand; the error flag overrides the result when the divisor is zero.
    safe_dvs_abs = (dvs_abs == 64'd0) ? 64'd1 : dvs_abs;
    q_mag        = dvd_abs / safe_dvs_abs;
    // Remainder magnitude is always below a 32-bit divisor magnitude, so
    // a 32-bit result is exact; the size cast documents the truncation.
    r_mag        = 32'(dvd_abs % safe_dvs_abs);

    if (is_signed_op) begin
      q_bits = (sdvd[63] ^ sdvs[63]) ? (~q_mag + 64'd1) : q_mag;
      // Remainder magnitude is always below the 32-bit divisor magnitude,
      // so its low 32 bits hold the final signed remainder in two's complement.
      r_bits = sdvd[63] ? (32'd0 - r_mag) : r_mag;
    end else begin
      q_bits = q_mag;
      r_bits = r_mag;
    end

    // Range check: the quotient is valid iff sign-extending (signed) or
    // zero-extending (unsigned) its low `width` bits reproduces q_bits.
    case (width_i)
      2'd0: chk_trunc = is_signed_op ? {{56{q_bits[7]}},  q_bits[7:0]}  : {56'd0, q_bits[7:0]};
      2'd1: chk_trunc = is_signed_op ? {{48{q_bits[15]}}, q_bits[15:0]} : {48'd0, q_bits[15:0]};
      default: chk_trunc = is_signed_op ? {{32{q_bits[31]}}, q_bits[31:0]} : {32'd0, q_bits[31:0]};
    endcase
    q_in_range = (chk_trunc == q_bits);

    // ------------------------------------------------------------------
    // Output selection and flags.
    // ------------------------------------------------------------------
    lo_o        = 32'd0;
    hi_o        = 32'd0;
    flags_o     = 6'd0;
    div_error_o = 1'b0;

    if (!is_div_op) begin
      case (width_i)
        2'd0: begin
          lo_o = {24'd0, prod[7:0]};
          hi_o = {24'd0, prod[15:8]};
          // Unsigned overflow: high byte nonzero.
          // Signed overflow: high byte is not a copy of the low sign bit.
          if (is_signed_op) flags_o[5] = (prod[15:8] != {8{prod[7]}});
          else              flags_o[5] = (prod[15:8] != 8'd0);
        end
        2'd1: begin
          lo_o = {16'd0, prod[15:0]};
          hi_o = {16'd0, prod[31:16]};
          if (is_signed_op) flags_o[5] = (prod[31:16] != {16{prod[15]}});
          else              flags_o[5] = (prod[31:16] != 16'd0);
        end
        default: begin
          lo_o = prod[31:0];
          hi_o = prod[63:32];
          if (is_signed_op) flags_o[5] = (prod[63:32] != {32{prod[31]}});
          else              flags_o[5] = (prod[63:32] != 32'd0);
        end
      endcase
      flags_o[0] = flags_o[5]; // CF = OF on overflow
    end else begin
      div_error_o = (dvs_bits == 64'd0) || !q_in_range;
      if (!div_error_o) begin
        case (width_i)
          2'd0: begin
            lo_o = {24'd0, q_bits[7:0]};
            hi_o = {24'd0, r_bits[7:0]};
          end
          2'd1: begin
            lo_o = {16'd0, q_bits[15:0]};
            hi_o = {16'd0, r_bits[15:0]};
          end
          default: begin
            lo_o = q_bits[31:0];
            hi_o = r_bits[31:0];
          end
        endcase
      end
    end
  end

endmodule
