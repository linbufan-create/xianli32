// tb_xianli32_s4a3_ring3_preempt.sv -- S4a3 real-SoC ring3 timer preemption.
// Instantiates the real xianli32_soc (real core, PIT, PIC, UART, RAM), preloads
// the program only through the boot port, and observes the external uart_txd_o
// pin with an independent 8N1 decoder. Read-only hierarchical taps of the
// integrated PIC/PIT/core/RAM are used only as corroborating evidence. No
// internal signal is forced or driven. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a3_ring3_preempt;
  import xianli32_pkg::*;

  localparam int PROG_WORDS = 13573;      // ceil(54290/4) words covering 0x0000..0xD411
  localparam int UART_DIVISOR = 1;
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int TICK_DIV = 4;
  localparam int PIT_COUNT = 6144;        // 0x1800 programmed into PIT ch0
  localparam int TIMER_PERIOD = PIT_COUNT * TICK_DIV; // 24576 clocks
  localparam int NTICKS = 5;
  localparam int RX_BUF_SIZE = 512;

  localparam logic [31:0] SIG_OK       = 32'h5334_4133; // "S4A3"
  localparam logic [31:0] USER_EFL     = 32'h0000_0A96;
  localparam logic [31:0] USER_ESP     = 32'h0003_0000;
  localparam logic [31:0] KERNEL_ENTRY = 32'h0003_EFEC;
  localparam logic [31:0] BOOT_MARKER  = 32'h1234_ABCD;
  localparam logic [31:0] DONE_MARKER  = 32'h5A5A_1234;

  // Program variables (pinned by sim/tests/s4a3_ring3_preempt.asm).
  localparam logic [31:0] V_TICK_COUNT          = 32'h0000_4000;
  localparam logic [31:0] V_FAIL_CODE           = 32'h0000_4004;
  localparam logic [31:0] V_DONE_FLAG           = 32'h0000_4008;
  localparam logic [31:0] V_EOI_COUNT           = 32'h0000_400C;
  localparam logic [31:0] V_COMPLETE            = 32'h0000_4010;
  localparam logic [31:0] V_FINAL_SIG           = 32'h0000_4014;
  localparam logic [31:0] V_INT80_COUNT         = 32'h0000_4018;
  localparam logic [31:0] V_INT80_USER_EAX      = 32'h0000_401C;
  localparam logic [31:0] V_USER_EFL            = 32'h0000_4020;
  localparam logic [31:0] V_USER_PROGRESS_FINAL = 32'h0000_4024;
  localparam logic [31:0] V_USER_FINAL_EAX      = 32'h0000_4028;
  localparam logic [31:0] V_USER_FINAL_ECX      = 32'h0000_402C;
  localparam logic [31:0] V_USER_FINAL_EDX      = 32'h0000_4030;
  localparam logic [31:0] V_USER_FINAL_EBX      = 32'h0000_4034;
  localparam logic [31:0] V_USER_FINAL_EBP      = 32'h0000_4038;
  localparam logic [31:0] V_USER_FINAL_ESI      = 32'h0000_403C;
  localparam logic [31:0] V_USER_FINAL_EDI      = 32'h0000_4040;
  localparam logic [31:0] V_USER_FINAL_ESP      = 32'h0000_4044;
  localparam logic [31:0] V_USER_EFL_FINAL      = 32'h0000_4048;
  localparam logic [31:0] V_USER_POST_MARKER    = 32'h0000_404C;
  localparam logic [31:0] V_USER_ENTERED        = 32'h0000_4050;
  localparam logic [31:0] V_UART_DONE           = 32'h0000_4054;
  localparam logic [31:0] V_PROGRESS            = 32'h0000_4058;
  localparam logic [31:0] V_INT80_ENTRY_ESP     = 32'h0000_405C;
  localparam logic [31:0] V_INT80_FRAME_EIP     = 32'h0000_4060;
  localparam logic [31:0] V_INT80_FRAME_CS      = 32'h0000_4064;
  localparam logic [31:0] V_INT80_FRAME_EFL     = 32'h0000_4068;
  localparam logic [31:0] V_INT80_FRAME_UESP    = 32'h0000_406C;
  localparam logic [31:0] V_INT80_FRAME_USS     = 32'h0000_4070;
  localparam logic [31:0] V_INT80_SAVED_EAX     = 32'h0000_4074;
  localparam logic [31:0] V_INT80_SAVED_ECX     = 32'h0000_4078;
  localparam logic [31:0] V_INT80_SAVED_EDX     = 32'h0000_407C;
  localparam logic [31:0] V_INT80_SAVED_EBX     = 32'h0000_4080;
  localparam logic [31:0] V_INT80_SAVED_EBP     = 32'h0000_4084;
  localparam logic [31:0] V_INT80_SAVED_ESI     = 32'h0000_4088;
  localparam logic [31:0] V_INT80_SAVED_EDI     = 32'h0000_408C;
  localparam logic [31:0] V_INT80_SAVED_ESP     = 32'h0000_4090;
  localparam logic [31:0] V_FINAL_IRQ_MASK      = 32'h0000_4094;
  localparam logic [31:0] V_INT80_EXPECT_EIP    = 32'h0000_4098;
  localparam logic [31:0] V_BOUND_TAB           = 32'h0000_4100;
  localparam logic [31:0] TICK_BASE             = 32'h0000_4200;
  localparam logic [31:0] TICK_STRIDE           = 32'h0000_0080;

  // Frame record field offsets.
  localparam logic [31:0] F_EIP        = 32'h00;
  localparam logic [31:0] F_CS         = 32'h04;
  localparam logic [31:0] F_EFLAGS     = 32'h08;
  localparam logic [31:0] F_UESP       = 32'h0C;
  localparam logic [31:0] F_USS        = 32'h10;
  localparam logic [31:0] F_EAX        = 32'h14;
  localparam logic [31:0] F_ECX        = 32'h18;
  localparam logic [31:0] F_EDX        = 32'h1C;
  localparam logic [31:0] F_EBX        = 32'h20;
  localparam logic [31:0] F_EBP        = 32'h24;
  localparam logic [31:0] F_ESI        = 32'h28;
  localparam logic [31:0] F_EDI        = 32'h2C;
  localparam logic [31:0] F_PUSHAD_ESP = 32'h30;
  localparam logic [31:0] F_ENTRY_ESP  = 32'h34;
  localparam logic [31:0] F_LIVE_CS    = 32'h38;
  localparam logic [31:0] F_LIVE_SS    = 32'h3C;
  localparam logic [31:0] F_LIVE_EFL   = 32'h40;
  localparam logic [31:0] F_ISR_PRE    = 32'h44;
  localparam logic [31:0] F_IRR_PRE    = 32'h48;
  localparam logic [31:0] F_ISR_POST   = 32'h4C;
  localparam logic [31:0] F_IRR_POST   = 32'h50;
  localparam logic [31:0] F_CHK_PRE    = 32'h54;
  localparam logic [31:0] F_CHK_POST   = 32'h58;
  localparam logic [31:0] F_EIP_IDX    = 32'h5C;
  localparam logic [31:0] F_PROG_MEM   = 32'h60;
  localparam logic [31:0] F_EAX_DELTA  = 32'h64;

  // Core state encoding (rtl/xianli32_core.sv state_e).
  localparam logic [3:0] ST_HALT     = 4'd5;
  localparam logic [3:0] ST_EXC      = 4'd6;
  localparam logic [3:0] ST_EXC_HALT = 4'd7;
  localparam logic [3:0] ST_INTR     = 4'd10;
  localparam logic [3:0] ST_IRET     = 4'd12;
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
    .TRACE_LEVEL(TRACE_FULL),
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

  // Read-only view of bring-up RAM (bank=addr[3:2], row=addr[17:4]).
  function automatic logic [31:0] ram_dword(input logic [31:0] baddr);
    case (baddr[3:2])
      2'd0:    ram_dword = dut.u_ram.bank0[baddr[17:4]];
      2'd1:    ram_dword = dut.u_ram.bank1[baddr[17:4]];
      2'd2:    ram_dword = dut.u_ram.bank2[baddr[17:4]];
      default: ram_dword = dut.u_ram.bank3[baddr[17:4]];
    endcase
  endfunction

  function automatic logic [31:0] tick_word(input integer idx, input logic [31:0] off);
    tick_word = ram_dword(TICK_BASE + idx * TICK_STRIDE + off);
  endfunction

  // TB-side recomputation of the frame integrity checksum: over the 13 saved
  // stack dwords [ebp+0..0x30] in ascending stack order, acc = rol(acc,5) ^ w.
  function automatic logic [31:0] tb_checksum(input integer idx);
    logic [31:0] acc;
    logic [31:0] w;
    integer k;
    begin
      acc = 32'd0;
      for (k = 0; k < 13; k = k + 1) begin
        case (k)
          0:  w = tick_word(idx, F_EDI);
          1:  w = tick_word(idx, F_ESI);
          2:  w = tick_word(idx, F_EBP);
          3:  w = tick_word(idx, F_PUSHAD_ESP);
          4:  w = tick_word(idx, F_EBX);
          5:  w = tick_word(idx, F_EDX);
          6:  w = tick_word(idx, F_ECX);
          7:  w = tick_word(idx, F_EAX);
          8:  w = tick_word(idx, F_EIP);
          9:  w = tick_word(idx, F_CS);
          10: w = tick_word(idx, F_EFLAGS);
          11: w = tick_word(idx, F_UESP);
          default: w = tick_word(idx, F_USS);
        endcase
        acc = ((acc << 5) | (acc >> 27)) ^ w;
      end
      tb_checksum = acc;
    end
  endfunction

  // ---------------------------------------------------------------------
  // Cycle counter, trace/exception counters, read-only state observations.
  // ---------------------------------------------------------------------
  integer cyc;
  integer tr_count;
  integer exc_count;
  integer user_tr_count;
  integer user_if1_tr;
  integer user_tr_since_ack;
  integer user_tr_window [1:8];
  integer sleep_cycles;
  integer exc_state_cycles;
  integer halt_state_cycles;
  integer halted_without_complete;
  integer intret_state_cycles;
  integer wakeable_bad;
  integer ack_total_snapshot;
  logic [3:0] prev_state_dbg;
  logic [1:0] prev_cpl_dbg;
  logic       prev_ack_dbg;

  // PIC acknowledge monitor (top-level SoC wires).
  logic   ack_q;
  integer ack_total;
  integer ack_vec20;
  integer ack_other;
  integer ack_no_int;
  integer ack_bad_pulse;
  integer ack_high_run;
  integer ack_max_run;
  integer ack_cyc [1:8];
  logic [7:0] ack_vec [1:8];
  logic ack_picint [1:8];
  logic [1:0] ack_cpl [1:8];
  logic [31:0] ack_efl [1:8];
  logic [31:0] ack_pc [1:8];
  logic ack_pitout [1:8];

  // PIT rising-edge monitor (read-only tap of channel 0 OUT).
  logic   pit_out_q;
  integer pit_rise_count;
  integer pit_rise_cyc [0:255];
  integer pit_rise_during_user;
  integer tick_accept_cyc;

  // CPL3 entry monitor: reset entry is #1; each IRETD back to user adds one.
  integer cpl3_entries;
  integer cpl3_entry_cyc [1:16];
  integer cpl3_leave_count;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc                    <= 0;
      tr_count               <= 0;
      exc_count              <= 0;
      user_tr_count          <= 0;
      user_if1_tr            <= 0;
      user_tr_since_ack      <= 0;
      for (int j = 1; j <= 8; j = j + 1) user_tr_window[j] <= 0;
      sleep_cycles           <= 0;
      exc_state_cycles       <= 0;
      halt_state_cycles      <= 0;
      halted_without_complete<= 0;
      intret_state_cycles    <= 0;
      wakeable_bad           <= 0;
      ack_total_snapshot     <= 0;
      prev_state_dbg         <= 4'd0;
      prev_cpl_dbg           <= 2'd0;
      prev_ack_dbg           <= 1'b0;
      ack_q                  <= 1'b0;
      ack_total              <= 0;
      ack_vec20              <= 0;
      ack_other              <= 0;
      ack_no_int             <= 0;
      ack_bad_pulse          <= 0;
      ack_high_run           <= 0;
      ack_max_run            <= 0;
      pit_out_q              <= 1'b0;
      pit_rise_count         <= 0;
      pit_rise_during_user   <= 0;
      tick_accept_cyc        <= 0;
      cpl3_entries           <= 0;
      cpl3_leave_count       <= 0;
    end else begin
      cyc <= cyc + 1;

      // ---- trace and exception counters (read-only) ----
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        if (dut.u_core.cpl_q == 2'd3) begin
          user_tr_count <= user_tr_count + 1;
          user_tr_since_ack <= user_tr_since_ack + 1;
          if (trace.eflags[9]) user_if1_tr <= user_if1_tr + 1;
        end
      end
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        $display("CPU_EXC_TRACE @%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x",
                 cyc, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip);
      end

      // ---- power/state invariants ----
      if (sleeping) sleep_cycles <= sleep_cycles + 1;
      if ((dut.u_core.state_q == ST_EXC) || (dut.u_core.state_q == ST_EXC_HALT))
        exc_state_cycles <= exc_state_cycles + 1;
      if (dut.u_core.state_q == ST_HALT) halt_state_cycles <= halt_state_cycles + 1;
      if (dut.u_core.state_q == ST_IRET) intret_state_cycles <= intret_state_cycles + 1;
      if (halted && (ram_dword(V_COMPLETE) != 32'd1) && (halt_state_cycles < 64))
        halted_without_complete <= halted_without_complete + 1;
      if (wakeable_hlt !== 1'b1) wakeable_bad <= wakeable_bad + 1;

      // ---- filtered core state transitions for evidence ----
      prev_state_dbg <= dut.u_core.state_q;
      if (dut.u_core.state_q != prev_state_dbg) begin
        if ((dut.u_core.state_q == ST_INTR) || (dut.u_core.state_q == ST_IRET) ||
            (dut.u_core.state_q == ST_HALT) || (dut.u_core.state_q == ST_SLEEP) ||
            (dut.u_core.state_q == ST_EXC) || (dut.u_core.state_q == ST_EXC_HALT) ||
            (prev_state_dbg == ST_INTR) || (prev_state_dbg == ST_IRET)) begin
          $display("STATE @%0d %0d->%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b irq=%b vec=0x%02x",
                   cyc, prev_state_dbg, dut.u_core.state_q, dut.u_core.pc_q,
                   dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q,
                   dut.u_core.irq_i, dut.u_core.int_vec_i);
        end
      end

      // ---- CPL3 entry/leave evidence: every return to user is a fresh entry ----
      prev_cpl_dbg <= dut.u_core.cpl_q;
      if ((prev_cpl_dbg != 2'd3) && (dut.u_core.cpl_q == 2'd3)) begin
        cpl3_entries <= cpl3_entries + 1;
        if (cpl3_entries < 16) cpl3_entry_cyc[cpl3_entries + 1] <= cyc;
        $display("CPL3_ENTER #%0d @%0d state=%0d pc=0x%08x efl=0x%08x",
                 cpl3_entries + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q, dut.u_core.eflags_q);
      end
      if ((prev_cpl_dbg == 2'd3) && (dut.u_core.cpl_q != 2'd3)) begin
        cpl3_leave_count <= cpl3_leave_count + 1;
        $display("CPL3_LEAVE #%0d @%0d state=%0d pc=0x%08x efl=0x%08x",
                 cpl3_leave_count + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q, dut.u_core.eflags_q);
      end

      // ---- PIT channel 0 OUT rising edges ----
      pit_out_q <= dut.u_pit.out_o[0];
      if (dut.u_pit.out_o[0] && !pit_out_q) begin
        if (pit_rise_count < 256) pit_rise_cyc[pit_rise_count] <= cyc;
        pit_rise_count <= pit_rise_count + 1;
        if ((dut.u_core.cpl_q == 2'd3) && dut.u_core.eflags_q[9])
          pit_rise_during_user <= pit_rise_during_user + 1;
        $display("PIT_RISE #%0d @%0d cpl=%0d efl=0x%08x pc=0x%08x pic_irr=0x%02x",
                 pit_rise_count, cyc, dut.u_core.cpl_q, dut.u_core.eflags_q,
                 dut.u_core.pc_q, dut.u_pic.m_irr_q);
      end

      // ---- PIC acknowledge monitor (top-level SoC wires) ----
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack) ack_high_run <= ack_high_run + 1;
      else                 ack_high_run <= 0;
      if (dut.cpu_int_ack && (ack_high_run >= ack_max_run))
        ack_max_run <= ack_high_run + 1;
      if (dut.cpu_int_ack && ack_q) ack_bad_pulse <= ack_bad_pulse + 1;
      if (dut.cpu_int_ack && !ack_q) begin
        ack_total <= ack_total + 1;
        if (ack_total < 8) begin
          ack_cyc[ack_total + 1]    <= cyc;
          ack_vec[ack_total + 1]    <= dut.pic_int_vec;
          ack_picint[ack_total + 1] <= dut.pic_int;
          ack_cpl[ack_total + 1]    <= dut.u_core.cpl_q;
          ack_efl[ack_total + 1]    <= dut.u_core.eflags_q;
          ack_pc[ack_total + 1]     <= dut.u_core.pc_q;
          ack_pitout[ack_total + 1] <= dut.u_pit.out_o[0];
        end
        $display("PIC_ACK #%0d @%0d vec=0x%02x pic_int=%b isr=0x%02x irr=0x%02x cpl=%0d efl=0x%08x pc=0x%08x pit_out=%b",
                 ack_total + 1, cyc, dut.pic_int_vec, dut.pic_int,
                 dut.u_pic.m_isr_q, dut.u_pic.m_irr_q, dut.u_core.cpl_q,
                 dut.u_core.eflags_q, dut.u_core.pc_q, dut.u_pit.out_o[0]);
        if (!dut.pic_int) ack_no_int <= ack_no_int + 1;
        if (dut.pic_int && (dut.pic_int_vec == 8'h20)) ack_vec20 <= ack_vec20 + 1;
        else if (dut.pic_int) ack_other <= ack_other + 1;
        // Close the user-progress window opened by the previous delivery.
        if (ack_total > 0) user_tr_window[ack_total] <= user_tr_since_ack;
        user_tr_since_ack <= 0;
        ack_total_snapshot <= ack_total + 1;
      end
    end
  end

  // ---------------------------------------------------------------------
  // Independent 8N1 decoder sampling only the top-level uart_txd_o pin.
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
  logic [7:0] rx_buf [0:RX_BUF_SIZE-1];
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
              if (rx_count < RX_BUF_SIZE) rx_buf[rx_count] <= rx_shift;
              rx_count <= rx_count + 1;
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
  // Preload helpers, independent checks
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
  integer fail_count;

  task automatic check(input logic ok, input string name);
    begin
      if (ok === 1'b1) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s", pass_count, name);
      end else begin
        fail_count = fail_count + 1;
        $display("CHECK FAIL [%0d] %s", fail_count, name);
        $display("RESULT FAIL: s4a3 ring3 preemption check failed: %s", name);
        $fatal(1);
      end
    end
  endtask

  task automatic expect_eq(input logic [31:0] got, input logic [31:0] exp, input string name);
    begin
      if (got === exp) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s got=0x%08x", pass_count, name, got);
      end else begin
        fail_count = fail_count + 1;
        $display("CHECK FAIL [%0d] %s got=0x%08x exp=0x%08x", fail_count, name, got, exp);
        $display("RESULT FAIL: s4a3 ring3 preemption check failed: %s got=0x%08x exp=0x%08x",
                 name, got, exp);
        $fatal(1);
      end
    end
  endtask

  // Read-only hierarchical snapshot used in diagnostic messages.
  task automatic dump_state(input string why);
    begin
      $display("S4A3_DIAG (%s) cyc=%0d halted=%b sleeping=%b state=%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b",
               why, cyc, halted, sleeping, dut.u_core.state_q, dut.u_core.pc_q,
               dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q);
      $display("S4A3_DIAG ram tick=%0d fail=0x%08x done=%0d eoi=%0d complete=%0d sig=0x%08x progress=%0d user_entered=0x%08x",
               ram_dword(V_TICK_COUNT), ram_dword(V_FAIL_CODE), ram_dword(V_DONE_FLAG),
               ram_dword(V_EOI_COUNT), ram_dword(V_COMPLETE), ram_dword(V_FINAL_SIG),
               ram_dword(V_PROGRESS), ram_dword(V_USER_ENTERED));
      $display("S4A3_DIAG ack_total=%0d rx_count=%0d frame_err=%0d traces=%0d exc=%0d user_traces=%0d user_if1=%0d cpl3_entries=%0d",
               ack_total, rx_count, frame_err, tr_count, exc_count, user_tr_count,
               user_if1_tr, cpl3_entries);
      $write("S4A3_DIAG uart_text=");
      for (int k = 0; k < rx_count && k < RX_BUF_SIZE; k = k + 1) begin
        if (rx_buf[k] == 8'h0A) $write("\\n");
        else if (rx_buf[k] >= 8'h20 && rx_buf[k] < 8'h7F) $write("%c", rx_buf[k]);
        else $write("\\x%02x", rx_buf[k]);
      end
      $write("\n");
    end
  endtask

  // Compare one expected ASCII line against received bytes starting at pos.
  // Returns 1 when every byte and the newline match.
  function automatic logic line_matches(input string line, input integer pos);
    integer k;
    logic ok;
    logic [7:0] rb;
    logic [7:0] lb;
    begin
      ok = 1'b1;
      for (k = 0; k < line.len(); k = k + 1) begin
        rb = rx_buf[pos + k];
        lb = line[k];
        // ASCII hex digits are compared case-insensitively (pin sends A-F).
        if (rb >= 8'h41 && rb <= 8'h5A) rb = rb | 8'h20;
        if (lb >= 8'h41 && lb <= 8'h5A) lb = lb | 8'h20;
        if ((pos + k) >= rx_count) ok = 1'b0;
        else if (rb !== lb) ok = 1'b0;
      end
      line_matches = ok;
    end
  endfunction

  integer i;
  integer k;
  integer idx;
  integer matched_edge;
  integer prev_edge;
  integer eidx;
  integer win;
  integer timeout_cycles;
  integer ack_interval;
  integer pit_edge;
  logic [31:0] bound [0:NTICKS-1];
  logic [31:0] f_eip [0:NTICKS-1];
  logic [31:0] f_eax [0:NTICKS-1];
  logic [31:0] f_prog [0:NTICKS-1];
  logic [31:0] f_eax_prev;
  logic [31:0] frame_delta;
  logic [31:0] frame_checksum;
  logic [31:0] live_efl;
  logic [31:0] prog_final;
  logic [31:0] uart_line;
  logic [31:0] rx_pos;
  logic [31:0] rxv;
  logic [31:0] rx_expect;
  string lstr;
  string cname;
  string bline;
  logic found;
  logic ok;

  initial begin
    pass_count = 0;
    fail_count = 0;
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = DBG_EAX;
    uart_rxd = 1'b1;

    for (i = 0; i < PROG_WORDS; i = i + 1) image[i] = 32'd0;
    $readmemh("build/s4a3_ring3_preempt.hex", image);

    // Reset stub at FFFFFFF0: cli; xor ax,ax; mov ss,ax; mov sp,0x7000;
    // mov ds,ax; jmp far 0000:0000.
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);

    // Preload the assembled test image through the top-level boot port only.
    for (i = 0; i < PROG_WORDS; i = i + 1) boot_word(i * 4, image[i]);

    @(negedge clk);
    rst_n = 1'b1;

    timeout_cycles = 0;
    while ((halted !== 1'b1) && (timeout_cycles < 500000)) begin
      @(posedge clk);
      #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (halted !== 1'b1) begin
      dump_state("TIMEOUT");
      $display("RESULT FAIL: s4a3 timed out after %0d cycles", timeout_cycles);
      $fatal(1);
    end
    // Let the last UART frame and monitors settle.
    repeat (40) @(posedge clk);
    #1;

    // Force a fresh read of DBG_EAX through the top-level debug port.
    dbg_reg = DBG_EAX;
    #1;

    // ---------------- program completion / no-fault invariants ----------------
    $display("S4A3_STATE cycles=%0d traces=%0d user_traces=%0d user_if1_traces=%0d exc=%0d EAX=0x%08x fail_code=0x%08x done_flag=%0d",
             timeout_cycles, tr_count, user_tr_count, user_if1_tr, exc_count, dbg_data,
             ram_dword(V_FAIL_CODE), ram_dword(V_DONE_FLAG));
    $display("S4A3_TICKS tick_count=%0d eoi_count=%0d int80_count=%0d complete=%0d final_sig=0x%08x uart_done=%0d final_irq_mask=0x%02x",
             ram_dword(V_TICK_COUNT), ram_dword(V_EOI_COUNT), ram_dword(V_INT80_COUNT),
             ram_dword(V_COMPLETE), ram_dword(V_FINAL_SIG), ram_dword(V_UART_DONE),
             ram_dword(V_FINAL_IRQ_MASK) & 32'hFF);
    for (k = 0; k < NTICKS + 1; k = k + 1) begin
      $display("S4A3_TICKRAW slot=%0d eip=0x%08x cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x eax=%0d ecx=%0d edx=0x%08x ebx=0x%08x ebp=0x%08x esi=0x%08x edi=0x%08x pushad_esp=0x%08x entry_esp=0x%08x live_efl=0x%08x isr_pre=0x%02x irr_pre=0x%02x chk_pre=0x%08x eip_idx=%0d delta=%0d",
               k, tick_word(k, F_EIP), tick_word(k, F_CS) & 32'hFFFF, tick_word(k, F_EFLAGS),
               tick_word(k, F_UESP), tick_word(k, F_USS) & 32'hFFFF, tick_word(k, F_EAX),
               tick_word(k, F_ECX), tick_word(k, F_EDX), tick_word(k, F_EBX), tick_word(k, F_EBP),
               tick_word(k, F_ESI), tick_word(k, F_EDI), tick_word(k, F_PUSHAD_ESP),
               tick_word(k, F_ENTRY_ESP), tick_word(k, F_LIVE_EFL), tick_word(k, F_ISR_PRE) & 32'hFF,
               tick_word(k, F_IRR_PRE) & 32'hFF, tick_word(k, F_CHK_PRE), tick_word(k, F_EIP_IDX),
               tick_word(k, F_EAX_DELTA));
    end

    check(halted === 1'b1, "terminal HLT reached (halted_o high)");
    check(sleeping === 1'b0, "never entered sleep at terminal halt");
    expect_eq(ram_dword(V_FAIL_CODE), 32'h0, "handler fail_code is zero");
    expect_eq(ram_dword(V_TICK_COUNT), NTICKS, "five real timer deliveries counted");
    expect_eq(ram_dword(V_EOI_COUNT), NTICKS, "five non-specific EOIs sent");
    expect_eq(ram_dword(V_DONE_FLAG), 32'h1, "handler raised shared done flag");
    expect_eq(ram_dword(V_COMPLETE), 32'h1, "INT80 marked completion");
    expect_eq(ram_dword(V_FINAL_SIG), SIG_OK, "INT80 final signature");
    expect_eq(dbg_data, SIG_OK, "top-level debug port EAX equals signature");
    expect_eq(ram_dword(V_UART_DONE), 32'h1, "UART transmitter empty before completion");
    expect_eq(ram_dword(V_FINAL_IRQ_MASK), 32'h0000_00FF, "handler masked all master IRQs after tick 5");
    expect_eq(exc_count, 0, "no exception trace emitted");
    expect_eq(sleep_cycles, 0, "no S_SLEEP cycles");
    expect_eq(exc_state_cycles, 0, "no S_EXC/S_EXC_HALT cycles");
    check(halt_state_cycles > 0, "terminal S_HALT observed");
    expect_eq(halted_without_complete, 0, "halted_o never high before completion");
    expect_eq(wakeable_bad, 0, "wakeable_hlt_o stayed high");
    check(intret_state_cycles > 0, "IRETD state machine executed");

    // ---------------- user entry / final user continuation ----------------
    expect_eq(ram_dword(V_USER_ENTERED), BOOT_MARKER, "user entered CPL3 and published boot marker");
    expect_eq(ram_dword(V_USER_EFL), USER_EFL, "user-visible EFLAGS after POPFD (IF=1,IOPL=0)");
    expect_eq(ram_dword(V_USER_POST_MARKER), DONE_MARKER, "user reached done path after final return");
    prog_final = ram_dword(V_USER_PROGRESS_FINAL);
    $display("S4A3_USER_FINAL eax=%0d [V_PROGRESS]=%0d progress_final=%0d efl=0x%08x esp=0x%08x ecx=%0d edx=0x%08x ebx=0x%08x ebp=0x%08x esi=0x%08x edi=0x%08x",
             ram_dword(V_USER_FINAL_EAX), ram_dword(V_PROGRESS), prog_final,
             ram_dword(V_USER_EFL_FINAL), ram_dword(V_USER_FINAL_ESP),
             ram_dword(V_USER_FINAL_ECX), ram_dword(V_USER_FINAL_EDX),
             ram_dword(V_USER_FINAL_EBX), ram_dword(V_USER_FINAL_EBP),
             ram_dword(V_USER_FINAL_ESI), ram_dword(V_USER_FINAL_EDI));
    expect_eq(ram_dword(V_USER_FINAL_EAX), prog_final, "final user EAX equals published progress");
    expect_eq(ram_dword(V_PROGRESS), prog_final, "final memory progress equals user EAX");
    expect_eq(ram_dword(V_USER_FINAL_ECX), 32'd1, "user observed done flag = 1 in ECX");
    expect_eq(ram_dword(V_USER_FINAL_EDX), 32'h4444_4444, "final user EDX marker preserved until done");
    expect_eq(ram_dword(V_USER_FINAL_EBX), 32'h2222_2222, "final user EBX marker preserved");
    expect_eq(ram_dword(V_USER_FINAL_EBP), 32'h7777_7777, "final user EBP marker preserved");
    expect_eq(ram_dword(V_USER_FINAL_ESI), 32'h5555_5555, "final user ESI marker preserved");
    expect_eq(ram_dword(V_USER_FINAL_EDI), 32'h6666_6666, "final user EDI marker preserved");
    expect_eq(ram_dword(V_USER_FINAL_ESP), USER_ESP, "final user ESP restored");
    expect_eq(ram_dword(V_USER_EFL_FINAL), USER_EFL, "final user EFLAGS still IF=1 as set");

    // ---------------- INT 0x80 return-to-kernel frame ----------------
    $display("S4A3_INT80 count=%0d eax=0x%08x entry_esp=0x%08x frame_eip=0x%08x expect=0x%08x cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x",
             ram_dword(V_INT80_COUNT), ram_dword(V_INT80_USER_EAX), ram_dword(V_INT80_ENTRY_ESP),
             ram_dword(V_INT80_FRAME_EIP), ram_dword(V_INT80_EXPECT_EIP),
             ram_dword(V_INT80_FRAME_CS) & 32'hFFFF, ram_dword(V_INT80_FRAME_EFL),
             ram_dword(V_INT80_FRAME_UESP), ram_dword(V_INT80_FRAME_USS) & 32'hFFFF);
    expect_eq(ram_dword(V_INT80_COUNT), 32'd1, "exactly one INT 0x80 from user");
    expect_eq(ram_dword(V_INT80_USER_EAX), 32'h0000_0080, "INT80 saved user EAX = 0x80");
    expect_eq(ram_dword(V_INT80_ENTRY_ESP), KERNEL_ENTRY, "INT80 used TSS kernel entry stack");
    expect_eq(ram_dword(V_INT80_FRAME_EIP), ram_dword(V_INT80_EXPECT_EIP), "INT80 saved EIP after INT instruction");
    expect_eq(ram_dword(V_INT80_FRAME_CS), 32'h0000_001B, "INT80 saved CS=0x1B");
    expect_eq(ram_dword(V_INT80_FRAME_EFL), USER_EFL, "INT80 saved EFLAGS=0xA96 (IF=1)");
    expect_eq(ram_dword(V_INT80_FRAME_UESP), USER_ESP, "INT80 saved user ESP=0x30000");
    expect_eq(ram_dword(V_INT80_FRAME_USS), 32'h0000_0023, "INT80 saved user SS=0x23");
    expect_eq(ram_dword(V_INT80_SAVED_EAX), 32'h0000_0080, "INT80 pushad saved EAX=0x80");
    expect_eq(ram_dword(V_INT80_SAVED_ECX), 32'd1, "INT80 pushad saved ECX=1");
    expect_eq(ram_dword(V_INT80_SAVED_EDX), USER_EFL, "INT80 pushad saved EDX=EFLAGS captured before call");
    expect_eq(ram_dword(V_INT80_SAVED_EBX), 32'h2222_2222, "INT80 pushad saved EBX marker");
    expect_eq(ram_dword(V_INT80_SAVED_EBP), 32'h7777_7777, "INT80 pushad saved EBP marker");
    expect_eq(ram_dword(V_INT80_SAVED_ESI), 32'h5555_5555, "INT80 pushad saved ESI marker");
    expect_eq(ram_dword(V_INT80_SAVED_EDI), 32'h6666_6666, "INT80 pushad saved EDI marker");
    expect_eq(ram_dword(V_INT80_SAVED_ESP), KERNEL_ENTRY, "INT80 pushad-saved ESP is kernel entry ESP=0x3EFEC (user ESP is in hardware frame)");

    // ---------------- boundary table sanity ----------------
    bline = "";
    for (i = 0; i < NTICKS; i = i + 1) begin
      bound[i] = ram_dword(V_BOUND_TAB + i * 4);
      bline = {bline, $sformatf(" [%0d]=0x%08x", i, bound[i])};
    end
    $display("S4A3_BOUND_TABLE%s", bline);
    for (i = 0; i < NTICKS; i = i + 1) begin
      if (i > 0) check(bound[i] > bound[i-1], $sformatf("boundary table entry %0d strictly ascending", i));
    end

    // ---------------- top-level PIC ack monitor ----------------
    expect_eq(ack_total, NTICKS, "top-level cpu_int_ack pulses count");
    expect_eq(ack_vec20, NTICKS, "acknowledged vectors all 0x20");
    expect_eq(ack_other, 0, "no unexpected PIC vector acknowledged");
    expect_eq(ack_no_int, 0, "every ack had pic_int asserted");
    expect_eq(ack_bad_pulse, 0, "cpu_int_ack never high for more than one cycle");
    expect_eq(ack_max_run, 1, "maximum cpu_int_ack high run is one cycle");
    expect_eq(ram_dword(V_TICK_COUNT), ack_total, "handler tick count equals hardware acks");
    expect_eq(ram_dword(V_EOI_COUNT), ack_total, "EOI count equals hardware acks");

    for (i = 1; i <= NTICKS; i = i + 1) begin
      $display("S4A3_ACK #%0d cyc=%0d vec=0x%02x pic_int=%b cpl=%0d efl=0x%08x pc=0x%08x pit_out=%b",
               i, ack_cyc[i], ack_vec[i], ack_picint[i], ack_cpl[i], ack_efl[i], ack_pc[i], ack_pitout[i]);
      expect_eq(ack_picint[i], 1'b1, $sformatf("ack #%0d pic_int high", i));
      expect_eq(ack_vec[i], 8'h20, $sformatf("ack #%0d vector is 0x20", i));
      expect_eq(ack_cpl[i], 2'd3, $sformatf("ack #%0d accepted while CPL=3", i));
      expect_eq(ack_efl[i], USER_EFL, $sformatf("ack #%0d sampled user EFLAGS=0xA96 (IF=1)", i));
      expect_eq(tick_word(i-1, F_EIP), ack_pc[i], $sformatf("tick %0d saved EIP equals core pc at ack", i));
    end

    // ---------------- PIT -> IRQ timing: each ack follows a real PIT edge ----------------
    prev_edge = -1;
    $display("S4A3_PIT_RISE_COUNT total=%0d during_user_if1=%0d", pit_rise_count, pit_rise_during_user);
    for (i = 1; i <= NTICKS; i = i + 1) begin
      matched_edge = -1;
      for (eidx = 0; (eidx < pit_rise_count) && (eidx < 256); eidx = eidx + 1) begin
        if (pit_rise_cyc[eidx] <= ack_cyc[i]) matched_edge = pit_rise_cyc[eidx];
      end
      $display("S4A3_TICK_TIMING #%0d ack_cyc=%0d last_pit_rise=%0d latency=%0d",
               i, ack_cyc[i], matched_edge, ack_cyc[i] - matched_edge);
      check(matched_edge >= 0, $sformatf("tick %0d had a preceding PIT OUT rising edge", i));
      check((ack_cyc[i] - matched_edge) >= 0 && (ack_cyc[i] - matched_edge) <= 32,
            $sformatf("tick %0d ack follows PIT rising edge within 32 clocks", i));
      check(matched_edge > prev_edge, $sformatf("tick %0d maps to a distinct later PIT rising edge", i));
      prev_edge = matched_edge;
      if (i > 1) begin
        ack_interval = ack_cyc[i] - ack_cyc[i-1];
        $display("S4A3_TICK_INTERVAL #%0d->#%0d clocks=%0d period=%0d", i-1, i, ack_interval, TIMER_PERIOD);
        check((ack_interval >= TIMER_PERIOD - 64) && (ack_interval <= TIMER_PERIOD + 64),
              $sformatf("ack #%0d-#%0d interval within period %0d +/- 64 clocks (got %0d)", i-1, i, TIMER_PERIOD, ack_interval));
      end
    end
    check(pit_rise_during_user > 0, "at least one PIT OUT rising edge occurred while user CPL3 IF=1 was executing");

    // ---------------- IRETD returns to CPL3 and user-execution windows ----------------
    expect_eq(cpl3_entries, NTICKS + 1, "six CPL3 entries: initial IRETD + five returns after timer handlers");
    for (i = 1; i <= NTICKS; i = i + 1) begin
      ok = (cpl3_entry_cyc[i+1] > ack_cyc[i]) && (cpl3_entry_cyc[i+1] < cyc);
      if (i < NTICKS) ok = ok && (cpl3_entry_cyc[i+1] < ack_cyc[i+1]);
      check(ok, $sformatf("CPL3 re-entered after ack #%0d at %0d before next event", i, cpl3_entry_cyc[i+1]));
    end
    for (i = 1; i <= NTICKS; i = i + 1) begin
      win = (i == NTICKS) ? user_tr_since_ack : user_tr_window[i];
      $display("S4A3_USER_WINDOW after_tick=%0d committed_user_traces=%0d", i, win);
      check(win > 0, $sformatf("user executed committed instructions at CPL3 after tick %0d return", i));
      check(win >= 4, $sformatf("user made at least 4 instruction commits after tick %0d return (got %0d)", i, win));
    end
    check(user_if1_tr > 0, "user instructions committed at CPL3 with IF=1 in EFLAGS");

    // ---------------- per-delivery frame contract ----------------
    for (i = 0; i < NTICKS; i = i + 1) begin
      f_eip[i] = tick_word(i, F_EIP);
      f_eax[i] = tick_word(i, F_EAX);
      f_prog[i] = tick_word(i, F_PROG_MEM);
      found = 1'b0;
      idx = 0;
      for (k = 0; k < NTICKS; k = k + 1) begin
        if (f_eip[i] == bound[k]) begin
          found = 1'b1;
          idx = k;
        end
      end
      $display("S4A3_FRAME #%0d eip=0x%08x boundary_idx=%0d cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x eax=%0d prog_mem=%0d",
               i + 1, f_eip[i], idx, tick_word(i, F_CS) & 32'hFFFF, tick_word(i, F_EFLAGS),
               tick_word(i, F_UESP), tick_word(i, F_USS) & 32'hFFFF, f_eax[i], f_prog[i]);
      $display("S4A3_FRAME_GPR #%0d eax=%0d ecx=%0d edx=0x%08x ebx=0x%08x ebp=0x%08x esi=0x%08x edi=0x%08x pushad_esp=0x%08x entry_esp=0x%08x",
               i + 1, tick_word(i, F_EAX), tick_word(i, F_ECX), tick_word(i, F_EDX),
               tick_word(i, F_EBX), tick_word(i, F_EBP), tick_word(i, F_ESI),
               tick_word(i, F_EDI), tick_word(i, F_PUSHAD_ESP), tick_word(i, F_ENTRY_ESP));
      $display("S4A3_FRAME_CTX #%0d live_cs=0x%04x live_ss=0x%04x live_efl=0x%08x isr_pre=0x%02x irr_pre=0x%02x isr_post=0x%02x irr_post=0x%02x chk_pre=0x%08x chk_post=0x%08x delta=%0d",
               i + 1, tick_word(i, F_LIVE_CS) & 32'hFFFF, tick_word(i, F_LIVE_SS) & 32'hFFFF,
               tick_word(i, F_LIVE_EFL), tick_word(i, F_ISR_PRE) & 32'hFF,
               tick_word(i, F_IRR_PRE) & 32'hFF, tick_word(i, F_ISR_POST) & 32'hFF,
               tick_word(i, F_IRR_POST) & 32'hFF, tick_word(i, F_CHK_PRE),
               tick_word(i, F_CHK_POST), tick_word(i, F_EAX_DELTA));

      cname = $sformatf("tick %0d saved EIP is registered user boundary", i + 1);
      check(found === 1'b1, cname);
      expect_eq(tick_word(i, F_EIP_IDX), idx, $sformatf("tick %0d boundary index matches TB lookup", i + 1));
      expect_eq(tick_word(i, F_CS), 32'h0000_001B, $sformatf("tick %0d saved user CS=0x1B (RPL3)", i + 1));
      expect_eq(tick_word(i, F_EFLAGS), USER_EFL, $sformatf("tick %0d saved user EFLAGS=0xA96 (IF=1)", i + 1));
      expect_eq(tick_word(i, F_USS), 32'h0000_0023, $sformatf("tick %0d saved user SS=0x23 (RPL3)", i + 1));
      expect_eq(tick_word(i, F_UESP), USER_ESP, $sformatf("tick %0d saved user ESP=0x30000", i + 1));
      expect_eq(tick_word(i, F_EDX), 32'h4444_4444, $sformatf("tick %0d saved user EDX marker", i + 1));
      expect_eq(tick_word(i, F_EBX), 32'h2222_2222, $sformatf("tick %0d saved user EBX marker", i + 1));
      expect_eq(tick_word(i, F_EBP), 32'h7777_7777, $sformatf("tick %0d saved user EBP marker", i + 1));
      expect_eq(tick_word(i, F_ESI), 32'h5555_5555, $sformatf("tick %0d saved user ESI marker", i + 1));
      expect_eq(tick_word(i, F_EDI), 32'h6666_6666, $sformatf("tick %0d saved user EDI marker", i + 1));
      expect_eq(tick_word(i, F_ECX), 32'd0, $sformatf("tick %0d saved user ECX=done flag read (0 while running)", i + 1));
      expect_eq(tick_word(i, F_ENTRY_ESP), KERNEL_ENTRY, $sformatf("tick %0d TSS ring switch entry ESP=0x3EFEC", i + 1));
      expect_eq(tick_word(i, F_PUSHAD_ESP), KERNEL_ENTRY, $sformatf("tick %0d pushad-saved kernel ESP=0x3EFEC", i + 1));
      expect_eq(tick_word(i, F_LIVE_CS), 32'h0000_0008, $sformatf("tick %0d handler live CS=0x08", i + 1));
      expect_eq(tick_word(i, F_LIVE_SS), 32'h0000_0010, $sformatf("tick %0d handler live SS=0x10", i + 1));
      live_efl = tick_word(i, F_LIVE_EFL);
      expect_eq(live_efl & 32'h0000_0200, 32'h0, $sformatf("tick %0d handler entry EFLAGS IF=0", i + 1));
      expect_eq(live_efl & 32'h0000_3000, 32'h0, $sformatf("tick %0d handler entry EFLAGS IOPL=0", i + 1));
      expect_eq(live_efl & 32'h0000_0002, 32'h2, $sformatf("tick %0d handler entry EFLAGS bit1=1", i + 1));
      expect_eq(tick_word(i, F_ISR_PRE), 32'h1, $sformatf("tick %0d master ISR pre-EOI = IRQ0 only", i + 1));
      expect_eq(tick_word(i, F_IRR_PRE), 32'h0, $sformatf("tick %0d master IRR pre-EOI = 0", i + 1));
      expect_eq(tick_word(i, F_ISR_POST), 32'h0, $sformatf("tick %0d master ISR post-EOI = 0", i + 1));
      expect_eq(tick_word(i, F_IRR_POST), 32'h0, $sformatf("tick %0d master IRR post-EOI = 0", i + 1));
      frame_checksum = tb_checksum(i);
      expect_eq(tick_word(i, F_CHK_PRE), frame_checksum, $sformatf("tick %0d pre-EOI checksum equals TB recomputation", i + 1));
      expect_eq(tick_word(i, F_CHK_POST), frame_checksum, $sformatf("tick %0d post-EOI checksum equals TB recomputation", i + 1));
      check(tick_word(i, F_CHK_PRE) == tick_word(i, F_CHK_POST), $sformatf("tick %0d saved frame unchanged across EOI", i + 1));
      check((f_eax[i] - f_prog[i]) <= 32'd1, $sformatf("tick %0d saved EAX consistent with [V_PROGRESS] (diff 0 or 1)", i + 1));
      f_eax_prev = (i == 0) ? 32'd0 : f_eax[i-1];
      check(f_eax[i] > f_eax_prev, $sformatf("tick %0d saved user EAX strictly advanced (prev=%0d now=%0d)", i + 1, f_eax_prev, f_eax[i]));
      frame_delta = f_eax[i] - f_eax_prev;
      expect_eq(tick_word(i, F_EAX_DELTA), frame_delta, $sformatf("tick %0d recorded EAX delta matches TB subtraction", i + 1));
      check(frame_delta >= 16, $sformatf("tick %0d real user computation advanced EAX by at least 16 (got %0d)", i + 1, frame_delta));
      check(f_prog[i] > 0, $sformatf("tick %0d published progress marker nonzero", i + 1));
    end
    $display("S4A3_PROGRESS tick_eax=[%0d,%0d,%0d,%0d,%0d] final_user_eax=%0d",
             f_eax[0], f_eax[1], f_eax[2], f_eax[3], f_eax[4], prog_final);
    check(prog_final >= f_eax[NTICKS-1], "final user progress not below tick 5 saved EAX");
    check((prog_final - f_eax[NTICKS-1]) <= 32'd1, "after tick 5 return user completes current iteration (final EAX - tick5 EAX <= 1)");

    // ---------------- external UART bytes (sampled only from uart_txd_o) ----------------
    $display("S4A3_UART_RX total_bytes=%0d frame_err=%0d", rx_count, frame_err);
    $write("S4A3_UART_TEXT ");
    for (k = 0; k < rx_count && k < RX_BUF_SIZE; k = k + 1) begin
      if (rx_buf[k] == 8'h0A) $write("\\n");
      else if (rx_buf[k] >= 8'h20 && rx_buf[k] < 8'h7F) $write("%c", rx_buf[k]);
      else $write("\\x%02x", rx_buf[k]);
    end
    $write("\n");
    expect_eq(frame_err, 0, "UART decoder saw zero framing errors");
    expect_eq(rx_count, 169, "external UART byte count = 5*29 + 24 = 169");
    rx_pos = 0;
    for (i = 0; i < NTICKS; i = i + 1) begin
      lstr = $sformatf("T%0d EIP=%08x EAX=%08x\n", i + 1, f_eip[i], f_eax[i]);
      ok = line_matches(lstr, rx_pos);
      if (!ok) begin
        $display("S4A3_UART_MISMATCH line=%0d pos=%0d expected=%s", i, rx_pos, lstr);
      end
      check(ok === 1'b1, $sformatf("external UART progress line %0d matches saved-frame values: %s", i + 1, lstr));
      // Independent parse of the EAX field printed on the pin.
      rxv = 32'd0;
      for (k = 0; k < 8; k = k + 1) begin
        rxv = (rxv << 4) | ((rx_buf[rx_pos + 20 + k] >= 8'h30 && rx_buf[rx_pos + 20 + k] <= 8'h39) ?
                            (rx_buf[rx_pos + 20 + k] - 8'h30) : ((rx_buf[rx_pos + 20 + k] | 8'h20) - 8'h61 + 10));
      end
      expect_eq(rxv, f_eax[i], $sformatf("UART line %0d EAX field decoded from pin equals frame EAX", i + 1));
      rx_pos = rx_pos + lstr.len();
    end
    lstr = "S4A3 RING3 PREEMPT PASS\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "external UART final success line matches exactly");
    rx_pos = rx_pos + lstr.len();
    expect_eq(rx_pos, rx_count, "all received UART bytes accounted for by expected lines");

    // ---------------- summary ----------------
    $display("S4A3_SUMMARY checks_passed=%0d checks_failed=%0d ack_total=%0d tick_count=%0d eoi_count=%0d rx_bytes=%0d frame_err=%0d",
             pass_count, fail_count, ack_total, ram_dword(V_TICK_COUNT), ram_dword(V_EOI_COUNT), rx_count, frame_err);
    $display("S4A3_HASH_EVIDENCE asm_bin_bytes=54290 boundary_table=[0x%08x,0x%08x,0x%08x,0x%08x,0x%08x]",
             bound[0], bound[1], bound[2], bound[3], bound[4]);
    $display("RESULT PASS: s4a3 ring3 PIT preemption (%0d checks, %0d deliveries, %0d UART bytes)", pass_count, ack_total, rx_count);
    $finish;
  end
endmodule
