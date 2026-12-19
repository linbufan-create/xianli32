// tb_xianli32_s3a1_cpu.sv -- CPU-level S3a-1 base-TLB directed test (isolated draft).
// 1 MiB RAM, combinational imem 16B/line + dmem byte enables, simple IO responder.
// Runs sim/tests/s3a1_cpu_main.asm (assembled to build/s3a1_cpu_main.hex).
// Monitors page-walker PTE reads, #PF exception traces, final physical memory,
// the result page produced by the test, and the final TLB state.
`timescale 1ns/1ps
module tb_xianli32_s3a1_cpu;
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

  integer bk, ridx, widx, wbk, wfk;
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
        for (wfk = 0; wfk < 4; wfk = wfk + 1) begin
          mem[{dmem_req.addr[19:3], 3'b000} + wfk[19:0]] <= 8'(dmem_req.wdata >> (8 * wfk));
          mem[{dmem_req.addr[19:3], 3'b000} + 20'd4 + wfk[19:0]] <= 8'(dmem_req.wdata_hi >> (8 * wfk));
        end
      end else begin
        widx = 0;
        for (wfk = 0; wfk < 4; wfk = wfk + 1) begin
          if (dmem_req.be[wfk]) begin
            mem[{dmem_req.addr[19:2], 2'b00} + wfk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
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

  function automatic [31:0] rd32(input [19:0] a);
    rd32 = {mem[a + 20'd3], mem[a + 20'd2], mem[a + 20'd1], mem[a]};
  endfunction

  integer checks_pass = 0, checks_fail = 0;
  task automatic chk(input logic cond, input string msg);
    begin
      if (!cond) begin
        checks_fail = checks_fail + 1;
        $display("CHECK FAIL: %s", msg);
      end else begin
        checks_pass = checks_pass + 1;
        $display("CHECK PASS: %s", msg);
      end
    end
  endtask
  task automatic eq32(input [31:0] actual, input [31:0] expv, input string msg);
    begin
      if (actual !== expv) begin
        checks_fail = checks_fail + 1;
        $display("CHECK FAIL: %s expected=%08x actual=%08x", msg, expv, actual);
      end else begin
        checks_pass = checks_pass + 1;
        $display("CHECK PASS: %s expected=%08x actual=%08x", msg, expv, actual);
      end
    end
  endtask

  // Page-walker PTE read counters for the non-identity VAs: PTE1[i] at phys 0x22100+4*i
  // (entries 64..76 of the single page table at 0x22000).
  integer pte_reads [0:15];
  integer pde0_reads = 0, pde1_reads = 0;
  integer exc_seen = 0, pf_seen = 0;
  integer imem_pg_count = 0, dmem_pg_count = 0;
  logic pg_active = 1'b0;
  integer k;
  integer m;
  initial begin
    for (k = 0; k < 16; k = k + 1) pte_reads[k] = 0;
  end

  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        if (exc_trace.vector == 14) pf_seen <= pf_seen + 1;
        $display("EXC #%0d vec=%0d err=%08x has_err=%0d saved_eip=%08x cr2=%08x cpl=%0d",
                 exc_seen + 1, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip, dut.cr2_q, dut.cpl_q);
      end
      if (dut.cr0_q[31] && !pg_active) begin
        pg_active <= 1'b1;
        $display("PG_ON cr0=%08x cr3=%08x", dut.cr0_q, dut.cr3_q);
      end
      if (dut.cr0_q[31]) begin
        if (dmem_req.valid) begin
          dmem_pg_count <= dmem_pg_count + 1;
          if (!dmem_req.write) begin
            if (dmem_req.addr == 32'h00020000) pde0_reads <= pde0_reads + 1;
            if (dmem_req.addr == 32'h00020004) pde1_reads <= pde1_reads + 1;
            for (m = 0; m < 16; m = m + 1)
              if (dmem_req.addr == (32'h00022100 + m*4)) pte_reads[m] <= pte_reads[m] + 1;
          end
        end
        if (imem_req.valid) imem_pg_count <= imem_pg_count + 1;
      end
    end
  end

  string hexfile, testname;
  integer maxc, n;
  logic done;
  logic [31:0] bits_lo, bits_hi, fcnt, fidx, verdict;
  integer e;

  initial begin
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s3a1_cpu_main.hex";
    if (!$value$plusargs("TEST=%s", testname)) testname = "s3a1_cpu";
    if (!$value$plusargs("MAXC=%d", maxc)) maxc = 20000000;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh(hexfile, mem);
    // Reset-vector stub at 0xFFFF0: far JMP 0000:1000 (EA 00 10 00 00).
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
    bits_lo = rd32(20'h3F004);
    bits_hi = rd32(20'h3F008);
    fcnt    = rd32(20'h3F00C);
    fidx    = rd32(20'h3F010);
    verdict = rd32(20'h3F104);
    $display("SUMMARY test=%s cycles=%0d tr=%0d state=%0d halted=%0d progress=%08x verdict=%08x sig=%08x bits_lo=%08x bits_hi=%08x fcnt=%0d fidx=%0d",
             testname, n, 0, dut.state_q, halted, rd32(20'h3F100), verdict, rd32(20'h3F000), bits_lo, bits_hi, fcnt, fidx);
    $display("MONITOR pde0=%0d pde1=%0d imem_pg=%0d dmem_pg=%0d exc=%0d pf=%0d",
             pde0_reads, pde1_reads, imem_pg_count, dmem_pg_count, exc_seen, pf_seen);
    $display("MONITOR pte_reads: 0=%0d 1=%0d 2=%0d 3=%0d 4=%0d 5=%0d 6=%0d 7=%0d 8=%0d 9=%0d 10=%0d 11=%0d 12=%0d 13=%0d 14=%0d 15=%0d",
             pte_reads[0], pte_reads[1], pte_reads[2], pte_reads[3], pte_reads[4], pte_reads[5],
             pte_reads[6], pte_reads[7], pte_reads[8], pte_reads[9], pte_reads[10], pte_reads[11],
             pte_reads[12], pte_reads[13], pte_reads[14], pte_reads[15]);
    for (e = 0; e < 8; e = e + 1)
      $display("FLOG[%0d] err=%08x cr2=%08x", e, rd32(20'h3F020 + e*8), rd32(20'h3F024 + e*8));
    $display("SYS tr_valid=%0d tr_sel=%04x tr_base=%08x tr_limit=%08x tr_acc=%02x tss[0..3]=%08x %08x %08x %08x",
             dut.tr_valid_q, dut.tr_sel_q, dut.tr_base_q, dut.tr_limit_q, dut.tr_acc_q,
             rd32(20'h06800), rd32(20'h06804), rd32(20'h06808), rd32(20'h0680C));

`ifdef TB_HAS_TLB
    // Final TLB observability dump (non-architectural; S3a-1 RTL only).
    $display("TLB valid_o=%04x repl_o=%0d entries:",
             dut.u_mmu.tlb_valid_o, dut.u_mmu.u_tlb.repl_o);
    for (e = 0; e < 16; e = e + 1)
      if (dut.u_mmu.u_tlb.valid_q[e])
        $display("TLB   slot %0d: vpn=%05x pfn=%05x rw=%0d us=%0d",
                 e, dut.u_mmu.u_tlb.vpn_q[e], dut.u_mmu.u_tlb.pfn_q[e],
                 dut.u_mmu.u_tlb.rw_q[e], dut.u_mmu.u_tlb.us_q[e]);
