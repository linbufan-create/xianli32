// Vendor-neutral compact loader profile. The BSP supplies the oscillator,
// reset source, ROM, memory backend and physical polarity. One clock only.
// Both external responders must flush pending work on platform reset.
`ifndef XIANLI32_PLATFORM_SV
`define XIANLI32_PLATFORM_SV
module xianli32_platform (
  input  logic         clk_i,
  input  logic         rst_ni,
  output logic         platform_rst_no,
  input  logic         uart_rxd_i,
  output logic         uart_txd_o,
  output logic         status_o,
  output logic         halted_o,
  output logic         fault_o,
  output logic         rom_valid_o,
  output logic [11:0]  rom_line_o,
  input  logic         rom_ready_i,
  input  logic         rom_rsp_valid_i,
  input  logic [127:0] rom_rsp_data_i,
  input  logic         rom_rsp_err_i,
  output logic         mem_valid_o,
  output logic [20:0]  mem_word_addr_o,
  output logic [3:0]   mem_wstrb_o,
  output logic [31:0]  mem_wdata_o,
  input  logic         mem_ready_i,
  input  logic         mem_rsp_valid_i,
  input  logic [31:0]  mem_rsp_data_i
);
  //! 0. Local Declarations
  logic        release_q;
  logic [31:0] rom_addr;
  logic        io_cs;
  logic        io_we;
  logic [15:0] io_port;
  logic [7:0]  io_wdata;
  logic [7:0]  io_rdata;
  logic        uart_sel;
  logic [7:0]  uart_data;
  logic        uart_irq;
  logic        byte_req;
  logic        byte_we;
  logic [22:0] byte_addr;
  logic [7:0]  byte_wdata;
  logic [7:0]  byte_rdata;
  logic        byte_done;
  logic [15:0] ip;
  logic [31:0] eax;
  logic        unused_c;

  //! 1. Reset and Logical I/O
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      release_q <= 1'b0;
      platform_rst_no <= 1'b0;
    end else begin
      release_q <= 1'b1;
      platform_rst_no <= release_q;
    end
  end
  assign rom_line_o = rom_addr[15:4];
  assign uart_sel = (io_port[15:3] == 13'h007F);
  assign io_rdata = uart_sel ? uart_data : 8'hFF;
  assign unused_c = &{1'b0, uart_irq, eax, ip, rom_addr[31:16], rom_addr[3:0]};

  always_ff @(posedge clk_i or negedge platform_rst_no) begin
    if (!platform_rst_no) status_o <= 1'b0;
    else if (io_cs && io_we && (io_port == 16'h0080)) status_o <= (io_wdata == 8'd1);
  end

  //! 2. Module Instances
  xianli32_compact #(.EXTERNAL_RAM(1'b1), .UNIFIED(1'b1)) u_cpu (
    // input
    .clk_i       (clk_i),
    .rst_ni      (platform_rst_no),
    .ready_i     (rom_ready_i),
    .valid_i     (rom_rsp_valid_i),
    .line_i      (rom_rsp_data_i),
    .err_i       (rom_rsp_err_i),
    .io_data_i   (io_rdata),
    .mem_done_i  (byte_done),
    .mem_rdata_i (byte_rdata),
    // output
    .fetch_o     (rom_valid_o),
    .addr_o      (rom_addr),
    .io_cs_o     (io_cs),
    .io_we_o     (io_we),
    .io_port_o   (io_port),
    .io_data_o   (io_wdata),
    .mem_req_o   (byte_req),
    .mem_we_o    (byte_we),
    .mem_addr_o  (byte_addr),
    .mem_wdata_o (byte_wdata),
    .halted_o    (halted_o),
    .fault_o     (fault_o),
    .ip_o        (ip),
    .eax_o       (eax)
  );

  xianli32_word_bridge u_bridge (
    // input
    .clk_i       (clk_i),
    .rst_ni      (platform_rst_no),
    .req_i       (byte_req),
    .we_i        (byte_we),
    .addr_i      (byte_addr),
    .wdata_i     (byte_wdata),
    .ready_i     (mem_ready_i),
    .rsp_valid_i (mem_rsp_valid_i),
    .rsp_data_i  (mem_rsp_data_i),
    // output
    .done_o      (byte_done),
    .rdata_o     (byte_rdata),
    .valid_o     (mem_valid_o),
    .word_addr_o (mem_word_addr_o),
    .wstrb_o     (mem_wstrb_o),
    .word_data_o (mem_wdata_o)
  );

  xianli32_uart16550 u_uart (
    // input
    .clk_i   (clk_i),
    .rst_ni  (platform_rst_no),
    .cs_i    (io_cs && uart_sel),
    .we_i    (io_we),
    .addr_i  (io_port[2:0]),
    .wdata_i (io_wdata),
    .rxd_i   (uart_rxd_i),
    // output
    .rdata_o (uart_data),
    .txd_o   (uart_txd_o),
    .irq_o   (uart_irq)
  );
endmodule : xianli32_platform
`endif
