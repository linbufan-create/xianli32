// tb_xianli32_s4a4_if0_enable.sv -- S4a4 real-SoC directed test:
// non-HLT instruction stream with IF=0, real PIT ch0 -> master 8259 IRQ0
// pending, followed by IF enable via STI (ring3 primary + ring0), MOV SS,
// POP SS, POPFD, IRETD. Instantiates ONLY the real xianli32_soc top level;
// clocks/reset, boot-port RAM preload, UART RX idle and read-only dbg_reg
// are the only inputs. External uart_txd_o is decoded bit-by-bit (8N1).
// Hierarchical reads are corroborating evidence only; nothing is forced or
// internally driven. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a4_if0_enable;
  import xianli32_pkg::*;
  `include "s4a4_symbols.svh"

  localparam int UART_DIVISOR = 1;
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int TICK_DIV = 4;
  localparam int PIT_COUNT = 16'h3000;
  localparam int TIMER_PERIOD = PIT_COUNT * TICK_DIV; // 49152 clocks
  localparam int RX_BUF_SIZE = 1024;
  localparam int MAX_CYCLES = 2000000;
  localparam int NEVT = 9; // expected timer deliveries (5 ring0 + 4 real CPL3)

  localparam logic [31:0] SIG_OK      = 32'h5334_4134; // "S4A4"
  localparam logic [31:0] USER_ESP    = 32'h0003_0000;
  localparam logic [31:0] KERNEL_TOP  = 32'h0003_F000;
  localparam logic [31:0] KERNEL_ENTRY_R3 = 32'h0003_EFEC; // TSS switch: -20 bytes
  localparam logic [31:0] KERNEL_ENTRY_R0 = 32'h0003_EFF4; // same-level: -12 bytes
  localparam logic [31:0] KERNEL_ENTRY_GP = 32'h0003_EFE8; // #GP with error: -24 bytes
  localparam logic [31:0] REC_BASE    = 32'h0000_4200;
  localparam logic [31:0] REC_STRIDE  = 32'h0000_0080;

  // Observed RAM variables (pinned by sim/tests/s4a4_if0_enable.asm).
  localparam logic [31:0] V_E_POST        = 32'h4000;
  localparam logic [31:0] V_B1            = 32'h4004;
  localparam logic [31:0] V_POST_B1       = 32'h4008;
  localparam logic [31:0] V_M1            = 32'h400C;
  localparam logic [31:0] V_M1_POST       = 32'h4010;
  localparam logic [31:0] V_M2            = 32'h4014;
  localparam logic [31:0] V_MOVSS_DONE    = 32'h4018;
  localparam logic [31:0] V_C1            = 32'h401C;
  localparam logic [31:0] V_POPSS_DONE    = 32'h4020;
  localparam logic [31:0] V_C2            = 32'h4024;
  localparam logic [31:0] V_M4            = 32'h4028;
  localparam logic [31:0] V_D1            = 32'h402C;
  localparam logic [31:0] SNAP_BASE       = 32'h4000;
  localparam logic [31:0] V_IRQ_COUNT     = 32'h4040;
  localparam logic [31:0] V_EOI_COUNT     = 32'h4044;
  localparam logic [31:0] V_FAIL_CODE     = 32'h4048;
  localparam logic [31:0] V_PHASE         = 32'h404C;
  localparam logic [31:0] V_COMPLETE      = 32'h4050;
  localparam logic [31:0] V_FINAL_SIG     = 32'h4054;
  localparam logic [31:0] V_WAIT_ITERS    = 32'h4058;
  localparam logic [31:0] V_SPIN_ITERS    = 32'h405C;
  localparam logic [31:0] V_E_POLL_ITERS  = 32'h4060;
  localparam logic [31:0] V_FINAL_IRQ_MASK= 32'h4064;
  localparam logic [31:0] V_INT80_HIT     = 32'h4068;
  localparam logic [31:0] V_UART_DONE     = 32'h406C;
  localparam logic [31:0] V_LIVE_EFL      = 32'h4074;
  localparam logic [31:0] V_REC_PTR       = 32'h4078;
  localparam logic [31:0] V_HANDLER_DONE  = 32'h407C;
  localparam logic [31:0] V_NEG_ERR       = 32'h4080;
  localparam logic [31:0] V_NEG_FRAME_EIP = 32'h4084;
  localparam logic [31:0] V_NEG_FRAME_CS  = 32'h4088;
  localparam logic [31:0] V_NEG_FRAME_EFL = 32'h408C;
  localparam logic [31:0] V_NEG_ENTRY_ESP = 32'h4090;
  localparam logic [31:0] V_NEG_AFTER_EFL = 32'h4094;
  localparam logic [31:0] V_NEG_DONE      = 32'h4098;
  localparam logic [31:0] V_NEG_IRQ_PRE   = 32'h409C;
  localparam logic [31:0] V_GP_HIT        = 32'h40A0;
  localparam logic [31:0] V_G4_INC        = 32'h40A4;
  localparam logic [31:0] V_G4_POST       = 32'h40A8;
  localparam logic [31:0] V_G3_NEXT_INC   = 32'h40AC;
  localparam logic [31:0] V_G3_POST       = 32'h40B0;

  // Record offsets.
  localparam logic [31:0] F_EIP      = 32'h00;
  localparam logic [31:0] F_CS       = 32'h04;
  localparam logic [31:0] F_EFL      = 32'h08;
  localparam logic [31:0] F_UESP     = 32'h0C;
  localparam logic [31:0] F_USS      = 32'h10;
  localparam logic [31:0] F_EAX      = 32'h14;
  localparam logic [31:0] F_EBX      = 32'h18;
  localparam logic [31:0] F_ECX      = 32'h1C;
  localparam logic [31:0] F_EDX      = 32'h20;
  localparam logic [31:0] F_ESI      = 32'h24;
  localparam logic [31:0] F_EDI      = 32'h28;
  localparam logic [31:0] F_EBP      = 32'h2C;
  localparam logic [31:0] F_HCS      = 32'h30;
  localparam logic [31:0] F_HSS      = 32'h34;
  localparam logic [31:0] F_LIVE_EFL = 32'h38;
  localparam logic [31:0] F_ENTRY_ESP= 32'h3C;
  localparam logic [31:0] F_ISR_PRE  = 32'h40;
  localparam logic [31:0] F_IRR_PRE  = 32'h44;
  localparam logic [31:0] F_ISR_POST = 32'h48;
  localparam logic [31:0] F_IRR_POST = 32'h4C;
  localparam logic [31:0] F_SNAP     = 32'h50;

  // Core state encoding.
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

  function automatic logic [31:0] rec(input integer idx, input logic [31:0] off);
    rec = ram_dword(REC_BASE + idx * REC_STRIDE + off);
  endfunction

  // Snapshot captured by the handler into its per-delivery record (not live RAM).
  function automatic logic [31:0] snap(input integer idx, input integer slot);
    snap = rec(idx, F_SNAP + 4 * slot);
  endfunction

  // Watch list of boundary instructions (committed trace events).
  function automatic integer watch_index(input logic [31:0] e);
    case (e)
      SYM_E_RESUME:  watch_index = 0;
      SYM_B1_NEXT:   watch_index = 1;
      SYM_B1_RESUME: watch_index = 2;
      SYM_C1_RESUME: watch_index = 3;
      SYM_C2_RESUME: watch_index = 4;
      SYM_D1_RESUME: watch_index = 5;
      SYM_D1_NEXT:   watch_index = 6;
      SYM_G1_NEXT:   watch_index = 7;
      SYM_G1_RESUME: watch_index = 8;
      SYM_G2_NEXT:   watch_index = 9;
      SYM_G2_RESUME: watch_index = 10;
      SYM_G4_NEXT:   watch_index = 11;
      SYM_G4_RESUME: watch_index = 12;
      SYM_G3_NEXT:   watch_index = 13;
      SYM_G3_NEXT2:  watch_index = 14;
      SYM_G3_RESUME: watch_index = 15;
      default:       watch_index = -1;
    endcase
  endfunction

  function automatic string watch_name(input integer idx);
    case (idx)
      0: watch_name = "E_RESUME";
      1: watch_name = "B1_NEXT_INC";
      2: watch_name = "B1_RESUME";
      3: watch_name = "C1_RESUME";
      4: watch_name = "C2_RESUME";
      5: watch_name = "D1_RESUME_INC";
      6: watch_name = "D1_NEXT";
      7: watch_name = "G1_NEXT_INC";
      8: watch_name = "G1_RESUME";
      9: watch_name = "G2_NEXT_NOP";
      10: watch_name = "G2_RESUME";
      11: watch_name = "G4_NEXT_INC";
      12: watch_name = "G4_RESUME";
      13: watch_name = "G3_NEXT_INC";
      14: watch_name = "G3_NEXT2_NOP";
      15: watch_name = "G3_RESUME";
      default: watch_name = "?";
    endcase
  endfunction

  // ---------------------------------------------------------------------
  // Monitors (read-only taps; no force, no internal drive).
  // ---------------------------------------------------------------------
  integer cyc;
  integer tr_count;
  integer user_tr_count;
  integer user_if1_tr;
  integer ring3_if0_commits;
  integer user_tr_since_ack;
  integer ring0_sti_commits;
  integer ring3_sti_commits;
  integer hlt_commits;
  integer hlt_before_complete;
  integer exc_count;
  integer sleep_cycles;
  integer halt_cycles;
  integer halt_before_complete_cycles;
  integer exc_state_cycles;
  integer intr_state_cycles;
  integer wakeable_bad;
  integer pending_if0_cycles;
  integer first_pending_seen;
  integer first_pending_cyc;
  integer first_pending_tr;
  integer pic_irr0_rise_count;
  integer prev_irr0;
  integer ack_total;
  integer ack_vec20;
  integer ack_other;
  integer ack_no_int;
  integer ack_bad_pulse;
  integer ack_high_run;
  integer ack_max_run;
  integer ack_while_if0;
  integer ack_cpl3;
  integer pit_rise_count;
  integer pit_rise_if0_pending;
  integer pit_rise_if1;
  integer pit_rise_during_cpl3_if0;
  integer cpl3_entries;
  integer cpl3_leave_count;
  integer prev_state_dbg;
  integer prev_cpl_dbg;
  integer wi;
  integer hidx;
  integer h;
  integer j;
  // G3 IF-already-1 STI control (internal read-only shadow probe only).
  integer shadow_rise_count;
  integer g3_sti_seen;
  integer g3_sti_prev_if;
  integer g3_shadow_rises;
  integer g3_open_seen;
  integer g3_movss_seen;
  integer g3_movss_shadow_seen;
  integer g3_movss_shadow_cycles;
  integer g3_open_cyc;
  integer g3_movss_cyc;
  integer g3_sti_if1_cyc;
  integer pic_irr0_last_rise_cyc;
  logic [31:0] g3_open_efl;
  logic [31:0] g3_movss_efl;
  integer g4_sti_seen;
  integer g4_inc_commit_seen;
  integer g4_sti_cyc;
  integer g4_inc_cyc;
  logic [31:0] g4_sti_efl;
  logic [31:0] g4_inc_efl;
  // #GP observability and privilege-negative read-only shadow/ACK window.
  integer exc_vec_seen;
  logic [31:0] exc_err_seen;
  logic exc_has_err_seen;
  logic [31:0] exc_saved_eip_seen;
  integer neg_win_active;
  integer neg_win_started;
  integer neg_win_done;
  integer neg_win_end_cyc;
  integer neg_start_cyc;
  integer neg_shadow_high_cycles;
  integer neg_shadow_rises;
  integer neg_ack_start;
  integer neg_ack_end;
  integer ack8_g4_inc;
  integer ack8_g4_post;
  integer ack8_g3_next_inc;
  integer ack9_g4_inc;
  integer ack9_g3_next_inc;
  integer ack9_g3_post;
  logic   prev_shadow_dbg;
  logic   prev_commit_if;
  logic [31:0] last_sti_eip_q;
  logic [31:0] last_commit_eip_q;

  logic ack_q;
  logic pit_out_q;
  integer ack_cyc [1:16];
  logic [7:0] ack_vec [1:16];
  logic [1:0] ack_cpl [1:16];
  logic [31:0] ack_efl [1:16];
  logic [31:0] ack_pc [1:16];
  logic ack_picint [1:16];
  logic ack_pitout [1:16];
  integer ack_tr_at [1:16];
  integer ack_user_tr_window [1:16];
  integer ack_pending_if0_cycles [1:16];
  integer ack_first_pending_delta [1:16];
  integer pit_rise_cyc [0:255];
  integer pit_rise_tr [0:255];
  integer pit_rise_pc [0:255];
  integer cpl3_entry_cyc [1:16];

  // Watch counters.
  integer watch_cnt [0:15];
  logic [31:0] watch_efl [0:15];
  integer watch_first_cyc [0:15];
  logic [1:0] watch_cpl [0:15];

  // Last 12 committed instructions before each acknowledge.
  logic [31:0] hist_eip [0:15];
  logic [31:0] hist_efl [0:15];
  logic [7:0]  hist_insn [0:15];
  logic [1:0]  hist_cpl [0:15];
  integer      hist_cyc [0:15];
  integer      hist_wr;
  integer      hist_total;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc <= 0;
      tr_count <= 0;
      user_tr_count <= 0;
      user_if1_tr <= 0;
      ring3_if0_commits <= 0;
      user_tr_since_ack <= 0;
      ring0_sti_commits <= 0;
      ring3_sti_commits <= 0;
      hlt_commits <= 0;
      hlt_before_complete <= 0;
      exc_count <= 0;
      sleep_cycles <= 0;
      halt_cycles <= 0;
      halt_before_complete_cycles <= 0;
      exc_state_cycles <= 0;
      intr_state_cycles <= 0;
      wakeable_bad <= 0;
      pending_if0_cycles <= 0;
      first_pending_seen <= 0;
      first_pending_cyc <= 0;
      first_pending_tr <= 0;
      pic_irr0_rise_count <= 0;
      prev_irr0 <= 0;
      ack_total <= 0;
      ack_vec20 <= 0;
      ack_other <= 0;
      ack_no_int <= 0;
      ack_bad_pulse <= 0;
      ack_high_run <= 0;
      ack_max_run <= 0;
      ack_while_if0 <= 0;
      ack_cpl3 <= 0;
      pit_rise_count <= 0;
      pit_rise_if0_pending <= 0;
      pit_rise_if1 <= 0;
      pit_rise_during_cpl3_if0 <= 0;
      cpl3_entries <= 0;
      cpl3_leave_count <= 0;
      prev_state_dbg <= 0;
      prev_cpl_dbg <= 0;
      shadow_rise_count <= 0;
      g3_sti_seen <= 0;
      g3_sti_prev_if <= 0;
      g3_shadow_rises <= 0;
      g3_open_seen <= 0;
      g3_movss_seen <= 0;
      g3_movss_shadow_seen <= 0;
      g3_movss_shadow_cycles <= 0;
      g3_open_cyc <= 0;
      g3_movss_cyc <= 0;
      g3_sti_if1_cyc <= 0;
      pic_irr0_last_rise_cyc <= 0;
      g3_open_efl <= 0;
      g3_movss_efl <= 0;
      g4_sti_seen <= 0;
      g4_inc_commit_seen <= 0;
      g4_sti_cyc <= 0;
      g4_inc_cyc <= 0;
      g4_sti_efl <= 0;
      g4_inc_efl <= 0;
      exc_vec_seen <= 0;
      exc_err_seen <= 0;
      exc_has_err_seen <= 0;
      exc_saved_eip_seen <= 0;
      neg_win_active <= 0;
      neg_win_started <= 0;
      neg_win_done <= 0;
      neg_win_end_cyc <= 0;
      neg_start_cyc <= 0;
      neg_shadow_high_cycles <= 0;
      neg_shadow_rises <= 0;
      neg_ack_start <= 0;
      neg_ack_end <= 0;
      ack8_g4_inc <= 0;
      ack8_g4_post <= 0;
      ack8_g3_next_inc <= 0;
      ack9_g4_inc <= 0;
      ack9_g3_next_inc <= 0;
      ack9_g3_post <= 0;
      prev_shadow_dbg <= 0;
      prev_commit_if <= 0;
      last_sti_eip_q <= 0;
      last_commit_eip_q <= 0;
      ack_q <= 0;
      pit_out_q <= 0;
      hist_wr <= 0;
      hist_total <= 0;
      for (j = 1; j <= 16; j = j + 1) begin
        ack_cyc[j] <= 0; ack_vec[j] <= 0; ack_cpl[j] <= 0; ack_efl[j] <= 0;
        ack_pc[j] <= 0; ack_picint[j] <= 0; ack_pitout[j] <= 0;
        ack_tr_at[j] <= 0; ack_user_tr_window[j] <= 0;
        ack_pending_if0_cycles[j] <= 0; ack_first_pending_delta[j] <= 0;
        cpl3_entry_cyc[j] <= 0;
      end
      for (j = 0; j < 256; j = j + 1) begin
        pit_rise_cyc[j] <= 0; pit_rise_tr[j] <= 0; pit_rise_pc[j] <= 0;
      end
      for (j = 0; j <= 15; j = j + 1) begin
        watch_cnt[j] <= 0; watch_efl[j] <= 0; watch_first_cyc[j] <= 0; watch_cpl[j] <= 0;
      end
      for (j = 0; j < 16; j = j + 1) begin
        hist_eip[j] <= 0; hist_efl[j] <= 0; hist_insn[j] <= 0; hist_cpl[j] <= 0; hist_cyc[j] <= 0;
      end
    end else begin
      cyc <= cyc + 1;

      // ---- trace and exception monitors ----
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        if (exc_count == 0) begin
          exc_vec_seen <= {24'd0, exc_trace.vector};
          exc_err_seen <= exc_trace.error_code;
          exc_has_err_seen <= exc_trace.has_error;
          exc_saved_eip_seen <= exc_trace.saved_eip;
        end
        $display("CPU_EXC_TRACE @%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x",
                 cyc, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip);
      end
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        hist_eip[hist_wr] <= trace.eip;
        hist_efl[hist_wr] <= trace.eflags;
        hist_insn[hist_wr] <= trace.instr[7:0];
        hist_cpl[hist_wr] <= dut.u_core.cpl_q;
        hist_cyc[hist_wr] <= cyc;
        hist_wr <= (hist_wr == 15) ? 0 : hist_wr + 1;
        hist_total <= hist_total + 1;
        if (trace.instr[7:0] == 8'hF4) begin
          hlt_commits <= hlt_commits + 1;
          if (ram_dword(V_COMPLETE) != 32'd1) hlt_before_complete <= hlt_before_complete + 1;
          $display("TRACE_HLT @%0d eip=0x%08x efl=0x%08x cpl=%0d complete=%0d",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, ram_dword(V_COMPLETE));
        end
        if (trace.instr[7:0] == 8'hFB) begin
          if (dut.u_core.cpl_q == 2'd3) ring3_sti_commits <= ring3_sti_commits + 1;
          else ring0_sti_commits <= ring0_sti_commits + 1;
          $display("TRACE_STI @%0d eip=0x%08x efl_after=0x%08x cpl=%0d shadow_q_before=%b prev_commit_if=%0d",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, dut.u_core.shadow_q, prev_commit_if);
          last_sti_eip_q <= trace.eip;
          if (trace.eip == SYM_G3_STI_IF1) begin
            g3_sti_seen <= g3_sti_seen + 1;
            g3_sti_prev_if <= prev_commit_if;
            g3_sti_if1_cyc <= cyc;
            $display("G3_STI_IF1_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d prev_commit_if=%0d shadow_q_before=%b",
                     cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, prev_commit_if, dut.u_core.shadow_q);
          end
        end
        if (trace.eip == SYM_G3_OPEN_IF) begin
          g3_open_seen <= g3_open_seen + 1;
          g3_open_cyc <= cyc;
          g3_open_efl <= trace.eflags;
          $display("G3_OPEN_IF_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q);
        end
        if (trace.eip == SYM_G3_MOVAX) begin
          $display("G3_MOVAX_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d shadow_q_before=%b",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, dut.u_core.shadow_q);
        end
        if (trace.eip == SYM_G3_MOVSS) begin
          g3_movss_seen <= g3_movss_seen + 1;
          g3_movss_cyc <= cyc;
          g3_movss_efl <= trace.eflags;
          $display("G3_MOVSS_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d insn=0x%02x",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, trace.instr[7:0]);
        end
        if (trace.eip == SYM_G4_AFTER_SS) begin
          g4_sti_seen <= g4_sti_seen + 1;
          g4_sti_cyc <= cyc;
          g4_sti_efl <= trace.eflags;
          $display("G4_STI_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d shadow_q_before=%b prev_commit_if=%0d",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, dut.u_core.shadow_q, prev_commit_if);
        end
        if (trace.eip == SYM_G4_NEXT) begin
          g4_inc_commit_seen <= g4_inc_commit_seen + 1;
          g4_inc_cyc <= cyc;
          g4_inc_efl <= trace.eflags;
          $display("G4_INC_COMMIT @%0d eip=0x%08x efl_after=0x%08x cpl=%0d shadow_q_before=%b",
                   cyc, trace.eip, trace.eflags, dut.u_core.cpl_q, dut.u_core.shadow_q);
        end
        prev_commit_if <= trace.eflags[9];
        last_commit_eip_q <= trace.eip;
        if (dut.u_core.cpl_q == 2'd3) begin
          user_tr_count <= user_tr_count + 1;
          user_tr_since_ack <= user_tr_since_ack + 1;
          if (trace.eflags[9]) user_if1_tr <= user_if1_tr + 1;
          else ring3_if0_commits <= ring3_if0_commits + 1;
        end
        wi = watch_index(trace.eip);
        if (wi >= 0) begin
          watch_cnt[wi] <= watch_cnt[wi] + 1;
          if (watch_cnt[wi] == 0) begin
            watch_efl[wi] <= trace.eflags;
            watch_first_cyc[wi] <= cyc;
            watch_cpl[wi] <= dut.u_core.cpl_q;
          end
          $display("WATCH_COMMIT @%0d idx=%0d name=%s eip=0x%08x efl=0x%08x cpl=%0d insn=0x%02x",
                   cyc, wi, watch_name(wi), trace.eip, trace.eflags, dut.u_core.cpl_q, trace.instr[7:0]);
        end
      end

      // ---- read-only internal shadow_q probe (corroboration only) ----
      if (dut.u_core.shadow_q && !prev_shadow_dbg) begin
        shadow_rise_count <= shadow_rise_count + 1;
        $display("SHADOW_RISE @%0d after_sti_eip=0x%08x pc=0x%08x efl=0x%08x cpl=%0d prev_commit_if=%0d",
                 cyc, last_sti_eip_q, dut.u_core.pc_q, dut.u_core.eflags_q,
                 dut.u_core.cpl_q, prev_commit_if);
        // Only the window after that STI commits and before delivery #9 is
        // relevant; later unrelated traps/returns may legitimately arm again.
        if ((last_sti_eip_q == SYM_G3_STI_IF1) && (g3_sti_seen == 1) && (ack_total == 8))
          g3_shadow_rises <= g3_shadow_rises + 1;
        if (last_commit_eip_q == SYM_G3_MOVSS) g3_movss_shadow_seen <= g3_movss_shadow_seen + 1;
      end
      if (dut.u_core.shadow_q && (last_commit_eip_q == SYM_G3_MOVSS))
        g3_movss_shadow_cycles <= g3_movss_shadow_cycles + 1;
      prev_shadow_dbg <= dut.u_core.shadow_q;

      // ---- privilege negative-control window (read-only observation) ----
      // From the first cycle the core is in CPL3 until the handler's IRETD
      // delivers the first committed instruction at user_start. During this
      // window shadow_q must never be high and no PIC ACK may occur.
      if (!neg_win_started && dut.u_core.cpl_q == 2'd3) begin
        neg_win_started <= 1;
        neg_win_active <= 1;
        neg_start_cyc <= cyc;
        neg_ack_start <= ack_total;
        $display("NEG_WIN_START @%0d cpl=%0d pc=0x%08x efl=0x%08x ack_total=%0d",
                 cyc, dut.u_core.cpl_q, dut.u_core.pc_q, dut.u_core.eflags_q, ack_total);
      end
      if (neg_win_active) begin
        if (dut.u_core.shadow_q) neg_shadow_high_cycles <= neg_shadow_high_cycles + 1;
        if (dut.u_core.shadow_q && !prev_shadow_dbg) begin
          neg_shadow_rises <= neg_shadow_rises + 1;
          $display("NEG_WIN_BAD_SHADOW @%0d pc=0x%08x efl=0x%08x cpl=%0d",
                   cyc, dut.u_core.pc_q, dut.u_core.eflags_q, dut.u_core.cpl_q);
        end
        if (trace.valid && trace.eip == SYM_USER_START) begin
          neg_win_active <= 0;
          neg_win_done <= 1;
          neg_win_end_cyc <= cyc;
          neg_ack_end <= ack_total;
          $display("NEG_WIN_END @%0d start=%0d ack_start=%0d ack_end=%0d shadow_high_cycles=%0d shadow_rises=%0d",
                   cyc, neg_start_cyc, neg_ack_start, ack_total,
                   neg_shadow_high_cycles, neg_shadow_rises);
        end
      end

      // ---- power/state invariants ----
      if (sleeping) sleep_cycles <= sleep_cycles + 1;
      if (dut.u_core.state_q == ST_HALT) begin
        halt_cycles <= halt_cycles + 1;
        if (ram_dword(V_COMPLETE) != 32'd1)
          halt_before_complete_cycles <= halt_before_complete_cycles + 1;
      end
      if (dut.u_core.state_q == ST_EXC) exc_state_cycles <= exc_state_cycles + 1;
      if (dut.u_core.state_q == ST_INTR) intr_state_cycles <= intr_state_cycles + 1;
      if (wakeable_hlt !== 1'b1) wakeable_bad <= wakeable_bad + 1;

      // ---- state transitions ----
      if (dut.u_core.state_q != prev_state_dbg[3:0]) begin
        if ((dut.u_core.state_q == ST_INTR) || (dut.u_core.state_q == ST_IRET) ||
            (dut.u_core.state_q == ST_HALT) || (dut.u_core.state_q == ST_SLEEP) ||
            (dut.u_core.state_q == ST_EXC) || (dut.u_core.state_q == ST_EXC_HALT) ||
            (prev_state_dbg[3:0] == ST_INTR) || (prev_state_dbg[3:0] == ST_IRET)) begin
          $display("STATE @%0d %0d->%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b irq=%b vec=0x%02x",
                   cyc, prev_state_dbg[3:0], dut.u_core.state_q, dut.u_core.pc_q,
                   dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q,
                   dut.u_core.irq_i, dut.u_core.int_vec_i);
        end
      end
      prev_state_dbg <= {28'd0, dut.u_core.state_q};

      // ---- CPL transitions ----
      if (dut.u_core.cpl_q != prev_cpl_dbg[1:0]) begin
        if (dut.u_core.cpl_q == 2'd3) begin
          cpl3_entries <= cpl3_entries + 1;
          if (cpl3_entries < 16) cpl3_entry_cyc[cpl3_entries + 1] <= cyc;
          $display("CPL3_ENTER #%0d @%0d state=%0d pc=0x%08x efl=0x%08x",
                   cpl3_entries + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q, dut.u_core.eflags_q);
        end else if (prev_cpl_dbg[1:0] == 2'd3) begin
          cpl3_leave_count <= cpl3_leave_count + 1;
          $display("CPL3_LEAVE #%0d @%0d to_cpl=%0d state=%0d pc=0x%08x efl=0x%08x",
                   cpl3_leave_count + 1, cyc, dut.u_core.cpl_q, dut.u_core.state_q,
                   dut.u_core.pc_q, dut.u_core.eflags_q);
        end
      end
      prev_cpl_dbg <= {30'd0, dut.u_core.cpl_q};

      // ---- PIT channel 0 OUT rising edges ----
      pit_out_q <= dut.u_pit.out_o[0];
      if (dut.u_pit.out_o[0] && !pit_out_q) begin
        if (pit_rise_count < 256) begin
          pit_rise_cyc[pit_rise_count] <= cyc;
          pit_rise_tr[pit_rise_count] <= tr_count;
          pit_rise_pc[pit_rise_count] <= dut.u_core.pc_q;
        end
        $display("PIT_RISE #%0d @%0d cpl=%0d efl=0x%08x pc=0x%08x tr=%0d irr0_before=%b tr_pending_if0=%0d",
                 pit_rise_count + 1, cyc, dut.u_core.cpl_q, dut.u_core.eflags_q,
                 dut.u_core.pc_q, tr_count, dut.u_pic.m_irr_q[0], first_pending_tr);
        if (!dut.u_core.eflags_q[9] && dut.u_pic.m_irr_q[0])
          pit_rise_if0_pending <= pit_rise_if0_pending + 1;
        if (dut.u_core.eflags_q[9]) pit_rise_if1 <= pit_rise_if1 + 1;
        if ((dut.u_core.cpl_q == 2'd3) && !dut.u_core.eflags_q[9])
          pit_rise_during_cpl3_if0 <= pit_rise_during_cpl3_if0 + 1;
        pit_rise_count <= pit_rise_count + 1;
      end

      // ---- PIC IRR0 pending observation ----
      prev_irr0 <= {31'd0, dut.u_pic.m_irr_q[0]};
      if (dut.u_pic.m_irr_q[0] && !prev_irr0[0]) begin
        pic_irr0_rise_count <= pic_irr0_rise_count + 1;
        pic_irr0_last_rise_cyc <= cyc;
        $display("PIC_IRR0_RISE #%0d @%0d cpl=%0d efl=0x%08x pc=0x%08x tr=%0d",
                 pic_irr0_rise_count + 1, cyc, dut.u_core.cpl_q, dut.u_core.eflags_q,
                 dut.u_core.pc_q, tr_count);
        if (first_pending_seen == 0) begin
          first_pending_seen <= 1;
          first_pending_cyc <= cyc;
          first_pending_tr <= tr_count;
          $display("FIRST_PENDING @%0d tr=%0d cpl=%0d efl=0x%08x pc=0x%08x isr=0x%02x irr=0x%02x",
                   cyc, tr_count, dut.u_core.cpl_q, dut.u_core.eflags_q,
                   dut.u_core.pc_q, dut.u_pic.m_isr_q, dut.u_pic.m_irr_q);
        end
      end
      if (dut.u_pic.m_irr_q[0] && !dut.u_core.eflags_q[9])
        pending_if0_cycles <= pending_if0_cycles + 1;

      // ---- PIC acknowledge monitor ----
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack) ack_high_run <= ack_high_run + 1;
      else                 ack_high_run <= 0;
      if (dut.cpu_int_ack && (ack_high_run >= ack_max_run))
        ack_max_run <= ack_high_run + 1;
      if (dut.cpu_int_ack && ack_q) ack_bad_pulse <= ack_bad_pulse + 1;
      if (dut.cpu_int_ack && !ack_q) begin
        ack_total <= ack_total + 1;
        if (ack_total == 7) begin
          ack8_g4_inc <= ram_dword(V_G4_INC);
          ack8_g4_post <= ram_dword(V_G4_POST);
          ack8_g3_next_inc <= ram_dword(V_G3_NEXT_INC);
        end
        if (ack_total == 8) begin
          ack9_g4_inc <= ram_dword(V_G4_INC);
          ack9_g3_next_inc <= ram_dword(V_G3_NEXT_INC);
          ack9_g3_post <= ram_dword(V_G3_POST);
        end
        if (ack_total < 16) begin
          ack_cyc[ack_total + 1] <= cyc;
          ack_vec[ack_total + 1] <= dut.pic_int_vec;
          ack_cpl[ack_total + 1] <= dut.u_core.cpl_q;
          ack_efl[ack_total + 1] <= dut.u_core.eflags_q;
          ack_pc[ack_total + 1] <= dut.u_core.pc_q;
          ack_picint[ack_total + 1] <= dut.pic_int;
          ack_pitout[ack_total + 1] <= dut.u_pit.out_o[0];
          ack_tr_at[ack_total + 1] <= tr_count;
          ack_user_tr_window[ack_total + 1] <= user_tr_since_ack;
          ack_pending_if0_cycles[ack_total + 1] <= pending_if0_cycles;
          ack_first_pending_delta[ack_total + 1] <= tr_count - first_pending_tr;
        end
        if (!dut.pic_int) ack_no_int <= ack_no_int + 1;
        if (dut.pic_int && (dut.pic_int_vec == 8'h20)) ack_vec20 <= ack_vec20 + 1;
        else if (dut.pic_int) ack_other <= ack_other + 1;
        if (!dut.u_core.eflags_q[9]) ack_while_if0 <= ack_while_if0 + 1;
        if (dut.u_core.cpl_q == 2'd3) ack_cpl3 <= ack_cpl3 + 1;
        $display("PIC_ACK #%0d @%0d vec=0x%02x pic_int=%b isr=0x%02x irr=0x%02x cpl=%0d efl=0x%08x pc=0x%08x pit_out=%b tr=%0d tr_since_ack=%0d user_tr_since_ack=%0d delta_from_first_pending=%0d pending_if0_cycles=%0d shadow=%b irq=%b",
                 ack_total + 1, cyc, dut.pic_int_vec, dut.pic_int,
                 dut.u_pic.m_isr_q, dut.u_pic.m_irr_q, dut.u_core.cpl_q,
                 dut.u_core.eflags_q, dut.u_core.pc_q, dut.u_pit.out_o[0],
                 tr_count, tr_count - ((ack_total > 0) ? ack_tr_at[ack_total] : 0),
                 user_tr_since_ack, tr_count - first_pending_tr, pending_if0_cycles,
                 dut.u_core.shadow_q, dut.u_core.irq_i);
        $display("TRACE_HIST_BEGIN ack=%0d", ack_total + 1);
        for (h = 11; h >= 0; h = h - 1) begin
          if (hist_total > h) begin
            hidx = (hist_wr - 1 - h + 32) % 16;
            $display("TRACE_HIST ack=%0d age=%0d @%0d eip=0x%08x efl=0x%08x cpl=%0d insn=0x%02x",
                     ack_total + 1, h, hist_cyc[hidx], hist_eip[hidx], hist_efl[hidx],
                     hist_cpl[hidx], hist_insn[hidx]);
          end
        end
        $display("TRACE_HIST_END ack=%0d", ack_total + 1);
        user_tr_since_ack <= 0;
      end
    end
  end

  // ---------------------------------------------------------------------
  // Independent 8N1 decoder sampling only the top-level uart_txd_o pin.
  // ---------------------------------------------------------------------
  typedef enum logic [1:0] { RX_IDLE = 2'd0, RX_START = 2'd1, RX_DATA = 2'd2, RX_STOP = 2'd3 } rx_state_t;
  rx_state_t  rx_state;
  logic       txd_prev;
  integer     rx_cnt;
  integer     rx_bit_idx;
  logic [7:0] rx_shift;
  logic [7:0] rx_buf [0:RX_BUF_SIZE-1];
  integer     rx_count;
  integer     frame_err;
  integer     rx_overrun;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state <= RX_IDLE;
      txd_prev <= 1'b1;
      rx_cnt <= 0;
      rx_bit_idx <= 0;
      rx_shift <= 0;
      rx_count <= 0;
      frame_err <= 0;
      rx_overrun <= 0;
    end else begin
      txd_prev <= uart_txd;
      case (rx_state)
        RX_IDLE: begin
          if (txd_prev === 1'b1 && uart_txd === 1'b0) begin
            rx_state <= RX_START;
            rx_cnt <= HALF_CLKS - 1;
          end
        end
        RX_START: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b0) begin
              rx_state <= RX_DATA;
              rx_bit_idx <= 0;
              rx_cnt <= BIT_CLKS - 1;
            end else rx_state <= RX_IDLE;
          end else rx_cnt <= rx_cnt - 1;
        end
        RX_DATA: begin
          if (rx_cnt == 0) begin
            rx_shift[rx_bit_idx] <= uart_txd;
            rx_cnt <= BIT_CLKS - 1;
            if (rx_bit_idx == 7) rx_state <= RX_STOP;
            else rx_bit_idx <= rx_bit_idx + 1;
          end else rx_cnt <= rx_cnt - 1;
        end
        RX_STOP: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b1) begin
              if (rx_count < RX_BUF_SIZE) rx_buf[rx_count] <= rx_shift;
              else rx_overrun <= rx_overrun + 1;
              rx_count <= rx_count + 1;
            end else begin
              frame_err <= frame_err + 1;
              $display("UART_RX_FRAME_ERROR byte=0x%02x stop=%b", rx_shift, uart_txd);
            end
            rx_state <= RX_IDLE;
            rx_cnt <= 0;
          end else rx_cnt <= rx_cnt - 1;
        end
        default: rx_state <= RX_IDLE;
      endcase
    end
  end

  // ---------------------------------------------------------------------
  // Preload helpers and independent checks.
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
        $display("RESULT FAIL: s4a4 IF0/IF-enable check failed: %s", name);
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
        $display("RESULT FAIL: s4a4 IF0/IF-enable check failed: %s got=0x%08x exp=0x%08x",
                 name, got, exp);
        $fatal(1);
      end
    end
  endtask

  task automatic expect_bits(input logic [31:0] got, input logic [31:0] mask,
                             input logic [31:0] exp, input string name);
    begin
      if ((got & mask) === exp) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s got=0x%08x mask=0x%08x exp=0x%08x", pass_count, name, got, mask, exp);
      end else begin
        fail_count = fail_count + 1;
        $display("CHECK FAIL [%0d] %s got=0x%08x mask=0x%08x exp=0x%08x", fail_count, name, got, mask, exp);
        $display("RESULT FAIL: s4a4 IF0/IF-enable check failed: %s got=0x%08x mask=0x%08x exp=0x%08x",
                 name, got, mask, exp);
        $fatal(1);
      end
    end
  endtask

  task automatic dump_state(input string why);
    begin
      $display("S4A4_DIAG (%s) cyc=%0d halted=%b sleeping=%b state=%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b irq=%b",
               why, cyc, halted, sleeping, dut.u_core.state_q, dut.u_core.pc_q,
               dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q, dut.u_core.irq_i);
      $display("S4A4_DIAG ram irq=%0d eoi=%0d fail=0x%08x phase=%0d complete=%0d sig=0x%08x wait=%0d spin=%0d epoll=%0d",
               ram_dword(V_IRQ_COUNT), ram_dword(V_EOI_COUNT), ram_dword(V_FAIL_CODE),
               ram_dword(V_PHASE), ram_dword(V_COMPLETE), ram_dword(V_FINAL_SIG),
               ram_dword(V_WAIT_ITERS), ram_dword(V_SPIN_ITERS), ram_dword(V_E_POLL_ITERS));
      $display("S4A4_DIAG ack=%0d rx=%0d frame_err=%0d traces=%0d user_tr=%0d exc=%0d pit_rise=%0d",
               ack_total, rx_count, frame_err, tr_count, user_tr_count, exc_count, pit_rise_count);
    end
  endtask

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
  integer eidx;
  integer rx_pos;
  integer timeout_cycles;
  integer matched_edge;
  integer prev_edge;
  integer interval;
  logic [31:0] rx_parse;
  logic [31:0] live_efl;
  string lstr;
  string cname;
  logic ok;
  logic [31:0] e;
  integer n;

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
    $readmemh("build/s4a4_if0_enable.hex", image);

    // Reset stub at FFFFFFF0 (same four words as accepted S4a2/S4a3):
    // cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax; jmp far 0000:0000.
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);

    // Preload the assembled test image through the top-level boot port only.
    for (i = 0; i < PROG_WORDS; i = i + 1) boot_word(i * 4, image[i]);

    @(negedge clk);
    rst_n = 1'b1;

    timeout_cycles = 0;
    // halted_o is also high while a fault is being delivered (S_EXC); keep
    // clocking so a delivered #GP can reach its handler and iretd.
    while (((halted !== 1'b1) || (dut.u_core.state_q == ST_EXC) ||
            (dut.u_core.state_q == ST_INTR)) && (timeout_cycles < MAX_CYCLES)) begin
      @(posedge clk);
      #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (halted !== 1'b1) begin
      dump_state("TIMEOUT");
      $display("RESULT FAIL: s4a4 timed out after %0d cycles", timeout_cycles);
      $fatal(1);
    end
    repeat (40) @(posedge clk);
    #1;

    dbg_reg = DBG_EAX;
    #1;

    // ================= program completion / no-fault invariants =================
    $display("S4A4_STATE cycles=%0d traces=%0d user_traces=%0d user_if1_traces=%0d ring3_if0_commits=%0d ring0_sti=%0d ring3_sti=%0d hlt_commits=%0d hlt_before_complete=%0d exc=%0d EAX=0x%08x",
             timeout_cycles, tr_count, user_tr_count, user_if1_tr, ring3_if0_commits,
             ring0_sti_commits, ring3_sti_commits, hlt_commits, hlt_before_complete,
             exc_count, dbg_data);
    $display("S4A4_POWER sleep_cycles=%0d halt_cycles=%0d halt_before_complete_cycles=%0d exc_state_cycles=%0d intr_state_cycles=%0d wakeable_bad=%0d pending_if0_cycles=%0d pit_rise_if0_pending=%0d pit_rise_if1=%0d pit_rise_cpl3_if0=%0d",
             sleep_cycles, halt_cycles, halt_before_complete_cycles, exc_state_cycles,
             intr_state_cycles, wakeable_bad, pending_if0_cycles, pit_rise_if0_pending,
             pit_rise_if1, pit_rise_during_cpl3_if0);
    $display("S4A4_RAM irq_count=%0d eoi_count=%0d fail=0x%08x phase=%0d complete=%0d final_sig=0x%08x wait_iters=%0d spin_iters=%0d e_poll_iters=%0d final_irq_mask=0x%02x int80=%0d uart_done=%0d live_efl=0x%08x",
             ram_dword(V_IRQ_COUNT), ram_dword(V_EOI_COUNT), ram_dword(V_FAIL_CODE),
             ram_dword(V_PHASE), ram_dword(V_COMPLETE), ram_dword(V_FINAL_SIG),
             ram_dword(V_WAIT_ITERS), ram_dword(V_SPIN_ITERS), ram_dword(V_E_POLL_ITERS),
             ram_dword(V_FINAL_IRQ_MASK) & 32'hFF, ram_dword(V_INT80_HIT),
             ram_dword(V_UART_DONE), ram_dword(V_LIVE_EFL));
    $display("S4A4_MARKERS E_POST=%0d B1=%0d POST_B1=0x%08x M1=%0d M1_POST=%0d M2=0x%08x MOVSS_DONE=0x%08x C1=0x%08x POPSS_DONE=0x%08x C2=0x%08x M4=%0d D1=0x%08x",
             ram_dword(V_E_POST), ram_dword(V_B1), ram_dword(V_POST_B1), ram_dword(V_M1),
             ram_dword(V_M1_POST), ram_dword(V_M2), ram_dword(V_MOVSS_DONE), ram_dword(V_C1),
             ram_dword(V_POPSS_DONE), ram_dword(V_C2), ram_dword(V_M4), ram_dword(V_D1));

    check(halted === 1'b1, "top-level halted_o asserted at end");
    expect_eq(dbg_data, SIG_OK, "top-level dbg EAX final signature S4A4");
    expect_eq(ram_dword(V_COMPLETE), 32'd1, "V_COMPLETE=1");
    expect_eq(ram_dword(V_FINAL_SIG), SIG_OK, "V_FINAL_SIG=SIG_OK");
    expect_eq(ram_dword(V_INT80_HIT), 32'd1, "exactly one INT 0x80");
    expect_eq(ram_dword(V_FAIL_CODE), 32'd0, "V_FAIL_CODE=0");
    expect_eq(ram_dword(V_FINAL_IRQ_MASK), 32'hFF, "final PIC mask=0xFF");
    expect_eq(ram_dword(V_UART_DONE), 32'd1, "V_UART_DONE=1");
    expect_eq(ram_dword(V_PHASE), 32'd11, "final V_PHASE=11 (completed ring3 G4 and G3 golden)");
    expect_eq(exc_count, 1, "exactly one CPU exception trace (intentional CPL3/IOPL0 STI #GP)");
    expect_eq(exc_vec_seen, 32'h0000_000D, "#GP vector 0x0D");
    expect_eq(exc_err_seen, 32'h0000_0000, "#GP error code 0");
    expect_eq(exc_has_err_seen, 1'b1, "#GP trace has_error=1");
    expect_eq(exc_saved_eip_seen, SYM_USER_PRIV_NEG_STI, "#GP saved EIP=faulting STI");
    check(exc_state_cycles > 0, $sformatf("ST_EXC entered for intentional #GP (%0d cycles)", exc_state_cycles));
    check(sleep_cycles == 0, "sleeping_o never asserted (no ST_SLEEP cycles)");
    expect_eq(wakeable_bad, 0, "wakeable_hlt_o stayed high");
    expect_eq(halt_before_complete_cycles, 0, "halted_o never asserted before V_COMPLETE");
    check(hlt_before_complete == 0, "no HLT commit before completion (all wait loops non-HLT)");
    expect_eq(hlt_commits, 1, "exactly one HLT commit, the intentional final park");

    // Non-HLT progress evidence.
    check(pending_if0_cycles > TIMER_PERIOD, $sformatf("IRR0 pending while IF=0 for %0d cycles (> one PIT period %0d)", pending_if0_cycles, TIMER_PERIOD));
    check(pit_rise_if0_pending >= 1, $sformatf("at least one PIT rising edge arrived while IRQ0 was already pending and IF=0 (count=%0d)", pit_rise_if0_pending));
    expect_eq(pit_rise_count, 14, "real PIT produced 13 periodic rising edges plus one G3 mode-4 one-shot edge");
    check(tr_count > 7000, $sformatf("large non-HLT instruction trace total (%0d commits)", tr_count));
    check(ring3_if0_commits > 2500, $sformatf("ring3 executed many committed instructions with IF=0 (%0d)", ring3_if0_commits));
    expect_eq(ring3_sti_commits, 5, "exactly five architectural STI commits in ring3 (G1, G2, G4, G3 open IF0->1, G3 IF-already-1); faulting STI not committed");
    check(ring0_sti_commits >= 5, $sformatf("ring0 STI commits present (%0d)", ring0_sti_commits));
    check(user_if1_tr > 0, $sformatf("ring3 committed instructions with IF=1 after returns (%0d)", user_if1_tr));
    expect_eq(ram_dword(V_SPIN_ITERS), 32'd1200, "E-phase IF=0 spin loop completed all 1200 iterations");
    check(ram_dword(V_WAIT_ITERS) > 0, "IRR poll helper iterations recorded");
    check(ram_dword(V_E_POLL_ITERS) > 0, "E-phase poll iterations recorded");
    expect_eq(ram_dword(V_E_POST), 32'd1, "E resume marker executed exactly once after return");
    check(ram_dword(V_B1) == 1, "B1 INC executed exactly once");
    expect_eq(ram_dword(V_POST_B1), 32'h1111_1111, "B POPFD resume executed after return");
    check(ram_dword(V_M1) == 1, "G1 INC executed exactly once");
    check(ram_dword(V_M1_POST) == 1, "G1 resume executed exactly once after return");
    expect_eq(ram_dword(V_M2), 32'h1234_ABCD, "G2 resume MOV executed after return");
    expect_eq(ram_dword(V_MOVSS_DONE), 32'hC0DE_0003, "MOV SS phase marker persisted");
    expect_eq(ram_dword(V_C1), 32'h2222_2222, "C1 resume executed after return");
    expect_eq(ram_dword(V_POPSS_DONE), 32'hC0DE_0004, "POP SS phase marker persisted");
    expect_eq(ram_dword(V_C2), 32'h3333_3333, "C2 resume executed after return");
    check(ram_dword(V_M4) == 1, "D1 resume INC executed exactly once");
    expect_eq(ram_dword(V_D1), 32'h4444_4444, "D1 next executed after return");

    // ---- privilege negative control and new composition/golden markers ----
    $display("S4A4_NEG err=0x%08x frame_eip=0x%08x frame_cs=0x%04x frame_efl=0x%08x entry_esp=0x%08x after_efl=0x%08x done=0x%08x gp_hit=%0d irq_pre=%0d",
             ram_dword(V_NEG_ERR), ram_dword(V_NEG_FRAME_EIP), ram_dword(V_NEG_FRAME_CS) & 32'hFFFF,
             ram_dword(V_NEG_FRAME_EFL), ram_dword(V_NEG_ENTRY_ESP), ram_dword(V_NEG_AFTER_EFL),
             ram_dword(V_NEG_DONE), ram_dword(V_GP_HIT), ram_dword(V_NEG_IRQ_PRE));
    $display("S4A4_NEG_SHADOW start=%0d end=%0d ack_start=%0d ack_end=%0d shadow_high_cycles=%0d shadow_rises=%0d done=%0d",
             neg_start_cyc, neg_win_end_cyc, neg_ack_start, neg_ack_end,
             neg_shadow_high_cycles, neg_shadow_rises, neg_win_done);
    $display("S4A4_G4_MARKERS inc=%0d post=0x%08x sti_commit_cyc=%0d inc_commit_cyc=%0d",
             ram_dword(V_G4_INC), ram_dword(V_G4_POST), g4_sti_cyc, g4_inc_cyc);
    $display("S4A4_G3_MARKERS next_inc=%0d post=0x%08x", ram_dword(V_G3_NEXT_INC), ram_dword(V_G3_POST));
    check(neg_win_done == 1, "privilege negative window completed (first user_start retirement seen)");
    expect_eq(ram_dword(V_GP_HIT), 32'd1, "#GP handler entered exactly once");
    expect_eq(ram_dword(V_NEG_ERR), 32'd0, "negative control: #GP error code 0 (STI IOPL privilege)");
    expect_eq(ram_dword(V_NEG_FRAME_EIP), SYM_USER_PRIV_NEG_STI, "negative control: saved EIP is the faulting STI");
    expect_eq(ram_dword(V_NEG_FRAME_CS) & 32'hFFFF, 32'h001B, "negative control: saved CS=0x1B (CPL3)");
    // This core clears IOPL on an outer IRETD back to CPL3; the CPL3 STI
    // therefore faults with live IOPL=0 (IOPL0), IF=0, and the frame shows 0x0002.
    expect_eq(ram_dword(V_NEG_FRAME_EFL), 32'h0000_0002, "negative control: #GP frame EFLAGS=0x0002 (live IOPL0, IF=0)");
    expect_eq(ram_dword(V_NEG_ENTRY_ESP), KERNEL_ENTRY_GP, "negative control: #GP entry ESP=0x3EFE8 with error frame");
    expect_eq(ram_dword(V_NEG_IRQ_PRE), 32'd5, "negative control: five prior timer completions, none during fault");
    expect_eq(ram_dword(V_NEG_AFTER_EFL), 32'h0000_3002, "negative control: handler resumes CPL3 with IOPL3, IF still 0");
    expect_eq(ram_dword(V_NEG_DONE), 32'h1357_2468, "negative control: resumed user_start ran its live-EFLAGS probe");
    expect_eq(neg_ack_start, 5, "negative control: ACK total entering CPL3 was 5");
    expect_eq(neg_ack_end, 5, "negative control: zero ACK during fault/return-to-user window");
    expect_eq(neg_shadow_high_cycles, 0, "negative control: shadow_q never high during fault window");
    expect_eq(neg_shadow_rises, 0, "negative control: no shadow_q rising edge during fault window");
    expect_eq(ram_dword(V_G4_INC), 32'd1, "G4 composition: INC executed exactly once in total");
    expect_eq(ram_dword(V_G4_POST), 32'h5555_5555, "G4 resume marker executed after return");
    expect_eq(ram_dword(V_G3_NEXT_INC), 32'd1, "G3 golden: g3_next INC executed exactly once in total (after return)");
    expect_eq(ram_dword(V_G3_POST), 32'h6666_6666, "G3 resume marker executed after return");

    // ================= top-level PIC ack / EOI / records =================
    expect_eq(ack_total, NEVT, "top-level cpu_int_ack pulse count");
    expect_eq(ack_vec20, NEVT, "all acknowledged vectors 0x20");
    expect_eq(ack_other, 0, "no unexpected PIC vector acknowledged");
    expect_eq(ack_no_int, 0, "every ack had pic_int asserted");
    expect_eq(ack_bad_pulse, 0, "cpu_int_ack never high more than one cycle");
    expect_eq(ack_max_run, 1, "max cpu_int_ack high run one cycle");
    expect_eq(ack_while_if0, 0, "no ack ever accepted with EFLAGS.IF=0");
    expect_eq(ack_cpl3, 4, "four deliveries accepted from CPL3 (G1, G2, G4 composition, G3 golden)");
    expect_eq(ram_dword(V_IRQ_COUNT), NEVT, "handler IRQ count equals acks");
    expect_eq(ram_dword(V_EOI_COUNT), NEVT, "handler EOI count equals acks");
    check(ram_dword(V_HANDLER_DONE) == 1, "handler completion marker set");

    for (i = 1; i <= NEVT; i = i + 1) begin
      $display("S4A4_ACK #%0d cyc=%0d vec=0x%02x pic_int=%b cpl=%0d efl=0x%08x pc=0x%08x pit_out=%b tr=%0d user_tr_since_ack=%0d pending_if0_cycles_at_ack=%0d tr_delta_from_first_pending=%0d",
               i, ack_cyc[i], ack_vec[i], ack_picint[i], ack_cpl[i], ack_efl[i],
               ack_pc[i], ack_pitout[i], ack_tr_at[i], ack_user_tr_window[i],
               ack_pending_if0_cycles[i], ack_first_pending_delta[i]);
      expect_eq(ack_picint[i], 1'b1, $sformatf("ack #%0d pic_int high", i));
      expect_eq(ack_vec[i], 8'h20, $sformatf("ack #%0d vector 0x20", i));
      expect_bits(ack_efl[i], 32'h0000_0200, 32'h0000_0200, $sformatf("ack #%0d sampled EFLAGS IF=1", i));
    end
    // Ack timing follows real PIT rising edges and one full period apart.
    prev_edge = -1;
    for (i = 1; i <= NEVT; i = i + 1) begin
      matched_edge = -1;
      for (eidx = 0; (eidx < pit_rise_count) && (eidx < 256); eidx = eidx + 1) begin
        if (pit_rise_cyc[eidx] <= ack_cyc[i]) matched_edge = pit_rise_cyc[eidx];
      end
      $display("S4A4_TICK_TIMING #%0d ack_cyc=%0d last_pit_rise=%0d latency=%0d",
               i, ack_cyc[i], matched_edge, ack_cyc[i] - matched_edge);
      check(matched_edge >= 0, $sformatf("ack #%0d had a preceding PIT rising edge", i));
      check(matched_edge > prev_edge, $sformatf("ack #%0d maps to a distinct later PIT rising edge", i));
      prev_edge = matched_edge;
      // A delivery occurs at the IF-enable boundary, so its latency after the
      // most recent PIT edge is variable (up to one full period), but it must
      // be non-negative and shorter than a period (otherwise an edge was missed).
      check((ack_cyc[i] - matched_edge) < TIMER_PERIOD,
            $sformatf("ack #%0d latency after its PIT edge shorter than one period (got %0d)",
                      i, ack_cyc[i] - matched_edge));
    end
    // The real PIT cadence is constant: consecutive rising edges one period apart.
    prev_edge = -1;
    // Exclude the final G3 mode-4 one-shot edge from the periodic cadence loop.
    for (eidx = 0; (eidx < pit_rise_count - 1) && (eidx < 256); eidx = eidx + 1) begin
      // Ignore the start-up edge and the three edges during PIT/PIC programming
      // (before the first IRQ-pending edge); steady-state cadence starts at the
      // first edge seen while IF=0 with IRQ0 pending.
      if (pit_rise_cyc[eidx] >= first_pending_cyc - 1) begin
        if (prev_edge >= 0) begin
          interval = pit_rise_cyc[eidx] - prev_edge;
          $display("S4A4_PIT_INTERVAL #%0d->#%0d clocks=%0d period=%0d", eidx, eidx+1, interval, TIMER_PERIOD);
          check((interval >= TIMER_PERIOD - 64) && (interval <= TIMER_PERIOD + 64),
                $sformatf("steady-state PIT edge %0d->%0d interval within one period +/-64 (got %0d)",
                          eidx, eidx+1, interval));
        end
        prev_edge = pit_rise_cyc[eidx];
      end
    end
    for (eidx = 0; eidx < pit_rise_count && eidx < 256; eidx = eidx + 1) begin
      $display("S4A4_PIT_EDGE #%0d cyc=%0d tr=%0d pc=0x%08x", eidx + 1, pit_rise_cyc[eidx], pit_rise_tr[eidx], pit_rise_pc[eidx]);
    end
    $display("S4A4_PENDING first_pending_cyc=%0d first_pending_tr=%0d ack1_cyc=%0d commits_between_pending_and_ack1=%0d",
             first_pending_cyc, first_pending_tr, ack_cyc[1], ack_tr_at[1] - first_pending_tr);
    check((ack_tr_at[1] - first_pending_tr) > 3000,
          $sformatf("E negative control: >3000 instructions committed between first pending and STI delivery (got %0d)",
                    ack_tr_at[1] - first_pending_tr));
    check(ack_pending_if0_cycles[1] > TIMER_PERIOD,
          $sformatf("E negative control: IRQ0 pending with IF=0 across more than one full PIT period (%0d cycles)",
                    ack_pending_if0_cycles[1]));
    check(ack_cyc[1] > first_pending_cyc + TIMER_PERIOD,
          "E negative control: first delivery occurred a full period after pending appeared");
    check(ack_user_tr_window[6] > 1500,
          $sformatf("G1 ring3 STI: >1500 ring3 instruction commits between previous ack and this delivery (got %0d)",
                    ack_user_tr_window[6]));
    check(ack_user_tr_window[7] > 1500,
          $sformatf("G2 ring3 STI: >1500 ring3 instruction commits between previous ack and this delivery (got %0d)",
                    ack_user_tr_window[7]));

    // Per-delivery dump.
    for (i = 0; i < NEVT; i = i + 1) begin
      $display("S4A4_REC #%0d eip=0x%08x cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x eax=0x%08x ecx=0x%08x edx=0x%08x ebx=0x%08x ebp=0x%08x esi=0x%08x edi=0x%08x",
               i + 1, rec(i, F_EIP), rec(i, F_CS) & 32'hFFFF, rec(i, F_EFL), rec(i, F_UESP),
               rec(i, F_USS) & 32'hFFFF, rec(i, F_EAX), rec(i, F_ECX), rec(i, F_EDX),
               rec(i, F_EBX), rec(i, F_EBP), rec(i, F_ESI), rec(i, F_EDI));
      $display("S4A4_REC_CTX #%0d hcs=0x%04x hss=0x%04x live_efl=0x%08x entry_esp=0x%08x isr_pre=0x%02x irr_pre=0x%02x isr_post=0x%02x irr_post=0x%02x",
               i + 1, rec(i, F_HCS) & 32'hFFFF, rec(i, F_HSS) & 32'hFFFF, rec(i, F_LIVE_EFL),
               rec(i, F_ENTRY_ESP), rec(i, F_ISR_PRE) & 32'hFF, rec(i, F_IRR_PRE) & 32'hFF,
               rec(i, F_ISR_POST) & 32'hFF, rec(i, F_IRR_POST) & 32'hFF);
      $display("S4A4_REC_SNAP #%0d E_POST=%0d B1=%0d POST_B1=0x%08x M1=%0d M1_POST=%0d M2=0x%08x MOVSS_DONE=0x%08x C1=0x%08x POPSS_DONE=0x%08x C2=0x%08x M4=%0d D1=0x%08x",
               i + 1, snap(i, 0), snap(i, 1), snap(i, 2), snap(i, 3), snap(i, 4), snap(i, 5),
               snap(i, 6), snap(i, 7), snap(i, 8), snap(i, 9), snap(i, 10), snap(i, 11));
    end

    // Common handler context assertions for all deliveries.
    for (i = 0; i < NEVT; i = i + 1) begin
      expect_eq(rec(i, F_HCS) & 32'hFFFF, 32'h0008, $sformatf("rec %0d handler CS=0x08 ring0", i + 1));
      expect_eq(rec(i, F_HSS) & 32'hFFFF, 32'h0010, $sformatf("rec %0d handler SS=0x10 ring0", i + 1));
      live_efl = rec(i, F_LIVE_EFL);
      expect_bits(live_efl, 32'h0000_0200, 32'h0000_0000, $sformatf("rec %0d handler live EFLAGS IF=0", i + 1));
      // Hardware interrupt clears IF but never modifies IOPL: handlers entered
      // from ring3 keep IOPL=3 in live EFLAGS (saved frame IF=1, IOPL=3).
      expect_bits(live_efl, 32'h0000_3000, (i < 5) ? 32'h0000_0000 : 32'h0000_3000,
                  $sformatf("rec %0d handler live EFLAGS IOPL=%0d", i + 1, (i < 5) ? 0 : 3));
      expect_bits(live_efl, 32'h0000_0002, 32'h0000_0002, $sformatf("rec %0d handler live EFLAGS bit1=1", i + 1));
      expect_eq(rec(i, F_ISR_PRE) & 32'hFF, 32'h01, $sformatf("rec %0d PIC ISR pre-EOI = IRQ0 only", i + 1));
      expect_eq(rec(i, F_IRR_PRE) & 32'hFF, 32'h00, $sformatf("rec %0d PIC IRR pre-EOI = 0 (no stacked tick)", i + 1));
      expect_eq(rec(i, F_ISR_POST) & 32'hFF, 32'h00, $sformatf("rec %0d PIC ISR post-EOI = 0", i + 1));
      expect_eq(rec(i, F_IRR_POST) & 32'hFF, 32'h00, $sformatf("rec %0d PIC IRR post-EOI = 0", i + 1));
    end

    // ---- Delivery 1: E negative control, ring0 STI;NOP ----
    expect_eq(rec(0, F_EIP), SYM_E_RESUME, "E: saved EIP = instruction after STI;NOP (e_resume)");
    expect_eq(rec(0, F_CS) & 32'hFFFF, 32'h0008, "E: saved CS=0x08");
    expect_bits(rec(0, F_EFL), 32'h0000_3200, 32'h0000_0200, "E: saved EFLAGS IF=1 IOPL=0");
    expect_eq(rec(0, F_ENTRY_ESP), KERNEL_ENTRY_R0, "E: ring0 same-level entry ESP=0x3EFF4");
    expect_eq(snap(0, 0), 32'd0, "E: V_E_POST still 0 in handler (resume not executed yet)");
    expect_eq(snap(0, 1), 32'd0, "E: V_B1 still 0");

    // ---- Delivery 2: B POPFD ----
    expect_eq(rec(1, F_EIP), SYM_B1_RESUME, "B POPFD: saved EIP = instruction after next INC (b1_resume)");
    expect_eq(rec(1, F_CS) & 32'hFFFF, 32'h0008, "B POPFD: saved CS=0x08");
    expect_bits(rec(1, F_EFL), 32'h0000_3200, 32'h0000_0200, "B POPFD: saved EFLAGS IF=1 IOPL=0");
    expect_eq(snap(1, 1), 32'd1, "B POPFD: V_B1=1 in handler (INC after POPFD executed exactly once)");
    expect_eq(snap(1, 2), 32'h0000_0000, "B POPFD: V_POST_B1=0 in handler (resume not yet executed)");
    expect_eq(watch_cnt[1], 1, "B1_NEXT INC committed exactly once in full run");
    expect_bits(watch_efl[1], 32'h0000_0200, 32'h0000_0200, "B1_NEXT INC committed with trace EFLAGS IF=1");

    // ---- Delivery 3: C1 MOV SS ----
    expect_eq(rec(2, F_EIP), SYM_C1_RESUME, "C1 MOV SS: saved EIP = c1_resume after CLI+marker+spin+STI;NOP");
    expect_eq(rec(2, F_CS) & 32'hFFFF, 32'h0008, "C1 MOV SS: saved CS=0x08");
    expect_bits(rec(2, F_EFL), 32'h0000_3200, 32'h0000_0200, "C1 MOV SS: saved EFLAGS IF=1 IOPL=0");
    expect_eq(snap(2, 6), 32'hC0DE_0003, "C1 MOV SS: marker after immediate CLI executed before delivery");
    expect_eq(snap(2, 7), 32'h0000_0000, "C1 MOV SS: V_C1 still 0 in handler");
    expect_eq(rec(2, F_EIP), SYM_C1_RESUME, "C1 MOV SS: no delivery between MOV SS and its CLI");

    // ---- Delivery 4: C2 POP SS ----
    expect_eq(rec(3, F_EIP), SYM_C2_RESUME, "C2 POP SS: saved EIP = c2_resume after CLI+marker+spin+STI;NOP");
    expect_bits(rec(3, F_EFL), 32'h0000_3200, 32'h0000_0200, "C2 POP SS: saved EFLAGS IF=1 IOPL=0");
    expect_eq(snap(3, 8), 32'hC0DE_0004, "C2 POP SS: marker after immediate CLI executed before delivery");
    expect_eq(snap(3, 9), 32'h0000_0000, "C2 POP SS: V_C2 still 0 in handler");

    // ---- Delivery 5: D IRETD ----
    expect_eq(rec(4, F_EIP), SYM_D1_NEXT, "D IRETD: saved EIP = instruction after next INC (d1_next)");
    expect_eq(rec(4, F_CS) & 32'hFFFF, 32'h0008, "D IRETD: saved CS=0x08");
    expect_bits(rec(4, F_EFL), 32'h0000_3200, 32'h0000_0200, "D IRETD: saved EFLAGS IF=1 IOPL=0");
    expect_eq(snap(4, 10), 32'd1, "D IRETD: V_M4=1 in handler (INC after IRETD executed once)");
    expect_eq(snap(4, 11), 32'h0000_0000, "D IRETD: V_D1=0 in handler (resume not yet executed)");
    expect_eq(watch_cnt[5], 1, "D1_RESUME INC committed exactly once");
    expect_bits(watch_efl[5], 32'h0000_0200, 32'h0000_0200, "D1_RESUME INC committed with trace EFLAGS IF=1");

    // ---- Delivery 6: G1 ring3 IF0->STI; INC marker ----
    expect_eq(rec(5, F_EIP), SYM_G1_RESUME, "G1 ring3 STI: saved EIP = g1_resume (after STI's next INC)");
    expect_eq(rec(5, F_CS) & 32'hFFFF, 32'h001B, "G1 ring3 STI: saved CS=0x1B (CPL3)");
    expect_bits(rec(5, F_EFL), 32'h0000_3200, 32'h0000_3200, "G1 ring3 STI: saved EFLAGS IF=1 and IOPL=3");
    expect_eq(rec(5, F_USS) & 32'hFFFF, 32'h0023, "G1 ring3 STI: saved old SS=0x23");
    expect_eq(rec(5, F_UESP), USER_ESP, "G1 ring3 STI: saved old ESP=0x30000");
    expect_eq(rec(5, F_ENTRY_ESP), KERNEL_ENTRY_R3, "G1 ring3 STI: TSS ring-switch entry ESP=0x3EFEC");
    expect_eq(snap(5, 3), 32'd1, "G1 ring3 STI: V_M1=1 in handler (INC after STI executed exactly once)");
    expect_eq(snap(5, 4), 32'd0, "G1 ring3 STI: V_M1_POST=0 in handler (resume not yet executed)");
    expect_eq(watch_cnt[7], 1, "G1_NEXT INC committed exactly once");
    expect_bits(watch_efl[7], 32'h0000_0200, 32'h0000_0200, "G1_NEXT INC committed with trace EFLAGS IF=1");
    expect_eq(watch_cpl[7], 2'd3, "G1_NEXT INC committed at CPL3");
    expect_eq(ack_cpl[6], 2'd3, "ack #6 accepted while CPL=3");

    // ---- Delivery 7: G2 ring3 IF0->STI; NOP ----
    expect_eq(rec(6, F_EIP), SYM_G2_RESUME, "G2 ring3 STI: saved EIP = g2_resume (NOP is at g2_next=g2_resume-1)");
    expect_eq(SYM_G2_RESUME, SYM_G2_NEXT + 1, "G2: g2_resume = g2_next + 1 (single-byte NOP)");
    expect_eq(rec(6, F_CS) & 32'hFFFF, 32'h001B, "G2 ring3 STI: saved CS=0x1B (CPL3)");
    expect_bits(rec(6, F_EFL), 32'h0000_3200, 32'h0000_3200, "G2 ring3 STI: saved EFLAGS IF=1 and IOPL=3");
    expect_eq(rec(6, F_USS) & 32'hFFFF, 32'h0023, "G2 ring3 STI: saved old SS=0x23");
    expect_eq(rec(6, F_UESP), USER_ESP, "G2 ring3 STI: saved old ESP=0x30000");
    expect_eq(rec(6, F_ENTRY_ESP), KERNEL_ENTRY_R3, "G2 ring3 STI: TSS ring-switch entry ESP=0x3EFEC");
    expect_eq(rec(6, F_EAX), 32'hAAAA_5555, "G2 ring3 STI: handler saved EAX=0xAAAA5555 marker (resume MOV not executed)");
    expect_eq(snap(6, 5), 32'h0000_0000, "G2 ring3 STI: V_M2=0 in handler");
    expect_eq(watch_cnt[9], 1, "G2_NEXT NOP committed exactly once");
    expect_bits(watch_efl[9], 32'h0000_0200, 32'h0000_0200, "G2_NEXT NOP committed with trace EFLAGS IF=1");
    expect_eq(watch_cpl[9], 2'd3, "G2_NEXT NOP committed at CPL3");
    expect_eq(ack_cpl[7], 2'd3, "ack #7 accepted while CPL=3");

    // ---- Delivery 8: G4 real ring3 MOV SS shadow wrapping IF0->1 STI ----
    expect_eq(rec(7, F_EIP), SYM_G4_RESUME, "G4 compose: saved EIP=g4_resume (INC was the single protected next instruction)");
    expect_eq(rec(7, F_CS) & 32'hFFFF, 32'h001B, "G4 compose: saved CS=0x1B (CPL3)");
    expect_bits(rec(7, F_EFL), 32'h0000_3200, 32'h0000_3200, "G4 compose: saved EFLAGS IF=1 and IOPL=3");
    expect_eq(rec(7, F_USS) & 32'hFFFF, 32'h0023, "G4 compose: saved old SS=0x23");
    expect_eq(rec(7, F_UESP), USER_ESP, "G4 compose: saved old ESP=0x30000");
    expect_eq(rec(7, F_ENTRY_ESP), KERNEL_ENTRY_R3, "G4 compose: TSS ring-switch entry ESP=0x3EFEC");
    expect_eq(ack8_g4_inc, 32'd1, "G4 compose: at ACK8 V_G4_INC=1 (INC executed once before delivery, observed externally in RAM)");
    expect_eq(ack8_g4_post, 32'd0, "G4 compose: at ACK8 V_G4_POST=0 (resume not yet executed)");
    expect_eq(g4_sti_seen, 1, "G4 compose: STI at g4_after_ss committed exactly once");
    expect_eq(g4_inc_commit_seen, 1, "G4 compose: g4_next INC committed exactly once before delivery");
    expect_bits(g4_sti_efl, 32'h0000_0200, 32'h0000_0200, "G4 compose: STI trace EFLAGS IF=1");
    expect_bits(g4_inc_efl, 32'h0000_0200, 32'h0000_0200, "G4 compose: INC trace EFLAGS IF=1");
    check(g4_sti_cyc < g4_inc_cyc && g4_inc_cyc < ack_cyc[8],
          $sformatf("G4 compose cycle order STI(%0d) < INC(%0d) < ACK8(%0d)", g4_sti_cyc, g4_inc_cyc, ack_cyc[8]));
    expect_eq(ack_cpl[8], 2'd3, "ack #8 accepted while CPL=3 (G4 composition)");

    // ---- Delivery 9: G3 standard golden, STI executes with IF already 1 ----
    expect_eq(g3_open_seen, 1, "G3 golden: first STI (g3_open_if) committed once");
    expect_bits(g3_open_efl, 32'h0000_0200, 32'h0000_0200, "G3 golden: first STI raised IF to 1");
    expect_eq(g3_movss_seen, 1, "G3 golden: MOV SS committed exactly once");
    expect_bits(g3_movss_efl, 32'h0000_0200, 32'h0000_0200, "G3 golden: IF already 1 after MOV SS commit");
    expect_eq(g3_sti_seen, 1, "G3 golden: STI at g3_sti_if1 committed exactly once");
    expect_eq(g3_sti_prev_if, 1, "G3 golden: architecturally committed IF was already 1 before the second STI");
    expect_eq(g3_movss_shadow_seen, 1, "G3 golden: read-only probe saw MOV SS arm shadow_q once (in its commit-to-next-fetch window)");
    check(g3_movss_shadow_cycles > 0,
          $sformatf("G3 golden: read-only probe saw shadow_q high for %0d clocks while STI was the next instruction", g3_movss_shadow_cycles));
    expect_eq(rec(8, F_EIP), SYM_G3_NEXT, "G3 STANDARD GOLDEN: saved EIP=g3_next (immediate delivery after IF-already-1 STI; no new shadow)");
    expect_eq(rec(8, F_CS) & 32'hFFFF, 32'h001B, "G3 golden: saved CS=0x1B (CPL3)");
    expect_bits(rec(8, F_EFL), 32'h0000_3200, 32'h0000_3200, "G3 golden: saved EFLAGS IF=1 and IOPL=3");
    expect_eq(rec(8, F_USS) & 32'hFFFF, 32'h0023, "G3 golden: saved old SS=0x23");
    expect_eq(rec(8, F_UESP), USER_ESP, "G3 golden: saved old ESP=0x30000");
    expect_eq(rec(8, F_ENTRY_ESP), KERNEL_ENTRY_R3, "G3 golden: TSS ring-switch entry ESP=0x3EFEC");
    expect_eq(ack9_g3_next_inc, 32'd0, "G3 golden: at ACK9 V_G3_NEXT_INC=0 (g3_next not executed before delivery, observed externally in RAM)");
    expect_eq(ack9_g3_post, 32'd0, "G3 golden: at ACK9 V_G3_POST=0");
    expect_eq(ack9_g4_inc, 32'd1, "G3 golden: at ACK9 G4's marker remains exactly 1");
    expect_eq(g3_shadow_rises, 0, "G3 golden: read-only probe confirms shadow_q did NOT rise after IF-already-1 STI");
    expect_eq(ack_cpl[9], 2'd3, "ack #9 accepted while CPL=3 (G3 golden)");
    check(g3_sti_if1_cyc < ack_cyc[9], $sformatf("G3 golden: no ACK before IF-already-1 STI commits (STI %0d, ACK9 %0d)", g3_sti_if1_cyc, ack_cyc[9]));
    check((ack_cyc[9] - g3_sti_if1_cyc) <= 8,
          $sformatf("G3 golden: ACK9 (%0d) follows STI commit (%0d) immediately (%0d clocks)", ack_cyc[9], g3_sti_if1_cyc, ack_cyc[9] - g3_sti_if1_cyc));
    check(g3_movss_cyc < pit_rise_cyc[pit_rise_count - 1] && pit_rise_cyc[pit_rise_count - 1] < g3_sti_if1_cyc,
          $sformatf("G3 golden: real one-shot PIT rising edge @%0d lies inside MOV SS commit @%0d .. IF-already-1 STI commit @%0d",
                    pit_rise_cyc[pit_rise_count - 1], g3_movss_cyc, g3_sti_if1_cyc));
    check(g3_movss_cyc < pic_irr0_last_rise_cyc && pic_irr0_last_rise_cyc < g3_sti_if1_cyc,
          $sformatf("G3 golden: PIC IRR0 became pending @%0d inside MOV SS commit @%0d .. IF-already-1 STI commit @%0d, yet no ACK before STI retired",
                    pic_irr0_last_rise_cyc, g3_movss_cyc, g3_sti_if1_cyc));
    check(shadow_rise_count >= 1, "G3 golden: read-only shadow_q rise monitor observed activity");
    expect_eq(ack_total, 9, "exactly 9 timer ACKs total including pending-aligned G4 and G3");

    // Watch counts: boundary instructions before resume execute exactly once total.
    expect_eq(watch_cnt[0], 1, "E_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[2], 1, "B1_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[3], 1, "C1_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[4], 1, "C2_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[6], 1, "D1_NEXT committed exactly once (after return)");
    expect_eq(watch_cnt[8], 1, "G1_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[10], 1, "G2_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[11], 1, "G4_NEXT_INC committed exactly once");
    expect_eq(watch_cnt[12], 1, "G4_RESUME committed exactly once (after return)");
    expect_eq(watch_cnt[13], 1, "G3_NEXT_INC committed exactly once (after return; untouched before delivery)");
    expect_eq(watch_cnt[14], 1, "G3_NEXT2_NOP committed exactly once after return (fall-through from g3_next)");
    expect_eq(watch_cnt[15], 1, "G3_RESUME committed exactly once (after return)");
    expect_eq(watch_cpl[11], 2'd3, "G4_NEXT_INC committed at CPL3");
    expect_eq(watch_cpl[13], 2'd3, "G3_NEXT_INC committed at CPL3 after return");
    expect_eq(cpl3_entries, 6, "CPL3 entered 6 times: initial negative control + GP return + four timer returns");
    // Entry #1 is the privilege negative control; #2 is the GP handler's
    // IRETD return to user_start; #3..#6 are returns from the four ring3
    // timer deliveries (#6..#9). Each ACK must occur during a CPL3 stay.
    check(cpl3_entry_cyc[2] < ack_cyc[6] && ack_cyc[6] < cpl3_entry_cyc[3] &&
          cpl3_entry_cyc[3] < ack_cyc[7] && ack_cyc[7] < cpl3_entry_cyc[4] &&
          cpl3_entry_cyc[4] < ack_cyc[8] && ack_cyc[8] < cpl3_entry_cyc[5] &&
          cpl3_entry_cyc[5] < ack_cyc[9] && ack_cyc[9] < cpl3_entry_cyc[6],
          "CPL3 entry/leave ordering: each of ACK6..ACK9 lies inside a CPL3 stay and returns before the next");

    // ================= external UART pin decode =================
    $display("S4A4_UART_RX total_bytes=%0d frame_err=%0d overrun=%0d", rx_count, frame_err, rx_overrun);
    $write("S4A4_UART_TEXT ");
    for (k = 0; k < rx_count && k < RX_BUF_SIZE; k = k + 1) begin
      if (rx_buf[k] == 8'h0A) $write("\\n");
      else if (rx_buf[k] >= 8'h20 && rx_buf[k] < 8'h7F) $write("%c", rx_buf[k]);
      else $write("\\x%02x", rx_buf[k]);
    end
    $write("\n");
    expect_eq(frame_err, 0, "UART decoder saw zero framing errors");
    expect_eq(rx_overrun, 0, "UART RX buffer had zero overruns");
    rx_pos = 0;
    lstr = $sformatf("I1 EIP=%08x EFL=%08x\n", rec(0, F_EIP), rec(0, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I1 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF0_HOLD_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF0_HOLD_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I2 EIP=%08x EFL=%08x\n", rec(1, F_EIP), rec(1, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I2 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_POPFD_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_POPFD_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I3 EIP=%08x EFL=%08x\n", rec(2, F_EIP), rec(2, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I3 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_MOVSS_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_MOVSS_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I4 EIP=%08x EFL=%08x\n", rec(3, F_EIP), rec(3, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I4 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_POPSS_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_POPSS_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I5 EIP=%08x EFL=%08x\n", rec(4, F_EIP), rec(4, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I5 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_IRETD_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_IRETD_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I6 EIP=%08x EFL=%08x\n", rec(5, F_EIP), rec(5, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I6 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_STI_INC_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_STI_INC_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I7 EIP=%08x EFL=%08x\n", rec(6, F_EIP), rec(6, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I7 matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_STI_NOP_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_STI_NOP_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I8 EIP=%08x EFL=%08x\n", rec(7, F_EIP), rec(7, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I8 (G4 composition) matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_MOVSS_STI_COMPOSE_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_MOVSS_STI_COMPOSE_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = $sformatf("I9 EIP=%08x EFL=%08x\n", rec(8, F_EIP), rec(8, F_EFL));
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line I9 (G3 IF-already-1 STI golden) matches record");
    rx_pos = rx_pos + lstr.len();
    lstr = "EIF_STI_IF1_GOLDEN_OK\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART line EIF_STI_IF1_GOLDEN_OK");
    rx_pos = rx_pos + lstr.len();
    lstr = "S4A4 STI FIX PASS\n";
    ok = line_matches(lstr, rx_pos);
    check(ok === 1'b1, "UART final success line S4A4 STI FIX PASS");
    rx_pos = rx_pos + lstr.len();
    expect_eq(rx_pos, rx_count, "all received UART bytes accounted for by expected lines");

    $display("S4A4_G3_GOLDEN g3_open_seen=%0d open_cyc=%0d open_efl=0x%08x movss_seen=%0d movss_cyc=%0d movss_efl=0x%08x sti_if1_cyc=%0d sti_prev_if=%0d movss_shadow_arm_seen=%0d movss_shadow_cycles=%0d shadow_rises_after_if1_sti=%0d total_shadow_rises=%0d pit_edge_cyc=%0d pic_irr_rise_cyc=%0d ack9_cyc=%0d ack9_latency=%0d",
             g3_open_seen, g3_open_cyc, g3_open_efl, g3_movss_seen, g3_movss_cyc, g3_movss_efl,
             g3_sti_if1_cyc, g3_sti_prev_if, g3_movss_shadow_seen, g3_movss_shadow_cycles, g3_shadow_rises,
             shadow_rise_count, pit_rise_cyc[pit_rise_count - 1], pic_irr0_last_rise_cyc,
             ack_cyc[9], ack_cyc[9] - g3_sti_if1_cyc);
    $display("S4A4_SUMMARY checks_passed=%0d checks_failed=%0d ack_total=%0d irq_count=%0d eoi_count=%0d rx_bytes=%0d frame_err=%0d traces=%0d ring3_if0_commits=%0d",
             pass_count, fail_count, ack_total, ram_dword(V_IRQ_COUNT), ram_dword(V_EOI_COUNT),
             rx_count, frame_err, tr_count, ring3_if0_commits);
    $display("RESULT PASS: s4a4 sti_if_rise-fix real-SoC (%0d checks, %0d deliveries, %0d UART bytes)",
             pass_count, ack_total, rx_count);
    $finish;
  end
endmodule
