// tb_xianli32_ext_irq.sv -- self-checking external maskable IRQ + shadow test.
// Loads build/ext_irq_smoke.hex at physical 0x1000 and boots at FFFFF0.
// The test program drives requests through white-box TB doorbell stores and
// checks handler-observed frames/return EIPs; this TB independently monitors
// boundary acceptance, int_ack pulse width/count, shadow set/consume timing,
// REP deferral, trap-gate IF behavior and handler-exit restoration.
`timescale 1ns/1ps
module tb_xianli32_ext_irq;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  // nmi is held high for the whole test: it must be ignored completely.
  logic irq = 1'b0, int_vec_valid = 1'b0, nmi = 1'b1, int_ack;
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

  // Doorbell capture: writes to 0xF0000..0xF000F are consumed by the TB and
  // never reach RAM. All other writes update the flat memory.
  logic        db_wr_en = 1'b0;
  logic [19:0] db_wr_addr = 20'd0;
  logic [31:0] db_wr_data = 32'd0;
  always_ff @(posedge clk) begin
    db_wr_en <= 1'b0;
    if (rst_n && dmem_req.valid && dmem_req.write) begin
      if (dmem_req.addr[19:4] == 16'hF000) begin
        db_wr_en <= 1'b1;
        db_wr_addr <= dmem_req.addr[19:0];
        db_wr_data <= dmem_req.wdata;
      end else begin
        widx = 0;
        for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
          if (dmem_req.be[wbk]) begin
            mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
            widx = widx + 1;
          end
        end
      end
    end
  end

  integer k;
  logic [31:0] final_eax;
  logic done;
  integer halt_cycles;
  integer tr_count, exc_seen, cycle;

  // TB-side stimulus state.
  logic auto_drop = 1'b0;
  logic arm_desc_pending = 1'b0, arm_desc_valid = 1'b0;
  logic [7:0] arm_desc_vec = 8'h00;
  logic arm_rep_pending = 1'b0, arm_rep_valid = 1'b0;
  logic [7:0] arm_rep_vec = 8'h00;
  logic rep_active = 1'b0;
  integer rep_cycles, rep_ack_cycles;
  logic h20_hold = 1'b0;
  integer h20_hold_cycles;

  // TB-side monitor state.
  logic prev_ack = 1'b0;
  logic prev_accept_ok = 1'b0;
  logic expect_ack_next = 1'b0;
  logic [7:0] prev_vec = 8'h00;
  integer ack_cycles, ack_accepts, accept_expected;
  integer ack_bad, mon_bad;
  logic check_shadow_valid = 1'b0, check_shadow_exp = 1'b0;
  logic check_suppress_valid = 1'b0;
  integer shadow_setters, shadow_supp, shadow_bnd, sti_seen, sti_if_bad;
  // POPF/POPFD shadow expectation: IF is tracked across commit traces so the
  // TB only expects a shadow when a POPFD/ POPF actually raises IF 0 -> 1.
  logic last_if = 1'b0;
  integer popf_rise_seen, popf_keep_seen;
  // Batch 4A: IRETD also arms the one-instruction IF shadow when it raises
  // IF 0 -> 1 (same rule as POPFD/STI).
  integer iret_rise_seen;
  // Exception event capture. Batch 4A: the bad-gate external IRQ now produces
  // two events: #NP(0x143, ext=1) on the not-present gate, then #DF(0) because
  // IDT[11] is also absent. exc1_* holds the first event, exc_* the last.
  logic [7:0] exc_vec_log, exc1_vec_log;
  logic [31:0] exc_err_log, exc_saved_log, exc1_err_log, exc1_saved_log;
  logic exc_haserr_log, exc1_haserr_log;
  logic [7:0] ack_vec_log [1:32];
  logic [31:0] ack_ret_log [1:32];
  logic [31:0] ack_pc_log [1:32];
  integer ack_cycle_log [1:32];

  logic at_boundary, accept_ok_now, setter;
  logic [31:0] rep_word;

  initial begin
    tr_count = 0; exc_seen = 0; cycle = 0;
    ack_cycles = 0; ack_accepts = 0; accept_expected = 0;
    ack_bad = 0; mon_bad = 0;
    shadow_setters = 0; shadow_supp = 0; shadow_bnd = 0; sti_seen = 0; sti_if_bad = 0;
    popf_rise_seen = 0; popf_keep_seen = 0; last_if = 1'b0;
    iret_rise_seen = 0;
    exc_vec_log = 8'h00; exc_err_log = 32'd0; exc_saved_log = 32'd0; exc_haserr_log = 1'b0;
    exc1_vec_log = 8'h00; exc1_err_log = 32'd0; exc1_saved_log = 32'd0; exc1_haserr_log = 1'b0;
    rep_cycles = 0; rep_ack_cycles = 0; h20_hold_cycles = 0;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    for (k = 0; k < 33; k = k + 1) begin
      ack_vec_log[k] = 8'h00; ack_ret_log[k] = 32'd0; ack_pc_log[k] = 32'd0; ack_cycle_log[k] = 0;
    end
    $readmemh("build/ext_irq_smoke.hex", mem);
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
      cycle = cycle + 1;

      // (A) Apply doorbell command captured at this posedge.
      if (db_wr_en) begin
        db_wr_en = 1'b0;
        case (db_wr_addr[11:0])
          12'h000: begin
            case (db_wr_data[9:8])
              2'd0: begin irq = 1'b1; int_vec_valid = 1'b1; end
              2'd1: begin irq = 1'b1; int_vec_valid = 1'b0; end
              2'd2: begin irq = 1'b0; int_vec_valid = 1'b1; end
              default: begin irq = 1'b0; int_vec_valid = 1'b0; end
            endcase
            int_vec = db_wr_data[7:0];
            auto_drop = db_wr_data[10];
          end
          12'h004: begin
            arm_desc_pending = 1'b1;
            arm_desc_valid = db_wr_data[8];
            arm_desc_vec = db_wr_data[7:0];
          end
          12'h008: begin
            arm_rep_pending = 1'b1;
            arm_rep_valid = db_wr_data[8];
            arm_rep_vec = db_wr_data[7:0];
          end
          default: begin end
        endcase
      end

      // (B) Mid-instruction arming (S_DESC for MOV SS/POP SS, REP for strings).
      if (arm_desc_pending && dut.state_q == 4'd9) begin
        irq = 1'b1;
        int_vec_valid = arm_desc_valid;
        int_vec = arm_desc_vec;
        arm_desc_pending = 1'b0;
        auto_drop = 1'b0;
      end
      if (arm_rep_pending && dut.state_q == 4'd1 &&
          dut.dec.op == xianli32_dec_pkg::OP_STRING) begin
        irq = 1'b1;
        int_vec_valid = arm_rep_valid;
        int_vec = arm_rep_vec;
        arm_rep_pending = 1'b0;
        auto_drop = 1'b0;
        rep_active = 1'b1;
        rep_cycles = 0;
      end

      // (C) Current boundary / accept conditions the DUT will sample at the
      // next posedge.
      at_boundary = (dut.state_q == 4'd0) && !dut.dec_active_q && !dut.dec_start_q;
      accept_ok_now = at_boundary && dut.cr0_q[0] && dut.eflags_q[9] &&
                      !dut.shadow_q && irq && int_vec_valid;

      // (D) Deferred expectations from the previous cycle.
      if (expect_ack_next && !int_ack) begin
        mon_bad = mon_bad + 1;
        $display("MON BAD cycle=%0d: boundary accept conditions were met but int_ack did not pulse", cycle);
      end
      if (check_shadow_valid) begin
        if (dut.shadow_q !== check_shadow_exp) begin
          mon_bad = mon_bad + 1;
          $display("MON BAD cycle=%0d: shadow_q=%0d expected=%0d after commit", cycle, dut.shadow_q, check_shadow_exp);
        end
        check_shadow_valid = 1'b0;
      end
      if (check_suppress_valid) begin
        if (!(dut.state_q == 4'd0 && dut.dec_active_q && !dut.shadow_q)) begin
          mon_bad = mon_bad + 1;
          $display("MON BAD cycle=%0d: shadow suppression did not start exactly one instruction fetch (state=%0d active=%0d shadow=%0d)",
                   cycle, dut.state_q, dut.dec_active_q, dut.shadow_q);
        end
        check_suppress_valid = 1'b0;
      end
      if (rep_active && at_boundary && !accept_ok_now) begin
        mon_bad = mon_bad + 1;
        $display("MON BAD cycle=%0d: REP reached a boundary that did not accept (rep_cycles=%0d)", cycle, rep_cycles);
      end

      // (E) int_ack monitor: one-clock pulse, only on a real boundary accept,
      // enters S_INTR with the latched vector, no trace/exc event, no repeat.
      if (int_ack) begin
        ack_cycles = ack_cycles + 1;
        if (prev_ack) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: int_ack high for more than one clock", cycle);
        end
        if (!prev_accept_ok) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: int_ack without a boundary accept on the previous edge", cycle);
        end
        if (!(dut.state_q == 4'd10 && dut.step_q == 3'd0 && dut.intr_sw_q == 1'b0)) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: int_ack not in external S_INTR step0 (state=%0d step=%0d sw=%0d)",
                   cycle, dut.state_q, dut.step_q, dut.intr_sw_q);
        end
        if (dut.shadow_q) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: shadow_q still set on accept", cycle);
        end
        if (trace.valid || exc_trace.valid) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: IRQ acceptance produced a commit trace or exception event", cycle);
        end
        if (dut.pc_q !== dut.intr_ret_q) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: pc_q=%08x != intr_ret_q=%08x", cycle, dut.pc_q, dut.intr_ret_q);
        end
        if (dut.intr_vec_q[7:0] !== prev_vec || dut.intr_vec_q[15:8] !== 8'd0) begin
          ack_bad = ack_bad + 1;
          $display("ACK BAD cycle=%0d: latched vector %04x != driven vector %02x", cycle, dut.intr_vec_q, prev_vec);
        end
        if (!prev_ack) begin
          ack_accepts = ack_accepts + 1;
          ack_vec_log[ack_accepts] = dut.intr_vec_q[7:0];
          ack_ret_log[ack_accepts] = dut.intr_ret_q;
          ack_pc_log[ack_accepts] = dut.pc_q;
          ack_cycle_log[ack_accepts] = cycle;
          if ($test$plusargs("VERBOSE"))
            $display("ACK #%0d cycle=%0d vec=%02x ret_eip=%08x pc=%08x auto_drop=%0d rep_active=%0d",
                     ack_accepts, cycle, dut.intr_vec_q[7:0], dut.intr_ret_q, dut.pc_q, auto_drop, rep_active);
          if (dut.intr_vec_q[7:0] == 8'h20) begin
            h20_hold = 1'b1;
            h20_hold_cycles = 0;
          end
          if (rep_active) begin
            rep_ack_cycles = rep_cycles;
            if (rep_cycles < 50) begin
              ack_bad = ack_bad + 1;
              $display("ACK BAD cycle=%0d: REP request accepted after only %0d cycles", cycle, rep_cycles);
            end
            rep_active = 1'b0;
          end
          if (auto_drop) irq = 1'b0;  // PIC drops line on acknowledge
        end
      end
      if (h20_hold) begin
        if (irq) h20_hold_cycles = h20_hold_cycles + 1;
        else h20_hold = 1'b0;
      end

      // (F) Shadow suppression and commit-trace checks.
      if (at_boundary && dut.shadow_q) begin
        shadow_bnd = shadow_bnd + 1;
        if (dut.cr0_q[0] && dut.eflags_q[9] && irq && int_vec_valid) begin
          // A request was pending under PE=1/IF=1: shadow must suppress it.
          shadow_supp = shadow_supp + 1;
          if (int_ack) begin
            mon_bad = mon_bad + 1;
            $display("MON BAD cycle=%0d: int_ack high at a shadow-suppressed pending boundary", cycle);
          end
          if ($test$plusargs("VERBOSE"))
            $display("SHADOW SUPPRESS pending #%0d cycle=%0d pc=%08x shadow=%0d irq=%0d valid=%0d if=%0d",
                     shadow_supp, cycle, dut.pc_q, dut.shadow_q, irq, int_vec_valid, dut.eflags_q[9]);
        end else if ($test$plusargs("VERBOSE")) begin
          // Benign shadow consumption with no acceptable request pending
          // (mov ss, ax during boot with IF=0 and irq low).
          $display("SHADOW CONSUME benign cycle=%0d pc=%08x pe=%0d if=%0d irq=%0d valid=%0d",
                   cycle, dut.pc_q, dut.cr0_q[0], dut.eflags_q[9], irq, int_vec_valid);
        end
        check_suppress_valid = 1'b1;
      end
      if (trace.valid) begin
        tr_count = tr_count + 1;
        if (trace.instr[7:0] == 8'h9D) begin
          // POPF/POPFD: arms the one-instruction shadow only when IF actually
          // rises 0 -> 1. Old IF is the IF from the previous commit trace.
          if (!last_if && trace.eflags[9]) begin
            setter = 1'b1;
            popf_rise_seen = popf_rise_seen + 1;
          end else begin
            setter = 1'b0;
            if (last_if && trace.eflags[9]) begin
              popf_keep_seen = popf_keep_seen + 1;
              if ($test$plusargs("VERBOSE"))
                $display("POPFD old_if=1 new_if=1 cycle=%0d: must NOT arm shadow", cycle);
            end
          end
        end else if (trace.instr[7:0] == 8'hCF) begin
          // IRETD: arms the shadow only when IF actually rises 0 -> 1.
          if (!last_if && trace.eflags[9]) begin
            setter = 1'b1;
            iret_rise_seen = iret_rise_seen + 1;
          end else begin
            setter = 1'b0;
          end
        end else begin
          setter = (trace.instr[7:0] == 8'hFB) || (trace.instr[7:0] == 8'h17) ||
                   (trace.instr[7:0] == 8'h8E && trace.instr[13:11] == 3'b010);
        end
        if (trace.instr[7:0] == 8'hFB) begin
          sti_seen = sti_seen + 1;
          if (!trace.eflags[9]) begin
            sti_if_bad = sti_if_bad + 1;
            $display("MON BAD cycle=%0d: STI commit trace.eflags IF=0 (%08x)", cycle, trace.eflags);
          end
        end
        last_if = trace.eflags[9];
        if (setter) shadow_setters = shadow_setters + 1;
        check_shadow_valid = 1'b1;
        check_shadow_exp = setter;
        if ($test$plusargs("VERBOSE"))
          $display("TRACE %0d eip=%08x eflags=%08x len=%0d instr=%02x %02x setter=%0d",
                   tr_count, trace.eip, trace.eflags, trace.len, trace.instr[7:0], trace.instr[15:8], setter);
      end
      if (exc_trace.valid) begin
        exc_seen = exc_seen + 1;
        if (exc_seen == 1) begin
          exc1_vec_log = exc_trace.vector;
          exc1_err_log = exc_trace.error_code;
          exc1_haserr_log = exc_trace.has_error;
          exc1_saved_log = exc_trace.saved_eip;
        end
        exc_vec_log = exc_trace.vector;
        exc_err_log = exc_trace.error_code;
        exc_haserr_log = exc_trace.has_error;
        exc_saved_log = exc_trace.saved_eip;
        $display("EXC event #%0d cycle=%0d vec=%0d has_error=%0d error_code=%08x saved_eip=%08x",
                 exc_seen, cycle, exc_trace.vector, exc_trace.has_error, exc_trace.error_code, exc_trace.saved_eip);
      end
      if (rep_active) rep_cycles = rep_cycles + 1;

      // (G) Advance deferred expectation registers.
      prev_ack = int_ack;
      prev_accept_ok = accept_ok_now;
      expect_ack_next = accept_ok_now;
      prev_vec = int_vec;
      if (accept_ok_now) accept_expected = accept_expected + 1;

      // (H) Completion.
      if (dut.state_q == 4'd5) begin
        halt_cycles = halt_cycles + 1;
        if (halt_cycles >= 8) done = 1'b1;
      end
    end

    if (!done) begin
      dbg_reg = DBG_EAX; #1;
      $display("RESULT FAIL: timeout state=%0d traces=%0d exc=%0d cycle=%0d eax=%08x ack_accepts=%0d shadow_supp=%0d",
               dut.state_q, tr_count, exc_seen, cycle, dbg_data, ack_accepts, shadow_supp);
      $fatal(1);
    end
    dbg_reg = DBG_EAX; #1;
    final_eax = dbg_data;
    if (final_eax !== 32'h5A5A1234) begin
      $display("RESULT FAIL: final EAX=%08x (asm check failed) traces=%0d cycles=%0d ack_accepts=%0d shadow_supp=%0d",
               final_eax, tr_count, cycle, ack_accepts, shadow_supp);
      $fatal(1);
    end
    if (ack_bad != 0) begin
      $display("RESULT FAIL: ack_bad=%0d ack_cycles=%0d ack_accepts=%0d", ack_bad, ack_cycles, ack_accepts);
      $fatal(1);
    end
    if (mon_bad != 0) begin
      $display("RESULT FAIL: mon_bad=%0d", mon_bad);
      $fatal(1);
    end
    if (sti_if_bad != 0) begin
      $display("RESULT FAIL: sti_if_bad=%0d", sti_if_bad);
      $fatal(1);
    end
    // Scenario 11 (batch 4A contract 3.3): the external IRQ's bad/null gate
    // fails delivery with ext=1 error code (vector<<3)|2|1 = 0x143. A
    // not-present gate raises #NP(11); IDT[11] is absent in this scenario, so
    // the derived delivery failure upgrades to #DF with error code 0 via IDT[8].
    // Both events save the interrupted boundary next EIP (the ret EIP recorded
    // at the accepted IRQ's ack).
    if (exc_seen != 2) begin
      $display("RESULT FAIL: exception events=%0d expected 2 (#NP(0x143) from bad IRQ gate, then #DF(0) from absent IDT[11])", exc_seen);
      $fatal(1);
    end
    if (exc1_vec_log !== 8'h0B || exc1_haserr_log !== 1'b1 || exc1_err_log !== 32'h00000143) begin
      $display("RESULT FAIL: event #1 vec=%02x has_error=%0d err=%08x expected vec=0b has_error=1 err=00000143 (external IRQ ext=1)",
               exc1_vec_log, exc1_haserr_log, exc1_err_log);
      $fatal(1);
    end
    if (exc1_saved_log !== ack_ret_log[11]) begin
      $display("RESULT FAIL: event #1 saved_eip=%08x != bad-gate IRQ boundary EIP %08x", exc1_saved_log, ack_ret_log[11]);
      $fatal(1);
    end
    if (exc_vec_log !== 8'h08 || exc_haserr_log !== 1'b1 || exc_err_log !== 32'd0) begin
      $display("RESULT FAIL: #DF event vec=%02x has_error=%0d err=%08x expected vec=08 has_error=1 err=0",
               exc_vec_log, exc_haserr_log, exc_err_log);
      $fatal(1);
    end
    if (exc_saved_log !== ack_ret_log[11]) begin
      $display("RESULT FAIL: #DF saved_eip=%08x != bad-gate IRQ boundary EIP %08x", exc_saved_log, ack_ret_log[11]);
      $fatal(1);
    end
    if (ack_accepts != 11 || ack_cycles != 11 || accept_expected != 11) begin
      $display("RESULT FAIL: int_ack accepts=%0d high_cycles=%0d expected_accepts=%0d (expected 11 each)",
               ack_accepts, ack_cycles, accept_expected);
      $fatal(1);
    end
    // 24 legitimate shadow-setting commits: 15 pre-4A (6 STI, 3 MOV SS, 1 POP
    // SS, 5 POPF/POPFD whose IF rose 0->1) plus 9 IRETD whose restored IF rose
    // 0->1 (batch 4A contract: IRETD arms the one-instruction shadow only on an
    // actual IF 0->1 rise). Each has exactly one shadowed boundary; 10 of them
    // have a pending acceptable request (suppression), 14 are benign consumes
    // (the 5 pre-4A consumes plus the 9 IRETD rises, after which irq is low or
    // invalid). IRETDs that keep IF=1 or restore IF=0 do not arm a shadow.
    if (shadow_setters != 24 || shadow_bnd != 24 || shadow_supp != 10 || iret_rise_seen != 9) begin
      $display("RESULT FAIL: shadow setters=%0d boundaries=%0d pending_suppressions=%0d iret_rise=%0d (expected 24/24/10/9)",
               shadow_setters, shadow_bnd, shadow_supp, iret_rise_seen);
      $fatal(1);
    end
    // STI commits: 1 real-mode boot + 5 protected-mode (scenarios 3, 4, 5, 10, 11).
    // POPFD IF-rise commits: boot, scenario 4 setup, scenario 7 setup, scenario 8
    // setup, scenario 9 setup. POPFD with old IF=1 -> new IF=1: scenarios 10, 11.
    if (sti_seen != 6) begin
      $display("RESULT FAIL: STI commits seen=%0d expected 6 (1 real-mode + 5 protected-mode)", sti_seen);
      $fatal(1);
    end
    if (popf_rise_seen != 5 || popf_keep_seen != 2) begin
      $display("RESULT FAIL: POPFD IF-rise commits=%0d (expected 5), POPFD old_if=1 new_if=1 commits=%0d (expected 2)",
               popf_rise_seen, popf_keep_seen);
      $fatal(1);
    end
    if (ack_vec_log[1] !== 8'h20 || ack_vec_log[2] !== 8'h22 ||
        ack_vec_log[3] !== 8'h23 || ack_vec_log[4] !== 8'h23 ||
        ack_vec_log[5] !== 8'h25 || ack_vec_log[6] !== 8'h21 ||
        ack_vec_log[7] !== 8'h26 || ack_vec_log[8] !== 8'h27 ||
        ack_vec_log[9] !== 8'h24 || ack_vec_log[10] !== 8'h24 ||
        ack_vec_log[11] !== 8'h28) begin
      $display("RESULT FAIL: ack vector sequence %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x expected 20 22 23 23 25 21 26 27 24 24 28",
               ack_vec_log[1], ack_vec_log[2], ack_vec_log[3], ack_vec_log[4], ack_vec_log[5],
               ack_vec_log[6], ack_vec_log[7], ack_vec_log[8], ack_vec_log[9], ack_vec_log[10], ack_vec_log[11]);
      $fatal(1);
    end
    if (h20_hold_cycles < 100) begin
      $display("RESULT FAIL: HOLD check too short hold_cycles=%0d", h20_hold_cycles);
      $fatal(1);
    end
    if (rep_ack_cycles < 50) begin
      $display("RESULT FAIL: REP acceptance was not deferred (rep_cycles=%0d)", rep_ack_cycles);
      $fatal(1);
    end
    for (k = 0; k < 200; k = k + 1) begin
      rep_word = {mem[20'h90000 + k*4 + 3], mem[20'h90000 + k*4 + 2],
                  mem[20'h90000 + k*4 + 1], mem[20'h90000 + k*4]};
      if (rep_word !== 32'hA5A5F00D) begin
        $display("RESULT FAIL: REP buffer word %0d = %08x expected A5A5F00D", k, rep_word);
        $fatal(1);
      end
    end

    $display("RESULT PASS: xianli32_core external IRQ + shadow selftest, final EAX=%08x, traces=%0d, cycles=%0d, exc_events=%0d",
             final_eax, tr_count, cycle, exc_seen);
    $display("  int_ack: accepts=%0d high_cycles=%0d expected_accepts=%0d bad=%0d hold_cycles_after_ack_vec20=%0d",
             ack_accepts, ack_cycles, accept_expected, ack_bad, h20_hold_cycles);
    $display("  ack sequence: #1 vec=%02x ret=%08x | #2 vec=%02x ret=%08x | #3 vec=%02x ret=%08x | #4 vec=%02x ret=%08x | #5 vec=%02x ret=%08x",
             ack_vec_log[1], ack_ret_log[1], ack_vec_log[2], ack_ret_log[2], ack_vec_log[3], ack_ret_log[3],
             ack_vec_log[4], ack_ret_log[4], ack_vec_log[5], ack_ret_log[5]);
    $display("  ack sequence: #6 vec=%02x ret=%08x | #7 vec=%02x ret=%08x | #8 vec=%02x ret=%08x | #9 vec=%02x ret=%08x | #10 vec=%02x ret=%08x | #11 vec=%02x ret=%08x",
             ack_vec_log[6], ack_ret_log[6], ack_vec_log[7], ack_ret_log[7], ack_vec_log[8], ack_ret_log[8],
             ack_vec_log[9], ack_ret_log[9], ack_vec_log[10], ack_ret_log[10], ack_vec_log[11], ack_ret_log[11]);
    $display("  shadow: setters=%0d shadow_boundaries=%0d pending_suppressions=%0d benign_consumes=%0d STI_commits=%0d POPFD_IF_rise=%0d POPFD_oldIF1_keep=%0d REP_ack_cycles=%0d (deferred over all 200 iterations)",
             shadow_setters, shadow_bnd, shadow_supp, shadow_bnd - shadow_supp, sti_seen, popf_rise_seen, popf_keep_seen, rep_ack_cycles);
    $display("  DF upgrade: #DF event #1 vec=%02x has_error=%0d err=%08x saved_eip=%08x (== ack #11 ret_eip) after bad-gate vec=%02x; h_df IRETD resumed main at s11_bad_gate, h_count unchanged",
             exc_vec_log, exc_haserr_log, exc_err_log, exc_saved_log, ack_vec_log[11]);
    $display("  handler checks in asm: IF0 hold + frame + IRETD, STI shadow, STI;CLI, MOV SS/POP SS shadow, POPFD IF-rise shadow, POPFD old IF=1 no-shadow, REP ret EIP, trap-gate IF/TF/NT, nested IRQ in handler, valid=0/irq=0 no-accept, bad-gate IRQ -> #DF -> IRETD");
    $finish;
  end
endmodule
