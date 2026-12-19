// tb_xianli32_bringup_ram_atomic.sv -- unit test for the atomic 64-bit
// (size=2'b11) contract of xianli32_bringup_ram.
// Checks:
//   * a well-formed size=3 write (aligned addr, be=4'hF) commits wdata to
//     addr and wdata_hi to addr+4 in one accepting edge, for both bank pairs
//     (addr[3]=0 -> banks 0/1, addr[3]=1 -> banks 2/3), returning err=0;
//   * every malformed size=3 request (read, misaligned, partial/zero be)
//     returns err=1, rdata=0 and changes zero bytes in any bank;
//   * the size=3 response is a one-cycle valid pulse after the handshake,
//     and the error flag is not sticky for the next legacy read;
//   * legacy dword read/write is unchanged.
`timescale 1ns/1ps
module tb_xianli32_bringup_ram_atomic;
  import xianli32_pkg::*;
  localparam int MEM_AW = 8;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic boot_we = 1'b0;
  logic [MEM_AW-1:0] boot_waddr = '0;
  logic [31:0] boot_wdata = 32'd0;
  xianli32_imem_req_t imem_req;
  logic imem_req_ready;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  logic dmem_req_ready;
  xianli32_dmem_rsp_t dmem_rsp;

  xianli32_bringup_ram #(.MEM_AW(MEM_AW)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .boot_we_i(boot_we), .boot_waddr_i(boot_waddr), .boot_wdata_i(boot_wdata),
    .imem_req_i(imem_req), .imem_req_ready_o(imem_req_ready), .imem_rsp_o(imem_rsp),
    .dmem_req_i(dmem_req), .dmem_req_ready_o(dmem_req_ready), .dmem_rsp_o(dmem_rsp)
  );

  always #5 clk = ~clk;

  integer errors = 0;
  integer checks = 0;

  task automatic chk32(input string name, input logic [31:0] got, input logic [31:0] exp);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        $display("CHECK FAIL %s got=%08x exp=%08x", name, got, exp);
        errors = errors + 1;
      end else begin
        $display("CHECK ok   %s = %08x", name, got);
      end
    end
  endtask

  task automatic boot_write(input logic [MEM_AW-1:0] waddr, input logic [31:0] data);
    begin
      @(negedge clk);
      boot_we = 1'b1;
      boot_waddr = waddr;
      boot_wdata = data;
      @(negedge clk);
      boot_we = 1'b0;
    end
  endtask

  // One dmem request/response. Drives at negedge, samples one cycle after the
  // accepting posedge, then drops valid and verifies the response pulse ends.
  task automatic dmem_xfer(input logic wr, input logic [1:0] sz, input logic [3:0] be,
                           input logic [31:0] addr, input logic [31:0] wd, input logic [31:0] wdh,
                           output logic [31:0] rd, output logic err);
    begin
      @(negedge clk);
      dmem_req = '0;
      dmem_req.valid = 1'b1;
      dmem_req.write = wr;
      dmem_req.size = sz;
      dmem_req.be = be;
      dmem_req.addr = addr;
      dmem_req.wdata = wd;
      dmem_req.wdata_hi = wdh;
      if (!dmem_req_ready) begin
        $display("CHECK FAIL dmem not ready before request");
        errors = errors + 1;
      end
      @(posedge clk);
      #1;
      if (!dmem_rsp.valid) begin
        $display("CHECK FAIL dmem response not valid one cycle after handshake");
        errors = errors + 1;
      end
      rd = dmem_rsp.rdata;
      err = dmem_rsp.err;
      @(negedge clk);
      dmem_req.valid = 1'b0;
      @(posedge clk);
      #1;
      if (dmem_rsp.valid) begin
        $display("CHECK FAIL dmem response valid longer than one cycle");
        errors = errors + 1;
      end
      if (!dmem_req_ready) begin
        $display("CHECK FAIL dmem not ready after response");
        errors = errors + 1;
      end
    end
  endtask

  logic [31:0] rd;
  logic err;

  task automatic check_mem32(input string name, input logic [31:0] addr, input logic [31:0] exp);
    logic [31:0] r;
    logic e;
    begin
      dmem_xfer(1'b0, 2'd2, 4'hF, addr, 32'd0, 32'd0, r, e);
      chk32({name, " err"}, {31'd0, e}, 32'd0);
      chk32(name, r, exp);
    end
  endtask

  task automatic expect_bad_atomic(input string name, input logic wr, input logic [3:0] be,
                                   input logic [31:0] addr, input logic [31:0] wd, input logic [31:0] wdh);
    logic [31:0] r;
    logic e;
    begin
      dmem_xfer(wr, 2'd3, be, addr, wd, wdh, r, e);
      chk32({name, " err"}, {31'd0, e}, 32'd1);
      chk32({name, " rdata"}, r, 32'd0);
    end
  endtask

  task automatic check_state(input string tag,
                             input logic [31:0] e40, input logic [31:0] e44,
                             input logic [31:0] e48, input logic [31:0] e4c);
    begin
      check_mem32({tag, " [0x40]"}, 32'h0000_0040, e40);
      check_mem32({tag, " [0x44]"}, 32'h0000_0044, e44);
      check_mem32({tag, " [0x48]"}, 32'h0000_0048, e48);
      check_mem32({tag, " [0x4c]"}, 32'h0000_004C, e4c);
    end
  endtask

  localparam logic [31:0] L40 = 32'hDEAD_BEEF;
  localparam logic [31:0] H44 = 32'hCAFE_BABE;
  localparam logic [31:0] L48 = 32'h0A0B_0C0D;
  localparam logic [31:0] H4C = 32'h1020_3040;

  initial begin
    imem_req = '0;
    dmem_req = '0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // Preload row 4 (bytes 0x40..0x4F) through the boot port.
    boot_write(MEM_AW'(8'h10), 32'h1122_3344);
    boot_write(MEM_AW'(8'h11), 32'h5566_7788);
    boot_write(MEM_AW'(8'h12), 32'h99AA_BBCC);
    boot_write(MEM_AW'(8'h13), 32'hDDEE_FF00);
    check_state("INIT", 32'h1122_3344, 32'h5566_7788, 32'h99AA_BBCC, 32'hDDEE_FF00);

    // 1) Well-formed atomic write, addr[3]=0 -> banks 0/1.
    dmem_xfer(1'b1, 2'd3, 4'hF, 32'h0000_0040, 32'hDEAD_BEEF, 32'hCAFE_BABE, rd, err);
    chk32({"ATOM01 err"}, {31'd0, err}, 32'd0);
    chk32({"ATOM01 rdata"}, rd, 32'd0);
    check_state("ATOM01", L40, H44, 32'h99AA_BBCC, 32'hDDEE_FF00);

    // 2) Well-formed atomic write, addr[3]=1 -> banks 2/3.
    dmem_xfer(1'b1, 2'd3, 4'hF, 32'h0000_0048, 32'h0A0B_0C0D, 32'h1020_3040, rd, err);
    chk32({"ATOM02 err"}, {31'd0, err}, 32'd0);
    chk32({"ATOM02 rdata"}, rd, 32'd0);
    check_state("ATOM02", L40, H44, L48, H4C);

    // 3) size=3 read: err=1, rdata=0, zero bytes changed.
    expect_bad_atomic("BAD read 0x40", 1'b0, 4'hF, 32'h0000_0040, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_state("BAD read", L40, H44, L48, H4C);

    // 4) Misaligned size=3 writes: err=1, zero bytes changed in all banks.
    expect_bad_atomic("BAD misalign+1", 1'b1, 4'hF, 32'h0000_0041, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_state("BAD misalign+1", L40, H44, L48, H4C);
    expect_bad_atomic("BAD misalign+2", 1'b1, 4'hF, 32'h0000_0042, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_state("BAD misalign+2", L40, H44, L48, H4C);
    expect_bad_atomic("BAD misalign+4", 1'b1, 4'hF, 32'h0000_0044, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_state("BAD misalign+4", L40, H44, L48, H4C);
    expect_bad_atomic("BAD misalign+7", 1'b1, 4'hF, 32'h0000_004F, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
    check_state("BAD misalign+7", L40, H44, L48, H4C);

    // 5) Partial or empty byte enables on aligned size=3 writes: err=1, no
    //    lane may change even though some be bits are set.
    expect_bad_atomic("BAD be=0111 0x40", 1'b1, 4'b0111, 32'h0000_0040, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=0111 0x40", L40, H44, L48, H4C);
    expect_bad_atomic("BAD be=1110 0x40", 1'b1, 4'b1110, 32'h0000_0040, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=1110 0x40", L40, H44, L48, H4C);
    expect_bad_atomic("BAD be=0001 0x40", 1'b1, 4'b0001, 32'h0000_0040, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=0001 0x40", L40, H44, L48, H4C);
    expect_bad_atomic("BAD be=0000 0x40", 1'b1, 4'b0000, 32'h0000_0040, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=0000 0x40", L40, H44, L48, H4C);
    expect_bad_atomic("BAD be=0111 0x48", 1'b1, 4'b0111, 32'h0000_0048, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=0111 0x48", L40, H44, L48, H4C);
    expect_bad_atomic("BAD be=1000 0x48", 1'b1, 4'b1000, 32'h0000_0048, 32'hFFFF_FFFF, 32'h1234_5678);
    check_state("BAD be=1000 0x48", L40, H44, L48, H4C);

    // 6) Atomic write with all-zero low dword still commits both words.
    dmem_xfer(1'b1, 2'd3, 4'hF, 32'h0000_0048, 32'h0000_0000, 32'hFFFF_FFFF, rd, err);
    chk32({"ATOM03 err"}, {31'd0, err}, 32'd0);
    check_state("ATOM03", L40, H44, 32'h0000_0000, 32'hFFFF_FFFF);

    // 7) Legacy dword write/read still works after the atomic traffic.
    dmem_xfer(1'b1, 2'd2, 4'hF, 32'h0000_0040, 32'h0102_0304, 32'h0000_0000, rd, err);
    chk32({"LEGACY dword wr err"}, {31'd0, err}, 32'd0);
    check_mem32("LEGACY dword rd 0x40", 32'h0000_0040, 32'h0102_0304);
    check_mem32("LEGACY neighbor 0x44", 32'h0000_0044, H44);
    check_mem32("LEGACY neighbor 0x48", 32'h0000_0048, 32'h0000_0000);
    check_mem32("LEGACY neighbor 0x4c", 32'h0000_004C, 32'hFFFF_FFFF);

    if (errors == 0) begin
      $display("RESULT PASS: bringup_ram atomic 64-bit contract, %0d checks", checks);
      $finish;
    end else begin
      $display("RESULT FAIL: %0d errors out of %0d checks", errors, checks);
      $fatal(1);
    end
  end
endmodule
