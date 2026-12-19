// tb_soc_b_monitor.sv -- independent verification-B observation harness for
// xianli32_soc. It contains NO expected values: it only preloads a program
// image supplied on the command line, drives optional serial input on the
// top-level uart_rxd_i pin, and writes an observation log (cycle stamps for
// byte port I/O, CPU->PIC acknowledge pulses, peripheral interrupt line
// changes, 8N1 frames decoded from the top-level uart_txd_o pin, final EAX
// and RAM window) to stdout. The Python checker decides pass/fail from its
// own reference model. ASCII only.
`timescale 1ns/1ps
module tb_soc_b_monitor;
  import xianli32_pkg::*;

  localparam int PROG_WORDS = 1024;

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
  logic        uart_txd;
  logic        uart_rxd;

  integer cyc;
  string  hex_file;
  integer timeout_cycles;
  integer settle_cycles;
  integer tx_div;
  integer rx_start;
  integer rx_div;
  integer rx_b0, rx_b1, rx_b2, rx_b3;
  integer rx_en;
  integer trace_en;
  integer i;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  xianli32_soc #(
    .MEM_AW(16),
    .TRACE_LEVEL(TRACE_COMPACT)
  ) dut (
    .clk_i       (clk),
    .rst_ni      (rst_n),
    .boot_we_i   (boot_we),
    .boot_waddr_i(boot_waddr),
    .boot_wdata_i(boot_wdata),
    .dbg_reg_i   (dbg_reg),
    .dbg_data_o  (dbg_data),
    .trace_o     (trace),
    .exc_trace_o (exc_trace),
    .halted_o    (halted),
    .uart_txd_o  (uart_txd),
    .uart_rxd_i  (uart_rxd)
  );

  // ---------------------------------------------------------------------
  // Cycle-stamped observers (all sample pre-edge values at posedge clk).
  // ---------------------------------------------------------------------
  logic [7:0]  last_pic_vec;
  logic        last_pit_irq, last_uart_irq, last_pic_int, last_ack;
  logic        sig_init;
  integer      exc_count;
  integer      trace_count;

  always @(posedge clk) begin
    if (!rst_n) begin
      cyc          = 0;
      exc_count    = 0;
      trace_count  = 0;
      sig_init     = 1'b0;
      last_pic_vec = 8'h00;
      last_pit_irq = 1'b0;
      last_uart_irq= 1'b0;
      last_pic_int = 1'b0;
      last_ack     = 1'b0;
    end else begin
      cyc = cyc + 1;
      // Byte port-I/O request accepted at this edge.
      if (dut.io_accept === 1'b1) begin
        $display("IO_REQ cyc=%0d wr=%0d addr=0x%04x wdata=0x%02x size=%0d", cyc,
                 dut.cpu_io_req.write, dut.cpu_io_req.addr[15:0],
                 dut.cpu_io_req.wdata[7:0], dut.cpu_io_req.size);
      end
      // Port-I/O response presented to the core in this cycle.
      if (dut.io_busy_q === 1'b1) begin
        $display("IO_RSP cyc=%0d rdata=0x%02x", cyc, dut.io_rdata_q[7:0]);
      end
      // Interrupt-line transitions.
      if (!sig_init ||
          dut.pit_irq !== last_pit_irq || dut.uart_irq !== last_uart_irq ||
          dut.pic_int !== last_pic_int || dut.pic_int_vec !== last_pic_vec) begin
        $display("SIG cyc=%0d pit_irq=%0d uart_irq=%0d pic_int=%0d pic_vec=0x%02x",
                 cyc, dut.pit_irq, dut.uart_irq, dut.pic_int, dut.pic_int_vec);
        sig_init      = 1'b1;
        last_pit_irq  = dut.pit_irq;
        last_uart_irq = dut.uart_irq;
        last_pic_int  = dut.pic_int;
        last_pic_vec  = dut.pic_int_vec;
      end
      // CPU acknowledge pulse seen by the PIC at this edge.
      if (dut.cpu_int_ack === 1'b1) begin
        $display("ACK cyc=%0d vec=0x%02x pic_int=%0d pic_vec=0x%02x", cyc,
                 dut.pic_int_vec, dut.pic_int, dut.pic_int_vec);
      end
      if (trace.valid === 1'b1) trace_count = trace_count + 1;
      if (exc_trace.valid === 1'b1) begin
        exc_count = exc_count + 1;
        $display("EXC cyc=%0d vec=0x%02x err=0x%08x saved_eip=0x%08x", cyc,
                 exc_trace.vector, exc_trace.error_code, exc_trace.saved_eip);
      end
    end
  end

  // ---------------------------------------------------------------------
  // Independent 8N1 decoder sampling only the top-level uart_txd_o pin.
  // tx_div = value of {DLM, DLL} the program is expected to have programmed;
  // one bit time is 16*tx_div clk cycles.
  // ---------------------------------------------------------------------
  logic [7:0] rx_buf [0:63];
  integer     rx_count;
  integer     frame_err;
  integer     bit_clks;
  integer     half_clks;
  integer     rx_state;
  integer     rx_cnt;
  integer     rx_bit_idx;
  logic [7:0] rx_shift;
  logic       txd_prev;
  logic       txd_s;
  integer     rxc;

  always @(posedge clk) begin
    if (!rst_n) begin
      rx_state  = 0;
      txd_prev  = 1'b1;
      rx_cnt    = 0;
      rx_bit_idx= 0;
      rx_shift  = 8'h00;
      rx_count  = 0;
      frame_err = 0;
      rxc       = 0;
    end else begin
      rxc = rxc + 1;
      txd_s = txd_prev;
      txd_prev = uart_txd;
      case (rx_state)
        0: begin // idle, wait for falling edge
          if (txd_s === 1'b1 && uart_txd === 1'b0) begin
            rx_state = 1;
            rx_cnt   = half_clks - 1;
          end
        end
        1: begin // start bit middle
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b0) begin
              rx_state   = 2;
              rx_bit_idx = 0;
              rx_cnt     = bit_clks - 1;
            end else begin
              rx_state = 0;
            end
          end else rx_cnt = rx_cnt - 1;
        end
        2: begin // data bits LSB first
          if (rx_cnt == 0) begin
            rx_shift[rx_bit_idx] = uart_txd;
            rx_cnt = bit_clks - 1;
            if (rx_bit_idx == 7) rx_state = 3;
            else rx_bit_idx = rx_bit_idx + 1;
          end else rx_cnt = rx_cnt - 1;
        end
        default: begin // stop bit
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b1) begin
              if (rx_count < 64) rx_buf[rx_count] = rx_shift;
              $display("RX cyc=%0d idx=%0d byte=0x%02x stop=1", rxc, rx_count, rx_shift);
              rx_count = rx_count + 1;
            end else begin
              frame_err = frame_err + 1;
              $display("RX_ERR cyc=%0d idx=%0d byte=0x%02x stop=0", rxc, rx_count, rx_shift);
            end
            rx_state = 0;
            rx_cnt   = 0;
          end else rx_cnt = rx_cnt - 1;
        end
      endcase
    end
  end

  // ---------------------------------------------------------------------
  // Optional external serial input driver on the top-level uart_rxd_i pin.
  // ---------------------------------------------------------------------
  task automatic send_byte(input [7:0] b);
    integer k;
    begin
      uart_rxd = 1'b0; // start bit
      repeat (bit_clks) @(negedge clk);
      for (k = 0; k < 8; k = k + 1) begin
        uart_rxd = b[k];
        repeat (bit_clks) @(negedge clk);
      end
      uart_rxd = 1'b1; // stop bit
      repeat (bit_clks * 3) @(negedge clk);
    end
  endtask

  // Record the serial input pin waveform (pre-edge value at each posedge
  // where it differs from the previously recorded level).
  logic rxd_log_prev;
  logic rxd_log_init;
  integer rxd_cyc;
  always @(posedge clk) begin
    if (!rst_n) begin
      rxd_log_prev = 1'b1;
      rxd_log_init = 1'b0;
      rxd_cyc      = 0;
    end else begin
      rxd_cyc = rxd_cyc + 1;
      if (!rxd_log_init || uart_rxd !== rxd_log_prev) begin
        $display("RXD cyc=%0d level=%0d", rxd_cyc, uart_rxd);
        rxd_log_prev = uart_rxd;
        rxd_log_init = 1'b1;
      end
    end
  end

  // ---------------------------------------------------------------------
  // RAM window reader (same bank mapping as the dmem port).
  // ---------------------------------------------------------------------
  function automatic logic [31:0] ram_dword(input logic [31:0] baddr);
    case (baddr[3:2])
      2'd0:    ram_dword = dut.u_ram.bank0[baddr[17:4]];
      2'd1:    ram_dword = dut.u_ram.bank1[baddr[17:4]];
      2'd2:    ram_dword = dut.u_ram.bank2[baddr[17:4]];
      default: ram_dword = dut.u_ram.bank3[baddr[17:4]];
    endcase
  endfunction

  task automatic boot_word(input logic [31:0] baddr, input logic [31:0] wdata);
    begin
      @(negedge clk);
      boot_we    = 1'b1;
      boot_waddr = baddr[17:2];
      boot_wdata = wdata;
      @(posedge clk);
      #1;
      boot_we    = 1'b0;
    end
  endtask

  logic [31:0] image [0:PROG_WORDS-1];
  logic [31:0] img_word;
  integer      fd;
  integer      r;
  logic [31:0] addr32;
  integer      wait_cycles;

  initial begin
    hex_file      = "";
    timeout_cycles= 200000;
    settle_cycles = 64;
    tx_div        = 1;
    rx_start      = 0;
    rx_div        = 2;
    rx_en         = 0;
    rx_b0 = -1; rx_b1 = -1; rx_b2 = -1; rx_b3 = -1;
    trace_en      = 0;
    if (!$value$plusargs("hex=%s", hex_file)) begin
      $display("FATAL no +hex=<path> plusarg");
      $finish;
    end
    r = $value$plusargs("timeout=%d", timeout_cycles);
    r = $value$plusargs("settle=%d", settle_cycles);
    r = $value$plusargs("tx_div=%d", tx_div);
    r = $value$plusargs("rx_start=%d", rx_start);
    r = $value$plusargs("rx_div=%d", rx_div);
    r = $value$plusargs("rx0=%h", rx_b0);
    r = $value$plusargs("rx1=%h", rx_b1);
    r = $value$plusargs("rx2=%h", rx_b2);
    r = $value$plusargs("rx3=%h", rx_b3);
    if (rx_b0 >= 0) rx_en = 1;
    if (tx_div < 1) tx_div = 1;
    if (rx_div < 1) rx_div = 1;
    bit_clks  = 16 * tx_div;
    half_clks = bit_clks / 2;

    rst_n      = 1'b0;
    boot_we    = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg    = DBG_EAX;
    uart_rxd   = 1'b1;

    for (i = 0; i < PROG_WORDS; i = i + 1) image[i] = 32'd0;
    $readmemh(hex_file, image);

    // Reset stub at FFFFFFF0: cli; xor ax,ax; mov ss,ax; mov sp,0x7000;
    // mov ds,ax; jmp far 0000:0000
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);
    for (i = 0; i < PROG_WORDS; i = i + 1) boot_word(i * 4, image[i]);

    @(negedge clk);
    rst_n = 1'b1;

    fork
      begin : rx_driver
        if (rx_en != 0) begin
          wait (rst_n === 1'b1);
          wait (cyc >= rx_start);
          if (rx_b0 >= 0) send_byte(rx_b0[7:0]);
          if (rx_b1 >= 0) send_byte(rx_b1[7:0]);
          if (rx_b2 >= 0) send_byte(rx_b2[7:0]);
          if (rx_b3 >= 0) send_byte(rx_b3[7:0]);
        end
      end
    join_none

    while (halted !== 1'b1 && cyc < timeout_cycles) @(posedge clk);
    #1;
    if (halted === 1'b1) begin
      repeat (settle_cycles) @(posedge clk);
      #1;
    end
    dbg_reg = DBG_EAX;
    #1;
    $display("END halted=%0d cycles=%0d traces=%0d exc=%0d eax=0x%08x rx_count=%0d frame_err=%0d bit_clks=%0d",
             halted, cyc, trace_count, exc_count, dbg_data, rx_count, frame_err, bit_clks);
    for (i = 0; i < 64; i = i + 1) begin
      addr32 = 32'h0000_0E00 + i * 4;
      $display("RAM addr=0x%08x data=0x%08x", addr32, ram_dword(addr32));
    end
    $finish;
  end

endmodule
