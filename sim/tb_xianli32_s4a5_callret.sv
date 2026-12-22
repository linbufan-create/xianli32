// tb_xianli32_s4a5_callret.sv -- S4a5 CALL/RET real-SoC directed harness.
// Instantiates ONLY xianli32_soc #(.WAKEABLE_HLT(1)). Inputs: clock, reset,
// boot-port RAM preload, UART RX idle, dbg_reg select. Primary evidence is the
// external uart_txd_o pin sampled bit by bit (8N1) plus architectural trace_o,
// exc_trace_o and PIC/CPU external pins. Hierarchical reads are corroboration
// only: no force, no internal drive, no internal write. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a5_callret;
  import xianli32_pkg::*;
  `include "s4a5_symbols.svh"

  localparam int UART_DIVISOR = 1;
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int TICK_DIV = 4;
  localparam int RX_BUF_SIZE = 4096;
  localparam int MAX_CYCLES = 3000000;
  localparam int NREC = 17;
  localparam int NACT = 14;
  localparam int NWATCH = 14;
  localparam int MAX_TUNE = 12;

  // Core state encoding (read-only witness of architectural execution).
  localparam logic [3:0] ST_HALT     = 4'd5;
  localparam logic [3:0] ST_EXC      = 4'd6;
  localparam logic [3:0] ST_EXEC     = 4'd1;
  localparam logic [3:0] ST_INTR     = 4'd10;
  localparam logic [3:0] ST_SLEEP    = 4'd15;

  // Guest memory map.
  localparam logic [31:0] REC_BASE = 32'h0002_0000;
  localparam logic [31:0] V        = 32'h0002_1000;
  localparam logic [31:0] TUNE_BASE= 32'h0002_2000;
  localparam logic [31:0] V_PHASE        = V + 32'h00;
  localparam logic [31:0] V_IRQ_COUNT    = V + 32'h04;
  localparam logic [31:0] V_EOI_COUNT    = V + 32'h08;
  localparam logic [31:0] V_CUR_MARK_PTR = V + 32'h0C;
  localparam logic [31:0] V_REC_PTR      = V + 32'h10;
  localparam logic [31:0] V_H_EFL        = V + 32'h14;
  localparam logic [31:0] V_SCRATCH      = V + 32'h18;
  localparam logic [31:0] V_IF1_ITERS    = V + 32'h1C;
  localparam logic [31:0] V_IF1_IRQ      = V + 32'h20;
  localparam logic [31:0] V_FF_MEM_TARGET= V + 32'h180;
  localparam logic [31:0] V_GOT_GP       = V + 32'h184;
  localparam logic [31:0] V_DONE         = V + 32'h188;
  localparam logic [31:0] M_IF1_POST     = 32'h0002_1100;

  // Guest markers (pinned by s4a5_callret.asm; not handler records).
  localparam logic [31:0] M_9A_CALLEE       = 32'h0002_1104;
  localparam logic [31:0] M_9A_RET          = 32'h0002_1108;
  localparam logic [31:0] M_9A_OBS_ESP      = 32'h0002_110C;
  localparam logic [31:0] M_9A_SLOT0        = 32'h0002_1110;
  localparam logic [31:0] M_9A_SLOT1        = 32'h0002_1114;
  localparam logic [31:0] M_9A_SLOT2        = 32'h0002_1118;
  localparam logic [31:0] M_9A_OBS_CS       = 32'h0002_111C;
  localparam logic [31:0] M_9A_AFTER_ESP    = 32'h0002_1120;
  localparam logic [31:0] M_CB_INNER        = 32'h0002_1124;
  localparam logic [31:0] M_CB_INNER_ESP    = 32'h0002_1128;
  localparam logic [31:0] M_CB_OUTER        = 32'h0002_112C;
  localparam logic [31:0] M_CB_OUTER_ESP    = 32'h0002_1130;
  localparam logic [31:0] M_CA10_INNER      = 32'h0002_1134;
  localparam logic [31:0] M_CA10_INNER_ESP  = 32'h0002_1138;
  localparam logic [31:0] M_CA10_OUTER      = 32'h0002_113C;
  localparam logic [31:0] M_CA10_OUTER_ESP  = 32'h0002_1140;
  localparam logic [31:0] M_CA100_INNER     = 32'h0002_1144;
  localparam logic [31:0] M_CA100_INNER_ESP = 32'h0002_1148;
  localparam logic [31:0] M_CA100_OUTER     = 32'h0002_114C;
  localparam logic [31:0] M_CA100_OUTER_ESP = 32'h0002_1150;
  localparam logic [31:0] M_NEG0_CALLEE     = 32'h0002_1154;
  localparam logic [31:0] M_NEG0_CALLEE_ESP = 32'h0002_1158;
  localparam logic [31:0] M_NEG0_SLOT0      = 32'h0002_115C;
  localparam logic [31:0] M_NEG0_SLOT1      = 32'h0002_1160;
  localparam logic [31:0] M_NEG0_POST       = 32'h0002_1164;
  localparam logic [31:0] M_NEG0_OBS_ESP    = 32'h0002_1168;
  localparam logic [31:0] M_NEG0_IRQ_BEFORE = V + 32'h40;
  localparam logic [31:0] M_NEG0_EOI_BEFORE = V + 32'h44;
  localparam logic [31:0] M_NEG0_IRR_STILL  = V + 32'h48;
  localparam logic [31:0] M_NEG0_ISR        = V + 32'h4C;
  localparam logic [31:0] M_NEG0_POST_IRQ   = V + 32'h50;
  localparam logic [31:0] M_NEG0_POST_EOI   = V + 32'h54;

  localparam logic [31:0] M_E8_CALLEE   = 32'h0002_1200;
  localparam logic [31:0] M_E8_RET      = 32'h0002_1204;
  localparam logic [31:0] M_E8_OBS_ESP  = 32'h0002_1208;
  localparam logic [31:0] M_E8_SLOT0    = 32'h0002_120C;
  localparam logic [31:0] M_E8_SLOT1    = 32'h0002_1210;
  localparam logic [31:0] M_E8_AFTER_ESP= 32'h0002_1214;
  localparam logic [31:0] M_FFR_CALLEE  = 32'h0002_1218;
  localparam logic [31:0] M_FFR_RET     = 32'h0002_121C;
  localparam logic [31:0] M_FFR_OBS_ESP = 32'h0002_1220;
  localparam logic [31:0] M_FFR_SLOT0   = 32'h0002_1224;
  localparam logic [31:0] M_FFR_SLOT1   = 32'h0002_1228;
  localparam logic [31:0] M_FFR_AFTER_ESP=32'h0002_122C;
  localparam logic [31:0] M_FFM_CALLEE  = 32'h0002_1230;
  localparam logic [31:0] M_FFM_RET     = 32'h0002_1234;
  localparam logic [31:0] M_FFM_OBS_ESP = 32'h0002_1238;
  localparam logic [31:0] M_FFM_SLOT0   = 32'h0002_123C;
  localparam logic [31:0] M_FFM_SLOT1   = 32'h0002_1240;
  localparam logic [31:0] M_FFM_AFTER_ESP=32'h0002_1244;
  localparam logic [31:0] M_C3_RET      = 32'h0002_1248;
  localparam logic [31:0] M_C3_OBS_ESP  = 32'h0002_124C;
  localparam logic [31:0] M_C3_SLOT0    = 32'h0002_1250;
  localparam logic [31:0] M_C3_SLOT1    = 32'h0002_1254;
  localparam logic [31:0] M_C210_RET    = 32'h0002_1258;
  localparam logic [31:0] M_C210_OBS_ESP= 32'h0002_125C;
  localparam logic [31:0] M_C210_SKIP0  = 32'h0002_1260;
  localparam logic [31:0] M_C210_SKIP1  = 32'h0002_1264;
  localparam logic [31:0] M_C210_SKIP3  = 32'h0002_1268;
  localparam logic [31:0] M_C210_FRAME  = 32'h0002_126C;
  localparam logic [31:0] M_C2100_RET   = 32'h0002_1270;
  localparam logic [31:0] M_C2100_OBS_ESP=32'h0002_1274;
  localparam logic [31:0] M_C2100_SKIP0 = 32'h0002_1278;
  localparam logic [31:0] M_C2100_MID   = 32'h0002_127C;
  localparam logic [31:0] M_C2100_LAST  = 32'h0002_1280;
  localparam logic [31:0] M_C2100_FRAME = 32'h0002_1284;
  localparam logic [31:0] M_PRE_E8_CALLEE   = 32'h0002_1288;
  localparam logic [31:0] M_PRE_E8_RET      = 32'h0002_128C;
  localparam logic [31:0] M_PRE_E8_OBS_ESP  = 32'h0002_1290;
  localparam logic [31:0] M_PRE_E8_SLOT0    = 32'h0002_1294;
  localparam logic [31:0] M_PRE_E8_SLOT1    = 32'h0002_1298;
  localparam logic [31:0] M_PRE_E8_AFTER_ESP= 32'h0002_129C;
  localparam logic [31:0] M_PRE_C3_RET      = 32'h0002_12A0;
  localparam logic [31:0] M_PRE_C3_OBS_ESP  = 32'h0002_12A4;
  localparam logic [31:0] M_PRE_C3_SLOT0    = 32'h0002_12A8;
  localparam logic [31:0] M_PRE_C3_POPPED   = 32'h0002_12AC;
  localparam logic [31:0] M_NEG3_CALLEE     = 32'h0002_12B0;
  localparam logic [31:0] M_NEG3_CALLEE_ESP = 32'h0002_12B4;
  localparam logic [31:0] M_NEG3_CALLEE_SLOT0=32'h0002_12B8;
  localparam logic [31:0] M_NEG3_CALLEE_SLOT1=32'h0002_12BC;
  localparam logic [31:0] M_NEG3_CALL_RET   = 32'h0002_12C0;
  localparam logic [31:0] M_NEG3_C2_RET     = 32'h0002_12C4;
  localparam logic [31:0] M_NEG3_C2_OBS_ESP = 32'h0002_12C8;
  localparam logic [31:0] M_NEG3_C2_SKIP    = 32'h0002_12CC;
  localparam logic [31:0] M_NEG3_IRQ_BEFORE = V + 32'h60;
  localparam logic [31:0] M_NEG3_EOI_BEFORE = V + 32'h64;
  localparam logic [31:0] M_NEG3_IRR_STILL  = V + 32'h68;
  localparam logic [31:0] M_NEG3_ISR        = V + 32'h6C;
  localparam logic [31:0] M_NEG3_POST_IRQ   = V + 32'h70;
  localparam logic [31:0] M_NEG3_POST_EOI   = V + 32'h74;
  localparam logic [31:0] M_NEG3_RESUME     = V + 32'h78;

  // Record offsets as actually written by timer_isr.
  localparam logic [31:0] F_EIP       = 32'h00;
  localparam logic [31:0] F_CS        = 32'h04;
  localparam logic [31:0] F_EFL       = 32'h08;
  localparam logic [31:0] F_PRE_ESP   = 32'h0C;
  localparam logic [31:0] F_SAVED_SS  = 32'h10;
  localparam logic [31:0] F_LIVE_EFL  = 32'h14;
  localparam logic [31:0] F_ENTRY_ESP = 32'h18;
  localparam logic [31:0] F_EBP       = 32'h1C;
  localparam logic [31:0] F_KIND      = 32'h20;
  localparam logic [31:0] F_ISR_PRE   = 32'h24;
  localparam logic [31:0] F_IRR_PRE   = 32'h28;
  localparam logic [31:0] F_ISR_POST  = 32'h2C;
  localparam logic [31:0] F_IRR_POST  = 32'h30;
  localparam logic [31:0] F_DS        = 32'h34;
  localparam logic [31:0] F_ES        = 32'h38;
  localparam logic [31:0] F_MARK_PTR  = 32'h3C;
  localparam logic [31:0] F_MARK_VAL  = 32'h40;
  localparam logic [31:0] F_OLD_EOI   = 32'h44;
  localparam logic [31:0] F_PHASE     = 32'h48;
  localparam logic [31:0] F_SNAP0     = 32'h4C;
  localparam logic [31:0] F_SNAP1     = 32'h50;
  localparam logic [31:0] F_SNAP2     = 32'h54;
  localparam logic [31:0] F_SNAP3     = 32'h58;

  localparam logic [31:0] OLD_TOP    = 32'h1122_3344;
  localparam logic [31:0] KERNEL_ENTRY_R3 = 32'h0003_EFEC;
  // Exact addresses of the last warm-up MOV edx,[V_SCRATCH] before each target (build/s4a5_callret.lst).
  localparam logic [31:0] MOV_PRE_E8 = 32'h0000_07A0;
  localparam logic [31:0] MOV_PRE_C3 = 32'h0000_081A;

  logic clk, rst_n;
  logic boot_we;
  logic [15:0] boot_waddr;
  logic [31:0] boot_wdata;
  logic [5:0] dbg_reg;
  logic [31:0] dbg_data;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic halted, sleeping, wakeable_hlt, uart_txd, uart_rxd;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  xianli32_soc #(
    .MEM_AW(16),
    .TRACE_LEVEL(TRACE_FULL),
    .PIT_TICK_DIV(TICK_DIV),
    .WAKEABLE_HLT(1'b1)
  ) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .boot_we_i(boot_we), .boot_waddr_i(boot_waddr), .boot_wdata_i(boot_wdata),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .halted_o(halted), .sleeping_o(sleeping), .wakeable_hlt_o(wakeable_hlt),
    .uart_txd_o(uart_txd), .uart_rxd_i(uart_rxd)
  );

  function automatic logic [31:0] ram_dword(input logic [31:0] baddr);
    case (baddr[3:2])
      2'd0: ram_dword = dut.u_ram.bank0[baddr[17:4]];
      2'd1: ram_dword = dut.u_ram.bank1[baddr[17:4]];
      2'd2: ram_dword = dut.u_ram.bank2[baddr[17:4]];
      default: ram_dword = dut.u_ram.bank3[baddr[17:4]];
    endcase
  endfunction

  function automatic logic [31:0] rec(input integer idx, input logic [31:0] off);
    rec = ram_dword(REC_BASE + idx * 32'h80 + off);
  endfunction

  function automatic integer watch_index(input logic [31:0] e);
    case (e)
      SYM_R0_CALL9A_INSTR:      watch_index = 0;
      SYM_R0_CB_RETF_INSTR:     watch_index = 1;
      SYM_R0_CA10_RETF_INSTR:   watch_index = 2;
      SYM_R0_CA100_RETF_INSTR:  watch_index = 3;
      SYM_R3_E8_CALL_INSTR:     watch_index = 4;
      SYM_R3_FFREG_CALL_INSTR:  watch_index = 5;
      SYM_R3_FFMEM_CALL_INSTR:  watch_index = 6;
      SYM_R3_C3_RET_INSTR:      watch_index = 7;
      SYM_R3_C210_RET_INSTR:    watch_index = 8;
      SYM_R3_C2100_RET_INSTR:   watch_index = 9;
      SYM_PRE_E8_CALL_INSTR:    watch_index = 10;
      SYM_PRE_C3_RET_INSTR:     watch_index = 11;
      MOV_PRE_E8:               watch_index = 12;
      MOV_PRE_C3:               watch_index = 13;
      default:                  watch_index = -1;
    endcase
  endfunction

  function automatic integer ack_watch_index(input integer ackno);
    case (ackno)
      1: ack_watch_index = 0;
      2: ack_watch_index = 1;
      3: ack_watch_index = 2;
      4: ack_watch_index = 3;
      6: ack_watch_index = 4;
      7: ack_watch_index = 5;
      8: ack_watch_index = 6;
      9: ack_watch_index = 7;
      10: ack_watch_index = 8;
      11: ack_watch_index = 9;
      12: ack_watch_index = 10;
      13: ack_watch_index = 11;
      default: ack_watch_index = -1;
    endcase
  endfunction

  function automatic string watch_name(input integer idx);
    case (idx)
      0: watch_name = "R0_FAR_CALL_9A";
      1: watch_name = "R0_RETF_CB";
      2: watch_name = "R0_RETF_CA10";
      3: watch_name = "R0_RETF_CA100";
      4: watch_name = "R3_CALL_E8";
      5: watch_name = "R3_CALL_FF_REG";
      6: watch_name = "R3_CALL_FF_MEM";
      7: watch_name = "R3_RET_C3";
      8: watch_name = "R3_RET_C2_10";
      9: watch_name = "R3_RET_C2_100";
      10: watch_name = "PRE_CALL_E8_BOUNDARY";
      11: watch_name = "PRE_RET_C3_BOUNDARY";
      12: watch_name = "PREV_MOV_EDX_FOR_PRE_E8";
      13: watch_name = "PREV_MOV_EDX_FOR_PRE_C3";
      default: watch_name = "?";
    endcase
  endfunction

  function automatic logic [31:0] exp_mark_ptr(input integer idx);
    case (idx)
      0: exp_mark_ptr = M_9A_CALLEE;
      1: exp_mark_ptr = M_CB_INNER;
      2: exp_mark_ptr = M_CA10_INNER;
      3: exp_mark_ptr = M_CA100_INNER;
      4: exp_mark_ptr = M_NEG0_POST;
      5: exp_mark_ptr = M_E8_CALLEE;
      6: exp_mark_ptr = M_FFR_CALLEE;
      7: exp_mark_ptr = M_FFM_CALLEE;
      8: exp_mark_ptr = M_C3_RET;
      9: exp_mark_ptr = M_C210_RET;
      10: exp_mark_ptr = M_C2100_RET;
      11: exp_mark_ptr = M_PRE_E8_CALLEE;
      12: exp_mark_ptr = M_PRE_C3_RET;
      13: exp_mark_ptr = M_NEG3_CALL_RET;
      default: exp_mark_ptr = 32'hFFFF_FFFF;
    endcase
  endfunction

  function automatic logic [31:0] exp_last_tr(input integer idx);
    case (idx)
      0: exp_last_tr = SYM_R0_CALL9A_INSTR;
      1: exp_last_tr = SYM_R0_CB_RETF_INSTR;
      2: exp_last_tr = SYM_R0_CA10_RETF_INSTR;
      3: exp_last_tr = SYM_R0_CA100_RETF_INSTR;
      5: exp_last_tr = SYM_R3_E8_CALL_INSTR;
      6: exp_last_tr = SYM_R3_FFREG_CALL_INSTR;
      7: exp_last_tr = SYM_R3_FFMEM_CALL_INSTR;
      8: exp_last_tr = SYM_R3_C3_RET_INSTR;
      9: exp_last_tr = SYM_R3_C210_RET_INSTR;
      10: exp_last_tr = SYM_R3_C2100_RET_INSTR;
      default: exp_last_tr = 32'hFFFF_FFFF;
    endcase
  endfunction

  // ------------------------------------------------------------------
  // Read-only monitors. All event cycle stamps use the same posedge cyc.
  // ------------------------------------------------------------------
  integer cyc, tr_count, user_tr_count, exc_count;
  integer hlt_commits, hlt_before_done;
  integer sleep_cycles, halt_cycles, exc_state_cycles, intr_state_cycles;
  integer pending_if0_cycles, pending_if0_commits;
  integer pit_rise_count, last_pit_rise_cyc;
  integer irr_rise_count, last_irr_rise_cyc, tr_at_last_irr_rise;
  integer prev_pit_out, prev_irr0;
  logic [3:0] prev_core_state;
  integer ack_total, ack_vec20, ack_other, ack_no_int, ack_bad_pulse;
  integer ack_while_if0, ack_max_run, ack_high_run;
  integer last_tr_cyc, last_tr_cpl;
  logic [31:0] last_tr_eip, last_tr_efl;
  logic [7:0] last_tr_instr;

  integer ack_cyc [1:20];
  integer ack_vec [1:20];
  integer ack_cpl [1:20];
  integer ack_efl [1:20];
  integer ack_pc [1:20];
  integer ack_pit_rise [1:20];
  integer ack_irr_rise [1:20];
  integer ack_pit_count [1:20];
  integer ack_irr_count [1:20];
  integer ack_tr_count [1:20];
  integer ack_commits_since_irr [1:20];
  integer ack_pending_if0_cycles [1:20];
  integer ack_last_tr_cyc [1:20];
  integer ack_last_tr_eip [1:20];
  integer ack_last_tr_cpl [1:20];
  integer ack_w_start [1:20];
  integer ack_w_retire [1:20];
  integer ack_picint [1:20];
  integer ack_pitout [1:20];
  integer ack_irr [1:20];
  integer ack_isr [1:20];

  integer w_start_cyc [0:NWATCH-1];
  integer w_retire_cyc [0:NWATCH-1];
  integer w_start_count [0:NWATCH-1];
  integer w_retire_count [0:NWATCH-1];
  integer w_retire_instr [0:NWATCH-1];
  integer hist_cyc [0:15];
  integer hist_eip [0:15];
  integer hist_instr [0:15];
  integer hist_efl [0:15];
  integer hist_cpl [0:15];
  integer hist_wr;
  integer hw;
  integer mi;
  integer m_h;
  integer m_w;
  logic ack_q;
  logic monitor_armed;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc <= 0; tr_count <= 0; user_tr_count <= 0; exc_count <= 0;
      hlt_commits <= 0; hlt_before_done <= 0;
      sleep_cycles <= 0; halt_cycles <= 0; exc_state_cycles <= 0; intr_state_cycles <= 0;
      pending_if0_cycles <= 0; pending_if0_commits <= 0;
      pit_rise_count <= 0; last_pit_rise_cyc <= -1;
      irr_rise_count <= 0; last_irr_rise_cyc <= -1; tr_at_last_irr_rise <= 0;
      prev_pit_out <= 0; prev_irr0 <= 0; prev_core_state <= 4'd0;
      ack_total <= 0; ack_vec20 <= 0; ack_other <= 0; ack_no_int <= 0;
      ack_bad_pulse <= 0; ack_while_if0 <= 0; ack_max_run <= 0; ack_high_run <= 0;
      last_tr_cyc <= -1; last_tr_eip <= 0; last_tr_efl <= 0; last_tr_instr <= 0; last_tr_cpl <= 0;
      ack_q <= 0; hist_wr <= 0; monitor_armed <= 0;
      for (mi = 1; mi <= 20; mi = mi + 1) begin
        ack_cyc[mi] <= -1; ack_vec[mi] <= -1; ack_cpl[mi] <= -1; ack_efl[mi] <= 0;
        ack_pc[mi] <= 0; ack_pit_rise[mi] <= -1; ack_irr_rise[mi] <= -1;
        ack_pit_count[mi] <= 0; ack_irr_count[mi] <= 0; ack_tr_count[mi] <= 0;
        ack_commits_since_irr[mi] <= 0; ack_pending_if0_cycles[mi] <= 0;
        ack_last_tr_cyc[mi] <= -1; ack_last_tr_eip[mi] <= 0; ack_last_tr_cpl[mi] <= 0;
        ack_w_start[mi] <= -1; ack_w_retire[mi] <= -1;
        ack_picint[mi] <= 0; ack_pitout[mi] <= 0; ack_irr[mi] <= 0; ack_isr[mi] <= 0;
      end
      for (mi = 0; mi < NWATCH; mi = mi + 1) begin
        w_start_cyc[mi] <= -1; w_retire_cyc[mi] <= -1;
        w_start_count[mi] <= 0; w_retire_count[mi] <= 0; w_retire_instr[mi] <= 0;
      end
      for (mi = 0; mi < 16; mi = mi + 1) begin
        hist_cyc[mi] <= 0; hist_eip[mi] <= 0; hist_instr[mi] <= 0;
        hist_efl[mi] <= 0; hist_cpl[mi] <= 0;
      end
    end else begin
      cyc <= cyc + 1;
      prev_pit_out <= dut.u_pit.out_o[0];
      prev_irr0 <= dut.u_pic.m_irr_q[0];
      prev_core_state <= dut.u_core.state_q;
      monitor_armed <= 1'b1;

      if (monitor_armed && dut.u_pit.out_o[0] === 1'b1 && prev_pit_out === 1'b0) begin
        pit_rise_count <= pit_rise_count + 1;
        last_pit_rise_cyc <= cyc;
        $display("PIT_OUT_RISE #%0d @%0d state=%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b",
                 pit_rise_count + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q,
                 dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q);
      end
      if (monitor_armed && dut.u_pic.m_irr_q[0] && !prev_irr0[0]) begin
        irr_rise_count <= irr_rise_count + 1;
        last_irr_rise_cyc <= cyc;
        tr_at_last_irr_rise <= tr_count;
        $display("PIC_IRR0_RISE #%0d @%0d state=%0d pc=0x%08x efl=0x%08x cpl=%0d shadow=%b isr=0x%02x irr=0x%02x",
                 irr_rise_count + 1, cyc, dut.u_core.state_q, dut.u_core.pc_q,
                 dut.u_core.eflags_q, dut.u_core.cpl_q, dut.u_core.shadow_q,
                 dut.u_pic.m_isr_q, dut.u_pic.m_irr_q);
      end
      if (dut.u_pic.m_irr_q[0] && !dut.u_core.eflags_q[9])
        pending_if0_cycles <= pending_if0_cycles + 1;

      if (dut.u_core.state_q == ST_SLEEP) sleep_cycles <= sleep_cycles + 1;
      if (dut.u_core.state_q == ST_HALT) halt_cycles <= halt_cycles + 1;
      if (dut.u_core.state_q == ST_EXC) exc_state_cycles <= exc_state_cycles + 1;
      if (dut.u_core.state_q == ST_INTR) intr_state_cycles <= intr_state_cycles + 1;

      // Instruction execution start: first S_EXEC cycle of this instruction.
      if ((dut.u_core.state_q == ST_EXEC) && (prev_core_state != ST_EXEC)) begin
        m_w = watch_index(dut.u_core.insn_start_q);
        if (m_w >= 0 && w_start_count[m_w] == 0) begin
          w_start_cyc[m_w] <= cyc;
          w_start_count[m_w] <= 1;
          $display("WATCH_START w=%0d %s addr=0x%08x @%0d cpl=%0d efl=0x%08x shadow=%b",
                   m_w, watch_name(m_w), dut.u_core.insn_start_q, cyc,
                   dut.u_core.cpl_q, dut.u_core.eflags_q, dut.u_core.shadow_q);
        end
      end

      if (trace.valid) begin
        tr_count <= tr_count + 1;
        last_tr_cyc <= cyc;
        last_tr_eip <= trace.eip;
        last_tr_efl <= trace.eflags;
        last_tr_instr <= trace.instr[7:0];
        last_tr_cpl <= dut.u_core.cpl_q;
        if (dut.u_core.cpl_q == 2'd3) user_tr_count <= user_tr_count + 1;
        if (dut.u_pic.m_irr_q[0] && !trace.eflags[9])
          pending_if0_commits <= pending_if0_commits + 1;
        hist_cyc[hist_wr] <= cyc;
        hist_eip[hist_wr] <= trace.eip;
        hist_instr[hist_wr] <= trace.instr[7:0];
        hist_efl[hist_wr] <= trace.eflags;
        hist_cpl[hist_wr] <= dut.u_core.cpl_q;
        hist_wr <= (hist_wr + 1) % 16;
        if (trace.instr[7:0] == 8'hF4) begin
          hlt_commits <= hlt_commits + 1;
          if (ram_dword(V_DONE) == 32'd0) hlt_before_done <= hlt_before_done + 1;
        end
        m_w = watch_index(trace.eip);
        if (m_w >= 0) begin
          w_retire_count[m_w] <= w_retire_count[m_w] + 1;
          w_retire_cyc[m_w] <= cyc;
          w_retire_instr[m_w] <= trace.instr[7:0];
          $display("WATCH_RETIRE w=%0d %s addr=0x%08x @%0d eip=0x%08x efl=0x%08x cpl=%0d instr=0x%02x",
                   m_w, watch_name(m_w), trace.eip, cyc, trace.eip, trace.eflags,
                   dut.u_core.cpl_q, trace.instr[7:0]);
        end
      end
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        $display("EXC_TRACE @%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x cpl=%0d",
                 cyc, exc_trace.vector, exc_trace.error_code, exc_trace.has_error,
                 exc_trace.saved_eip, dut.u_core.cpl_q);
      end

      // CPU external acknowledge pin monitor (top-level cpu_int_ack).
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack) ack_high_run <= ack_high_run + 1;
      else                 ack_high_run <= 0;
      if (dut.cpu_int_ack && (ack_high_run >= ack_max_run))
        ack_max_run <= ack_high_run + 1;
      if (dut.cpu_int_ack && ack_q) ack_bad_pulse <= ack_bad_pulse + 1;
      if (dut.cpu_int_ack && !ack_q) begin
        ack_total <= ack_total + 1;
        m_h = ack_total + 1;
        if (m_h <= 20) begin
          ack_cyc[m_h] <= cyc;
          ack_vec[m_h] <= dut.pic_int_vec;
          ack_cpl[m_h] <= dut.u_core.cpl_q;
          ack_efl[m_h] <= dut.u_core.eflags_q;
          ack_pc[m_h] <= dut.u_core.pc_q;
          ack_pit_rise[m_h] <= last_pit_rise_cyc;
          ack_irr_rise[m_h] <= last_irr_rise_cyc;
          ack_pit_count[m_h] <= pit_rise_count;
          ack_irr_count[m_h] <= irr_rise_count;
          ack_tr_count[m_h] <= tr_count;
          ack_commits_since_irr[m_h] <= tr_count - tr_at_last_irr_rise;
          ack_pending_if0_cycles[m_h] <= pending_if0_cycles;
          ack_last_tr_cyc[m_h] <= last_tr_cyc;
          ack_last_tr_eip[m_h] <= last_tr_eip;
          ack_last_tr_cpl[m_h] <= last_tr_cpl;
          ack_picint[m_h] <= dut.pic_int;
          ack_pitout[m_h] <= dut.u_pit.out_o[0];
          ack_irr[m_h] <= dut.u_pic.m_irr_q[0];
          ack_isr[m_h] <= dut.u_pic.m_isr_q[0];
          m_w = ack_watch_index(m_h);
          if (m_w >= 0) begin
            ack_w_start[m_h] <= w_start_count[m_w];
            ack_w_retire[m_h] <= w_retire_count[m_w];
          end
        end
        if (!dut.pic_int) ack_no_int <= ack_no_int + 1;
        if (dut.pic_int && (dut.pic_int_vec == 8'h20)) ack_vec20 <= ack_vec20 + 1;
        else if (dut.pic_int) ack_other <= ack_other + 1;
        if (!dut.u_core.eflags_q[9]) ack_while_if0 <= ack_while_if0 + 1;
        $display("PIC_ACK #%0d @%0d vec=0x%02x pic_int=%b isr=0x%02x irr=0x%02x cpl=%0d efl=0x%08x pc=0x%08x pit_out=%b tr=%0d commits_since_irr=%0d pending_if0_cycles=%0d pit_rise=%0d irr_rise=%0d shadow=%b",
                 m_h, cyc, dut.pic_int_vec, dut.pic_int, dut.u_pic.m_isr_q, dut.u_pic.m_irr_q,
                 dut.u_core.cpl_q, dut.u_core.eflags_q, dut.u_core.pc_q, dut.u_pit.out_o[0],
                 tr_count, tr_count - tr_at_last_irr_rise, pending_if0_cycles,
                 last_pit_rise_cyc, last_irr_rise_cyc, dut.u_core.shadow_q);
        for (m_h = 11; m_h >= 0; m_h = m_h - 1) begin
          if (tr_count > m_h) begin
            hw = (hist_wr - 1 - m_h + 32) % 16;
            $display(" TR_HIST ack=%0d age=%0d @%0d eip=0x%08x instr=0x%02x efl=0x%08x cpl=%0d",
                     ack_total + 1, m_h, hist_cyc[hw], hist_eip[hw], hist_instr[hw],
                     hist_efl[hw], hist_cpl[hw]);
          end
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // Independent 8N1 decoder sampling only the top-level uart_txd_o pin.
  // ------------------------------------------------------------------
  typedef enum logic [1:0] { RX_IDLE = 2'd0, RX_START = 2'd1, RX_DATA = 2'd2, RX_STOP = 2'd3 } rx_state_t;
  rx_state_t rx_state;
  logic txd_prev;
  integer rx_cnt, rx_bit_idx, rx_count, frame_err, rx_overrun;
  logic [7:0] rx_shift;
  logic [7:0] rx_buf [0:RX_BUF_SIZE-1];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state <= RX_IDLE; txd_prev <= 1'b1; rx_cnt <= 0; rx_bit_idx <= 0;
      rx_shift <= 0; rx_count <= 0; frame_err <= 0; rx_overrun <= 0;
    end else begin
      txd_prev <= uart_txd;
      case (rx_state)
        RX_IDLE: if (txd_prev === 1'b1 && uart_txd === 1'b0) begin
          rx_state <= RX_START; rx_cnt <= HALF_CLKS - 1;
        end
        RX_START: if (rx_cnt == 0) begin
          if (uart_txd === 1'b0) begin
            rx_state <= RX_DATA; rx_bit_idx <= 0; rx_cnt <= BIT_CLKS - 1;
          end else rx_state <= RX_IDLE;
        end else rx_cnt <= rx_cnt - 1;
        RX_DATA: if (rx_cnt == 0) begin
          rx_shift[rx_bit_idx] <= uart_txd; rx_cnt <= BIT_CLKS - 1;
          if (rx_bit_idx == 7) rx_state <= RX_STOP;
          else rx_bit_idx <= rx_bit_idx + 1;
        end else rx_cnt <= rx_cnt - 1;
        RX_STOP: if (rx_cnt == 0) begin
          if (uart_txd === 1'b1) begin
            if (rx_count < RX_BUF_SIZE) rx_buf[rx_count] <= rx_shift;
            else rx_overrun <= rx_overrun + 1;
            rx_count <= rx_count + 1;
          end else begin
            frame_err <= frame_err + 1;
            $display("UART_RX_FRAME_ERROR byte=0x%02x stop=%b", rx_shift, uart_txd);
          end
          rx_state <= RX_IDLE; rx_cnt <= 0;
        end else rx_cnt <= rx_cnt - 1;
        default: rx_state <= RX_IDLE;
      endcase
    end
  end

  function automatic logic uart_has(input string line);
    integer p, k;
    logic ok;
    logic [7:0] rb, lb;
    begin
      ok = 1'b0;
      for (p = 0; p + line.len() <= rx_count; p = p + 1) begin
        if (!ok) begin
          ok = 1'b1;
          for (k = 0; k < line.len(); k = k + 1) begin
            rb = rx_buf[p + k];
            lb = line[k];
            if (rb >= 8'h41 && rb <= 8'h5A) rb = rb | 8'h20;
            if (lb >= 8'h41 && lb <= 8'h5A) lb = lb | 8'h20;
            if (rb !== lb) ok = 1'b0;
          end
        end
      end
      uart_has = ok;
    end
  endfunction

  task automatic check(input logic ok, input string name);
    begin
      if (ok === 1'b1) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s", pass_count, name);
      end else begin
        fail_count = fail_count + 1;
        $display("CHECK FAIL [%0d] %s", fail_count, name);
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
      end
    end
  endtask

  task automatic expect_le(input integer got, input integer lim, input string name);
    begin
      if (got <= lim) begin
        pass_count = pass_count + 1;
        $display("CHECK PASS [%0d] %s got=%0d lim=%0d", pass_count, name, got, lim);
      end else begin
        fail_count = fail_count + 1;
        $display("CHECK FAIL [%0d] %s got=%0d lim=%0d", fail_count, name, got, lim);
      end
    end
  endtask

  task automatic boot_word(input logic [31:0] baddr, input logic [31:0] wdata);
    begin
      @(negedge clk);
      boot_we = 1'b1; boot_waddr = baddr[17:2]; boot_wdata = wdata;
      @(posedge clk); #1; boot_we = 1'b0;
    end
  endtask

  logic [31:0] image [0:PROG_WORDS-1];
  logic [15:0] tune [0:MAX_TUNE-1];
  logic [31:0] exp_eip [0:NREC-1];
  logic [31:0] exp_esp [0:NREC-1];
  logic [31:0] exp_efl [0:NREC-1];
  integer exp_cpl [0:NREC-1];
  integer exp_phase [0:NREC-1];
  integer tune_v;
  integer pass_count, fail_count;
  integer i, j, k, ri, w, wi, ackno;
  integer timeout_cycles;
  logic [31:0] got, e;
  logic okv;
  string expstr;

  initial begin
    pass_count = 0; fail_count = 0;
    rst_n = 1'b0; boot_we = 1'b0; boot_waddr = 16'd0; boot_wdata = 32'd0;
    dbg_reg = DBG_EAX; uart_rxd = 1'b1;

    // Pipelined core, 4 clocks/tick. Target the same strict windows:
    // T0..5 near, T6..9 far, T10..11 preceding MOV for boundary controls.
    tune[0] = 16'd12; tune[1] = 16'd15; tune[2] = 16'd12; tune[3] = 16'd9;
    tune[4] = 16'd12; tune[5] = 16'd10; tune[6] = 16'd19; tune[7] = 16'd41;
    tune[8] = 16'd73; tune[9] = 16'd74; tune[10] = 16'd14; tune[11] = 16'd11;
    if ($value$plusargs("T0=%d", tune_v)) tune[0] = tune_v[15:0];
    if ($value$plusargs("T1=%d", tune_v)) tune[1] = tune_v[15:0];
    if ($value$plusargs("T2=%d", tune_v)) tune[2] = tune_v[15:0];
    if ($value$plusargs("T3=%d", tune_v)) tune[3] = tune_v[15:0];
    if ($value$plusargs("T4=%d", tune_v)) tune[4] = tune_v[15:0];
    if ($value$plusargs("T5=%d", tune_v)) tune[5] = tune_v[15:0];
    if ($value$plusargs("T6=%d", tune_v)) tune[6] = tune_v[15:0];
    if ($value$plusargs("T7=%d", tune_v)) tune[7] = tune_v[15:0];
    if ($value$plusargs("T8=%d", tune_v)) tune[8] = tune_v[15:0];
    if ($value$plusargs("T9=%d", tune_v)) tune[9] = tune_v[15:0];
    if ($value$plusargs("T10=%d", tune_v)) tune[10] = tune_v[15:0];
    if ($value$plusargs("T11=%d", tune_v)) tune[11] = tune_v[15:0];
    for (i = 0; i < MAX_TUNE; i = i + 1)
      $display("TUNE_USED[%0d]=%0d ticks (%0d clocks)", i, tune[i], tune[i] * TICK_DIV);

    // Independent expected architectural delivery frames.
    exp_eip[0] = SYM_R0_9A_CALLEE;        exp_esp[0] = 32'h0003_7FF8; exp_efl[0] = 32'h246; exp_cpl[0] = 0; exp_phase[0] = 10;
    exp_eip[1] = SYM_R0_CB_INNER_RETURN;   exp_esp[1] = 32'h0003_7FF8; exp_efl[1] = 32'h246; exp_cpl[1] = 0; exp_phase[1] = 11;
    exp_eip[2] = SYM_R0_CA10_INNER_RETURN; exp_esp[2] = 32'h0003_7FF8; exp_efl[2] = 32'h206; exp_cpl[2] = 0; exp_phase[2] = 12;
    exp_eip[3] = SYM_R0_CA100_INNER_RETURN;exp_esp[3] = 32'h0003_7FF8; exp_efl[3] = 32'h202; exp_cpl[3] = 0; exp_phase[3] = 13;
    exp_eip[4] = SYM_R0_NEG_RESUME;        exp_esp[4] = 32'h0003_8000; exp_efl[4] = 32'h202; exp_cpl[4] = 0; exp_phase[4] = 14;
    exp_eip[5] = SYM_R3_E8_CALLEE;         exp_esp[5] = 32'h0002_FFFC; exp_efl[5] = 32'h3202; exp_cpl[5] = 3; exp_phase[5] = 20;
    exp_eip[6] = SYM_R3_FFREG_CALLEE;      exp_esp[6] = 32'h0002_FFFC; exp_efl[6] = 32'h3246; exp_cpl[6] = 3; exp_phase[6] = 21;
    exp_eip[7] = SYM_R3_FFMEM_CALLEE;      exp_esp[7] = 32'h0002_FFFC; exp_efl[7] = 32'h3246; exp_cpl[7] = 3; exp_phase[7] = 22;
    exp_eip[8] = SYM_R3_C3_TARGET;         exp_esp[8] = 32'h0003_0004; exp_efl[8] = 32'h3246; exp_cpl[8] = 3; exp_phase[8] = 23;
    exp_eip[9] = SYM_R3_C210_TARGET;       exp_esp[9] = 32'h0003_0014; exp_efl[9] = 32'h3246; exp_cpl[9] = 3; exp_phase[9] = 24;
    exp_eip[10] = SYM_R3_C2100_TARGET;     exp_esp[10] = 32'h0003_0104; exp_efl[10] = 32'h3246; exp_cpl[10] = 3; exp_phase[10] = 25;
    exp_eip[11] = SYM_PRE_E8_CALL_INSTR;   exp_esp[11] = 32'h0003_0000; exp_efl[11] = 32'h3246; exp_cpl[11] = 3; exp_phase[11] = 26;
    exp_eip[12] = SYM_PRE_C3_RET_INSTR;    exp_esp[12] = 32'h0003_0000; exp_efl[12] = 32'h3246; exp_cpl[12] = 3; exp_phase[12] = 27;
    exp_eip[13] = SYM_R3_NEG_RESUME;       exp_esp[13] = 32'h0002_F000; exp_efl[13] = 32'h3202; exp_cpl[13] = 3; exp_phase[13] = 30;

    for (i = 0; i < PROG_WORDS; i = i + 1) image[i] = 32'd0;
    $readmemh("build/s4a5_callret.hex", image);

    // Accepted reset stub at FFFFFFF0: cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax; jmp far 0000:0000.
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0000);
    for (i = 0; i < PROG_WORDS; i = i + 1) boot_word(i * 4, image[i]);
    for (i = 0; i < MAX_TUNE; i = i + 1)
      boot_word(TUNE_BASE + i * 4, {16'd0, tune[i]});

    @(negedge clk);
    rst_n = 1'b1;
    timeout_cycles = 0;
    while (((halted !== 1'b1) || (dut.u_core.state_q == ST_EXC) ||
            (dut.u_core.state_q == ST_INTR)) && (timeout_cycles < MAX_CYCLES)) begin
      @(posedge clk); #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (halted !== 1'b1) begin
      $display("S4A5_DIAG TIMEOUT cyc=%0d core_state=%0d pc=0x%08x efl=0x%08x cpl=%0d ack=%0d rx=%0d ram_irq=%0d ram_eoi=%0d phase=%0d done=%0d gp=%0d",
               cyc, dut.u_core.state_q, dut.u_core.pc_q, dut.u_core.eflags_q, dut.u_core.cpl_q,
               ack_total, rx_count, ram_dword(V_IRQ_COUNT), ram_dword(V_EOI_COUNT),
               ram_dword(V_PHASE), ram_dword(V_DONE), ram_dword(V_GOT_GP));
      $display("RESULT FAIL: S4a5 timeout");
      $fatal(1);
    end
    repeat (40) @(posedge clk);
    #1;
    dbg_reg = DBG_EAX; #1;

    // ---------------- raw diagnostics ----------------
    $display("S4A5_STATE cycles=%0d traces=%0d user_traces=%0d hlt_commits=%0d hlt_before_done=%0d exc=%0d ack=%0d vec20=%0d other=%0d noint=%0d badpulse=%0d maxrun=%0d ack_if0=%0d",
             timeout_cycles, tr_count, user_tr_count, hlt_commits, hlt_before_done,
             exc_count, ack_total, ack_vec20, ack_other, ack_no_int, ack_bad_pulse,
             ack_max_run, ack_while_if0);
    $display("S4A5_POWER sleep_cycles=%0d halt_cycles=%0d exc_state_cycles=%0d intr_state_cycles=%0d pending_if0_cycles=%0d pending_if0_commits=%0d pit_rises=%0d irr_rises=%0d",
             sleep_cycles, halt_cycles, exc_state_cycles, intr_state_cycles,
             pending_if0_cycles, pending_if0_commits, pit_rise_count, irr_rise_count);
    $display("S4A5_RAM irq_count=%0d eoi_count=%0d got_gp=%0d done=%0d phase=%0d if1_iters=%0d if1_irq=%0d if1_post=%0d",
             ram_dword(V_IRQ_COUNT), ram_dword(V_EOI_COUNT), ram_dword(V_GOT_GP),
             ram_dword(V_DONE), ram_dword(V_PHASE), ram_dword(V_IF1_ITERS),
             ram_dword(V_IF1_IRQ), ram_dword(M_IF1_POST));
    $display("S4A5_DBG IDT020=%08x/%08x IDT00D=%08x/%08x GDT08=%08x/%08x GDT10=%08x/%08x",
             ram_dword(32'h0000_D100), ram_dword(32'h0000_D104),
             ram_dword(32'h0000_D068), ram_dword(32'h0000_D06C),
             ram_dword(32'h0000_C008), ram_dword(32'h0000_C00C),
             ram_dword(32'h0000_C010), ram_dword(32'h0000_C014));
    for (k = 0; k < NREC; k = k + 1) begin
      $display("REC_SUM r=%0d eip=0x%08x cs=0x%04x efl=0x%08x esp=0x%08x ss=0x%04x live=0x%08x entry=0x%08x ebp=0x%08x kind=%0d isrpre=0x%02x irrpre=0x%02x isrpost=0x%02x irrpost=0x%02x ds=0x%04x es=0x%04x mark_ptr=0x%08x mark_val=0x%08x oldeoi=%0d phase=%0d snap=%08x/%08x/%08x/%08x",
               k, rec(k,F_EIP), rec(k,F_CS), rec(k,F_EFL), rec(k,F_PRE_ESP), rec(k,F_SAVED_SS),
               rec(k,F_LIVE_EFL), rec(k,F_ENTRY_ESP), rec(k,F_EBP), rec(k,F_KIND),
               rec(k,F_ISR_PRE), rec(k,F_IRR_PRE), rec(k,F_ISR_POST), rec(k,F_IRR_POST),
               rec(k,F_DS), rec(k,F_ES), rec(k,F_MARK_PTR), rec(k,F_MARK_VAL),
               rec(k,F_OLD_EOI), rec(k,F_PHASE), rec(k,F_SNAP0), rec(k,F_SNAP1),
               rec(k,F_SNAP2), rec(k,F_SNAP3));
    end
    for (k = 1; k <= 17; k = k + 1) begin
      $display("ACK_SUM ack=%0d @%0d vec=0x%02x cpl=%0d efl=0x%08x pc=0x%08x pit_rise=%0d irr_rise=%0d pit_cnt=%0d irr_cnt=%0d commits_since_irr=%0d pend_if0_cyc=%0d last_tr=0x%08x@%0d w_start=%0d w_retire=%0d",
               k, ack_cyc[k], ack_vec[k], ack_cpl[k], ack_efl[k], ack_pc[k],
               ack_pit_rise[k], ack_irr_rise[k], ack_pit_count[k], ack_irr_count[k],
               ack_commits_since_irr[k], ack_pending_if0_cycles[k], ack_last_tr_eip[k],
               ack_last_tr_cyc[k], ack_w_start[k], ack_w_retire[k]);
    end
    for (w = 0; w < NWATCH; w = w + 1)
      $display("WATCH_SUM w=%0d %s start=@%0d retire=@%0d start_cnt=%0d retire_cnt=%0d instr=0x%02x",
               w, watch_name(w), w_start_cyc[w], w_retire_cyc[w], w_start_count[w],
               w_retire_count[w], w_retire_instr[w]);
    $display("GUEST_MARKERS IF1_ITERS=%0d IF1_IRQ=%0d IF1_POST=%0d",
             ram_dword(V_IF1_ITERS), ram_dword(V_IF1_IRQ), ram_dword(M_IF1_POST));
    $display("GUEST_MARKERS A9A=%0d/%0d/%0d/%0d/%0d/%0d/%0d/%0d CB=%0d/%0d/%0d/%0d CA10=%0d/%0d/%0d/%0d CA100=%0d/%0d/%0d/%0d",
             ram_dword(M_9A_CALLEE), ram_dword(M_9A_RET), ram_dword(M_9A_OBS_ESP),
             ram_dword(M_9A_SLOT0), ram_dword(M_9A_SLOT1), ram_dword(M_9A_SLOT2),
             ram_dword(M_9A_OBS_CS), ram_dword(M_9A_AFTER_ESP),
             ram_dword(M_CB_INNER), ram_dword(M_CB_INNER_ESP), ram_dword(M_CB_OUTER), ram_dword(M_CB_OUTER_ESP),
             ram_dword(M_CA10_INNER), ram_dword(M_CA10_INNER_ESP), ram_dword(M_CA10_OUTER), ram_dword(M_CA10_OUTER_ESP),
             ram_dword(M_CA100_INNER), ram_dword(M_CA100_INNER_ESP), ram_dword(M_CA100_OUTER), ram_dword(M_CA100_OUTER_ESP));
    $display("GUEST_MARKERS E8=%0d/%0d/%0d/%0d/%0d/%0d FFR=%0d/%0d/%0d/%0d/%0d/%0d FFM=%0d/%0d/%0d/%0d/%0d/%0d",
             ram_dword(M_E8_CALLEE), ram_dword(M_E8_RET), ram_dword(M_E8_OBS_ESP),
             ram_dword(M_E8_SLOT0), ram_dword(M_E8_SLOT1), ram_dword(M_E8_AFTER_ESP),
             ram_dword(M_FFR_CALLEE), ram_dword(M_FFR_RET), ram_dword(M_FFR_OBS_ESP),
             ram_dword(M_FFR_SLOT0), ram_dword(M_FFR_SLOT1), ram_dword(M_FFR_AFTER_ESP),
             ram_dword(M_FFM_CALLEE), ram_dword(M_FFM_RET), ram_dword(M_FFM_OBS_ESP),
             ram_dword(M_FFM_SLOT0), ram_dword(M_FFM_SLOT1), ram_dword(M_FFM_AFTER_ESP));
    $display("GUEST_MARKERS C3=%0d/%0d/%0d/%0d C210=%0d/%0d/%0d/%0d/%0d/%0d C2100=%0d/%0d/%0d/%0d/%0d/%0d",
             ram_dword(M_C3_RET), ram_dword(M_C3_OBS_ESP), ram_dword(M_C3_SLOT0), ram_dword(M_C3_SLOT1),
             ram_dword(M_C210_RET), ram_dword(M_C210_OBS_ESP), ram_dword(M_C210_SKIP0),
             ram_dword(M_C210_SKIP1), ram_dword(M_C210_SKIP3), ram_dword(M_C210_FRAME),
             ram_dword(M_C2100_RET), ram_dword(M_C2100_OBS_ESP), ram_dword(M_C2100_SKIP0),
             ram_dword(M_C2100_MID), ram_dword(M_C2100_LAST), ram_dword(M_C2100_FRAME));
    $display("GUEST_MARKERS PRE_E8=%0d/%0d/%0d/%0d/%0d/%0d PRE_C3=%0d/%0d/%0d/%0d",
             ram_dword(M_PRE_E8_CALLEE), ram_dword(M_PRE_E8_RET), ram_dword(M_PRE_E8_OBS_ESP),
             ram_dword(M_PRE_E8_SLOT0), ram_dword(M_PRE_E8_SLOT1), ram_dword(M_PRE_E8_AFTER_ESP),
             ram_dword(M_PRE_C3_RET), ram_dword(M_PRE_C3_OBS_ESP), ram_dword(M_PRE_C3_SLOT0),
             ram_dword(M_PRE_C3_POPPED));
    $display("GUEST_NEG0 before_irq=%0d before_eoi=%0d irr_still=%0d isr=0x%02x post_irq=%0d post_eoi=%0d callee=%0d callee_esp=0x%08x slot0=0x%08x slot1=0x%08x post=%0d obs_esp=0x%08x",
             ram_dword(M_NEG0_IRQ_BEFORE), ram_dword(M_NEG0_EOI_BEFORE), ram_dword(M_NEG0_IRR_STILL),
             ram_dword(M_NEG0_ISR), ram_dword(M_NEG0_POST_IRQ), ram_dword(M_NEG0_POST_EOI),
             ram_dword(M_NEG0_CALLEE), ram_dword(M_NEG0_CALLEE_ESP), ram_dword(M_NEG0_SLOT0),
             ram_dword(M_NEG0_SLOT1), ram_dword(M_NEG0_POST), ram_dword(M_NEG0_OBS_ESP));
    $display("GUEST_NEG3 before_irq=%0d before_eoi=%0d irr_still=%0d isr=0x%02x post_irq=%0d post_eoi=%0d callee=%0d callee_esp=0x%08x slot0=0x%08x slot1=0x%08x call_ret=%0d c2_ret=%0d c2_obs_esp=0x%08x c2_skip=0x%08x resume=%0d",
             ram_dword(M_NEG3_IRQ_BEFORE), ram_dword(M_NEG3_EOI_BEFORE), ram_dword(M_NEG3_IRR_STILL),
             ram_dword(M_NEG3_ISR), ram_dword(M_NEG3_POST_IRQ), ram_dword(M_NEG3_POST_EOI),
             ram_dword(M_NEG3_CALLEE), ram_dword(M_NEG3_CALLEE_ESP), ram_dword(M_NEG3_CALLEE_SLOT0),
             ram_dword(M_NEG3_CALLEE_SLOT1), ram_dword(M_NEG3_CALL_RET), ram_dword(M_NEG3_C2_RET),
             ram_dword(M_NEG3_C2_OBS_ESP), ram_dword(M_NEG3_C2_SKIP), ram_dword(M_NEG3_RESUME));
    $display("UART_DECODED_BEGIN count=%0d frame_err=%0d overrun=%0d", rx_count, frame_err, rx_overrun);
    for (ri = 0; ri < rx_count; ri = ri + 1) $write("%c", rx_buf[ri]);
    $display("UART_DECODED_END");

    if ($test$plusargs("DIAG_ONLY")) begin
      $display("DIAG_ONLY: no checks executed");
      $finish;
    end

    // ---------------- global architectural checks ----------------
    check(halted === 1'b1, "top-level halted_o asserted at final HLT");
    expect_eq(ram_dword(V_DONE), 32'd1, "V_DONE=1 set after UART TEMT");
    expect_eq(ram_dword(V_GOT_GP), 32'd0, "no unexpected #GP");
    expect_eq(ram_dword(V_PHASE), 32'd40, "final guest phase=40");
    expect_eq(ram_dword(V_IRQ_COUNT), 32'd14, "guest normal handler entries=14");
    expect_eq(ram_dword(V_EOI_COUNT), 32'd14, "guest EOI count=14");
    expect_eq(ram_dword(V_IF1_ITERS), 32'd300, "IF1/no-PIT spin completed 300 increments");
    expect_eq(ram_dword(V_IF1_IRQ), 32'd0, "IF1/no-PIT observed IRQ count=0");
    expect_eq(ram_dword(M_IF1_POST), 32'd0, "IF1/no-PIT post IRQ count=0");
    expect_le(sleep_cycles, 0, "SLEEP state never entered");
    expect_eq(hlt_commits, 1, "exactly one HLT retirement (final shutdown)");
    expect_eq(hlt_before_done, 0, "no HLT retired before V_DONE");
    expect_eq(exc_count, 0, "zero exception traces");
    expect_eq(ack_total, 14, "exactly 14 PIC/CPU accepts");
    expect_eq(ack_vec20, 14, "all accepts vector 0x20");
    expect_eq(ack_other, 0, "no other vectors");
    expect_eq(ack_no_int, 0, "every ACK preceded by pic_int");
    expect_eq(ack_bad_pulse, 0, "no multi-cycle ACK pulse");
    expect_le(ack_max_run, 1, "ACK high run never longer than one cycle");
    expect_eq(ack_while_if0, 0, "no ACK while architectural IF=0");
    expect_eq(pit_rise_count, 14, "14 real PIT mode-0 one-shot rising edges");
    expect_eq(irr_rise_count, 14, "14 real master PIC IRR0 rising edges");
    expect_le(frame_err, 0, "UART external RX frame errors = 0");
    expect_le(rx_overrun, 0, "UART RX buffer no overflow");

    // ---------------- per-delivery checks ----------------
    for (k = 0; k < NACT; k = k + 1) begin
      ackno = k + 1;
      got = rec(k, F_EIP);
      expect_eq(got, exp_eip[k], $sformatf("rec%0d saved EIP", k));
      expect_eq(ack_pc[ackno], exp_eip[k], $sformatf("rec%0d external ACK pc_q=expected saved EIP", k));
      expect_eq(rec(k, F_CS), (k <= 3) ? 32'h40 : ((k == 4) ? 32'h08 : 32'h1B), $sformatf("rec%0d saved CS", k));
      expect_eq(rec(k, F_EFL), exp_efl[k], $sformatf("rec%0d saved EFLAGS", k));
      expect_eq(rec(k, F_PRE_ESP), exp_esp[k], $sformatf("rec%0d pre-interrupt/saved ESP", k));
      expect_eq(rec(k, F_SAVED_SS), (k <= 4) ? 32'h10 : 32'h23, $sformatf("rec%0d saved SS", k));
      expect_eq(rec(k, F_KIND), (k <= 4) ? 32'd0 : 32'd1, $sformatf("rec%0d frame kind same/cross", k));
      expect_eq(rec(k, F_LIVE_EFL) & 32'h200, 32'd0, $sformatf("rec%0d handler live EFLAGS.IF=0", k));
      expect_eq(rec(k, F_LIVE_EFL), exp_efl[k] & ~32'h0000_0200, $sformatf("rec%0d handler live EFLAGS = saved flags with IF cleared", k));
      if (k <= 4) begin
        expect_eq(rec(k, F_ENTRY_ESP), exp_esp[k] - 32'd12, $sformatf("rec%0d ring0 hardware entry ESP", k));
      end else begin
        expect_eq(rec(k, F_ENTRY_ESP), KERNEL_ENTRY_R3, $sformatf("rec%0d ring3 TSS kernel entry ESP", k));
      end
      expect_eq(rec(k, F_EBP), rec(k, F_ENTRY_ESP) - 32'd32, $sformatf("rec%0d EBP after PUSHAD", k));
      expect_eq(rec(k, F_ISR_PRE), 32'h01, $sformatf("rec%0d PIC ISR pre-EOI only IRQ0", k));
      expect_eq(rec(k, F_IRR_PRE), 32'h00, $sformatf("rec%0d PIC IRR pre-EOI clear", k));
      expect_eq(rec(k, F_ISR_POST), 32'h00, $sformatf("rec%0d PIC ISR post-EOI clear", k));
      expect_eq(rec(k, F_IRR_POST), 32'h00, $sformatf("rec%0d PIC IRR post-EOI clear", k));
      expect_eq(rec(k, F_DS), 32'h10, $sformatf("rec%0d handler DS preserved kernel flat", k));
      expect_eq(rec(k, F_ES), 32'h10, $sformatf("rec%0d handler ES preserved kernel flat", k));
      expect_eq(rec(k, F_OLD_EOI), k, $sformatf("rec%0d old EOI count equals index", k));
      expect_eq(rec(k, F_PHASE), exp_phase[k], $sformatf("rec%0d guest phase", k));
      expect_eq(rec(k, F_MARK_PTR), exp_mark_ptr(k), $sformatf("rec%0d snapshot marker pointer", k));
      if (k == 4 || k == 13)
        expect_eq(rec(k, F_MARK_VAL), 32'd1, $sformatf("rec%0d cleanup marker already incremented at entry", k));
      else
        expect_eq(rec(k, F_MARK_VAL), 32'd0, $sformatf("rec%0d target/callee first marker still 0 at handler entry", k));
      expect_eq(ack_vec[ackno], 32'h20, $sformatf("ack%0d vector 0x20", ackno));
      expect_eq(ack_cpl[ackno], exp_cpl[k], $sformatf("ack%0d interrupted CPL", ackno));
      expect_eq(ack_efl[ackno], exp_efl[k], $sformatf("ack%0d core EFLAGS at accept", ackno));
      expect_eq(ack_picint[ackno], 1, $sformatf("ack%0d pic_int high", ackno));
      expect_eq(ack_isr[ackno], 0, $sformatf("ack%0d master ISR bit0 clear before accept", ackno));
      expect_eq(ack_pit_count[ackno], ackno, $sformatf("ack%0d PIT rise ordinal", ackno));
      expect_eq(ack_irr_count[ackno], ackno, $sformatf("ack%0d IRR0 rise ordinal", ackno));
      check(ack_pit_rise[ackno] >= 0 && ack_pit_rise[ackno] < ack_irr_rise[ackno],
            $sformatf("ack%0d PIT OUT rise strictly precedes PIC IRR0 rise", ackno));
    end

    // ---------------- strict internal-hit checks ----------------
    // record -> watch index
    // rec0->w0, rec1->w1, rec2->w2, rec3->w3, rec5->w4, rec6->w5,
    // rec7->w6, rec8->w7, rec9->w8, rec10->w9.
    for (k = 0; k < NACT; k = k + 1) begin
      ackno = k + 1;
      if (k != 4 && k != 11 && k != 12 && k != 13) begin
        wi = ack_watch_index(ackno);
        check(wi >= 0, $sformatf("rec%0d has watch mapping", k));
        expect_eq(w_start_count[wi], 1, $sformatf("rec%0d target started exactly once", k));
        expect_eq(w_retire_count[wi], 1, $sformatf("rec%0d target retired exactly once", k));
        check(ack_w_start[ackno] == 1, $sformatf("rec%0d target already started when IRQ accepted", k));
        check(ack_w_retire[ackno] == 1, $sformatf("rec%0d target already retired when IRQ accepted", k));
        check(w_start_cyc[wi] < ack_pit_rise[ackno],
              $sformatf("rec%0d STRICT: target_start(@%0d) < PIT_OUT_rise(@%0d)", k, w_start_cyc[wi], ack_pit_rise[ackno]));
        check(ack_pit_rise[ackno] < w_retire_cyc[wi],
              $sformatf("rec%0d STRICT: PIT_OUT_rise(@%0d) < target_retire(@%0d)", k, ack_pit_rise[ackno], w_retire_cyc[wi]));
        check(ack_irr_rise[ackno] < w_retire_cyc[wi],
              $sformatf("rec%0d STRICT: PIC_IRR0_rise(@%0d) < target_retire(@%0d)", k, ack_irr_rise[ackno], w_retire_cyc[wi]));
        check(ack_cyc[ackno] > w_retire_cyc[wi],
              $sformatf("rec%0d ACK(@%0d) strictly after target retire(@%0d)", k, ack_cyc[ackno], w_retire_cyc[wi]));
        expect_eq(ack_commits_since_irr[ackno], 1, $sformatf("rec%0d only the target itself retires after IRR rise before ACK", k));
        expect_eq(ack_last_tr_eip[ackno], exp_last_tr(k), $sformatf("rec%0d last retirement is the target CALL/RET itself", k));
      end
    end

    // ---------------- pre-instruction boundary controls (rec11/rec12) ----------------
    // rec11: MOV at w12, CALL at w10. rec12: MOV at w13, RET at w11.
    for (k = 0; k < 2; k = k + 1) begin
      ackno = 12 + k;
      wi = (k == 0) ? 12 : 13;
      w  = (k == 0) ? 10 : 11;
      check(w_start_count[wi] == 1 && w_retire_count[wi] == 1,
            $sformatf("pre-boundary rec%0d preceding MOV executed once", k + 11));
      check(w_start_cyc[wi] < ack_pit_rise[ackno] && ack_pit_rise[ackno] < ack_irr_rise[ackno] && ack_irr_rise[ackno] < w_retire_cyc[wi],
            $sformatf("pre-boundary rec%0d STRICT: MOV_start(@%0d) < PIT_rise(@%0d) < IRR0_rise(@%0d) < MOV_retire(@%0d)",
                      k + 11, w_start_cyc[wi], ack_pit_rise[ackno], ack_irr_rise[ackno], w_retire_cyc[wi]));
      check(ack_w_start[ackno] == 0, $sformatf("pre-boundary rec%0d target NOT started at ACK", k + 11));
      check(ack_w_retire[ackno] == 0, $sformatf("pre-boundary rec%0d target NOT retired at ACK", k + 11));
      expect_eq(ack_last_tr_eip[ackno], (k == 0) ? MOV_PRE_E8 : MOV_PRE_C3,
                $sformatf("pre-boundary rec%0d last committed instruction before ACK is preceding MOV", k + 11));
      check(ack_cyc[ackno] > w_retire_cyc[wi], $sformatf("pre-boundary rec%0d ACK after MOV retired", k + 11));
      check(ack_cyc[ackno] > ack_irr_rise[ackno], $sformatf("pre-boundary rec%0d ACK after IRR rise", k + 11));
      expect_eq(w_start_count[w], 1, $sformatf("pre-boundary rec%0d CALL/RET executed exactly once after handler return", k + 11));
      expect_eq(w_retire_count[w], 1, $sformatf("pre-boundary rec%0d CALL/RET retired exactly once", k + 11));
      check(w_start_cyc[w] > ack_cyc[ackno], $sformatf("pre-boundary rec%0d target starts only after handler return", k + 11));
    end
    expect_eq(ram_dword(M_PRE_E8_CALLEE), 1, "pre-boundary CALL:E8 callee executed once after return");
    expect_eq(ram_dword(M_PRE_E8_RET), 1, "pre-boundary CALL:E8 caller-after executed once");
    expect_eq(ram_dword(M_PRE_E8_CALLEE), 1, "pre-boundary CALL:E8 callee marker incremented");
    expect_eq(ram_dword(M_PRE_E8_RET), 1, "pre-boundary CALL:E8 after-call marker incremented");
    expect_eq(ram_dword(M_PRE_E8_OBS_ESP), 32'h0002_FFFC, "pre-boundary CALL:E8 callee observed ESP=old-4");
    expect_eq(ram_dword(M_PRE_E8_SLOT0), SYM_PRE_E8_AFTER_CALL, "pre-boundary CALL:E8 [esp]=return address");
    expect_eq(ram_dword(M_PRE_E8_SLOT1), OLD_TOP, "pre-boundary CALL:E8 [esp+4]=OLD_TOP sentinel");
    expect_eq(ram_dword(M_PRE_E8_AFTER_ESP), 32'h0003_0000, "pre-boundary CALL:E8 ESP restored after RET");
    expect_eq(ram_dword(M_PRE_C3_RET), 1, "pre-boundary RET:C3 target executed once after return");

    // ---------------- fixed stack layouts and one-shot marker evidence ----------------
    // Ring0 far CALL/RETF: same-privilege frames on the current R0 stack.
    expect_eq(ram_dword(M_9A_CALLEE), 1, "far CALL 9A: callee first marker exactly once");
    expect_eq(ram_dword(M_9A_RET), 1, "far CALL 9A: caller-after marker exactly once");
    expect_eq(ram_dword(M_9A_OBS_ESP), 32'h0003_7FF8, "far CALL 9A: callee ESP=old-8");
    expect_eq(ram_dword(M_9A_SLOT0), SYM_R0_9A_AFTER_CALL, "far CALL 9A: [esp]=zero-extended offset32");
    expect_eq(ram_dword(M_9A_SLOT1), 32'h0000_0008, "far CALL 9A: [esp+4]=zero-extended pushed old CS selector 0x08");
    expect_eq(ram_dword(M_9A_SLOT2), OLD_TOP, "far CALL 9A: [esp+8]=OLD_TOP original");
    expect_eq(ram_dword(M_9A_OBS_CS), 32'h0000_0040, "far CALL 9A: CS cache loaded with 0x40");
    expect_eq(ram_dword(M_9A_AFTER_ESP), 32'h0003_8000, "far RETF: ESP restored to old after CB");
    expect_eq(ram_dword(M_CB_INNER), 1, "far RETF CB: inner caller-after once");
    expect_eq(ram_dword(M_CB_INNER_ESP), 32'h0003_7FF8, "far RETF CB: inner after RETF ESP=old_stuff-4");
    expect_eq(ram_dword(M_CB_OUTER), 1, "far RETF CB: outer caller-after once");
    expect_eq(ram_dword(M_CB_OUTER_ESP), 32'h0003_8000, "far RETF CB: outer ESP=old_top");
    expect_eq(ram_dword(M_CA10_INNER), 1, "far RETF CA 10: inner caller-after once");
    expect_eq(ram_dword(M_CA10_INNER_ESP), 32'h0003_7FF8, "far RETF CA 10: inner ESP=old_stuff-4 before imm16");
    expect_eq(ram_dword(M_CA10_OUTER), 1, "far RETF CA 10: outer caller-after once");
    expect_eq(ram_dword(M_CA10_OUTER_ESP), 32'h0003_8000, "far RETF CA 10: imm16 added 0x10 to ESP");
    expect_eq(ram_dword(M_CA100_INNER), 1, "far RETF CA 100: inner caller-after once");
    expect_eq(ram_dword(M_CA100_INNER_ESP), 32'h0003_7FF8, "far RETF CA 100: inner ESP=old_stuff-4 before imm16");
    expect_eq(ram_dword(M_CA100_OUTER), 1, "far RETF CA 100: outer caller-after once");
    expect_eq(ram_dword(M_CA100_OUTER_ESP), 32'h0003_8000, "far RETF CA 100: imm16 zero-extended add 0x100 to ESP");
    // Far-family descriptor scope: only flat base=0 D=1 present DPL0 nonconforming 32-bit code/data.
    expect_eq(ram_dword(32'h0000_C00C), 32'h00CF_9A00, "GDT selector 0x08: base0 G=1 D=1 present DPL0 code nonconforming");
    expect_eq(ram_dword(32'h0000_C014), 32'h00CF_9200, "GDT selector 0x10: base0 G=1 D=1 present DPL0 writable data");
    expect_eq(ram_dword(32'h0000_C040), 32'h0000_FFFF, "GDT selector 0x40: base0 limit FFFF, present DPL0 D=1 code nonconforming");
    expect_eq(ram_dword(32'h0000_C044), 32'h00CF_9A00, "GDT selector 0x40: granularity/DB/present/DPL/type bits as flat 32-bit ring0 code");
    // Ring3 near CALL/RET: four-byte return slot at old ESP-4, sentinel at old ESP.
    expect_eq(ram_dword(M_E8_CALLEE), 1, "near CALL E8: callee marker once");
    expect_eq(ram_dword(M_E8_RET), 1, "near CALL E8: caller-after marker once");
    expect_eq(ram_dword(M_E8_OBS_ESP), 32'h0002_FFFC, "near CALL E8: callee ESP=old-4");
    expect_eq(ram_dword(M_E8_SLOT0), SYM_R3_E8_AFTER_CALL, "near CALL E8: [esp]=return EIP");
    expect_eq(ram_dword(M_E8_SLOT1), OLD_TOP, "near CALL E8: [esp+4]=OLD_TOP preserved");
    expect_eq(ram_dword(M_E8_AFTER_ESP), 32'h0003_0000, "near RET E8: ESP restored");
    expect_eq(ram_dword(M_FFR_CALLEE), 1, "near FF /2 reg: callee marker once");
    expect_eq(ram_dword(M_FFR_RET), 1, "near FF /2 reg: caller-after marker once");
    expect_eq(ram_dword(M_FFR_OBS_ESP), 32'h0002_FFFC, "near FF /2 reg: callee ESP=old-4");
    expect_eq(ram_dword(M_FFR_SLOT0), SYM_R3_FFREG_AFTER_CALL, "near FF /2 reg: [esp]=return EIP");
    expect_eq(ram_dword(M_FFR_SLOT1), OLD_TOP, "near FF /2 reg: [esp+4]=OLD_TOP preserved");
    expect_eq(ram_dword(M_FFR_AFTER_ESP), 32'h0003_0000, "near FF /2 reg RET: ESP restored");
    expect_eq(ram_dword(M_FFM_CALLEE), 1, "near FF /2 mem: callee marker once");
    expect_eq(ram_dword(M_FFM_RET), 1, "near FF /2 mem: caller-after marker once");
    expect_eq(ram_dword(M_FFM_OBS_ESP), 32'h0002_FFFC, "near FF /2 mem: callee ESP=old-4");
    expect_eq(ram_dword(M_FFM_SLOT0), SYM_R3_FFMEM_AFTER_CALL, "near FF /2 mem: [esp]=return EIP");
    expect_eq(ram_dword(M_FFM_SLOT1), OLD_TOP, "near FF /2 mem: [esp+4]=OLD_TOP preserved");
    expect_eq(ram_dword(M_FFM_AFTER_ESP), 32'h0003_0000, "near FF /2 mem RET: ESP restored");
    expect_eq(ram_dword(M_C3_RET), 1, "near RET C3: target executed once");
    expect_eq(ram_dword(M_C3_OBS_ESP), 32'h0003_0004, "near RET C3: ESP=old+4");
    expect_eq(ram_dword(M_C3_SLOT0), SYM_R3_C3_TARGET, "near RET C3: popped return EIP was target");
    expect_eq(ram_dword(M_C3_SLOT1), 32'hA5A5_C3C3, "near RET C3: [old+4] sentinel untouched");
    expect_eq(ram_dword(M_C210_RET), 1, "near RET C2 0010: target executed once");
    expect_eq(ram_dword(M_C210_OBS_ESP), 32'h0003_0014, "near RET C2 0010: ESP=old+4+0x10");
    expect_eq(ram_dword(M_C210_SKIP0), 32'h1010_1010, "near RET C2 0010: skipped dword [old+4] untouched");
    expect_eq(ram_dword(M_C210_SKIP1), 32'h2020_2020, "near RET C2 0010: skipped dword [old+8] untouched");
    expect_eq(ram_dword(M_C210_SKIP3), 32'h4040_4040, "near RET C2 0010: skipped dword [old+16] untouched");
    expect_eq(ram_dword(M_C210_FRAME), SYM_R3_C210_TARGET, "near RET C2 0010: return slot held target EIP");
    expect_eq(ram_dword(M_C2100_RET), 1, "near RET C2 0100: target executed once");
    expect_eq(ram_dword(M_C2100_OBS_ESP), 32'h0003_0104, "near RET C2 0100: ESP=old+4+0x100");
    expect_eq(ram_dword(M_C2100_SKIP0), 32'h1111_1111, "near RET C2 0100: skipped dword [old+4] untouched");
    expect_eq(ram_dword(M_C2100_MID), 32'h8484_8484, "near RET C2 0100: skipped dword [old+0x84] untouched");
    expect_eq(ram_dword(M_C2100_LAST), 32'hCAFE_BABE, "near RET C2 0100: dword [old+0x100] untouched");
    expect_eq(ram_dword(M_C2100_FRAME), SYM_R3_C2100_TARGET, "near RET C2 0100: return slot held target EIP");
    expect_eq(ram_dword(M_PRE_C3_OBS_ESP), 32'h0003_0004, "pre-boundary RET C3: target ESP=old+4");
    expect_eq(ram_dword(M_PRE_C3_POPPED), SYM_PRE_C3_TARGET, "pre-boundary RET C3: [old ESP] still held return target");
    expect_eq(ram_dword(M_PRE_C3_SLOT0), 32'hA5A5_C3C4, "pre-boundary RET C3: [old+4] sentinel untouched");

    // ---------------- negative controls: pending while IF=0, zero delivery ----------------
    expect_eq(ram_dword(M_NEG0_IRQ_BEFORE), 4, "NEG0: guest IRQ count still 4 with IRR pending and IF0");
    expect_eq(ram_dword(M_NEG0_EOI_BEFORE), 4, "NEG0: guest EOI count still 4 before far CALL/RETF");
    expect_eq(ram_dword(M_NEG0_IRR_STILL), 1, "NEG0: guest reads master IRR0 still set after far CALL/RETF");
    expect_eq(ram_dword(M_NEG0_ISR), 0, "NEG0: guest reads master ISR0 clear before in-service");
    expect_eq(ram_dword(M_NEG0_POST_IRQ), 4, "NEG0: no IRQ delivered through far CALL/RETF retirement");
    expect_eq(ram_dword(M_NEG0_POST_EOI), 4, "NEG0: no EOI issued through far CALL/RETF retirement");
    expect_eq(ram_dword(M_NEG0_CALLEE), 1, "NEG0: far callee completed once under pending IF0");
    expect_eq(ram_dword(M_NEG0_CALLEE_ESP), 32'h0003_7FF8, "NEG0: far callee ESP=old-8");
    expect_eq(ram_dword(M_NEG0_SLOT0), SYM_R0_NEG_AFTER_CALL, "NEG0: far callee saw return EIP slot");
    expect_eq(ram_dword(M_NEG0_SLOT1), 32'h0000_0008, "NEG0: far callee saw zero-extended CS=0x08");
    expect_eq(ram_dword(M_NEG0_POST), 1, "NEG0: after-RETF marker completed once");
    expect_eq(ram_dword(M_NEG0_OBS_ESP), 32'h0003_8000, "NEG0: ESP restored after far RETF");
    expect_eq(ram_dword(M_NEG3_IRQ_BEFORE), 13, "NEG3: guest IRQ count still 13 with IRR pending and IF0");
    expect_eq(ram_dword(M_NEG3_EOI_BEFORE), 13, "NEG3: guest EOI count still 13 before near CALL/RET");
    expect_eq(ram_dword(M_NEG3_IRR_STILL), 1, "NEG3: guest reads master IRR0 still set after CALL E8 and RET C2");
    expect_eq(ram_dword(M_NEG3_ISR), 0, "NEG3: guest reads master ISR0 clear before in-service");
    expect_eq(ram_dword(M_NEG3_POST_IRQ), 13, "NEG3: no IRQ delivered through near CALL/RET retirement");
    expect_eq(ram_dword(M_NEG3_POST_EOI), 13, "NEG3: no EOI issued through near CALL/RET retirement");
    expect_eq(ram_dword(M_NEG3_CALLEE), 1, "NEG3: near callee completed once under pending IF0");
    expect_eq(ram_dword(M_NEG3_CALLEE_ESP), 32'h0002_FFFC, "NEG3: near callee ESP=old-4");
    expect_eq(ram_dword(M_NEG3_CALLEE_SLOT0), SYM_R3_NEG_AFTER_CALL, "NEG3: near callee saw return EIP slot");
    expect_eq(ram_dword(M_NEG3_CALLEE_SLOT1), OLD_TOP, "NEG3: near callee saw OLD_TOP sentinel");
    expect_eq(ram_dword(M_NEG3_CALL_RET), 1, "NEG3: near CALL return target completed once under pending IF0");
    expect_eq(ram_dword(M_NEG3_C2_RET), 1, "NEG3: manual near RET C2 target completed once under pending IF0");
    expect_eq(ram_dword(M_NEG3_C2_OBS_ESP), 32'h0003_0014, "NEG3: manual RET C2 ESP=old+4+0x10");
    expect_eq(ram_dword(M_NEG3_C2_SKIP), 32'h1357_2468, "NEG3: manual RET C2 skipped dword untouched");
    expect_eq(ram_dword(M_NEG3_RESUME), 1, "NEG3: deferred STI cleanup returned and resumed once");
    check(ack_pending_if0_cycles[5] > 0, "NEG0: real IRR0 was pending while IF0 before first cleanup ACK5");
    check(ack_pending_if0_cycles[14] > ack_pending_if0_cycles[5], "NEG3: a separate real pending period occurred before cleanup ACK14");
    check(pending_if0_cycles >= 1000, "host: over a thousand cycles with IRR0 pending and IF=0");
    check(pending_if0_commits >= 80, "host: ordinary instructions retired while IRR0 pending and IF=0");
    expect_eq(ack_pending_if0_cycles[5], ack_pending_if0_cycles[6], "NEG0: pending counter frozen once handler cleared IRR0");
    expect_eq(ack_pending_if0_cycles[13], ack_pending_if0_cycles[5], "NEG0: no further IF0 pending cycles through cleanup ACK13");
    expect_eq(ack_commits_since_irr[5], 36, "NEG0: 36 normal instructions retired after edge before deferred STI accept");
    expect_eq(ack_commits_since_irr[14], 50, "NEG3: 50 normal instructions retired after edge before deferred STI accept");

    // ---------------- external UART TX pin evidence ----------------
    expect_le(frame_err, 0, "UART TX pin: zero framing errors over whole run");
    check(uart_has("S4A5_IF1_NOPIT_OK"), "UART tx: IF1/no-PIT control completed");
    check(uart_has("S4A5_R0_9A_OK"), "UART tx: far CALL 9A success line");
    check(uart_has("S4A5_R0_CB_OK"), "UART tx: far RETF CB success line");
    check(uart_has("S4A5_R0_CA10_OK"), "UART tx: far RETF CA 0010 success line");
    check(uart_has("S4A5_R0_CA100_OK"), "UART tx: far RETF CA 0100 success line");
    check(uart_has("S4A5_NEG0_OK"), "UART tx: ring0 IF0 pending negative completed");
    check(uart_has("S4A5_R3_E8_OK"), "UART tx: near CALL E8 success line");
    check(uart_has("S4A5_R3_FFREG_OK"), "UART tx: near CALL FF /2 reg success line");
    check(uart_has("S4A5_R3_FFMEM_OK"), "UART tx: near CALL FF /2 mem success line");
    check(uart_has("S4A5_R3_C3_OK"), "UART tx: near RET C3 success line");
    check(uart_has("S4A5_R3_C210_OK"), "UART tx: near RET C2 0010 success line");
    check(uart_has("S4A5_R3_C2100_OK"), "UART tx: near RET C2 0100 success line");
    check(uart_has("S4A5_PRE_E8_OK"), "UART tx: pre-instruction CALL E8 boundary success line");
    check(uart_has("S4A5_PRE_C3_OK"), "UART tx: pre-instruction RET C3 boundary success line");
    check(uart_has("S4A5_NEG3_OK"), "UART tx: ring3 IF0 pending negative completed");
    check(uart_has("S4A5_FINAL_IRQ_EOI 0000000E 0000000E"), "UART tx: final guest IRQ and EOI counts both 14");
    check(!uart_has("S4A5_UNEXPECTED_GP"), "UART tx: no unexpected #GP line");
    for (k = 0; k < NACT; k = k + 1) begin
      e = (k <= 3) ? 32'h0000_0040 : ((k == 4) ? 32'h0000_0008 : 32'h0000_001B);
      expstr = $sformatf("I%0d EIP=%08x CS=%08x EFL=%08x", k, exp_eip[k], e, exp_efl[k]);
      check(uart_has(expstr), $sformatf("UART tx: external IRQ report line %0d matches saved EIP/CS/EFLAGS", k));
    end

    $display("PHASE1_BASE_CHECKS_DONE pass=%0d fail=%0d", pass_count, fail_count);
    $display("S4A5_CHECKS_DONE pass=%0d fail=%0d rx_bytes=%0d", pass_count, fail_count, rx_count);
    if (fail_count == 0) $display("RESULT PASS");
    else $display("RESULT FAIL fail=%0d", fail_count);
    $finish;
  end
endmodule
