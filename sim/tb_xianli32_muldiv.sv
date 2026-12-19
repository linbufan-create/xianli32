// tb_xianli32_muldiv.sv -- self-checking testbench for xianli32_muldiv.
// ASCII only. Compares the combinational DUT against an independent reference
// model written with 64-bit SystemVerilog arithmetic. Covers directed edge
// cases for every op/width plus exhaustive 8-bit MUL/IMUL and deterministic
// pseudo-random vectors (fixed xorshift64 seed, reproducible).

module tb_xianli32_muldiv;

  logic [3:0]  op;
  logic [1:0]  width;
  logic [31:0] a, b, hi;
  logic [31:0] lo, hi_out;
  logic [5:0]  flags;
  logic        div_error;

  integer unsigned vec_count;
  integer unsigned err_count;
  integer unsigned cnt_mul, cnt_imul, cnt_div, cnt_idiv;
  integer unsigned err_printed;
  logic [63:0]   rng_state;

  // Directed operand tables.
  logic [31:0] m_edges [0:2][0:47];
  integer      m_n     [0:2];
  logic [63:0] dvd_raw [0:2][0:63];
  integer      dvd_n   [0:2];
  logic [31:0] dvs_raw [0:2][0:63];
  integer      dvs_n   [0:2];

  // ------------------------------------------------------------------
  // DUT
  // ------------------------------------------------------------------
  xianli32_muldiv dut (
    .op_i        (op),
    .width_i     (width),
    .a_i         (a),
    .b_i         (b),
    .hi_i        (hi),
    .lo_o        (lo),
    .hi_o        (hi_out),
    .flags_o     (flags),
    .div_error_o (div_error)
  );

  // ------------------------------------------------------------------
  // Deterministic xorshift64 PRNG.
  // ------------------------------------------------------------------
  function automatic logic [63:0] rng_next();
    logic [63:0] x;
    begin
      x = rng_state;
      x = x ^ (x << 13);
      x = x ^ (x >> 7);
      x = x ^ (x << 17);
      rng_state = x;
      rng_next = x;
    end
  endfunction

  // ------------------------------------------------------------------
  // Independent reference model: 64-bit arithmetic only.
  // ------------------------------------------------------------------
  task automatic ref_model(
    input  logic [1:0]  r_op,
    input  logic [1:0]  r_width,
    input  logic [31:0] r_a,
    input  logic [31:0] r_b,
    input  logic [31:0] r_hi,
    output logic [31:0] e_lo,
    output logic [31:0] e_hi,
    output logic [5:0]  e_flags,
    output logic        e_err
  );
    logic [63:0]        mask, ua, ub, p, low, low_ext;
    logic [63:0]        dvd_bits, dvs_bits;
    logic [31:0]        qbits, rbits;
    logic signed [63:0] sa, sb, sp;
    logic signed [63:0] d_s, v_s, q_s, min_s, max_s;
    logic [63:0]        d_u, v_u, q_u;
    logic               ovf;
    integer             sh;
    integer             w;
    begin
      e_lo    = 32'd0;
      e_hi    = 32'd0;
      e_flags = 6'd0;
      e_err   = 1'b0;
      case (r_width)
        2'd0: begin
          mask  = 64'h0000_0000_0000_00FF;
          sh    = 8;
          w     = 8;
        end
        2'd1: begin
          mask  = 64'h0000_0000_0000_FFFF;
          sh    = 16;
          w     = 16;
        end
        default: begin
          mask  = 64'h0000_0000_FFFF_FFFF;
          sh    = 32;
          w     = 32;
        end
      endcase

      if (!r_op[1]) begin
        // ---------------- MUL / IMUL ----------------
        ua = ({32'd0, r_a} & mask);
        ub = ({32'd0, r_b} & mask);
        if (!r_op[0]) begin
          // unsigned product, fits exactly in 64 bits
          p = ua * ub;
        end else begin
          case (r_width)
            2'd0: begin
              sa = $signed({{56{ua[7]}}, ua[7:0]});
              sb = $signed({{56{ub[7]}}, ub[7:0]});
            end
            2'd1: begin
              sa = $signed({{48{ua[15]}}, ua[15:0]});
              sb = $signed({{48{ub[15]}}, ub[15:0]});
            end
            default: begin
              sa = $signed({{32{ua[31]}}, ua[31:0]});
              sb = $signed({{32{ub[31]}}, ub[31:0]});
            end
          endcase
          sp = sa * sb;
          p  = sp;
        end
        low = p & mask;
        e_lo = low[31:0];
        e_hi = 32'((p >> sh) & mask);
        if (!r_op[0]) begin
          ovf = (e_hi != 32'd0);
        end else begin
          // signed overflow: low half is not the sign-extension of the full product
          low_ext = low;
          if (low[w-1]) low_ext = low | (~mask);
          ovf = (low_ext != p);
        end
        e_flags = ovf ? 6'b100001 : 6'b000000;
      end else begin
        // ---------------- DIV / IDIV ----------------
        case (r_width)
          2'd0: dvd_bits = {48'd0, r_hi[7:0], r_a[7:0]};
          2'd1: dvd_bits = {32'd0, r_hi[15:0], r_a[15:0]};
          default: dvd_bits = {r_hi, r_a};
        endcase
        dvs_bits = ({32'd0, r_b} & mask);

        if (!r_op[0]) begin
          // unsigned
          d_u = dvd_bits;
          v_u = dvs_bits;
          if (v_u == 64'd0) begin
            e_err = 1'b1;
          end else begin
            q_u = d_u / v_u;
            if (q_u > mask) begin
              e_err = 1'b1;
            end else begin
              qbits = q_u[31:0];
              rbits = 32'(d_u % v_u);
              e_lo  = qbits & mask[31:0];
              e_hi  = rbits;
            end
          end
        end else begin
          // signed
          case (r_width)
            2'd0: begin
              d_s = $signed({{48{dvd_bits[15]}}, dvd_bits[15:0]});
              v_s = $signed({{56{dvs_bits[7]}},  dvs_bits[7:0]});
              min_s = -64'sd128;
              max_s =  64'sd127;
            end
            2'd1: begin
              d_s = $signed({{32{dvd_bits[31]}}, dvd_bits[31:0]});
              v_s = $signed({{48{dvs_bits[15]}}, dvs_bits[15:0]});
              min_s = -64'sd32768;
              max_s =  64'sd32767;
            end
            default: begin
              d_s = $signed(dvd_bits);
              v_s = $signed({{32{dvs_bits[31]}}, dvs_bits[31:0]});
              min_s = -64'sd2147483648;
              max_s =  64'sd2147483647;
            end
          endcase
          if (v_s == 64'sd0) begin
            e_err = 1'b1;
          end else if ((d_s == 64'sh8000_0000_0000_0000) && (v_s == -64'sd1)) begin
            // the only 64-bit signed division that traps in hardware
            e_err = 1'b1;
          end else begin
            q_s = d_s / v_s;
            if ((q_s < min_s) || (q_s > max_s)) begin
              e_err = 1'b1;
            end else begin
              qbits = q_s[31:0];
              rbits = 32'(d_s % v_s);
              e_lo  = qbits & mask[31:0];
              e_hi  = rbits & mask[31:0];
            end
          end
        end
      end
    end
  endtask

  // ------------------------------------------------------------------
  // Drive one vector, check all outputs.
  // ------------------------------------------------------------------
  task automatic check_one(
    input logic [3:0]  v_op,
    input logic [1:0]  v_width,
    input logic [31:0] v_a,
    input logic [31:0] v_b,
    input logic [31:0] v_hi
  );
    logic [31:0] e_lo, e_hi;
    logic [5:0]  e_flags;
    logic        e_err;
    logic        bad;
    begin
      ref_model(v_op[1:0], v_width, v_a, v_b, v_hi, e_lo, e_hi, e_flags, e_err);
      op    = v_op;
      width = v_width;
      a     = v_a;
      b     = v_b;
      hi    = v_hi;
      #1;
      vec_count = vec_count + 1;
      bad = (lo !== e_lo) || (hi_out !== e_hi) || (flags !== e_flags) || (div_error !== e_err);
      if (bad) begin
        err_count = err_count + 1;
        if (err_printed < 24) begin
          err_printed = err_printed + 1;
          $display("MISMATCH op=%0d width=%0d a=%08x b=%08x hi=%08x | got lo=%08x hi=%08x fl=%02x err=%0d | exp lo=%08x hi=%08x fl=%02x err=%0d",
                   v_op, v_width, v_a, v_b, v_hi, lo, hi_out, {2'b00, flags}, div_error,
                   e_lo, e_hi, {2'b00, e_flags}, e_err);
        end
      end
      case (v_op[1:0])
        2'd0: cnt_mul  = cnt_mul  + 1;
        2'd1: cnt_imul = cnt_imul + 1;
        2'd2: cnt_div  = cnt_div  + 1;
        default: cnt_idiv = cnt_idiv + 1;
      endcase
    end
  endtask

  // Directed DIV vector from a raw 2*width-bit dividend pattern.
  task automatic check_div_raw(
    input logic [3:0]  v_op,
    input logic [1:0]  v_width,
    input logic [63:0] raw_dvd,
    input logic [31:0] raw_dvs
  );
    logic [31:0] av, hv;
    begin
      case (v_width)
        2'd0: begin
          av = {24'd0, raw_dvd[7:0]};
          hv = {24'd0, raw_dvd[15:8]};
        end
        2'd1: begin
          av = {16'd0, raw_dvd[15:0]};
          hv = {16'd0, raw_dvd[31:16]};
        end
        default: begin
          av = raw_dvd[31:0];
          hv = raw_dvd[63:32];
        end
      endcase
      check_one(v_op, v_width, av, raw_dvs, hv);
    end
  endtask

  // ------------------------------------------------------------------
  // Random MUL / IMUL vectors.
  // ------------------------------------------------------------------
  task automatic run_random_mul(
    input logic [3:0] r_op,
    input logic [1:0] r_width,
    input integer     count
  );
    integer      k;
    logic [63:0] r1, r2, r3;
    logic [31:0] va, vb, vh;
    begin
      for (k = 0; k < count; k = k + 1) begin
        r1 = rng_next();
        r2 = rng_next();
        r3 = rng_next();
        va = r1[31:0] ^ r1[63:32];
        vb = r2[31:0] ^ r2[63:32];
        // Mix full-range values with narrower masks so small magnitudes
        // and sign boundaries show up more often than pure 32-bit draws.
        case (r3[1:0])
          2'd0: va = va & 32'h0000_00FF;
          2'd1: va = va & 32'h0000_FFFF;
          2'd2: va = va & 32'h00FF_FFFF;
          default: ;
        endcase
        case (r3[3:2])
          2'd0: vb = vb & 32'h0000_00FF;
          2'd1: vb = vb & 32'h0000_FFFF;
          2'd2: vb = vb & 32'h00FF_FFFF;
          default: ;
        endcase
        // Occasionally flip all bits / sign bit for boundary flavor.
        if (r3[4]) va = ~va;
        if (r3[5]) vb = ~vb;
        vh = r3[63:32] ^ r3[31:0];
        check_one(r_op, r_width, va, vb, vh);
      end
    end
  endtask

  // ------------------------------------------------------------------
  // Random DIV / IDIV vectors: full random and constructed valid cases.
  // ------------------------------------------------------------------
  task automatic run_random_div(
    input logic [3:0] r_op,
    input logic [1:0] r_width,
    input integer     count
  );
    integer      k;
    integer      w;
    logic [63:0] r1, r2, r3, r4;
    logic [31:0] ra, rb, rhi;
    logic [63:0] maskw, mask2w, maxpos, halfmax;
    logic [63:0] vmag, qmag, rmag, dmag, draw;
    logic        sv, sq, sd;
    logic [31:0] av, hv, bv, vraw, gh;
    begin
      if (r_width == 2'd0) w = 8;
      else if (r_width == 2'd1) w = 16;
      else w = 32;
      if (w == 32) begin
        maskw  = 64'h0000_0000_FFFF_FFFF;
        mask2w = 64'hFFFF_FFFF_FFFF_FFFF;
      end else begin
        maskw  = (64'd1 << w) - 64'd1;
        mask2w = (64'd1 << (2 * w)) - 64'd1;
      end
      maxpos  = 64'd1 << (w - 1);      // 2^(w-1)
      halfmax = maxpos - 64'd1;        // largest positive signed magnitude

      for (k = 0; k < count; k = k + 1) begin
        r1 = rng_next();
        r2 = rng_next();
        r3 = rng_next();
        r4 = rng_next();
        ra  = r1[31:0];
        rb  = r2[31:0];
        rhi = r3[31:0];
        // Upper unused bits of a_i / hi_i / b_i are filled with garbage
        // from gh in the constructed modes to prove the DUT ignores them.
        gh  = r4[63:32] ^ r4[31:0];
        if (r4[1:0] == 2'd0) begin
          // Fully random operands; sometimes shrink divisor / high half.
          if (r4[3:2] == 2'd0) rb = rb & 32'h0000_0007;
          if (r4[5:4] == 2'd0) rhi = rhi & 32'h0000_0007;
          check_one(r_op, r_width, ra, rb, rhi);
        end else if (!r_op[0]) begin
          // Unsigned constructed valid case: dividend = q * v + r.
          vmag = r2 & maskw;
          if (vmag == 64'd0) vmag = 64'd1;
          if (r4[2]) begin
            qmag = r3 & maskw;
          end else begin
            qmag = r3 & 64'h0000_0000_0000_00FF;
            if (qmag > maskw) qmag = maskw;
          end
          rmag = r1 % vmag;
          draw = qmag * vmag + rmag;
          av = draw[31:0] | (gh & ~maskw[31:0]);
          hv = 32'((draw >> w) & maskw) | (gh & ~maskw[31:0]);
          bv = vmag[31:0] | ((gh << 8) & ~maskw[31:0]);
          check_one(r_op, r_width, av, bv, hv);
        end else begin
          // Signed constructed valid case.
          sv = r4[2];
          sq = r4[3];
          if (r4[4]) begin
            vmag = maxpos;                      // divisor magnitude 2^(w-1)
          end else begin
            vmag = r2 & halfmax;
            if (vmag == 64'd0) vmag = 64'd1;
          end
          if (r4[5]) begin
            qmag = r3 & halfmax;
          end else begin
            qmag = r3 & 64'h0000_0000_0000_007F;
            if (qmag > halfmax) qmag = halfmax;
          end
          rmag = r1 % vmag;                    // 0 <= rmag < vmag
          dmag = qmag * vmag + rmag;           // <= 2^(2w-2)-1, fits signed 2w
          sd   = sq ^ sv;                      // dividend sign
          draw = sd ? ((~dmag + 64'd1) & mask2w) : dmag;
          vraw = sv ? (32'd0 - vmag[31:0]) : vmag[31:0];
          av = draw[31:0] | (gh & ~maskw[31:0]);
          hv = 32'((draw >> w) & maskw) | (gh & ~maskw[31:0]);
          bv = vraw | ((gh << 8) & ~maskw[31:0]);
          check_one(r_op, r_width, av, bv, hv);
        end
      end
    end
  endtask

  // ------------------------------------------------------------------
  // Main test sequence.
  // ------------------------------------------------------------------
  integer i, j, wi;
  initial begin
    vec_count   = 0;
    err_count   = 0;
    err_printed = 0;
    cnt_mul     = 0;
    cnt_imul    = 0;
    cnt_div     = 0;
    cnt_idiv    = 0;
    rng_state   = 64'h9E37_79B9_7F4A_7C15;
    op = 4'd0; width = 2'd0; a = 32'd0; b = 32'd0; hi = 32'd0;

    // ---- operand edge tables ----
    for (wi = 0; wi < 3; wi = wi + 1) begin
      m_n[wi]   = 0;
      dvd_n[wi] = 0;
      dvs_n[wi] = 0;
    end

    m_edges[1][0] = 32'h0000_0000; m_edges[1][1] = 32'h0000_0001; m_edges[1][2] = 32'h0000_0002;
    m_edges[1][3] = 32'h0000_0003; m_edges[1][4] = 32'h0000_0004; m_edges[1][5] = 32'h0000_007F;
    m_edges[1][6] = 32'h0000_0080; m_edges[1][7] = 32'h0000_00FF; m_edges[1][8] = 32'h0000_0100;
    m_edges[1][9] = 32'h0000_7FFE; m_edges[1][10]= 32'h0000_7FFF; m_edges[1][11]= 32'h0000_8000;
    m_edges[1][12]= 32'h0000_8001; m_edges[1][13]= 32'h0000_FFFE; m_edges[1][14]= 32'h0000_FFFF;
    m_edges[1][15]= 32'h0000_4000; m_edges[1][16]= 32'h0000_C000; m_edges[1][17]= 32'h0000_1234;
    m_edges[1][18]= 32'h0000_ABCD; m_edges[1][19]= 32'h0000_FF00; m_edges[1][20]= 32'h0000_00FF;
    m_edges[1][21]= 32'h0000_7FFF; m_edges[1][22]= 32'h0000_8000; m_edges[1][23]= 32'h0000_FFFF;
    m_n[1] = 24;

    m_edges[2][0] = 32'h0000_0000; m_edges[2][1] = 32'h0000_0001; m_edges[2][2] = 32'h0000_0002;
    m_edges[2][3] = 32'h0000_0003; m_edges[2][4] = 32'h0000_007F; m_edges[2][5] = 32'h0000_0080;
    m_edges[2][6] = 32'h0000_00FF; m_edges[2][7] = 32'h0000_0100; m_edges[2][8] = 32'h0000_7FFF;
    m_edges[2][9] = 32'h0000_8000; m_edges[2][10]= 32'h0000_FFFF; m_edges[2][11]= 32'h0001_0000;
    m_edges[2][12]= 32'h7FFF_FFFF; m_edges[2][13]= 32'h8000_0000; m_edges[2][14]= 32'h8000_0001;
    m_edges[2][15]= 32'hFFFF_FFFE; m_edges[2][16]= 32'hFFFF_FFFF; m_edges[2][17]= 32'h4000_0000;
    m_edges[2][18]= 32'hC000_0000; m_edges[2][19]= 32'h0000_FFFF; m_edges[2][20]= 32'hFFFF_0000;
    m_edges[2][21]= 32'h0001_0000; m_edges[2][22]= 32'h1234_5678; m_edges[2][23]= 32'hDEAD_BEEF;
    m_edges[2][24]= 32'h7FFF_FFFE; m_edges[2][25]= 32'hFFFF_8000; m_edges[2][26]= 32'h0000_8000;
    m_edges[2][27]= 32'h8000_FFFF;
    m_n[2] = 28;

    // 8-bit dividend patterns (16-bit AX)
    dvd_raw[0][0]  = 64'h0000; dvd_raw[0][1]  = 64'h0001; dvd_raw[0][2]  = 64'h0002;
    dvd_raw[0][3]  = 64'h0003; dvd_raw[0][4]  = 64'h007F; dvd_raw[0][5]  = 64'h0080;
    dvd_raw[0][6]  = 64'h0081; dvd_raw[0][7]  = 64'h00FF; dvd_raw[0][8]  = 64'h0100;
    dvd_raw[0][9]  = 64'h0101; dvd_raw[0][10] = 64'h7FFE; dvd_raw[0][11] = 64'h7FFF;
    dvd_raw[0][12] = 64'h8000; dvd_raw[0][13] = 64'h8001; dvd_raw[0][14] = 64'hFF00;
    dvd_raw[0][15] = 64'h00FF; dvd_raw[0][16] = 64'hFF80; dvd_raw[0][17] = 64'hFF7F;
    dvd_raw[0][18] = 64'hFEFF; dvd_raw[0][19] = 64'hFF81; dvd_raw[0][20] = 64'hFFFF;
    dvd_raw[0][21] = 64'hFFFE; dvd_raw[0][22] = 64'hFF01; dvd_raw[0][23] = 64'h8040;
    dvd_raw[0][24] = 64'h7F80; dvd_raw[0][25] = 64'h0007; dvd_raw[0][26] = 64'hFFF8;
    dvd_raw[0][27] = 64'h0080; dvd_raw[0][28] = 64'hFFC0; dvd_raw[0][29] = 64'h4000;
    dvd_raw[0][30] = 64'hC000; dvd_raw[0][31] = 64'h7F00;
    dvd_n[0] = 32;

    dvs_raw[0][0]  = 32'h00; dvs_raw[0][1]  = 32'h01; dvs_raw[0][2]  = 32'h02;
    dvs_raw[0][3]  = 32'h03; dvs_raw[0][4]  = 32'h04; dvs_raw[0][5]  = 32'h07;
    dvs_raw[0][6]  = 32'h7F; dvs_raw[0][7]  = 32'h80; dvs_raw[0][8]  = 32'h81;
    dvs_raw[0][9]  = 32'hFE; dvs_raw[0][10] = 32'hFF; dvs_raw[0][11] = 32'h40;
    dvs_raw[0][12] = 32'hC0;
    dvs_n[0] = 13;

    // 16-bit dividend patterns (32-bit DX:AX)
    dvd_raw[1][0]  = 64'h0000_0000; dvd_raw[1][1]  = 64'h0000_0001; dvd_raw[1][2]  = 64'h0000_0002;
    dvd_raw[1][3]  = 64'h0000_0003; dvd_raw[1][4]  = 64'h0000_007F; dvd_raw[1][5]  = 64'h0000_0080;
    dvd_raw[1][6]  = 64'h0000_00FF; dvd_raw[1][7]  = 64'h0000_0100; dvd_raw[1][8]  = 64'h0000_7FFF;
    dvd_raw[1][9]  = 64'h0000_8000; dvd_raw[1][10] = 64'h0000_8001; dvd_raw[1][11] = 64'h0000_FFFF;
    dvd_raw[1][12] = 64'h0001_0000; dvd_raw[1][13] = 64'h7FFF_FFFE; dvd_raw[1][14] = 64'h7FFF_FFFF;
    dvd_raw[1][15] = 64'h8000_0000; dvd_raw[1][16] = 64'h8000_0001; dvd_raw[1][17] = 64'hFFFF_FFFE;
    dvd_raw[1][18] = 64'hFFFF_FFFF; dvd_raw[1][19] = 64'hFFFE_0000; dvd_raw[1][20] = 64'hFFFF_8000;
    dvd_raw[1][21] = 64'h8000_FFFF; dvd_raw[1][22] = 64'h7FFF_8000; dvd_raw[1][23] = 64'h0001_0000;
    dvd_raw[1][24] = 64'h0000_FFFF; dvd_raw[1][25] = 64'hFFFF_0000; dvd_raw[1][26] = 64'h4000_0000;
    dvd_raw[1][27] = 64'hC000_0000; dvd_raw[1][28] = 64'h1234_5678; dvd_raw[1][29] = 64'hDEAD_BEEF;
    dvd_raw[1][30] = 64'hFFFF_FF80; dvd_raw[1][31] = 64'h0000_0080; dvd_raw[1][32] = 64'h0001_0001;
    dvd_raw[1][33] = 64'h8000_0002; dvd_raw[1][34] = 64'h0000_7FFE; dvd_raw[1][35] = 64'hFFFF_8001;
    dvd_n[1] = 36;

    dvs_raw[1][0]  = 32'h0000; dvs_raw[1][1]  = 32'h0001; dvs_raw[1][2]  = 32'h0002;
    dvs_raw[1][3]  = 32'h0003; dvs_raw[1][4]  = 32'h0004; dvs_raw[1][5]  = 32'h0007;
    dvs_raw[1][6]  = 32'h007F; dvs_raw[1][7]  = 32'h0080; dvs_raw[1][8]  = 32'h00FF;
    dvs_raw[1][9]  = 32'h0100; dvs_raw[1][10] = 32'h7FFF; dvs_raw[1][11] = 32'h8000;
    dvs_raw[1][12] = 32'h8001; dvs_raw[1][13] = 32'hFFFE; dvs_raw[1][14] = 32'hFFFF;
    dvs_raw[1][15] = 32'h4000; dvs_raw[1][16] = 32'hC000; dvs_raw[1][17] = 32'hFF00;
    dvs_raw[1][18] = 32'h1234; dvs_raw[1][19] = 32'h7F80; dvs_raw[1][20] = 32'h8080;
    dvs_n[1] = 21;

    // 32-bit dividend patterns (64-bit EDX:EAX)
    dvd_raw[2][0]  = 64'h0000_0000_0000_0000; dvd_raw[2][1]  = 64'h0000_0000_0000_0001;
    dvd_raw[2][2]  = 64'h0000_0000_0000_0002; dvd_raw[2][3]  = 64'h0000_0000_0000_0003;
    dvd_raw[2][4]  = 64'h0000_0000_0000_007F; dvd_raw[2][5]  = 64'h0000_0000_0000_0080;
    dvd_raw[2][6]  = 64'h0000_0000_0000_00FF; dvd_raw[2][7]  = 64'h0000_0000_0000_0100;
    dvd_raw[2][8]  = 64'h0000_0000_0000_7FFF; dvd_raw[2][9]  = 64'h0000_0000_0000_8000;
    dvd_raw[2][10] = 64'h0000_0000_0000_FFFF; dvd_raw[2][11] = 64'h0000_0000_0001_0000;
    dvd_raw[2][12] = 64'h0000_0000_7FFF_FFFF; dvd_raw[2][13] = 64'h0000_0000_8000_0000;
    dvd_raw[2][14] = 64'h0000_0000_FFFF_FFFF; dvd_raw[2][15] = 64'h0000_0001_0000_0000;
    dvd_raw[2][16] = 64'h0000_0001_0000_0001; dvd_raw[2][17] = 64'h7FFF_FFFF_FFFF_FFFF;
    dvd_raw[2][18] = 64'h8000_0000_0000_0000; dvd_raw[2][19] = 64'h8000_0000_0000_0001;
    dvd_raw[2][20] = 64'hFFFF_FFFF_FFFF_FFFE; dvd_raw[2][21] = 64'hFFFF_FFFF_FFFF_FFFF;
    dvd_raw[2][22] = 64'hFFFF_FFFE_0000_0000; dvd_raw[2][23] = 64'hFFFF_FFFF_0000_0000;
    dvd_raw[2][24] = 64'h0000_0000_FFFF_FFFF; dvd_raw[2][25] = 64'h0000_0001_0000_0001;
    dvd_raw[2][26] = 64'h7FFF_FFFF_8000_0000; dvd_raw[2][27] = 64'h8000_0000_8000_0000;
    dvd_raw[2][28] = 64'hFFFF_8000_0000_0000; dvd_raw[2][29] = 64'h0000_0000_8000_0000;
    dvd_raw[2][30] = 64'hFFFF_FFFE_8000_0000; dvd_raw[2][31] = 64'h0000_0001_7FFF_FFFF;
    dvd_raw[2][32] = 64'h7FFF_FFFF_FFFF_FFFE; dvd_raw[2][33] = 64'hFFFF_FFFF_7FFF_FFFF;
    dvd_raw[2][34] = 64'h8000_0000_7FFF_FFFF; dvd_raw[2][35] = 64'h5555_5555_5555_5555;
    dvd_raw[2][36] = 64'hAAAA_AAAA_AAAA_AAAA; dvd_raw[2][37] = 64'h0000_0000_7FFF_FFFF;
    dvd_raw[2][38] = 64'hFFFF_FFFF_8000_0000; dvd_raw[2][39] = 64'hFFFF_FFFF_FFFF_FF80;
    dvd_raw[2][40] = 64'h0000_0000_0000_0080; dvd_raw[2][41] = 64'h0000_0000_8000_0001;
    dvd_raw[2][42] = 64'h7FFF_FFFF_8000_0000; dvd_raw[2][43] = 64'h8000_0000_0000_0002;
    dvd_n[2] = 44;

    dvs_raw[2][0]  = 32'h0000_0000; dvs_raw[2][1]  = 32'h0000_0001; dvs_raw[2][2]  = 32'h0000_0002;
    dvs_raw[2][3]  = 32'h0000_0003; dvs_raw[2][4]  = 32'h0000_0004; dvs_raw[2][5]  = 32'h0000_0007;
    dvs_raw[2][6]  = 32'h0000_007F; dvs_raw[2][7]  = 32'h0000_0080; dvs_raw[2][8]  = 32'h0000_00FF;
    dvs_raw[2][9]  = 32'h0000_0100; dvs_raw[2][10] = 32'h0000_FFFF; dvs_raw[2][11] = 32'h0001_0000;
    dvs_raw[2][12] = 32'h7FFF_FFFF; dvs_raw[2][13] = 32'h8000_0000; dvs_raw[2][14] = 32'h8000_0001;
    dvs_raw[2][15] = 32'hFFFF_FFFE; dvs_raw[2][16] = 32'hFFFF_FFFF; dvs_raw[2][17] = 32'h4000_0000;
    dvs_raw[2][18] = 32'hC000_0000; dvs_raw[2][19] = 32'h1234_5678; dvs_raw[2][20] = 32'hDEAD_BEEF;
    dvs_raw[2][21] = 32'h5555_5555; dvs_raw[2][22] = 32'hAAAA_AAAA; dvs_raw[2][23] = 32'hFFFF_0000;
    dvs_raw[2][24] = 32'h0000_8000;
    dvs_n[2] = 25;

    // ---- phase 1: exhaustive 8-bit MUL and IMUL ----
    for (i = 0; i < 256; i = i + 1) begin
      for (j = 0; j < 256; j = j + 1) begin
        check_one(4'd0, 2'd0, i, j, 32'd0);
        check_one(4'd1, 2'd0, i, j, 32'd0);
      end
    end

    // ---- phase 2: directed 16/32-bit MUL/IMUL edge cross-products ----
    for (wi = 1; wi < 3; wi = wi + 1) begin
      for (i = 0; i < m_n[wi]; i = i + 1) begin
        for (j = 0; j < m_n[wi]; j = j + 1) begin
          check_one(4'd0, wi[1:0], m_edges[wi][i], m_edges[wi][j], 32'd0);
          check_one(4'd1, wi[1:0], m_edges[wi][i], m_edges[wi][j], 32'd0);
        end
      end
    end

    // ---- phase 3: directed DIV/IDIV edge cross-products, all widths ----
    for (wi = 0; wi < 3; wi = wi + 1) begin
      for (i = 0; i < dvd_n[wi]; i = i + 1) begin
        for (j = 0; j < dvs_n[wi]; j = j + 1) begin
          check_div_raw(4'd2, wi[1:0], dvd_raw[wi][i], dvs_raw[wi][j]);
          check_div_raw(4'd3, wi[1:0], dvd_raw[wi][i], dvs_raw[wi][j]);
        end
      end
    end

    // ---- phase 4: random MUL/IMUL, all widths ----
    for (wi = 0; wi < 3; wi = wi + 1) begin
      run_random_mul(4'd0, wi[1:0], 20000);
      run_random_mul(4'd1, wi[1:0], 20000);
    end

    // ---- phase 5: random DIV/IDIV, all widths ----
    for (wi = 0; wi < 3; wi = wi + 1) begin
      run_random_div(4'd2, wi[1:0], 30000);
      run_random_div(4'd3, wi[1:0], 30000);
    end

    if (err_count != 0) begin
      $display("RESULT FAIL: xianli32_muldiv errors=%0d vectors=%0d", err_count, vec_count);
      $fatal(1, "xianli32_muldiv self-check failed");
    end
    $display("xianli32_muldiv vector counts: MUL=%0d IMUL=%0d DIV=%0d IDIV=%0d", cnt_mul, cnt_imul, cnt_div, cnt_idiv);
    $display("RESULT PASS: xianli32_muldiv %0d vectors verified, 0 errors", vec_count);
    $finish;
  end

endmodule
