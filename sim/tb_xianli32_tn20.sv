// External pin tests of the original boot ROM and the Tang Nano guest.
// Expected UART bytes follow soc_uart_hello.asm and hand-computed products.
// scripts/run_tn20.ps1 must terminate with TN20 BOARD SIM PASS.
module tb_xianli32_tn20;
  import xianli32_pkg::*;
  logic clk, reset, base_reset, tx, base_tx, rx, led_n, base_led_n;
  int errors;
  localparam int BIT_CLKS = 704;
  xianli32_tn20 dut (
    .clk_i(clk), .rst_i(reset), .uart_rxd_i(rx), .uart_txd_o(tx), .led_no(led_n)
  );
  xianli32_tn20 #(.BASE_ROM(1'b1)) base (
    .clk_i(clk), .rst_i(base_reset), .uart_rxd_i(1'b1),
    .uart_txd_o(base_tx), .led_no(base_led_n)
  );
  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  task automatic check_line(input bit stock, input string message);
    int clocks, timeout;
    logic [7:0] data;
    begin
      clocks = stock ? 16 : BIT_CLKS;
      for (int i = 0; i < message.len(); i++) begin
        timeout = 0;
        while ((stock ? base_tx : tx) !== 1'b0 && timeout < 50000) begin
          @(negedge clk);
          timeout++;
        end
        if (timeout == 50000) begin
          $display("base ip=%h fault=%b eax=%h", base.u_system.ip, base.u_system.fault, base.u_system.eax);
          $fatal(1, "FAIL timeout at byte %d ip=%h fault=%b eax=%h", i,
                 dut.u_system.ip, dut.u_system.fault, dut.u_system.eax);
        end
        repeat (clocks / 2) @(negedge clk);
        if ((stock ? base_tx : tx) !== 1'b0) $fatal(1, "FAIL start");
        for (int j = 0; j < 8; j++) begin
          repeat (clocks) @(negedge clk);
          data[j] = stock ? base_tx : tx;
        end
        repeat (clocks) @(negedge clk);
        if ((stock ? base_tx : tx) !== 1'b1 || data !== message[i]) begin
          errors++;
          $display("FAIL stock=%b byte=%d expected=%h got=%h", stock, i, message[i], data);
        end
      end
      if (errors == 0) $display("ok RX %s", message);
    end
  endtask

  task automatic check_request(input logic [7:0] value, input string expected);
    begin
      repeat (BIT_CLKS) @(negedge clk);
      rx = 1'b0;
      repeat (BIT_CLKS) @(negedge clk);
      for (int j = 0; j < 8; j++) begin
        rx = value[j];
        repeat (BIT_CLKS) @(negedge clk);
      end
      rx = 1'b1;
      check_line(1'b0, {"XIANLI32-TN20 PASS ", expected, "\r\n"});
      if (led_n || dut.u_system.fault || dut.u_system.halted) $fatal(1, "FAIL guest stopped");
    end
  endtask

  initial begin
    errors = 0;
    reset = 1'b1;
    base_reset = 1'b1;
    rx = 1'b1;
    repeat (8) @(negedge clk);
    base_reset = 1'b0;
    check_line(1'b1, "XIANLI32-SOC-PASS\r\n");
    repeat (600) @(negedge clk);
    if (base_led_n || !base.u_system.halted || base.u_system.eax !== 32'h5541_5254)
      $fatal(1, "FAIL base ROM completion");
    base_reset = 1'b1;
    for (int trial = 0; trial < 2; trial++) begin
      reset = 1'b1;
      repeat (8) @(negedge clk);
      if (!led_n) $fatal(1, "FAIL early LED");
      reset = 1'b0;
      check_line(1'b0, "XIANLI32-TN20 PASS 55415254\r\n");
      check_request(8'h00, "12345678");
      check_request(8'h41, "1275D93B");
      check_request(8'hFF, "13355775");
    end
    if (errors != 0) $fatal(1, "FAIL errors=%0d", errors);
    $display("TN20 BOARD SIM PASS");
    $finish;
  end
endmodule : tb_xianli32_tn20
