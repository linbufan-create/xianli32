// tb_xianli32_s4a.sv -- directed self-test for WAKEABLE_HLT and shadow timing.
// Loads build/s4a_smoke.hex at physical 0x1000. A tiny TB doorbell at
// 0xF0000 injects a maskable IRQ (vector 0x20) at explicit points. This is a
// focused self-test, not the independent full-core oracle.
// ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic irq = 1'b0, int_vec_valid = 1'b0, int_vec = 8'h00;
  logic nmi = 1'b0, int_ack;
  logic [7:0] int_vec_bus = 8'h00;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg = 6'd0;
  logic [31:0] dbg_data;
  logic halted;
  logic [15:0] tlb_valid;
  logic tlb_pend_valid;
  logic wakeable_hlt;
  logic sleeping;

  xianli32_core #(.TRACE_LEVEL(TRACE_COMPACT), .WAKEABLE_HLT(1'b1)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b0), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec_bus),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted),
    .tlb_valid_o(tlb_valid), .tlb_pend_valid_o(tlb_pend_valid),
    .wakeable_hlt_o(wakeable_hlt), .sleeping_o(sleeping)
  );

  always #5 clk = ~clk;

  // Flat 1 MiB RAM. Physical imem lines are 16-byte aligned; the final dmem
  // read/write bytes use the translated 32-bit physical address low bits.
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
  logic [31:0] wbase;
  always_comb begin
    dmem_rsp = '0;
    dmem_rsp.valid = dmem_req.valid;
    ridx = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          dmem_rsp.rdata[ridx*8 +: 8] = mem[wbase[19:0] + bk[19:0]];
        ridx = ridx + 1;
      end
    end
  end

  // Doorbell capture: writes to 0xF0000..0xF000F never reach RAM.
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

  // TB stimulus/monitor state. CMD_REQ=0x20 raises IRQ now; CMD_RELEASE=0x100
  // drops it; CMD_ARM_DESC=0x420 raises IRQ when the core enters S_DESC (9).
  logic auto_drop = 1'b0;
  logic arm_desc = 1'b0;
  logic prev_ack = 1'b0;
  integer cycle = 0;
  integer ack_count = 0;
  integer ack_bad = 0;
  integer auto_raises = 0;
  integer sleep_seen = 0;
  integer sleep_idle_cycles = 0;
  integer sleep_halt_overlap = 0;
  integer parked_cycles = 0;
  integer wake_cycles = 0;
  integer ack_cycle_log [1:8];
  logic [31:0] ack_pc_log [1:8];
  logic [31:0] ack_ret_log [1:8];
  logic [7:0] ack_vec_log [1:8];
  integer last_trace_count = 0;
  logic [31:0] last_trace_eip = 0;
  logic [31:0] last_trace_insn = 0;
  integer k;
  logic done;

  initial begin
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh("build/s4a_smoke.hex", mem);
    // Reset trampoline: far jump 0000:1000.
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    done = 1'b0;
    for (k = 0; k < 300000 && !done; k = k + 1) begin
      @(posedge clk);
      #1;
      cycle = cycle + 1;

      // (A) Doorbell commands.
      if (db_wr_en) begin
        db_wr_en = 1'b0;
        if (db_wr_addr[11:0] == 12'h000) begin
          if (db_wr_data == 32'h0000_0020) begin
            irq = 1'b1;
            int_vec_valid = 1'b1;
            int_vec_bus = 8'h20;
            auto_drop = 1'b1;
          end else if (db_wr_data == 32'h0000_0100) begin
            irq = 1'b0;
            int_vec_valid = 1'b0;
            auto_drop = 1'b0;
          end else if (db_wr_data == 32'h0000_0420) begin
            arm_desc = 1'b1;
          end
        end
      end

      // (B) Arm an IRQ during MOV SS / POP SS descriptor microcode.
      if (arm_desc && dut.state_q == 4'd9) begin
        irq = 1'b1;
        int_vec_valid = 1'b1;
        int_vec_bus = 8'h20;
        auto_drop = 1'b1;
        arm_desc = 1'b0;
      end

      // (C) Basic observability invariants.
      if (wakeable_hlt !== 1'b1) begin
        $display("  MON bad wakeable_hlt=%b at cycle %0d", wakeable_hlt, cycle);
        ack_bad = ack_bad + 1;
      end
      if (sleeping && halted) begin
        sleep_halt_overlap = sleep_halt_overlap + 1;
      end
      if (sleeping) begin
        sleep_seen = sleep_seen + 1;
        sleep_idle_cycles = sleep_idle_cycles + 1;
        // A real no-pending sleep: after 8 idle cycles TB raises IRQ.
        if (!irq && sleep_idle_cycles >= 8) begin
          irq = 1'b1;
          int_vec_valid = 1'b1;
          int_vec_bus = 8'h20;
          auto_drop = 1'b1;
          wake_cycles = sleep_idle_cycles;
          auto_raises = auto_raises + 1;
          $display("  INFO cycle %0d auto-wake IRQ after %0d sleeping cycles", cycle, sleep_idle_cycles);
        end
      end else begin
        sleep_idle_cycles = 0;
      end

      // (D) int_ack must be a single-cycle pulse; model a PIC that drops the
      // request once the interrupt is acknowledged.
      if (int_ack) begin
        if (prev_ack) ack_bad = ack_bad + 1;
        ack_count = ack_count + 1;
        if (ack_count <= 8) begin
          ack_cycle_log[ack_count] = cycle;
          ack_pc_log[ack_count] = dut.exc_saved_eip_q;
          ack_vec_log[ack_count] = dut.intr_vec_q;
        end
        $display("  INFO cycle %0d ack #%0d vec=0x%02x saved_eip=0x%08x state_before=%0d sleeping=%b",
                 cycle, ack_count, dut.intr_vec_q, dut.exc_saved_eip_q, dut.state_q, sleeping);
        if (auto_drop) begin
          irq = 1'b0;
          int_vec_valid = 1'b0;
          auto_drop = 1'b0;
        end
      end
      prev_ack = int_ack;

      // (E) Parked terminal HLT: halted=1, sleeping=0 with IRQ still high.
      if (halted && !sleeping) parked_cycles = parked_cycles + 1;
      else parked_cycles = 0;

      if (trace.valid) begin
        last_trace_count = last_trace_count + 1;
        last_trace_eip = trace.eip;
        last_trace_insn = trace.instr;
      end

      if (ack_count == 6 && parked_cycles >= 32) done = 1'b1;
    end

    $display("RESULT SUMMARY: cycles=%0d acks=%0d auto_raises=%0d sleep_seen=%0d parked=%0d ack_bad=%0d sleep_halt_overlap=%0d irq=%b vec_valid=%b halted=%b sleeping=%b traces=%0d",
             cycle, ack_count, auto_raises, sleep_seen, parked_cycles, ack_bad, sleep_halt_overlap, irq, int_vec_valid, halted, sleeping, last_trace_count);
    $display("  last trace: eip=0x%08x instr=0x%08x", last_trace_eip, last_trace_insn);
    if (done && ack_count == 6 && auto_raises == 2 && sleep_seen > 0 &&
        ack_bad == 0 && sleep_halt_overlap == 0 && irq && int_vec_valid &&
        halted && !sleeping) begin
      $display("RESULT PASS: S4a wakeable HLT shadow/sleep/wake/park directed test");
      $finish;
    end else begin
      $display("RESULT FAIL: S4a directed monitor mismatch");
      $fatal(1, "S4A SELFTEST FAIL");
    end
  end
endmodule
