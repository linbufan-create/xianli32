// tb_xianli32_uart16550.sv -- self-checking unit test for xianli32_uart16550.
// ASCII only. DEFAULT_DIVISOR=4: one 16x tick = 4 clk_i cycles, one bit
// time = 16 ticks = 64 clk_i cycles. The TX monitor decodes txd_o at
// mid-bit; rx_send bit-bangs rxd_i at the same 16*DIV rate.

`timescale 1ns/1ps

module tb_xianli32_uart16550;

  localparam int DIV      = 4;
  localparam int BIT_CLKS = 16 * DIV;

  logic       clk;
  logic       rst_n;
  logic       cs;
  logic       we;
  logic [2:0] addr;
  logic [7:0] wdata;
  logic [7:0] rdata;
  logic       txd;
  logic       rxd;
  logic       irq;

  integer     errors;
  integer     mon_wr;
  integer     mon_err;
  logic [7:0] mon_q [0:31];
  integer     i;
  integer     target;
  logic [7:0] rd;
  logic [7:0] expv;

  xianli32_uart16550 #(
    .DEFAULT_DIVISOR(DIV)
  ) dut (
    .clk_i   (clk),
    .rst_ni  (rst_n),
    .cs_i    (cs),
    .we_i    (we),
    .addr_i  (addr),
    .wdata_i (wdata),
    .rdata_o (rdata),
    .txd_o   (txd),
    .rxd_i   (rxd),
    .irq_o   (irq)
  );

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  // Watchdog so a hang cannot stall the regression.
  initial begin
    #20000000;
    $display("RESULT FAIL: xianli32_uart16550 watchdog timeout");
    $fatal(1);
  end

  // -------------------------------------------------------------------
  // TX pin monitor: decodes 8N1 frames from txd_o, recording bytes in
  // mon_q and counting start/stop bit errors in mon_err.
  // -------------------------------------------------------------------
  initial begin : tx_monitor
    logic [7:0] b;
    integer     k;
    forever begin
      @(negedge txd);
      repeat (8 * DIV) @(posedge clk);
      #1;
      if (txd !== 1'b0) begin
        mon_err = mon_err + 1;
        $display("FAIL @%0t TX monitor: start bit not low at mid-bit", $time);
      end
      b = 8'h00;
      for (k = 0; k < 8; k = k + 1) begin
        repeat (16 * DIV) @(posedge clk);
        #1;
        b[k] = txd;
      end
      repeat (16 * DIV) @(posedge clk);
      #1;
      if (txd !== 1'b1) begin
        mon_err = mon_err + 1;
        $display("FAIL @%0t TX monitor: stop bit not high at mid-bit", $time);
      end
      if (mon_wr < 32) mon_q[mon_wr] = b;
      mon_wr = mon_wr + 1;
      $display("info @%0t TX monitor frame %0d = 0x%02x", $time, mon_wr, b);
    end
  end

  // -------------------------------------------------------------------
  // Bus helpers: one clock per access, driven from negedge.
  // -------------------------------------------------------------------
  task automatic bus_write(input logic [2:0] a, input logic [7:0] d);
    @(negedge clk);
    cs    = 1'b1;
    we    = 1'b1;
    addr  = a;
    wdata = d;
    @(posedge clk);
    @(negedge clk);
    cs    = 1'b0;
    we    = 1'b0;
    addr  = 3'd0;
    wdata = 8'h00;
  endtask

  task automatic bus_read(input logic [2:0] a, output logic [7:0] d);
    @(negedge clk);
    cs    = 1'b1;
    we    = 1'b0;
    addr  = a;
    wdata = 8'h00;
    #1;
    d = rdata;
    @(posedge clk);
    @(negedge clk);
    cs   = 1'b0;
    addr = 3'd0;
  endtask

  task automatic expect8(input logic [7:0] got, input logic [7:0] exp, input string name);
    if (got !== exp) begin
      errors = errors + 1;
      $display("FAIL @%0t %s: got 0x%02x expected 0x%02x", $time, name, got, exp);
    end
  endtask

  task automatic expect1(input logic got, input logic exp, input string name);
    if (got !== exp) begin
      errors = errors + 1;
      $display("FAIL @%0t %s: got %b expected %b", $time, name, got, exp);
    end
  endtask

  // Wait until the monitor has captured `want` frames, then leave enough
  // time for the stop bit and the TEMT transition.
  task automatic wait_frames(input integer want);
    integer t;
    t = 0;
    while ((mon_wr < want) && (t < 20000)) begin
      @(posedge clk);
      t = t + 1;
    end
    if (mon_wr < want) begin
      errors = errors + 1;
      $display("FAIL @%0t timeout waiting for TX frame %0d (captured %0d)", $time, want, mon_wr);
    end
    repeat (48) @(posedge clk);
  endtask

  // -------------------------------------------------------------------
  // TX byte test: THRE/TEMT immediately after THR write, mid-frame and
  // after the stop bit, plus decoded pin data from the monitor.
  // -------------------------------------------------------------------
  task automatic tx_byte(input logic [7:0] val);
    integer     want;
    logic [7:0] lsr;
    want = mon_wr + 1;
    @(negedge clk);
    cs    = 1'b1;
    we    = 1'b1;
    addr  = 3'd0;
    wdata = val;
    @(negedge clk);
    // Byte is still in THR / FIFO: THRE=0 and TEMT=0.
    we    = 1'b0;
    addr  = 3'd5;
    wdata = 8'h00;
    #1;
    lsr = rdata;
    expect8(lsr, 8'h00, "LSR right after THR write (THRE=0,TEMT=0)");
    @(negedge clk);
    cs   = 1'b0;
    addr = 3'd0;
    // Shifter is now active and holding register/FIFO is empty.
    bus_read(3'd5, lsr);
    expect8(lsr, 8'h20, "LSR mid-frame (THRE=1,TEMT=0)");
    wait_frames(want);
    expect8(mon_q[want-1], val, "TX decoded byte on txd_o");
    bus_read(3'd5, lsr);
    expect8(lsr, 8'h60, "LSR after frame (THRE=1,TEMT=1)");
  endtask

  // -------------------------------------------------------------------
  // RX bit-bang: start(0), 8 data bits LSB first, stop bit, back to idle.
  // Every bit is driven on a negedge and lasts exactly 16*DIV clocks.
  // -------------------------------------------------------------------
  task automatic rx_send(input logic [7:0] val, input logic stop_bit);
    integer k;
    @(negedge clk);
    rxd = 1'b0;
    repeat (16 * DIV) @(negedge clk);
    for (k = 0; k < 8; k = k + 1) begin
      rxd = val[k];
      repeat (16 * DIV) @(negedge clk);
    end
    rxd = stop_bit;
    repeat (16 * DIV) @(negedge clk);
    rxd = 1'b1;
  endtask

  // -------------------------------------------------------------------
  // Main test sequence
  // -------------------------------------------------------------------
  initial begin : main
    errors  = 0;
    mon_wr  = 0;
    mon_err = 0;
    cs      = 1'b0;
    we      = 1'b0;
    addr    = 3'd0;
    wdata   = 8'h00;
    rxd     = 1'b1;
    rst_n   = 1'b0;
    repeat (6) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;
    repeat (3) @(posedge clk);

    // ---------------------------------------------------------------
    $display("-- phase 1: reset defaults");
    expect1(txd, 1'b1, "txd_o idle high after reset");
    expect1(irq, 1'b0, "irq_o low after reset");
    #1;
    expect8(rdata, 8'h00, "rdata_o zero while cs_i is low");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR after reset");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR after reset");
    bus_read(3'd1, rd); expect8(rd, 8'h00, "IER after reset");
    bus_read(3'd3, rd); expect8(rd, 8'h03, "LCR after reset (8N1)");
    bus_read(3'd4, rd); expect8(rd, 8'h00, "MCR after reset");
    bus_read(3'd6, rd); expect8(rd, 8'h00, "MSR after reset");
    bus_read(3'd7, rd); expect8(rd, 8'h00, "SCR after reset");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "RBR empty after reset");

    // ---------------------------------------------------------------
    $display("-- phase 2: divisor latch, LCR, SCR, MCR, IER");
    bus_write(3'd3, 8'h83);                 // DLAB = 1
    bus_read(3'd0, rd);  expect8(rd, 8'h04, "DLL default (DEFAULT_DIVISOR=4)");
    bus_read(3'd1, rd);  expect8(rd, 8'h00, "DLM default");
    bus_read(3'd3, rd);  expect8(rd, 8'h83, "LCR readback with DLAB=1");
    bus_write(3'd0, 8'h34);
    bus_write(3'd1, 8'h12);
    bus_read(3'd0, rd);  expect8(rd, 8'h34, "DLL programmed readback");
    bus_read(3'd1, rd);  expect8(rd, 8'h12, "DLM programmed readback");
    bus_write(3'd3, 8'h03);                 // back to 8N1, DLAB = 0
    bus_read(3'd3, rd);  expect8(rd, 8'h03, "LCR 8N1 readback");
    bus_read(3'd0, rd);  expect8(rd, 8'h00, "RBR not DLL when DLAB=0");
    bus_read(3'd1, rd);  expect8(rd, 8'h00, "IER not DLL when DLAB=0");
    // Restore the fast simulation divisor (bit time = 64 clocks).
    bus_write(3'd3, 8'h83);
    bus_write(3'd0, 8'h04);
    bus_write(3'd1, 8'h00);
    bus_write(3'd3, 8'h03);
    bus_write(3'd7, 8'hA5);
    bus_read(3'd7, rd);  expect8(rd, 8'hA5, "SCR readback 0xA5");
    bus_write(3'd7, 8'h5A);
    bus_read(3'd7, rd);  expect8(rd, 8'h5A, "SCR readback 0x5A");
    bus_write(3'd7, 8'h00);
    bus_write(3'd4, 8'h0B);
    bus_read(3'd4, rd);  expect8(rd, 8'h0B, "MCR DTR/RTS/OUT2 readback");
    bus_write(3'd4, 8'h00);
    bus_write(3'd1, 8'hFF);
    bus_read(3'd1, rd);  expect8(rd, 8'h0F, "IER implemented bits 3:0");
    bus_write(3'd1, 8'h00);
    bus_read(3'd2, rd);                     // ack THRE request raised by IER write
    expect1(irq, 1'b0, "irq_o low with IER=0");
    bus_read(3'd6, rd);
    bus_read(3'd5, rd);

    // ---------------------------------------------------------------
    $display("-- phase 3: TX single bytes, THRE/TEMT timing (divisor=4)");
    tx_byte(8'h55);
    tx_byte(8'hA3);
    tx_byte(8'h00);
    tx_byte(8'hFF);
    expect1(txd, 1'b1, "txd_o idle after single-byte TX tests");
    expect1(irq, 1'b0, "irq_o low during TX tests");

    $display("-- phase 3b: TX back-to-back bytes (hold + shift register)");
    target = mon_wr + 2;
    bus_write(3'd0, 8'h3C);
    bus_write(3'd0, 8'hC3);
    bus_read(3'd5, rd);
    expect8(rd, 8'h00, "LSR THRE=0 TEMT=0 while second byte queued");
    wait_frames(target);
    expect8(mon_q[target-2], 8'h3C, "back-to-back TX byte 0");
    expect8(mon_q[target-1], 8'hC3, "back-to-back TX byte 1");
    bus_read(3'd5, rd);
    expect8(rd, 8'h60, "LSR THRE=1 TEMT=1 after back-to-back TX");
    expect1(txd, 1'b1, "txd_o idle after back-to-back TX");

    // ---------------------------------------------------------------
    $display("-- phase 4: RX single bytes, LSR.DR, overrun (non-FIFO)");
    rx_send(8'h5A, 1'b1);
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h61, "LSR DR set after RX 0x5A");
    bus_read(3'd0, rd); expect8(rd, 8'h5A, "RBR received 0x5A");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR DR cleared after RBR read");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "RBR empty read returns 0");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR still clean after empty RBR read");
    rx_send(8'h11, 1'b1);
    rx_send(8'h22, 1'b1);
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h63, "LSR OE+DR after overrun (depth 1)");
    bus_read(3'd0, rd); expect8(rd, 8'h11, "RBR keeps first byte on overrun");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR OE/DR cleared after LSR+RBR reads");

    $display("-- phase 4b: RX framing error, break detect");
    rx_send(8'h00, 1'b0);
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h79, "LSR FE+BI+DR on 0x00 with stop=0");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "RBR 0x00 on break-like frame");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after break frame");
    rx_send(8'h6B, 1'b0);
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h69, "LSR FE+DR (BI=0) on 0x6B with stop=0");
    bus_read(3'd0, rd); expect8(rd, 8'h6B, "RBR 0x6B on framing-error frame");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after framing-error frame");
    // No spurious byte may appear from the trailing low stop bit.
    repeat (BIT_CLKS) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after error recovery gap");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "RBR empty after error recovery gap");

    // ---------------------------------------------------------------
    $display("-- phase 5: FIFO enable, RX FIFO data path");
    bus_write(3'd2, 8'h07);                 // FIFO enable + clear RX/TX
    bus_read(3'd2, rd); expect8(rd, 8'hC1, "IIR idle with FIFO enabled");
    rx_send(8'h31, 1'b1);
    rx_send(8'h32, 1'b1);
    rx_send(8'h33, 1'b1);
    rx_send(8'h34, 1'b1);
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h61, "LSR DR after 4 FIFO bytes");
    for (i = 0; i < 4; i = i + 1) begin
      bus_read(3'd0, rd);
      expv = 8'h31 + i[7:0];
      expect8(rd, expv, "RX FIFO byte");
    end
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR empty after draining 4 FIFO bytes");

    $display("-- phase 5b: RX FIFO fill 16 bytes + 17th byte overrun");
    for (i = 0; i < 17; i = i + 1) begin
      expv = 8'h80 + i[7:0];
      rx_send(expv, 1'b1);
    end
    repeat (2) @(posedge clk);
    bus_read(3'd5, rd); expect8(rd, 8'h63, "LSR DR+OE after 17 bytes into 16-byte FIFO");
    for (i = 0; i < 16; i = i + 1) begin
      bus_read(3'd0, rd);
      expv = 8'h80 + i[7:0];
      expect8(rd, expv, "RX FIFO 16-byte data");
    end
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR empty after draining 16-byte FIFO");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "RBR empty read after 16-byte drain");

    $display("-- phase 5c: TX FIFO with 5 queued bytes");
    target = mon_wr + 5;
    for (i = 0; i < 5; i = i + 1) begin
      expv = 8'hD0 + i[7:0];
      bus_write(3'd0, expv);
    end
    bus_read(3'd5, rd);
    expect8(rd, 8'h00, "LSR THRE=0 TEMT=0 with bytes queued in TX FIFO");
    wait_frames(target);
    for (i = 0; i < 5; i = i + 1) begin
      expv = 8'hD0 + i[7:0];
      expect8(mon_q[target-5+i], expv, "TX FIFO byte order");
    end
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR THRE=1 TEMT=1 after TX FIFO drained");

    // ---------------------------------------------------------------
    $display("-- phase 6: FCR disable/clear, MCR loopback, MSR, loopback TX->RX");
    bus_write(3'd2, 8'h06);                 // FIFO disable + clear RX/TX
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR 0x01 after FIFO disable");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean before loopback");
    expect1(irq, 1'b0, "irq_o low before loopback");
    bus_write(3'd4, 8'h1F);                 // LOOP + OUT2 + OUT1 + RTS + DTR
    bus_read(3'd6, rd); expect8(rd, 8'hFF, "MSR loopback status 0xF + delta 0xF");
    bus_read(3'd6, rd); expect8(rd, 8'hF0, "MSR loopback status 0xF, deltas cleared");
    target = mon_wr;
    bus_write(3'd0, 8'h96);
    repeat (12 * BIT_CLKS) @(posedge clk);
    if (mon_wr !== target) begin
      errors = errors + 1;
      $display("FAIL @%0t txd_o toggled during loopback (frames %0d -> %0d)", $time, target, mon_wr);
    end
    bus_read(3'd5, rd); expect8(rd, 8'h61, "LSR DR=1 after internal loopback TX 0x96");
    bus_read(3'd0, rd); expect8(rd, 8'h96, "RBR = internally looped-back 0x96");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after loopback RX");
    bus_write(3'd4, 8'h00);                 // leave loopback
    bus_read(3'd6, rd); expect8(rd, 8'h0F, "MSR deltas on leaving loopback");
    bus_read(3'd6, rd); expect8(rd, 8'h00, "MSR idle after leaving loopback");
    target = mon_wr + 1;
    bus_write(3'd0, 8'h5A);
    wait_frames(target);
    expect8(mon_q[target-1], 8'h5A, "TX on txd_o pin works after leaving loopback");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after loopback exit TX");
    expect8(mon_q[target-1], 8'h5A, "loopback exit TX frame recorded once");

    // ---------------------------------------------------------------
    $display("-- phase 7: interrupts RDA / THRE / RLS / priority / masking");
    bus_write(3'd1, 8'h00);
    bus_read(3'd2, rd);
    bus_read(3'd5, rd);
    bus_read(3'd0, rd);
    bus_read(3'd6, rd);
    expect1(irq, 1'b0, "irq_o low before interrupt tests");

    // RDA
    bus_write(3'd1, 8'h01);
    rx_send(8'h42, 1'b1);
    repeat (2) @(posedge clk);
    expect1(irq, 1'b1, "irq_o asserted for RDA");
    bus_read(3'd2, rd); expect8(rd, 8'h04, "IIR = RDA (0x04)");
    bus_read(3'd0, rd); expect8(rd, 8'h42, "RBR = 0x42");
    expect1(irq, 1'b0, "irq_o cleared after RBR read");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR = none after RBR read");

    // RDA masked by IER=0, then enabled
    bus_write(3'd1, 8'h00);
    rx_send(8'h99, 1'b1);
    repeat (2) @(posedge clk);
    expect1(irq, 1'b0, "irq_o masked when IER=0 although DR=1");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR none while RDA masked");
    bus_read(3'd5, rd); expect8(rd, 8'h61, "LSR DR=1 with IER=0");
    bus_write(3'd1, 8'h01);
    #1;
    expect1(irq, 1'b1, "irq_o asserts once ERBFI is enabled with DR=1");
    bus_read(3'd2, rd); expect8(rd, 8'h04, "IIR RDA after enabling ERBFI");
    bus_read(3'd0, rd); expect8(rd, 8'h99, "RBR = 0x99");
    expect1(irq, 1'b0, "irq_o low after draining masked-RDA byte");

    // THRE: enabling ETBEI while THRE=1 raises a request
    bus_write(3'd1, 8'h02);
    #1;
    expect1(irq, 1'b1, "irq_o asserted when ETBEI enabled with THRE=1");
    bus_read(3'd2, rd); expect8(rd, 8'h02, "IIR = THRE (0x02)");
    #1;
    expect1(irq, 1'b0, "irq_o cleared after IIR read (THRE ack)");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR none until next THRE event");

    // THRE: request raised when THR byte moves to the shifter
    target = mon_wr + 1;
    bus_write(3'd0, 8'h77);
    #1;
    expect1(irq, 1'b0, "irq_o low while THR byte pending (THRE=0)");
    repeat (20) @(posedge clk);
    #1;
    expect1(irq, 1'b1, "irq_o asserted when THRE rises mid-frame");
    bus_read(3'd5, rd); expect8(rd, 8'h20, "LSR THRE=1 TEMT=0 during THRE irq test");
    expect1(irq, 1'b1, "irq_o stays high until IIR read");
    bus_read(3'd2, rd); expect8(rd, 8'h02, "IIR = THRE mid-frame");
    expect1(irq, 1'b0, "irq_o cleared after IIR read mid-frame");
    wait_frames(target);
    expect8(mon_q[target-1], 8'h77, "TX data 0x77 during THRE irq test");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "LSR clean after THRE test");

    // RLS
    bus_write(3'd1, 8'h04);
    #1;
    expect1(irq, 1'b0, "irq_o low with ELSI only and no line error");
    rx_send(8'h55, 1'b0);
    repeat (2) @(posedge clk);
    expect1(irq, 1'b1, "irq_o asserted for RLS framing error");
    bus_read(3'd2, rd); expect8(rd, 8'h06, "IIR = RLS (0x06)");
    expect1(irq, 1'b1, "RLS irq_o stays until LSR read");
    bus_read(3'd5, rd); expect8(rd, 8'h69, "LSR FE+DR for 0x55 with stop=0");
    expect1(irq, 1'b0, "irq_o cleared after LSR read");
    bus_read(3'd0, rd); expect8(rd, 8'h55, "RBR = 0x55 (framing error byte delivered)");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR none after RLS serviced");

    // Priority: RDA over THRE
    bus_write(3'd1, 8'h03);
    #1;
    expect1(irq, 1'b1, "THRE irq_o high before RDA arrives");
    rx_send(8'h24, 1'b1);
    repeat (2) @(posedge clk);
    bus_read(3'd2, rd); expect8(rd, 8'h04, "IIR priority: RDA (0x04) over THRE (0x02)");
    bus_read(3'd0, rd); expect8(rd, 8'h24, "RBR = 0x24");
    expect1(irq, 1'b0, "irq_o low after RBR read (THRE pending acked by IIR read)");

    // Priority: RLS over RDA
    bus_write(3'd1, 8'h05);
    rx_send(8'h66, 1'b0);
    repeat (2) @(posedge clk);
    bus_read(3'd2, rd); expect8(rd, 8'h06, "IIR priority: RLS (0x06) over RDA (0x04)");
    bus_read(3'd5, rd); expect8(rd, 8'h69, "LSR FE+DR for 0x66 with stop=0");
    bus_read(3'd2, rd); expect8(rd, 8'h04, "IIR then reports RDA (0x04)");
    bus_read(3'd0, rd); expect8(rd, 8'h66, "RBR = 0x66");
    expect1(irq, 1'b0, "irq_o low at end of RLS/RDA tests");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "IIR idle after priority tests");

    // Modem status interrupt through loopback changes
    $display("-- phase 8: modem status interrupt (IER.3) with loopback");
    bus_write(3'd1, 8'h08);
    bus_write(3'd4, 8'h13);                 // LOOP + DTR + RTS -> CTS, DSR
    repeat (2) @(posedge clk);
    #1;
    expect1(irq, 1'b1, "irq_o asserted for modem status delta (IER.3)");
    bus_read(3'd2, rd); expect8(rd, 8'h00, "IIR = modem status (0x00)");
    bus_read(3'd6, rd); expect8(rd, 8'h33, "MSR loopback CTS+DSR with delta bits");
    expect1(irq, 1'b0, "irq_o cleared after MSR read");
    bus_read(3'd6, rd); expect8(rd, 8'h30, "MSR loopback status only on second read");
    bus_write(3'd4, 8'h00);
    bus_read(3'd6, rd);
    bus_read(3'd6, rd); expect8(rd, 8'h00, "MSR idle after leaving loopback again");
    bus_write(3'd1, 8'h00);
    expect1(irq, 1'b0, "irq_o low after modem status test");

    // ---------------------------------------------------------------
    $display("-- phase 9: final checks");
    bus_read(3'd5, rd); expect8(rd, 8'h60, "final LSR = 0x60");
    bus_read(3'd2, rd); expect8(rd, 8'h01, "final IIR = 0x01");
    expect1(txd, 1'b1, "final txd_o idle high");
    expect1(irq, 1'b0, "final irq_o low");
    bus_read(3'd0, rd); expect8(rd, 8'h00, "final RBR empty");

    if (mon_wr !== 13) begin
      errors = errors + 1;
      $display("FAIL final: expected 13 monitored TX frames, got %0d", mon_wr);
    end

    if ((errors == 0) && (mon_err == 0)) begin
      $display("RESULT PASS: xianli32_uart16550 reset/DLAB/TX(13 frames)/RX/FIFO(16+OE)/loopback/IRQ RDA+THRE+RLS+MSI, errors=0 mon_err=0");
      $finish;
    end else begin
      $display("RESULT FAIL: xianli32_uart16550 errors=%0d mon_err=%0d", errors, mon_err);
      $fatal(1);
    end
  end

endmodule
