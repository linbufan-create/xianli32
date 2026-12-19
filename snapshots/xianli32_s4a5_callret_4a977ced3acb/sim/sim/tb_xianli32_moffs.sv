// tb_xianli32_moffs.sv -- self-checking directed test for A0/A1/A2/A3.
// Flat 1 MiB memory, real-mode reset trampoline, exact memory byte checks.
// Optional +ILLEGAL=k runs a real-mode #UD test for LOCK (F0) + A0..A3.
`timescale 1ns/1ps
module tb_xianli32_moffs;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic irq = 1'b0, int_vec_valid = 1'b0, nmi = 1'b0, int_ack;
  logic [7:0] int_vec = 8'h00;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg = 6'd0;
  logic [31:0] dbg_data;
  logic halted;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b0), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  logic [7:0] mem [0:1048575];
  logic [19:0] lbase;
  integer i;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    lbase = {imem_req.addr[19:4], 4'b0000};
    for (i = 0; i < 16; i = i + 1)
      imem_rsp.data[i*8 +: 8] = mem[lbase + i[19:0]];
  end

  integer bk, ridx, widx, wbk;
  logic [19:0] wbase;
  always_comb begin
    dmem_rsp = '0;
    dmem_rsp.valid = dmem_req.valid;
    ridx = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          dmem_rsp.rdata[ridx*8 +: 8] = mem[wbase + bk[19:0]];
        ridx = ridx + 1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst_n && dmem_req.valid && dmem_req.write) begin
      widx = 0;
      for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
        if (dmem_req.be[wbk]) begin
          mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
          widx = widx + 1;
        end
      end
    end
  end

  integer tr_count = 0;
  integer exc_seen = 0;
  logic [31:0] last_eip = 32'd0;
  logic [7:0]  last_exc_vec = 8'h00;
  logic [31:0] last_exc_saved = 32'd0;
  logic [31:0] last_exc_err = 32'd0;
  logic        last_exc_has_err = 1'b0;
  integer      illegal_case = 0;
  logic        illegal_test = 1'b0;
  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        last_eip <= trace.eip;
      end
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        last_exc_vec <= exc_trace.vector;
        last_exc_saved <= exc_trace.saved_eip;
        last_exc_err <= exc_trace.error_code;
        last_exc_has_err <= exc_trace.has_error;
        if (!illegal_test)
          $display("UNEXPECTED EXC vector=%0d saved_eip=%08x", exc_trace.vector, exc_trace.saved_eip);
      end
    end
  end

  task automatic chk(input [19:0] a, input [7:0] exp);
    begin
      if (mem[a] !== exp) begin
        $display("RESULT FAIL: mem[%05x]=%02x expected %02x", a, mem[a], exp);
        $fatal(1);
      end
    end
  endtask

  integer k;
  initial begin
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    illegal_case = 0;
    illegal_test = $value$plusargs("ILLEGAL=%d", illegal_case);
    if (illegal_test) begin
      if (illegal_case < 0 || illegal_case > 3) begin
        $display("RESULT FAIL: ILLEGAL must be 0..3");
        $fatal(1);
      end
      // Four consecutive LOCK-prefixed byte moffs opcodes. Each starts at
      // 0x1000 + k*4; the following bytes form F0 A0+k 00 0F.
      for (k = 0; k < 4; k = k + 1) begin
        mem[20'h01000 + k*4 + 0] = 8'hF0;
        mem[20'h01000 + k*4 + 1] = 8'hA0 + k[7:0];
        mem[20'h01000 + k*4 + 2] = 8'h00;
        mem[20'h01000 + k*4 + 3] = 8'h0F;
      end
      mem[20'h01010] = 8'hF4; // HLT must only be reached if the #UD returns.
      // Sentinel block: a wrongly executed moffs could touch this area.
      for (k = 0; k < 16; k = k + 1) mem[20'h00F00 + k] = 8'h5A;
    end else begin
      $readmemh("build/moffs_selftest.hex", mem);
      // Unmodified neighbours for partial-width stores.
      mem[20'h00E02] = 8'hA5; mem[20'h00E03] = 8'hA5;
      mem[20'h00E06] = 8'hA5; mem[20'h00E07] = 8'hA5;
      mem[20'h00E22] = 8'hBB; mem[20'h00E23] = 8'hBB;
      mem[20'h00E31] = 8'h5A;
      mem[20'h00E32] = 8'hCC; mem[20'h00E33] = 8'hDD;
      mem[20'h01E36] = 8'hAA; mem[20'h01E37] = 8'hAA;
      mem[20'h01E39] = 8'hA5; mem[20'h01E3A] = 8'hCC; mem[20'h01E3B] = 8'hDD;
      // Extended real-mode matrix prefills (DS base 0).
      mem[20'h00F40] = 8'h11; mem[20'h00F41] = 8'h22;
      mem[20'h00F42] = 8'h33; mem[20'h00F43] = 8'h44;
      for (k = 0; k < 16; k = k + 1) mem[20'h00F44 + k] = 8'hA5;
      // Extended protected-mode matrix prefills.
      for (k = 0; k < 8; k = k + 1) begin
        mem[20'h00F60 + k] = 8'hA5;
        mem[20'h01F60 + k] = 8'hA5;
      end
      for (k = 0; k < 16; k = k + 1) mem[20'h01F68 + k] = 8'hA5;
      mem[20'h00F78] = 8'h11; mem[20'h00F79] = 8'h22;
      mem[20'h00F7A] = 8'h33; mem[20'h00F7B] = 8'h44;
      for (k = 0; k < 16; k = k + 1) mem[20'h00F80 + k] = 8'hA5;
    end
    // Reset trampoline: far jump 0000:1000 (or 0000:1000+4*case for an
    // illegal-prefix negative run, whose target instruction sits there).
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = illegal_test ? 8'(illegal_case * 4) : 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    for (k = 0; k < 200000; k = k + 1) begin
      @(posedge clk);
      #1;
      if (halted) k = 200000;
    end
    repeat (4) @(posedge clk);
    #1;
    if (!halted) begin
      $display("RESULT FAIL: timeout traces=%0d last_eip=%08x", tr_count, last_eip);
      $fatal(1);
    end
    if (illegal_test) begin
      if (exc_seen != 1 || last_exc_vec !== 8'h06 ||
          last_exc_saved !== (32'h00001000 + illegal_case * 4) ||
          last_exc_has_err !== 1'b0) begin
        $display("RESULT FAIL: illegal F0 %02x exc_seen=%0d vec=%0d saved_eip=%08x has_error=%0b error_code=%08x traces=%0d",
                 8'hA0 + illegal_case[7:0], exc_seen, last_exc_vec, last_exc_saved,
                 last_exc_has_err, last_exc_err, tr_count);
        $fatal(1);
      end
      // The reset far jump at 0xFFFF0 is the only legal committed instruction.
      if (tr_count != 1 || last_eip !== 32'h0000FFF0) begin
        $display("RESULT FAIL: illegal prefix retired extra normal instructions: count=%0d last_eip=%08x", tr_count, last_eip);
        $fatal(1);
      end
      for (k = 0; k < 16; k = k + 1) chk(20'h00F00 + k[19:0], 8'h5A);
      $display("RESULT PASS: illegal prefix F0 %02x raised #UD vector=6 saved_eip=%08x has_error=0, only reset trampoline committed, no memory side effect",
               8'hA0 + illegal_case[7:0], last_exc_saved);
      $finish;
    end else begin : normal_path
    if (exc_seen != 0) begin
      $display("RESULT FAIL: unexpected exceptions=%0d", exc_seen);
      $fatal(1);
    end
    dbg_reg = DBG_EAX; #1;
    if (dbg_data !== 32'h4D4F4653) begin
      $display("RESULT FAIL: final EAX=%08x traces=%0d last_eip=%08x", dbg_data, tr_count, last_eip);
      $fatal(1);
    end
    // Real mode default operand size is 16: unprefixed A3 stores AX only,
    // and 67 only changes address size. Later the flat 32-bit protected-mode
    // part executes the exact A3 00 0E 00 00 sequence and overwrites all four
    // bytes at 0x0E00 with EAX=0x11223344.
    chk(20'h00E00, 8'h44); chk(20'h00E01, 8'h33); chk(20'h00E02, 8'h22); chk(20'h00E03, 8'h11);
    chk(20'h00E04, 8'hD4); chk(20'h00E05, 8'hC3); chk(20'h00E06, 8'hA5); chk(20'h00E07, 8'hA5);
    chk(20'h00E20, 8'h88); chk(20'h00E21, 8'h77); chk(20'h00E22, 8'hBB); chk(20'h00E23, 8'hBB);
    chk(20'h00E24, 8'h88); chk(20'h00E25, 8'h77); chk(20'h00E26, 8'h66); chk(20'h00E27, 8'h55);
    // A1 default (AX load/store), 66 A1, 66 A3.
    chk(20'h00E28, 8'h88); chk(20'h00E29, 8'h77);
    chk(20'h00E2C, 8'h88); chk(20'h00E2D, 8'h77); chk(20'h00E2E, 8'h66); chk(20'h00E2F, 8'h55);
    // A0/A2 byte stores and 66 A0 load (AL only).
    chk(20'h00E30, 8'h88); chk(20'h00E31, 8'h5A);
    chk(20'h00E3C, 8'h88); chk(20'h00E3D, 8'hFF);
    // ES override (base 0x1000): 66 26 A3 dword, 66 26 A1 dword, 67 26 A3
    // word-only in real mode, 67 66 26 A1 dword.
    chk(20'h01E30, 8'hBE); chk(20'h01E31, 8'hBA); chk(20'h01E32, 8'hFE); chk(20'h01E33, 8'hCA);
    chk(20'h01E34, 8'h0D); chk(20'h01E35, 8'hF0); chk(20'h01E36, 8'hAA); chk(20'h01E37, 8'hAA);
    chk(20'h00E34, 8'hBE); chk(20'h00E35, 8'hBA);
    chk(20'h00E36, 8'h0D); chk(20'h00E37, 8'hF0);
    // 67 26 A2 writes one byte; 67 26 A0 loads one byte.
    chk(20'h01E38, 8'h5E); chk(20'h01E39, 8'hA5); chk(20'h01E3A, 8'hCC); chk(20'h01E3B, 8'hDD);
    chk(20'h00E3A, 8'h5E); chk(20'h00E3B, 8'hEF);
    // Flat 32-bit protected mode: default d32=1 A3/A1/A2 width and neighbors.
    chk(20'h00E40, 8'h88); chk(20'h00E41, 8'h77); chk(20'h00E42, 8'h66); chk(20'h00E43, 8'h55);
    chk(20'h00E44, 8'hBE); chk(20'h00E45, 8'hBA); chk(20'h00E46, 8'hFE); chk(20'h00E47, 8'hCA);
    chk(20'h00E48, 8'hEF); chk(20'h00E49, 8'hCD); chk(20'h00E4A, 8'hAB); chk(20'h00E4B, 8'h89);
    chk(20'h00E4C, 8'h88); chk(20'h00E4D, 8'h77); chk(20'h00E4E, 8'hA5); chk(20'h00E4F, 8'hA5);
    chk(20'h00E50, 8'hDE); chk(20'h00E51, 8'hC0); chk(20'h00E52, 8'hAD); chk(20'h00E53, 8'h0B);
    chk(20'h00E54, 8'h3C); chk(20'h00E55, 8'hA5); chk(20'h00E56, 8'hCC); chk(20'h00E57, 8'hDD);
    chk(20'h00E58, 8'h88); chk(20'h00E59, 8'h77); chk(20'h00E5A, 8'h66); chk(20'h00E5B, 8'h55);
    // Extended real-mode matrix: 67 with explicit 3E across A0-A3 and 66+67.
    chk(20'h00F40, 8'h11); chk(20'h00F41, 8'h22); chk(20'h00F42, 8'h33); chk(20'h00F43, 8'h44);
    chk(20'h00F44, 8'h11); chk(20'h00F45, 8'h22); chk(20'h00F46, 8'hA5); chk(20'h00F47, 8'hA5);
    chk(20'h00F48, 8'h22); chk(20'h00F49, 8'hA5); chk(20'h00F4A, 8'hA5); chk(20'h00F4B, 8'hA5);
    chk(20'h00F4C, 8'h34); chk(20'h00F4D, 8'h12); chk(20'h00F4E, 8'hFE); chk(20'h00F4F, 8'hCA);
    chk(20'h00F50, 8'h78); chk(20'h00F51, 8'hA5); chk(20'h00F52, 8'hA5); chk(20'h00F53, 8'hA5);
    chk(20'h00F54, 8'h78); chk(20'h00F55, 8'h11); chk(20'h00F56, 8'h11); chk(20'h00F57, 8'h11);
    // Extended protected-mode matrix: DS flat vs ES base 0x1000, 67 and 66 mixes.
    chk(20'h00F60, 8'h40); chk(20'h00F61, 8'h30); chk(20'h00F62, 8'h20); chk(20'h00F63, 8'h10);
    chk(20'h01F60, 8'hD0); chk(20'h01F61, 8'hC0); chk(20'h01F62, 8'hB0); chk(20'h01F63, 8'hA0);
    chk(20'h00F64, 8'h88); chk(20'h00F65, 8'h77); chk(20'h00F66, 8'h66); chk(20'h00F67, 8'h55);
    chk(20'h01F68, 8'h0D); chk(20'h01F69, 8'hD0); chk(20'h01F6A, 8'hFE); chk(20'h01F6B, 8'hCA);
    chk(20'h01F6C, 8'h7E); chk(20'h01F6D, 8'hA5); chk(20'h01F6E, 8'hA5); chk(20'h01F6F, 8'hA5);
    chk(20'h00F70, 8'h7E); chk(20'h00F71, 8'h33); chk(20'h00F72, 8'h22); chk(20'h00F73, 8'h11);
    chk(20'h00F74, 8'h0D); chk(20'h00F75, 8'hD0); chk(20'h00F76, 8'hFE); chk(20'h00F77, 8'hCA);
    chk(20'h00F7C, 8'h11); chk(20'h00F7D, 8'h22); chk(20'h00F7E, 8'h33); chk(20'h00F7F, 8'h44);
    chk(20'h00F80, 8'h11); chk(20'h00F81, 8'h22); chk(20'h00F82, 8'hA5); chk(20'h00F83, 8'hA5);
    chk(20'h00F84, 8'h11); chk(20'h00F85, 8'h22); chk(20'h00F86, 8'hA5); chk(20'h00F87, 8'hA5);
    chk(20'h00F88, 8'h11); chk(20'h00F89, 8'hEF); chk(20'h00F8A, 8'hCD); chk(20'h00F8B, 8'hAB);
    chk(20'h00F8C, 8'h78); chk(20'h00F8D, 8'hA5); chk(20'h00F8E, 8'hA5); chk(20'h00F8F, 8'hA5);
    $display("RESULT PASS: xianli32 A0/A1/A2/A3 moffs directed test (A0-A3 x 66/67 x real/protected + ES/DS override), %0d committed instructions, final EAX=%08x", tr_count, dbg_data);
    $finish;
    end
  end
endmodule
