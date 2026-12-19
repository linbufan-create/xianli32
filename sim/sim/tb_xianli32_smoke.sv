// tb_xianli32_smoke.sv -- M0 smoke test for the first-batch leaf modules.
// ASCII only. Run with scripts/run_smoke.ps1. Prints SMOKE PASS on success.

module tb_xianli32_smoke;
  import xianli32_pkg::*;

  logic clk;
  logic rst_n;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  // ALU instance
  xianli32_alu_op_e    alu_op;
  xianli32_width_e     alu_width;
  logic [31:0]     alu_a;
  logic [31:0]     alu_b;
  logic            alu_cin;
  logic [31:0]     alu_result;
  xianli32_alu_flags_t alu_flags;

  xianli32_alu u_alu (
    .op_i       (alu_op),
    .width_i    (alu_width),
    .a_i        (alu_a),
    .b_i        (alu_b),
    .carry_in_i (alu_cin),
    .result_o   (alu_result),
    .flags_o    (alu_flags)
  );

  // Register file instance
  logic        rf_we;
  logic [3:0]  rf_waddr;
  logic [31:0] rf_wdata;
  logic [3:0]  rf_ra, rf_rb, rf_rc;
  logic [31:0] rf_da, rf_db, rf_dc;
  logic [255:0] rf_gprs_view;

  xianli32_regfile u_regfile (
    .clk_i     (clk),
    .rst_ni    (rst_n),
    .we_i      (rf_we),
    .waddr_i   (rf_waddr),
    .wdata_i   (rf_wdata),
    .raddr_a_i (rf_ra),
    .raddr_b_i (rf_rb),
    .raddr_c_i (rf_rc),
    .rdata_a_o (rf_da),
    .rdata_b_o (rf_db),
    .rdata_c_o (rf_dc),
    .gprs_o    (rf_gprs_view)
  );

  int errors = 0;

  function automatic logic [5:0] flags6(
    input logic cf, pf, af, zf, sf, of
  );
    return {cf, pf, af, zf, sf, of};
  endfunction

  task automatic check_alu(
    input string          name,
    input xianli32_alu_op_e  op,
    input xianli32_width_e   w,
    input logic [31:0]   a,
    input logic [31:0]   b,
    input logic          cin,
    input logic [31:0]   exp_res,
    input logic [5:0]    exp_flags
  );
    alu_op    = op;
    alu_width = w;
    alu_a     = a;
    alu_b     = b;
    alu_cin   = cin;
    #1;
    if ((alu_result !== exp_res) || ({alu_flags.cf, alu_flags.pf, alu_flags.af,
                                       alu_flags.zf, alu_flags.sf, alu_flags.of} !== exp_flags)) begin
      $display("FAIL ALU %s: got res=%08x flags=%b, expected res=%08x flags=%b",
               name, alu_result,
               {alu_flags.cf, alu_flags.pf, alu_flags.af, alu_flags.zf, alu_flags.sf, alu_flags.of},
               exp_res, exp_flags);
      errors = errors + 1;
    end else begin
      $display("ok   ALU %-14s res=%08x flags=%b", name, alu_result, exp_flags);
    end
  endtask

  task automatic check_rf(
    input string       name,
    input logic [3:0]  ra, rb, rc,
    input logic [31:0] exp_a, exp_b, exp_c
  );
    rf_ra = ra;
    rf_rb = rb;
    rf_rc = rc;
    #1;
    if ((rf_da !== exp_a) || (rf_db !== exp_b) || (rf_dc !== exp_c)) begin
      $display("FAIL RF %s: got %08x %08x %08x, expected %08x %08x %08x",
               name, rf_da, rf_db, rf_dc, exp_a, exp_b, exp_c);
      errors = errors + 1;
    end else begin
      $display("ok   RF  %-14s %08x %08x %08x", name, rf_da, rf_db, rf_dc);
    end
  endtask

  initial begin
    rst_n     = 1'b0;
    rf_we     = 1'b0;
    rf_waddr  = 4'd0;
    rf_wdata  = 32'd0;
    rf_ra     = 4'd0;
    rf_rb     = 4'd0;
    rf_rc     = 4'd0;
    alu_op    = ALU_ADD;
    alu_width = WIDTH_32;
    alu_a     = 32'd0;
    alu_b     = 32'd0;
    alu_cin   = 1'b0;

    // ALU directed vectors: {CF, PF, AF, ZF, SF, OF}
    check_alu("add32_ovf", ALU_ADD, WIDTH_32, 32'h7FFF_FFFF, 32'h0000_0001, 1'b0,
              32'h8000_0000, flags6(1'b0, 1'b1, 1'b1, 1'b0, 1'b1, 1'b1));
    check_alu("sub32_borrow", ALU_SUB, WIDTH_32, 32'h0000_0005, 32'h0000_0007, 1'b0,
              32'hFFFF_FFFE, flags6(1'b1, 1'b0, 1'b1, 1'b0, 1'b1, 1'b0));
    check_alu("adc8_wrap", ALU_ADC, WIDTH_8, 32'h0000_00FF, 32'h0000_0000, 1'b1,
              32'h0000_0000, flags6(1'b1, 1'b1, 1'b1, 1'b1, 1'b0, 1'b0));
    check_alu("sbb16_borrow", ALU_SBB, WIDTH_16, 32'h0000_0000, 32'h0000_0000, 1'b1,
              32'h0000_FFFF, flags6(1'b1, 1'b1, 1'b1, 1'b0, 1'b1, 1'b0));
    check_alu("and8", ALU_AND, WIDTH_8, 32'h0000_00F0, 32'h0000_003C, 1'b0,
              32'h0000_0030, flags6(1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0));
    check_alu("neg32_min", ALU_NEG_A, WIDTH_32, 32'h8000_0000, 32'h0, 1'b0,
              32'h8000_0000, flags6(1'b1, 1'b1, 1'b0, 1'b0, 1'b1, 1'b1));
    check_alu("neg8_one", ALU_NEG_A, WIDTH_8, 32'h0000_0001, 32'h0, 1'b0,
              32'h0000_00FF, flags6(1'b1, 1'b1, 1'b1, 1'b0, 1'b1, 1'b0));
    check_alu("neg32_zero", ALU_NEG_A, WIDTH_32, 32'h0000_0000, 32'h0, 1'b0,
              32'h0000_0000, flags6(1'b0, 1'b1, 1'b0, 1'b1, 1'b0, 1'b0));
    check_alu("inc8_keep_cf", ALU_INC_A, WIDTH_8, 32'h0000_007F, 32'h0, 1'b1,
              32'h0000_0080, flags6(1'b1, 1'b0, 1'b1, 1'b0, 1'b1, 1'b1));
    check_alu("dec32_min", ALU_DEC_A, WIDTH_32, 32'h8000_0000, 32'h0, 1'b0,
              32'h7FFF_FFFF, flags6(1'b0, 1'b1, 1'b1, 1'b0, 1'b0, 1'b1));
    check_alu("not16", ALU_NOT_A, WIDTH_16, 32'hDEAD_1234, 32'h0, 1'b0,
              32'h0000_EDCB, flags6(1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 1'b0));
    check_alu("pass_b8_zext", ALU_PASS_B, WIDTH_8, 32'hFFFF_FF00, 32'hFFFF_FFAB, 1'b0,
              32'h0000_00AB, flags6(1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 1'b0));

    // Register file reset, write and multi-port read.
    #2;
    check_rf("reset_zero", 4'd0, 4'd4, 4'd15, 32'd0, 32'd0, 32'd0);
    if (rf_gprs_view !== 256'd0) begin
      $display("FAIL RF view after reset: got %064x, expected all zero", rf_gprs_view);
      errors = errors + 1;
    end
    rst_n = 1'b1;                // release reset before writes
    @(negedge clk);
    rf_we    = 1'b1;
    rf_waddr = REG_T0;
    rf_wdata = 32'hA5A5_5A5A;
    @(posedge clk);
    @(negedge clk);
    rf_we    = 1'b1;
    rf_waddr = REG_ESP;
    rf_wdata = 32'h0000_7C00;
    @(posedge clk);
    @(negedge clk);
    rf_we    = 1'b1;
    rf_waddr = 4'd15;          // REG_NONE: must be ignored
    rf_wdata = 32'hFFFF_FFFF;
    @(posedge clk);
    @(negedge clk);
    rf_we    = 1'b0;
    check_rf("ports", REG_T0, REG_ESP, 4'd15, 32'hA5A5_5A5A, 32'h0000_7C00, 32'd0);
    check_rf("unwritten", REG_EAX, REG_ECX, REG_EDI, 32'd0, 32'd0, 32'd0);
    // The read-only view exposes only EAX..EDI; T0 and REG_NONE must not leak.
    if (rf_gprs_view !== {96'd0, 32'h0000_7C00, 128'd0}) begin
      $display("FAIL RF GPR view after writes: got %064x", rf_gprs_view);
      errors = errors + 1;
    end

    if (errors == 0) begin
      $display("SMOKE PASS: xianli32_alu + xianli32_regfile");
    end else begin
      $fatal(1, "SMOKE FAIL: %0d error(s)", errors);
    end
    $finish;
  end

endmodule : tb_xianli32_smoke
