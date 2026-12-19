// xianli32_uart16550.sv -- compact 16550-compatible UART for Xianli-32.
// ASCII only, synthesizable SystemVerilog, no vendor IP.
//
// Byte-wide register slave interface (cs_i, we_i, addr_i, wdata_i, rdata_o)
// plus serial pins txd_o / rxd_i and level interrupt irq_o. Reads are
// combinational; side effects (RBR pop, LSR error clear, IIR THRE ack,
// MSR delta clear) happen on the rising clock edge of each bus read cycle
// (cs_i && !we_i). Hold cs_i for exactly one clock per read.
//
// Baud timing:
//   divisor   = {DLM, DLL} (16-bit latch, reset to DEFAULT_DIVISOR)
//   tick      = one clk_i pulse every max(divisor, 1) clocks
//               (divisor == 0 behaves as 65536 clocks)
//   1 bit     = 16 ticks  ->  bit time = 16 * divisor clk_i cycles
//   baud      = f(clk_i) / (16 * divisor)
//   8N1 frame = start(0), 8 data bits LSB first, stop(1) = 10 bit times.
//
// Register map (addr_i[2:0], DLAB = LCR[7]):
//   0  THR (wr) / RBR (rd)        DLAB=1: DLL
//   1  IER (wr/rd, bits 3:0 only) DLAB=1: DLM
//   2  FCR (wr) / IIR (rd)        FCR bit0 FIFO enable, bit1 RX FIFO clear,
//                                 bit2 TX FIFO clear; FCR bits 7:6 trigger
//                                 level are ignored (RDA fires on any byte)
//   3  LCR (wr/rd, all 8 bits stored; DLAB = LCR[7])
//   4  MCR (wr/rd, bits 4:0: DTR, RTS, OUT1, OUT2, LOOP)
//   5  LSR (rd only, bit7 = error in FIFO when FIFO enabled)
//   6  MSR (rd only, delta bits 3:0 clear on read)
//   7  SCR (wr/rd, 8-bit scratch)
//
// Limits: serial format is fixed 8N1 (PE reads 0; data-size/stop/parity
// bits of LCR are stored for readback only). LCR resets to 8'h03 (8N1).
// Transmit break (LCR[6]) is not generated. Modem pins are not brought
// out: external modem inputs are tied inactive; loopback MCR[4] feeds
// {MCR[3], MCR[2], MCR[0], MCR[1]} back as {DCD, RI, DSR, CTS}. irq_o is
// not gated by MCR OUT2. RX FIFO depth is 16 bytes when FCR[0]=1 and
// 1 byte when FCR[0]=0. OE/FE/BI are sticky until LSR read (or RX FIFO
// clear) and describe the most recent received frame. Empty RBR reads
// return 8'h00 without popping. Reading IIR clears the pending THRE
// interrupt request latch; RDA/RLS/MSI are level indications.

`ifndef XIANLI32_UART16550_SV
`define XIANLI32_UART16550_SV

// No `timescale directive here on purpose: the rest of the RTL has none,
// and mixing a timescale into the SoC lint triggers -Wall TIMESCALEMOD.
// Testbenches set their own timescale; the UART itself is purely clocked.