`else
    $display("TLB DUMP SKIPPED: built against baseline RTL without TLB (TB_HAS_TLB not defined)");
`endif

    chk(done, "core reached HALT within timeout");
    chk(dut.state_q == 4'd5, "ended in S_HALT (state_q==5)");
    eq32(rd32(20'h3F000), 32'h53334131, "S3A1 result signature");
    eq32(verdict, 32'h0000600D, "asm verdict 0x600D (all 45 check bits set)");
    eq32(bits_lo, 32'hFFFF_FFFF, "asm check bits 0..31 all set");
    eq32(bits_hi, 32'h0000_1FFF, "asm check bits 32..44 all set");
    eq32(fcnt, 32'd5, "fault count");
    eq32(fidx, 32'd5, "fault log index");
    eq32(rd32(20'h3F020), 32'h5, "F0 err ring3 read cached sup page -> P|U");
    eq32(rd32(20'h3F024), 32'h42000, "F0 cr2");
    eq32(rd32(20'h3F028), 32'h7, "F1 err ring3 write cached sup page -> P|W|U");
    eq32(rd32(20'h3F02C), 32'h42000, "F1 cr2");
    eq32(rd32(20'h3F030), 32'h5, "F2 err ring3 read sup RO page via walker permission -> P|U");
    eq32(rd32(20'h3F034), 32'h47000, "F2 cr2");
    eq32(rd32(20'h3F038), 32'h3, "F3 err ring0 write RO hit with WP=1 -> P|W");
    eq32(rd32(20'h3F03C), 32'h41024, "F3 cr2");
    eq32(rd32(20'h3F040), 32'h0, "F4 err non-present read -> P=0");
    eq32(rd32(20'h3F044), 32'h46000, "F4 cr2");

    // Physical memory evidence: non-identity + stale behavior.
    eq32(rd32(20'h30020), 32'hAAAA0001, "T1 write via VA 0x40020 landed at PA 0x30020");
    eq32(rd32(20'h30024), 32'hBBBB0002, "T2 stale write via VA 0x40024 landed at old PA 0x30024");
    eq32(rd32(20'h35024), 32'h3500BBBB, "T2 new PA 0x35024 untouched while TLB stale");
    eq32(rd32(20'h35028), 32'hBBBB0003, "T2 write via VA 0x40028 after INVLPG landed at new PA 0x35028");
    eq32(rd32(20'h30000), 32'h11111111, "PA 0x30000 original pattern kept");
    eq32(rd32(20'h35000), 32'h3500DDDD, "PA 0x35000 new page pattern kept");
    eq32(rd32(20'h32000), 32'h3200AAAA, "T3 ring3 write to sup page did not modify PA 0x32000");
    eq32(rd32(20'h31020), 32'hCCCC0001, "T4 ring0 WP=0 write to RO page landed at PA 0x31020");
    eq32(rd32(20'h31024), 32'h3100DDDD, "T4 ring0 WP=1 write to RO page faulted, PA 0x31024 unchanged");
    eq32(rd32(20'h36000), 32'h3600FFFF, "T5 PA 0x36000 pattern for retried non-present load");

    // Walker PTE read counts prove TLB hits vs walks and no install on failure.
    chk(pte_reads[0] == 2, "PTE[0] walked twice (initial T1 walk, then after selective INVLPG in T2; no later access re-walked it)");
    chk(pte_reads[1] == 1, "PTE[1] walked once (WP hit re-check did not walk)");
    chk(pte_reads[2] == 1, "PTE[2] walked once (ring3 permission faults on hit did not walk)");
    chk(pte_reads[3] == 2, "PTE[3] walked twice (stale hit then CR3 flush)");
    chk(pte_reads[4] == 2, "PTE[4] walked twice (initial, after selective INVLPG of its own VPN)");
    chk(pte_reads[5] == 0, "PTE[5] never walked (remap target page accessed only via identity alias)");
    chk(pte_reads[6] == 2, "PTE[6] walked twice (non-present fault, then retry after handler patch)");
    chk(pte_reads[7] == 2, "PTE[7] walked twice (ring3 permission fault did not install; ring0 walked)");
    chk(pte_reads[8] == 2, "PTE[8] walked twice (initial, after CR3 same-value flush)");
    chk(pte_reads[9] == 2, "PTE[9] walked twice (initial, after CR0.PG toggle)");
    chk(pte_reads[10] == 0, "PTE[10] never walked");
    chk(pte_reads[11] == 2, "PTE[11] walked twice (fetch initial, after INVLPG; stale call hit)");
    chk(pte_reads[12] == 1, "PTE[12] walked once (ring3 code page fetch)");
    chk(pte_reads[13] == 0 && pte_reads[14] == 0 && pte_reads[15] == 0, "PTE[13..15] never walked");
    chk(exc_seen == 5 && pf_seen == 5, "exactly five #PF exceptions traced");
    chk(pde0_reads >= 12, "PDE[0] walker reads observed (every miss walks)");
    chk(pde1_reads == 0, "PDE[1] never read (all test VAs below 4 MiB)");
`ifdef TB_HAS_TLB
    chk(dut.u_mmu.tlb_valid_o != 16'h0000, "TLB holds at least one valid entry at end");
`endif

    $display("CPU_DIRECTED_SUMMARY test=%s checks_passed=%0d checks_failed=%0d", testname, checks_pass, checks_fail);
    if (checks_fail == 0) $display("CPU_DIRECTED_RESULT PASS");
    else $display("CPU_DIRECTED_RESULT FAIL");
    if (checks_fail != 0) $fatal(1, "s3a1 cpu directed errors");
    $finish;
  end
endmodule
