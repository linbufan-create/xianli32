// tb_xianli32_s4a2_priv.sv -- S4a2-B: CPL3 HLT precise #GP(0) (B1) and
// failed-#GP-delivery double-fault redirect (B2) on the real xianli32_soc
// with WAKEABLE_HLT=1. Top-level ports only for stimulus/observation of the
// core-visible behavior; RAM is inspected read-only for program bookkeeping.
// Plusargs: +TEST=B1|B2 +HEX=<path>. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_s4a2_priv;
  import xianli32_pkg::*;

  localparam int IMG_BYTES = 65536;
  localparam logic [31:0] PRELOAD_LO = 32'h0000_1000;
  localparam logic [31:0] PRELOAD_HI = 32'h0001_0000;
  localparam logic [31:0] USER_ESP = 32'h0007_8000;
  localparam logic [31:0] KERNEL_TOP = 32'h0009_0000;
  localparam logic [31:0] KERNEL_ENTRY = KERNEL_TOP - 24;
  localparam logic [31:0] U_EFLAGS_EXPECT = 32'h0000_3896; // 0x3002 | SF|OF|AF|PF
  localparam logic [31:0] SIG_B1_OK = 32'h0000_B1A5;
  localparam logic [31:0] SIG_B2_OK = 32'h0000_B2A5;
  localparam logic [31:0] SENT_EAX = 32'h1111_1111;
  localparam logic [31:0] SENT_EBX = 32'h2222_2222;
  localparam logic [31:0] SENT_ECX = 32'h3333_3333;
  localparam logic [31:0] SENT_EDX = 32'h4444_4444;
  localparam logic [31:0] SENT_ESI = 32'h5555_5555;
  localparam logic [31:0] SENT_EDI = 32'h6666_6666;
  localparam logic [31:0] SENT_EBP = 32'h7777_7777;
  localparam logic [31:0] POISON = 32'hDEAD_BEEF;

  // RAM variable offsets pinned by sim/tests/s4a2_priv.asm.
  localparam logic [31:0] V_COMPLETE        = 32'h0000_2000;
  localparam logic [31:0] V_FAIL_CODE       = 32'h0000_2004;
  localparam logic [31:0] V_GP_COUNT        = 32'h0000_2008;
  localparam logic [31:0] V_DF_COUNT        = 32'h0000_200C;
  localparam logic [31:0] V_INT80_COUNT     = 32'h0000_2010;
  localparam logic [31:0] V_INT80_SERVICE   = 32'h0000_2014;
  localparam logic [31:0] V_EXPECT_POST     = 32'h0000_2018;
  localparam logic [31:0] V_EXPECT_HLT      = 32'h0000_2020;
  localparam logic [31:0] V_USER_EFL        = 32'h0000_2024;
  localparam logic [31:0] V_USER_PRE        = 32'h0000_2028;
  localparam logic [31:0] V_USER_POST       = 32'h0000_202C;
  localparam logic [31:0] V_GP_ERR          = 32'h0000_2030;
  localparam logic [31:0] V_GP_EIP          = 32'h0000_2034;
  localparam logic [31:0] V_GP_CS           = 32'h0000_2038;
  localparam logic [31:0] V_GP_EFL          = 32'h0000_203C;
  localparam logic [31:0] V_GP_UESP         = 32'h0000_2040;
  localparam logic [31:0] V_GP_USS          = 32'h0000_2044;
  localparam logic [31:0] V_GP_HCS          = 32'h0000_2048;
  localparam logic [31:0] V_GP_HSS          = 32'h0000_204C;
  localparam logic [31:0] V_GP_HESP         = 32'h0000_2050;
  localparam logic [31:0] V_GP_PUSHAD_ESP   = 32'h0000_2054;
  localparam logic [31:0] V_GPR_EAX         = 32'h0000_2060;
  localparam logic [31:0] V_GPR_ECX         = 32'h0000_2064;
  localparam logic [31:0] V_GPR_EDX         = 32'h0000_2068;
  localparam logic [31:0] V_GPR_EBX         = 32'h0000_206C;
  localparam logic [31:0] V_GPR_EBP         = 32'h0000_2070;
  localparam logic [31:0] V_GPR_ESI         = 32'h0000_2074;
  localparam logic [31:0] V_GPR_EDI         = 32'h0000_2078;
  localparam logic [31:0] V_AFTER_EAX       = 32'h0000_2080;
  localparam logic [31:0] V_AFTER_EBX       = 32'h0000_2084;
  localparam logic [31:0] V_AFTER_ECX       = 32'h0000_2088;
  localparam logic [31:0] V_AFTER_EDX       = 32'h0000_208C;
  localparam logic [31:0] V_AFTER_ESI       = 32'h0000_2090;
  localparam logic [31:0] V_AFTER_EDI       = 32'h0000_2094;
  localparam logic [31:0] V_AFTER_EBP       = 32'h0000_2098;
  localparam logic [31:0] V_AFTER_ESP       = 32'h0000_209C;
  localparam logic [31:0] V_AFTER_EFL       = 32'h0000_20A0;
  localparam logic [31:0] V_DF_ERR          = 32'h0000_20B0;
  localparam logic [31:0] V_DF_EIP          = 32'h0000_20B4;
  localparam logic [31:0] V_DF_CS           = 32'h0000_20B8;
  localparam logic [31:0] V_DF_EFL          = 32'h0000_20BC;
  localparam logic [31:0] V_DF_UESP         = 32'h0000_20C0;
  localparam logic [31:0] V_DF_USS          = 32'h0000_20C4;
  localparam logic [31:0] V_DF_HCS          = 32'h0000_20C8;
  localparam logic [31:0] V_DF_HSS          = 32'h0000_20CC;
  localparam logic [31:0] V_DF_HESP         = 32'h0000_20D0;
  localparam logic [31:0] V_DF_PUSHAD_ESP   = 32'h0000_20D4;
  localparam logic [31:0] V_DF_GPR_EAX      = 32'h0000_20E0;
  localparam logic [31:0] V_DF_GPR_ECX      = 32'h0000_20E4;
  localparam logic [31:0] V_DF_GPR_EDX      = 32'h0000_20E8;
  localparam logic [31:0] V_DF_GPR_EBX      = 32'h0000_20EC;
  localparam logic [31:0] V_DF_GPR_EBP      = 32'h0000_20F0;
  localparam logic [31:0] V_DF_GPR_ESI      = 32'h0000_20F4;
  localparam logic [31:0] V_DF_GPR_EDI      = 32'h0000_20F8;

  // Core state encoding (local enum in rtl/xianli32_core.sv).
  localparam logic [3:0] ST_EXC      = 4'd6;
  localparam logic [3:0] ST_EXC_HALT = 4'd7;
  localparam logic [3:0] ST_HALT     = 4'd5;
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
    .PIT_TICK_DIV(4),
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

  function automatic logic [31:0] ram_dword(input logic [31:0] baddr);
    case (baddr[3:2])
      2'd0:    ram_dword = dut.u_ram.bank0[baddr[17:4]];
      2'd1:    ram_dword = dut.u_ram.bank1[baddr[17:4]];
      2'd2:    ram_dword = dut.u_ram.bank2[baddr[17:4]];
      default: ram_dword = dut.u_ram.bank3[baddr[17:4]];
    endcase
  endfunction

  // ---------------------------------------------------------------------
  // Monitors
  // ---------------------------------------------------------------------
  integer cyc;
  integer tr_total;
  integer hlt_tr;
  integer post_tr;
  integer exc_events;
  logic [7:0]  exc_vec_log [0:7];
  logic [31:0] exc_err_log [0:7];
  logic        exc_has_log [0:7];
  logic [31:0] exc_saved_log [0:7];
  integer      exc_cyc_log [0:7];
  logic        exc_irr_log [0:7];
  logic        exc_sleep_log [0:7];
  logic        exc_halt_log [0:7];
  integer      exc_core_state [0:7];
  integer exc_state_cycles;
  integer sleeping_cycles;
  integer state_sleep_cycles;
  integer state_exchalt_cycles;
  integer halt_entries;
  logic [3:0] prev_state;
  integer ack_total;
  logic   ack_q;
  integer pic_int_cycles;
  integer pic_isr_cycles;
  integer halted_cycles;
  integer halted_exc_cycles;
  integer halted_before_complete;
  integer halted_after_complete;
  integer wakeable_bad;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc                      <= 0;
      tr_total                 <= 0;
      hlt_tr                   <= 0;
      post_tr                  <= 0;
      exc_events               <= 0;
      exc_state_cycles         <= 0;
      sleeping_cycles          <= 0;
      state_sleep_cycles       <= 0;
      state_exchalt_cycles     <= 0;
      halt_entries             <= 0;
      prev_state               <= 4'd0;
      ack_total                <= 0;
      ack_q                    <= 1'b0;
      pic_int_cycles           <= 0;
      pic_isr_cycles           <= 0;
      halted_cycles            <= 0;
      halted_exc_cycles        <= 0;
      halted_before_complete   <= 0;
      halted_after_complete    <= 0;
      wakeable_bad             <= 0;
    end else begin
      cyc <= cyc + 1;

      // normal traces at the HLT-under-test and the post-HLT resume label
      if (trace.valid) begin
        tr_total <= tr_total + 1;
        if ((ram_dword(V_EXPECT_HLT) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_HLT)))
          hlt_tr <= hlt_tr + 1;
        if ((ram_dword(V_EXPECT_POST) != 32'd0) && (trace.eip == ram_dword(V_EXPECT_POST)))
          post_tr <= post_tr + 1;
      end

      // exception/interrupt acceptance trace and instantaneous state
      if (state_q_is_exc()) exc_state_cycles <= exc_state_cycles + 1;
      if (exc_trace.valid) begin
        if (exc_events < 8) begin
          exc_vec_log[exc_events]    <= exc_trace.vector;
          exc_err_log[exc_events]    <= exc_trace.error_code;
          exc_has_log[exc_events]    <= exc_trace.has_error;
          exc_saved_log[exc_events]  <= exc_trace.saved_eip;
          exc_cyc_log[exc_events]    <= cyc;
          exc_irr_log[exc_events]    <= dut.u_pic.m_irr_q[0];
          exc_sleep_log[exc_events]  <= sleeping;
          exc_halt_log[exc_events]   <= halted;
          exc_core_state[exc_events] <= dut.u_core.state_q;
        end
        $display("EXC_EVENT #%0d @%0d vec=0x%02x err=0x%08x has_err=%b saved_eip=0x%08x core_state=%0d pic_irr=0x%02x pic_isr=0x%02x pic_int=%b cpu_int_ack=%b sleeping=%b halted=%b wakeable_hlt=%b",
                 exc_events, cyc, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip, dut.u_core.state_q,
                 dut.u_pic.m_irr_q, dut.u_pic.m_isr_q, dut.pic_int,
                 dut.cpu_int_ack, sleeping, halted, wakeable_hlt);
        exc_events <= exc_events + 1;
      end

      // sleep / halt monitors
      if (wakeable_hlt !== 1'b1) wakeable_bad <= wakeable_bad + 1;
      if (sleeping) sleeping_cycles <= sleeping_cycles + 1;
      if (dut.u_core.state_q == ST_SLEEP) state_sleep_cycles <= state_sleep_cycles + 1;
      if (dut.u_core.state_q == ST_EXC_HALT) state_exchalt_cycles <= state_exchalt_cycles + 1;
      if ((dut.u_core.state_q == ST_HALT) && (prev_state != ST_HALT)) begin
        halt_entries <= halt_entries + 1;
        $display("CORE_HALT_ENTER @%0d EIP=0x%08x eflags=0x%08x EAX=0x%08x",
                 cyc, trace.eip, dut.u_core.eflags_q, dut.u_core.gpr_q[0]);
      end
      prev_state <= dut.u_core.state_q;
      if (halted) begin
        halted_cycles <= halted_cycles + 1;
        if (exc_trace.valid) begin
          halted_exc_cycles <= halted_exc_cycles + 1;
        end else if (ram_dword(V_COMPLETE) == 32'd1) begin
          halted_after_complete <= halted_after_complete + 1;
        end else begin
          halted_before_complete <= halted_before_complete + 1;
        end
      end

      // PIC acknowledge monitor (top-level SoC wires)
      ack_q <= dut.cpu_int_ack;
      if (dut.cpu_int_ack && !ack_q) ack_total <= ack_total + 1;
      if (dut.pic_int) pic_int_cycles <= pic_int_cycles + 1;
      if (dut.u_pic.m_isr_q[0]) pic_isr_cycles <= pic_isr_cycles + 1;
    end
  end

  function automatic logic state_q_is_exc();
    state_q_is_exc = (dut.u_core.state_q == ST_EXC);
  endfunction

  // ---------------------------------------------------------------------
  // Preload helpers
  // ---------------------------------------------------------------------
  logic [31:0] image_words [0:IMG_BYTES/4-1];
  logic [7:0]  image_bytes [0:IMG_BYTES-1];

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

  integer i, a;
  integer timeout_cycles;
  logic [31:0] expect_hlt, expect_post, user_efl, user_pre, user_post;
  logic [31:0] gp_err, gp_eip, gp_cs, gp_efl, gp_uesp, gp_uss;
  logic [31:0] gp_hcs, gp_hss, gp_hesp, gp_pushad_esp;
  logic [31:0] df_err, df_eip, df_cs, df_efl, df_uesp, df_uss;
  logic [31:0] df_hcs, df_hss, df_hesp, df_pushad_esp;
  logic [31:0] gp_gpr [0:6];
  logic [31:0] df_gpr [0:6];
  logic [31:0] sent [0:6];
  logic [31:0] after [0:8];
  logic [31:0] after_exp [0:8];
  string testname, hexfile, cname;
  logic is_b1, is_b2;

  initial begin
    pass_count = 0;
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = DBG_EAX;
    uart_rxd = 1'b1;

    if (!$value$plusargs("TEST=%s", testname)) testname = "B1";
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s4a2_priv_b1.hex";
    is_b1 = (testname == "B1");
    is_b2 = (testname == "B2");
    if (!is_b1 && !is_b2) begin
      $display("RESULT FAIL: +TEST must be B1 or B2, got %s", testname);
      $fatal(1);
    end
    $display("S4A2_PRIV_START test=%s hex=%s", testname, hexfile);

    for (i = 0; i < IMG_BYTES; i = i + 1) image_bytes[i] = 8'h00;
    $readmemh(hexfile, image_bytes);
    for (i = 0; i < IMG_BYTES / 4; i = i + 1)
      image_words[i] = {image_bytes[i*4+3], image_bytes[i*4+2], image_bytes[i*4+1], image_bytes[i*4]};

    // Reset stub: cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax;
    // far jmp 0000:1000.
    boot_word(32'hFFFF_FFF0, 32'h8EC0_31FA);
    boot_word(32'hFFFF_FFF4, 32'h7000_BCD0);
    boot_word(32'hFFFF_FFF8, 32'h00EA_D88E);
    boot_word(32'hFFFF_FFFC, 32'h0000_0010);

    // Preload flat image (ORG 0x1000) into the real SoC RAM.
    for (a = PRELOAD_LO; a < PRELOAD_HI; a = a + 4) boot_word(a, image_words[a >> 2]);

    @(negedge clk);
    rst_n = 1'b1;

    timeout_cycles = 0;
    // halted_o is also pulsed by the legacy halted_o convention during the
    // single S_EXC acceptance cycle; wait for the real terminal S_HALT.
    while (!((dut.u_core.state_q == ST_HALT) && (halted === 1'b1)) && (timeout_cycles < 120000)) begin
      @(posedge clk);
      #1;
      timeout_cycles = timeout_cycles + 1;
    end
    if (!((dut.u_core.state_q == ST_HALT) && (halted === 1'b1))) begin
      $display("RESULT FAIL: timeout test=%s cycles=%0d traces=%0d exc=%0d state=%0d EAX=%08x fail=%08x",
               testname, timeout_cycles, tr_total, exc_events, dut.u_core.state_q,
               dbg_data, ram_dword(V_FAIL_CODE));
      $fatal(1);
    end
    repeat (40) @(posedge clk);
    #1;

    dbg_reg = DBG_EAX;
    #1;

    expect_hlt  = ram_dword(V_EXPECT_HLT);
    expect_post = ram_dword(V_EXPECT_POST);
    user_efl    = ram_dword(V_USER_EFL);
    user_pre    = ram_dword(V_USER_PRE);
    user_post   = ram_dword(V_USER_POST);
    gp_err = ram_dword(V_GP_ERR);   gp_eip = ram_dword(V_GP_EIP);
    gp_cs  = ram_dword(V_GP_CS);    gp_efl = ram_dword(V_GP_EFL);
    gp_uesp = ram_dword(V_GP_UESP); gp_uss = ram_dword(V_GP_USS);
    gp_hcs = ram_dword(V_GP_HCS);   gp_hss = ram_dword(V_GP_HSS);
    gp_hesp = ram_dword(V_GP_HESP); gp_pushad_esp = ram_dword(V_GP_PUSHAD_ESP);
    df_err = ram_dword(V_DF_ERR);   df_eip = ram_dword(V_DF_EIP);
    df_cs  = ram_dword(V_DF_CS);    df_efl = ram_dword(V_DF_EFL);
    df_uesp = ram_dword(V_DF_UESP); df_uss = ram_dword(V_DF_USS);
    df_hcs = ram_dword(V_DF_HCS);   df_hss = ram_dword(V_DF_HSS);
    df_hesp = ram_dword(V_DF_HESP); df_pushad_esp = ram_dword(V_DF_PUSHAD_ESP);

    gp_gpr[0] = ram_dword(V_GPR_EAX); gp_gpr[1] = ram_dword(V_GPR_ECX);
    gp_gpr[2] = ram_dword(V_GPR_EDX); gp_gpr[3] = ram_dword(V_GPR_EBX);
    gp_gpr[4] = ram_dword(V_GPR_EBP); gp_gpr[5] = ram_dword(V_GPR_ESI);
    gp_gpr[6] = ram_dword(V_GPR_EDI);
    df_gpr[0] = ram_dword(V_DF_GPR_EAX); df_gpr[1] = ram_dword(V_DF_GPR_ECX);
    df_gpr[2] = ram_dword(V_DF_GPR_EDX); df_gpr[3] = ram_dword(V_DF_GPR_EBX);
    df_gpr[4] = ram_dword(V_DF_GPR_EBP); df_gpr[5] = ram_dword(V_DF_GPR_ESI);
    df_gpr[6] = ram_dword(V_DF_GPR_EDI);
    sent[0] = SENT_EAX; sent[1] = SENT_ECX; sent[2] = SENT_EDX; sent[3] = SENT_EBX;
    sent[4] = SENT_EBP; sent[5] = SENT_ESI; sent[6] = SENT_EDI;
    after[0] = ram_dword(V_AFTER_EAX); after[1] = ram_dword(V_AFTER_EBX);
    after[2] = ram_dword(V_AFTER_ECX); after[3] = ram_dword(V_AFTER_EDX);
    after[4] = ram_dword(V_AFTER_ESI); after[5] = ram_dword(V_AFTER_EDI);
    after[6] = ram_dword(V_AFTER_EBP); after[7] = ram_dword(V_AFTER_ESP);
    after[8] = ram_dword(V_AFTER_EFL);
    after_exp[0] = SENT_EAX; after_exp[1] = SENT_EBX; after_exp[2] = SENT_ECX;
    after_exp[3] = SENT_EDX; after_exp[4] = SENT_ESI; after_exp[5] = SENT_EDI;
    after_exp[6] = SENT_EBP; after_exp[7] = USER_ESP; after_exp[8] = user_efl;

    $display("S4A2_PRIV_STATE test=%s cycles=%0d traces=%0d exc_events=%0d core_state=%0d EAX=%08x complete=%0d fail_code=0x%08x wakeable_hlt=%b halted=%b sleeping=%b",
             testname, timeout_cycles, tr_total, exc_events, dut.u_core.state_q, dbg_data,
             ram_dword(V_COMPLETE), ram_dword(V_FAIL_CODE), wakeable_hlt, halted, sleeping);
    $display("S4A2_PRIV_BOOKKEEPING test=%s gp_count=%0d df_count=%0d int80_count=%0d int80_service=0x%08x expect_hlt=0x%08x expect_post=0x%08x hlt_tr=%0d post_tr=%0d",
             testname, ram_dword(V_GP_COUNT), ram_dword(V_DF_COUNT), ram_dword(V_INT80_COUNT),
             ram_dword(V_INT80_SERVICE), expect_hlt, expect_post, hlt_tr, post_tr);
    $display("S4A2_PRIV_USER test=%s user_efl=0x%08x user_pre=0x%08x user_post=0x%08x",
             testname, user_efl, user_pre, user_post);
    $display("S4A2_PRIV_GP_FRAME err=0x%08x eip=0x%08x cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x",
             gp_err, gp_eip, gp_cs & 32'hFFFF, gp_efl, gp_uesp, gp_uss & 32'hFFFF);
    $display("S4A2_PRIV_GP_HANDLER live_cs=0x%04x live_ss=0x%04x entry_esp=0x%08x pushad_orig_esp=0x%08x",
             gp_hcs & 32'hFFFF, gp_hss & 32'hFFFF, gp_hesp, gp_pushad_esp);
    $display("S4A2_PRIV_GP_GPR eax=%08x ecx=%08x edx=%08x ebx=%08x ebp=%08x esi=%08x edi=%08x",
             gp_gpr[0], gp_gpr[1], gp_gpr[2], gp_gpr[3], gp_gpr[4], gp_gpr[5], gp_gpr[6]);
    $display("S4A2_PRIV_AFTER eax=%08x ebx=%08x ecx=%08x edx=%08x esi=%08x edi=%08x ebp=%08x esp=%08x efl=%08x",
             after[0], after[1], after[2], after[3], after[4], after[5], after[6], after[7], after[8]);
    $display("S4A2_PRIV_DF_FRAME err=0x%08x eip=0x%08x cs=0x%04x efl=0x%08x uesp=0x%08x uss=0x%04x",
             df_err, df_eip, df_cs & 32'hFFFF, df_efl, df_uesp, df_uss & 32'hFFFF);
    $display("S4A2_PRIV_DF_HANDLER live_cs=0x%04x live_ss=0x%04x entry_esp=0x%08x pushad_orig_esp=0x%08x",
             df_hcs & 32'hFFFF, df_hss & 32'hFFFF, df_hesp, df_pushad_esp);
    $display("S4A2_PRIV_DF_GPR eax=%08x ecx=%08x edx=%08x ebx=%08x ebp=%08x esi=%08x edi=%08x",
             df_gpr[0], df_gpr[1], df_gpr[2], df_gpr[3], df_gpr[4], df_gpr[5], df_gpr[6]);
    for (i = 0; i < exc_events && i < 8; i = i + 1) begin
      $display("S4A2_PRIV_EXC_LOG #%0d cycle=%0d vec=%0d err=0x%08x has_err=%b saved_eip=0x%08x irr0=%b sleeping=%b halted_at_sample=%b core_state=%0d",
               i, exc_cyc_log[i], exc_vec_log[i], exc_err_log[i], exc_has_log[i],
               exc_saved_log[i], exc_irr_log[i], exc_sleep_log[i], exc_halt_log[i], exc_core_state[i]);
    end
    $display("S4A2_PRIV_MONITOR ack_total=%0d pic_int_cycles=%0d pic_isr_cycles=%0d sleeping_cycles=%0d state_sleep_cycles=%0d state_exchalt_cycles=%0d wakeable_bad=%0d",
             ack_total, pic_int_cycles, pic_isr_cycles, sleeping_cycles, state_sleep_cycles,
             state_exchalt_cycles, wakeable_bad);
    $display("S4A2_PRIV_HALT_MONITOR halted_cycles=%0d halted_exc_cycles=%0d halted_before_complete=%0d halted_after_complete=%0d halt_entries=%0d exc_state_cycles=%0d",
             halted_cycles, halted_exc_cycles, halted_before_complete,
             halted_after_complete, halt_entries, exc_state_cycles);

    // ---- common invariants ----
    check(wakeable_bad == 0, "wakeable_hlt_o stayed 1 every cycle");
    check(sleeping_cycles == 0 && state_sleep_cycles == 0, "core never entered S_SLEEP and sleeping_o stayed 0");
    check(state_exchalt_cycles == 0, "core never entered S_EXC_HALT");
    check(halt_entries == 1, "exactly one entry into terminal S_HALT (the kernel park HLT, IF=0)");
    check(halted_before_complete == 0,
          "halted_o never asserted outside S_EXC before the kernel completion marker");
    check(halted_after_complete > 0 && halted === 1'b1 && sleeping === 1'b0,
          "final state is terminal kernel park: halted_o=1, sleeping_o=0");
    check(ack_total == 0, "PIC never acknowledged any IRQ during the whole test");
    check(pic_isr_cycles == 0, "master PIC ISR bit0 never set (no EOI/ack side effect)");
    check(pic_int_cycles > 0, "PIC IRQ0 was actively requesting (pic_int high) while pending");
    check(user_efl == U_EFLAGS_EXPECT, "user-captured EFLAGS equals expected 0x00003896 (IOPL3, IF0, SF/OF/AF/PF)");
    check(user_pre == 32'hCAFEBABE, "user executed up to HLT and wrote pre-HLT marker");
    check(hlt_tr == 0, "CPL3 HLT at hlt_user never produced a normal commit trace");
    check(ram_dword(V_FAIL_CODE) == 32'd0, "program self-check fail_code is 0");
    check(ram_dword(V_COMPLETE) == 32'd1, "kernel handler marked completion exactly once");
    check(ram_dword(V_EXPECT_HLT) != 32'd0 && ram_dword(V_EXPECT_POST) != 32'd0,
          "program published non-zero HLT and resume addresses");

    if (is_b1) begin
      // ---- B1: precise #GP(0) then handler redirect and ring3 resume ----
      check(exc_events == 1, "B1 produced exactly one exception acceptance trace (#GP)");
      check(exc_vec_log[0] == 8'd13 && exc_has_log[0] == 1'b1 && exc_err_log[0] == 32'd0,
            "B1 exc trace: vector 13 with error code 0 has_error=1");
      check(exc_saved_log[0] == expect_hlt, "B1 exc trace saved_eip equals HLT start address");
      check(exc_irr_log[0] == 1'b1, "B1 at #GP acceptance PIT tick was pending in master PIC IRR0");
      check(exc_sleep_log[0] == 1'b0, "B1 sleeping_o was 0 at #GP acceptance");
      check(ram_dword(V_GP_COUNT) == 32'd1 && ram_dword(V_DF_COUNT) == 32'd0,
            "B1 #GP handler ran once and #DF handler never ran");
      check(gp_err == 32'd0, "B1 handler frame error code is 0");
      check(gp_eip == expect_hlt, "B1 handler frame saved EIP is precise HLT start");
      check(gp_cs == 32'h0000_001B, "B1 handler frame saved CS=0x1B (RPL3)");
      check(gp_efl == user_efl && gp_efl == U_EFLAGS_EXPECT,
            "B1 handler frame saved EFLAGS equals user pre-HLT EFLAGS");
      check(gp_uesp == USER_ESP && gp_uss == 32'h0000_0023,
            "B1 handler frame saved user ESP=0x78000 and SS=0x23");
      check(gp_hcs == 32'h0000_0008 && gp_hss == 32'h0000_0010,
            "B1 handler ran in ring0 with live CS=0x08, SS=0x10 (TSS stack switch)");
      check(gp_hesp == KERNEL_ENTRY, "B1 handler entry ESP=KERNEL_TOP-24 (6-dword error-code frame)");
      check(gp_pushad_esp == KERNEL_ENTRY, "B1 pushad-saved kernel ESP confirms ring switch");
      for (i = 0; i < 7; i = i + 1) begin
        cname = $sformatf("B1 handler entry saved GPR[%0d] = 0x%08x (no HLT side effect)", i, sent[i]);
        check(gp_gpr[i] == sent[i], cname);
      end
      check(user_post == 32'h12345678, "B1 user executed post_hlt_user and wrote resume marker");
      check(post_tr == 1, "B1 post_hlt_user resume label executed as a normal traced instruction");
      for (i = 0; i < 9; i = i + 1) begin
        cname = $sformatf("B1 ring3 after-resume state[%0d] = 0x%08x matches pre-HLT value", i, after_exp[i]);
        check(after[i] == after_exp[i], cname);
      end
      check(after[8] == user_efl, "B1 user EFLAGS after IRETD equals EFLAGS before HLT");
      check(ram_dword(V_INT80_COUNT) == 32'd1 && ram_dword(V_INT80_SERVICE) == 32'h0000_0080,
            "B1 ring3 resumed code completed through INT 0x80 service 0x80");
      check(dbg_data == SIG_B1_OK, "B1 final kernel signature in EAX = 0x0000B1A5");
      check(halted_exc_cycles > 0 && halted_exc_cycles == exc_state_cycles,
            "B1 halted_o during #GP acceptance equals S_EXC cycles only (legacy halted_o convention)");
    end

    if (is_b2) begin
      // ---- B2: #GP delivery fails via absent IDT[13] -> #DF(0) redirect ----
      // Existing Batch 4A contract 3.3 (rtl/xianli32_core.sv S_INTR phase 2):
      // a not-present IDT gate raises derived #NP(selector=vector<<3|2) which
      // is itself delivered through the IDT; when that derived delivery also
      // fails (IDT[11] absent), intr_fault_f escalates to #DF(0) retaining
      // exc_saved_eip_q. The observed chain is therefore GP(13) -> NP(11)
      // -> DF(8), not a synthetic two-event sequence.
      check(exc_events == 3, "B2 produced exactly three exception acceptance traces (#GP, derived #NP, then #DF)");
      check(exc_vec_log[0] == 8'd13 && exc_has_log[0] == 1'b1 && exc_err_log[0] == 32'd0,
            "B2 exc #0: vector 13 with error code 0 has_error=1");
      check(exc_saved_log[0] == expect_hlt, "B2 exc #0 saved_eip equals HLT start address");
      check(exc_vec_log[1] == 8'd11 && exc_has_log[1] == 1'b1 && exc_err_log[1] == 32'h0000_006A,
            "B2 exc #1: derived #NP vector 11 with error code 0x6A (IDT selector 13<<3|2, EXT=0)");
      check(exc_saved_log[1] == expect_hlt, "B2 exc #1 (#NP) saved_eip retains original HLT start address");
      check(exc_vec_log[2] == 8'd8 && exc_has_log[2] == 1'b1 && exc_err_log[2] == 32'd0,
            "B2 exc #2: escalated #DF vector 8 with error code 0 has_error=1");
      check(exc_saved_log[2] == expect_hlt, "B2 exc #2 (#DF) saved_eip retains original HLT start address");
      check(exc_cyc_log[0] < exc_cyc_log[1] && exc_cyc_log[1] < exc_cyc_log[2],
            "B2 exception acceptance order is #GP cycle < derived #NP cycle < #DF cycle");
      check(exc_irr_log[0] == 1'b1 && exc_irr_log[1] == 1'b1 && exc_irr_log[2] == 1'b1,
            "B2 PIT tick remained pending (IRR0=1) at all three exception acceptances");
      check(exc_sleep_log[0] == 1'b0 && exc_sleep_log[1] == 1'b0 && exc_sleep_log[2] == 1'b0,
            "B2 sleeping_o was 0 at all three exception acceptances");
      check(ram_dword(V_GP_COUNT) == 32'd0 && ram_dword(V_DF_COUNT) == 32'd1,
            "B2 #GP handler never ran; #DF handler ran once");
      check(ram_dword(V_INT80_COUNT) == 32'd0, "B2 INT 0x80 service never ran");
      check(df_err == 32'd0, "B2 #DF frame error code is 0");
      check(df_eip == expect_hlt, "B2 #DF handler frame saved EIP is original HLT start");
      check(df_cs == 32'h0000_001B, "B2 #DF frame saved CS=0x1B (RPL3)");
      check(df_efl == user_efl && df_efl == U_EFLAGS_EXPECT,
            "B2 #DF frame saved EFLAGS equals user pre-HLT EFLAGS");
      check(df_uesp == USER_ESP && df_uss == 32'h0000_0023,
            "B2 #DF frame saved user ESP=0x78000 and SS=0x23");
      check(df_hcs == 32'h0000_0008 && df_hss == 32'h0000_0010,
            "B2 #DF handler ran in ring0 with live CS=0x08, SS=0x10 (nested TSS stack switch)");
      check(df_hesp == KERNEL_ENTRY, "B2 #DF handler entry ESP=KERNEL_TOP-24 (6-dword error-code frame)");
      check(df_pushad_esp == KERNEL_ENTRY, "B2 #DF pushad-saved kernel ESP confirms ring switch");
      for (i = 0; i < 7; i = i + 1) begin
        cname = $sformatf("B2 #DF handler entry saved GPR[%0d] = 0x%08x (no HLT side effect)", i, sent[i]);
        check(df_gpr[i] == sent[i], cname);
      end
      check(user_post == POISON, "B2 user post-HLT marker was never written (remains poison)");
      check(post_tr == 0, "B2 post_hlt_user was never fetched or traced as a normal instruction");
      for (i = 0; i < 9; i = i + 1) begin
        cname = $sformatf("B2 user after-HLT capture[%0d] remains poison 0x%08x (no user side effect)", i, POISON);
        check(after[i] == POISON, cname);
      end
      check(dbg_data == SIG_B2_OK, "B2 final kernel signature in EAX = 0x0000B2A5");
      check(halted_exc_cycles > 0 && halted_exc_cycles == exc_state_cycles,
            "B2 halted_o asserted only during S_EXC acceptance cycles before kernel completion");
    end

    $display("RESULT PASS: S4a2-B test=%s PASS_COUNT=%0d EAX=%08x exc_events=%0d cycles=%0d",
             testname, pass_count, dbg_data, exc_events, timeout_cycles);
    $finish;
  end

endmodule
