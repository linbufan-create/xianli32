# s3a1_make_adapt_tb.py -- generate the S3a-1 TLB-observation variant of the
# frozen Batch 4B S2 TB. Only changes: module name, TLB dump/trace helpers,
# dump calls. All transaction-level checks remain byte-identical to the
# original TB (sim/tb_xianli32_batch4b_s2.sv is never modified).
import io, os, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = os.path.join(root, 'sim', 'tb_xianli32_batch4b_s2.sv')
dst = os.path.join(root, 'sim', 'tb_xianli32_s3a1_s2_tlb_adapt.sv')
s = io.open(src, 'r', encoding='ascii').read()

s = s.replace('module tb_xianli32_batch4b_s2;', 'module tb_xianli32_s3a1_s2_tlb_adapt;', 1)
assert 'module tb_xianli32_s3a1_s2_tlb_adapt;' in s

trace_block = r'''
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
'''
anchor = '  initial begin\n    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s2_main.hex";'
assert anchor in s
s = s.replace(anchor, trace_block + '    if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "build/s2_main.hex";', 1)

anchor2 = '    // ---------------- run end state ----------------'
assert s.count(anchor2) == 1
s = s.replace(anchor2, '    // S3a-1 TLB dump before the first check so red runs still show the table.\n    dump_tlb(done ? "HALT" : "TIMEOUT");\n' + anchor2, 1)
io.open(dst, 'w', encoding='ascii', newline='\n').write(s)
print('wrote', dst, len(s))
