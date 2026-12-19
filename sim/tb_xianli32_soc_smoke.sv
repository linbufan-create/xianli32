// tb_xianli32_soc_smoke.sv -- self-checking M0/M1 SoC wiring smoke.
// Boots a small real-mode program through the SoC bring-up preload port into
// xianli32_soc, starting at the x86 reset vector FFFFFFF0. The program tests
// fetch, far jump, 16/32-bit ALU, word/dword/byte stores and loads, stack
// push/pop and HLT across the real core/RAM handshake. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_soc_smoke;
  import xianli32_pkg::*;

  logic        clk;
  logic        rst_n;
  logic        boot_we;
  logic [15:0] boot_waddr;
  logic [31:0] boot_wdata;
  logic [5:0]  dbg_reg;
  logic [31:0] dbg_data;
  xianli32_trace_t     trace;
  xianli32_exc_trace_t exc_trace;
  logic        halted;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  xianli32_soc #(.MEM_AW(16), .TRACE_LEVEL(TRACE_COMPACT)) dut (
    .clk_i       (clk),
    .rst_ni      (rst_n),
    .boot_we_i   (boot_we),
    .boot_waddr_i(boot_waddr),
    .boot_wdata_i(boot_wdata),
    .dbg_reg_i   (dbg_reg),
    .dbg_data_o  (dbg_data),
    .trace_o     (trace),
    .exc_trace_o (exc_trace),
    .halted_o    (halted)
  );

  integer tr_count;
  integer exc_count;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tr_count <= 0;
      exc_count <= 0;
    end else begin
      if (trace.valid) tr_count <= tr_count + 1;
      if (exc_trace.valid) exc_count <= exc_count + 1;
    end
  end

  task automatic boot_word(input logic [31:0] baddr, input logic [31:0] wdata);
    begin
      @(negedge clk);
      boot_we = 1'b1;
      boot_waddr = baddr[17:2];
      boot_wdata = wdata;
      @(posedge clk);
      #1;
      boot_we = 1'b0;
    end
  endtask

  task automatic check_reg(input logic [5:0] sel, input logic [31:0] exp_val,
                           input string name);
    begin
      dbg_reg = sel;
      #1;
      if (dbg_data !== exp_val) begin
        $display("RESULT FAIL: %s=%08x expected=%08x", name, dbg_data, exp_val);
        $fatal(1);
      end
    end
  endtask

  integer k;
  initial begin
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = DBG_EAX;
    #1;
    if (halted !== 1'b0) begin
      $display("RESULT FAIL: halted not low in reset");
      $fatal(1);
    end

    // Main program at physical 0 (38 bytes, zero padded to 40):
    //   0000: B8 34 12          mov ax,0x1234
    //   0003: 05 11 11          add ax,0x1111       ; ax=0x2345
    //   0006: BB 00 01          mov bx,0x0100
    //   0009: 89 07             mov [bx],ax         ; word store
    //   000B: 50                push ax
    //   000C: B9 00 00          mov cx,0
    //   000F: 59                pop cx              ; cx=0x2345
    //   0010: 66 BA 44 33 22 11 mov edx,0x11223344
    //   0016: 66 89 17          mov [bx],edx        ; dword store
    //   0019: 8B 07             mov ax,[bx]
    //   001B: 8A 77 03          mov dh,[bx+3]       ; byte lane 3 load
    //   001E: 66 8B 07          mov eax,[bx]        ; dword load
    //   0021: 66 8B 6F 02       mov ebp,[bx+2]      ; high word load
    //   0025: F4                hlt
    boot_word(32'h0000_0000, 32'h0512_34B8);
    boot_word(32'h0000_0004, 32'h00BB_1111);
    boot_word(32'h0000_0008, 32'h5007_8901);
    boot_word(32'h0000_000C, 32'h5900_00B9);
    boot_word(32'h0000_0010, 32'h3344_BA66);
    boot_word(32'h0000_0014, 32'h8966_1122);
    boot_word(32'h0000_0018, 32'h8A07_8B17);
    boot_word(32'h0000_001C, 32'h8B66_0377);
    boot_word(32'h0000_0020, 32'h6F8B_6607);
    boot_word(32'h0000_0024, 32'h0000_F402);

    // Reset stub at FFFFFFF0 (15 bytes, last byte padded):
    //   cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax;
    //   jmp far 0000:0000
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);

    @(negedge clk);
    rst_n = 1'b1;

    k = 0;
    while ((halted !== 1'b1) && (k < 100000)) begin
      @(posedge clk);
      #1;
      k = k + 1;
    end
    if (halted !== 1'b1) begin
      $display("RESULT FAIL: SoC smoke timed out after %0d cycles, traces=%0d", k, tr_count);
      $fatal(1);
    end
    @(posedge clk);
    #1;

    if (tr_count != 20) begin
      $display("RESULT FAIL: committed trace count=%0d expected=20", tr_count);
      $fatal(1);
    end
    if (exc_count != 0) begin
      $display("RESULT FAIL: unexpected exception trace count=%0d", exc_count);
      $fatal(1);
    end
    check_reg(DBG_EAX, 32'h1122_3344, "EAX");
    check_reg(DBG_ECX, 32'h0000_2345, "ECX");
    check_reg(DBG_EDX, 32'h1122_1144, "EDX");
    check_reg(DBG_EBP, 32'h0000_1122, "EBP");
    check_reg(DBG_EBX, 32'h0000_0100, "EBX");
    check_reg(DBG_ESP, 32'h0000_7000, "ESP");
    $display("RESULT PASS: xianli32_soc M0/M1 smoke, %0d committed instructions, EAX=%08x ECX=%08x EDX=%08x EBP=%08x",
             tr_count, 32'h1122_3344, 32'h0000_2345, 32'h1122_1144, 32'h0000_1122);
    $finish;
  end

endmodule
