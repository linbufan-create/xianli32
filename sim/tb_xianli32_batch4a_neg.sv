// tb_xianli32_batch4a.sv -- directed self-test bench for Batch 4A.
// Generic runner selected by plusargs: +HEX=<path> +TEST=<name> [+MAXC=<n>]
// [+VERBOSE]. Loads one flat NASM image at its @address records, resets the
// core, runs until S_HALT or S_EXC_HALT, logs every commit trace count,
// exception-trace event, IF 0->1 shadow rise (with the test's marker word),
// then performs TEST-specific memory/register/signature checks.
`timescale 1ns/1ps
module tb_xianli32_batch4a_neg;
  import xianli32_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic irq = 1'b0, int_vec_valid = 1'b0, nmi = 1'b0, int_ack;
  logic [7:0] int_vec = 8'h00;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg = 6'd0;
  logic [31:0] dbg_data;
  logic halted;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b0), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  logic [7:0] mem [0:1048575];
  logic [19:0] ibase;
  integer i;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    ibase = {imem_req.addr[19:4], 4'b0000};
    for (i = 0; i < 16; i = i + 1)
      imem_rsp.data[i*8 +: 8] = mem[ibase + i[19:0]];
  end

  integer bk, ridx, widx, wbk;
  logic [19:0] wbase;
  always_comb begin
    dmem_rsp = '0;
    dmem_rsp.valid = dmem_req.valid;
    ridx = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          dmem_rsp.rdata[ridx*8 +: 8] = mem[wbase + bk[19:0]];
        ridx = ridx + 1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst_n && dmem_req.valid && dmem_req.write) begin
      widx = 0;
      for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
        if (dmem_req.be[wbk]) begin
          mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
          widx = widx + 1;
        end
      end
    end
  end

  integer cycle = 0;
  integer tr_count = 0;
  integer exc_seen = 0;
  integer rise_seen = 0;
  logic [31:0] last_eip = 32'd0;
  logic [7:0]  exc_vec_log [0:255];
  logic [31:0] exc_err_log [0:255];
  logic        exc_has_log [0:255];
  logic [31:0] exc_saved_log [0:255];
  logic [31:0] exc_cycle_log [0:255];
  logic [7:0]  rise_marker_log [0:255];
  logic [31:0] rise_cycle_log [0:255];
  logic [31:0] tr_ring [0:63];
  logic prev_shadow = 1'b0;
  // Batch 4A negative-test additions.
  logic [31:0] forbid_eip = 32'hFFFF_FFFF;
  integer forbid_hits = 0;
  integer force_short_en = 0;
  integer short_seen = 0;
  integer short_forced = 0;

  always_ff @(posedge clk) begin
    if (rst_n) begin
      cycle <= cycle + 1;
      if (trace.valid) begin
        tr_ring[tr_count & 63] <= trace.eip;
        tr_count <= tr_count + 1;
        last_eip <= trace.eip;
        if (trace.eip == forbid_eip) forbid_hits <= forbid_hits + 1;
      end
      if (mem[20'hB004] == 8'h57) short_seen <= 1;
      // Bench-only injection for the short cached-TR-limit case: after the
      // ring0 setup writes OBS_MARKER=0x57 and before the outer IRETD, force
      // the descriptive cache limit below the architectural TSS threshold.
      if (force_short_en && short_seen && !short_forced) begin
        force dut.tr_limit_q = 32'h0000_0060;
        short_forced <= 1;
      end
      if (exc_trace.valid) begin
        if (exc_seen == 0 && $test$plusargs("VERBOSE")) begin
          $write("FIRSTEXC vec=%02x err=%08x has=%0d saved=%08x ds=%04x es=%04x ss=%04x cs=%04x ring:", exc_trace.vector, exc_trace.error_code, exc_trace.has_error, exc_trace.saved_eip, dut.seg_sel_q[3], dut.seg_sel_q[0], dut.seg_sel_q[2], dut.seg_sel_q[1]);
          for (n = 0; n < 48; n = n + 1)
            $write(" %08x", tr_ring[(tr_count - 48 + n) & 63]);
          $write("\n");
        end
        exc_vec_log[exc_seen] <= exc_trace.vector;
        exc_err_log[exc_seen] <= exc_trace.error_code;
        exc_has_log[exc_seen] <= exc_trace.has_error;
        exc_saved_log[exc_seen] <= exc_trace.saved_eip;
        exc_cycle_log[exc_seen] <= cycle;
        exc_seen <= exc_seen + 1;
      end
    end
  end

  always @(negedge clk) begin
    if (!rst_n) begin
      prev_shadow = 1'b0;
    end else begin
      if (dut.shadow_q && !prev_shadow) begin
        rise_marker_log[rise_seen] = {mem[20'hB007], mem[20'hB006], mem[20'hB005], mem[20'hB004]};
        rise_cycle_log[rise_seen] = cycle;
        rise_seen = rise_seen + 1;
      end
      prev_shadow = dut.shadow_q;
    end
  end

  function automatic [31:0] rd32(input [19:0] a);
    rd32 = {mem[a + 20'd3], mem[a + 20'd2], mem[a + 20'd1], mem[a]};
  endfunction

  function automatic [15:0] rd16(input [19:0] a);
    rd16 = {mem[a + 20'd1], mem[a]};
  endfunction

  task automatic chk(input logic cond, input string msg);
    begin
      if (!cond) begin
        $display("RESULT FAIL: %s (state=%0d tr=%0d exc_seen=%0d last_eip=%08x)", msg, dut.state_q, tr_count, exc_seen, last_eip);
        $fatal(1);
      end
    end
  endtask

  task automatic eq32(input [31:0] actual, input [31:0] expv, input string msg);
    begin
      if (actual !== expv) begin
        $display("CHECK MISMATCH: %s actual=%08x expected=%08x", msg, actual, expv);
        $fatal(1);
      end
    end
  endtask

  integer k, base, n, cnt_m00, cnt_m50, cnt_m51, cnt_m52, cnt_m53, cnt_m60, cnt_other;
  integer cnt_exc0, cnt_exc11, cnt_exc13, cnt_exc12;
  logic [31:0] v;
  logic signed [31:0] sv;
  string hexfile, testname;
  integer maxc;
  logic done;
  logic [31:0] exp_err;

  initial begin
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/batch4a.hex";
    if (!$value$plusargs("TEST=%s", testname)) testname = "ring3";
    if (!$value$plusargs("MAXC=%d", maxc)) maxc = 3000000;
    if (!$value$plusargs("ERR=%h", exp_err)) exp_err = 32'h0;
    if (!$value$plusargs("FORBID=%h", forbid_eip)) forbid_eip = 32'hFFFF_FFFF;
    if ($test$plusargs("FORCE_SHORT")) force_short_en = 1;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh(hexfile, mem);
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    #1;
    rst_n = 1'b1;
    done = 1'b0;
    for (n = 0; n < maxc && !done; n = n + 1) begin
      @(posedge clk); #1;
      if ((dut.state_q == 4'd5) || (dut.state_q == 4'd7)) done = 1'b1;
    end
    if (!done) begin
      $display("RESULT FAIL: timeout test=%s state=%0d tr=%0d exc_seen=%0d last_eip=%08x sig=%08x", testname, dut.state_q, tr_count, exc_seen, last_eip, rd32(20'hB000));
      $fatal(1);
    end
    $display("SUMMARY test=%s cycles=%0d tr=%0d state=%0d sig=%08x marker=%08x exc_events=%0d rises=%0d", testname, cycle, tr_count, dut.state_q, rd32(20'hB000), rd32(20'hB004), exc_seen, rise_seen);
    for (n = 0; n < exc_seen; n = n + 1)
      $display("EXC #%0d cycle=%0d vec=%0d has_error=%0d error_code=%08x saved_eip=%08x", n, exc_cycle_log[n], exc_vec_log[n], exc_has_log[n], exc_err_log[n], exc_saved_log[n]);
    if ($test$plusargs("VERBOSE")) begin
      for (n = 0; n < rise_seen; n = n + 1)
        $display("RISE #%0d cycle=%0d marker=%02x", n, rise_cycle_log[n], rise_marker_log[n][7:0]);
    end

    if (testname == "ring3") begin
      if ($test$plusargs("VERBOSE")) begin
        $write("TRACERING");
        for (n = 0; n < 48; n = n + 1)
          $write(" %08x", tr_ring[(tr_count - 48 + n) & 63]);
        $write("\n");
      end
      eq32(rd32(20'hB000), 32'h5A5A1234, "ring3 OBS_SIG success");
      chk(dut.state_q == 4'd5, "ring3 ended in S_HALT");
      chk(exc_seen == 50, "ring3 hardware exception-trace event count");
      eq32(rd32(20'hB3F0), 32'd49, "ring3 exception handler record count");
      eq32(rd32(20'hB0C0), 32'd12, "ring3 INT 0x80 call count");
      // ---- shadow rise classification ----
      cnt_m00 = 0; cnt_m50 = 0; cnt_m51 = 0; cnt_m52 = 0; cnt_m53 = 0; cnt_m60 = 0; cnt_other = 0;
      for (n = 0; n < rise_seen; n = n + 1) begin
        case (rise_marker_log[n][7:0])
          8'h00: cnt_m00 = cnt_m00 + 1;
          8'h50: cnt_m50 = cnt_m50 + 1;
          8'h51: cnt_m51 = cnt_m51 + 1;
          8'h52: cnt_m52 = cnt_m52 + 1;
          8'h53: cnt_m53 = cnt_m53 + 1;
          8'h60: cnt_m60 = cnt_m60 + 1;
          default: cnt_other = cnt_other + 1;
        endcase
      end
      $display("RISE_COUNTS m00=%0d m50=%0d m51=%0d m52=%0d m53=%0d m60=%0d other=%0d", cnt_m00, cnt_m50, cnt_m51, cnt_m52, cnt_m53, cnt_m60, cnt_other);
      eq32(rise_seen, 32'd56, "ring3 total IF 0->1 shadow rises");
      eq32(cnt_m00, 2, "boot-time IF 0->1 shadow rise before marker setup (marker 00)");
      eq32(cnt_m50, 3, "outer IRETD ring0->ring3 shadow rises (marker 50: initial entry + svc 0x100 + svc 0x200)");
      eq32(cnt_m51, 1, "ring3 STI IOPL3 success shadow rise (marker 51)");
      eq32(cnt_m52, 1, "ring0 handler IRETD IF0->1 shadow rise (marker 52)");
      eq32(cnt_m53, 1, "ring3 same-level IRETD IF0->1 shadow rise (marker 53)");
      eq32(cnt_m60, 48, "exception-return IRETD IF0->1 shadow rises (marker 60)");
      eq32(cnt_other, 0, "no unattributed shadow rise markers");
      // ---- exception event vector histogram ----
      cnt_exc0 = 0; cnt_exc11 = 0; cnt_exc13 = 0; cnt_exc12 = 0;
      for (n = 0; n < exc_seen; n = n + 1) begin
        if (exc_vec_log[n] == 8'd0) cnt_exc0 = cnt_exc0 + 1;
        if (exc_vec_log[n] == 8'd11) cnt_exc11 = cnt_exc11 + 1;
        if (exc_vec_log[n] == 8'd13) cnt_exc13 = cnt_exc13 + 1;
        if (exc_vec_log[n] == 8'd12) cnt_exc12 = cnt_exc12 + 1;
      end
      $display("EXC_HIST vec0=%0d vec11=%0d vec12=%0d vec13=%0d", cnt_exc0, cnt_exc11, cnt_exc12, cnt_exc13);
      eq32(cnt_exc0, 1, "ring3 one #DE event");
      eq32(cnt_exc11, 7, "ring3 #NP event count");
      eq32(cnt_exc12, 5, "ring3 #SS event count");
      eq32(cnt_exc13, 37, "ring3 #GP event count");
      // sync div-by-zero: original #DE event is first vec0, followed by derived #NP(0x02)
      for (n = 0; n < exc_seen; n = n + 1) begin
        if (exc_vec_log[n] == 8'd0) begin
          eq32(exc_err_log[n], 32'h0, "#DE error code");
          eq32(exc_has_log[n], 0, "#DE has_error=0");
          eq32(exc_vec_log[n+1], 11, "#DE absent gate derived vector #NP");
          eq32(exc_err_log[n+1], 32'h00000002, "#DE absent gate derived error (0<<3)|2|0");
          eq32(exc_has_log[n+1], 1, "derived #NP has_error=1");
          eq32(exc_saved_log[n], exc_saved_log[n+1], "derived #NP saved EIP is faulting div");
        end
      end
      // ---- handler record spot checks ----
      // record 0: ring3 CLI at IOPL0 -> #GP(0), saved EIP = faulting CLI
      eq32(rd32(20'hB400 + 0), 13, "exc0 vector");
      eq32(rd32(20'hB400 + 4), 32'h00, "exc0 error code (#GP(0) for CLI at IOPL0)");
      eq32(rd32(20'hB400 + 8), 32'h1414, "exc0 saved EIP");
      eq32(rd32(20'hB400 + 12), 32'h1B, "exc0 frame CS");
      eq32(rd32(20'hB400 + 16), 32'h0246, "exc0 saved EFLAGS (IOPL cleared in exception frame)");
      eq32(rd32(20'hB400 + 20), 32'h00078000, "exc0 frame user ESP");
      eq32(rd32(20'hB400 + 24), 32'h23, "exc0 frame SS");
      // Every delivered exception mirrors the hardware exception-trace event.
      // Event 21 (#DE, absent gate) is the only event not delivered as itself:
      // it escalates to #NP (event 22, record 21). All other records map 1:1.
      for (n = 0; n < 49; n = n + 1) begin
        k = (n <= 20) ? n : (n + 1);
        base = 20'hB400 + n*32;
        eq32(rd32(base + 0), {24'h0, exc_vec_log[k]}, "handler record vector mirrors hardware event");
        eq32(rd32(base + 4), exc_err_log[k], "handler record error mirrors hardware event");
        eq32(rd32(base + 8), exc_saved_log[k], "handler record saved EIP mirrors hardware event");
        eq32(rd32(base + 12), 32'h1B, "handler record frame CS is ring3 selector");
        chk((rd32(base + 20) == 32'h00078000) || (rd32(base + 20) == 32'h00077BF4), "handler record frame user ESP is USER_ESP or scratch ESP");
        eq32(rd32(base + 24), 32'h23, "handler record frame SS is ring3 selector");
      end
      // record 21 is the derived #NP delivered to handler: vec11 err 0x02
      eq32(rd32(20'hB400 + 21*32 + 0), 11, "record21 delivered derived #NP vector");
      eq32(rd32(20'hB400 + 21*32 + 4), 32'h02, "record21 delivered derived #NP error code");
      eq32(rd32(20'hB400 + 21*32 + 8), 32'h0000266c, "record21 derived #NP faulting EIP preserved");
      eq32(rd32(20'hB400 + 21*32 + 12), 32'h1B, "record21 frame CS");
      eq32(rd32(20'hB400 + 21*32 + 24), 32'h23, "record21 frame SS");
      // record 13..20 are the gate/privilege-negatives before the div test;
      // their delivered vector/error are covered by the mirror loop above.
      eq32(rd32(20'hB400 + 13*32 + 4), 32'h000007FA, "record13 software INT gate error (vector<<3)|2|ext=0");
      eq32(rd32(20'hB400 + 20*32 + 0), 13, "record20 #GP vector");
      eq32(rd32(20'hB400 + 20*32 + 4), 0, "record20 #GP error 0");
      // record 22..39: 18 privileged faults; record 40..48: 9 data/SS faults
      eq32(rd32(20'hB400 + 22*32 + 0), 13, "IN fault vector");
      eq32(rd32(20'hB400 + 22*32 + 4), 0, "IN fault error");
      eq32(rd32(20'hB400 + 39*32 + 0), 13, "LMSW fault vector");
      eq32(rd32(20'hB400 + 39*32 + 4), 0, "LMSW fault error");
      for (n = 22; n <= 39; n = n + 1) begin
        eq32(rd32(20'hB400 + n*32 + 0), 13, "ring3 privileged instruction fault vector #GP");
        eq32(rd32(20'hB400 + n*32 + 4), 0, "ring3 privileged instruction fault error 0");
      end
      eq32(rd32(20'hB400 + 40*32 + 0), 13, "DS=0x10 fault vector");
      eq32(rd32(20'hB400 + 40*32 + 4), 32'h10, "DS=0x10 fault error");
      eq32(rd32(20'hB400 + 41*32 + 0), 13, "DS=0x58 fault vector");
      eq32(rd32(20'hB400 + 41*32 + 4), 32'h58, "DS=0x58 fault error");
      eq32(rd32(20'hB400 + 42*32 + 0), 11, "DS=0x60 fault vector");
      eq32(rd32(20'hB400 + 42*32 + 4), 32'h60, "DS=0x60 fault error");
      eq32(rd32(20'hB400 + 43*32 + 0), 13, "DS=0x1B fault vector");
      eq32(rd32(20'hB400 + 43*32 + 4), 32'h18, "DS=0x1B fault error");
      eq32(rd32(20'hB400 + 44*32 + 0), 12, "SS=0x10 fault vector");
      eq32(rd32(20'hB400 + 44*32 + 4), 32'h10, "SS=0x10 fault error");
      eq32(rd32(20'hB400 + 45*32 + 0), 12, "SS=0x60 fault vector");
      eq32(rd32(20'hB400 + 45*32 + 4), 32'h60, "SS=0x60 fault error");
      eq32(rd32(20'hB400 + 46*32 + 0), 12, "SS=0x6B RO fault vector");
      eq32(rd32(20'hB400 + 46*32 + 4), 32'h68, "SS=0x6B RO fault error");
      eq32(rd32(20'hB400 + 47*32 + 0), 12, "SS=0x1B code fault vector");
      eq32(rd32(20'hB400 + 47*32 + 4), 32'h18, "SS=0x1B code fault error");
      eq32(rd32(20'hB400 + 48*32 + 0), 12, "SS=0x00 fault vector");
      eq32(rd32(20'hB400 + 48*32 + 4), 32'h00, "SS=0x00 fault error");
      // ---- user-visible observations ----
      eq32(rd32(20'hB008), 32'h00003202, "user initial EFLAGS");
      eq32(rd32(20'hB00C), 32'h0000001B, "user CS");
      eq32(rd32(20'hB010), 32'h00000023, "user SS");
      eq32(rd32(20'hB014), 32'h00078000, "user ESP");
      eq32(rd32(20'hB018), 32'h00000033, "user DS");
      eq32(rd32(20'hB01C), 32'h00000033, "user ES");
      eq32(rd32(20'hB020), 32'h00000033, "user FS");
      eq32(rd32(20'hB024), 32'h00000033, "user GS");
      eq32(rd32(20'hB028), 32'h23456789, "user ALU/memory result");
      eq32(rd32(20'hB02C), 32'h00001046, "CPL0 POPFD IOPL 0->1 result");
      eq32(rd32(20'hB030), 32'h00003047, "CPL3 POPFD IOPL3 filtered result");
      eq32(rd32(20'hB034), 32'h00003246, "CPL3 STI at IOPL3 result");
      eq32(rd32(20'hB038), 32'h00003082, "CPL3 POPFD at IOPL3: IF writable to 0, IOPL field unchanged (stays 3)");
      eq32(rd32(20'hB03C), 32'h00000202, "ring0 service returned with IOPL0 IF1 (reserved bit1 set, arithmetic flags cleared)");
      eq32(rd32(20'hB040), 32'h00000246, "CLI #GP left EFLAGS unchanged");
      eq32(rd32(20'hB044), 32'h00000002, "ring0 service returned with IOPL0 IF0");
      eq32(rd32(20'hB048), 32'h00000046, "STI #GP left EFLAGS unchanged");
      eq32(rd32(20'hB04C), 32'h00003246, "ring0 service set IOPL3+IF1");
      eq32(rd32(20'hB050), 32'h00003046, "ring0 service set IOPL3 only (IF=0, ZF/PF from service)");
      eq32(rd32(20'hB054), 32'h00000047, "CPL3 same-level IRETD at IOPL0 IF0");
      eq32(rd32(20'hB058), 32'h00003247, "CPL3 same-level IRETD at IOPL3 IF0->1");
      eq32(rd32(20'hB090), 32'h0000001B, "same-level IRETD at IOPL0 CS");
      eq32(rd32(20'hB094), 32'h0000001B, "same-level IRETD at IOPL3 CS");
      v = rd32(20'hB05C);
      chk((v & 32'h00000009) == 32'h00000009, "SMSW at CPL3 shows PE and TS");
      v = rd32(20'hB060);
      chk((v & 32'h00000009) == 32'h00000009, "CR0 after ring3 attempts: PE and TS still set");
      eq32(rd32(20'hB064), 32'h0, "CR2 unchanged by ring3 MOV CR2");
      eq32(rd32(20'hB068), 32'h0, "CR3 unchanged by ring3 MOV CR3");
      eq32(rd32(20'hB06C), 32'h0, "DR0 unchanged by ring3 MOV DR0");
      v = rd32(20'hB070);
      chk(v != 32'hDEADBEEF, "TSC high not loaded by ring3 WRMSR");
      chk(v < 32'h00001000, "TSC high small (TSC not reset by ring3 WRMSR)");
      eq32(rd32(20'hB078), 32'h00008B00, "TSS descriptor access byte busy after LTR");
      eq32(rd32(20'hB07C), 32'h00000038, "TR selector after LTR");
      eq32(rd32(20'hB080), 32'hC0000097, "SGDT image: GDTR limit 0x97, base low16 0xC000 unchanged after ring3 LGDT");
      eq32(rd32(20'hB084), 32'h00000000, "SGDT image: GDTR base high16 zero, unchanged after ring3 LGDT");
      eq32(rd32(20'hB088), 32'hD0000467, "SIDT image: IDTR limit 0x467, base low16 0xD000 unchanged after ring3 LIDT");
      eq32(rd32(20'hB08C), 32'h00000000, "SIDT image: IDTR base high16 zero, unchanged after ring3 LIDT");
      // ---- INT 0x80 frame records 0..3 ----
      for (n = 0; n < 4; n = n + 1) begin
        base = 20'hB100 + n*32;
        eq32(rd32(base + 4), 32'h1B, "int80 frame record CS");
        eq32(rd32(base + 12), 32'h00078000, "int80 frame record user ESP");
        eq32(rd32(base + 16), 32'h23, "int80 frame record SS");
        eq32(rd32(base + 20), 32'h0008FFEC, "int80 entry ESP (frame at KERNEL_TOP-20)");
        eq32(rd32(base + 24), 32'h08, "int80 live CS ring0");
        eq32(rd32(base + 28), 32'h10, "int80 live SS ring0");
      end
      // Pushed EFLAGS is the pre-service value: IOPL3 on all four calls,
      // IF=1 on calls 1-3, IF=0 on call 4 (user CLI at IOPL3).
      chk((rd32(20'hB100 + 0*32 + 8) & 32'h0000_3200) == 32'h0000_3200, "int80 call1 (interrupt gate) pushed IF=1 IOPL=3, live IF=0");
      chk((rd32(20'hB100 + 1*32 + 8) & 32'h0000_3200) == 32'h0000_3200, "int80 call2 (trap gate) pushed IF=1 IOPL=3");
      chk((rd32(20'hB100 + 2*32 + 8) & 32'h0000_3200) == 32'h0000_3200, "int80 call3 (trap gate) pushed IF=1 IOPL=3");
      chk((rd32(20'hB100 + 3*32 + 8) & 32'h0000_3200) == 32'h0000_3000, "int80 call4 (trap gate IF0) pushed IF=0 IOPL=3");
      chk(rd32(20'hB100 + 0*32 + 0) != 32'h0, "int80 call1 saved EIP non-zero");
      // ---- final five-dword frame at 0x8FFEC (last INT 0x80 svc 0x300) ----
      base = 20'hB100 + 11*32;
      eq32(rd32(20'h8FFEC), rd32(base + 0), "final stack frame EIP == recorded frame EIP");
      eq32(rd32(20'h8FFF0), 32'h0000001B, "final stack frame CS");
      eq32(rd32(20'h8FFF4), 32'h00003202, "final stack frame EFLAGS");
      eq32(rd32(20'h8FFF8), 32'h00078000, "final stack frame user ESP");
      eq32(rd32(20'h8FFFC), 32'h00000023, "final stack frame SS");
      eq32(rd32(base + 8), 32'h00003202, "final recorded frame EFLAGS");
      // ---- stack sentinels ----
      for (n = 0; n < 16; n = n + 1) begin
        eq32(rd32(20'h8FF80 + n*4), 32'hA5A5A5A5, "kernel stack sentinel untouched");
        eq32(rd32(20'h78000 + n*4), 32'h5A5A5A5A, "user stack sentinel untouched");
      end
      $display("BATCH4A_CHECK test=ring3 PASS");
    end else if (testname == "tss") begin
      eq32(rd32(20'hB000), 32'h5A5A1234, "tss OBS_SIG success");
      chk(dut.state_q == 4'd5, "tss ended in S_HALT");
      eq32(rd32(20'hB00C), 32'd4, "tss exactly four LTR faults recorded");
      // log: (vector,error) in fault order
      eq32(rd32(20'hB100 + 0*8 + 0), 32'd10, "LTR short-limit vector #TS");
      eq32(rd32(20'hB100 + 0*8 + 4), 32'h00000030, "LTR short-limit error (src&~3)=0x30");
      eq32(rd32(20'hB100 + 1*8 + 0), 32'd13, "LTR TSS16 type1 vector #GP");
      eq32(rd32(20'hB100 + 1*8 + 4), 32'h00000038, "LTR TSS16 type1 error (src&~3)=0x38");
      eq32(rd32(20'hB100 + 2*8 + 0), 32'd13, "LTR busy type0xB vector #GP");
      eq32(rd32(20'hB100 + 2*8 + 4), 32'h00000040, "LTR busy type0xB error (src&~3)=0x40");
      eq32(rd32(20'hB100 + 3*8 + 0), 32'd11, "LTR not-present vector #NP");
      eq32(rd32(20'hB100 + 3*8 + 4), 32'h00000048, "LTR not-present error (src&~3)=0x48");
      eq32(rd32(20'hB004), 32'd11, "tss last vector recorded #NP");
      eq32(rd32(20'hB008), 32'h00000048, "tss last error recorded 0x48");
      // failed LTRs must not write busy or TR
      eq32(rd32(20'hB808), 32'h00000000, "TR still 0 after all failed LTRs");
      eq32(rd32(20'hC000 + 6*8 + 4), 32'h00008900, "short-limit TSS access unchanged (not busy)");
      eq32(rd32(20'hC000 + 7*8 + 4), 32'h00008100, "TSS16 access unchanged (not busy)");
      eq32(rd32(20'hC000 + 8*8 + 4), 32'h00008B00, "busy TSS access unchanged");
      eq32(rd32(20'hC000 + 9*8 + 4), 32'h00000900, "not-present TSS access unchanged");
      // valid LTR commits busy and TR
      eq32(rd32(20'hB800), 32'h00008B00, "valid LTR 0x28 sets descriptor busy bit");
      eq32(rd32(20'hB804), 32'h00000028, "valid LTR 0x28 commits TR=0x28");
      eq32(rd32(20'hC000 + 5*8 + 4), 32'h00008B00, "in-memory GDT TSS32 descriptor busy after valid LTR");
      $display("BATCH4A_CHECK test=tss PASS");
    end else if (testname == "outer") begin
      eq32(rd32(20'hB000), 32'h5A5A1234, "outer OBS_SIG success");
      chk(dut.state_q == 4'd5, "outer ended in S_HALT");
      $display("BATCH4A_CHECK test=outer PASS");
    end else if (testname == "neg_iret") begin
      // Outer IRETD negative matrix: 22 faulting candidates, each raises once
      // on the ring0 stack, commits nothing, and is resumed by the logger.
      eq32(rd32(20'hB000), 32'h5A5A1234, "neg_iret OBS_SIG success");
      chk(dut.state_q == 4'd5, "neg_iret ended in S_HALT");
      eq32(rd32(20'h21000), 32'd22, "neg_iret exactly 22 faults logged");
      chk(exc_seen == 22, "neg_iret hardware exception-trace event count");
      chk(forbid_hits == 0, "neg_iret target EIP 0x1800 never executed");
      for (n = 0; n < 22; n = n + 1) begin
        base = 20'h20000 + n*64;
        eq32(rd32(base + 0), 32'h00000202, "neg_iret snapshot EFLAGS unchanged");
        eq32(rd32(base + 4), 32'h77777777, "neg_iret snapshot EDI");
        eq32(rd32(base + 8), 32'h66666666, "neg_iret snapshot ESI");
        eq32(rd32(base + 12), 32'h55555555, "neg_iret snapshot EBP");
        eq32(rd32(base + 16), 32'h0008F000, "neg_iret snapshot ESP=FRAME");
        eq32(rd32(base + 20), 32'h44444444, "neg_iret snapshot EBX");
        eq32(rd32(base + 24), 32'h33333333, "neg_iret snapshot EDX");
        eq32(rd32(base + 28), 32'h22222222, "neg_iret snapshot ECX");
        eq32(rd32(base + 32), 32'h11111111, "neg_iret snapshot EAX");
        eq32(rd32(base + 36), 32'h00000008, "neg_iret snapshot CS");
        eq32(rd32(base + 40), 32'h00000010, "neg_iret snapshot SS");
        eq32(rd32(base + 44), 32'h00000010, "neg_iret snapshot DS");
        eq32(rd32(base + 48), 32'h00000000, "neg_iret snapshot CPL");
        // Hardware exception trace vector/error/saved EIP.
        if (n == 4) begin
          chk(exc_vec_log[n] == 8'd11, "neg_iret case5 trace vector #NP");
          eq32({24'd0, exc_err_log[n]}, 32'h00000028, "neg_iret case5 trace error 0x28");
        end else if (n >= 12) begin
          chk(exc_vec_log[n] == 8'd12, "neg_iret SS case trace vector #SS");
          case (n)
            12: eq32({24'd0, exc_err_log[n]}, 32'h00000000, "neg_iret case13 err 0");
            13: eq32({24'd0, exc_err_log[n]}, 32'h00000000, "neg_iret case14 err 0");
            14: eq32({24'd0, exc_err_log[n]}, 32'h00000080, "neg_iret case15 err 0x80");
            15: eq32({24'd0, exc_err_log[n]}, 32'h00000024, "neg_iret case16 err 0x24");
            16: eq32({24'd0, exc_err_log[n]}, 32'h00000050, "neg_iret case17 err 0x50");
            17: eq32({24'd0, exc_err_log[n]}, 32'h00000058, "neg_iret case18 err 0x58");
            18: eq32({24'd0, exc_err_log[n]}, 32'h00000018, "neg_iret case19 err 0x18");
            19: eq32({24'd0, exc_err_log[n]}, 32'h00000010, "neg_iret case20 err 0x10");
            20: eq32({24'd0, exc_err_log[n]}, 32'h00000020, "neg_iret case21 err 0x20");
            default: eq32({24'd0, exc_err_log[n]}, 32'h00000020, "neg_iret case22 err 0x20");
          endcase
        end else begin
          chk(exc_vec_log[n] == 8'd13, "neg_iret CS case trace vector #GP");
          case (n)
            0: eq32({24'd0, exc_err_log[n]}, 32'h00000000, "neg_iret case1 err 0");
            1: eq32({24'd0, exc_err_log[n]}, 32'h00000000, "neg_iret case2 err 0");
            2: eq32({24'd0, exc_err_log[n]}, 32'h00000080, "neg_iret case3 err 0x80");
            3: eq32({24'd0, exc_err_log[n]}, 32'h0000001C, "neg_iret case4 err 0x1C");
            5: eq32({24'd0, exc_err_log[n]}, 32'h00000008, "neg_iret case6 err 0x08");
            6: eq32({24'd0, exc_err_log[n]}, 32'h00000010, "neg_iret case7 err 0x10");
            7: eq32({24'd0, exc_err_log[n]}, 32'h00000030, "neg_iret case8 exec-only err 0x30");
            8: eq32({24'd0, exc_err_log[n]}, 32'h00000038, "neg_iret case9 err 0x38");
            9: eq32({24'd0, exc_err_log[n]}, 32'h00000040, "neg_iret case10 err 0x40");
            10: eq32({24'd0, exc_err_log[n]}, 32'h00000048, "neg_iret case11 err 0x48");
            default: eq32({24'd0, exc_err_log[n]}, 32'h00000080, "neg_iret case12 err 0x80");
          endcase
        end
        eq32({24'd0, exc_has_log[n]}, 32'h1, "neg_iret fault has error code");
        // Fault log written by the ring0 handler: saved EIP matches trace.
        eq32(rd32(20'h30000 + n*32 + 8), exc_saved_log[n], "neg_iret handler saved EIP == trace saved EIP");
        eq32(rd32(20'h30000 + n*32 + 12), 32'h00000008, "neg_iret handler frame CS ring0");
        eq32(rd32(20'h30000 + n*32 + 16), 32'h00000202, "neg_iret handler frame EFLAGS");
      end
      eq32(rd32(20'h30000 + 7*32 + 0), 32'd13, "neg_iret execute-only case logged vector");
      eq32(rd32(20'h30000 + 7*32 + 4), 32'h00000030, "neg_iret execute-only case logged error 0x30");
      $display("BATCH4A_CHECK test=neg_iret PASS");
    end else if (testname == "neg_gate") begin
      // Execute-only code targets: (A) software INT through gate to CS=0x33
      // and (B) ring3 same-level IRETD with CS=0x33. Both must #GP(0x30),
      // commit nothing, and be delivered to the ring0 handler.
      eq32(rd32(20'hB000), 32'h5A5A1234, "neg_gate OBS_SIG success");
      chk(dut.state_q == 4'd5, "neg_gate ended in S_HALT");
      eq32(rd32(20'hB010), 32'd2, "neg_gate exactly two faults logged");
      chk(exc_seen == 2, "neg_gate hardware exception-trace event count");
      // Hardware trace: both are ring3-origin #GP with error 0x30.
      chk(exc_vec_log[0] == 8'd13, "neg_gate A hardware trace vector #GP");
      eq32({24'd0, exc_err_log[0]}, 32'h00000030, "neg_gate A hardware trace error 0x30");
      eq32({24'd0, exc_has_log[0]}, 32'd1, "neg_gate A has error code");
      chk(exc_vec_log[1] == 8'd13, "neg_gate B hardware trace vector #GP");
      eq32({24'd0, exc_err_log[1]}, 32'h00000030, "neg_gate B hardware trace error 0x30");
      eq32({24'd0, exc_has_log[1]}, 32'd1, "neg_gate B has error code");
      // Handler records.
      eq32(rd32(20'hB100 + 0), 32'd13, "neg_gate A log vector");
      eq32(rd32(20'hB100 + 4), 32'h00000030, "neg_gate A log error 0x30");
      eq32(rd32(20'hB100 + 8), exc_saved_log[0], "neg_gate A log saved EIP == trace (INT instruction)");
      eq32(rd32(20'hB100 + 12), 32'h0000001B, "neg_gate A frame CS ring3");
      eq32(rd32(20'hB100 + 16), 32'h00003202, "neg_gate A frame EFLAGS");
      eq32(rd32(20'hB100 + 20), 32'h00078000, "neg_gate A old user ESP unchanged");
      eq32(rd32(20'hB100 + 24), 32'h00000023, "neg_gate A old SS ring3");
      eq32(rd32(20'hB100 + 32), 32'd13, "neg_gate B log vector");
      eq32(rd32(20'hB100 + 36), 32'h00000030, "neg_gate B log error 0x30");
      eq32(rd32(20'hB100 + 40), exc_saved_log[1], "neg_gate B log saved EIP == trace (IRETD instruction)");
      eq32(rd32(20'hB100 + 44), 32'h0000001B, "neg_gate B frame CS ring3");
      eq32(rd32(20'hB100 + 48), 32'h00003202, "neg_gate B frame EFLAGS");
      eq32(rd32(20'hB100 + 52), 32'h00077FF4, "neg_gate B old user ESP=CAND_ESP");
      eq32(rd32(20'hB100 + 56), 32'h00000023, "neg_gate B old SS ring3");
      // A: no partial commit of INT/segment state; handler restored all GPRs.
      eq32(rd32(20'hB200 + 0), 32'h11111111, "neg_gate A EAX preserved");
      eq32(rd32(20'hB200 + 4), 32'h22222222, "neg_gate A ECX preserved");
      eq32(rd32(20'hB200 + 8), 32'h33333333, "neg_gate A EDX preserved");
      eq32(rd32(20'hB200 + 12), 32'h44444444, "neg_gate A EBX preserved");
      eq32(rd32(20'hB200 + 16), 32'h55555555, "neg_gate A EBP preserved");
      eq32(rd32(20'hB200 + 20), 32'h66666666, "neg_gate A ESI preserved");
      eq32(rd32(20'hB200 + 24), 32'h77777777, "neg_gate A EDI preserved");
      eq32(rd32(20'hB200 + 28), 32'h00078000, "neg_gate A ESP preserved");
      eq32(rd32(20'hB200 + 32), 32'h00003202, "neg_gate A EFLAGS preserved");
      eq32(rd32(20'hB200 + 36), 32'h0000001B, "neg_gate A CS unchanged");
      eq32(rd32(20'hB200 + 40), 32'h00000023, "neg_gate A SS unchanged");
      eq32(rd32(20'hB200 + 44), 32'h00000003, "neg_gate A CPL stays 3");
      // B: same-level IRETD committed nothing.
      eq32(rd32(20'hB240 + 0), 32'h11111111, "neg_gate B EAX preserved");
      eq32(rd32(20'hB240 + 4), 32'h22222222, "neg_gate B ECX preserved");
      eq32(rd32(20'hB240 + 8), 32'h33333333, "neg_gate B EDX preserved");
      eq32(rd32(20'hB240 + 12), 32'h44444444, "neg_gate B EBX preserved");
      eq32(rd32(20'hB240 + 16), 32'h55555555, "neg_gate B EBP preserved");
      eq32(rd32(20'hB240 + 20), 32'h66666666, "neg_gate B ESI preserved");
      eq32(rd32(20'hB240 + 24), 32'h77777777, "neg_gate B EDI preserved");
      eq32(rd32(20'hB240 + 28), 32'h00077FF4, "neg_gate B ESP unchanged (candidate frame ptr)");
      eq32(rd32(20'hB240 + 32), 32'h00003202, "neg_gate B EFLAGS unchanged (IF still 1, IOPL3)");
      eq32(rd32(20'hB240 + 36), 32'h0000001B, "neg_gate B CS still 0x1B");
      eq32(rd32(20'hB240 + 40), 32'h00000023, "neg_gate B SS still 0x23");
      eq32(rd32(20'hB240 + 44), 32'h00000003, "neg_gate B CPL stays 3");
      chk(rd32(20'h77FF4) != 32'h00000000, "neg_gate B candidate slot0 (bug_same_target) non-zero");
      eq32(rd32(20'h77FF8), 32'h00000033, "neg_gate B candidate CS slot unchanged");
      eq32(rd32(20'h77FFC), 32'h00000002, "neg_gate B candidate EFLAGS slot unchanged");
      for (n = 0; n < 124; n = n + 1)
        eq32(rd32(20'h77E00 + n*4), 32'h5A5A5A5A, "neg_gate user stack sentinel below frame untouched");
      for (n = 0; n < 16; n = n + 1)
        eq32(rd32(20'h78000 + n*4), 32'h5A5A5A5A, "neg_gate user stack sentinel above frame untouched");
      $display("BATCH4A_CHECK test=neg_gate PASS");
    end else if (testname == "neg_tss") begin
      // Ring3 software INT 0x80 stack-switch failure through TSS: #TS(error)
      // then failed #TS delivery -> #DF(0) -> terminal S_EXC_HALT. No frame,
      // no commit, ring3 architectural state and both stack sentinels intact.
      eq32(rd32(20'hB000), 32'h00000000, "neg_tss OBS_SIG never written by a handler");
      chk(dut.state_q == 4'd7, "neg_tss ended in S_EXC_HALT");
      chk(dut.df_halt_q == 1'b1, "neg_tss df_halt_q set");
      chk(exc_seen == 2, "neg_tss exactly two hardware exception events");
      chk(exc_vec_log[0] == 8'd10, "neg_tss event0 vector #TS");
      eq32({24'd0, exc_has_log[0]}, 32'd1, "neg_tss event0 has error code");
      eq32({24'd0, exc_err_log[0]}, exp_err, "neg_tss event0 #TS error code");
      eq32(exc_saved_log[0], 32'h00003000, "neg_tss event0 saved EIP = INT at 0x3000");
      chk(exc_vec_log[1] == 8'd8, "neg_tss event1 vector #DF");
      eq32({24'd0, exc_has_log[1]}, 32'd1, "neg_tss event1 has error code");
      eq32({24'd0, exc_err_log[1]}, 32'd0, "neg_tss event1 #DF error 0");
      eq32(exc_saved_log[1], 32'h00003000, "neg_tss event1 saved EIP = INT at 0x3000");
      eq32({30'd0, dut.cpl_q}, 32'd3, "neg_tss CPL stays 3");
      eq32({16'd0, dut.seg_sel_q[1]}, 32'h0000001B, "neg_tss CS stays 0x1B");
      eq32({16'd0, dut.seg_sel_q[2]}, 32'h00000023, "neg_tss SS stays 0x23");
      eq32(dut.gpr_q[4], 32'h00078000, "neg_tss user ESP unchanged");
      chk(forbid_hits == 0, "neg_tss INT at 0x3000 never committed/executed");
      for (n = 0; n < 1040; n = n + 1)
        eq32(rd32(20'h87000 + n*4), 32'hA5A5A5A5, "neg_tss TSS target stack sentinel untouched");
      for (n = 0; n < 80; n = n + 1)
        eq32(rd32(20'h77F00 + n*4), 32'h5A5A5A5A, "neg_tss user old stack sentinel untouched");
      $display("BATCH4A_CHECK test=neg_tss PASS");
    end else begin
      $display("BATCH4A_CHECK test=%s generic run completed (no test-specific checks)", testname);
    end
    $finish;
  end
endmodule
