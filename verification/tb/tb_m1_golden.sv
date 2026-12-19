// ASCII only. Independent M1 golden-image harness for xianli32_core.
// Loads a 64 KiB ROM image (verification/build/m1/*.bin converted to byte hex)
// at linear FFFF0000..FFFFFFFF. Data RAM is a flat 1 MiB byte array addressed
// by linear[19:0]; the M1 golden tests only touch low RAM below 0x8100.
// Emits machine-readable TRACE / EXC / RAM / STOP lines for
// verification/tools/run_m1_golden.py. Does not modify RTL or the designer TB.
module tb_m1_golden;
  import xianli32_pkg::*;

  logic clk;
  logic rst_n;
  xianli32_imem_req_t imem_req;
  logic imem_req_ready;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  logic dmem_req_ready;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t io_req;
  logic io_req_ready;
  xianli32_io_rsp_t io_rsp;
  logic irq;
  logic int_vec_valid;
  logic [7:0] int_vec;
  logic nmi;
  logic int_ack;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg;
  logic [31:0] dbg_data;
  logic halted;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(imem_req_ready), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(dmem_req_ready), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(io_req_ready), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  assign imem_req_ready = 1'b1;
  assign dmem_req_ready = 1'b1;
  assign io_req_ready = 1'b1;
  assign io_rsp = '0;
  assign irq = 1'b0;
  assign int_vec_valid = 1'b0;
  assign int_vec = 8'h00;
  assign nmi = 1'b0;
  assign dbg_reg = DBG_EAX;

  logic [7:0] rom [0:65535];
  logic [7:0] mem [0:1048575];
  logic [7:0] img [0:65535];
  string img_path;
  integer i;
  integer committed;
  integer exc_seen;
  integer seq;
  integer exc_window;

  always #5 clk = ~clk;

  // Instruction fetch: reset/ROM linear addresses read the image; anything
  // else aliases the low 1 MiB data array.
  integer ridx;
  integer rbase;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    imem_rsp.err = 1'b0;
    if (imem_req.addr >= 32'hFFFF0000) begin
      rbase = {imem_req.addr[15:4], 4'b0000};
      for (ridx = 0; ridx < 16; ridx = ridx + 1)
        imem_rsp.data[ridx*8 +: 8] = rom[(rbase + ridx) & 16'hFFFF];
    end else begin
      rbase = {imem_req.addr[19:4], 4'b0000};
      for (ridx = 0; ridx < 16; ridx = ridx + 1)
        imem_rsp.data[ridx*8 +: 8] = mem[(rbase + ridx) & 20'hFFFFF];
    end
  end

  // Byte-lane data RAM, packed read response as in the package contract.
  integer bk;
  integer ridx_d;
  integer widx_d;
  logic [19:0] wbase;
  always_comb begin
    dmem_rsp = '0;
    dmem_rsp.valid = dmem_req.valid;
    dmem_rsp.err = 1'b0;
    ridx_d = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          dmem_rsp.rdata[ridx_d*8 +: 8] = mem[wbase + bk[19:0]];
        ridx_d = ridx_d + 1;
      end
    end
  end

  integer wbk;
  always_ff @(posedge clk) begin
    if (rst_n && dmem_req.valid && dmem_req.write) begin
      widx_d = 0;
      for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
        if (dmem_req.be[wbk]) begin
          mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx_d));
          widx_d = widx_d + 1;
        end
      end
    end
  end

  // Event monitor. seq/committed/exc_seen are also sampled by the initial block.
  integer bi;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      seq <= 0;
      committed <= 0;
      exc_seen <= 0;
      exc_window <= 0;
    end else begin
      if (trace.valid) begin
        $write("TRACE seq=%0d eip=%08x len=%0d instr=%030x gpr=", seq, trace.eip, trace.len, trace.instr);
        for (bi = 0; bi < 8; bi = bi + 1)
          $write("%08x%s", trace.gpr[bi*32 +: 32], (bi == 7) ? " " : ",");
        $display("eflags=%08x cr0=%08x cr2=%08x cr3=%08x cs_base=%08x ss_base=%08x",
                 trace.eflags, trace.cr0, trace.cr2, trace.cr3, trace.cs_base, trace.ss_base);
        seq <= seq + 1;
        committed <= committed + 1;
      end
      if (exc_trace.valid) begin
        $display("EXC seq=%0d vector=%0d error_code=%08x has_error=%0d saved_eip=%08x",
                 seq, exc_trace.vector, exc_trace.error_code, exc_trace.has_error, exc_trace.saved_eip);
        seq <= seq + 1;
        exc_seen <= exc_seen + 1;
        exc_window <= 32;
      end else if (exc_window > 0) begin
        exc_window <= exc_window - 1;
      end
    end
  end

  integer k;
  integer stop_reason;
  initial begin
    clk = 1'b0;
    rst_n = 1'b0;
    if (!$value$plusargs("IMAGE=%s", img_path)) begin
      $display("FATAL no +IMAGE=<hex> supplied");
      $finish;
    end
    for (k = 0; k < 65536; k = k + 1) img[k] = 8'h00;
    $readmemh(img_path, img);
    for (k = 0; k < 65536; k = k + 1) rom[k] = img[k];
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    repeat (6) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;
    stop_reason = 4;
    for (k = 0; k < 200000; k = k + 1) begin
      @(posedge clk);
      #1;
      if (halted) begin
        stop_reason = 0;
        k = 200000;
      end else if ((exc_seen > 0) && (exc_window == 0)) begin
        stop_reason = 1;
        k = 200000;
      end
    end
    repeat (4) @(posedge clk);
    #1;
    if (halted && stop_reason == 4) stop_reason = 0;
    $display("STOP halted=%0d reason=%0d committed=%0d exc_seen=%0d seq=%0d",
             halted, stop_reason, committed, exc_seen, seq);
    $write("RAM addr=00001000 len=00000100 hex=");
    for (k = 0; k < 256; k = k + 1) $write("%02x", mem[20'h01000 + k]);
    $write("\n");
    $write("RAM addr=00007e00 len=00000300 hex=");
    for (k = 0; k < 768; k = k + 1) $write("%02x", mem[20'h07e00 + k]);
    $write("\n");
    $finish;
  end
endmodule
