// tb_xianli32_tlb.sv -- S3a-1 directed self-test for xianli32_tlb.
// Covers: reset, 16-entry residency, VPN-only full-width tag compare, same-VPN
// fill updates in place, round-robin replacement, selective INVLPG keeping
// unrelated entries, flush_all > invlpg > fill same-cycle priority, permission
// bit pass-through, combinational lookup and staleness until invalidation.

module tb_xianli32_tlb;
  localparam int ENTRIES = 16;

  logic        clk;
  logic        rst_n;
  logic [19:0] lookup_vpn;
  logic        hit;
  logic [19:0] hit_pfn;
  logic        hit_rw, hit_us;
  logic        fill;
  logic [19:0] fill_vpn, fill_pfn;
  logic        fill_rw, fill_us;
  logic        invlpg;
  logic [19:0] invlpg_vpn;
  logic        flush_all;
  logic [ENTRIES-1:0] valid;
  logic [3:0]  repl;

  xianli32_tlb #(.ENTRIES(ENTRIES)) dut (
    .clk_i        (clk),
    .rst_ni       (rst_n),
    .lookup_vpn_i (lookup_vpn),
    .hit_o        (hit),
    .hit_pfn_o    (hit_pfn),
    .hit_rw_o     (hit_rw),
    .hit_us_o     (hit_us),
    .fill_i       (fill),
    .fill_vpn_i   (fill_vpn),
    .fill_pfn_i   (fill_pfn),
    .fill_rw_i    (fill_rw),
    .fill_us_i    (fill_us),
    .invlpg_i     (invlpg),
    .invlpg_vpn_i (invlpg_vpn),
    .flush_all_i  (flush_all),
    .valid_o      (valid),
    .repl_o       (repl)
  );

  initial clk = 1'b0;
  always #5 clk = ~clk;

  int checks = 0;
  int errors = 0;

  task automatic chk(input logic cond, input string msg);
    begin
      checks++;
      if (cond !== 1'b1) begin
        errors++;
        $display("FAIL: %s (t=%0t)", msg, $time);
      end
    end
  endtask

  task automatic tick;
    begin
      @(posedge clk);
      #1;
    end
  endtask

  function automatic int popcount16(input logic [ENTRIES-1:0] v);
    int c;
    begin
      c = 0;
      for (int i = 0; i < ENTRIES; i++) if (v[i]) c++;
      return c;
    end
  endfunction

  task automatic do_reset;
    begin
      rst_n = 1'b0;
      fill = 1'b0; fill_vpn = 20'd0; fill_pfn = 20'd0; fill_rw = 1'b0; fill_us = 1'b0;
      invlpg = 1'b0; invlpg_vpn = 20'd0; flush_all = 1'b0; lookup_vpn = 20'd0;
      #2;
      tick;
      rst_n = 1'b1;
      tick;
    end
  endtask

  task automatic do_fill(input logic [19:0] vpn, input logic [19:0] pfn,
                         input logic rw, input logic us);
    begin
      fill_vpn = vpn; fill_pfn = pfn; fill_rw = rw; fill_us = us;
      fill = 1'b1;
      tick;
      fill = 1'b0;
    end
  endtask

  task automatic do_invlpg(input logic [19:0] vpn);
    begin
      invlpg_vpn = vpn; invlpg = 1'b1;
      tick;
      invlpg = 1'b0;
    end
  endtask

  task automatic do_flush;
    begin
      flush_all = 1'b1;
      tick;
      flush_all = 1'b0;
    end
  endtask

  task automatic expect_hit(input logic [19:0] vpn, input logic [19:0] pfn,
                            input logic rw, input logic us, input string msg);
    begin
      lookup_vpn = vpn;
      #1;
      chk(hit === 1'b1, {msg, ": expected hit"});
      chk(hit_pfn === pfn, {msg, ": pfn mismatch"});
      chk(hit_rw === rw, {msg, ": rw mismatch"});
      chk(hit_us === us, {msg, ": us mismatch"});
    end
  endtask

  task automatic expect_miss(input logic [19:0] vpn, input string msg);
    begin
      lookup_vpn = vpn;
      #1;
      chk(hit === 1'b0, {msg, ": expected miss"});
    end
  endtask

  logic [19:0] base_vpn;
  logic [19:0] pfn_v;
  logic rw_v, us_v;

  initial begin
    fill = 1'b0; invlpg = 1'b0; flush_all = 1'b0;
    fill_vpn = 20'd0; fill_pfn = 20'd0; fill_rw = 1'b0; fill_us = 1'b0;
    invlpg_vpn = 20'd0; lookup_vpn = 20'd0; rst_n = 1'b0;
    $display("== tb_xianli32_tlb: start (ENTRIES=%0d) ==", ENTRIES);

    // ---- U1: reset state ----
    do_reset;
    chk(valid === 16'd0, "U1 reset valid bits all zero");
    chk(repl === 4'd0, "U1 reset replacement pointer zero");
    expect_miss(20'h00000, "U1 reset lookup 0");
    expect_miss(20'hABCDE, "U1 reset lookup ABCDE");
    chk(popcount16(valid) == 0, "U1 popcount zero");

    // ---- U2: 16 distinct VPNs resident simultaneously ----
    for (int i = 0; i < ENTRIES; i++) begin
      // Use tags spread over the 20-bit VPN space, with same low 12 bits for
      // several of them (only the VPN field is compared, never an offset).
      base_vpn = 20'h12340 + 20'(i);
      pfn_v = 20'h80000 + 20'(i) * 20'h11;
      rw_v = i[0];
      us_v = i[1];
      do_fill(base_vpn, pfn_v, rw_v, us_v);
      chk(popcount16(valid) == i + 1, $sformatf("U2 valid count after fill %0d", i));
      chk(repl === 4'(i + 1), $sformatf("U2 repl pointer after fill %0d", i));
      for (int j = 0; j <= i; j++) begin
        expect_hit(20'h12340 + 20'(j), 20'h80000 + 20'(j) * 20'h11, j[0], j[1],
                   $sformatf("U2 resident vpn %0d after fill %0d", j, i));
      end
    end
    chk(valid === 16'hFFFF, "U2 all 16 valid bits set");
    chk(repl === 4'd0, "U2 repl wrapped to 0");
    // Full-width VPN comparison: no aliasing on low bits.
    do_flush;
    do_fill(20'hABCDE, 20'h54321, 1'b1, 1'b0);
    do_fill(20'h0BCDE, 20'h11111, 1'b0, 1'b1);   // differs only in tag bit 16..19
    expect_hit(20'hABCDE, 20'h54321, 1'b1, 1'b0, "U2 full-width tag ABCDE");
    expect_hit(20'h0BCDE, 20'h11111, 1'b0, 1'b1, "U2 full-width tag 0BCDE");
    expect_miss(20'h1BCDE, "U2 tag bit 16 distinguishes entries");
    expect_miss(20'hFBCDE, "U2 top tag bit distinguishes entries");
    chk(popcount16(valid) == 2, "U2 two entries after distinct tags");

    // ---- U3: same-VPN fill updates in place, no duplicate, no pointer move ----
    do_flush;
    for (int i = 0; i < 12; i++) begin
      do_fill(20'h30000 + 20'(i), 20'h10000 + 20'(i), 1'b1, 1'b1);
    end
    chk(repl === 4'd12, "U3 repl at 12 before update");
    // Update VPN 5 (rw/us flipped) in place.
    do_fill(20'h30005, 20'h3F005, 1'b0, 1'b1);
    chk(popcount16(valid) == 12, "U3 valid count unchanged after same-VPN fill");
    chk(repl === 4'd12, "U3 replacement pointer unchanged after same-VPN fill");
    expect_hit(20'h30005, 20'h3F005, 1'b0, 1'b1, "U3 updated VPN 5");
    // All other entries keep old content.
    for (int i = 0; i < 12; i++) begin
      if (i != 5) begin
        expect_hit(20'h30000 + 20'(i), 20'h10000 + 20'(i), 1'b1, 1'b1,
                   $sformatf("U3 neighbour %0d untouched", i));
      end
    end
    // Update again with rw/us back to 1/0 and a different PFN.
    do_fill(20'h30005, 20'h00005, 1'b1, 1'b0);
    expect_hit(20'h30005, 20'h00005, 1'b1, 1'b0, "U3 second update of VPN 5");
    chk(popcount16(valid) == 12, "U3 valid count still 12 after second update");
    // Fill four new tags: they go to slots 12,13,14,15, proving the two updates
    // consumed no replacement slots (no duplicate tag existed).
    for (int i = 12; i < 16; i++) begin
      do_fill(20'h30000 + 20'(i), 20'h10000 + 20'(i), 1'b1, 1'b1);
    end
    chk(valid === 16'hFFFF, "U3 full after filling slots 12..15");
    chk(repl === 4'd0, "U3 repl wrapped exactly once after 16 distinct fills");
    // Every original entry still resident (nothing was silently evicted).
    for (int i = 0; i < 16; i++) begin
      if (i == 5)
        expect_hit(20'h30005, 20'h00005, 1'b1, 1'b0, "U3 resident updated VPN 5");
      else
        expect_hit(20'h30000 + 20'(i), 20'h10000 + 20'(i), 1'b1, 1'b1,
                   $sformatf("U3 resident %0d after updates", i));
    end
    // Now the next new tag must evict slot 0 (round robin order unaffected).
    do_fill(20'h3AAAA, 20'h1AAAA, 1'b0, 1'b0);
    expect_miss(20'h30000, "U3 evicted slot 0");
    expect_hit(20'h3AAAA, 20'h1AAAA, 1'b0, 1'b0, "U3 new tag in slot 0");
    expect_hit(20'h30001, 20'h10001, 1'b1, 1'b1, "U3 slot 1 untouched");
    chk(repl === 4'd1, "U3 repl advanced to 1");

    // ---- U4: round-robin replacement over several wraps ----
    do_flush;
    chk(repl === 4'd0, "U4 flush rewinds repl pointer");
    for (int i = 0; i < 16; i++) begin
      do_fill(20'h40000 + 20'(i), 20'h20000 + 20'(i), 1'b1, 1'b0);
    end
    for (int k = 0; k < 20; k++) begin
      // Fill a new tag; expected victim slot is (k % 16), tag 0x40000+victim.
      do_fill(20'h50000 + 20'(k), 20'h30000 + 20'(k), 1'b0, 1'b1);
      expect_hit(20'h50000 + 20'(k), 20'h30000 + 20'(k), 1'b0, 1'b1,
                 $sformatf("U4 new tag %0d installed", k));
      expect_miss(20'h40000 + 20'(k % 16), $sformatf("U4 round-robin victim %0d", k % 16));
      // Tags from the previous 16 fills (except the victim) remain resident.
      for (int j = 0; j < 16; j++) begin
        if (j != (k % 16)) begin
          if (j <= k) begin
            // slot j was filled with 0x50000+j if j<=k... only valid when j<=k
          end
        end
      end
      // The most recent 16 fills (excluding the newest) must all hit.
      for (int j = (k >= 15 ? k - 14 : 0); j < k; j++) begin
        expect_hit(20'h50000 + 20'(j), 20'h30000 + 20'(j), 1'b0, 1'b1,
                   $sformatf("U4 recent tag %0d alive after fill %0d", j, k));
      end
      chk(popcount16(valid) == 16, "U4 always 16 valid entries");
    end

    // ---- U5: selective INVLPG keeps unrelated entries ----
    do_flush;
    do_fill(20'hA0001, 20'h10001, 1'b1, 1'b1);
    do_fill(20'hA0002, 20'h10002, 1'b1, 1'b0);
    do_fill(20'hA0003, 20'h10003, 1'b0, 1'b1);
    do_fill(20'hA0004, 20'h10004, 1'b0, 1'b0);
    chk(repl === 4'd4, "U5 repl at 4");
    do_invlpg(20'hA0002);
    expect_miss(20'hA0002, "U5 invalidated VPN A0002");
    expect_hit(20'hA0001, 20'h10001, 1'b1, 1'b1, "U5 neighbour A0001 kept");
    expect_hit(20'hA0003, 20'h10003, 1'b0, 1'b1, "U5 neighbour A0003 kept");
    expect_hit(20'hA0004, 20'h10004, 1'b0, 1'b0, "U5 neighbour A0004 kept");
    chk(valid === 16'b0000_0000_0000_1101, "U5 only slot 1 cleared");
    chk(repl === 4'd4, "U5 repl pointer unchanged by INVLPG");
    // INVLPG of a non-resident VPN changes nothing.
    do_invlpg(20'hBEEF0);
    chk(valid === 16'b0000_0000_0000_1101, "U5 INVLPG non-resident keeps valid bits");
    expect_hit(20'hA0001, 20'h10001, 1'b1, 1'b1, "U5 A0001 after unrelated invlpg");
    // New fill uses the round-robin slot (4), not the invalidated slot.
    do_fill(20'hA0005, 20'h10005, 1'b1, 1'b0);
    expect_hit(20'hA0005, 20'h10005, 1'b1, 1'b0, "U5 new fill A0005");
    chk(valid === 16'b0000_0000_0001_1101, "U5 new fill goes to slot 4");
    chk(repl === 4'd5, "U5 repl advanced to 5");
    // Re-filling the invalidated VPN installs it again as a new tag.
    do_fill(20'hA0002, 20'h1F002, 1'b1, 1'b0);
    expect_hit(20'hA0002, 20'h1F002, 1'b1, 1'b0, "U5 refill A0002 new PFN");
    chk(valid === 16'b0000_0000_0011_1101, "U5 refill A0002 goes to slot 5");
    chk(repl === 4'd6, "U5 repl advanced to 6");

    // ---- U6: same-cycle priority flush_all > invlpg > fill ----
    // (a) flush_all wins over both.
    do_fill(20'h60001, 20'h11001, 1'b1, 1'b1);
    do_fill(20'h60002, 20'h11002, 1'b1, 1'b1);
    fill_vpn = 20'h60003; fill_pfn = 20'h11003; fill_rw = 1'b1; fill_us = 1'b0;
    invlpg_vpn = 20'h60001;
    fill = 1'b1; invlpg = 1'b1; flush_all = 1'b1;
    tick;
    fill = 1'b0; invlpg = 1'b0; flush_all = 1'b0;
    chk(valid === 16'd0, "U6a flush_all clears all entries with fill+invlpg also high");
    chk(repl === 4'd0, "U6a flush_all rewinds repl");
    expect_miss(20'h60001, "U6a old entry gone");
    expect_miss(20'h60002, "U6a old entry gone 2");
    expect_miss(20'h60003, "U6a same-cycle fill discarded");
    // A later fill uses slot 0 again.
    do_fill(20'h60004, 20'h11004, 1'b0, 1'b1);
    chk(valid === 16'h0001, "U6a subsequent fill lands in slot 0");
    expect_hit(20'h60004, 20'h11004, 1'b0, 1'b1, "U6a subsequent fill visible");
    chk(repl === 4'd1, "U6a repl after subsequent fill");

    // (b) invlpg beats fill in the same cycle: invalidate a resident entry
    //     while a fill for a DIFFERENT, non-resident VPN is requested. The
    //     invalidation applies and the fill is dropped (no new entry, pointer
    //     unchanged).
    do_flush;
    do_fill(20'h70001, 20'h12001, 1'b1, 1'b1);
    do_fill(20'h70002, 20'h12002, 1'b1, 1'b0);
    do_fill(20'h70003, 20'h12003, 1'b0, 1'b1);
    chk(repl === 4'd3, "U6b setup repl 3");
    fill_vpn = 20'h70009; fill_pfn = 20'h12009; fill_rw = 1'b1; fill_us = 1'b1;
    invlpg_vpn = 20'h70002;
    fill = 1'b1; invlpg = 1'b1;
    tick;
    fill = 1'b0; invlpg = 1'b0;
    expect_miss(20'h70002, "U6b invlpg applied");
    expect_miss(20'h70009, "U6b fill dropped by invlpg");
    expect_hit(20'h70001, 20'h12001, 1'b1, 1'b1, "U6b entry 1 kept");
    expect_hit(20'h70003, 20'h12003, 1'b0, 1'b1, "U6b entry 3 kept");
    chk(valid === 16'b0000_0000_0000_0101, "U6b valid bits after invlpg+fill");
    chk(repl === 4'd3, "U6b repl pointer did not move");

    // (c) invlpg + fill where fill targets the SAME VPN as invlpg: the entry
    //     must stay invalid (invlpg wins; the fill must not resurrect it).
    do_fill(20'h70002, 20'h12002, 1'b1, 1'b0);   // installs at slot 3, repl->4
    fill_vpn = 20'h70002; fill_pfn = 20'h1E002; fill_rw = 1'b0; fill_us = 1'b0;
    invlpg_vpn = 20'h70002;
    fill = 1'b1; invlpg = 1'b1;
    tick;
    fill = 1'b0; invlpg = 1'b0;
    expect_miss(20'h70002, "U6c invlpg+fill same VPN stays invalid");
    chk(valid[3] === 1'b0, "U6c slot 3 invalid");
    chk(repl === 4'd4, "U6c repl unchanged");
    // Update of an existing other VPN is also suppressed by a same-cycle invlpg.
    fill_vpn = 20'h70001; fill_pfn = 20'h1F001; fill_rw = 1'b0; fill_us = 1'b0;
    invlpg_vpn = 20'h70003;
    fill = 1'b1; invlpg = 1'b1;
    tick;
    fill = 1'b0; invlpg = 1'b0;
    expect_miss(20'h70003, "U6c invlpg 70003 applied");
    expect_hit(20'h70001, 20'h12001, 1'b1, 1'b1, "U6c same-cycle update suppressed");

    // (d) flush_all + fill only.
    fill_vpn = 20'h70004; fill_pfn = 20'h12004; fill_rw = 1'b1; fill_us = 1'b1;
    fill = 1'b1; flush_all = 1'b1;
    tick;
    fill = 1'b0; flush_all = 1'b0;
    chk(valid === 16'd0, "U6d flush_all beats fill");
    expect_miss(20'h70004, "U6d fill discarded");
    // invlpg alone with no fill, and fill alone, both work as expected.
    do_fill(20'h70005, 20'h12005, 1'b1, 1'b0);
    chk(valid === 16'h0001, "U6d fill alone installs in slot 0");
    chk(repl === 4'd1, "U6d repl after fill alone");

    // ---- U7: staleness + combinational lookup + permission pass-through ----
    do_flush;
    do_fill(20'h80000, 20'h11111, 1'b1, 1'b1);
    expect_hit(20'h80000, 20'h11111, 1'b1, 1'b1, "U7 initial mapping");
    // Idle clocks with no maintenance: entry remains stale-old.
    repeat (5) tick;
    expect_hit(20'h80000, 20'h11111, 1'b1, 1'b1, "U7 stale mapping persists over idle clocks");
    // Combinational lookup: switching the tag needs no clock edge.
    lookup_vpn = 20'h80000; #1;
    chk(hit === 1'b1 && hit_pfn === 20'h11111, "U7 lookup responds combinationally");
    lookup_vpn = 20'h80001; #1;
    chk(hit === 1'b0, "U7 different tag misses combinationally");
    lookup_vpn = 20'h80000; #1;
    chk(hit === 1'b1 && hit_pfn === 20'h11111, "U7 lookup back again");
    // Permission bits are passed through verbatim even when both are zero;
    // enforcement is the MMU's job on every hit.
    do_fill(20'h80001, 20'h22222, 1'b0, 1'b0);
    expect_hit(20'h80001, 20'h22222, 1'b0, 1'b0, "U7 rw/us=00 still hits and returns 00");
    do_fill(20'h80002, 20'h33333, 1'b0, 1'b1);
    expect_hit(20'h80002, 20'h33333, 1'b0, 1'b1, "U7 rw=0 us=1 pass-through");
    do_fill(20'h80003, 20'h44444, 1'b1, 1'b0);
    expect_hit(20'h80003, 20'h44444, 1'b1, 1'b0, "U7 rw=1 us=0 pass-through");
    // Explicit invalidation makes the same tag miss.
    do_invlpg(20'h80000);
    expect_miss(20'h80000, "U7 miss after invlpg");
    expect_hit(20'h80001, 20'h22222, 1'b0, 1'b0, "U7 other entries still hit");

    // ---- U8: asynchronous reset clears a populated TLB ----
    rst_n = 1'b0;
    #2;
    chk(valid === 16'd0, "U8 async reset clears valid bits");
    expect_miss(20'h80001, "U8 async reset lookup misses");
    tick;
    rst_n = 1'b1;
    tick;
    expect_miss(20'h80002, "U8 still empty after reset release");

    $display("== tb_xianli32_tlb: done checks=%0d errors=%0d ==", checks, errors);
    if (errors != 0) begin
      $display("TLB UNIT FAIL");
      $fatal(1, "tlb unit errors");
    end
    $display("TLB UNIT PASS");
    $finish;
  end
endmodule
