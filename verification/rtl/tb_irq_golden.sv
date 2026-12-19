// tb_irq_golden.sv -- black-box external-IRQ slice-A harness.
// Contains no architectural expected values. A tiny level-sensitive source is
// armed by a 32-bit store to magic RAM address 0x001F00 (low byte = vector);
// it stays high until int_ack_o. Ack pulses and their observed vector are
// logged as A lines for the independent runner to compare with irq_ref acks.
`timescale 1ns/1ps
module tb_irq_golden;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t io_req;
  xianli32_io_rsp_t io_rsp;
  logic int_ack, halted;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg = 6'd0;
  logic [31:0] dbg_data;

  logic irq_pending;
  logic [7:0] irq_vec;
  logic prev_ack;
  integer ack_seen;
  integer ack_errors;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b1), .io_rsp_i(io_rsp),
    .irq_i(irq_pending), .int_vec_valid_i(irq_pending), .int_vec_i(irq_vec),
    .nmi_i(1'b0), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  // 1 MiB flat RAM, low-20-bit alias identical to tb_pm_golden.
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

  // Level-sensitive external request source plus ack observer.
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      irq_pending <= 1'b0;
      irq_vec <= 8'h00;
      prev_ack <= 1'b0;
      ack_seen <= 0;
      ack_errors <= 0;
    end else begin
      if (dmem_req.valid && dmem_req.write && dmem_req.addr[19:0] == 20'h01F00) begin
        irq_pending <= 1'b1;
        irq_vec <= dmem_req.wdata[7:0];
      end
      if (int_ack) begin
        $write("A %0d %0d\n", ack_seen + 1, irq_vec);
        ack_seen <= ack_seen + 1;
        if (prev_ack) ack_errors <= ack_errors + 1;
        irq_pending <= 1'b0;
      end
      prev_ack <= int_ack;
    end
  end

  integer evseq = 0;
  integer exc_seen = 0;
  integer cycles = 0;
  integer max_events = 2000;
  logic overflow = 1'b0;
  integer bi, gi;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      evseq <= 0;
      exc_seen <= 0;
      cycles <= 0;
      overflow <= 1'b0;
    end else begin
      cycles <= cycles + 1;
      if (exc_trace.valid) exc_seen <= exc_seen + 1;
      if (trace.valid || exc_trace.valid) begin
        if (evseq >= max_events) overflow <= 1'b1;
        if (trace.valid && evseq < max_events) begin
          $write("T %0d %08x ", evseq, trace.eip);
          for (bi = 0; bi < 15; bi = bi + 1)
            if (bi < trace.len) $write("%02x", trace.instr[bi*8 +: 8]);
          $write(" %0d", trace.len);
          for (gi = 0; gi < 8; gi = gi + 1)
            $write(" %08x", trace.gpr[gi*32 +: 32]);
          $write(" %08x %08x %08x %08x %08x %08x %0d %0d %04x %04x %04x %04x %04x %04x\n",
                 trace.eflags, trace.cr0, trace.cr2, trace.cr3,
                 trace.cs_base, trace.ss_base, trace.rep, trace.iter_last,
                 trace.seg_sel[15:0], trace.seg_sel[31:16], trace.seg_sel[47:32],
                 trace.seg_sel[63:48], trace.seg_sel[79:64], trace.seg_sel[95:80]);
        end
        if (exc_trace.valid && evseq < max_events) begin
          $write("E %0d %0d %08x %0d %08x\n", evseq, exc_trace.vector,
                 exc_trace.error_code, exc_trace.has_error, exc_trace.saved_eip);
        end
        evseq <= evseq + 1;
      end
    end
  end

  string hexpath;
  integer k, r;
  integer max_cycles = 3000000;
  logic [31:0] dbgval [0:27];

  task automatic dump_ram(input integer base, input integer length);
    integer j;
    begin
      $write("M %04x %0d ", base, length);
      for (j = 0; j < length; j = j + 1)
        $write("%02x", mem[base + j]);
      $write("\n");
    end
  endtask

  initial begin
    if (!$value$plusargs("HEX=%s", hexpath)) begin
      $display("FATAL no +HEX=<hex file>");
      $finish;
    end
    if (!$value$plusargs("CYCLES=%d", max_cycles)) max_cycles = 3000000;
    if (!$value$plusargs("MAX_EVENTS=%d", max_events)) max_events = 2000;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh(hexpath, mem);
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    for (k = 0; k < max_cycles; k = k + 1) begin
      @(posedge clk);
      #1;
      // Ignore the transient S_EXC halted pulse; HLT is a completed stop.
      if (overflow || (halted && !exc_trace.valid)) k = max_cycles;
    end
    repeat (2) @(posedge clk);
    #1;
    if (overflow) begin
      $display("FINAL halted=%0d timeout=0 overflow=1 cycles=%0d exc_seen=%0d traces=%0d acks=%0d ack_errors=%0d", halted, cycles, exc_seen, evseq, ack_seen, ack_errors);
    end else if (!halted) begin
      $display("FINAL halted=0 timeout=1 overflow=0 cycles=%0d exc_seen=%0d traces=%0d acks=%0d ack_errors=%0d", cycles, exc_seen, evseq, ack_seen, ack_errors);
    end else begin
      for (r = 0; r < 28; r = r + 1) begin
        dbg_reg = r[5:0];
        #1;
        dbgval[r] = dbg_data;
        $display("D %0d %08x", r, dbg_data);
      end
      // Generous observation windows; runner checks only golden regions.
      dump_ram(20'h01200, 128);
      dump_ram(20'h01300, 64);
      dump_ram(20'h01F00, 4);
      $display("FINAL halted=1 timeout=0 overflow=0 cycles=%0d exc_seen=%0d traces=%0d acks=%0d ack_errors=%0d", cycles, exc_seen, evseq, ack_seen, ack_errors);
    end
    $finish;
  end
endmodule
