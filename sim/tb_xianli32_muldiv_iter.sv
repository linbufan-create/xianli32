// Compare the iterative unit with the released combinational implementation.
// scripts/run_tn20_muldiv.ps1 prints TN20 MULDIV PASS on success.
module tb_xianli32_muldiv_iter;
  logic clk;
  logic rst_n, start, busy, done, ovf, err, ref_err;
  logic [1:0] op, width;
  logic [31:0] a, b, hi, lo_res, hi_res, ref_lo, ref_hi;
  logic [5:0] ref_flags;
  int errors, vectors;
  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  xianli32_muldiv_iter dut (
    .clk_i(clk), .rst_ni(rst_n), .start_i(start), .op_i(op), .width_i(width),
    .a_i(a), .b_i(b), .hi_i(hi), .busy_o(busy), .done_o(done),
    .lo_o(lo_res), .hi_o(hi_res), .overflow_o(ovf), .div_error_o(err)
  );
  xianli32_muldiv golden (
    .op_i({2'd0, op}), .width_i(width), .a_i(a), .b_i(b), .hi_i(hi),
    .lo_o(ref_lo), .hi_o(ref_hi), .flags_o(ref_flags), .div_error_o(ref_err)
  );

  task automatic check_one(input logic [1:0] opcode, size,
                           input logic [31:0] lhs, rhs, upper);
    int cycles;
    logic [70:0] expected;
    begin
      op = opcode;
      width = size;
      a = lhs;
      b = rhs;
      hi = upper;
      start = 1'b1;
      @(negedge clk);
      expected = {ref_err, ref_flags, ref_hi, ref_lo};
      start = 1'b0;
      a = ~lhs;
      b = ~rhs;
      hi = ~upper;
      width = 2'd0;
      op = ~opcode;
      cycles = 0;
      while (!done && cycles < 36) begin
        if (!busy) $fatal(1, "FAIL lost busy");
        @(negedge clk);
        cycles++;
      end
      if (!done || {err, ovf, 4'd0, ovf, hi_res, lo_res} !== expected) begin
        errors++;
        if (errors < 10)
          $display("FAIL op=%d w=%d a=%h b=%h hi=%h got=%h:%h err=%b ovf=%b expected=%h",
                   opcode, size, lhs, rhs, upper, hi_res, lo_res, err, ovf, expected);
      end
      vectors++;
      @(negedge clk);
      if (done || busy) $fatal(1, "FAIL repeated completion");
    end
  endtask

  initial begin
    rst_n = 1'b0;
    start = 1'b0;
    op = 2'd2;
    width = 2'd2;
    a = 32'd100;
    b = 32'd7;
    hi = 32'd0;
    errors = 0;
    vectors = 0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    start = 1'b1;
    @(negedge clk);
    start = 1'b0;
    repeat (6) @(negedge clk);
    rst_n = 1'b0;
    @(negedge clk);
    if (busy || done) $fatal(1, "FAIL reset during divide");
    rst_n = 1'b1;
    for (int w = 0; w < 3; w++) begin
      for (int o = 0; o < 4; o++) begin
        check_one(o[1:0], w[1:0], 32'd0, 32'd0, 32'd0);
        check_one(o[1:0], w[1:0], 32'hFFFF_FFFF, 32'd1, 32'd0);
        check_one(o[1:0], w[1:0], 32'h8000_8080, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
        for (int i = 0; i < 4096; i++) begin
          check_one(o[1:0], w[1:0], $urandom, $urandom, i[0] ? $urandom : 32'd0);
        end
      end
    end
    check_one(2'd3, 2'd2, 32'h8000_0000, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_one(2'd3, 2'd2, 32'h8000_0000, 32'd1, 32'hFFFF_FFFF);
    check_one(2'd3, 2'd2, 32'd0, 32'hFFFF_FFFF, 32'h8000_0000);
    check_one(2'd3, 2'd0, 32'd128, 32'd1, 32'd255);
    check_one(2'd3, 2'd1, 32'd32768, 32'd1, 32'd65535);
    if (errors != 0) $fatal(1, "FAIL mismatches=%0d", errors);
    $display("TN20 MULDIV PASS vectors=%0d", vectors);
    $finish;
  end
endmodule : tb_xianli32_muldiv_iter
