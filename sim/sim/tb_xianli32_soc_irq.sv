// tb_xianli32_soc_irq.sv -- end-to-end PIC/PIT/UART interrupt test for the
// Xianli-32 bring-up SoC.
// Boots the assembled program build/soc_irq_selftest.hex on the real
// xianli32_core inside xianli32_soc through the bring-up preload port,
// starting at the x86 reset vector FFFFFFF0. The program enters protected
// mode, programs the real 8259A PIC and 8254 PIT through 8-bit port I/O,
// enables interrupts, is entered by real timer IRQ0 (vector 0x20) and then
// by real UART IRQ4 (vector 0x24), and emits the ASCII marker
// "SOC-IRQ PASS\n" on the COM1 TXD pin (4 bytes polled + 9 interrupt-driven).
//
// This testbench checks:
//   - the program halts with EAX=0x534F4351, fail_code=0, done_flag=1 and
//     zero exception traces;
//   - RAM ISR bookkeeping variables (fixed offsets 0x0E00.. pinned by the
//     assembly): timer_count, uart_isr_count=10, uart_tx_index=13,
//     uart_done=1, last_iir=0xC2, main_loops kept advancing after timer
//     interrupt 4;
//   - independent PIC acknowledge monitor: rising edges of the core's
//     int_ack_o pulse into the PIC, classified by pic.int_vec_o at that
//     edge, must be timer_count accepts of vector 0x20 and uart_isr_count
//     accepts of vector 0x24, with no other vectors;
//   - an independent 8N1 decoder sampling only the top-level uart_txd_o pin
//     (divisor 1 -> 16 clk per bit) must recover exactly "SOC-IRQ PASS\n"
//     with zero framing errors.
// Nothing is poked into the UART TX FIFO; the bit stream comes from the pin.
// ASCII only.
`timescale 1ns/1ps
module tb_xianli32_soc_irq;
  import xianli32_pkg::*;

  localparam int PROG_WORDS = 1024;       // 4 KiB preload image window
  localparam int UART_DIVISOR = 1;        // matches DLL=1, DLM=0 in program
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int TICK_DIV = 4;            // SoC PIT_TICK_DIV parameter
  localparam int PIT_COUNT = 128;         // program value written to PIT ch0
  localparam int TIMER_PERIOD_CLKS = PIT_COUNT * TICK_DIV; // 512 clk
  localparam int EXP_LEN = 13;
  localparam logic [7:0] EXPECTED [0:EXP_LEN-1] = '{
    8'h53, 8'h4F, 8'h43, 8'h2D, 8'h49, 8'h52, 8'h51, 8'h20,
    8'h50, 8'h41, 8'h53, 8'h53, 8'h0A
  }; // "SOC-IRQ PASS\n"

  // RAM variable offsets pinned by sim/tests/soc_irq_selftest.asm.
  localparam logic [31:0] VAR_TIMER_COUNT  = 32'h0000_0E00;
  localparam logic [31:0] VAR_MAIN_LOOPS   = 32'h0000_0E04;
  localparam logic [31:0] VAR_LOOPS_AT_4   = 32'h0000_0E08;
  localparam logic [31:0] VAR_UART_ISRS    = 32'h0000_0E0C;
  localparam logic [31:0] VAR_UART_INDEX   = 32'h0000_0E10;
  localparam logic [31:0] VAR_UART_PTR     = 32'h0000_0E14;
  localparam logic [31:0] VAR_UART_DONE    = 32'h0000_0E18;
  localparam logic [31:0] VAR_LAST_IIR     = 32'h0000_0E1C;
  localparam logic [31:0] VAR_FAIL_CODE    = 32'h0000_0E20;
  localparam logic [31:0] VAR_DONE_FLAG    = 32'h0000_0E24;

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
    .MEM_AW(16),
    .TRACE_LEVEL(TRACE_COMPACT),
    .PIT_TICK_DIV(TICK_DIV)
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
  // Trace counters
  // ---------------------------------------------------------------------
  integer tr_count;
  integer exc_count;
  integer exc_dbg_count;
  logic [31:0] tr_ring_eip [0:15];
  logic [3:0]  tr_ring_len [0:15];
  logic [31:0] tr_ring_efl [0:15];
  integer tr_ring_idx;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tr_count <= 0;
      exc_count <= 0;
      exc_dbg_count <= 0;
      tr_ring_idx <= 0;
    end else begin
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        tr_ring_eip[tr_ring_idx] <= trace.eip;
        tr_ring_len[tr_ring_idx] <= trace.len;
        tr_ring_efl[tr_ring_idx] <= trace.eflags;
        tr_ring_idx <= (tr_ring_idx + 1) & 15;
      end
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        $display("CPU_EXC_TRACE #%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x",
                 exc_dbg_count, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip);
        exc_dbg_count <= exc_dbg_count + 1;
      end
    end
  end

  // ---------------------------------------------------------------------
  // Independent 8N1 decoder sampling only the top-level uart_txd_o pin
  // ---------------------------------------------------------------------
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
  logic [7:0] rx_buf [0:31];
  integer     rx_count;
  integer     frame_err;
  logic       stop_seen_high;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state       <= RX_IDLE;
      txd_prev       <= 1'b1;
      rx_cnt         <= 0;
      rx_bit_idx     <= 0;
      rx_shift       <= 8'h00;
      rx_count       <= 0;
      frame_err      <= 0;
      stop_seen_high <= 1'b0;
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
              stop_seen_high <= 1'b1;
              if (rx_count < 32) rx_buf[rx_count] <= rx_shift;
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

  // ---------------------------------------------------------------------
  // Independent PIC acknowledge monitor (top-level SoC wires):
  // each rising edge of cpu_int_ack while the PIC is requesting counts one
  // accepted interrupt; the vector is classified by pic_int_vec on that edge.
  // ---------------------------------------------------------------------
  logic   ack_q;
  integer ack_total;
  integer ack_vec20;
  integer ack_vec24;
  integer ack_other;
  integer ack_no_int;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ack_q      <= 1'b0;
      ack_total  <= 0;
      ack_vec20  <= 0;
      ack_vec24  <= 0;
      ack_other  <= 0;
      ack_no_int <= 0;
    end else begin
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack && !ack_q) begin
        ack_total <= ack_total + 1;
        $display("PIC_ACK %0d vec=0x%02x pic_int=%b", ack_total, dut.pic_int_vec, dut.pic_int);
        if (!dut.pic_int)
          ack_no_int <= ack_no_int + 1;
        else if (dut.pic_int_vec == 8'h20)
          ack_vec20 <= ack_vec20 + 1;
        else if (dut.pic_int_vec == 8'h24)
          ack_vec24 <= ack_vec24 + 1;
        else
          ack_other <= ack_other + 1;
      end
    end
  end

  // ---------------------------------------------------------------------
  // Read the bring-up RAM directly (same mapping as dmem: bank=addr[3:2],
  // row=addr[17:4]) to inspect the program's ISR bookkeeping variables.
  // ---------------------------------------------------------------------
  function automatic logic [31:0] ram_dword(input logic [31:0] baddr);
    case (baddr[3:2])
      2'd0:    ram_dword = dut.u_ram.bank0[baddr[17:4]];
      2'd1:    ram_dword = dut.u_ram.bank1[baddr[17:4]];
      2'd2:    ram_dword = dut.u_ram.bank2[baddr[17:4]];
      default: ram_dword = dut.u_ram.bank3[baddr[17:4]];
    endcase
  endfunction

  // ---------------------------------------------------------------------
  // Preload helpers and program image
  // ---------------------------------------------------------------------
  logic [31:0] image [0:PROG_WORDS-1];

  task automatic boot_word(input logic [31:0] baddr, input logic [31:0] wdata);
    begin
      @(negedge clk);
      boot_we = 1'b1;
      boot_waddr = baddr[17:2];
      boot_wdata = wdata;
      @(posedge clk);
      #1;
      boot_we = 1'b0;
    end
  endtask

  integer pass_count;

  task automatic check(input logic ok, input string name);
    begin
      if (ok === 1'b1) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s", pass_count, name);
      end else begin
        $display("RESULT FAIL: check failed: %s", name);
        $fatal(1);
      end
    end
  endtask

  integer i;
  integer timeout_cycles;
  logic [31:0] timer_count;
  logic [31:0] main_loops;
  logic [31:0] loops_at_4;
  logic [31:0] uart_isrs;
  logic [31:0] uart_index;
  logic [31:0] uart_ptr;
  logic [31:0] uart_done;
  logic [31:0] last_iir;
  logic [31:0] fail_code;
  logic [31:0] done_flag;
  string       cname;

  initial begin
    pass_count = 0;
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = DBG_EAX;
    uart_rxd = 1'b1;

    for (i = 0; i < PROG_WORDS; i = i + 1) image[i] = 32'd0;
    $readmemh("build/soc_irq_selftest.hex", image);

    // Reset stub at FFFFFFF0 (same as the SoC UART test):
    //   cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax;
    //   jmp far 0000:0000
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);

    // Preload the assembled program at physical 0.
    for (i = 0; i < PROG_WORDS; i = i + 1) boot_word(i * 4, image[i]);

    @(negedge clk);
    rst_n = 1'b1;

    timeout_cycles = 0;
    while ((halted !== 1'b1) && (timeout_cycles < 200000)) begin
      @(posedge clk);
      #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (halted !== 1'b1) begin
      $display("RESULT FAIL: SoC IRQ program timed out after %0d cycles, traces=%0d rx_bytes=%0d",
               timeout_cycles, tr_count, rx_count);
      $display("TIMEOUT_STATE timer_count=%0d main_loops=%0d uart_isrs=%0d uart_index=%0d uart_done=%0d ack_total=%0d ack20=%0d ack24=%0d ack_no_int=%0d",
               ram_dword(VAR_TIMER_COUNT), ram_dword(VAR_MAIN_LOOPS),
               ram_dword(VAR_UART_ISRS), ram_dword(VAR_UART_INDEX),
               ram_dword(VAR_UART_DONE), ack_total, ack_vec20, ack_vec24, ack_no_int);
      $fatal(1);
    end
    // Let any final pin activity settle and the monitor finish its frame.
    repeat (32) @(posedge clk);
    #1;

    dbg_reg = DBG_EAX;
    #1;

    timer_count = ram_dword(VAR_TIMER_COUNT);
    main_loops  = ram_dword(VAR_MAIN_LOOPS);
    loops_at_4  = ram_dword(VAR_LOOPS_AT_4);
    uart_isrs   = ram_dword(VAR_UART_ISRS);
    uart_index  = ram_dword(VAR_UART_INDEX);
    uart_ptr    = ram_dword(VAR_UART_PTR);
    uart_done   = ram_dword(VAR_UART_DONE);
    last_iir    = ram_dword(VAR_LAST_IIR);
    fail_code   = ram_dword(VAR_FAIL_CODE);
    done_flag   = ram_dword(VAR_DONE_FLAG);

    $display("SOC_IRQ_STATE cycles=%0d traces=%0d exc=%0d EAX=%08x fail_code=%08x done_flag=%0d",
             timeout_cycles, tr_count, exc_count, dbg_data, fail_code, done_flag);
    $display("SOC_IRQ_TIMER timer_count=%0d main_loops=%0d loops_at_4=%0d period_clks=%0d",
             timer_count, main_loops, loops_at_4, TIMER_PERIOD_CLKS);
    $display("SOC_IRQ_UART uart_isr_count=%0d uart_tx_index=%0d uart_tx_ptr=0x%08x uart_done=%0d last_iir=0x%02x",
             uart_isrs, uart_index, uart_ptr, uart_done, last_iir[7:0]);
    $display("SOC_IRQ_PIC ack_total=%0d ack_vec20=%0d ack_vec24=%0d ack_other=%0d ack_no_int=%0d",
             ack_total, ack_vec20, ack_vec24, ack_other, ack_no_int);
    $display("SOC_LAST_TRACES (oldest to newest):");
    for (i = 0; i < 16; i = i + 1) begin
      $display("  trace eip=0x%08x len=%0d eflags=0x%08x",
               tr_ring_eip[(tr_ring_idx + i) & 15],
               tr_ring_len[(tr_ring_idx + i) & 15],
               tr_ring_efl[(tr_ring_idx + i) & 15]);
    end

    if (rx_count > 0) begin
      $write("UART_RX_TEXT: ");
      for (i = 0; i < rx_count && i < 32; i = i + 1) begin
        if (rx_buf[i] == 8'h0A) $write("<LF>");
        else if (rx_buf[i] == 8'h0D) $write("<CR>");
        else $write("%c", rx_buf[i]);
      end
      $write("\n");
    end

    // ---- program completion and exception checks ----
    check(exc_count == 0, "zero unexpected CPU exception traces");
    check(dbg_data == 32'h534F4351, "program halted with success signature EAX=534F4351");
    check(fail_code == 32'd0, "program fail_code is 0");
    check(done_flag == 32'd1, "program reached final done_flag=1");

    // ---- timer IRQ0 / main loop progress ----
    check(timer_count >= 32'd8, "multiple real PIT->PIC IRQ0 timer interrupts serviced (timer_count >= 8)");
    check(loops_at_4 > 32'd0, "main loop was running while waiting for 4 timer interrupts (loops_at_4 > 0)");
    check(main_loops > loops_at_4, "main loop kept making progress after 4 timer interrupts (main_loops > loops_at_4)");

    // ---- UART IRQ4 ISR bookkeeping ----
    check(uart_isrs == 32'd10, "UART vec 0x24 ISR completed 10 THRE interrupts");
    check(uart_index == 32'd13, "UART TX index reached 13 (4 polled + 9 interrupt-driven bytes)");
    check(uart_done == 32'd1, "UART ISR flagged uart_done=1 and disabled THRE interrupts");
    check(last_iir[7:0] == 8'hC2, "UART ISR read IIR=0xC2 (FIFO enabled, THRE identification)");

    // ---- independent PIC acknowledge monitor ----
    check(ack_other == 0, "PIC delivered no unexpected interrupt vectors");
    check(ack_no_int == 0, "every CPU int_ack pulse occurred while the PIC had a request");
    check(ack_vec20 == timer_count && ack_vec20 >= 32'd8,
          "PIC acknowledged vector 0x20 exactly timer_count times");
    check(ack_vec24 == uart_isrs && ack_vec24 == 32'd10,
          "PIC acknowledged vector 0x24 exactly uart_isr_count (10) times");
    check(ack_total == (ack_vec20 + ack_vec24),
          "PIC acknowledge total equals timer + UART accepted interrupts");

    // ---- UART pin-level 8N1 decode ----
    check(frame_err == 0, "zero UART framing errors on uart_txd_o");
    check(rx_count == EXP_LEN, "decoded 13 bytes from top-level uart_txd_o pin");
    for (i = 0; i < EXP_LEN; i = i + 1) begin
      cname = $sformatf("UART byte[%0d] = 0x%02x expected %c", i, rx_buf[i], EXPECTED[i]);
      if (i < rx_count)
        check(rx_buf[i] === EXPECTED[i], cname);
      else
        check(1'b0, cname);
    end

    $display("RESULT PASS: xianli32_soc IRQ self-test, PASS_COUNT=%0d, timer_irqs=%0d, uart_irqs=%0d, uart_bytes=%0d, EAX=%08x, cycles=%0d",
             pass_count, timer_count, uart_isrs, rx_count, dbg_data, timeout_cycles);
    $finish;
  end

endmodule
