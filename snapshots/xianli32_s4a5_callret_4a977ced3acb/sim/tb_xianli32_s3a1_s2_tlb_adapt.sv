// tb_xianli32_batch4b_s2.sv -- directed self-test bench for Batch 4B S2.
// Generic runner selected by plusargs: +HEX=<path> +TEST=<name> [+MAXC=<n>]
// [+VERBOSE]. 1 MiB byte RAM, combinational imem 16B/line + dmem with byte
// enables, simple port auto-responder. Reads the final RAM state written by
// sim/tests/batch4b_s2_main.asm: 33-entry #PF log at phys 0x80000, kernel
// observation block 0xB800, user result page 0x38000, page tables and data
// pages. All expected values are hard-coded here; saved-EIP expectations are
// compared with the label table the kernel filled in EXPT (0xB600).
`timescale 1ns/1ps
module tb_xianli32_s3a1_s2_tlb_adapt;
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

  always_comb begin
    io_rsp = '0;
    io_rsp.done = io_done_q;
    io_rsp.rdata = 32'h0000_00A5;
  end
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      io_done_q <= 1'b0;
      io_busy_q <= 1'b0;
    end else begin
      io_done_q <= 1'b0;
      if (io_req.valid && !io_busy_q) begin
        io_busy_q <= 1'b1;
        io_done_q <= 1'b1;
      end else if (!io_req.valid) begin
        io_busy_q <= 1'b0;
      end
    end
  end

  integer cycle = 0;
  integer tr_count = 0;
  integer tr_start = -1, tr_end = -1;
  logic stop_first_exc = 1'b0;
  logic first_exc_seen = 1'b0;
  initial begin
    if (!$value$plusargs("TRSTART=%d", tr_start)) tr_start = -1;
    if (!$value$plusargs("TREND=%d", tr_end)) tr_end = -1;
    if ($test$plusargs("STOPFIRSTEXC")) stop_first_exc = 1'b1;
  end
  integer exc_seen = 0;
  logic [7:0]  exc_vec_log [0:255];
  logic [31:0] exc_err_log [0:255];
  logic        exc_has_log [0:255];
  logic [31:0] exc_saved_log [0:255];
  logic [31:0] exc_cycle_log [0:255];

  always_ff @(posedge clk) begin
    if (rst_n) begin
      cycle <= cycle + 1;
      if (trace.valid) begin
        if (($test$plusargs("VERBOSE") && (tr_count < 400)) ||
            ((tr_start >= 0) && (tr_count >= tr_start) && ((tr_end < 0) || (tr_count <= tr_end))))
          $display("TR %0d cycle=%0d eip=%08x len=%0d instr=%030x cr0=%08x cr3=%08x cpl=%0d csbase=%08x efl=%08x seg=%024x", tr_count, cycle, trace.eip, trace.len, trace.instr, trace.cr0, trace.cr3, dut.cpl_q, trace.cs_base, trace.eflags, trace.seg_sel);
        tr_count <= tr_count + 1;
      end
      if (exc_trace.valid) begin
        first_exc_seen <= 1'b1;
        exc_vec_log[exc_seen] <= exc_trace.vector;
        exc_err_log[exc_seen] <= exc_trace.error_code;
        exc_has_log[exc_seen] <= exc_trace.has_error;
        exc_saved_log[exc_seen] <= exc_trace.saved_eip;
        exc_cycle_log[exc_seen] <= cycle;
        exc_seen <= exc_seen + 1;
        if ($test$plusargs("EXCLOG"))
          $display("EXC #%0d cycle=%0d vec=%0d err=%08x has_err=%0d saved_eip=%08x cr2=%08x cpl=%0d",
                   exc_seen, cycle, exc_trace.vector, exc_trace.error_code,
                   exc_trace.has_error, exc_trace.saved_eip, dut.mmu_pf_cr2, dut.cpl_q);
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

  // Capture block check: off relative to result page 0x38000.
  task automatic chk_cap(input string name, input [19:0] off,
                         input [31:0] efl, input [31:0] eax, input [31:0] ecx,
                         input [31:0] edx, input [31:0] ebx, input [31:0] ebp,
                         input [31:0] esi, input [31:0] edi, input [31:0] esp);
    begin
      eqm(20'h38000 + off + 20'd0,  efl, {name, " EFLAGS"});
      eqm(20'h38000 + off + 20'd4,  eax, {name, " EAX"});
      eqm(20'h38000 + off + 20'd8,  ecx, {name, " ECX"});
      eqm(20'h38000 + off + 20'd12, edx, {name, " EDX"});
      eqm(20'h38000 + off + 20'd16, ebx, {name, " EBX"});
      eqm(20'h38000 + off + 20'd20, ebp, {name, " EBP"});
      eqm(20'h38000 + off + 20'd24, esi, {name, " ESI"});
      eqm(20'h38000 + off + 20'd28, edi, {name, " EDI"});
      eqm(20'h38000 + off + 20'd32, esp, {name, " ESP"});
    end
  endtask

  // Standard sentinel GPR set after SETSENT (non-stack regs).
  localparam [31:0] S_EAX = 32'hAAAA0001;
  localparam [31:0] S_EBX = 32'hBBBB0002;
  localparam [31:0] S_ECX = 32'hCCCC0003;
  localparam [31:0] S_EDX = 32'hDDDD0004;
  localparam [31:0] S_ESI = 32'hEEEE0005;
  localparam [31:0] S_EDI = 32'hFFFF0006;
  localparam [31:0] S_EBP = 32'h12340007;
  localparam [31:0] S_ESP = 32'h00411F00;
  // PFLOG+60 is pushad's stored ESP, i.e. the ring0 handler stack pointer at
  // entry (TSS esp0 0x98000 minus the 6-dword CPL3 interrupt frame). The user
  // ESP at fault time is logged at PFLOG+20 (oldesp) and checked per entry.
  localparam [31:0] S_HESP = 32'h00097FE8;
  localparam [31:0] S_EFL = 32'h00000017;
  localparam [31:0] S_CS  = 32'h0000001B;

  string hexfile, testname;
  integer maxc, n, k, pfcount;
  logic done;
  logic [31:0] exp_err [0:33];
  logic [31:0] exp_cr2 [0:33];
  logic [31:0] exp_eip [0:33];
  logic [31:0] exp_peek [0:33];
  logic [31:0] exp_cs [0:33];
  logic [31:0] exp_efl [0:33];
  logic [31:0] exp_olesp [0:33];
  logic [31:0] exp_olss [0:33];
  logic [31:0] expt [0:32];
  logic [31:0] pokeek;


  // ---- S3a-1 TLB observation (adapted TB only; no functional stimulus) ----
  integer tlb_trace_lvl = 0;
  logic [3:0] mmu_state_d = 4'd0;
  initial if (!$value$plusargs("TLBTRACE=%d", tlb_trace_lvl)) tlb_trace_lvl = 0;

  task automatic dump_tlb(input string tag);
    integer ti;
    begin
      $display("TLB_DUMP tag=%s cycle=%0d repl=%0d valid=%04x pend_valid=%0d", tag, cycle,
               dut.u_mmu.u_tlb.repl_q, dut.tlb_valid_o, dut.tlb_pend_valid_o);
      for (ti = 0; ti < 16; ti = ti + 1) begin
        if (dut.u_mmu.u_tlb.valid_q[ti])
          $display("TLB_ENTRY tag=%s idx=%0d vpn=%05x pfn=%05x rw=%0d us=%0d", tag, ti,
                   dut.u_mmu.u_tlb.vpn_q[ti], dut.u_mmu.u_tlb.pfn_q[ti],
                   dut.u_mmu.u_tlb.rw_q[ti], dut.u_mmu.u_tlb.us_q[ti]);
      end
    end
  endtask

  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (tlb_trace_lvl != 0) begin
        if (dut.u_mmu.tlb_fill_c)
          $display("TLBEV cycle=%0d FILL vpn=%05x pfn=%05x rw=%0d us=%0d repl=%0d", cycle,
                   dut.u_mmu.tlb_pend_vpn_q, dut.u_mmu.tlb_pend_pfn_q,
                   dut.u_mmu.tlb_pend_rw_q, dut.u_mmu.tlb_pend_us_q, dut.u_mmu.u_tlb.repl_q);
        if (dut.tlb_flush_all_q)
          $display("TLBEV cycle=%0d FLUSH_ALL", cycle);
        if (dut.tlb_invlpg_q)
          $display("TLBEV cycle=%0d INVLPG vpn=%05x", cycle, dut.tlb_invlpg_vpn_q);
        if ((dut.u_mmu.state_q == 4'd10) && (mmu_state_d != 4'd10) && (tlb_trace_lvl >= 2))
          $display("TLBEV cycle=%0d LOOKUP vpn=%05x hit=%0d pfn=%05x rw=%0d us=%0d perm_ok=%0d cpl3=%0d wr=%0d ctx=%0d cpl=%0d cr0=%08x", cycle,
                   dut.u_mmu.la_q[31:12], dut.u_mmu.tlb_hit_c, dut.u_mmu.tlb_hit_pfn_c,
                   dut.u_mmu.tlb_hit_rw_c, dut.u_mmu.tlb_hit_us_c, dut.u_mmu.tlb_perm_ok_c,
                   dut.u_mmu.cpl3_q, dut.u_mmu.wr_q, dut.u_mmu.ctx_q, dut.cpl_q, dut.cr0_q);
      end
    end
  end
  always_ff @(posedge clk) mmu_state_d <= dut.u_mmu.state_q;

  initial begin
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s2_main.hex";
    if (!$value$plusargs("TEST=%s", testname)) testname = "s2";
    if (!$value$plusargs("MAXC=%d", maxc)) maxc = 40000000;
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
      if (stop_first_exc && first_exc_seen) begin
        $display("STOPFIRSTEXC at cycle=%0d tr=%0d eip=%08x cpl=%0d cr2=%08x err=%08x haserr=%0d vec=%0d saved=%08x", cycle, tr_count, dut.pc_q, dut.cpl_q, dut.cr2_q, exc_trace.error_code, exc_trace.has_error, exc_trace.vector, exc_trace.saved_eip);
        $finish;
      end
    end
    pfcount = rd32(20'hB004);
    $display("SUMMARY test=%s cycles=%0d tr=%0d state=%0d sig=%08x pfcount=%0d exc_events=%0d", testname, cycle, tr_count, dut.state_q, rd32(20'hB000), pfcount, exc_seen);
    for (n = 0; n < pfcount && n < 96; n = n + 1) begin
      $display("PFLOG #%0d err=%08x cr2=%08x eip=%08x cs=%08x efl=%08x oldesp=%08x oldss=%08x peek=%08x eax=%08x ecx=%08x edx=%08x ebx=%08x ebp=%08x esi=%08x edi=%08x esp=%08x", n,
        rd32(20'h80000 + n*64 + 0), rd32(20'h80000 + n*64 + 4), rd32(20'h80000 + n*64 + 8), rd32(20'h80000 + n*64 + 12),
        rd32(20'h80000 + n*64 + 16), rd32(20'h80000 + n*64 + 20), rd32(20'h80000 + n*64 + 24), rd32(20'h80000 + n*64 + 28),
        rd32(20'h80000 + n*64 + 32), rd32(20'h80000 + n*64 + 36), rd32(20'h80000 + n*64 + 40), rd32(20'h80000 + n*64 + 44),
        rd32(20'h80000 + n*64 + 48), rd32(20'h80000 + n*64 + 52), rd32(20'h80000 + n*64 + 56), rd32(20'h80000 + n*64 + 60));
    end
    if (!done) begin
      $display("RESULT FAIL: timeout test=%s state=%0d tr=%0d exc_seen=%0d pfcount=%0d sig=%08x", testname, dut.state_q, tr_count, exc_seen, pfcount, rd32(20'hB000));
      $display("DBG pc=%08x csbase=%08x insn_start=%08x state=%0d mmu_state=%0d dec_active=%0d cpl=%0d cr0=%08x cr3=%08x", dut.pc_q, dut.seg_base_q[1], dut.insn_start_q, dut.state_q, dut.u_mmu.state_q, dut.dec_active_q, dut.cpl_q, dut.cr0_q, dut.cr3_q);
      $fatal(1);
    end

    // S3a-1 TLB dump before the first check so red runs still show the table.
    dump_tlb(done ? "HALT" : "TIMEOUT");
    // ---------------- run end state ----------------
    chk(dut.state_q == 4'd5, {testname, " ended in S_HALT"});
    eqm(20'hB000, 32'h5A5A1234, "OBS_SIG success");
    eqm(20'hBFF0, 32'h000000EE, "final halt marker EE");
    eqm(20'hB004, 32'd34, "PF log count");
    eq32(exc_seen, 32'd34, "EXCTRACE exception event count");

    for (k = 0; k < 32; k = k + 1) expt[k] = rd32(20'hB600 + k*4);
    for (k = 0; k < 3; k = k + 1)
      chk(expt[k] >= 32'h00001000 && expt[k] < 32'h0000C000, $sformatf("EXPT[%0d] kernel label range", k));
    for (k = 3; k < 29; k = k + 1)
      chk(expt[k] >= 32'h00400000 && expt[k] < 32'h00403000, $sformatf("EXPT[%0d] user label range", k));
    eq32(expt[29], expt[30], "EXPT[29]==EXPT[30] call return label alias");
    chk(expt[31] >= 32'h00001000 && expt[31] < 32'h0000C000, "EXPT[31] saved EIP is the kernel-label address of the outer IRETD instruction");

    // ---------------- kernel supervisor matrix ----------------
    eqm(20'h38000 + 20'h400, 32'h11112222, "user scratch write/read");
    eqm(20'hB800 + 20'h00, 32'hE0000011, "K CR0 after paging enable");
    eqm(20'hB800 + 20'h04, 32'h000000A1, "K WP0 write supervisor RO succeeds");
    eqm(20'hB800 + 20'h08, 32'h000000A2, "K WP0 write user RO succeeds");
    eqm(20'hB800 + 20'h0C, 32'h000000A3, "K WP0 write PDE-RO/PTE-RW succeeds");
    eqm(20'hB800 + 20'h10, 32'h000000A4, "K WP0 write supervisor RW succeeds");
    eqm(20'hB800 + 20'h14, 32'h000000A1, "K WP0 read supervisor RO returns written value");
    eqm(20'hB800 + 20'h18, 32'hE0010011, "K CR0 with WP=1");
    eqm(20'hB800 + 20'h1C, 32'h000000A1, "K WP1 supervisor RO write faulted, readback unchanged");
    eqm(20'hB800 + 20'h20, 32'h000000A2, "K WP1 user RO write faulted, readback unchanged");
    eqm(20'hB800 + 20'h24, 32'h000000A3, "K WP1 PDE-RO write faulted, readback unchanged");
    eqm(20'hB800 + 20'h28, 32'hC0FFEE01, "K WP1 write user RW both levels succeeds");
    eqm(20'hB800 + 20'h2C, 32'hC0FFEE02, "K WP1 write supervisor RW succeeds");
    eqm(20'hB800 + 20'h30, 32'h000000A2, "K WP1 read user RO succeeds");
    eqm(20'hB800 + 20'h34, 32'hE0000011, "K CR0 restored WP=0");
    eqm(20'hB800 + 20'h38, 32'h00001234, "K supervisor call into user page succeeds");
    eqm(20'hB800 + 20'h3C, 32'hC0DE00A0, "session A return EAX through INT 0x30");
    eqm(20'hB800 + 20'h40, 32'hC0DE00B0, "session A return EBX through INT 0x30");
    eqm(20'hB800 + 20'h44, 32'h00000008, "session A INT 0x30 delivered CS=0x08 ring0");
    eqm(20'hB800 + 20'h48, 32'hC0DE00B0, "session B return EAX through INT 0x31");
    eqm(20'hB800 + 20'h4C, 32'hC0DE00D0, "session D return EAX through INT 0x32");
    eqm(20'hB800 + 20'h50, 32'h00000008, "session D INT 0x32 delivered CS=0x08 ring0");

    // ---------------- expected #PF log table ----------------
    for (k = 0; k < 34; k = k + 1) begin
      exp_err[k] = 0; exp_cr2[k] = 0; exp_eip[k] = 0; exp_peek[k] = 0;
      exp_cs[k] = S_CS; exp_efl[k] = S_EFL; exp_olesp[k] = S_ESP; exp_olss[k] = 32'h00000023;
    end
    // 0..2 kernel WP=1 faults
    exp_err[0]=3; exp_cr2[0]=32'h00414000; exp_eip[0]=expt[0]; exp_peek[0]=32'hA1; exp_cs[0]=8; exp_efl[0]=0; exp_olesp[0]=32'hFFFFFFFF; exp_olss[0]=32'hFFFFFFFF;
    exp_err[1]=3; exp_cr2[1]=32'h00412000; exp_eip[1]=expt[1]; exp_peek[1]=32'hA2; exp_cs[1]=8; exp_efl[1]=0; exp_olesp[1]=32'hFFFFFFFF; exp_olss[1]=32'hFFFFFFFF;
    exp_err[2]=3; exp_cr2[2]=32'h00800000; exp_eip[2]=expt[2]; exp_peek[2]=32'hA3; exp_cs[2]=8; exp_efl[2]=0; exp_olesp[2]=32'hFFFFFFFF; exp_olss[2]=32'hFFFFFFFF;
    // 3..11 user data faults on RO/supervisor pages
    exp_err[3]=7; exp_cr2[3]=32'h00412000; exp_eip[3]=expt[3]; exp_peek[3]=32'hCAFEBABE;
    exp_err[4]=7; exp_cr2[4]=32'h00412000; exp_eip[4]=expt[4]; exp_peek[4]=32'hCAFEBABE;
    exp_err[5]=7; exp_cr2[5]=32'h00412000; exp_eip[5]=expt[5]; exp_peek[5]=32'hCAFEBABE;
    exp_err[6]=7; exp_cr2[6]=32'h00412000; exp_eip[6]=expt[6]; exp_peek[6]=32'hCAFEBABE;
    exp_err[7]=7; exp_cr2[7]=32'h00412000; exp_eip[7]=expt[7]; exp_peek[7]=32'hCAFEBABE;
    exp_err[8]=7; exp_cr2[8]=32'h00413000; exp_eip[8]=expt[8]; exp_peek[8]=32'h51525354;
    exp_err[9]=7; exp_cr2[9]=32'h00414000; exp_eip[9]=expt[9]; exp_peek[9]=32'h000000A1;
    exp_err[10]=5; exp_cr2[10]=32'h00413000; exp_eip[10]=expt[10]; exp_peek[10]=32'h51525354;
    exp_err[11]=5; exp_cr2[11]=32'h00414000; exp_eip[11]=expt[11]; exp_peek[11]=32'h000000A1;
    // 12..13 user fetch faults
    exp_err[12]=32'h15; exp_cr2[12]=32'h00413000; exp_eip[12]=32'h00413000; exp_peek[12]=32'h51525354; // P|U|I/D (CPL3 fetch from supervisor page)
    exp_err[13]=32'h14; exp_cr2[13]=32'h00408000; exp_eip[13]=32'h00408000; exp_peek[13]=32'hEEEEEEEE; // PEEK disabled (non-present cr2)
    // 14..15 PTE U/S=0 under PDE U/S=1
    exp_err[14]=5; exp_cr2[14]=32'h00801000; exp_eip[14]=expt[12]; exp_peek[14]=32'h9F9F9F9F;
    exp_err[15]=7; exp_cr2[15]=32'h00801000; exp_eip[15]=expt[13]; exp_peek[15]=32'h9F9F9F9F;
    // 16 prep1, 17 push COW, 18 prep2, 19 call COW, 20 REP retry, 21 prep3, 22 REP STOSD zero
    exp_err[16]=7; exp_cr2[16]=32'h00413000; exp_eip[16]=expt[14]; exp_peek[16]=32'h51525354;
    exp_err[17]=7; exp_cr2[17]=32'h00411EFC; exp_eip[17]=expt[15]; exp_peek[17]=0; // filled from log (old stack dword)
    exp_err[18]=7; exp_cr2[18]=32'h00413000; exp_eip[18]=expt[16]; exp_peek[18]=32'h51525354;
    // PFLOG#19 (call to COW-remapped RO stack page): the stale dword at the fault-time
    // top of stack is FLAGS_SENT 0x17 left by the earlier SETSENT pushfd/popfd in session A,
    // not the 0x89ABCDEF that the faulting call would push. The peek actively checks that
    // the faulting instruction has not written the return address yet.
    exp_err[19]=7; exp_cr2[19]=32'h00411EFC; exp_eip[19]=expt[17]; exp_peek[19]=32'h00000017;
    exp_err[20]=7; exp_cr2[20]=32'h00417000; exp_eip[20]=expt[18]; exp_peek[20]=32'h3A3A3A3A;
    exp_err[21]=7; exp_cr2[21]=32'h00413000; exp_eip[21]=expt[19]; exp_peek[21]=32'h51525354;
    exp_err[22]=7; exp_cr2[22]=32'h00412000; exp_eip[22]=expt[20]; exp_peek[22]=32'h12345678;
    // 23..28 session B PDE/PTE U-bit faults (entry EFLAGS=2)
    exp_err[23]=5; exp_cr2[23]=32'h00800000; exp_eip[23]=expt[21]; exp_peek[23]=32'h8E8E8E8E; exp_efl[23]=2;
    exp_err[24]=7; exp_cr2[24]=32'h00800000; exp_eip[24]=expt[22]; exp_peek[24]=32'h8E8E8E8E; exp_efl[24]=2;
    exp_err[25]=5; exp_cr2[25]=32'h00801000; exp_eip[25]=expt[23]; exp_peek[25]=32'h9F9F9F9F; exp_efl[25]=2;
    exp_err[26]=7; exp_cr2[26]=32'h00801000; exp_eip[26]=expt[24]; exp_peek[26]=32'h9F9F9F9F; exp_efl[26]=2;
    exp_err[27]=32'h15; exp_cr2[27]=32'h00800000; exp_eip[27]=32'h00800000; exp_peek[27]=32'h8E8E8E8E; exp_efl[27]=2; // P|U|I/D
    exp_err[28]=32'h15; exp_cr2[28]=32'h00801000; exp_eip[28]=32'h00801000; exp_peek[28]=32'h9F9F9F9F; exp_efl[28]=2; // P|U|I/D
    // 29..32 session D stack RO faults
    exp_err[29]=7; exp_cr2[29]=32'h00411EFC; exp_eip[29]=expt[25]; exp_peek[29]=32'hEEEE1111; exp_efl[29]=2;
    exp_err[30]=7; exp_cr2[30]=32'h00411EFC; exp_eip[30]=expt[26]; exp_peek[30]=32'hEEEE1111; exp_efl[30]=2;
    exp_err[31]=7; exp_cr2[31]=32'h00411EFC; exp_eip[31]=expt[27]; exp_peek[31]=32'hEEEE1111; exp_efl[31]=2;
    exp_err[32]=7; exp_cr2[32]=32'h00411EFC; exp_eip[32]=expt[28]; exp_peek[32]=32'hEEEE1111; exp_efl[32]=2;
    // 33 session E: ring0->ring3 outer IRETD, 4th stack read (oldESP) crosses
    // into non-present PT1[0x20]. Old CPL0 precise #PF: P=0,W/R=0,U=0 -> 0.
    exp_err[33]=0; exp_cr2[33]=32'h00420000; exp_eip[33]=expt[31]; exp_peek[33]=32'hEEEEEEEE;
    exp_cs[33]=8; exp_efl[33]=S_EFL; exp_olesp[33]=32'hFFFFFFFF; exp_olss[33]=32'hFFFFFFFF;

    // Fault #17 (stack COW PUSH): the fault-time peek [cr2&~3] reads the old
    // RO stack mapping (phys 0x34000 + 0xEFC), which holds FLAGS_SENT = 0x17
    // pushed by SETSENT's pushfd/popfd sequence. The COW remap then switches
    // the stack to a fresh page, so the old physical page must stay untouched
    // at its original sentinel 0xEEEE1111.
    exp_peek[17] = 32'h00000017;
    eqm(20'h34EFC, 32'hEEEE1111, "old stack phys page 0x34EFC untouched after COW remap");

    chk(pfcount == 34, "PF log capacity check: exactly 34 entries");
    for (k = 0; k < 34; k = k + 1) begin
      eqm(20'h80000 + k*64 + 0,  exp_err[k],   $sformatf("PFLOG#%0d err", k));
      eqm(20'h80000 + k*64 + 4,  exp_cr2[k],   $sformatf("PFLOG#%0d cr2", k));
      eqm(20'h80000 + k*64 + 8,  exp_eip[k],   $sformatf("PFLOG#%0d saved EIP", k));
      eqm(20'h80000 + k*64 + 12, exp_cs[k],    $sformatf("PFLOG#%0d CS", k));
      eqm(20'h80000 + k*64 + 20, exp_olesp[k], $sformatf("PFLOG#%0d old ESP", k));
      eqm(20'h80000 + k*64 + 24, exp_olss[k],  $sformatf("PFLOG#%0d old SS", k));
      eqm(20'h80000 + k*64 + 28, exp_peek[k],  $sformatf("PFLOG#%0d peek [cr2&~3]", k));
      eq32({24'd0, exc_vec_log[k]}, 32'd14, $sformatf("EXCTRACE#%0d vector #PF", k));
      eq32(exc_err_log[k], exp_err[k], $sformatf("EXCTRACE#%0d error code", k));
      eq32(exc_saved_log[k], exp_eip[k], $sformatf("EXCTRACE#%0d saved EIP", k));
    end
    // EFLAGS at fault time for all user-mode entries.
    for (k = 3; k < 33; k = k + 1) begin
      if (k != 12 && k != 13 && k != 27 && k != 28)
        eqm(20'h80000 + k*64 + 16, exp_efl[k], $sformatf("PFLOG#%0d EFLAGS", k));
    end
    eqm(20'h80000 + 12*64 + 16, S_EFL, "PFLOG#12 EFLAGS at fetch fault");
    eqm(20'h80000 + 13*64 + 16, S_EFL, "PFLOG#13 EFLAGS at fetch fault");
    // Entry #33 (outer IRETD, old CPL0): saved EFLAGS is the kernel's 0x17,
    // saved CS is 0x08, and the same-CPL handler logs oldESP/oldSS as FFFFFFFF.
    eqm(20'h80000 + 33*64 + 16, S_EFL, "PFLOG#33 saved kernel EFLAGS in old-CPL0 #PF frame");

    // ---------------- fault-time GPR logging on selected entries ----------------
    // #3 ADD: all sentinels; #4 INC: same
    eqm(20'h80000 + 3*64 + 32, S_EAX, "PFLOG#3 EAX"); eqm(20'h80000 + 3*64 + 36, S_ECX, "PFLOG#3 ECX");
    eqm(20'h80000 + 3*64 + 40, S_EDX, "PFLOG#3 EDX"); eqm(20'h80000 + 3*64 + 44, S_EBX, "PFLOG#3 EBX");
    eqm(20'h80000 + 3*64 + 48, S_EBP, "PFLOG#3 EBP"); eqm(20'h80000 + 3*64 + 52, S_ESI, "PFLOG#3 ESI");
    eqm(20'h80000 + 3*64 + 56, S_EDI, "PFLOG#3 EDI"); eqm(20'h80000 + 3*64 + 60, S_HESP, "PFLOG#3 handler ESP");
    eqm(20'h80000 + 4*64 + 32, S_EAX, "PFLOG#4 EAX"); eqm(20'h80000 + 4*64 + 60, S_HESP, "PFLOG#4 handler ESP");
    // #5 CMPXCHG equal: EAX=mem value, other regs sentinels,ESP.
    eqm(20'h80000 + 5*64 + 32, 32'hCAFEBABE, "PFLOG#5 EAX");
    eqm(20'h80000 + 5*64 + 44, S_EBX, "PFLOG#5 EBX"); eqm(20'h80000 + 5*64 + 36, S_ECX, "PFLOG#5 ECX");
    eqm(20'h80000 + 5*64 + 40, S_EDX, "PFLOG#5 EDX"); eqm(20'h80000 + 5*64 + 60, S_HESP, "PFLOG#5 handler ESP");
    // #6 CMPXCHG8B equal: EDX:EAX=mem64, EBX:ECX replacement.
    eqm(20'h80000 + 6*64 + 32, 32'hCAFEBABE, "PFLOG#6 EAX");
    eqm(20'h80000 + 6*64 + 40, 32'h0BADF00D, "PFLOG#6 EDX");
    eqm(20'h80000 + 6*64 + 44, S_EBX, "PFLOG#6 EBX"); eqm(20'h80000 + 6*64 + 36, S_ECX, "PFLOG#6 ECX");
    eqm(20'h80000 + 6*64 + 48, S_EBP, "PFLOG#6 EBP"); eqm(20'h80000 + 6*64 + 52, S_ESI, "PFLOG#6 ESI");
    eqm(20'h80000 + 6*64 + 56, S_EDI, "PFLOG#6 EDI"); eqm(20'h80000 + 6*64 + 60, S_HESP, "PFLOG#6 handler ESP");
    // #20 REP MOVSD partial: ECX=2, ESI=src+8, EDI=fault dest, EAX sentinel.
    eqm(20'h80000 + 20*64 + 32, S_EAX, "PFLOG#20 EAX");
    eqm(20'h80000 + 20*64 + 36, 32'd2, "PFLOG#20 ECX remaining=2");
    eqm(20'h80000 + 20*64 + 40, S_EDX, "PFLOG#20 EDX");
    eqm(20'h80000 + 20*64 + 44, S_EBX, "PFLOG#20 EBX");
    eqm(20'h80000 + 20*64 + 48, S_EBP, "PFLOG#20 EBP");
    eqm(20'h80000 + 20*64 + 52, 32'h00415808, "PFLOG#20 ESI");
    eqm(20'h80000 + 20*64 + 56, 32'h00417000, "PFLOG#20 EDI");
    eqm(20'h80000 + 20*64 + 60, S_HESP, "PFLOG#20 handler ESP");
    // #22 REP STOSD zero: EAX=fill, ECX=8, EDI=dest start.
    eqm(20'h80000 + 22*64 + 32, 32'hDEADBEEF, "PFLOG#22 EAX");
    eqm(20'h80000 + 22*64 + 36, 32'd8, "PFLOG#22 ECX");
    eqm(20'h80000 + 22*64 + 40, S_EDX, "PFLOG#22 EDX");
    eqm(20'h80000 + 22*64 + 44, S_EBX, "PFLOG#22 EBX");
    eqm(20'h80000 + 22*64 + 48, S_EBP, "PFLOG#22 EBP");
    eqm(20'h80000 + 22*64 + 52, S_ESI, "PFLOG#22 ESI");
    eqm(20'h80000 + 22*64 + 56, 32'h00412000, "PFLOG#22 EDI");
    eqm(20'h80000 + 22*64 + 60, S_HESP, "PFLOG#22 handler ESP");
    // Session D fault-time registers.
    for (k = 29; k <= 32; k = k + 1) begin
      eqm(20'h80000 + k*64 + 32, S_EAX, $sformatf("PFLOG#%0d EAX", k));
      eqm(20'h80000 + k*64 + 36, S_ECX, $sformatf("PFLOG#%0d ECX", k));
      eqm(20'h80000 + k*64 + 40, S_EDX, $sformatf("PFLOG#%0d EDX", k));
      eqm(20'h80000 + k*64 + 44, S_EBX, $sformatf("PFLOG#%0d EBX", k));
      eqm(20'h80000 + k*64 + 48, S_EBP, $sformatf("PFLOG#%0d EBP", k));
      eqm(20'h80000 + k*64 + 52, S_ESI, $sformatf("PFLOG#%0d ESI", k));
      eqm(20'h80000 + k*64 + 56, S_EDI, $sformatf("PFLOG#%0d EDI", k));
      eqm(20'h80000 + k*64 + 60, S_HESP, $sformatf("PFLOG#%0d handler ESP", k));
    end

    // ---------------- user result page header ----------------
    eqm(20'h38000 + 20'h00, 32'd3, "user entry CS RPL=3");
    eqm(20'h38000 + 20'h04, 32'h2, "user entry EFLAGS=0x2");
    eqm(20'h38000 + 20'h08, 32'h23, "user entry SS=0x23");
    eqm(20'h38000 + 20'h0C, 32'h23, "user DS reload 0x23");
    eqm(20'h38000 + 20'h10, 32'hCAFEBABE, "user read of user RO page succeeds");
    eqm(20'h38000 + 20'h14, 32'h11112222, "user write/read of user RW page succeeds");
    eqm(20'h38000 + 20'h18, 32'h00001234, "user call of user RW executable page succeeds");
    eqm(20'h38000 + 20'h1C, 32'h55667788, "user push/pop on RW stack succeeds");
    eqm(20'h38000 + 20'h20, S_ESP, "user ESP after push/pop");
    eqm(20'h38000 + 20'h24, 32'hC0DE0001, "marker after COW repair retry");
    eqm(20'h38000 + 20'h28, 32'h12345678, "DATA_RO readback after COW retry");
    eqm(20'h38000 + 20'h2C, 32'h0BADF00D, "DATA_RO+4 unchanged after COW retry");
    eqm(20'h38000 + 20'h30, 32'hC0DE0002, "marker after user write-to-supervisor fault");
    eqm(20'h38000 + 20'h34, 32'hCAFEBABE, "DATA_RO readback after ADD fault");
    eqm(20'h38000 + 20'h38, 32'hCAFEBABE, "DATA_RO readback after INC fault");
    eqm(20'h38000 + 20'h3C, 32'h89ABCDEF, "stack COW retry PUSH then POP value");
    eqm(20'h38000 + 20'h40, S_ESP, "ESP after stack COW retry push/pop");
    eqm(20'h38000 + 20'h44, 32'h00001234, "CALL COW retry entered target and returned");
    eqm(20'h38000 + 20'h48, S_ESP, "ESP after CALL COW retry");
    eqm(20'h38000 + 20'h4C, expt[29], "memory at stack slot holds CALL return address");
    eqm(20'h38000 + 20'h50, 32'h33333333, "REP retry final page dword0");
    eqm(20'h38000 + 20'h54, 32'h44444444, "REP retry final page dword1");
    eqm(20'h38000 + 20'h58, 32'h11111111, "REP first committed iteration dword0");
    eqm(20'h38000 + 20'h5C, 32'h22222222, "REP first committed iteration dword1");
    eqm(20'h38000 + 20'h60, 32'h12345678, "REP STOSD zero-commit readback dword0");
    eqm(20'h38000 + 20'h64, 32'h0BADF00D, "REP STOSD zero-commit readback dword1");
    eqm(20'h38000 + 20'h68, 32'h8E8E8E8E, "user two-level read success B0");
    eqm(20'h38000 + 20'h6C, 32'h77778888, "user two-level write/readback success B0");
    eqm(20'h38000 + 20'hC0, 32'hC0DE00B1, "session B reached end");
    eqm(20'h38000 + 20'hC4, 32'hC0DE00D1, "session D reached end");
    eqm(20'h38000 + 20'hC8, 32'hC0DE00A1, "session A reached end");
    // Session E: the retried outer IRETD committed CS=0x1B, SS=0x23,
    // ESP=0x411F00, EIP=user_e_entry, EFLAGS=0x2 and CPL=3 as one unit.
    eqm(20'h38000 + 20'hD0, 32'h00000003, "E outer IRET retry committed CS RPL=3");
    eqm(20'h38000 + 20'hD4, 32'h00000023, "E outer IRET retry committed SS=0x23");
    eqm(20'h38000 + 20'hD8, 32'h00411F00, "E outer IRET retry committed ESP=oldESP from repaired page");
    eqm(20'h38000 + 20'hDC, 32'h00000002, "E outer IRET retry committed EFLAGS=0x2");
    eqm(20'h38000 + 20'hE0, 32'h45454545, "E user_e executed to completion");
    eqm(20'hB800 + 20'h54, 32'h45454545, "E kern_ret_e observed EAX=0x45454545 from CPL3");
    // Session D post-skip state (no stack side effect).
    eqm(20'h38000 + 20'h70, S_EAX, "D1 PUSH skip EAX"); eqm(20'h38000 + 20'h74, S_EBX, "D1 PUSH skip EBX");
    eqm(20'h38000 + 20'h78, S_ECX, "D1 PUSH skip ECX"); eqm(20'h38000 + 20'h7C, S_EDX, "D1 PUSH skip EDX");
    eqm(20'h38000 + 20'h80, S_ESI, "D1 PUSH skip ESI"); eqm(20'h38000 + 20'h84, S_EDI, "D1 PUSH skip EDI");
    eqm(20'h38000 + 20'h88, S_EBP, "D1 PUSH skip EBP"); eqm(20'h38000 + 20'h8C, S_ESP, "D1 PUSH skip ESP");
    eqm(20'h38000 + 20'h90, S_EAX, "D2 PUSHAD skip EAX"); eqm(20'h38000 + 20'h94, S_EBX, "D2 PUSHAD skip EBX");
    eqm(20'h38000 + 20'h98, S_ECX, "D2 PUSHAD skip ECX"); eqm(20'h38000 + 20'h9C, S_EDX, "D2 PUSHAD skip EDX");
    eqm(20'h38000 + 20'hA0, S_ESI, "D2 PUSHAD skip ESI"); eqm(20'h38000 + 20'hA4, S_EDI, "D2 PUSHAD skip EDI");
    eqm(20'h38000 + 20'hA8, S_EBP, "D2 PUSHAD skip EBP"); eqm(20'h38000 + 20'hAC, S_ESP, "D2 PUSHAD skip ESP");
    eqm(20'h38000 + 20'hB0, S_EAX, "D3 CALL skip EAX"); eqm(20'h38000 + 20'hB4, S_ESP, "D3 CALL skip ESP");
    eqm(20'h38000 + 20'hB8, S_ESP, "D4 PUSHFD skip ESP");

    // ---------------- capture blocks (state at resume) ----------------
    chk_cap("T3 ADD skip",     20'h100, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T4 INC skip",     20'h124, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T5 CMPXCHG skip", 20'h148, S_EFL, 32'hCAFEBABE, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T6 CMPXCHG8B skip", 20'h16C, S_EFL, 32'hCAFEBABE, S_ECX, 32'h0BADF00D, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T1 COW retry done", 20'h190, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T2 WR SUP skip",  20'h1B4, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("T2B WR SUPRO skip", 20'h1D8, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TRDSUPRW skip",   20'h1FC, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TRDSUPRO skip",   20'h220, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    // At CAP_TRD2_0 EAX holds the second read (0x77778888 just written);
    // the first read 0x8E8E8E8E was saved to H_TWO_RD0 (checked at header +0x68).
    chk_cap("TRD2_0 success",  20'h244, S_EFL, 32'h77778888, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TRD2_1 skip",     20'h268, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TWR2_1 skip",     20'h28C, S_EFL, S_EAX, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TSTACK push/pop retry", 20'h2B0, S_EFL, 32'h89ABCDEF, S_ECX, S_EDX, S_EBX, S_EBP, S_ESI, S_EDI, S_ESP);
    chk_cap("TREP retry done", 20'h2D4, S_EFL, S_EAX, 32'd0, S_EDX, S_EBX, S_EBP, 32'h00415810, 32'h00417008, S_ESP);
    chk_cap("TREPZ skip",      20'h2F8, S_EFL, 32'hDEADBEEF, 32'd8, S_EDX, S_EBX, S_EBP, S_ESI, 32'h00412000, S_ESP);

    // ---------------- final physical memory ----------------
    eqm(20'h36000, 32'h51525354, "SUP_RW first dword unchanged by user write faults");
    eqm(20'h36100, 32'hC0FFEE02, "SUP_RW+0x100 supervisor WP=1 write persisted");
    eqm(20'h37000, 32'h000000A1, "SUP_RO unchanged by failed supervisor/user writes");
    eqm(20'h3E000, 32'h8E8E8E8E, "phys 0x3E000 (PT2[0]) unchanged by PDE U/S=0 user writes");
    eqm(20'h3F000, 32'h9F9F9F9F, "phys 0x3F000 (PT2[1]) unchanged by PTE U/S=0 user writes");
    eqm(20'h35000, 32'h12345678, "DATA_RO phys after COW retry");
    eqm(20'h35004, 32'h0BADF00D, "DATA_RO phys+4 unchanged");
    eqm(20'h35008, 32'hC0C0C0C0, "DATA_RO phys+8 pattern untouched");
    eqm(20'h39FF8, 32'h11111111, "REP committed iteration 0 phys");
    eqm(20'h39FFC, 32'h22222222, "REP committed iteration 1 phys");
    eqm(20'h3A000, 32'h33333333, "REP retried iteration 2 phys");
    eqm(20'h3A004, 32'h44444444, "REP retried iteration 3 phys");
    eqm(20'h3A008, 32'h3A3A3A3A, "REP page2 beyond final EDI untouched");
    // The CALL COW retry return address was observed right after the call
    // returned through H_CALLRET_MEM (== expt[29], header +0x4C) while the
    // COW page was still mapped. Afterwards the same stack slot was reused by
    // later pushes/CAPTURE frames; at end of test it holds the EAX=DEADBEEF
    // of the last pushad frame (CAP_TREPZ), which also proves CAP_TREPZ ran on
    // the remapped 0x3C000 stack page.
    eqm(20'h3C000 + 20'hEE0, 32'h00412000, "phys new stack page holds final CAP_TREPZ pushad-frame EDI");
    // Session E's user_e pushfd at ESP=0x411F00 overwrites slot 0x411EFC
    // (phys 0x3CEFC) with the committed EFLAGS=0x2 read back from user mode.
    eqm(20'h3C000 + 20'hEFC, 32'h00000002, "phys new stack page slot 0x3CEFC holds session E pushfd EFLAGS=2");
    eqm(20'h3C000, 32'h00000000, "phys 0x3C000 offset 0 still zero (no stray writes)");
    eqm(20'h3D000, 32'h00000000, "phys 0x3D000 frame page low dword 0 still zero");
    eqm(20'h3D004, 32'h00000000, "phys 0x3D004 frame page low dword 1 still zero");
    // Session E: frame page phys 0x3D000 mapped at linear 0x41F000 (PT1[0x1F]);
    // the 5-dword frame starts at 0x41FFF4 = phys offset 0xFF4.
    eqm(20'h3DFF4, rd32(20'hB858), "E frame page slot +0xFF4 holds the frame's oldEIP");
    chk(rd32(20'hB858) >= 32'h00400000 && rd32(20'hB858) < 32'h00403000, "E frame oldEIP is the user_e_entry label in user code range");
    chk(rd32(20'hB858) != expt[31], "E frame oldEIP (user_e_entry) differs from faulting IRETD saved EIP (kernel identity label)");
    eqm(20'h3DFF8, 32'h0000001B, "E frame page slot +0xFF8 holds newCS=0x1B");
    eqm(20'h3DFFC, 32'h00000002, "E frame page slot +0xFFC holds newEFLAGS=0x2");
    eqm(20'h3B000, 32'h00411F00, "E old-stack page phys 0x3B000 dword0 oldESP=0x411F00");
    eqm(20'h3B004, 32'h00000023, "E old-stack page phys 0x3B004 dword1 oldSS=0x23");
    // Final page-table sanity.
    eqm(20'h22000 + 20'h12*4, 32'h00035005, "PT1[0x12] DATA_RO left RO after prep3");
    eqm(20'h22000 + 20'h17*4, 32'h0003A007, "PT1[0x17] REP2 repaired to RW");
    // COW retries in session A mapped the stack to 0x3C007. kern_ret_b then
    // re-pointed PT1[0x11] to the original page 0x34005 read-only for session D.
    // Session E's iret_outer_prepare finally remapped PT1[0x11]=0x0003C007 so
    // user_e could pushfd on the repaired COW stack page.
    eqm(20'h22000 + 20'h11*4, 32'h0003C007, "PT1[0x11] final RW mapping to phys 0x3C000 set by session E");
    eqm(20'h22000 + 20'h1F*4, 32'h0003D003, "PT1[0x1F] final supervisor RW mapping to IRET frame page phys 0x3D000");
    eqm(20'h22000 + 20'h20*4, 32'h0003B003, "PT1[0x20] repaired by #PF handler to phys 0x3B000 P|RW U/S=0");
    eqm(20'h22000 + 20'h10*4, 32'h00033007, "PT1[0x10] control page unchanged");
    eqm(20'h23000 + 0, 32'h0003E007, "PT2[0] unchanged");
    eqm(20'h23000 + 4, 32'h0003F003, "PT2[1] unchanged U/S=0");
    eqm(20'h20000 + 8, 32'h00023003, "PD[2] final supervisor-only (session B)");

    $display("BATCH4B S2 SELFTEST PASS test=%s checks completed", testname);
    $finish;
  end
endmodule
