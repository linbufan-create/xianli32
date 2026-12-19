// tb_xianli32_batch2_selftest.sv -- directed self-test bench for ISA gap
// batch 2. Loads build/c190_batch2/batch2.hex at physical 0x1000, boots
// through the reset far jump, provides a byte-addressable 64K I/O device
// (port address = byte index, little-endian, size 0/1/2 = 1/2/4 bytes),
// and checks the success signature in EAX, zero exceptions, the I/O data
// written by OUTS and the exact I/O transaction counts.
`timescale 1ns/1ps
module tb_xianli32_batch2_selftest;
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
      if (dmem_req.size == 2'd3) begin
        // Single-transaction atomic 64-bit write: both dwords commit on
        // this one clock edge (addr[2:0]==0, be==4'hF, wdata/wdata_hi).
        for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
          mem[{dmem_req.addr[19:3], 3'b000} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * wbk));
          mem[{dmem_req.addr[19:3], 3'b000} + wbk[19:0] + 20'd4] <= 8'(dmem_req.wdata_hi >> (8 * wbk));
        end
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

  // ------------------------------------------------------------------
  // Byte-addressable I/O device (64K bytes). Port address selects bytes,
  // size 0/1/2 selects 1/2/4 bytes, little-endian.
  // ------------------------------------------------------------------
  logic [7:0] io_mem [0:65535];
  logic io_served = 1'b0;
  integer io_write_count = 0;
  integer io_read_count = 0;
  logic [15:0] wlog_addr [0:63];
  logic [31:0] wlog_data [0:63];
  logic [1:0]  wlog_size [0:63];
  logic [2:0]  io_fifo = 3'd0;
  integer io_n, io_j;
  logic [15:0] io_a;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      io_rsp <= '0;
      io_served <= 1'b0;
      io_write_count <= 0;
      io_read_count <= 0;
    end else begin
      if (io_req.valid && !io_served) begin
        io_served <= 1'b1;
        io_rsp.done <= 1'b1;
        io_rsp.rdata <= 32'd0;
        io_a = io_req.addr;
        io_n = (io_req.size == 2'd0) ? 1 : ((io_req.size == 2'd1) ? 2 : 4);
        if (io_req.write) begin
          if (io_write_count < 64) begin
            wlog_addr[io_write_count[5:0]] <= io_req.addr;
            wlog_data[io_write_count[5:0]] <= io_req.wdata;
            wlog_size[io_write_count[5:0]] <= io_req.size;
          end
          io_write_count <= io_write_count + 1;
          for (io_j = 0; io_j < 4; io_j = io_j + 1) begin
            if (io_j < io_n)
              io_mem[io_a + io_j[15:0]] <= 8'(io_req.wdata >> (8 * io_j));
          end
        end else begin
          io_read_count <= io_read_count + 1;
          if ((io_a == 16'h0280) && (io_req.size == 2'd0)) begin
            // Streaming byte port: consecutive reads return 0x90..0x97 and
            // then repeat. Used to verify INS stores each read in order.
            io_rsp.rdata[7:0] <= 8'h90 + {5'd0, io_fifo};
            io_fifo <= io_fifo + 3'd1;
          end else begin
            for (io_j = 0; io_j < 4; io_j = io_j + 1) begin
              if (io_j < io_n)
                io_rsp.rdata[io_j*8 +: 8] <= io_mem[io_a + io_j[15:0]];
            end
          end
        end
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
        $display("EXCEPTION vector=%0d saved_eip=%08x", exc_trace.vector, exc_trace.saved_eip);
      end
    end
  end

  integer k;
  integer errs = 0;
  logic [31:0] final_eax;
  task automatic chk_io(input [15:0] a, input [7:0] exp, input [31:0] which);
    if (io_mem[a] !== exp) begin
      $display("IO MISMATCH port=%04x got=%02x exp=%02x test=%0d", a, io_mem[a], exp, which);
      errs = errs + 1;
    end
  endtask
  task automatic chk_wr(input integer idx, input [15:0] a, input [31:0] d, input [1:0] sz, input integer which);
    if ((wlog_addr[idx] !== a) || (wlog_data[idx] !== d) || (wlog_size[idx] !== sz)) begin
      $display("WRITE LOG MISMATCH idx=%0d got addr=%04x data=%08x size=%0d exp addr=%04x data=%08x size=%0d test=%0d",
               idx, wlog_addr[idx], wlog_data[idx], wlog_size[idx], a, d, sz, which);
      errs = errs + 1;
    end
  endtask
  initial begin
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    for (k = 0; k < 65536; k = k + 1) io_mem[k] = 8'h00;
    // INS source data at port 0x260..0x267: 0x90..0x97.
    for (k = 0; k < 8; k = k + 1) io_mem[16'h0260 + k] = 8'(8'h90 + k);
    // Port 0x270..0x277: 0xA1,0xB2,0xC3,0xD4, then 0x10,0x20,0x30,0x40.
    io_mem[16'h0270] = 8'hA1; io_mem[16'h0271] = 8'hB2;
    io_mem[16'h0272] = 8'hC3; io_mem[16'h0273] = 8'hD4;
    io_mem[16'h0274] = 8'h10; io_mem[16'h0275] = 8'h20;
    io_mem[16'h0276] = 8'h30; io_mem[16'h0277] = 8'h40;
    io_mem[16'h0278] = 8'h99;
    $readmemh("build/c190_batch2/batch2.hex", mem);
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    for (k = 0; k < 1200000; k = k + 1) begin
      @(posedge clk);
      #1;
      if (halted) k = 1200000;
    end
    repeat (4) @(posedge clk);
    #1;
    if (!halted) begin
      $display("RESULT FAIL: timeout traces=%0d last_eip=%08x", tr_count, last_eip);
      $fatal(1);
    end
    if (exc_seen != 0) begin
      $display("RESULT FAIL: unexpected exceptions=%0d last_vec=%0d last_eip=%08x", exc_seen, last_exc_vec, last_exc_eip);
      $fatal(1);
    end
    dbg_reg = DBG_EAX; #1;
    final_eax = dbg_data;
    if (final_eax !== 32'h600D0002) begin
      $display("RESULT FAIL: final EAX=%08x traces=%0d last_eip=%08x", final_eax, tr_count, last_eip);
      $fatal(1);
    end
    // Independent check of every OUTS/OUT transaction (fixed port DX).
    // (a) rep outsb, port 0x200: 11 22 33 44 55 66 77 88, 8 byte writes.
    chk_wr(0, 16'h0200, 32'h00000011, 2'd0, 1);
    chk_wr(1, 16'h0200, 32'h00000022, 2'd0, 2);
    chk_wr(2, 16'h0200, 32'h00000033, 2'd0, 3);
    chk_wr(3, 16'h0200, 32'h00000044, 2'd0, 4);
    chk_wr(4, 16'h0200, 32'h00000055, 2'd0, 5);
    chk_wr(5, 16'h0200, 32'h00000066, 2'd0, 6);
    chk_wr(6, 16'h0200, 32'h00000077, 2'd0, 7);
    chk_wr(7, 16'h0200, 32'h00000088, 2'd0, 8);
    // (c) outsw, port 0x210: word 0x4433.
    chk_wr(8, 16'h0210, 32'h00004433, 2'd1, 10);
    // (d) outsd, port 0x220: dword 0x88776655.
    chk_wr(9, 16'h0220, 32'h88776655, 2'd2, 11);
    // (f) DF=1 rep outsb from outs_src+3 with CX=4: 44 33 22 11.
    chk_wr(10, 16'h0230, 32'h00000044, 2'd0, 12);
    chk_wr(11, 16'h0230, 32'h00000033, 2'd0, 13);
    chk_wr(12, 16'h0230, 32'h00000022, 2'd0, 14);
    chk_wr(13, 16'h0230, 32'h00000011, 2'd0, 15);
    // (g) repne outsb, port 0x240: 11 22.
    chk_wr(14, 16'h0240, 32'h00000011, 2'd0, 16);
    chk_wr(15, 16'h0240, 32'h00000022, 2'd0, 17);
    // (h) a32 rep outsb, port 0x242: bytes at outs_src+4,+5 = 55 66.
    chk_wr(16, 16'h0242, 32'h00000055, 2'd0, 18);
    chk_wr(17, 16'h0242, 32'h00000066, 2'd0, 19);
    // (i) a32 o32 rep outsd, port 0x250: 44332211 then 88776655.
    chk_wr(18, 16'h0250, 32'h44332211, 2'd2, 20);
    chk_wr(19, 16'h0250, 32'h88776655, 2'd2, 21);
    // Final byte-mapped device image: each port holds the last write there.
    chk_io(16'h0200, 8'h88, 1); chk_io(16'h0201, 8'h00, 2);
    chk_io(16'h0210, 8'h33, 10); chk_io(16'h0211, 8'h44, 11);
    chk_io(16'h0220, 8'h55, 12); chk_io(16'h0221, 8'h66, 13);
    chk_io(16'h0222, 8'h77, 14); chk_io(16'h0223, 8'h88, 15);
    chk_io(16'h0230, 8'h11, 16); chk_io(16'h0231, 8'h00, 17);
    chk_io(16'h0240, 8'h22, 20); chk_io(16'h0241, 8'h00, 21);
    chk_io(16'h0242, 8'h66, 22); chk_io(16'h0243, 8'h00, 23);
    chk_io(16'h0250, 8'h55, 24); chk_io(16'h0251, 8'h66, 25);
    chk_io(16'h0252, 8'h77, 26); chk_io(16'h0253, 8'h88, 27);
    chk_io(16'h0254, 8'h00, 28);
    // INS source bytes must be untouched by reads.
    chk_io(16'h0260, 8'h90, 33); chk_io(16'h0267, 8'h97, 34);
    chk_io(16'h0270, 8'hA1, 35); chk_io(16'h0278, 8'h99, 36);
    if (io_write_count !== 20) begin
      $display("IO WRITE COUNT mismatch got=%0d exp=20", io_write_count);
      errs = errs + 1;
    end
    if (io_read_count !== 18) begin
      $display("IO READ COUNT mismatch got=%0d exp=18", io_read_count);
      errs = errs + 1;
    end
    if (errs != 0) begin
      $display("RESULT FAIL: %0d IO check failures", errs);
      $fatal(1);
    end
    $display("RESULT PASS: xianli32_core batch2 selftest, %0d committed instructions, final EAX=%08x, io_writes=%0d io_reads=%0d",
             tr_count, final_eax, io_write_count, io_read_count);
    $finish;
  end
endmodule
