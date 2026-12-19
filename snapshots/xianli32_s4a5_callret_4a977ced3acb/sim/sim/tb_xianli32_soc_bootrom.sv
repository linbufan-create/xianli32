// tb_xianli32_soc_bootrom.sv -- optional on-chip boot ROM test.
// Instantiates xianli32_soc with BOOT_ROM_ENABLE=1 and performs NO memory
// preload at all (boot_we_i stays 0, boot_waddr/wdata are 0). After reset
// the real core must fetch its first instructions from the ROM at the x86
// reset vector FFFFFFF0, where the generated reset stub does
// `cli; jmp near 0x0000` inside the reset CS base 0xFFFF0000. The ROM
// program initializes COM1 and transmits the same ASCII marker using
// immediates only (no DS/stack).
// As in tb_xianli32_soc_uart, an independent clocked 8N1 decoder samples
// ONLY the top-level uart_txd_o pin (16 clk per bit, divisor 1) and asserts
// the full 19-byte marker, zero framing errors, EAX=55415254, zero
// exceptions, and CS base still 0xFFFF0000 at halt.
// ASCII only.
`timescale 1ns/1ps
module tb_xianli32_soc_bootrom;
  import xianli32_pkg::*;

  localparam int UART_DIVISOR = 1;
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int EXP_LEN = 19;
  localparam logic [7:0] EXPECTED [0:EXP_LEN-1] = '{
    8'h58, 8'h49, 8'h41, 8'h4E, 8'h4C, 8'h49, 8'h33, 8'h32, 8'h2D,
    8'h53, 8'h4F, 8'h43, 8'h2D, 8'h50, 8'h41, 8'h53, 8'h53,
    8'h0D, 8'h0A
  }; // "XIANLI32-SOC-PASS\r\n"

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

  initial clk = 1'b0;
  always #5 clk = ~clk;

  xianli32_soc #(
    .MEM_AW           (16),
    .TRACE_LEVEL      (TRACE_COMPACT),
    .BOOT_ROM_ENABLE  (1'b1)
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

  integer tr_count;
  integer exc_count;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tr_count  <= 0;
      exc_count <= 0;
    end else begin
      if (trace.valid)     tr_count  <= tr_count + 1;
      if (exc_trace.valid) exc_count <= exc_count + 1;
    end
  end

  // Independent 8N1 decoder on the top-level TX pin only.
  typedef enum logic [1:0] {
    RX_IDLE  = 2'd0,
    RX_START = 2'd1,
    RX_DATA  = 2'd2,
    RX_STOP  = 2'd3
  } rx_state_t;

  rx_state_t  rx_state;
  logic       txd_prev;
  integer     rx_cnt;
  integer     rx_bit_idx;
  logic [7:0] rx_shift;
  logic [7:0] rx_buf [0:63];
  integer     rx_count;
  integer     frame_err;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state   <= RX_IDLE;
      txd_prev   <= 1'b1;
      rx_cnt     <= 0;
      rx_bit_idx <= 0;
      rx_shift   <= 8'h00;
      rx_count   <= 0;
      frame_err  <= 0;
    end else begin
      txd_prev <= uart_txd;
      case (rx_state)
        RX_IDLE: begin
          if (txd_prev === 1'b1 && uart_txd === 1'b0) begin
            rx_state <= RX_START;
            rx_cnt   <= HALF_CLKS - 1;
          end
        end
        RX_START: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b0) begin
              rx_state   <= RX_DATA;
              rx_bit_idx <= 0;
              rx_cnt     <= BIT_CLKS - 1;
            end else begin
              rx_state <= RX_IDLE;
            end
          end else begin
            rx_cnt <= rx_cnt - 1;
          end
        end
        RX_DATA: begin
          if (rx_cnt == 0) begin
            rx_shift[rx_bit_idx] <= uart_txd;
            rx_cnt <= BIT_CLKS - 1;
            if (rx_bit_idx == 7) rx_state   <= RX_STOP;
            else                 rx_bit_idx <= rx_bit_idx + 1;
          end else begin
            rx_cnt <= rx_cnt - 1;
          end
        end
        RX_STOP: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b1) begin
              if (rx_count < 64) rx_buf[rx_count] <= rx_shift;
              rx_count <= rx_count + 1;
              $display("UART_RX_FRAME %0d byte=0x%02x stop=1", rx_count, rx_shift);
            end else begin
              frame_err <= frame_err + 1;
              $display("UART_RX_FRAME_ERROR byte=0x%02x stop=%b", rx_shift, uart_txd);
            end
            rx_state <= RX_IDLE;
            rx_cnt   <= 0;
          end else begin
            rx_cnt <= rx_cnt - 1;
          end
        end
        default: rx_state <= RX_IDLE;
      endcase
    end
  end

  integer i;
  integer timeout_cycles;
  integer mismatch;
  logic [31:0] cs_base_at_halt;
  logic [31:0] eip_at_halt;

  initial begin
    rst_n       = 1'b0;
    boot_we     = 1'b0;   // no preload, ever
    boot_waddr  = 16'd0;
    boot_wdata  = 32'd0;
    dbg_reg     = DBG_EAX;
    uart_rxd    = 1'b1;

    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    timeout_cycles = 0;
    while ((halted !== 1'b1) && (timeout_cycles < 200000)) begin
      @(posedge clk);
      #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (halted !== 1'b1) begin
      $display("RESULT FAIL: boot ROM program timed out after %0d cycles, traces=%0d rx_bytes=%0d",
               timeout_cycles, tr_count, rx_count);
      $fatal(1);
    end
    repeat (32) @(posedge clk);
    #1;

    if (exc_count != 0) begin
      $display("RESULT FAIL: unexpected exception trace count=%0d", exc_count);
      $fatal(1);
    end
    if (tr_count < 100) begin
      $display("RESULT FAIL: too few committed instructions (%0d)", tr_count);
      $fatal(1);
    end
    dbg_reg = DBG_EAX;
    #1;
    if (dbg_data !== 32'h5541_5254) begin
      $display("RESULT FAIL: boot ROM program EAX=%08x expected=55415254 (rx_bytes=%0d)", dbg_data, rx_count);
      $fatal(1);
    end
    dbg_reg = DBG_CS_BASE;
    #1;
    cs_base_at_halt = dbg_data;
    if (cs_base_at_halt !== 32'hFFFF_0000) begin
      $display("RESULT FAIL: CS base at halt=%08x expected=FFFF0000", cs_base_at_halt);
      $fatal(1);
    end
    dbg_reg = DBG_EIP;
    #1;
    eip_at_halt = dbg_data;
    if (eip_at_halt > 32'h0000_FFFF) begin
      $display("RESULT FAIL: EIP at halt=%08x outside 64 KiB ROM segment", eip_at_halt);
      $fatal(1);
    end
    if (frame_err != 0) begin
      $display("RESULT FAIL: UART framing errors=%0d", frame_err);
      $fatal(1);
    end
    if (rx_count != EXP_LEN) begin
      $display("RESULT FAIL: decoded %0d UART bytes expected %0d", rx_count, EXP_LEN);
      $fatal(1);
    end
    mismatch = 0;
    for (i = 0; i < EXP_LEN; i = i + 1) begin
      if (rx_buf[i] !== EXPECTED[i]) begin
        $display("RESULT FAIL: UART byte[%0d]=0x%02x expected=0x%02x", i, rx_buf[i], EXPECTED[i]);
        mismatch = mismatch + 1;
      end
    end
    if (mismatch != 0) begin
      $display("RESULT FAIL: UART marker mismatch in %0d byte(s)", mismatch);
      $fatal(1);
    end

    $write("UART_RX_TEXT: ");
    for (i = 0; i < EXP_LEN; i = i + 1) $write("%c", rx_buf[i]);
    $write("\n");
    $display("UART_RX_8N1: %0d bytes decoded from uart_txd_o, bit_clks=%0d, framing_errors=%0d",
             rx_count, BIT_CLKS, frame_err);
    $display("BOOT_ROM_EVIDENCE: boot_we_i never asserted; halt EIP=%08x CS_BASE=%08x",
             eip_at_halt, cs_base_at_halt);
    $display("RESULT PASS: xianli32_soc BOOT_ROM_ENABLE=1 cold boot from FFFFFFF0 with zero RAM preload, marker XIANLI32-SOC-PASS, %0d bytes, CS_BASE=%08x, traces=%0d, cycles=%0d",
             rx_count, cs_base_at_halt, tr_count, timeout_cycles);
    $finish;
  end

endmodule
