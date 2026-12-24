// Reset-vector x86 byte sequences with hand-computed state and fault IP.
// Exercise immediate and delayed line responses, stalled requests and errors.
// scripts/run_tn20_faults.ps1 prints TN20 FAULT TEST PASS.
module tb_xianli32_tn20_faults;
  logic clk, rst_n, fetch, ready, valid, fail_fetch, delayed, pending, toggle;
  logic [31:0] addr, eax;
  logic [127:0] line_data;
  logic [15:0] ip, port_addr;
  logic [7:0] port_data;
  logic cs, we, fault, halt;
  int errors, checks;
  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  assign ready = !pending && toggle;
  assign valid = delayed ? pending : (fetch && ready);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pending <= 1'b0;
      toggle <= 1'b0;
    end else begin
      toggle <= !toggle;
      pending <= delayed && fetch && ready;
    end
  end

  logic [32:0] unused_mem;
  xianli32_compact dut (
    .mem_req_o(unused_mem[32]), .mem_we_o(unused_mem[31]),
    .mem_addr_o(unused_mem[30:8]), .mem_wdata_o(unused_mem[7:0]),
    .mem_done_i(1'b0), .mem_rdata_i(8'd0),
    .clk_i(clk), .rst_ni(rst_n), .fetch_o(fetch), .addr_o(addr),
    .ready_i(ready), .valid_i(valid), .line_i(line_data), .err_i(fail_fetch && valid),
    .io_cs_o(cs), .io_we_o(we), .io_port_o(port_addr), .io_data_o(port_data),
    .io_data_i(8'd0), .halted_o(halt), .fault_o(fault), .ip_o(ip), .eax_o(eax)
  );

  task automatic check_image(input logic [127:0] image, input logic bus_error,
                             input logic expect_fault, input logic [15:0] expect_ip,
                             input logic [31:0] expect_eax);
    int cycles;
    logic stalled;
    begin
      rst_n = 1'b0;
      repeat (3) @(negedge clk);
      line_data = image;
      fail_fetch = bus_error;
      stalled = 1'b0;
      rst_n = 1'b1;
      cycles = 0;
      while (!fault && !halt && (cycles < 10000)) begin
        @(negedge clk);
        if ((fetch && (addr !== 32'hFFFF_FFF0)) || (stalled && !fetch))
          $fatal(1, "FAIL invalid fetch addr=%h stalled=%b", addr, stalled);
        stalled = fetch && !ready;
        if (unused_mem[32] || cs)
          $fatal(1, "FAIL unexpected IO %b %h %h mem=%h", we, port_addr, port_data, unused_mem);
        cycles++;
      end
      repeat (4) @(negedge clk);
      checks++;
      if (fault !== expect_fault || halt !== !expect_fault ||
          ip !== expect_ip || eax !== expect_eax || fetch || cs) begin
        errors++;
        $display("FAIL image=%h fault=%b/%b ip=%h/%h eax=%h/%h", image,
                 fault, expect_fault, ip, expect_ip, eax, expect_eax);
      end
    end
  endtask

  initial begin
    rst_n = 1'b0;
    errors = 0;
    checks = 0;
    for (int i = 0; i < 2; i++) begin
      delayed = i[0];
      // MOV AX,1234h; MOV CL,n; DIV CL; HLT. 4660 / 19 = 245 remainder 5.
      check_image(128'hF4_F1F6_00B1_1234B8, 0, 1, 16'hFFF5, 32'h1234);
      check_image(128'hF4_F1F6_12B1_1234B8, 0, 1, 16'hFFF5, 32'h1234);
      check_image(128'hF4_F1F6_13B1_1234B8, 0, 0, 16'hFFF7, 32'h05F5);
      // MOV EAX,11223344h; MOV [1ffdh],EAX crosses the end of scratch.
      check_image(128'hF4_1FFDA366_11223344B866, 0, 1, 16'hFFF6, 32'h1122_3344);
      if ({dut.ram_q[8191], dut.ram_q[8190], dut.ram_q[8189], dut.ram_q[0]} !== 32'd0)
        $fatal(1, "FAIL partial store");
      // Same dword at 1ffch, clear AX, reload AX, halt at FFFFh.
      check_image(128'hF4_1FFCA1_C031_1FFCA366_11223344B866, 0, 0,
                  16'hFFFF, 32'h1122_3344);
      if ({dut.ram_q[8191], dut.ram_q[8190], dut.ram_q[8189], dut.ram_q[8188]}
          !== 32'h1122_3344) $fatal(1, "FAIL end-of-memory store");
      check_image(128'hF4_0B0F, 0, 1, 16'hFFF0, 32'd0);
      check_image(128'hF4, 1, 1, 16'hFFF0, 32'd0);
      check_image({8'h90, 8'hF4, {14{8'h66}}}, 0, 0, 16'hFFF0, 32'd0);
      check_image({8'hF4, {15{8'h66}}}, 0, 1, 16'hFFF0, 32'd0);
    end
    if (errors != 0) $fatal(1, "FAIL errors=%0d", errors);
    $display("TN20 FAULT TEST PASS checks=%0d", checks);
    $finish;
  end
endmodule : tb_xianli32_tn20_faults
