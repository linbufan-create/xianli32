// tb_xianli32_batch4b_s1.sv -- directed self-test bench for Batch 4B S1.
// Generic runner selected by plusargs: +HEX=<path> +TEST=<name> [+MAXC=<n>]
// [+VERBOSE]. 1 MiB byte RAM, combinational imem 16B/line + dmem with byte
// enables, simple port auto-responder with handshake counter. Snoops marker
// writes to 0xB004 and logs commit trace count and exception-trace events.
// TEST-specific checks read final RAM (observation area + physical pages)
// and verify page-table A/D sentinels for every entry of every table used.
`timescale 1ns/1ps
module tb_xianli32_batch4b_s1;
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
  logic io_done_q = 1'b0;
  logic io_busy_q = 1'b0;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b1), .io_rsp_i(io_rsp),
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
      if (dmem_req.size == 2'b11) begin
        // Atomic 64-bit write contract: low dword from wdata at addr,
        // high dword from wdata_hi at addr+4, both committed on this edge.
        for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
          mem[{dmem_req.addr[19:3], 3'b000} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * wbk));
          mem[{dmem_req.addr[19:3], 3'b000} + 20'd4 + wbk[19:0]] <= 8'(dmem_req.wdata_hi >> (8 * wbk));
        end
      end else begin
        widx = 0;
        for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
          if (dmem_req.be[wbk]) begin
            mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
            widx = widx + 1;
          end
        end
      end
    end
  end

  // Simple port device: one done pulse per request assertion, rdata 0xA5.
  always_comb begin
    io_rsp = '0;
    io_rsp.done = io_done_q;
    io_rsp.rdata = 32'h0000_00A5;
  end
  integer io_count = 0;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      io_done_q <= 1'b0;
      io_busy_q <= 1'b0;
      io_count <= 0;
    end else begin
      io_done_q <= 1'b0;
      if (io_req.valid && !io_busy_q) begin
        io_busy_q <= 1'b1;
        io_done_q <= 1'b1;
        io_count <= io_count + 1;
      end else if (!io_req.valid) begin
        io_busy_q <= 1'b0;
      end
    end
  end

  integer cycle = 0;
  integer tr_count = 0;
  integer exc_seen = 0;
  integer marker_count = 0;
  logic [7:0]  exc_vec_log [0:255];
  logic [31:0] exc_err_log [0:255];
  logic        exc_has_log [0:255];
  logic [31:0] exc_saved_log [0:255];
  logic [31:0] exc_cycle_log [0:255];
  logic [31:0] marker_val_log [0:255];
  logic [31:0] marker_cycle_log [0:255];
  integer ent_i;
  integer ent_j;
  reg [31:0] ent_out;
  reg [31:0] ent_l;
  reg [31:0] ent_alloc;
  reg [31:0] ent_s0;
  reg [31:0] ent_old;
  reg [31:0] ent_chainbase;
  reg [31:0] ent_cr0;
  reg [31:0] ent_bottom;
  reg [31:0] ent_exp;
  reg [31:0] ent_got;

  always_ff @(posedge clk) begin
    if (rst_n) begin
      cycle <= cycle + 1;
      if (trace.valid) begin
        if ($test$plusargs("VERBOSE") && (tr_count < 200))
          $display("TR %0d cycle=%0d eip=%08x len=%0d instr=%030x cr0=%08x cr3=%08x", tr_count, cycle, trace.eip, trace.len, trace.instr, trace.cr0, trace.cr3);
        tr_count <= tr_count + 1;
      end
      if (exc_trace.valid) begin
        exc_vec_log[exc_seen] <= exc_trace.vector;
        exc_err_log[exc_seen] <= exc_trace.error_code;
        exc_has_log[exc_seen] <= exc_trace.has_error;
        exc_saved_log[exc_seen] <= exc_trace.saved_eip;
        exc_cycle_log[exc_seen] <= cycle;
        exc_seen <= exc_seen + 1;
      end
      if (dmem_req.valid && dmem_req.write && (dmem_req.addr[19:2] == 18'h02C01) && (marker_count < 256)) begin
        marker_val_log[marker_count] <= dmem_req.wdata;
        marker_cycle_log[marker_count] <= cycle;
        marker_count <= marker_count + 1;
      end
    end
  end

  function automatic [31:0] rd32(input [19:0] a);
    rd32 = {mem[a + 20'd3], mem[a + 20'd2], mem[a + 20'd1], mem[a]};
  endfunction

  task automatic chk(input logic cond, input string msg);
    begin
      if (!cond) begin
        $display("CHECK FAIL: %s expected=1 actual=%0d", msg, cond);
        $fatal(1);
      end else begin
        $display("CHECK PASS: %s expected=1 actual=%0d", msg, cond);
      end
    end
  endtask

  task automatic eq32(input logic [31:0] actual, input logic [31:0] expv, input string msg);
    begin
      if (actual !== expv) begin
        $display("CHECK FAIL: %s expected=%08x actual=%08x", msg, expv, actual);
        $fatal(1);
      end else begin
        $display("CHECK PASS: %s expected=%08x actual=%08x", msg, expv, actual);
      end
    end
  endtask

  task automatic eqm(input [19:0] a, input [31:0] expv, input string msg);
    begin
      eq32(rd32(a), expv, msg);
    end
  endtask

  // Verify every entry of PD_A, PT0, PT1, PD_B, PT_B. Present entries were
  // installed with A=D=0 (except explicit presets) and the walker must never
  // modify any page-table memory.
  task automatic check_tables(input string tname);
    integer idx;
    logic [31:0] act, expv;
    integer errs;
    logic [19:0] ta;
    errs = 0;
    for (idx = 0; idx < 1024; idx = idx + 1) begin
      case (idx)
        0: expv = 32'h00021003;
        1: expv = 32'h00022003;
        2: expv = 32'h00000080;
        3: expv = 32'h00000083;
        4: expv = 32'h00035083;
        default: expv = 32'h00000000;
      endcase
      ta = 20'h20000 + idx[19:0] * 20'd4;
      act = rd32(ta);
      if (act !== expv) begin
        if (errs < 8) $display("TABLE MISMATCH PD_A[%0d] expected=%08x actual=%08x", idx, expv, act);
        errs = errs + 1;
      end
    end
    if (errs == 0) $display("TABLE PASS: PD_A all 1024 entries unchanged expected=OK actual=OK");
    else begin $display("TABLE FAIL: PD_A errs=%0d expected=0", errs); $fatal(1); end

    errs = 0;
    for (idx = 0; idx < 256; idx = idx + 1) begin
      expv = {idx[19:0], 12'h003};
      ta = 20'h21000 + idx[19:0] * 20'd4;
      act = rd32(ta);
      if (act !== expv) begin
        if (errs < 8) $display("TABLE MISMATCH PT0[%0d] expected=%08x actual=%08x", idx, expv, act);
        errs = errs + 1;
      end
    end
    if (errs == 0) $display("TABLE PASS: PT0 all 256 entries identity|3 no A/D expected=OK actual=OK");
    else begin $display("TABLE FAIL: PT0 errs=%0d expected=0", errs); $fatal(1); end

    errs = 0;
    for (idx = 0; idx < 1024; idx = idx + 1) begin
      case (idx)
        0: expv = 32'h00021003;
        1: expv = 32'h00025003;
        default: expv = 32'h00000000;
      endcase
      ta = 20'h24000 + idx[19:0] * 20'd4;
      act = rd32(ta);
      if (act !== expv) begin
        if (errs < 8) $display("TABLE MISMATCH PD_B[%0d] expected=%08x actual=%08x", idx, expv, act);
        errs = errs + 1;
      end
    end
    if (errs == 0) $display("TABLE PASS: PD_B all 1024 entries unchanged expected=OK actual=OK");
    else begin $display("TABLE FAIL: PD_B errs=%0d expected=0", errs); $fatal(1); end

    errs = 0;
    for (idx = 0; idx < 256; idx = idx + 1) begin
      if (idx == 32) expv = 32'h00033003;
      else expv = 32'h00000000;
      ta = 20'h25000 + idx[19:0] * 20'd4;
      act = rd32(ta);
      if (act !== expv) begin
        if (errs < 8) $display("TABLE MISMATCH PT_B[%0d] expected=%08x actual=%08x", idx, expv, act);
        errs = errs + 1;
      end
    end
    if (errs == 0) $display("TABLE PASS: PT_B all 256 entries unchanged expected=OK actual=OK");
    else begin $display("TABLE FAIL: PT_B errs=%0d expected=0", errs); $fatal(1); end

    errs = 0;
    for (idx = 0; idx < 256; idx = idx + 1) begin
      expv = 32'h00000000;
      if (tname == "basic") begin
        case (idx)
          16'h00: expv = 32'h00030003;
          16'h10: expv = 32'h00031003;
          16'h20: expv = 32'h00032003;
          16'h30: expv = 32'h00034063;
          16'h40: expv = 32'h00034080;
          16'h41: expv = 32'h00034083;
          16'h42: expv = 32'h00034081;
          16'h43: expv = 32'h00039007;
          16'h50: expv = 32'h00035021;
          16'h60: expv = 32'h00036003;
          16'h70: expv = 32'h00036003;
          default: expv = 32'h00000000;
        endcase
      end else if (tname == "faults") begin
        case (idx)
          16'h00: expv = 32'h00030003;
          16'h10: expv = 32'h00031003;
          16'h20: expv = 32'h00032003;
          16'h30: expv = 32'h00034063;
          16'h40: expv = 32'h00038003;
          16'h41: expv = 32'h00034083;
          16'h42: expv = 32'h00034081;
          16'h43: expv = 32'h00039007;
          16'h50: expv = 32'h00035021;
          16'h60: expv = 32'h0003A003;
          16'h61: expv = 32'h0003B003;
          16'h62: expv = 32'h00035001;
          16'h70: expv = 32'h00036003;
          default: expv = 32'h00000000;
        endcase
      end
      ta = 20'h22000 + idx[19:0] * 20'd4;
      act = rd32(ta);
      if (act !== expv) begin
        if (errs < 12) $display("TABLE MISMATCH PT1[0x%02x] expected=%08x actual=%08x", idx, expv, act);
        errs = errs + 1;
      end
    end
    if (errs == 0) $display("TABLE PASS: PT1 all 256 entries unchanged incl A/D presets expected=OK actual=OK");
    else begin $display("TABLE FAIL: PT1 errs=%0d expected=0", errs); $fatal(1); end
  endtask

  integer k, n, base;
  logic [31:0] v, eip, err, cr2, vec;
  logic [31:0] exp_eip;
  string hexfile, testname;
  integer maxc;
  logic done;

  initial begin
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/batch4b_s1_basic.hex";
    if (!$value$plusargs("TEST=%s", testname)) testname = "basic";
    if (!$value$plusargs("MAXC=%d", maxc)) maxc = 20000000;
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
      $display("RESULT FAIL: timeout test=%s state=%0d tr=%0d exc_seen=%0d marker=%08x sig=%08x", testname, dut.state_q, tr_count, exc_seen, rd32(20'hB004), rd32(20'hB000));
      $display("DBG pc=%08x csbase=%08x insn_start=%08x state=%0d mmu_state=%0d dec_active=%0d cpl=%0d cr0=%08x cr3=%08x", dut.pc_q, dut.seg_base_q[1], dut.insn_start_q, dut.state_q, dut.u_mmu.state_q, dut.dec_active_q, dut.cpl_q, dut.cr0_q, dut.cr3_q);
      $fatal(1);
    end
    $display("SUMMARY test=%s cycles=%0d tr=%0d state=%0d sig=%08x marker=%08x exc_events=%0d obs_cnt=%0d io_count=%0d", testname, cycle, tr_count, dut.state_q, rd32(20'hB000), rd32(20'hB004), exc_seen, rd32(20'hB008), io_count);
    for (n = 0; n < marker_count; n = n + 1)
      $display("MARKER #%0d cycle=%0d value=%08x", n, marker_cycle_log[n], marker_val_log[n]);
    for (n = 0; n < exc_seen; n = n + 1)
      $display("EXCTRACE #%0d cycle=%0d vec=%0d has_error=%0d error_code=%08x saved_eip=%08x", n, exc_cycle_log[n], exc_vec_log[n], exc_has_log[n], exc_err_log[n], exc_saved_log[n]);
    for (n = 0; n < rd32(20'hB008) && n < 64; n = n + 1) begin
      $display("PFLOG #%0d vec=%0d err=%08x cr2=%08x saved_eip=%08x", n,
        rd32(20'hB100 + n*16), rd32(20'hB104 + n*16), rd32(20'hB108 + n*16), rd32(20'hB10C + n*16));
    end

    chk(dut.state_q == 4'd5, {testname, " ended in S_HALT"});
    eqm(20'hB000, 32'h5A5A1234, {testname, " OBS_SIG success"});
    chk(marker_count > 0, {testname, " marker writes observed"});
    eq32(marker_val_log[marker_count-1], 32'h000000EE, {testname, " final marker EE"});

    if (testname == "basic") begin
      // markers sequence
      chk(marker_count == 11, "basic marker count");
      eq32(marker_val_log[0], 32'h00, "marker[0] init");
      eq32(marker_val_log[1], 32'h00, "marker[1] after PG enable");
      eq32(marker_val_log[2], 32'h01, "marker[2] after basic identity ops");
      eq32(marker_val_log[3], 32'h02, "marker[3] after CR3 roots");
      eq32(marker_val_log[4], 32'h03, "marker[4] before RO fault");
      eq32(marker_val_log[5], 32'h04, "marker[5] after A/D pages");
      eq32(marker_val_log[6], 32'h05, "marker[6] after CR0 rules");
      eq32(marker_val_log[7], 32'h06, "marker[7] before remap");
      eq32(marker_val_log[8], 32'h07, "marker[8] after remap");
      eq32(marker_val_log[9], 32'h08, "marker[9] pre-final");
      eq32(marker_val_log[10], 32'hEE, "marker[10] final");
      // reset/CR state
      eqm(20'hB600, 32'h60000011, "CR0 after boot PE (reset 0x60000010 | PE)");
      eqm(20'hB604, 32'h00000000, "CR2 reset value");
      eqm(20'hB608, 32'h00000000, "CR3 reset value");
      eqm(20'hB60C, 32'hE0000011, "CR0 after PG enable (PG=1,PE=1,WP=0)");
      eqm(20'hB610, 32'h00000037, "identity ALU loop sum 1..10");
      eqm(20'hB614, 32'h22334455, "identity CALL/RET stack");
      for (k = 0; k < 8; k = k + 1)
        eq32(rd32(20'h10100 + k*4), 32'h10203040 + k*32'h01010101, "identity REP MOVSD dest dword");
      // CR3 roots
      eqm(20'hB618, 32'h00020000, "CR3 root A readback");
      eqm(20'hB61C, 32'hAAAAAAAA, "root A linear 0x00420000 -> phys 0x32000");
      eqm(20'hB620, 32'hAAAAAAAA, "root A same-value CR3 reload x2 keeps mapping");
      eqm(20'hB624, 32'h00024000, "CR3 root B readback");
      eqm(20'hB628, 32'hBBBBBBBB, "root B linear 0x00420000 -> phys 0x33000");
      eqm(20'hB62C, 32'hBBBBBBBB, "root B same-value CR3 reload keeps mapping");
      eqm(20'hB630, 32'hBBBBBBBB, "root B INVLPG no-op mapping stable");
      eqm(20'hB634, 32'h00024000, "CR3 unchanged after reserved bit5 #GP");
      eqm(20'hB63C, 32'h00024000, "CR3 unchanged after reserved bit11 #GP");
      eqm(20'hB638, 32'h00020008, "CR3 bits4:3 stored, low bits zero, root aligned");
      eqm(20'hB710, 32'hAAAAAAAA, "switch back root A sees A data");
      eqm(20'h33004, 32'h0B0B0B0B, "root B write landed in phys 0x33004");
      eqm(20'h32004, 32'h00000000, "root A phys 0x32004 untouched by root B write");
      // WP / RO
      eqm(20'hB640, 32'hAABBCCDD, "WP=0 ring0 write to RO present page succeeds");
      eqm(20'hB644, 32'h00035021, "RO PTE after WP=0 write (D not set)");
      eqm(20'h35010, 32'hAABBCCDD, "RO page physical write visible");
      eqm(20'hB648, 32'hE0010011, "CR0 WP=1 set");
      eqm(20'hB64C, 32'hAABBCCDD, "WP=1 read of RO page succeeds");
      eqm(20'hB650, 32'hAABBCCDD, "WP=1 RO write fault left memory unchanged");
      eqm(20'hB654, 32'h00035021, "RO PTE after WP=1 fault unchanged");
      eqm(20'hB658, 32'hE0000011, "CR0 WP cleared");
      eqm(20'h35010, 32'hAABBCCDD, "RO page physical value unchanged");
      // A/D pages + user page
      eqm(20'hB65C, 32'h13579BDF, "A/D preset PTE page read works");
      eqm(20'hB700, 32'h600DF00D, "A/D preset PTE page write readback");
      eqm(20'hB660, 32'h00034063, "A/D preset PTE unchanged after rw");
      eqm(20'h34008, 32'h600DF00D, "A/D page physical write visible");
      eqm(20'hB664, 32'h0000C0DE, "U/S=1 page readable at CPL0");
      eqm(20'hB704, 32'h0000BEEF, "U/S=1 RW page writable at CPL0");
      eqm(20'hB668, 32'h00039007, "A=0,D=0 U/S PTE unchanged after rw");
      eqm(20'hB66C, 32'h12345678, "U/S=1 RW page written under WP=1 by ring0");
      eqm(20'h39008, 32'h12345678, "user page physical write visible");
      // CR0 rules
      eqm(20'hB670, 32'hE0000011, "CR0 unchanged after reserved bit6 #GP");
      eqm(20'hB674, 32'hE0000011, "CR0 unchanged after PG=1&&PE=0 #GP");
      eqm(20'hB678, 32'hE0000011, "CR0 unchanged after oldPG&&!newPE #GP");
      eqm(20'hB67C, 32'hE0010011, "CR0 legal direct write with WP=1");
      eqm(20'hB680, 32'h60010011, "CR0 legal clear PG keeping WP");
      eqm(20'hB684, 32'h0F0F0F0F, "unpaged flat read/write works after PG cleared");
      eqm(20'hB688, 32'hE0010011, "CR0 re-enable PG");
      eqm(20'hB68C, 32'hAAAAAAAA, "paging remap active after PG re-enable");
      eqm(20'hB690, 32'hE0000011, "CR0 legal clear WP direct write");
      eqm(20'hB694, 32'hE0000015, "LMSW 0x0005: bits3:1=010, PE sticky, bit4 kept, PG/WP kept");
      eqm(20'hB698, 32'hE0000011, "LMSW 0x0000: PE sticky, PG/WP kept");
      eqm(20'hB69C, 32'h00000011, "SMSW low 16 bits of CR0");
      eqm(20'hB6A0, 32'hE0000011, "CR0 final restored state");
      eqm(20'hB708, 32'hAAAAAAAA, "paging still active after LMSW");
      // CR2 semantics
      eqm(20'hB6A4, 32'h00450010, "CR2 retains #PF address across three #GP faults");
      eqm(20'hB6A8, 32'h12345678, "MOV CR2 write stores raw value");
      eqm(20'hB6AC, 32'h12345678, "CR2 unchanged by later #GP");
      eqm(20'hB6B0, 32'h00450020, "CR2 updated by #PF to faulting linear address");
      eqm(20'hB70C, 32'hCCCCCCCC, "second RO fault left memory unchanged");
      eqm(20'hB6B4, 32'h00020000, "CR3 final root A");
      eqm(20'hB6B8, 32'h00035021, "RO PTE final unchanged (D never set)");
      // remap execution
      eqm(20'hB6E0, 32'hBBBBCCCC, "remap blob read phys 0x32000 and wrote 0x32010");
      eqm(20'hB6E4, 32'h55667788, "remap blob stack push/pop at remapped linear stack");
      eqm(20'hB6E8, 32'h00410020, "remap blob ESP inside linear 0x00410000 page");
      eqm(20'hB6EC, 32'h55667788, "remap stack push landed at physical 0x3101C");
      eqm(20'h32010, 32'hBBBBCCCC, "remap data write physical 0x32010");
      eqm(20'h32000, 32'hAAAAAAAA, "remap data source physical 0x32000 unchanged");
      eqm(20'h32018, 32'h00410020, "remap recorded ESP physical 0x32018");
      eqm(20'h31020, 32'h00000000, "remap stack above ESP untouched");
      // exception log: 8 events
      eq32(rd32(20'hB008), 32'd8, "basic exception log count");
      eq32(exc_seen, 32'd8, "basic hardware exception-trace event count");
      // #0 CR3 bit5 GP
      eq32(rd32(20'hB100 + 0*16), 32'd13, "exc0 vec #GP");
      eq32(rd32(20'hB104 + 0*16), 32'h0, "exc0 error code 0");
      eq32(rd32(20'hB108 + 0*16), 32'h0, "exc0 CR2 still reset 0");
      eq32(rd32(20'hB10C + 0*16), rd32(20'hB6C0), "exc0 saved EIP == mov cr3 instr start (bit5)");
      chk(rd32(20'hB6C0) != 0 && rd32(20'hB6C0) < 32'hB000, "exc0 expected EIP label sane");
      // #1 CR3 bit11 GP
      eq32(rd32(20'hB100 + 1*16), 32'd13, "exc1 vec #GP");
      eq32(rd32(20'hB104 + 1*16), 32'h0, "exc1 error code 0");
      eq32(rd32(20'hB108 + 1*16), 32'h0, "exc1 CR2 still reset 0");
      eq32(rd32(20'hB10C + 1*16), rd32(20'hB6DC), "exc1 saved EIP == mov cr3 instr start (bit11)");
      chk(rd32(20'hB10C + 1*16) > rd32(20'hB10C + 0*16), "exc1 second mov cr3 later than first");
      // #2 RO write PF under WP=1
      eq32(rd32(20'hB100 + 2*16), 32'd14, "exc2 vec #PF");
      eq32(rd32(20'hB104 + 2*16), 32'h00000003, "exc2 error P=1 W=1 RSVD=0");
      eq32(rd32(20'hB108 + 2*16), 32'h00450010, "exc2 CR2 exact RO write line");
      eq32(rd32(20'hB10C + 2*16), rd32(20'hB6C4), "exc2 saved EIP == mov [RO] instr start");
      // #3-#5 bad CR0 GPs
      eq32(rd32(20'hB100 + 3*16), 32'd13, "exc3 vec #GP CR0 bit6");
      eq32(rd32(20'hB104 + 3*16), 32'h0, "exc3 error code 0");
      eq32(rd32(20'hB108 + 3*16), 32'h00450010, "exc3 CR2 preserved across #GP");
      eq32(rd32(20'hB10C + 3*16), rd32(20'hB6C8), "exc3 saved EIP == mov cr0 instr start");
      eq32(rd32(20'hB100 + 4*16), 32'd13, "exc4 vec #GP PG=1&&PE=0");
      eq32(rd32(20'hB104 + 4*16), 32'h0, "exc4 error code 0");
      eq32(rd32(20'hB108 + 4*16), 32'h00450010, "exc4 CR2 preserved across #GP");
      eq32(rd32(20'hB10C + 4*16), rd32(20'hB6CC), "exc4 saved EIP == mov cr0 instr start");
      eq32(rd32(20'hB100 + 5*16), 32'd13, "exc5 vec #GP oldPG&&!newPE");
      eq32(rd32(20'hB104 + 5*16), 32'h0, "exc5 error code 0");
      eq32(rd32(20'hB108 + 5*16), 32'h00450010, "exc5 CR2 preserved across #GP");
      eq32(rd32(20'hB10C + 5*16), rd32(20'hB6D0), "exc5 saved EIP == mov cr0 instr start");
      // #6 CR0 bad4 after MOV CR2
      eq32(rd32(20'hB100 + 6*16), 32'd13, "exc6 vec #GP CR0 bad after CR2 write");
      eq32(rd32(20'hB104 + 6*16), 32'h0, "exc6 error code 0");
      eq32(rd32(20'hB108 + 6*16), 32'h12345678, "exc6 CR2 holds MOV CR2 value, not changed by #GP");
      eq32(rd32(20'hB10C + 6*16), rd32(20'hB6D4), "exc6 saved EIP == mov cr0 instr start");
      // #7 RO2 write PF
      eq32(rd32(20'hB100 + 7*16), 32'd14, "exc7 vec #PF RO write 0x00450020");
      eq32(rd32(20'hB104 + 7*16), 32'h00000003, "exc7 error P=1 W=1 RSVD=0");
      eq32(rd32(20'hB108 + 7*16), 32'h00450020, "exc7 CR2 exact 0x00450020");
      eq32(rd32(20'hB10C + 7*16), rd32(20'hB6D8), "exc7 saved EIP == mov [RO+0x20] instr start");
      // hardware exc trace agrees with handler log
      for (k = 0; k < 8; k = k + 1) begin
        eq32({24'd0, exc_vec_log[k]}, rd32(20'hB100 + k*16), "EXCTRACE vec matches PFLOG");
        eq32(exc_err_log[k], rd32(20'hB104 + k*16), "EXCTRACE error code matches PFLOG");
        eq32(exc_saved_log[k], rd32(20'hB10C + k*16), "EXCTRACE saved_eip matches PFLOG");
      end
      eq32(io_count, 32'd0, "basic no port handshakes");
      check_tables(testname);
    end else if (testname == "faults") begin
      logic [31:0] fx_vec [0:21];
      logic [31:0] fx_err [0:21];
      logic [31:0] fx_cr2 [0:21];
      fx_vec[0] = 14; fx_err[0] = 32'h2; fx_cr2[0] = 32'h00411000;
      fx_vec[1] = 14; fx_err[1] = 32'h2; fx_cr2[1] = 32'h0046FFFC;
      fx_vec[2] = 14; fx_err[2] = 32'h2; fx_cr2[2] = 32'h00471000;
      fx_vec[3] = 14; fx_err[3] = 32'h3; fx_cr2[3] = 32'h00450000;
      fx_vec[4] = 14; fx_err[4] = 32'h3; fx_cr2[4] = 32'h00450000;
      fx_vec[5] = 14; fx_err[5] = 32'h0; fx_cr2[5] = 32'h00440000;
      fx_vec[6] = 14; fx_err[6] = 32'h0; fx_cr2[6] = 32'h00800000;
      fx_vec[7] = 14; fx_err[7] = 32'h2; fx_cr2[7] = 32'h00800000;
      fx_vec[8] = 14; fx_err[8] = 32'h10; fx_cr2[8] = 32'h00800000;
      fx_vec[9] = 14; fx_err[9] = 32'h9; fx_cr2[9] = 32'h00C00000;
      fx_vec[10] = 14; fx_err[10] = 32'hB; fx_cr2[10] = 32'h00C00004;
      fx_vec[11] = 14; fx_err[11] = 32'h19; fx_cr2[11] = 32'h00C00000;
      fx_vec[12] = 14; fx_err[12] = 32'h9; fx_cr2[12] = 32'h01000000;
      fx_vec[13] = 14; fx_err[13] = 32'h0; fx_cr2[13] = 32'h00440124;
      fx_vec[14] = 14; fx_err[14] = 32'h2; fx_cr2[14] = 32'h00440124;
      fx_vec[15] = 14; fx_err[15] = 32'h10; fx_cr2[15] = 32'h00440120;
      fx_vec[16] = 14; fx_err[16] = 32'h9; fx_cr2[16] = 32'h00441000;
      fx_vec[17] = 14; fx_err[17] = 32'hB; fx_cr2[17] = 32'h00441004;
      fx_vec[18] = 14; fx_err[18] = 32'h19; fx_cr2[18] = 32'h00441000;
      fx_vec[19] = 14; fx_err[19] = 32'hB; fx_cr2[19] = 32'h00442000;
      fx_vec[20] = 14; fx_err[20] = 32'h10; fx_cr2[20] = 32'h00461000;
      fx_vec[21] = 14; fx_err[21] = 32'h2; fx_cr2[21] = 32'h00440000;
      // markers: boot 00, start 00, 01..07, EE (same convention as basic)
      chk(marker_count == 10, "faults marker count");
      eq32(marker_val_log[0], 32'h00, "faults marker[0] boot");
      eq32(marker_val_log[1], 32'h00, "faults marker[1] start");
      eq32(marker_val_log[2], 32'h01, "faults marker[2] paging on");
      eq32(marker_val_log[3], 32'h02, "faults marker[3] zero-commit group");
      eq32(marker_val_log[4], 32'h03, "faults marker[4] cmpxchg8b");
      eq32(marker_val_log[5], 32'h04, "faults marker[5] PDE faults");
      eq32(marker_val_log[6], 32'h05, "faults marker[6] PTE faults");
      eq32(marker_val_log[7], 32'h06, "faults marker[7] boundary success");
      eq32(marker_val_log[8], 32'h07, "faults marker[8] retry");
      eq32(marker_val_log[9], 32'hEE, "faults marker[9] final");
      // zero-commit observations
      eqm(20'hB800, rd32(20'hB804), "faults PUSHAD: EFLAGS unchanged across #PF");
      eqm(20'hB808, 32'h00470014, "faults PUSHAD: ESP unchanged by faulting pushad");
      eqm(20'hB80C, 32'hAAAA0001, "faults PUSHAD: EAX preserved");
      eqm(20'hB810, 32'hCCCC0003, "faults PUSHAD: ECX preserved");
      eqm(20'hB814, 32'hDDDD0004, "faults PUSHAD: EDX preserved");
      eqm(20'hB818, 32'hBBBB0002, "faults PUSHAD: EBX preserved");
      eqm(20'hB81C, 32'h12340007, "faults PUSHAD: EBP preserved");
      eqm(20'hB820, 32'hEEEE0005, "faults PUSHAD: ESI preserved");
      eqm(20'hB824, 32'hFFFF0006, "faults PUSHAD: EDI preserved");
      // Same-CPL #PF frame occupies linear 0x470004..0x470013 (phys
      // 0x36004..0x36013); linear 0x470000 (phys 0x36000) holds the 5th
      // pushad slot (original ESP). Under zero-commit it must still be the
      // sentinel rather than 0x00470014.
      eqm(20'h36000, 32'h51515151, "faults PUSHAD: fifth push not committed");
      eqm(20'h36004, 32'h00000002, "faults PUSHAD: #PF frame error code");
      eqm(20'h36008, 32'h00001376, "faults PUSHAD: #PF frame resume EIP written by handler");
      eqm(20'h3600C, 32'h00000008, "faults PUSHAD: #PF frame CS");
      // cross-page store zero commit
      eqm(20'h310FC, 32'h00000000, "faults cross-page store: first page (incl 0x310FE/F) untouched");
      // REP iteration boundary
      eqm(20'hB888, 32'h00000002, "faults REP MOVSD: ECX counts remaining iterations");
      eqm(20'hB88C, 32'h00010008, "faults REP MOVSD: ESI advanced by completed iterations");
      eqm(20'hB890, 32'h00471000, "faults REP MOVSD: EDI at faulting destination");
      eqm(20'h36FF8, 32'h33333331, "faults REP MOVSD: iteration0 commit visible");
      eqm(20'h36FFC, 32'h33333332, "faults REP MOVSD: iteration1 commit visible");
      // CMPXCHG8B cases
      eqm(20'hB828, 32'h00000000, "faults CMPXCHG8B unequal: ZF=0");
      eqm(20'hB82C, 32'h11223344, "faults CMPXCHG8B unequal: EAX reloaded");
      eqm(20'hB830, 32'h55667788, "faults CMPXCHG8B unequal: EDX reloaded");
      eqm(20'hB834, 32'h88888888, "faults CMPXCHG8B unequal: EBX unchanged");
      eqm(20'hB838, 32'h99999999, "faults CMPXCHG8B unequal: ECX unchanged");
      eqm(20'hB83C, 32'h11223344, "faults CMPXCHG8B equal WP1 fault: EAX unchanged");
      eqm(20'hB840, 32'h55667788, "faults CMPXCHG8B equal WP1 fault: EDX unchanged");
      eqm(20'hB844, 32'hCAFEBABE, "faults CMPXCHG8B equal WP1 fault: EBX unchanged");
      eqm(20'hB848, 32'h0BADF00D, "faults CMPXCHG8B equal WP1 fault: ECX unchanged");
      eqm(20'hB84C, 32'h11223344, "faults CMPXCHG8B equal WP1 fault: memlo unchanged");
      eqm(20'hB850, 32'h55667788, "faults CMPXCHG8B equal WP1 fault: memhi unchanged");
      eqm(20'hB854, 32'h00000040, "faults CMPXCHG8B equal WP0: ZF=1");
      eqm(20'hB858, 32'h11223344, "faults CMPXCHG8B equal WP0: EAX unchanged");
      eqm(20'hB85C, 32'h55667788, "faults CMPXCHG8B equal WP0: EDX unchanged");
      eqm(20'hB860, 32'hCAFEBABE, "faults CMPXCHG8B equal WP0: memlo replaced");
      eqm(20'hB864, 32'h0BADF00D, "faults CMPXCHG8B equal WP0: memhi replaced");
      eqm(20'h35000, 32'hCAFEBABE, "faults CMPXCHG8B final phys memlo");
      eqm(20'h35004, 32'h0BADF00D, "faults CMPXCHG8B final phys memhi");
      // port string zero handshakes and register state
      eqm(20'hB86C, 32'h00450000, "faults INSB: EDI unchanged, port not committed");
      eqm(20'hB870, 32'h00440000, "faults OUTSB: ESI unchanged");
      eq32(io_count, 32'd0, "faults: zero port handshakes for faulting INS/OUTS");
      // read faults leave destination register untouched
      eqm(20'hB874, 32'hDEADBEEF, "faults PDE.P=0 read: EAX unchanged");
      eqm(20'hB898, 32'hA1B2C3D4, "faults PDE.PS=1 aligned read: EAX unchanged");
      eqm(20'hB89C, 32'h13572468, "faults PTE.P=0 read: EAX unchanged");
      eqm(20'hB8A0, 32'h24681357, "faults PTE RSVD read: EAX unchanged");
      // fetch second line boundary
      eqm(20'hB8A4, 32'hDEADBEEF, "faults second-line fetch: EAX at handler unchanged");
      eqm(20'hB8A8, 32'h12345678, "faults second-line fetch: retried mov executed");
      eqm(20'hB8AC, 32'h0003B003, "faults second-line fetch: PTE61 mapping visible");
      eqm(20'hB8B0, 32'h0003A003, "faults second-line fetch: PTE60 untouched");
      // 0x3AFFE..0x3B002 holds B8 78 56 34 12 (mov eax,0x12345678).
      eqm(20'h3AFFE, 32'h345678B8, "faults boundary code bytes not modified");
      // 0x3B000..0x3B002 = 56 34 12 (rest of mov imm32), 0x3B003 = EA (far jmp).
      eqm(20'h3B000, 32'hEA123456, "faults boundary tail code bytes not modified");
      // handler retry path
      eqm(20'hB880, 32'hCAFEBABE, "faults retry: linear 0x440000 read after PTE patch");
      eqm(20'hB884, 32'hCAFEBABE, "faults retry: same data visible at physical 0x38000");
      eqm(20'h38000, 32'hCAFEBABE, "faults retry: physical memory contains store");
      // exception log
      eq32(rd32(20'hB008), 32'd22, "faults exception log count");
      eq32(exc_seen, 32'd22, "faults hardware exception-trace event count");
      for (k = 0; k < 22; k = k + 1) begin
        eq32(rd32(20'hB100 + k*16), fx_vec[k], "faults PFLOG vec");
        eq32(rd32(20'hB104 + k*16), fx_err[k], "faults PFLOG error code");
        eq32(rd32(20'hB108 + k*16), fx_cr2[k], "faults PFLOG CR2");
        eq32(rd32(20'hB10C + k*16), rd32(20'hB900 + k*4), "faults PFLOG saved EIP == instruction start");
        eq32({24'd0, exc_vec_log[k]}, fx_vec[k], "faults EXCTRACE vec matches");
        eq32(exc_err_log[k], fx_err[k], "faults EXCTRACE error code matches");
        eq32(exc_has_log[k], 32'd1, "faults EXCTRACE has_error set");
        eq32(exc_saved_log[k], rd32(20'hB900 + k*4), "faults EXCTRACE saved_eip matches");
      end
      check_tables(testname);
    end else if (testname == "enter") begin
      // D1 directed: non-aligned-stack ENTER L=31/16, PG=0 and PG=1.
      // PG=0: 32 dword pushes x 4 byte writes = 128 buffered writes (the
      // architectural maximum L=31); PG=1: same through the walker.
      chk(marker_count == 6, "enter marker count");
      eq32(marker_val_log[0], 32'h00, "enter marker[0] OBS clear");
      eq32(marker_val_log[1], 32'h00, "enter marker[1] start");
      eq32(marker_val_log[2], 32'h01, "enter marker[2] PG0 runs done");
      eq32(marker_val_log[3], 32'h10, "enter marker[3] paging on");
      eq32(marker_val_log[4], 32'h02, "enter marker[4] PG1 runs done");
      eq32(marker_val_log[5], 32'hEE, "enter marker[5] final");
      eq32(rd32(20'hB008), 32'd0, "enter exception log count");
      eq32(exc_seen, 32'd0, "enter hardware exception event count");
      for (ent_i = 0; ent_i < 4; ent_i = ent_i + 1) begin
        case (ent_i)
          0: begin
            ent_out = 32'h000A0000; ent_l = 32'd31; ent_alloc = 32'h20;
            ent_s0 = 32'h0005F001; ent_old = 32'h00070080;
            ent_chainbase = 32'hC0000000; ent_cr0 = 32'h60000011;
          end
          1: begin
            ent_out = 32'h000A00A0; ent_l = 32'd16; ent_alloc = 32'h10;
            ent_s0 = 32'h0006E003; ent_old = 32'h00071040;
            ent_chainbase = 32'hD0000000; ent_cr0 = 32'h60000011;
          end
          2: begin
            ent_out = 32'h000A0140; ent_l = 32'd31; ent_alloc = 32'h20;
            ent_s0 = 32'h0006F002; ent_old = 32'h00070080;
            ent_chainbase = 32'hC0000000; ent_cr0 = 32'hE0000011;
          end
          default: begin
            ent_out = 32'h000A01E0; ent_l = 32'd16; ent_alloc = 32'h10;
            ent_s0 = 32'h0005E001; ent_old = 32'h00071040;
            ent_chainbase = 32'hD0000000; ent_cr0 = 32'hE0000011;
          end
        endcase
        ent_bottom = ent_s0 - 4*(ent_l + 1);
        eq32(rd32(ent_out[19:0] + 20'h90), ent_cr0,
             $sformatf("enter run%0d CR0 before ENTER", ent_i));
        eq32(rd32(ent_out[19:0]), ent_s0 - 4,
             $sformatf("enter run%0d L=%0d EBP after ENTER = FrameTemp", ent_i, ent_l));
        eq32(rd32(ent_out[19:0] + 20'd4), ent_bottom - ent_alloc,
             $sformatf("enter run%0d L=%0d ESP after ENTER = bottom - AllocSize", ent_i, ent_l));
        eq32(rd32(ent_out[19:0] + 20'd8), ent_old,
             $sformatf("enter run%0d L=%0d EBP after LEAVE restored", ent_i, ent_l));
        eq32(rd32(ent_out[19:0] + 20'd12), ent_s0,
             $sformatf("enter run%0d L=%0d ESP after LEAVE restored", ent_i, ent_l));
        for (ent_j = 0; ent_j <= ent_l; ent_j = ent_j + 1) begin
          if (ent_j == 0) ent_exp = ent_s0 - 4;
          else if (ent_j == ent_l) ent_exp = ent_old;
          else ent_exp = ent_chainbase + (ent_l - ent_j);
          ent_got = rd32(ent_out[19:0] + 20'h10 + ent_j*4);
          eq32(ent_got, ent_exp,
               $sformatf("enter run%0d L=%0d snapshot slot %0d (ascending from bottom)", ent_i, ent_l, ent_j));
          ent_got = rd32(ent_bottom[19:0] + ent_j*4);
          eq32(ent_got, ent_exp,
               $sformatf("enter run%0d L=%0d final RAM slot %0d (ascending from bottom)", ent_i, ent_l, ent_j));
        end
      end
      // Page tables used as A/D-free sentinels: exactly PD_A[0] + 256 PT0
      // identity entries, nothing else modified by the walker.
      eq32(rd32(20'h20000), 32'h00021003, "enter PD_A[0] unchanged");
      for (ent_j = 1; ent_j < 1024; ent_j = ent_j + 1)
        eq32(rd32(20'h20000 + ent_j*4), 32'h0,
             $sformatf("enter PD_A[%0d] still zero", ent_j));
      for (ent_j = 0; ent_j < 256; ent_j = ent_j + 1)
        eq32(rd32(20'h21000 + ent_j*4), 32'h3 | (ent_j << 12),
             $sformatf("enter PT0[%0d] identity RW present unchanged", ent_j));
    end else begin
      $display("RESULT FAIL: unknown TEST=%s", testname);
      $fatal(1);
    end
    $display("RESULT PASS: test=%s all checks passed", testname);
    $finish;
  end
endmodule
