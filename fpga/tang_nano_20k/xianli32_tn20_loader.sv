// Unified SDRAM board profile with ROM serial monitor.
`ifndef XIANLI32_TN20_LOADER_SV
`define XIANLI32_TN20_LOADER_SV
module xianli32_tn20_loader (
  input  logic        clk_i,
  input  logic        rst_i,
  input  logic        uart_rxd_i,
  output logic        uart_txd_o,
  output logic        led_no,
  output logic        O_sdram_clk,
  output logic        O_sdram_cke,
  output logic        O_sdram_cs_n,
  output logic        O_sdram_ras_n,
  output logic        O_sdram_cas_n,
  output logic        O_sdram_wen_n,
  output logic [10:0] O_sdram_addr,
  output logic [1:0]  O_sdram_ba,
  output logic [3:0]  O_sdram_dqm,
  inout  tri   [31:0] IO_sdram_dq
);
  xianli32_tn20_sdram #(.UNIFIED(1'b1)) u_board (.*);
endmodule : xianli32_tn20_loader
`endif
