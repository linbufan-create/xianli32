// tb_xianli32_s3a1_s2v2_cpu_compat.sv -- S3a-1 adaptation of the frozen S2-v2 CPU directed TB
// (original preserved unchanged at sim/tb_xianli32_s2v2_cpu.sv).
// ONLY the PT0[0x80] read-count expectation differs from the original:
//   original: chk(pte80_reads >= 3, "PT0[0x80] read count >= 3 (normal ld read, write, readback)");
//             (valid for the walk-only S2-v2 MMU, where every translated access re-walks)
//   adapted : instead of a bare constant, the TB now observes the DUT's TLB (read-only peeks at
//             dut.u_mmu.u_tlb fill/lookup) and checks the counting relationship:
//               pte80_reads == tlb_fill80        one walker PTE read per TLB fill of VPN 0x80,
//                                                 zero PTE reads on every TLB hit
//               tlb_lookup80 == tlb_fill80 + tlb_lookup80_hits
//                                                 every translation of VPN 0x80 is either a miss
//                                                 (which walks once and fills) or a hit
//               tlb_fill80 == 1, tlb_lookup80_hits == tlb_lookup80 - 1
//                                                 the ld/write/readback/INS sequence in
//                                                 s2v2_cpu_main.asm touches VPN 0x80 several times
//                                                 while the 16-entry TLB has no invalidation, so the
//                                                 first ld misses and every later access hits.
// Every functional/permission/fault/checkpoint assertion is unchanged.
// Walk-count evidence for invalidation-driven re-walks (INVLPG / CR3 / PG flush) is in
// sim/tb_xianli32_s3a1_cpu.sv + sim/tb_xianli32_s3a1_mmu.sv.
// 1 MiB RAM, combinational imem 16B/line + dmem byte enables, simple port
// responder returning 0xA5. Runs sim/tests/s2v2_cpu_main.asm. Monitors all
// memory transactions after CR0.PG first becomes 1 and checks final RAM.
`timescale 1ns/1ps
module tb_xianli32_s3a1_s2v2_cpu_compat;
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

  function automatic [31:0] rd32(input [19:0] a);
    rd32 = {mem[a + 20'd3], mem[a + 20'd2], mem[a + 20'd1], mem[a]};
  endfunction

  integer cycle = 0;
  integer tr_count = 0;
  integer exc_seen = 0;
  integer io_count = 0;
  integer bus_log_n = 0;
  integer pde1_reads = 0, pte1_reads = 0, pte50_reads = 0, pte80_reads = 0, pte81_reads = 0;
  integer pde0_reads = 0, wr_70004 = 0, wr_70008 = 0, wr_80000_region = 0;
  integer imem_pg_count = 0, dmem_pg_count = 0;
  integer tlb_fill80 = 0, tlb_lookup80 = 0, tlb_lookup80_hits = 0;
  logic [3:0] mmu_state_d = 4'd0;
  logic pg_active = 1'b0;
  logic first_bus_seen = 1'b0;
  logic first_bus_is_d = 1'b0;
  logic first_bus_byp = 1'b0;
  logic [31:0] first_bus_addr = 32'd0;
  logic first_imem_seen = 1'b0;
  logic [31:0] first_imem_addr = 32'd0;
  logic first_imem_byp = 1'b0;

  always_ff @(posedge clk) begin
    if (rst_n) begin
      cycle <= cycle + 1;
      // S3a-1 read-only TLB observation for VPN 0x00080 (VA 0x80000..0x80FFF).
      if (dut.u_mmu.tlb_fill_c && (dut.u_mmu.tlb_pend_vpn_q == 20'h00080))
        tlb_fill80 <= tlb_fill80 + 1;
      if ((dut.u_mmu.state_q == 4'd10) && (mmu_state_d != 4'd10) &&
          (dut.u_mmu.la_q[31:12] == 20'h00080)) begin
        tlb_lookup80 <= tlb_lookup80 + 1;
        if (dut.u_mmu.tlb_hit_c) tlb_lookup80_hits <= tlb_lookup80_hits + 1;
      end
      if (trace.valid) tr_count <= tr_count + 1;
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        $display("EXC #%0d cycle=%0d vec=%0d err=%08x has_err=%0d saved_eip=%08x cr2=%08x cpl=%0d",
                 exc_seen, cycle, exc_trace.vector, exc_trace.error_code,
                 exc_trace.has_error, exc_trace.saved_eip, dut.cr2_q, dut.cpl_q);
      end
      if (io_req.valid && !io_busy_q) begin
        io_count <= io_count + 1;
        $display("IO #%0d cycle=%0d write=%0d addr=%04x size=%0d wdata=%08x",
                 io_count, cycle, io_req.write, io_req.addr, io_req.size, io_req.wdata);
      end
      if (dut.cr0_q[31] && !pg_active) begin
        pg_active <= 1'b1;
        $display("PG_ON cycle=%0d cr0=%08x cr3=%08x", cycle, dut.cr0_q, dut.cr3_q);
      end
      if (dut.cr0_q[31]) begin
        if (dmem_req.valid) begin
          dmem_pg_count <= dmem_pg_count + 1;
          if (bus_log_n < 160) begin
            bus_log_n <= bus_log_n + 1;
            $display("BUS #%0d cyc=%0d D %s pa=%08x bypass=%0d be=%h wdata=%08x",
                     bus_log_n, cycle, dmem_req.write ? "WR" : "RD", dmem_req.addr,
                     dmem_req.bypass, dmem_req.be, dmem_req.wdata);
          end
          if (!first_bus_seen) begin
            first_bus_seen <= 1'b1;
            first_bus_is_d <= 1'b1;
            first_bus_addr <= dmem_req.addr;
            first_bus_byp <= dmem_req.bypass;
          end
          if (!dmem_req.write) begin
            if (dmem_req.addr == 32'h00020000) pde0_reads <= pde0_reads + 1;
            if (dmem_req.addr == 32'h00020004) pde1_reads <= pde1_reads + 1;
            if (dmem_req.addr == 32'h00021004) pte1_reads <= pte1_reads + 1;
            if (dmem_req.addr == 32'h00021140) pte50_reads <= pte50_reads + 1;
            if (dmem_req.addr == 32'h00021200) pte80_reads <= pte80_reads + 1;
            if (dmem_req.addr == 32'h00021204) pte81_reads <= pte81_reads + 1;
          end else begin
            if (dmem_req.addr == 32'h00070004) wr_70004 <= wr_70004 + 1;
            if (dmem_req.addr == 32'h00070008) wr_70008 <= wr_70008 + 1;
            if (dmem_req.addr[31:12] == 20'h80000) wr_80000_region <= wr_80000_region + 1;
          end
        end
        if (imem_req.valid) begin
          imem_pg_count <= imem_pg_count + 1;
          if (bus_log_n < 160) begin
            bus_log_n <= bus_log_n + 1;
            $display("BUS #%0d cyc=%0d I RD pa=%08x bypass=%0d", bus_log_n, cycle, imem_req.addr, imem_req.bypass);
          end
          if (!first_bus_seen) begin
            first_bus_seen <= 1'b1;
            first_bus_is_d <= 1'b0;
            first_bus_addr <= imem_req.addr;
            first_bus_byp <= imem_req.bypass;
          end
          if (!first_imem_seen) begin
            first_imem_seen <= 1'b1;
            first_imem_addr <= imem_req.addr;
            first_imem_byp <= imem_req.bypass;
          end
        end
      end
    end
  end
  always_ff @(posedge clk) mmu_state_d <= dut.u_mmu.state_q;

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

  task automatic eq32(input logic [31:0] actual, input logic [31:0] expv, input string msg);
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

  task automatic eqm(input [19:0] a, input [31:0] expv, input string msg);
    begin
      eq32(rd32(a), expv, msg);
    end
  endtask

  string hexfile, testname;
  integer maxc, n, k;
  logic done;
  logic [31:0] pg_next_va, exp_line, alias_pg_next;

  initial begin
    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s2v2_cpu_main.hex";
    if (!$value$plusargs("TEST=%s", testname)) testname = "s3a1_compat_s2v2_cpu";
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
    pg_next_va = rd32(20'hB104);
    exp_line = ((32'h00040000 + (pg_next_va - 32'h00001000)) & 32'hFFFFFFF0);
    alias_pg_next = 32'h00040000 + (pg_next_va - 32'h00001000);
    $display("SUMMARY test=%s cycles=%0d tr=%0d state=%0d halted=%0d sig=%08x stage2_tag=%08x pg_next_va=%08x exp_alias_fetch_line=%08x",
             testname, cycle, tr_count, dut.state_q, halted, rd32(20'hB000), rd32(20'hB108), pg_next_va, exp_line);
    $display("MONITOR pg_active=%0d first_bus_is_d=%0d first_bus_addr=%08x first_bus_byp=%0d first_imem_addr=%08x first_imem_byp=%0d imem_pg=%0d dmem_pg=%0d",
             pg_active, first_bus_is_d, first_bus_addr, first_bus_byp, first_imem_addr, first_imem_byp, imem_pg_count, dmem_pg_count);
    $display("MONITOR pde0_reads=%0d pde1_reads=%0d pte1_reads=%0d pte50_reads=%0d pte80_reads=%0d pte81_reads=%0d wr_70004=%0d wr_70008=%0d wr_80000_region=%0d io_count=%0d exc_seen=%0d",
             pde0_reads, pde1_reads, pte1_reads, pte50_reads, pte80_reads, pte81_reads, wr_70004, wr_70008, wr_80000_region, io_count, exc_seen);
    $display("MONITOR_TLB vpn=00080 pte_reads=%0d tlb_fills=%0d tlb_lookups=%0d tlb_hits=%0d tlb_misses=%0d",
             pte80_reads, tlb_fill80, tlb_lookup80, tlb_lookup80_hits, tlb_lookup80 - tlb_lookup80_hits);

    chk(done, "core reached HALT within timeout");
    chk(dut.state_q == 4'd5, "ended in S_HALT (state_q==5)");
    eqm(20'hB000, 32'h5A5A1234, "OBS_SIG success signature");
    eqm(20'hB100, 32'h53325632, "CK_MAGIC");
    eqm(20'hB108, 32'h53544550, "stage2 entered at VA 0x50000 (tag STEP)");

    // First bus activity after CR0.PG=1: page walk for VA 0x00001xxx.
    chk(first_bus_seen, "bus activity observed after PG enable");
    chk(pg_active, "CR0.PG observed high");
    chk(first_bus_is_d, "first post-PG bus transaction is a dmem table read (not direct imem)");
    eq32(first_bus_addr, 32'h00020000, "first post-PG transaction reads PDE[0] at phys 0x20000");
    chk(first_bus_byp == 1'b1, "first post-PG PDE read is a bypass walker read");
    chk(pde0_reads >= 1, "PDE[0] read count >= 1");
    chk(pte1_reads >= 1, "PT0[1] PTE (phys 0x21004) read count >= 1");
    chk(first_imem_seen, "post-PG imem fetch observed");
    chk(first_imem_byp == 1'b1, "post-PG first imem fetch is walker/translated bypass read");
    eq32(first_imem_addr, exp_line, "first post-PG imem physical line == alias 0x40000 page line");
    chk(pg_next_va >= 32'h00001000 && pg_next_va < 32'h00002000, "CK_PGNEXT lies in remapped VA page 0x1000..0x1FFF");
    chk(mem[pg_next_va[19:0]] == 8'hF4, "low physical original at pg_next is patched HLT 0xF4");
    chk(mem[alias_pg_next[19:0]] == 8'hEA, "copied alias page at pg_next holds far JMP opcode 0xEA");

    // Normal ld / prb / fault walks through non-identity tables.
    chk(pde0_reads >= 1, "PDE[0] reads for data/probe walks >= 1");
    chk(pte50_reads >= 1, "PT0[0x50] read count >= 1 (stage2 fetch VA 0x50000)");
    // S3a-1 adaptation (see header): derive the PTE read count from the observed TLB fill/hit counts.
    chk(pte80_reads == tlb_fill80, "PT0[0x80] walker reads == TLB fills of VPN 0x80 (1 read per fill, 0 per hit)");
    chk(tlb_lookup80 == tlb_fill80 + tlb_lookup80_hits, "VPN 0x80 lookups == fills + hits (every translation is a miss-fill or a hit)");
    chk(tlb_fill80 == 1, "VPN 0x80 filled exactly once (first ld misses and walks; entry stays resident: no invlpg/CR3/PG flush/eviction in this test)");
    chk(tlb_lookup80_hits == tlb_lookup80 - 1, "every VPN 0x80 translation after the first ld hits the TLB (no re-walk on write/readback/INS/prb)");
    chk(tlb_lookup80 >= 2, "VPN 0x80 translated more than once (hit path actually exercised)");
    chk(pte81_reads >= 1, "PT0[0x81] read count >= 1 (RO INS probe walk)");
    chk(imem_pg_count >= 4, "multiple translated imem fetches after PG");
    chk(wr_70004 >= 1, "normal ld write committed at mapped PA 0x70004");
    chk(wr_70008 >= 1, "INS writeback committed at mapped PA 0x70008");
    chk(wr_80000_region == 0, "no post-PG write ever targets decoy physical 0x80000 page");

    // Final physical memory state.
    eqm(20'h70000, 32'hA5A50001, "mapped PA 0x70000 holds preinit value");
    eqm(20'h70004, 32'h11223344, "mapped PA 0x70004 holds normal write data");
    eqm(20'h70008, 32'h000000A5, "mapped PA 0x70008 holds INS port dword 0xA5");
    eqm(20'h7000C, 32'h44444444, "mapped PA 0x7000C unchanged after normal read");
    eqm(20'h71000, 32'h7100AAAA, "RO mapped PA 0x71000 unchanged by faulted INS");
    eqm(20'h80000, 32'hDEAD0001, "decoy phys 0x80000 dword0 untouched");
    eqm(20'h80004, 32'hDEAD0002, "decoy phys 0x80004 dword1 untouched");
    eqm(20'h80008, 32'hDEAD0003, "decoy phys 0x80008 dword2 untouched");
    eqm(20'h8000C, 32'hDEAD0004, "decoy phys 0x8000C dword3 untouched");
    eqm(20'h80200, 32'hDEAD0200, "decoy phys 0x80200 untouched");

    // Checkpoints written by the program.
    eqm(20'hB10C, 32'hA5A50001, "CK_RD1 normal ld read returns mapped value");
    eqm(20'hB110, 32'h11223344, "CK_WR_RD normal ld write/readback");
    eqm(20'hB114, 32'h55667788, "CK_INS_EAX EAX retains preset value (core string-INS semantics)");
    eqm(20'hB13C, 32'h0008000C, "CK_INS_EDI EDI advanced by 4 after successful INSD");
    eqm(20'hB118, 32'h000000A5, "CK_INS_RD readback after INS writeback");
    eqm(20'hB11C, 32'h44444444, "CK_RD_AFTER_PRB normal ld after prb");
    eqm(20'hB124, 32'd1, "CK_PFCNT exactly one #PF");
    eqm(20'hB128, 32'h00000003, "CK_PFERR supervisor write to RO present page (P=1,W=1)");
    eqm(20'hB12C, 32'h00081000, "CK_PFCR2 faulting linear address");
    eqm(20'hB134, 32'h46554C54, "CK_AFTER_FAULT handler resumed after faulting INSD");
    eqm(20'hB138, 32'h99887766, "CK_FAULT_EAX EAX rolled back across faulted INS");
    eqm(20'hB140, 32'h00081000, "CK_FAULT_EDI EDI rolled back across faulted INS");
    eq32(rd32(20'hB130), rd32(20'hB120), "CK_PFEIP equals precomputed fault instruction VA");
    chk(rd32(20'hB130) >= 32'h00050000 && rd32(20'hB130) < 32'h00051000, "CK_PFEIP lies in stage2 non-identity page");
    eq32(io_count, 32'd1, "exactly one port transaction (faulted probe never reached port)");
    eq32(exc_seen, 32'd1, "exact one architectural exception trace (#PF)");

    $display("CPU_DIRECTED_SUMMARY checks_passed=%0d checks_failed=%0d io_count=%0d exc_seen=%0d pf_count=%0d",
             checks_pass, checks_fail, io_count, exc_seen, rd32(20'hB124));
    if (checks_fail != 0) begin
      $display("CPU_DIRECTED_RESULT FAIL");
      $fatal(1);
    end else begin
      $display("CPU_DIRECTED_RESULT PASS");
      $finish;
    end
  end
endmodule