module xianli32_uart16550 #(
  parameter int unsigned DEFAULT_DIVISOR = 12
) (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        cs_i,
  input  logic        we_i,
  input  logic [2:0]  addr_i,
  input  logic [7:0]  wdata_i,
  output logic [7:0]  rdata_o,
  output logic        txd_o,
  input  logic        rxd_i,
  output logic        irq_o
);

  localparam logic [15:0] DIV_RESET = 16'(DEFAULT_DIVISOR);
  localparam logic [7:0]  LCR_RESET = 8'h03;

  typedef enum logic {
    TX_IDLE   = 1'b0,
    TX_ACTIVE = 1'b1
  } tx_state_t;

  typedef enum logic [2:0] {
    RX_IDLE     = 3'd0,
    RX_START    = 3'd1,
    RX_DATA     = 3'd2,
    RX_STOP     = 3'd3,
    RX_WAITHIGH = 3'd4
  } rx_state_t;

  // ---------------------------------------------------------------------
  // Register state
  // ---------------------------------------------------------------------
  logic [7:0]  lcr;
  logic [3:0]  ier;
  logic [4:0]  mcr;
  logic [7:0]  scr;
  logic [15:0] div_latch;
  logic        fifo_en;
  logic        thre_pending;
  logic        oe, fe, bi;

  // ---------------------------------------------------------------------
  // Bus strobes
  // ---------------------------------------------------------------------
  logic wr_en, rd_en;
  logic fcr_rx_clear, fcr_tx_clear;
  logic lsr_read, iir_read, msr_read, wr_ier;

  assign wr_en        = cs_i && we_i;
  assign rd_en        = cs_i && !we_i;
  assign fcr_rx_clear = wr_en && (addr_i == 3'd2) && wdata_i[1];
  assign fcr_tx_clear = wr_en && (addr_i == 3'd2) && wdata_i[2];
  assign lsr_read     = rd_en && (addr_i == 3'd5);
  assign iir_read     = rd_en && (addr_i == 3'd2);
  assign msr_read     = rd_en && (addr_i == 3'd6);
  assign wr_ier       = wr_en && (addr_i == 3'd1) && !lcr[7];

  // ---------------------------------------------------------------------
  // 16x baud tick generator: one tick pulse every max(divisor, 1) clocks
  // ---------------------------------------------------------------------
  logic [15:0] tick_cnt;
  logic [15:0] tick_limit;
  logic        tick;

  assign tick_limit = (div_latch == 16'd0) ? 16'hFFFF : (div_latch - 16'd1);
  assign tick       = (tick_cnt >= tick_limit);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      tick_cnt <= 16'd0;
    end else if (tick) begin
      tick_cnt <= 16'd0;
    end else begin
      tick_cnt <= tick_cnt + 16'd1;
    end
  end

  // ---------------------------------------------------------------------
  // Transmitter: 16-byte (or 1-byte) TX FIFO + 8N1 shift FSM
  // ---------------------------------------------------------------------
  logic [7:0] tx_fifo [0:15];
  logic [3:0] tx_wr_ptr, tx_rd_ptr;
  logic [4:0] tx_count;
  logic       tx_full, tx_push, tx_pop;

  tx_state_t  tx_state;
  logic [8:0] tx_shift;
  logic [3:0] tx_bits_left;
  logic [3:0] tx_tick_cnt;
  logic       txd_q;

  assign tx_full = fifo_en ? (tx_count == 5'd16) : (tx_count != 5'd0);
  assign tx_push = wr_en && (addr_i == 3'd0) && !lcr[7] && !tx_full;
  assign tx_pop  = (tx_state == TX_IDLE) && (tx_count != 5'd0);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      tx_wr_ptr <= 4'd0;
      tx_rd_ptr <= 4'd0;
      tx_count  <= 5'd0;
    end else if (fcr_tx_clear) begin
      tx_wr_ptr <= 4'd0;
      tx_rd_ptr <= 4'd0;
      tx_count  <= 5'd0;
    end else begin
      case ({tx_push, tx_pop})
        2'b10:   tx_count <= tx_count + 5'd1;
        2'b01:   tx_count <= tx_count - 5'd1;
        default: ;
      endcase
      if (tx_push) tx_wr_ptr <= tx_wr_ptr + 4'd1;
      if (tx_pop)  tx_rd_ptr <= tx_rd_ptr + 4'd1;
    end
  end

  // FIFO storage has no reset (BRAM/logic friendly); it is only read
  // when the corresponding count is non-zero.
  always_ff @(posedge clk_i) begin
    if (tx_push) tx_fifo[tx_wr_ptr] <= wdata_i;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      tx_state     <= TX_IDLE;
      tx_shift     <= 9'h1FF;
      tx_bits_left <= 4'd0;
      tx_tick_cnt  <= 4'd0;
      txd_q        <= 1'b1;
    end else if (tx_state == TX_IDLE) begin
      tx_tick_cnt <= 4'd0;
      if (tx_count != 5'd0) begin
        // Start bit goes out now; tx_shift[7:0] = data (LSB first),
        // tx_shift[8] = stop bit, shifted up with ones.
        tx_shift     <= {1'b1, tx_fifo[tx_rd_ptr]};
        tx_bits_left <= 4'd9;
        txd_q        <= 1'b0;
        tx_state     <= TX_ACTIVE;
      end else begin
        txd_q <= 1'b1;
      end
    end else if (tick) begin
      if (tx_tick_cnt == 4'd15) begin
        tx_tick_cnt <= 4'd0;
        if (tx_bits_left != 4'd0) begin
          txd_q        <= tx_shift[0];
          tx_shift     <= {1'b1, tx_shift[8:1]};
          tx_bits_left <= tx_bits_left - 4'd1;
        end else begin
          txd_q    <= 1'b1;
          tx_state <= TX_IDLE;
        end
      end else begin
        tx_tick_cnt <= tx_tick_cnt + 4'd1;
      end
    end
  end

  // ---------------------------------------------------------------------
  // Receiver: 2-FF synchronizer, 16x oversampling, 8N1 shift FSM, RX FIFO
  // ---------------------------------------------------------------------
  logic [1:0] rx_sync;
  logic       rx_line;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) rx_sync <= 2'b11;
    else         rx_sync <= {rx_sync[0], rxd_i};
  end

  // Serial output pin and receiver input, with MCR[4] internal loopback:
  // loopback holds txd_o high and echoes the internal TX bit stream into
  // the receiver.
  assign rx_line = mcr[4] ? txd_q : rx_sync[1];
  assign txd_o   = mcr[4] ? 1'b1  : txd_q;

  rx_state_t  rx_state;
  logic [7:0] rx_shift;
  logic [2:0] rx_bit_idx;
  logic [3:0] rx_tick_cnt;

  logic [7:0] rx_fifo [0:15];
  logic [3:0] rx_wr_ptr, rx_rd_ptr;
  logic [4:0] rx_count;
  logic       rx_full, rx_push, rx_pop;
  logic       rx_byte_done, rx_stop_bit;

  assign rx_full      = fifo_en ? (rx_count == 5'd16) : (rx_count != 5'd0);
  assign rx_byte_done = (rx_state == RX_STOP) && tick && (rx_tick_cnt == 4'd15);
  assign rx_stop_bit  = rx_line;
  assign rx_push      = rx_byte_done && !rx_full && !fcr_rx_clear;
  assign rx_pop       = rd_en && (addr_i == 3'd0) && !lcr[7] && (rx_count != 5'd0);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rx_state    <= RX_IDLE;
      rx_shift    <= 8'h00;
      rx_bit_idx  <= 3'd0;
      rx_tick_cnt <= 4'd0;
    end else begin
      case (rx_state)
        RX_IDLE: begin
          rx_tick_cnt <= 4'd0;
          if (!rx_line) rx_state <= RX_START;
        end
        RX_START: begin
          // Wait 8 ticks to the middle of the start bit and validate it.
          if (tick) begin
            if (rx_tick_cnt == 4'd7) begin
              rx_tick_cnt <= 4'd0;
              if (!rx_line) begin
                rx_state   <= RX_DATA;
                rx_bit_idx <= 3'd0;
                rx_shift   <= 8'h00;
              end else begin
                rx_state <= RX_IDLE;
              end
            end else begin
              rx_tick_cnt <= rx_tick_cnt + 4'd1;
            end
          end
        end
        RX_DATA: begin
          // Sample each data bit 16 ticks after the previous one.
          if (tick) begin
            if (rx_tick_cnt == 4'd15) begin
              rx_tick_cnt          <= 4'd0;
              rx_shift[rx_bit_idx] <= rx_line;
              if (rx_bit_idx == 3'd7) rx_state   <= RX_STOP;
              else                    rx_bit_idx <= rx_bit_idx + 3'd1;
            end else begin
              rx_tick_cnt <= rx_tick_cnt + 4'd1;
            end
          end
        end
        RX_STOP: begin
          if (tick) begin
            if (rx_tick_cnt == 4'd15) begin
              rx_tick_cnt <= 4'd0;
              // Valid stop bit: ready for the next start bit right away.
              // Bad stop bit: wait for the line to return high so the
              // remainder of the low stop bit is not taken as a start.
              rx_state <= rx_line ? RX_IDLE : RX_WAITHIGH;
            end else begin
              rx_tick_cnt <= rx_tick_cnt + 4'd1;
            end
          end
        end
        RX_WAITHIGH: begin
          rx_tick_cnt <= 4'd0;
          if (rx_line) rx_state <= RX_IDLE;
        end
        default: begin
          rx_state    <= RX_IDLE;
          rx_tick_cnt <= 4'd0;
        end
      endcase
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rx_wr_ptr <= 4'd0;
      rx_rd_ptr <= 4'd0;
      rx_count  <= 5'd0;
    end else if (fcr_rx_clear) begin
      rx_wr_ptr <= 4'd0;
      rx_rd_ptr <= 4'd0;
      rx_count  <= 5'd0;
    end else begin
      case ({rx_push, rx_pop})
        2'b10:   rx_count <= rx_count + 5'd1;
        2'b01:   rx_count <= rx_count - 5'd1;
        default: ;
      endcase
      if (rx_push) rx_wr_ptr <= rx_wr_ptr + 4'd1;
      if (rx_pop)  rx_rd_ptr <= rx_rd_ptr + 4'd1;
    end
  end

  always_ff @(posedge clk_i) begin
    if (rx_push) rx_fifo[rx_wr_ptr] <= rx_shift;
  end

  // Receiver line status error flags: sticky until LSR read / RX clear.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      oe <= 1'b0;
      fe <= 1'b0;
      bi <= 1'b0;
    end else begin
      if (lsr_read || fcr_rx_clear) begin
        oe <= 1'b0;
        fe <= 1'b0;
        bi <= 1'b0;
      end
      if (rx_byte_done && !fcr_rx_clear) begin
        if (rx_full) oe <= 1'b1;
        fe <= !rx_stop_bit;
        bi <= !rx_stop_bit && (rx_shift == 8'h00);
      end
    end
  end

  // ---------------------------------------------------------------------
  // Configuration registers
  // ---------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      lcr       <= LCR_RESET;
      ier       <= 4'h0;
      mcr       <= 5'h00;
      scr       <= 8'h00;
      div_latch <= DIV_RESET;
      fifo_en   <= 1'b0;
    end else if (wr_en) begin
      case (addr_i)
        3'd0: if (lcr[7]) div_latch[7:0]  <= wdata_i;
        3'd1: if (lcr[7]) div_latch[15:8] <= wdata_i;
              else        ier             <= wdata_i[3:0];
        3'd2: fifo_en <= wdata_i[0];
        3'd3: lcr     <= wdata_i;
        3'd4: mcr     <= wdata_i[4:0];
        3'd7: scr     <= wdata_i;
        default: ;
      endcase
    end
  end

  // ---------------------------------------------------------------------
  // THRE interrupt request latch
  // Set when THRE rises (TX FIFO becomes empty) or when IER.ETBEI is
  // switched on while THRE is already 1; cleared by reading IIR.
  // ---------------------------------------------------------------------
  logic thre_now, thre_rise, ier_thre_rise;

  assign thre_now      = (tx_count == 5'd0);
  assign thre_rise     = (tx_pop && (tx_count == 5'd1) && !tx_push) ||
                         (fcr_tx_clear && (tx_count != 5'd0));
  assign ier_thre_rise = wr_ier && wdata_i[1] && !ier[1];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      thre_pending <= 1'b0;
    end else begin
      if (iir_read) thre_pending <= 1'b0;
      if (thre_rise || (ier_thre_rise && thre_now)) thre_pending <= 1'b1;
    end
  end

  // ---------------------------------------------------------------------
  // Modem status: external inputs inactive, loopback reflects MCR outputs.
  // Delta bits are set on any change of the corresponding status input
  // (TERI is simplified to any change of RI) and clear on MSR read.
  // ---------------------------------------------------------------------
  logic [3:0] msr_line, msr_line_q, msr_delta;

  assign msr_line = mcr[4] ? {mcr[3], mcr[2], mcr[0], mcr[1]} : 4'b0000;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      msr_line_q <= 4'h0;
      msr_delta  <= 4'h0;
    end else begin
      msr_line_q <= msr_line;
      msr_delta  <= (msr_read ? 4'h0 : msr_delta) | (msr_line ^ msr_line_q);
    end
  end

  // ---------------------------------------------------------------------
  // Interrupt priority encoder, status words, read mux
  // ---------------------------------------------------------------------
  logic       rls_irq, rda_irq, thre_irq, msi_irq;
  logic [7:0] lsr_val, msr_val, iir_val;
  logic [1:0] iir_fifo_bits;

  assign rls_irq       = ier[2] && (oe || fe || bi);
  assign rda_irq       = ier[0] && (rx_count != 5'd0);
  assign thre_irq      = ier[1] && thre_now && thre_pending;
  assign msi_irq       = ier[3] && (|msr_delta);
  assign irq_o         = rls_irq || rda_irq || thre_irq || msi_irq;
  assign iir_fifo_bits = fifo_en ? 2'b11 : 2'b00;

  always_comb begin
    if (rls_irq)       iir_val = {iir_fifo_bits, 2'b00, 4'b0110};
    else if (rda_irq)  iir_val = {iir_fifo_bits, 2'b00, 4'b0100};
    else if (thre_irq) iir_val = {iir_fifo_bits, 2'b00, 4'b0010};
    else if (msi_irq)  iir_val = {iir_fifo_bits, 2'b00, 4'b0000};
    else               iir_val = {iir_fifo_bits, 2'b00, 4'b0001};
  end

  assign lsr_val = {
    fifo_en && (fe || bi),           // bit7: error in RCVR FIFO
    (tx_state == TX_IDLE) && thre_now, // bit6: TEMT
    thre_now,                        // bit5: THRE
    bi,                              // bit4: BI
    fe,                              // bit3: FE
    1'b0,                            // bit2: PE (fixed 8N1, no parity)
    oe,                              // bit1: OE
    (rx_count != 5'd0)               // bit0: DR
  };

  assign msr_val = {msr_line, msr_delta};

  always_comb begin
    rdata_o = 8'h00;
    if (cs_i && !we_i) begin
      case (addr_i)
        3'd0:    rdata_o = lcr[7] ? div_latch[7:0]
                                  : ((rx_count != 5'd0) ? rx_fifo[rx_rd_ptr] : 8'h00);
        3'd1:    rdata_o = lcr[7] ? div_latch[15:8] : {4'b0000, ier};
        3'd2:    rdata_o = iir_val;
        3'd3:    rdata_o = lcr;
        3'd4:    rdata_o = {3'b000, mcr};
        3'd5:    rdata_o = lsr_val;
        3'd6:    rdata_o = msr_val;
        3'd7:    rdata_o = scr;
        default: rdata_o = 8'h00;
      endcase
    end
  end

endmodule : xianli32_uart16550

`endif // XIANLI32_UART16550_SV
