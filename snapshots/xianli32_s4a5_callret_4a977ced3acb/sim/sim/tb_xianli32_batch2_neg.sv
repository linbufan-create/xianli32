// tb_xianli32_batch2_neg.sv -- negative / fault-ordering bench for ISA gap
// batch 2. Loads build/c190_batch2/batch2_neg.hex at physical 0x1000 and
// boots through the reset far jump. Memory is 1 MiB (stack at 0x80000).
// Any I/O request is counted and answered with zero; the test contains no
// architecturally executed IN/OUT, so the expected count is exactly 0.
// Expected: EAX=0x600DB002, HLT, 66 exceptions taken (illegal LOCK and
// CMPXCHG8B encodings, LSS/LFS/LGS and INS/OUTS faults, segment-register
// and selector error-code cases including the D3 RPL/TI masking checks).
`timescale 1ns/1ps
module tb_xianli32_batch2_neg;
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
    .io_req_o(io_req), .io_req_ready_i(1'b1), .io_rsp_i(io_rsp),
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

  // I/O sink: every accepted request increments io_handshakes. No data.
  logic io_served = 1'b0;
  integer io_handshakes = 0;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      io_rsp <= '0;
      io_served <= 1'b0;
      io_handshakes <= 0;
    end else begin
      if (io_req.valid && !io_served) begin
        io_served <= 1'b1;
        io_rsp.done <= 1'b1;
        io_rsp.rdata <= 32'd0;
        io_handshakes <= io_handshakes + 1;
        $display("UNEXPECTED IO REQUEST write=%0d addr=%04x size=%0d wdata=%08x",
                 io_req.write, io_req.addr, io_req.size, io_req.wdata);
      end else begin
        io_rsp.done <= 1'b0;
        if (!io_req.valid) io_served <= 1'b0;
      end
    end
  end

  integer tr_count = 0;
  integer exc_seen = 0;
  logic [31:0] last_eip = 32'd0;
  logic [31:0] last_exc_eip = 32'd0;
  logic [7:0] last_exc_vec = 8'd0;
  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (trace.valid) begin
        if ($test$plusargs("VERBOSE"))
          $display("TRACE %0d eip=%08x eax=%08x ecx=%08x edx=%08x ebx=%08x esp=%08x ebp=%08x esi=%08x edi=%08x eflags=%08x",
                   tr_count, trace.eip, trace.gpr[31:0], trace.gpr[63:32],
                   trace.gpr[95:64], trace.gpr[127:96],
                   trace.gpr[159:128], trace.gpr[191:160],
                   trace.gpr[223:192], trace.gpr[255:224], trace.eflags);
        tr_count <= tr_count + 1;
        last_eip <= trace.eip;
      end
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        last_exc_eip <= exc_trace.saved_eip;
        last_exc_vec <= exc_trace.vector;
        if ($test$plusargs("VERBOSE"))
          $display("EXCEPTION #%0d vector=%0d saved_eip=%08x", exc_seen + 1, exc_trace.vector, exc_trace.saved_eip);
      end
    end
  end

  integer k;
  logic [31:0] final_eax;
  logic finished;
  initial begin
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh("build/c190_batch2/batch2_neg.hex", mem);
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    dbg_reg = DBG_EAX;
    finished = 1'b0;
    for (k = 0; k < 4000000; k = k + 1) begin
      @(posedge clk);
      #1;
      if ((dbg_data == 32'h600DB002) || (dbg_data[31:16] == 16'hBAD1)) begin
        finished = 1'b1;
        k = 4000000;
      end
    end
    repeat (4) @(posedge clk);
    #1;
    if (!finished) begin
      $display("RESULT FAIL: timeout traces=%0d last_eip=%08x exceptions=%0d last_vec=%0d last_exc_eip=%08x",
               tr_count, last_eip, exc_seen, last_exc_vec, last_exc_eip);
      $fatal(1);
    end
    final_eax = dbg_data;
    if (final_eax !== 32'h600DB002) begin
      $display("RESULT FAIL: final EAX=%08x traces=%0d exceptions=%0d last_exc_vec=%0d last_exc_eip=%08x",
               final_eax, tr_count, exc_seen, last_exc_vec, last_exc_eip);
      $fatal(1);
    end
    if (exc_seen != 66) begin
      $display("RESULT FAIL: exception count got=%0d exp=66", exc_seen);
      $fatal(1);
    end
    if (io_handshakes != 0) begin
      $display("RESULT FAIL: unexpected I/O handshakes=%0d", io_handshakes);
      $fatal(1);
    end
    $display("RESULT PASS: xianli32_core batch2 negative tests, %0d committed instructions, final EAX=%08x, exceptions=%0d, io_handshakes=%0d",
             tr_count, final_eax, exc_seen, io_handshakes);
    $finish;
  end
endmodule
