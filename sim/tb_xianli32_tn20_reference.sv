// Execute the board guest on the full SoC using a test-only ROM adapter.
// scripts/run_tn20_reference.ps1 excludes the stock ROM in this build only.
// The boot word and response to 0x41 must match the board's UART pin test.
// Expect TN20 GUEST FULL SOC PASS.
`ifdef XIANLI32_TN20_REF
// Use the board image on the unmodified full SoC instruction ROM port.
module xianli32_boot_rom(
  input logic clk_i, rst_ni, imem_req_valid_i,
  input logic [31:0] imem_req_addr_i,
  output logic imem_req_ready_o, imem_rsp_valid_o,
  output logic [127:0] imem_rsp_data_o,
  output logic imem_rsp_err_o
);
  xianli32_tn20_rom rom(.clk_i(clk_i), .rst_ni(rst_ni), .fetch_i(imem_req_valid_i),
    .addr_i(imem_req_addr_i[15:4]), .ready_o(imem_req_ready_o),
    .valid_o(imem_rsp_valid_o), .line_o(imem_rsp_data_o));
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) imem_rsp_err_o <= 1'b0;
    else if (imem_req_valid_i && imem_req_ready_o)
      imem_rsp_err_o <= (imem_req_addr_i[31:16] != 16'hFFFF) || |imem_req_addr_i[3:0];
  end
endmodule : xianli32_boot_rom

module tb_xianli32_tn20_reference;
  import xianli32_pkg::*;
  logic clk, rst_n, rx, tx, halted, sleep, wake;
  xianli32_trace_t tr;
  xianli32_exc_trace_t exc;
  logic [31:0] eax;
  logic unused_c;
  assign unused_c = &{1'b0,sleep,wake,tr,exc};
  xianli32_soc #(.MEM_AW(11), .TRACE_LEVEL(TRACE_COMPACT), .BOOT_ROM_ENABLE(1'b1),
                 .PIPELINE(1'b0)) original (
    .clk_i(clk), .rst_ni(rst_n), .boot_we_i(1'b0), .boot_waddr_i(11'd0), .boot_wdata_i(32'd0),
    .dbg_reg_i(DBG_EAX), .dbg_data_o(eax), .trace_o(tr), .exc_trace_o(exc), .halted_o(halted),
    .uart_txd_o(tx), .uart_rxd_i(rx), .sleeping_o(sleep), .wakeable_hlt_o(wake));
  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end
  always @(negedge clk) begin
    if (exc.valid || halted)
      $fatal(1, "FAIL full core exc %d EIP %h eax %h", exc.vector, exc.saved_eip, eax);
  end
  task automatic check_line(input string expected);
    logic [7:0] b;
    int n;
    for (int i = 0; i < expected.len(); i++) begin
      n = 0;
      while (tx && n < 60000) begin
        @(negedge clk);
        n++;
      end
      if (n == 60000) $fatal(1,"FAIL timeout ip=%h eax=%h",tr.eip,eax);
      repeat (352) @(negedge clk);
      if (tx) $fatal(1,"FAIL start");
      for (int j = 0; j < 8; j++) begin
        repeat (704) @(negedge clk);
        b[j] = tx;
      end
      repeat (704) @(negedge clk);
      if (!tx || b !== expected[i]) $fatal(1,"FAIL byte %d %h/%h",i,b,expected[i]);
    end
    $display("ok full SoC TX %s", expected);
  endtask
  initial begin
    rst_n = 1'b0;
    rx = 1'b1;
    repeat (10) @(negedge clk);
    rst_n = 1'b1;
    check_line("XIANLI32-TN20 PASS 55415254\r\n");
    repeat (704) @(negedge clk);
    rx = 1'b0;
    repeat (704) @(negedge clk);
    for (int k=0; k<8; k++) begin
      rx = (k==6) || (k==0);
      repeat (704) @(negedge clk);
    end
    rx = 1'b1;
    check_line("XIANLI32-TN20 PASS 1275D93B\r\n");
    $display("TN20 GUEST FULL SOC PASS");
    $finish;
  end
endmodule : tb_xianli32_tn20_reference
`endif
