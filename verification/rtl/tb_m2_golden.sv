// tb_m2_golden.sv -- independent M2 golden runner for the real xianli32_core.
// Loads a 64 KiB golden ROM image at the low-20-bit alias of linear
// 0xFFFF0000 (memory index 0xF0000). The image embeds the reset vector at
// its last 16 bytes, exactly as m2_ref's ROM at linear 0xFFFF0000.
// Prints commit/exception trace lines and final debug/RAM snapshots for
// verification/tools/run_m2_rtl.py. It checks nothing itself and never writes
// expected values into the DUT. ASCII only.
`timescale 1ns/1ps
module tb_m2_golden;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic io_ready;
  logic io_pending = 1'b0;
  logic io_done_q = 1'b0;
  logic [31:0] io_rdata_q = 32'd0;
  logic [31:0] io_pending_rdata = 32'd0;
  // Tiny deterministic port-I/O slave. Fixed read ports model external
  // devices; 0x0090 and 0x0190 are 32-bit scratch latches updated by OUT.
  logic [31:0] io_scratch0 = 32'h11223344;
  logic [31:0] io_scratch1 = 32'hAABBCCDD;
  integer ioidx = 0;
  logic [31:0] iordata_tmp;
  logic [31:0] io_mask_tmp;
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
    .io_req_o(io_req), .io_req_ready_i(io_ready), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  // Flat 1 MiB byte memory. Low 20 address bits alias the reset line.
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

  // Port I/O slave: accept when io_ready, pulse done one cycle later. This
  // deliberately inserts wait states so valid/ready/done handshaking is
  // exercised instead of assuming zero-wait I/O. ASCII logging format matches
  // verification/tools/run_m2_rtl.py.
  always_comb begin
    io_ready = !io_pending;
    io_rsp = '0;
    io_rsp.done = io_done_q;
    io_rsp.rdata = io_rdata_q;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      io_pending <= 1'b0;
      io_done_q <= 1'b0;
      io_rdata_q <= 32'd0;
      io_pending_rdata <= 32'd0;
      io_scratch0 <= 32'h11223344;
      io_scratch1 <= 32'hAABBCCDD;
      ioidx <= 0;
    end else begin
      io_done_q <= 1'b0;
      if (io_pending) begin
        io_rdata_q <= io_pending_rdata;
        io_done_q <= 1'b1;
        io_pending <= 1'b0;
      end else if (io_req.valid && io_ready) begin
        iordata_tmp = 32'hEEEEEEEE;
        case (io_req.addr)
          16'h0081: iordata_tmp = 32'hA1B2C3D4;
          16'h0181: iordata_tmp = 32'h5E6F7788;
          16'h00FF: iordata_tmp = 32'hFFEEDDCC;
          16'h1234: iordata_tmp = 32'h89ABCDEF;
          16'h0090: iordata_tmp = io_scratch0;
          16'h0190: iordata_tmp = io_scratch1;
          default:  iordata_tmp = 32'hEEEEEEEE;
        endcase
        io_mask_tmp = (io_req.size == 2'd0) ? 32'h000000FF :
                      (io_req.size == 2'd1) ? 32'h0000FFFF : 32'hFFFFFFFF;
        iordata_tmp = iordata_tmp & io_mask_tmp;
        if (io_req.write) begin
          $display("IO %0d OUT addr=%08x size=%0d wdata=%08x", ioidx,
                   16'(io_req.addr), io_req.size, io_req.wdata);
          if (io_req.addr == 16'h0090) begin
            if (io_req.size == 2'd0) io_scratch0 <= {io_scratch0[31:8], io_req.wdata[7:0]};
            else if (io_req.size == 2'd1) io_scratch0 <= {io_scratch0[31:16], io_req.wdata[15:0]};
            else io_scratch0 <= io_req.wdata;
          end else if (io_req.addr == 16'h0190) begin
            if (io_req.size == 2'd0) io_scratch1 <= {io_scratch1[31:8], io_req.wdata[7:0]};
            else if (io_req.size == 2'd1) io_scratch1 <= {io_scratch1[31:16], io_req.wdata[15:0]};
            else io_scratch1 <= io_req.wdata;
          end
        end else begin
          $display("IO %0d IN addr=%08x size=%0d rdata=%08x", ioidx,
                   16'(io_req.addr), io_req.size, iordata_tmp);
          io_pending_rdata <= iordata_tmp;
        end
        io_pending <= 1'b1;
        ioidx <= ioidx + 1;
      end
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
      if (exc_trace.valid)
        exc_seen <= exc_seen + 1;
      if (trace.valid || exc_trace.valid) begin
        if (evseq >= max_events)
          overflow <= 1'b1;
        if (trace.valid && evseq < max_events) begin
          $write("T %0d %08x ", evseq, trace.eip);
          for (bi = 0; bi < 15; bi = bi + 1)
            if (bi < trace.len) $write("%02x", trace.instr[bi*8 +: 8]);
          $write(" %0d", trace.len);
          for (gi = 0; gi < 8; gi = gi + 1)
            $write(" %08x", trace.gpr[gi*32 +: 32]);
          $write(" %08x %08x %08x %08x %08x %08x %0d %0d\n",
                 trace.eflags, trace.cr0, trace.cr2, trace.cr3,
                 trace.cs_base, trace.ss_base, trace.rep, trace.iter_last);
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
  integer max_cycles = 2000000;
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
    if (!$value$plusargs("CYCLES=%d", max_cycles)) max_cycles = 2000000;
    if (!$value$plusargs("MAX_EVENTS=%d", max_events)) max_events = 2000;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh(hexpath, mem);
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    for (k = 0; k < max_cycles; k = k + 1) begin
      @(posedge clk);
      #1;
      if (halted || overflow) k = max_cycles;
    end
    repeat (2) @(posedge clk);
    #1;
    if (overflow) begin
      $display("FINAL halted=%0d timeout=0 overflow=1 cycles=%0d exc_seen=%0d traces=%0d", halted, cycles, exc_seen, evseq);
    end else if (!halted) begin
      $display("FINAL halted=0 timeout=1 overflow=0 cycles=%0d exc_seen=%0d traces=%0d", cycles, exc_seen, evseq);
    end else begin
      for (r = 0; r < 28; r = r + 1) begin
        dbg_reg = r[5:0];
        #1;
        dbgval[r] = dbg_data;
        $display("D %0d %08x", r, dbg_data);
      end
      dump_ram(20'h01000, 256);
      dump_ram(20'h07E00, 768);
      $display("FINAL halted=1 timeout=0 overflow=0 cycles=%0d exc_seen=%0d traces=%0d", cycles, exc_seen, evseq);
    end
    $finish;
  end
endmodule
