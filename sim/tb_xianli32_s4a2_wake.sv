// tb_xianli32_s4a2_wake.sv -- S4a2-A: SoC-level PIT ch0 -> 8259 IRQ0 ->
// WAKEABLE_HLT real sleep/wake test. Instantiates the real xianli32_soc with
// WAKEABLE_HLT=1 and observes only its top-level ports (plus read-only
// hierarchical monitors of the integrated PIC/PIT/RAM for evidence).
// ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a2_wake;
  import xianli32_pkg::*;

  localparam int PROG_WORDS = 2048;       // 8 KiB preload window
  localparam int UART_DIVISOR = 1;        // matches DLL=1, DLM=0 in program
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int TICK_DIV = 4;            // SoC PIT_TICK_DIV parameter
  localparam int PIT_COUNT = 768;         // program value 0x0300 written to PIT ch0
  localparam int TIMER_PERIOD_CLKS = PIT_COUNT * TICK_DIV; // 3072 clk
  localparam int EXP_LEN = 14;
  localparam logic [31:0] SIG_OK = 32'h5341_4132;
  localparam logic [7:0] EXPECTED [0:EXP_LEN-1] = '{
    8'h53, 8'h34, 8'h41, 8'h2D, 8'h57, 8'h41, 8'h4B, 8'h45,
    8'h20, 8'h50, 8'h41, 8'h53, 8'h53, 8'h0A
  }; // "S4A-WAKE PASS\n"

  // RAM variable offsets pinned by sim/tests/s4a2_wake_soc.asm.
  localparam logic [31:0] V_TIMER_COUNT     = 32'h0000_0E00;
  localparam logic [31:0] V_FAIL_CODE       = 32'h0000_0E04;
  localparam logic [31:0] V_DONE_FLAG       = 32'h0000_0E08;
  localparam logic [31:0] V_HLT_ENTRIES     = 32'h0000_0E0C;
  localparam logic [31:0] V_AFTER_HLT_COUNT = 32'h0000_0E10;
  localparam logic [31:0] V_UART_TX_COUNT   = 32'h0000_0E14;
  localparam logic [31:0] V_UART_DONE       = 32'h0000_0E18;
  localparam logic [31:0] V_ISR_EOI_COUNT   = 32'h0000_0E1C;
  localparam logic [31:0] V_ISR_ENTRY_ESP   = 32'h0000_0E20;
  localparam logic [31:0] V_ISR_HANDLER_CS  = 32'h0000_0E24;
  localparam logic [31:0] V_ISR_HANDLER_SS  = 32'h0000_0E28;
  localparam logic [31:0] V_ISR_LIVE_EFL    = 32'h0000_0E2C;
  localparam logic [31:0] V_ISR_POST_ISR    = 32'h0000_0E30;
  localparam logic [31:0] V_ISR_POST_IRR    = 32'h0000_0E34;
  localparam logic [31:0] V_EXPECT_HLT1     = 32'h0000_0E38;
  localparam logic [31:0] V_EXPECT_HLT2     = 32'h0000_0E3C;
  localparam logic [31:0] V_EXPECT_HLT3     = 32'h0000_0E40;
  localparam logic [31:0] V_EXPECT_HLT4     = 32'h0000_0E44;
  localparam logic [31:0] V_EXPECT_AFTER1   = 32'h0000_0E48;
  localparam logic [31:0] V_EXPECT_AFTER2   = 32'h0000_0E4C;
  localparam logic [31:0] V_EXPECT_AFTER3   = 32'h0000_0E50;
  localparam logic [31:0] V_EXPECT_AFTER4   = 32'h0000_0E54;
  localparam logic [31:0] V_ISR_SEEN_EIP    = 32'h0000_0E58;
  localparam logic [31:0] V_ISR_SEEN_CS     = 32'h0000_0E68;
  localparam logic [31:0] V_ISR_SEEN_EFL    = 32'h0000_0E78;
  localparam logic [31:0] V_ISR_SEEN_ISR    = 32'h0000_0E88;
  localparam logic [31:0] V_ISR_SEEN_IRR    = 32'h0000_0E98;
  localparam logic [31:0] V_ISR_ENTRY_TAB   = 32'h0000_0EA8;
  // Core state encoding (rtl/xianli32_core.sv state_e, names are local there).
  localparam logic [3:0] ST_HALT     = 4'd5;
  localparam logic [3:0] ST_EXC      = 4'd6;
  localparam logic [3:0] ST_EXC_HALT = 4'd7;
  localparam logic [3:0] ST_INTR     = 4'd10;
  localparam logic [3:0] ST_SLEEP    = 4'd15;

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
  logic        sleeping;
  logic        wakeable_hlt;
  logic        uart_txd;
  logic        uart_rxd;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  xianli32_soc #(
    .MEM_AW(16),
    .TRACE_LEVEL(TRACE_COMPACT),
    .PIT_TICK_DIV(TICK_DIV),
    .WAKEABLE_HLT(1'b1)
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
    .sleeping_o  (sleeping),
    .wakeable_hlt_o(wakeable_hlt),
    .uart_txd_o  (uart_txd),
    .uart_rxd_i  (uart_rxd)
  );

  // ---------------------------------------------------------------------
  // Read the bring-up RAM directly (same mapping as dmem: bank=addr[3:2],
  // row=addr[17:4]) to inspect the program's bookkeeping variables.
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
  // Cycle counter, trace/exception counters, HLT/resume execution evidence
  // ---------------------------------------------------------------------
  integer cyc;
  integer tr_count;
  integer exc_count;
  integer hlt1_tr;
  integer hlt2_tr;
  integer hlt3_tr;
  integer hlt4_tr;
  integer aft1_tr;
  integer aft2_tr;
  integer aft3_tr;
  integer aft4_tr;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc        <= 0;
      tr_count   <= 0;
      exc_count  <= 0;
      hlt1_tr    <= 0;
      hlt2_tr    <= 0;
      hlt3_tr    <= 0;
      hlt4_tr    <= 0;
      aft1_tr    <= 0;
      aft2_tr    <= 0;
      aft3_tr    <= 0;
      aft4_tr    <= 0;
    end else begin
      cyc <= cyc + 1;
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        if ((ram_dword(V_EXPECT_HLT1) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_HLT1)))
          hlt1_tr <= hlt1_tr + 1;
        if ((ram_dword(V_EXPECT_HLT2) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_HLT2)))
          hlt2_tr <= hlt2_tr + 1;
        if ((ram_dword(V_EXPECT_HLT3) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_HLT3)))
          hlt3_tr <= hlt3_tr + 1;
        if ((ram_dword(V_EXPECT_HLT4) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_HLT4)))
          hlt4_tr <= hlt4_tr + 1;
        if ((ram_dword(V_EXPECT_AFTER1) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_AFTER1)))
          aft1_tr <= aft1_tr + 1;
        if ((ram_dword(V_EXPECT_AFTER2) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_AFTER2)))
          aft2_tr <= aft2_tr + 1;
        if ((ram_dword(V_EXPECT_AFTER3) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_AFTER3)))
          aft3_tr <= aft3_tr + 1;
        if ((ram_dword(V_EXPECT_AFTER4) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_AFTER4)))
          aft4_tr <= aft4_tr + 1;
      end
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        $display("CPU_EXC_TRACE @%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x",
                 cyc, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip);
      end
    end
  end

  // ---------------------------------------------------------------------
  // Independent top-level SoC PIC acknowledge / sleep / halt monitor.
  // ---------------------------------------------------------------------
  logic   ack_q;
  integer ack_total;
  integer ack_vec20;
  integer ack_other;
  integer ack_no_int;
  integer ack_bad_pulse;
  integer ack_high_run;
  integer ack_cyc [1:8];
  logic [7:0] ack_vec [1:8];
  logic ack_picint [1:8];

  logic   sleep_q;
  integer sleep_entries;
  integer sleep_start [1:8];
  integer sleep_end [1:8];
  integer sleep_halt_overlap;
  integer wakeable_bad;
  integer halted_cycles;
  integer halted_exc_cycles;
  integer parked_cycles;
  integer pit_ticks;
  logic   pit_out_q;
  logic   seen_sleep;
  logic [3:0] state_q_dbg;
  logic [3:0] prev_state_dbg;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ack_q              <= 1'b0;
      ack_total          <= 0;
      ack_vec20          <= 0;
      ack_other          <= 0;
      ack_no_int         <= 0;
      ack_bad_pulse      <= 0;
      ack_high_run       <= 0;
      sleep_q            <= 1'b0;
      sleep_entries      <= 0;
      sleep_halt_overlap <= 0;
      wakeable_bad       <= 0;
      halted_cycles      <= 0;
      halted_exc_cycles  <= 0;
      parked_cycles      <= 0;
      pit_ticks          <= 0;
      pit_out_q          <= 1'b0;
      seen_sleep         <= 1'b0;
      state_q_dbg        <= 4'd0;
      prev_state_dbg     <= 4'd0;
    end else begin
      // --- PIT channel 0 OUT rising edges (one per timer period) ---
      // Ignore the reset value (out_q=111) and the reprogramming glitches
      // that happen before the program executes its first wakeable HLT.
      if (sleeping) seen_sleep <= 1'b1;
      pit_out_q <= dut.u_pit.out_o[0];
      if (dut.u_pit.out_o[0] && !pit_out_q && seen_sleep) begin
        pit_ticks <= pit_ticks + 1;
        $display("PIT_TICK #%0d @%0d state=%0d pc=0x%08x efl=0x%08x irq=%b int_vec_valid=%b int_vec=0x%02x",
                 pit_ticks + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q,
                 dut.u_core.eflags_q, dut.u_core.irq_i, dut.u_core.int_vec_valid_i,
                 dut.u_core.int_vec_i);
      end
      // --- key state transitions (short, useful as evidence) ---
      prev_state_dbg <= dut.u_core.state_q;
      if (dut.u_core.state_q != prev_state_dbg) begin
        if ((dut.u_core.state_q == ST_SLEEP) || (dut.u_core.state_q == ST_INTR) ||
            (dut.u_core.state_q == ST_HALT) || (dut.u_core.state_q == ST_EXC) ||
            (dut.u_core.state_q == ST_EXC_HALT) ||
            (prev_state_dbg == ST_SLEEP) || (prev_state_dbg == ST_INTR)) begin
          $display("STATE @%0d %0d->%0d pc=0x%08x efl=0x%08x shadow=%b irq=%b int_ack=%b vec=0x%02x",
                   cyc, prev_state_dbg, dut.u_core.state_q, dut.u_core.pc_q,
                   dut.u_core.eflags_q, dut.u_core.shadow_q, dut.u_core.irq_i,
                   dut.u_core.int_ack_q, dut.u_core.int_vec_i);
        end
      end
      // --- PIC acknowledge monitor (top-level SoC wires) ---
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack) ack_high_run <= ack_high_run + 1;
      else                 ack_high_run <= 0;
      if (dut.cpu_int_ack && ack_q) ack_bad_pulse <= ack_bad_pulse + 1;
      if (dut.cpu_int_ack && !ack_q) begin
        ack_total <= ack_total + 1;
        if (ack_total < 8) begin
          ack_cyc[ack_total + 1]    <= cyc;
          ack_vec[ack_total + 1]    <= dut.pic_int_vec;
          ack_picint[ack_total + 1] <= dut.pic_int;
        end
        $display("PIC_ACK #%0d @%0d vec=0x%02x pic_int=%b pic_isr=0x%02x pic_irr=0x%02x cpu_state=%0d sleeping=%b halted=%b pit_out=%b",
                 ack_total + 1, cyc, dut.pic_int_vec, dut.pic_int,
                 dut.u_pic.m_isr_q, dut.u_pic.m_irr_q, dut.u_core.state_q,
                 sleeping, halted, dut.u_pit.out_o[0]);
        if (!dut.pic_int) ack_no_int <= ack_no_int + 1;
        if (dut.pic_int && (dut.pic_int_vec == 8'h20)) ack_vec20 <= ack_vec20 + 1;
        else if (dut.pic_int) ack_other <= ack_other + 1;
      end

      // --- sleep / halted invariants and episode log ---
      if (wakeable_hlt !== 1'b1) wakeable_bad <= wakeable_bad + 1;
      if (sleeping && halted) sleep_halt_overlap <= sleep_halt_overlap + 1;
      if (sleeping) begin
        if (!sleep_q) begin
          if (sleep_entries < 8) begin
            sleep_start[sleep_entries + 1] <= cyc;
            sleep_end[sleep_entries + 1]   <= cyc;
          end
          sleep_entries <= sleep_entries + 1;
          $display("SLEEP_ENTER #%0d @%0d halted=%b wakeable_hlt=%b pit_out=%b pic_irr=0x%02x pic_isr=0x%02x irq=%b int_vec_valid=%b int_vec=0x%02x",
                   sleep_entries + 1, cyc, halted, wakeable_hlt, dut.u_pit.out_o[0],
                   dut.u_pic.m_irr_q, dut.u_pic.m_isr_q,
                   dut.u_core.irq_i, dut.u_core.int_vec_valid_i, dut.u_core.int_vec_i);
        end else begin
          if (sleep_entries <= 8) sleep_end[sleep_entries] <= cyc;
        end
      end
      sleep_q <= sleeping;

      if (halted) halted_cycles <= halted_cycles + 1;
      if (halted && exc_trace.valid) halted_exc_cycles <= halted_exc_cycles + 1;
      if (halted && !exc_trace.valid) parked_cycles <= parked_cycles + 1;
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
  logic [31:0] expect_hlt [0:3];
  logic [31:0] expect_after [0:3];
  logic [31:0] seen_eip [0:3];
  logic [31:0] seen_cs [0:3];
  logic [31:0] seen_efl [0:3];
  logic [31:0] seen_isr [0:3];
  logic [31:0] seen_irr [0:3];
  logic [31:0] entry_tab [0:3];
  integer ack_interval;
  integer sleep_len;
  string cname;

  initial begin
    pass_count = 0;
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = DBG_EAX;
    uart_rxd = 1'b1;

    for (i = 0; i < PROG_WORDS; i = i + 1) image[i] = 32'd0;
    $readmemh("build/s4a2_wake_soc.hex", image);

    // Reset stub at FFFFFFF0: cli; xor ax,ax; mov ss,ax; mov sp,0x7000;
    // mov ds,ax; jmp far 0000:0000.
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
      $display("RESULT FAIL: timed out after %0d cycles, traces=%0d rx_bytes=%0d ack_total=%0d sleep_entries=%0d timer_count=%0d",
               timeout_cycles, tr_count, rx_count, ack_total, sleep_entries, ram_dword(V_TIMER_COUNT));
      $fatal(1);
    end
    // Let any final pin activity settle and the monitor finish its frame.
    repeat (32) @(posedge clk);
    #1;

    dbg_reg = DBG_EAX;
    #1;

    for (i = 0; i < 4; i = i + 1) begin
      expect_hlt[i]   = ram_dword(V_EXPECT_HLT1   + i * 4);
      expect_after[i] = ram_dword(V_EXPECT_AFTER1 + i * 4);
      seen_eip[i]     = ram_dword(V_ISR_SEEN_EIP  + i * 4);
      seen_cs[i]      = ram_dword(V_ISR_SEEN_CS   + i * 4);
      seen_efl[i]     = ram_dword(V_ISR_SEEN_EFL  + i * 4);
      seen_isr[i]     = ram_dword(V_ISR_SEEN_ISR  + i * 4);
      seen_irr[i]     = ram_dword(V_ISR_SEEN_IRR  + i * 4);
      entry_tab[i]    = ram_dword(V_ISR_ENTRY_TAB + i * 4);
    end

    $display("S4A2_WAKE_STATE cycles=%0d traces=%0d exc=%0d EAX=%08x fail_code=%08x done_flag=%0d",
             timeout_cycles, tr_count, exc_count, dbg_data,
             ram_dword(V_FAIL_CODE), ram_dword(V_DONE_FLAG));
    $display("S4A2_WAKE_PROGRESS timer_count=%0d isr_eoi_count=%0d hlt_entries=%0d after_hlt_count=%0d uart_tx_count=%0d uart_done=%0d",
             ram_dword(V_TIMER_COUNT), ram_dword(V_ISR_EOI_COUNT),
             ram_dword(V_HLT_ENTRIES), ram_dword(V_AFTER_HLT_COUNT),
             ram_dword(V_UART_TX_COUNT), ram_dword(V_UART_DONE));
    $display("S4A2_WAKE_HANDLER entry_esp=0x%08x handler_cs=0x%04x handler_ss=0x%04x live_efl=0x%08x post_isr=0x%02x post_irr=0x%02x",
             ram_dword(V_ISR_ENTRY_ESP), ram_dword(V_ISR_HANDLER_CS) & 32'hFFFF,
             ram_dword(V_ISR_HANDLER_SS) & 32'hFFFF, ram_dword(V_ISR_LIVE_EFL),
             ram_dword(V_ISR_POST_ISR) & 32'hFF, ram_dword(V_ISR_POST_IRR) & 32'hFF);
    for (i = 0; i < 4; i = i + 1) begin
      $display("S4A2_WAKE_DELIVERY #%0d hlt=0x%08x after=0x%08x saved_eip=0x%08x saved_cs=0x%04x saved_efl=0x%08x entry_esp=0x%08x pre_isr=0x%02x pre_irr=0x%02x",
               i + 1, expect_hlt[i], expect_after[i], seen_eip[i], seen_cs[i] & 32'hFFFF,
               seen_efl[i], entry_tab[i], seen_isr[i] & 32'hFF, seen_irr[i] & 32'hFF);
    end
    $display("S4A2_WAKE_HLT_TRACES hlt1=%0d hlt2=%0d hlt3=%0d hlt4=%0d after1=%0d after2=%0d after3=%0d after4=%0d",
             hlt1_tr, hlt2_tr, hlt3_tr, hlt4_tr, aft1_tr, aft2_tr, aft3_tr, aft4_tr);
    $display("S4A2_WAKE_MONITOR ack_total=%0d ack_vec20=%0d ack_other=%0d ack_no_int=%0d ack_bad_pulse=%0d sleep_entries=%0d sleep_halt_overlap=%0d wakeable_bad=%0d halted_cycles=%0d halted_exc_cycles=%0d parked_cycles=%0d",
             ack_total, ack_vec20, ack_other, ack_no_int, ack_bad_pulse,
             sleep_entries, sleep_halt_overlap, wakeable_bad,
             halted_cycles, halted_exc_cycles, parked_cycles);
    for (i = 1; i <= sleep_entries && i <= 8; i = i + 1) begin
      $display("S4A2_WAKE_SLEEP #%0d start=%0d end=%0d sleep_cycles=%0d ack_cycle=%0d ack_vec=0x%02x ack_pic_int=%b ack_minus_sleep_end=%0d",
               i, sleep_start[i], sleep_end[i], sleep_end[i] - sleep_start[i] + 1,
               ack_cyc[i], ack_vec[i], ack_picint[i], ack_cyc[i] - sleep_end[i]);
    end
    for (i = 1; i < ack_total && i < 8; i = i + 1) begin
      $display("S4A2_WAKE_ACK_INTERVAL #%0d->#%0d cycles=%0d expected_period=%0d",
               i, i + 1, ack_cyc[i + 1] - ack_cyc[i], TIMER_PERIOD_CLKS);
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

    // ---- program completion / exception checks ----
    check(exc_count == 0, "zero unexpected CPU exception traces");
    check(dbg_data == SIG_OK, "final halted EAX is S4a2-A success signature 0x53414132");
    check(ram_dword(V_FAIL_CODE) == 32'd0, "program fail_code is 0");
    check(ram_dword(V_DONE_FLAG) == 32'd1, "program reached final done_flag=1");
    check(ram_dword(V_UART_DONE) == 32'd1, "program observed UART TEMT and set uart_done=1");
    check(ram_dword(V_UART_TX_COUNT) == 32'd14, "program queued all 14 UART bytes");
    check(halted === 1'b1 && sleeping === 1'b0, "final state is parked HLT: halted=1 and sleeping=0");
    check(wakeable_bad == 0, "wakeable_hlt_o stayed 1 on every monitored cycle");
    check(sleep_halt_overlap == 0, "sleeping_o and halted_o never overlapped");
    check(halted_exc_cycles == 0, "halted_o never pulsed for an exception redirect");
    check(parked_cycles == halted_cycles && parked_cycles >= 32,
          "halted_o rose only for the terminal parked HLT and stayed high");

    // ---- program-side delivery / EOI bookkeeping ----
    check(ram_dword(V_TIMER_COUNT) == 32'd4, "timer_count is exactly 4");
    check(ram_dword(V_ISR_EOI_COUNT) == 32'd4, "isr_eoi_count is exactly 4");
    check(ram_dword(V_HLT_ENTRIES) == 32'd4, "main reached all four HLT entry markers");
    check(ram_dword(V_AFTER_HLT_COUNT) == 32'd4, "main resumed after all four HLTs");
    check(ram_dword(V_ISR_HANDLER_CS) == 32'd8 && ram_dword(V_ISR_HANDLER_SS) == 32'd16,
          "ISR ran in ring0 with CS=0x08 and SS=0x10");
    check((ram_dword(V_ISR_LIVE_EFL) & 32'h200) == 32'd0, "interrupt gate cleared IF inside the ISR");
    check(ram_dword(V_ISR_ENTRY_ESP) == 32'h0003_7FF4,
          "ISR entry ESP is ring0 top 0x38000 minus 12 bytes of interrupt frame");
    check(ram_dword(V_ISR_POST_ISR) == 32'd0, "master PIC ISR read 0 after EOI");
    check(ram_dword(V_ISR_POST_IRR) == 32'd0, "master PIC IRR read 0 right after EOI (tick not yet due)");
    for (i = 0; i < 4; i = i + 1) begin
      cname = $sformatf("delivery #%0d saved EIP equals instruction after distinct HLT (0x%08x)", i + 1, expect_after[i]);
      check(expect_hlt[i] != 32'd0 && expect_after[i] != 32'd0 && seen_eip[i] == expect_after[i], cname);
      cname = $sformatf("delivery #%0d saved CS is ring0 0x08", i + 1);
      check(seen_cs[i] == 32'h0000_0008, cname);
      cname = $sformatf("delivery #%0d saved EFLAGS has IF=1 restored by IRETD and observed at next wake", i + 1);
      check((seen_efl[i] & 32'h200) != 32'd0, cname);
      cname = $sformatf("delivery #%0d ISR entry ESP=0x00037FF4", i + 1);
      check(entry_tab[i] == 32'h0003_7FF4, cname);
      cname = $sformatf("delivery #%0d master PIC ISR bit0 set before EOI, IRR0 clear", i + 1);
      check(seen_isr[i] == 32'd1 && seen_irr[i] == 32'd0, cname);
      cname = $sformatf("hardware HLT #%0d emitted exactly one HLT-start trace (no re-execution)", i + 1);
      case (i)
        0: check(hlt1_tr == 1, cname);
        1: check(hlt2_tr == 1, cname);
        2: check(hlt3_tr == 1, cname);
        default: check(hlt4_tr == 1, cname);
      endcase
      cname = $sformatf("resume label after HLT #%0d executed exactly once as a traced instruction", i + 1);
      case (i)
        0: check(aft1_tr == 1, cname);
        1: check(aft2_tr == 1, cname);
        2: check(aft3_tr == 1, cname);
        default: check(aft4_tr == 1, cname);
      endcase
    end

    // ---- independent PIC acknowledge monitor ----
    check(ack_other == 0, "PIC delivered no unexpected interrupt vectors");
    check(ack_no_int == 0, "every CPU int_ack pulse occurred while PIC was requesting");
    check(ack_bad_pulse == 0, "no int_ack stayed high for two consecutive cycles");
    check(ack_total == 4, "independent monitor counted exactly 4 int_ack pulses");
    check(ack_vec20 == 4 && ack_vec20 == ram_dword(V_TIMER_COUNT),
          "all 4 accepts were vector 0x20 and equal timer_count");
    check(ack_total == ram_dword(V_ISR_EOI_COUNT), "ack count equals number of executed EOIs");
    for (i = 1; i <= 4; i = i + 1) begin
      cname = $sformatf("ack #%0d carried pic_int=1 and vector 0x20", i);
      check(ack_picint[i] === 1'b1 && ack_vec[i] == 8'h20, cname);
    end

    // ---- sleep/wake coupling and cadence ----
    check(sleep_entries == 4, "core entered real sleep exactly 4 times");
    for (i = 1; i <= 4; i = i + 1) begin
      sleep_len = sleep_end[i] - sleep_start[i] + 1;
      cname = $sformatf("sleep episode #%0d lasted positive cycles (%0d) and ended at wake ack #%0d", i, sleep_len, i);
      check(sleep_len > 0 && ack_cyc[i] > sleep_end[i] && (ack_cyc[i] - sleep_end[i]) <= 4, cname);
      if (i > 1) begin
        cname = $sformatf("sleep episode #%0d began after previous wake ack #%0d", i, i - 1);
        check(sleep_start[i] > ack_cyc[i - 1], cname);
      end
    end
    check(sleep_start[1] > 0, "sleep episode #1 occurred after reset");
    for (i = 1; i < 4; i = i + 1) begin
      ack_interval = ack_cyc[i + 1] - ack_cyc[i];
      cname = $sformatf("ack interval #%0d->#%0d is %0d cycles (PIT period %0d +/- 8)", i, i + 1, ack_interval, TIMER_PERIOD_CLKS);
      check(ack_interval >= (TIMER_PERIOD_CLKS - 8) && ack_interval <= (TIMER_PERIOD_CLKS + 8), cname);
    end

    // ---- UART pin-level 8N1 decode ----
    check(frame_err == 0, "zero UART framing errors on uart_txd_o");
    check(rx_count == EXP_LEN, "decoded 14 bytes from top-level uart_txd_o pin");
    for (i = 0; i < EXP_LEN; i = i + 1) begin
      cname = $sformatf("UART byte[%0d] = 0x%02x expected 0x%02x", i, rx_buf[i], EXPECTED[i]);
      if (i < rx_count)
        check(rx_buf[i] === EXPECTED[i], cname);
      else
        check(1'b0, cname);
    end

    $display("RESULT PASS: S4a2-A SoC PIT->PIC->WAKEABLE_HLT sleep/wake test, PASS_COUNT=%0d, timer_irqs=%0d, acks=%0d, sleeps=%0d, uart_bytes=%0d, EAX=%08x, cycles=%0d",
             pass_count, ram_dword(V_TIMER_COUNT), ack_total, sleep_entries, rx_count, dbg_data, timeout_cycles);
    $finish;
  end

endmodule
