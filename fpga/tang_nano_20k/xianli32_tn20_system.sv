// Tang Nano 20K. One 27 MHz clock. Active-high KEY1 resets the whole system.
// BASE_ROM selects the unchanged repository boot ROM for compatibility tests.
// COM1 uses the released UART. Port 80h drives a single active-low status LED.
`ifndef XIANLI32_TN20_SYSTEM_SV
`define XIANLI32_TN20_SYSTEM_SV
module xianli32_tn20_system #(
  parameter bit BASE_ROM = 1'b0,
  parameter bit EXTERNAL_RAM = 1'b0,
  parameter bit UNIFIED = 1'b0
) (
  input  logic clk_i,
  input  logic rst_i,
  input  logic uart_rxd_i,
  output logic uart_txd_o,
  output logic       mem_rst_no,
  output logic       mem_req_o,
  output logic       mem_we_o,
  output logic [22:0] mem_addr_o,
  output logic [7:0] mem_wdata_o,
  input  logic       mem_done_i,
  input  logic [7:0] mem_rdata_i,
  output logic led_no
);
  logic reset_ni, sys_rst_ni;
  logic [6:0] reset_sync_q;
  logic [1:0] rx_sync_q;
  logic fetch, ready, valid, err;
  logic [31:0] addr, eax;
  logic [127:0] line_data;
  logic io_cs, io_we, uart_sel, irq, halted, fault;
  logic [15:0] io_port, ip;
  logic [7:0] io_out, io_in, uart_data;
  logic success_q, unused_c;

  // The FPGA clears the reset synchronizer at configuration. KEY1 asserts
  // reset asynchronously. Release after eight oscillator edges.
  assign reset_ni = !rst_i;
  always_ff @(posedge clk_i or negedge reset_ni) begin
    if (!reset_ni) begin
      reset_sync_q <= 7'd0;
      sys_rst_ni <= 1'b0;
    end else begin
      reset_sync_q <= {reset_sync_q[5:0], 1'b1};
      sys_rst_ni <= reset_sync_q[6];
    end
  end
  always_ff @(posedge clk_i or negedge sys_rst_ni) begin
    if (!sys_rst_ni) begin
      rx_sync_q <= 2'b11;
      success_q <= 1'b0;
    end else begin
      rx_sync_q <= {rx_sync_q[0], uart_rxd_i};
      if (io_cs && io_we && (io_port == 16'h0080)) success_q <= (io_out == 8'd1);
    end
  end

  assign mem_rst_no = sys_rst_ni;
  xianli32_compact #(.EXTERNAL_RAM(EXTERNAL_RAM), .UNIFIED(UNIFIED)) u_cpu (
    .mem_req_o(mem_req_o), .mem_we_o(mem_we_o), .mem_addr_o(mem_addr_o),
    .mem_wdata_o(mem_wdata_o), .mem_done_i(mem_done_i), .mem_rdata_i(mem_rdata_i),
    .clk_i(clk_i), .rst_ni(sys_rst_ni), .fetch_o(fetch), .addr_o(addr),
    .ready_i(ready), .valid_i(valid), .line_i(line_data), .err_i(err),
    .io_cs_o(io_cs), .io_we_o(io_we), .io_port_o(io_port), .io_data_o(io_out),
    .io_data_i(io_in), .halted_o(halted), .fault_o(fault), .ip_o(ip), .eax_o(eax)
  );
  if (BASE_ROM) begin : g_base
    xianli32_boot_rom u_rom (
      .clk_i(clk_i), .rst_ni(sys_rst_ni), .imem_req_valid_i(fetch),
      .imem_req_addr_i(addr), .imem_req_ready_o(ready), .imem_rsp_valid_o(valid),
      .imem_rsp_data_o(line_data), .imem_rsp_err_o(err)
    );
  end else begin : g_board
    xianli32_tn20_rom u_rom (
      .clk_i(clk_i), .rst_ni(sys_rst_ni), .fetch_i(fetch), .addr_i(addr[15:4]),
      .ready_o(ready), .valid_o(valid), .line_o(line_data)
    );
    assign err = 1'b0;
  end
  assign uart_sel = (io_port[15:3] == 13'h007F);
  assign io_in = uart_sel ? uart_data : 8'hFF;
  xianli32_uart16550 u_uart (
    .clk_i(clk_i), .rst_ni(sys_rst_ni), .cs_i(io_cs && uart_sel), .we_i(io_we),
    .addr_i(io_port[2:0]), .wdata_i(io_out), .rdata_o(uart_data),
    .txd_o(uart_txd_o), .rxd_i(rx_sync_q[1]), .irq_o(irq)
  );
  assign led_no = fault || !(BASE_ROM ? (halted && (eax == 32'h5541_5254)) :
                                        (success_q && !halted));
  assign unused_c = &{1'b0, irq, ip, addr, success_q};
endmodule : xianli32_tn20_system
`endif
