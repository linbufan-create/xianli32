// tb_xianli32_far_flags.sv -- self-checking flags + far CALL/RETF regression.
// Loads build/far_flags_smoke.hex at physical 0x1000 and boots at FFFFF0.
// Checks: final EAX, per-vector hardware exception counts and error-code
// shapes, terminal real-mode far-CALL #SS saved EIP, stack sentinels, the
// software INT commit trace.eip, and a white-box check that PM POPF16 keeps
// EFLAGS[31:16] while updating the low 16 bits.
`timescale 1ns/1ps
module tb_xianli32_far_flags;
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

  // Flat 1 MiB memory; low 20 address bits alias reset FFFFFFF0 to FFFF0.
  logic [7:0] mem [0:1048575];
  logic [19:0] ibase;
  integer i;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    ibase = {imem_req.addr[19:4], 4'b0000};
    for (i = 0; i < 16; i = i + 1)
      imem_rsp.data[i*8 +: 8] = mem[ibase + i[19:0]];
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
  integer exc_vec [0:255];
  integer exc_bad = 0;
  logic [31:0] last_eip = 32'd0;
  logic [31:0] last_exc_eip = 32'd0;
  logic [7:0]  last_exc_vec = 8'd0;
  logic [31:0] last_exc_code = 32'd0;
  logic        last_exc_has_err = 1'b0;
  logic [31:0] inject_eip = 32'd0, check_eip = 32'd0, rm_marker = 32'd0, swint_expected = 32'd0;
  logic        wb_injected = 1'b0;
  logic [31:0] wb_eflags_seen = 32'd0;
  logic        wb_ok = 1'b0;
  logic        swint_seen = 1'b0;
  logic [31:0] swint_eip_seen = 32'd0;
  logic [31:0] rm_eflags_seen = 32'd0;
  logic        rm_flags_ok = 1'b0;
  logic        in_phase2 = 1'b0;
  logic [31:0] df_ptr = 32'd0;
  logic [31:0] df_eax_seen = 32'd0, df_esp_seen = 32'd0, df_eip_seen = 32'd0;
  logic [31:0] df_exp_eip = 32'd0;
  logic        df_ok = 1'b0;
  integer      p1_tr = 0, p1_exc = 0;
  integer      k2;

  integer k;
  logic [31:0] final_eax;
  logic [31:0] exp_counts [0:255];
  integer total_expected;
  logic done;
  integer halt_cycles;

  task automatic sample_cycle;
    begin
      if (trace.valid) begin
        if ($test$plusargs("VERBOSE"))
          $display("TRACE %0d eip=%08x eax=%08x esp=%08x eflags=%08x len=%0d op=%02x %02x", tr_count, trace.eip, trace.gpr[31:0], trace.gpr[159:128], trace.eflags, trace.len, trace.instr[7:0], trace.instr[15:8]);
        tr_count = tr_count + 1;
        last_eip = trace.eip;
        if (!in_phase2) begin
          if (trace.instr[7:0] == 8'hCD && trace.instr[15:8] == 8'h80) begin
            swint_seen = 1'b1;
            swint_eip_seen = trace.eip;
          end
          if (trace.eip == inject_eip && inject_eip != 32'd0 && !wb_injected) begin
            // White-box deposit: give EFLAGS a synthetic high half at an
            // instruction boundary right before the POPF16 under test.
            dut.eflags_q = 32'hABCD0002;
            wb_injected = 1'b1;
          end
          if (trace.eip == check_eip && check_eip != 32'd0) begin
            wb_eflags_seen = dut.eflags_q;
            wb_ok = (dut.eflags_q == 32'hABCD7FD7);
          end
          if (trace.eip == rm_marker && rm_marker != 32'd0) begin
            rm_eflags_seen = dut.eflags_q;
            rm_flags_ok = (dut.eflags_q[31:16] == 16'h0000) && (dut.eflags_q[15:12] == 4'h0) && dut.eflags_q[1];
          end
        end
      end
      if (exc_trace.valid) begin
        exc_seen = exc_seen + 1;
        exc_vec[exc_trace.vector] = exc_vec[exc_trace.vector] + 1;
        last_exc_vec = exc_trace.vector;
        last_exc_eip = exc_trace.saved_eip;
        last_exc_code = exc_trace.error_code;
        last_exc_has_err = exc_trace.has_error;
        if ($test$plusargs("VERBOSE"))
          $display("EXC #%0d vector=%0d saved_eip=%08x has_err=%0d code=%08x", exc_seen, exc_trace.vector, exc_trace.saved_eip, exc_trace.has_error, exc_trace.error_code);
        if (exc_trace.saved_eip < 32'h00001000 || exc_trace.saved_eip >= 32'h00006000) begin
          $display("EXC BAD saved_eip=%08x vector=%0d", exc_trace.saved_eip, exc_trace.vector);
          exc_bad = exc_bad + 1;
        end
        if (exc_trace.vector == 8'd6) begin
          if (exc_trace.has_error) exc_bad = exc_bad + 1;
        end else if (exc_trace.vector == 8'd8) begin
          if (!exc_trace.has_error || exc_trace.error_code != 32'd0) exc_bad = exc_bad + 1;
        end else if (exc_trace.vector == 8'd11) begin
          // Batch 4A contract 3.3: besides the legacy #NP selector errors,
          // vector 11 is now also raised when an IDT gate is not present, with
          // the unified gate code (vector<<3)|2|ext, ext=0 for sync/software
          // events: #NP(11) hardware gate -> 0x5A; INT 0x80 missing gate ->
          // 0x402. (Phase 2 A and B add #NP(0x5A); C1/C2 add #NP(0x402).)
          if (!exc_trace.has_error || !(exc_trace.error_code == 32'h28 || exc_trace.error_code == 32'h48 ||
                                        exc_trace.error_code == 32'h5A || exc_trace.error_code == 32'h402)) exc_bad = exc_bad + 1;
        end else if (exc_trace.vector == 8'd12) begin
          if (!exc_trace.has_error || exc_trace.error_code != 32'd0) exc_bad = exc_bad + 1;
        end else if (exc_trace.vector == 8'd13) begin
          if (!exc_trace.has_error) exc_bad = exc_bad + 1;
          if (!(exc_trace.error_code == 32'h10 || exc_trace.error_code == 32'h18 ||
                exc_trace.error_code == 32'h50 || exc_trace.error_code == 32'h58 ||
                exc_trace.error_code == 32'h0C || exc_trace.error_code == 32'h00 ||
                exc_trace.error_code == 32'h40 || exc_trace.error_code == 32'h802)) exc_bad = exc_bad + 1;
        end else begin
          exc_bad = exc_bad + 1;
        end
      end
    end
  endtask

  initial begin
    for (k = 0; k < 256; k = k + 1) begin
      exc_vec[k] = 0;
      exp_counts[k] = 0;
    end
    exp_counts[6] = 1;
    exp_counts[8] = 3;
    // Batch 4A contract 3.3: missing gates now raise #NP(gatecode) instead of
    // the old #GP(ext) path. Phase 2 gains four #NP events: A #NP(0x5A),
    // B #NP(0x5A), C1 #NP(0x402), C2 #NP(0x402); the two old #GP(ext) events
    // (C1 and C2) disappear, so vec11 7->11 (+4) and vec13 16->14 (-2).
    exp_counts[11] = 11;
    exp_counts[12] = 2;
    exp_counts[13] = 14;
    total_expected = 31;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh("build/far_flags_smoke.hex", mem);
    // Reset trampoline: far jump 0000:1000.
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    done = 1'b0;
    halt_cycles = 0;
    for (k = 0; k < 400000 && !done; k = k + 1) begin
      @(posedge clk);
      #1;
      inject_eip = {mem[20'hF13], mem[20'hF12], mem[20'hF11], mem[20'hF10]};
      check_eip = {mem[20'hF17], mem[20'hF16], mem[20'hF15], mem[20'hF14]};
      rm_marker = {mem[20'hF1B], mem[20'hF1A], mem[20'hF19], mem[20'hF18]};
      swint_expected = {mem[20'hF1F], mem[20'hF1E], mem[20'hF1D], mem[20'hF1C]};
      sample_cycle();
      if (dut.state_q == 4'd7) begin
        halt_cycles = halt_cycles + 1;
        if (halt_cycles >= 4) done = 1'b1;
      end
    end
    if (!done) begin
      dbg_reg = DBG_EAX; #1;
      $display("RESULT FAIL: timeout state=%0d traces=%0d exc=%0d last_eip=%08x eax=%08x", dut.state_q, tr_count, exc_seen, last_eip, dbg_data);
      $fatal(1);
    end
    dbg_reg = DBG_EAX; #1;
    final_eax = dbg_data;
    if (final_eax !== 32'h5A5A1234) begin
      $display("RESULT FAIL: final EAX=%08x traces=%0d exc=%0d last_eip=%08x", final_eax, tr_count, exc_seen, last_eip);
      $fatal(1);
    end
    if (exc_bad != 0) begin
      $display("RESULT FAIL: exc_bad=%0d exc_seen=%0d", exc_bad, exc_seen);
      $fatal(1);
    end
    if (last_exc_vec != 8'd12 || last_exc_eip != {mem[20'hF03], mem[20'hF02], mem[20'hF01], mem[20'hF00]}) begin
      $display("RESULT FAIL: terminal RM #SS vec=%0d saved_eip=%08x expected=%08x", last_exc_vec, last_exc_eip, {mem[20'hF03], mem[20'hF02], mem[20'hF01], mem[20'hF00]});
      $fatal(1);
    end
    if (mem[20'hFFFF] !== 8'h5A || mem[20'h10000] !== 8'hA5) begin
      $display("RESULT FAIL: RM stack sentinels changed: [FFFF]=%02x [10000]=%02x (RM far CALL wrote a slot before #SS)", mem[20'hFFFF], mem[20'h10000]);
      $fatal(1);
    end
    if (!wb_injected || !wb_ok) begin
      $display("RESULT FAIL: white-box PM POPF16 high16 check injected=%0d eflags_seen=%08x expected ABCD7FD7", wb_injected, wb_eflags_seen);
      $fatal(1);
    end
    if (!rm_flags_ok) begin
      $display("RESULT FAIL: after leaving PM eflags=%08x (high16 or IOPL/NT bits not cleared)", rm_eflags_seen);
      $fatal(1);
    end
    if (!swint_seen || swint_eip_seen != swint_expected) begin
      $display("RESULT FAIL: software INT commit trace.eip=%08x expected=%08x seen=%0d", swint_eip_seen, swint_expected, swint_seen);
      $fatal(1);
    end
    p1_tr = tr_count;
    p1_exc = exc_seen;
    $display("PHASE1 PASS: traces=%0d exc=%0d last_exc=%0d saved_eip=%08x", p1_tr, p1_exc, last_exc_vec, last_exc_eip);

    // ---------------- Phase 2: #DF delivery tests ----------------
    in_phase2 = 1'b1;
    df_ptr = {mem[20'hBE3], mem[20'hBE2], mem[20'hBE1], mem[20'hBE0]};
    if (df_ptr < 32'h00001000 || df_ptr >= 32'h0000FF00) begin
      $display("RESULT FAIL: bad df_phase2 pointer=%08x", df_ptr);
      $fatal(1);
    end
    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    // Reset trampoline phase 2: far jump 0000:df_ptr (o16 EA iw ig).
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = df_ptr[7:0];
    mem[20'hFFFF2] = df_ptr[15:8];
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    rst_n = 1'b1;
    done = 1'b0;
    halt_cycles = 0;
    for (k2 = 0; k2 < 400000 && !done; k2 = k2 + 1) begin
      @(posedge clk);
      #1;
      sample_cycle();
      if (dut.state_q == 4'd7) begin
        halt_cycles = halt_cycles + 1;
        if (halt_cycles >= 4) done = 1'b1;
      end
    end
    if (!done) begin
      dbg_reg = DBG_EAX; #1;
      $display("RESULT FAIL: phase2 timeout state=%0d traces=%0d exc=%0d last_eip=%08x eax=%08x", dut.state_q, tr_count, exc_seen, last_eip, dbg_data);
      $fatal(1);
    end
    dbg_reg = DBG_EAX; #1; df_eax_seen = dbg_data;
    dbg_reg = DBG_ESP; #1; df_esp_seen = dbg_data;
    dbg_reg = DBG_EIP; #1; df_eip_seen = dbg_data;
    // exp_eip data label (asm df_phase2 stores df_call_b here): runtime address 0x3802.
    df_exp_eip = {mem[20'h3805], mem[20'h3804], mem[20'h3803], mem[20'h3802]};
    df_ok = 1'b1;
    if (dut.state_q !== 4'd7 || dut.df_halt_q !== 1'b1 || halted !== 1'b1) begin
      $display("RESULT FAIL: phase2 terminal state=%0d df_halt_q=%0d halted=%0d (expected S_EXC_HALT with df_halt_q=1)", dut.state_q, dut.df_halt_q, halted);
      df_ok = 1'b0;
    end
    if (df_eax_seen !== 32'hDFDF0002) begin
      $display("RESULT FAIL: phase2 terminal EAX=%08x expected DFDF0002", df_eax_seen);
      df_ok = 1'b0;
    end
    if (df_esp_seen !== 32'h00070000) begin
      $display("RESULT FAIL: phase2 terminal ESP=%08x expected 00070000", df_esp_seen);
      df_ok = 1'b0;
    end
    if (mem[20'hBF0] !== 8'h0A || mem[20'hBF4] !== 8'h0B || mem[20'hBF8] !== 8'h0C) begin
      $display("RESULT FAIL: phase2 markers A/B/C=%02x/%02x/%02x expected 0A/0B/0C", mem[20'hBF0], mem[20'hBF4], mem[20'hBF8]);
      df_ok = 1'b0;
    end
    for (k2 = 0; k2 < 16; k2 = k2 + 1) begin
      if (mem[20'h6FFF0 + k2] !== 8'hA5) begin
        $display("RESULT FAIL: phase2 stack sentinel [%05x]=%02x expected A5", 20'h6FFF0 + k2, mem[20'h6FFF0 + k2]);
        df_ok = 1'b0;
      end
    end
    if (exc_vec[8] != 3 || (exc_seen - p1_exc) != 9) begin
      $display("RESULT FAIL: phase2 #DF count=%0d phase2 exc=%0d expected 3 and 9", exc_vec[8], exc_seen - p1_exc);
      df_ok = 1'b0;
    end
    if (last_exc_vec != 8'd8 || !last_exc_has_err || last_exc_code != 32'd0 || last_exc_eip != df_exp_eip) begin
      $display("RESULT FAIL: phase2 last exc vec=%0d has_err=%0d code=%08x saved_eip=%08x expected vec8 err0 saved=%08x", last_exc_vec, last_exc_has_err, last_exc_code, last_exc_eip, df_exp_eip);
      df_ok = 1'b0;
    end
    if (exc_bad != 0) begin
      $display("RESULT FAIL: exc_bad=%0d exc_seen=%0d", exc_bad, exc_seen);
      df_ok = 1'b0;
    end
    for (k = 0; k < 256; k = k + 1) begin
      if (exc_vec[k] != exp_counts[k]) begin
        $display("RESULT FAIL: vector %0d count=%0d expected=%0d", k, exc_vec[k], exp_counts[k]);
        $fatal(1);
      end
    end
    if (exc_seen != total_expected) begin
      $display("RESULT FAIL: exc_seen=%0d expected %0d", exc_seen, total_expected);
      $fatal(1);
    end
    if (!df_ok) $fatal(1);
    $display("RESULT PASS: xianli32_core far-flags selftest, %0d committed instructions, %0d hardware exceptions delivered (UD=%0d DF=%0d NP=%0d SS=%0d GP=%0d), final EAX=%08x",
             tr_count, exc_seen, exc_vec[6], exc_vec[8], exc_vec[11], exc_vec[12], exc_vec[13], final_eax);
    $display("  checks: PM POPF16 white-box eflags=%08x (high16 preserved), leave-PM eflags=%08x (bits15:12/high16 clear), RM terminal #SS saved_eip=%08x, sentinels [FFFF]=5A [10000]=A5, SW INT trace.eip=%08x expected=%08x",
             wb_eflags_seen, rm_eflags_seen, last_exc_eip, swint_eip_seen, swint_expected);
    $display("  #DF checks: phase2 #DF delivered=%0d (expect 3: A hw-NP gate fail, C2 bad-INT+bad-IDT11 derived fail, B hw-NP), phase2 exceptions=%0d (expect 9: 3 #DF + 9-3=6 other incl. A #NP(0x5A), C1 #NP(0x402), C2 #NP(0x402)), terminal S_EXC_HALT df_halt_q=%0d halted=%0d EAX=%08x ESP=%08x, markers A/B/C=%02x/%02x/%02x, stack sentinel intact, terminal #DF saved_eip=%08x",
             exc_vec[8], exc_seen - p1_exc, dut.df_halt_q, halted, df_eax_seen, df_esp_seen, mem[20'hBF0], mem[20'hBF4], mem[20'hBF8], last_exc_eip);
    $finish;
  end
endmodule
