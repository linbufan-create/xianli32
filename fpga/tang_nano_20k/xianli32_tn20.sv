// Tang Nano 20K. One 27 MHz clock. Active-high KEY1 resets the whole system.
// BASE_ROM selects the unchanged repository boot ROM for compatibility tests.
// COM1 uses the released UART. Port 80h drives a single active-low status LED.
`ifndef XIANLI32_TN20_SV
`define XIANLI32_TN20_SV
module xianli32_tn20 #(
  parameter bit BASE_ROM = 1'b0
) (
  input  logic clk_i,
  input  logic rst_i,
  input  logic uart_rxd_i,
  output logic uart_txd_o,
  output logic led_no
);
  logic [33:0] unused_mem;
  xianli32_tn20_system #(.BASE_ROM(BASE_ROM)) u_system (
    .clk_i(clk_i), .rst_i(rst_i), .uart_rxd_i(uart_rxd_i), .uart_txd_o(uart_txd_o),
    .led_no(led_no), .mem_rst_no(unused_mem[33]), .mem_req_o(unused_mem[32]),
    .mem_we_o(unused_mem[31]), .mem_addr_o(unused_mem[30:8]),
    .mem_wdata_o(unused_mem[7:0]), .mem_done_i(1'b0), .mem_rdata_i(8'd0)
  );
endmodule : xianli32_tn20
`endif
