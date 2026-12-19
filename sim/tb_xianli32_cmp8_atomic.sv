// tb_xianli32_cmp8_atomic.sv -- directed CMPXCHG8B m64 atomicity bench.
// Loads build/cmp8_atomic.hex at physical 0x1000. The software program runs
// five CMPXCHG8B cases in ring-0 flat protected mode (see sim/tests/
// cmp8_atomic.asm) and stores machine state / readbacks in RAM at 0x6800.
//
// Test-only write-error injection: a dword store to 0x00007F00 selects the
// poison window in wdata[1:0] (0 off, 1=[0x5004,0x5008), 2=[0x5045,0x5049)).
// While armed, any dmem WRITE transaction touching the window returns
// rsp.err=1 and commits zero bytes. wdata[2] also arms a bus-read monitor
// (used by T4/T5); writes to 0x7F00 are consumed by the bench and are not
// stored in RAM. Reads are never poisoned.
//
// +DELAY_RSP selects a registered one-cycle dmem response (exercises the
// core/mem M_WAIT path); default is a same-cycle response.
// Contract enforced: error -> zero bytes changed, ZF and all GPRs untouched
// at #MC; success -> both dwords committed by one atomic size=3 write;
// misaligned linear address -> #GP(0) before any bus read or write.
`timescale 1ns/1ps
module tb_xianli32_cmp8_atomic;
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
    .io_req_o(io_req), .io_req_ready_i(1'b1), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  logic [7:0] mem [0:1048575];
  logic [19:0] lbase;
  integer ii;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    lbase = {imem_req.addr[19:4], 4'b0000};
    for (ii = 0; ii < 16; ii = ii + 1)
      imem_rsp.data[ii*8 +: 8] = mem[lbase + ii[19:0]];
  end

  // ------------------------------------------------------------------------
  // Slave model with poison injection.
  // ------------------------------------------------------------------------
  logic delay_rsp = 1'b0;
  bit verbose;
  localparam logic [63:0] OLD_QWORD = 64'h11223344_55667788;
  logic [1:0] poison_mode;
  logic mon_bus;
  integer rd_armed_total;
  logic pending_q;
  logic pend_err_q;
  logic [31:0] pend_rdata_q;

  logic [63:0] wd64;
  logic is_atomic;
  logic req_is_ctl;
  logic req_err;
  logic [31:0] rd_comb;
  integer bk, ridx;
  logic [19:0] wbase;

  assign wd64 = {dmem_req.wdata_hi, dmem_req.wdata};
  assign is_atomic = (dmem_req.size == 2'd3);
  assign req_is_ctl = dmem_req.valid && dmem_req.write && !is_atomic &&
                      (dmem_req.addr == 32'h0000_7F00);

  function automatic int unsigned nbytes_of(input logic [1:0] sz);
    if (sz == 2'd3) nbytes_of = 8;
    else if (sz == 2'd2) nbytes_of = 4;
    else if (sz == 2'd1) nbytes_of = 2;
    else nbytes_of = 1;
  endfunction

  function automatic int unsigned popcount4(input logic [3:0] v);
    popcount4 = {31'd0, v[0]} + {31'd0, v[1]} + {31'd0, v[2]} + {31'd0, v[3]};
  endfunction

  function automatic logic touches_poison(input logic [1:0] pmode,
                                          input logic [31:0] base_addr,
                                          input logic [1:0] sz,
                                          input logic [3:0] be);
    int unsigned nb, k;
    logic [31:0] a;
    logic hit;
    begin
      hit = 1'b0;
      nb = nbytes_of(sz);
      for (k = 0; k < 8; k = k + 1) begin
        if (k < nb) begin
          a = base_addr + k[31:0];
          if ((sz == 2'd3) || be[a[1:0]]) begin
            if (pmode == 2'd1 && a >= 32'h5004 && a < 32'h5008) hit = 1'b1;
            if (pmode == 2'd2 && a >= 32'h5045 && a < 32'h5049) hit = 1'b1;
          end
        end
      end
      touches_poison = hit;
    end
  endfunction

  function automatic logic txn_hits_target(input logic [31:0] base_addr,
                                           input logic [1:0] sz,
                                           input logic [3:0] be,
                                           input logic [31:0] tbase);
    int unsigned nb, k;
    logic [31:0] a;
    logic hit;
    begin
      hit = 1'b0;
      nb = nbytes_of(sz);
      for (k = 0; k < 8; k = k + 1) begin
        if (k < nb) begin
          a = base_addr + k[31:0];
          if ((sz == 2'd3) || be[a[1:0]]) begin
            if (a >= tbase && a < (tbase + 32'd8)) hit = 1'b1;
          end
        end
      end
      txn_hits_target = hit;
    end
  endfunction

  function automatic logic txn_hits_any(input logic [31:0] base_addr,
                                        input logic [1:0] sz,
                                        input logic [3:0] be);
    integer t;
    logic hit;
    begin
      hit = 1'b0;
      for (t = 0; t < 5; t = t + 1)
        if (txn_hits_target(base_addr, sz, be, tbase_of(t))) hit = 1'b1;
      txn_hits_any = hit;
    end
  endfunction

  function automatic logic [31:0] tbase_of(input int unsigned idx);
    case (idx)
      0: tbase_of = 32'h0000_5000; // T1 aligned, poisoned high dword
      1: tbase_of = 32'h0000_5010; // T2 aligned success
      2: tbase_of = 32'h0000_5020; // T3 aligned unequal
      3: tbase_of = 32'h0000_5041; // T4 misaligned +1 -> #GP(0)
      default: tbase_of = 32'h0000_5053; // T5 misaligned +3 -> #GP(0)
    endcase
  endfunction

  assign req_err = (poison_mode != 2'd0) && dmem_req.valid && dmem_req.write &&
                   !req_is_ctl &&
                   touches_poison(poison_mode, dmem_req.addr, dmem_req.size, dmem_req.be);

  always_comb begin
    rd_comb = 32'd0;
    ridx = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          rd_comb[ridx*8 +: 8] = mem[wbase + bk[19:0]];
        ridx = ridx + 1;
      end
    end
  end

  always_comb begin
    dmem_rsp = '0;
    if (delay_rsp) begin
      dmem_rsp.valid = pending_q;
      dmem_rsp.rdata = pend_rdata_q;
      dmem_rsp.err   = pending_q && pend_err_q;
    end else begin
      dmem_rsp.valid = dmem_req.valid;
      dmem_rsp.rdata = rd_comb;
      dmem_rsp.err   = req_err;
    end
  end

  // Transaction statistics (write transactions only; control write excluded).
  integer wr_ram_total;
  integer t_cnt [0:4];
  logic [31:0] tf_addr [0:4], tl_addr [0:4];
  logic [1:0]  tf_size [0:4], tl_size [0:4];
  logic [3:0]  tf_be [0:4], tl_be [0:4];
  logic [63:0] tf_wdata [0:4], tl_wdata [0:4];
  logic        tf_err [0:4], tl_err [0:4];
  integer      tf_commit [0:4], tl_commit [0:4];

  integer ak, abk, awidx, ati;
  logic [31:0] cur_a;
  logic [1:0] cur_sz;
  logic [3:0] cur_be;
  logic [63:0] cur_wd;
  logic cur_err;
  integer cur_commit;
  logic cur_touch;
  logic cur_hit_any;

  // Last-committed-instruction ring buffer for timeout diagnostics.
  logic [31:0] rb_eip [0:63];
  logic [31:0] rb_eax [0:63];
  logic [31:0] rb_ecx [0:63];
  logic [31:0] rb_edx [0:63];
  logic [31:0] rb_ebx [0:63];
  logic [31:0] rb_esp [0:63];
  logic [31:0] rb_eflags [0:63];
  integer rb_idx, rb_n;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      poison_mode <= 2'd0;
      mon_bus <= 1'b0;
      rd_armed_total = 0;
      pending_q <= 1'b0;
      pend_err_q <= 1'b0;
      pend_rdata_q <= 32'd0;
      wr_ram_total = 0;
      for (ati = 0; ati < 5; ati = ati + 1) begin
        t_cnt[ati] = 0;
        tf_addr[ati] = 32'd0; tf_size[ati] = 2'd0; tf_be[ati] = 4'd0; tf_wdata[ati] = 64'd0;
        tf_err[ati] = 1'b0; tf_commit[ati] = 0;
        tl_addr[ati] = 32'd0; tl_size[ati] = 2'd0; tl_be[ati] = 4'd0; tl_wdata[ati] = 64'd0;
        tl_err[ati] = 1'b0; tl_commit[ati] = 0;
      end
    end else begin
      if (delay_rsp) begin
        if (pending_q) begin
          pending_q <= 1'b0;
        end else if (dmem_req.valid) begin
          pending_q <= 1'b1;
          pend_rdata_q <= rd_comb;
          pend_err_q <= req_err;
        end
      end else begin
        pending_q <= 1'b0;
      end

      if (dmem_req.valid && !pending_q) begin
        if (req_is_ctl) begin
          poison_mode <= dmem_req.wdata[1:0];
          mon_bus <= dmem_req.wdata[2];
          $display("POISON arm=%0d t=%0t", dmem_req.wdata[1:0], $time);
        end else if (dmem_req.write) begin
          cur_a = dmem_req.addr;
          cur_sz = dmem_req.size;
          cur_be = dmem_req.be;
          cur_wd = wd64;
          cur_err = req_err;
          cur_commit = cur_err ? 0 : ((cur_sz == 2'd3) ? 8 : popcount4(cur_be));
          cur_hit_any = txn_hits_any(cur_a, cur_sz, cur_be);
          wr_ram_total = wr_ram_total + 1;
          if (cur_err || (cur_hit_any && ((poison_mode != 2'd0) || verbose))) begin
            $display("DMEM_WR #%0d addr=%08x size=%0d be=%x wdata=%016x err=%0d committed=%0d",
                     wr_ram_total, cur_a, cur_sz, cur_be, cur_wd, cur_err, cur_commit);
          end
          for (ati = 0; ati < 5; ati = ati + 1) begin
            cur_touch = txn_hits_target(cur_a, cur_sz, cur_be, tbase_of(ati));
            if (cur_touch) begin
              if (t_cnt[ati] == 0) begin
                tf_addr[ati] = cur_a;
                tf_size[ati] = cur_sz;
                tf_be[ati] = cur_be;
                tf_wdata[ati] = cur_wd;
                tf_err[ati] = cur_err;
                tf_commit[ati] = cur_commit;
              end
              tl_addr[ati] = cur_a;
              tl_size[ati] = cur_sz;
              tl_be[ati] = cur_be;
              tl_wdata[ati] = cur_wd;
              tl_err[ati] = cur_err;
              tl_commit[ati] = cur_commit;
              t_cnt[ati] = t_cnt[ati] + 1;
            end
          end
          if (!cur_err) begin
            if (cur_sz == 2'd3) begin
              for (ak = 0; ak < 8; ak = ak + 1)
                mem[(cur_a[19:0] + ak[19:0]) & 20'hFFFFF] <= cur_wd[ak*8 +: 8];
            end else begin
              awidx = 0;
              for (abk = 0; abk < 4; abk = abk + 1) begin
                if (cur_be[abk]) begin
                  mem[{cur_a[19:2], 2'b00} + abk[19:0]] <= 8'(cur_wd >> (8 * awidx));
                  awidx = awidx + 1;
                end
              end
            end
          end
        end else if (mon_bus) begin
          if (txn_hits_any(dmem_req.addr, dmem_req.size, dmem_req.be)) begin
            rd_armed_total = rd_armed_total + 1;
            $display("DMEM_RD_ARMED #%0d addr=%08x size=%0d be=%x t=%0t",
                     rd_armed_total, dmem_req.addr, dmem_req.size, dmem_req.be, $time);
          end
        end
      end
    end
  end

  // Exception trace counter.
  integer exc_events;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      exc_events <= 0;
      rb_idx <= 0;
      rb_n <= 0;
    end else if (exc_trace.valid) begin
      exc_events <= exc_events + 1;
      $display("EXC #%0d vector=%0d saved_eip=%08x t=%0t",
               exc_events + 1, exc_trace.vector, exc_trace.saved_eip, $time);
    end
  end

  always_ff @(posedge clk) begin
    if (rst_n && trace.valid) begin
      rb_eip[rb_idx] <= trace.eip;
      rb_eax[rb_idx] <= trace.gpr[31:0];
      rb_ecx[rb_idx] <= trace.gpr[63:32];
      rb_edx[rb_idx] <= trace.gpr[95:64];
      rb_ebx[rb_idx] <= trace.gpr[127:96];
      rb_esp[rb_idx] <= trace.gpr[159:128];
      rb_eflags[rb_idx] <= trace.eflags;
      rb_idx <= (rb_idx == 63) ? 0 : (rb_idx + 1);
      if (rb_n < 64) rb_n <= rb_n + 1;
    end
  end

  function automatic logic [31:0] mem32(input logic [31:0] a);
    mem32 = {mem[a + 3], mem[a + 2], mem[a + 1], mem[a]};
  endfunction

  integer errors;
  integer g, off;
  logic in_target;
  logic [31:0] v, flags_v;
  logic [31:0] exp_eip;
  logic [31:0] e_lo_t1, e_lo_t4;

  task automatic chk32(input string name, input logic [31:0] got, input logic [31:0] exp);
    begin
      if (got !== exp) begin
        $display("CHECK FAIL %s got=%08x exp=%08x", name, got, exp);
        errors = errors + 1;
      end else begin
        $display("CHECK ok   %s = %08x", name, got);
      end
    end
  endtask

  task automatic chk_tx_first(input string pfx, input integer t, input logic [31:0] ea,
                              input logic [1:0] esz, input logic [3:0] ebe,
                              input logic [63:0] ewd, input logic eerr, input integer ecommit);
    begin
      chk32({pfx, " addr"}, tf_addr[t], ea);
      chk32({pfx, " size"}, {30'd0, tf_size[t]}, {30'd0, esz});
      chk32({pfx, " be"}, {28'd0, tf_be[t]}, {28'd0, ebe});
      chk32({pfx, " err"}, {31'd0, tf_err[t]}, {31'd0, eerr});
      chk32({pfx, " committed"}, tf_commit[t], ecommit);
      chk32({pfx, " wdata_lo"}, tf_wdata[t][31:0], ewd[31:0]);
      chk32({pfx, " wdata_hi"}, tf_wdata[t][63:32], ewd[63:32]);
    end
  endtask

  task automatic chk_tx_last(input string pfx, input integer t, input logic [31:0] ea,
                             input logic [1:0] esz, input logic [3:0] ebe,
                             input logic [63:0] ewd, input logic eerr, input integer ecommit);
    begin
      chk32({pfx, " addr"}, tl_addr[t], ea);
      chk32({pfx, " size"}, {30'd0, tl_size[t]}, {30'd0, esz});
      chk32({pfx, " be"}, {28'd0, tl_be[t]}, {28'd0, ebe});
      chk32({pfx, " err"}, {31'd0, tl_err[t]}, {31'd0, eerr});
      chk32({pfx, " committed"}, tl_commit[t], ecommit);
      chk32({pfx, " wdata_lo"}, tl_wdata[t][31:0], ewd[31:0]);
      chk32({pfx, " wdata_hi"}, tl_wdata[t][63:32], ewd[63:32]);
    end
  endtask

  initial begin
    $timeformat(-9, 0, " ns", 8);
    delay_rsp = $test$plusargs("DELAY_RSP");
    verbose = $test$plusargs("VERBOSE");
    $display("CONFIG delay_rsp=%0d", delay_rsp);
    errors = 0;
    wr_ram_total = 0;
    for (g = 0; g < 1048576; g = g + 1) mem[g] = 8'h00;
    // Preload guard region [0x4FF0,0x506F) with 0xA5, then old operand values.
    for (g = 0; g < 128; g = g + 1) mem[20'h04FF0 + g] = 8'hA5;
    // T1/T2/T3 old = {hi=11223344, lo=55667788}
    for (g = 0; g < 8; g = g + 1) begin
      mem[20'h05000 + g] = OLD_QWORD[g*8 +: 8];
      mem[20'h05010 + g] = OLD_QWORD[g*8 +: 8];
      mem[20'h05020 + g] = OLD_QWORD[g*8 +: 8];
    end
    // T4=0x5041 and T5=0x5053 old = {hi=11223344, lo=55667788} (unaligned).
    for (g = 0; g < 8; g = g + 1) begin
      mem[20'h05041 + g] = OLD_QWORD[g*8 +: 8];
      mem[20'h05053 + g] = OLD_QWORD[g*8 +: 8];
    end
    $readmemh("build/cmp8_atomic.hex", mem);
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00;
    mem[20'hFFFF2] = 8'h10;
    mem[20'hFFFF3] = 8'h00;
    mem[20'hFFFF4] = 8'h00;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    dbg_reg = DBG_EAX;

    for (g = 0; g < 4000000; g = g + 1) begin
      @(posedge clk);
      #1;
      if ((dbg_data == 32'h600D8B01) || (dbg_data[31:16] == 16'hBAD8)) begin
        g = 4000000;
      end
    end
    repeat (4) @(posedge clk);
    #1;

    $display("SUMMARY final_eax=%08x halted=%0d exc_events=%0d wr_ram_total=%0d",
             dbg_data, halted, exc_events, wr_ram_total);
    if (dbg_data !== 32'h600D8B01) begin
      $display("RESULT FAIL: program did not reach success signature (eax=%08x)", dbg_data);
      for (g = 0; g < rb_n; g = g + 1) begin
        $display("  TRACE_RING idx=%0d eip=%08x eax=%08x ecx=%08x edx=%08x ebx=%08x esp=%08x eflags=%08x",
                 g, rb_eip[(rb_idx + 64 - rb_n + g) % 64], rb_eax[(rb_idx + 64 - rb_n + g) % 64],
                 rb_ecx[(rb_idx + 64 - rb_n + g) % 64], rb_edx[(rb_idx + 64 - rb_n + g) % 64],
                 rb_ebx[(rb_idx + 64 - rb_n + g) % 64], rb_esp[(rb_idx + 64 - rb_n + g) % 64],
                 rb_eflags[(rb_idx + 64 - rb_n + g) % 64]);
      end
      $fatal(1);
    end

    // ---- Exception count and observation records ----
    chk32({"exc_events"}, exc_events, 3);
    chk32({"obs_count"}, mem32(32'h5FFC), 2);
    exp_eip = mem32(32'h6800 + 28);
    chk32({"T1 fault_eip_nonzero"}, (exp_eip != 32'd0) ? 32'd1 : 32'd0, 1);
    chk32({"obs0 vector"}, mem32(32'h6000 + 0), 18);
    chk32({"obs0 saved_eip==t1_fault"}, mem32(32'h6000 + 4), exp_eip);
    chk32({"obs0 saved_eflags"}, mem32(32'h6000 + 8) & 32'hCD5, 32'h000);
    chk32({"obs0 EAX"}, mem32(32'h6000 + 12), 32'h55667788);
    chk32({"obs0 EBX"}, mem32(32'h6000 + 16), 32'hAAAAAAAA);
    chk32({"obs0 ECX"}, mem32(32'h6000 + 20), 32'hBBBBBBBB);
    chk32({"obs0 EDX"}, mem32(32'h6000 + 24), 32'h11223344);
    chk32({"obs0 ESI"}, mem32(32'h6000 + 28), 32'h01020304);
    chk32({"obs0 EDI"}, mem32(32'h6000 + 32), 32'h05060708);
    chk32({"obs0 EBP"}, mem32(32'h6000 + 36), 32'h0A0B0C0D);
    chk32({"obs0 ESP"}, mem32(32'h6000 + 40), 32'h00080000);
    chk32({"obs0 has no error code"}, mem32(32'h6000 + 44), 32'h00000000);

    exp_eip = mem32(32'h68C0 + 28);
    chk32({"T4 fault_eip_nonzero"}, (exp_eip != 32'd0) ? 32'd1 : 32'd0, 1);
    chk32({"obs1 vector"}, mem32(32'h6040 + 0), 13);
    chk32({"obs1 saved_eip==t4_fault"}, mem32(32'h6040 + 4), exp_eip);
    chk32({"obs1 saved_eflags"}, mem32(32'h6040 + 8) & 32'hCD5, 32'h000);
    chk32({"obs1 EAX"}, mem32(32'h6040 + 12), 32'h55667788);
    chk32({"obs1 EBX"}, mem32(32'h6040 + 16), 32'h12345678);
    chk32({"obs1 ECX"}, mem32(32'h6040 + 20), 32'h9ABCDEF0);
    chk32({"obs1 EDX"}, mem32(32'h6040 + 24), 32'h11223344);
    chk32({"obs1 ESI"}, mem32(32'h6040 + 28), 32'h01020304);
    chk32({"obs1 EDI"}, mem32(32'h6040 + 32), 32'h05060708);
    chk32({"obs1 EBP"}, mem32(32'h6040 + 36), 32'h0A0B0C0D);
    chk32({"obs1 ESP"}, mem32(32'h6040 + 40), 32'h00080000);
    chk32({"obs1 #GP error code"}, mem32(32'h6040 + 44), 32'h00000000);

    // ---- Result blocks ----
    e_lo_t1 = 32'h55667788;
    e_lo_t4 = 32'h55667788;

    // T1: aligned equal, high-dword write error injected.
    chk32({"T1 post flags"}, mem32(32'h6800 + 0) & 32'hCD5, 32'h000);
    chk32({"T1 post EAX"}, mem32(32'h6800 + 4), 32'h55667788);
    chk32({"T1 post EBX"}, mem32(32'h6800 + 8), 32'hAAAAAAAA);
    chk32({"T1 post ECX"}, mem32(32'h6800 + 12), 32'hBBBBBBBB);
    chk32({"T1 post EDX"}, mem32(32'h6800 + 16), 32'h11223344);
    chk32({"T1 post ESI"}, mem32(32'h6800 + 32), 32'h01020304);
    chk32({"T1 post EDI"}, mem32(32'h6800 + 36), 32'h05060708);
    chk32({"T1 post EBP"}, mem32(32'h6800 + 40), 32'h0A0B0C0D);
    chk32({"T1 mem lo readback"}, mem32(32'h6800 + 20), e_lo_t1);
    chk32({"T1 mem hi readback"}, mem32(32'h6800 + 24), 32'h11223344);

    // T2: aligned equal success.
    chk32({"T2 post flags"}, mem32(32'h6840 + 0) & 32'hCD5, 32'h040);
    chk32({"T2 post EAX"}, mem32(32'h6840 + 4), 32'h55667788);
    chk32({"T2 post EBX"}, mem32(32'h6840 + 8), 32'hDEADBEEF);
    chk32({"T2 post ECX"}, mem32(32'h6840 + 12), 32'hCAFEBABE);
    chk32({"T2 post EDX"}, mem32(32'h6840 + 16), 32'h11223344);
    chk32({"T2 post ESI"}, mem32(32'h6840 + 32), 32'h01020304);
    chk32({"T2 post EDI"}, mem32(32'h6840 + 36), 32'h05060708);
    chk32({"T2 post EBP"}, mem32(32'h6840 + 40), 32'h0A0B0C0D);
    chk32({"T2 mem lo readback"}, mem32(32'h6840 + 20), 32'hDEADBEEF);
    chk32({"T2 mem hi readback"}, mem32(32'h6840 + 24), 32'hCAFEBABE);

    // T3: aligned not equal.
    chk32({"T3 post flags"}, mem32(32'h6880 + 0) & 32'hCD5, 32'h004);
    chk32({"T3 post EAX"}, mem32(32'h6880 + 4), 32'h55667788);
    chk32({"T3 post EBX"}, mem32(32'h6880 + 8), 32'h33333333);
    chk32({"T3 post ECX"}, mem32(32'h6880 + 12), 32'h44444444);
    chk32({"T3 post EDX"}, mem32(32'h6880 + 16), 32'h11223344);
    chk32({"T3 post ESI"}, mem32(32'h6880 + 32), 32'h01020304);
    chk32({"T3 post EDI"}, mem32(32'h6880 + 36), 32'h05060708);
    chk32({"T3 post EBP"}, mem32(32'h6880 + 40), 32'h0A0B0C0D);
    chk32({"T3 mem lo readback"}, mem32(32'h6880 + 20), 32'h55667788);
    chk32({"T3 mem hi readback"}, mem32(32'h6880 + 24), 32'h11223344);

    // T4: misaligned +1 equal, poisoned and bus-monitored: #GP(0) before any access.
    chk32({"T4 post flags"}, mem32(32'h68C0 + 0) & 32'hCD5, 32'h000);
    chk32({"T4 post EAX"}, mem32(32'h68C0 + 4), 32'h55667788);
    chk32({"T4 post EBX"}, mem32(32'h68C0 + 8), 32'h12345678);
    chk32({"T4 post ECX"}, mem32(32'h68C0 + 12), 32'h9ABCDEF0);
    chk32({"T4 post EDX"}, mem32(32'h68C0 + 16), 32'h11223344);
    chk32({"T4 post ESI"}, mem32(32'h68C0 + 32), 32'h01020304);
    chk32({"T4 post EDI"}, mem32(32'h68C0 + 36), 32'h05060708);
    chk32({"T4 post EBP"}, mem32(32'h68C0 + 40), 32'h0A0B0C0D);
    chk32({"T4 mem lo readback"}, mem32(32'h68C0 + 20), e_lo_t4);
    chk32({"T4 mem hi readback"}, mem32(32'h68C0 + 24), 32'h11223344);

    // T5: misaligned +3 equal, bus-monitored: #GP(0) before any access.
    chk32({"T5 post flags"}, mem32(32'h6900 + 0) & 32'hCD5, 32'h000);
    chk32({"T5 post EAX"}, mem32(32'h6900 + 4), 32'h55667788);
    chk32({"T5 post EBX"}, mem32(32'h6900 + 8), 32'h13579BDF);
    chk32({"T5 post ECX"}, mem32(32'h6900 + 12), 32'h2468ACE0);
    chk32({"T5 post EDX"}, mem32(32'h6900 + 16), 32'h11223344);
    chk32({"T5 post ESI"}, mem32(32'h6900 + 32), 32'h01020304);
    chk32({"T5 post EDI"}, mem32(32'h6900 + 36), 32'h05060708);
    chk32({"T5 post EBP"}, mem32(32'h6900 + 40), 32'h0A0B0C0D);
    chk32({"T5 mem lo readback"}, mem32(32'h6900 + 20), 32'h55667788);
    chk32({"T5 mem hi readback"}, mem32(32'h6900 + 24), 32'h11223344);

    // ---- Direct memory image: targets and surrounding guards ----
    chk32({"MEM T1 lo"}, mem32(32'h5000), e_lo_t1);
    chk32({"MEM T1 hi"}, mem32(32'h5004), 32'h11223344);
    chk32({"MEM T2 lo"}, mem32(32'h5010), 32'hDEADBEEF);
    chk32({"MEM T2 hi"}, mem32(32'h5014), 32'hCAFEBABE);
    chk32({"MEM T3 lo"}, mem32(32'h5020), 32'h55667788);
    chk32({"MEM T3 hi"}, mem32(32'h5024), 32'h11223344);
    chk32({"MEM T4 lo"}, mem32(32'h5041), e_lo_t4);
    chk32({"MEM T4 hi"}, mem32(32'h5045), 32'h11223344);
    chk32({"MEM T5 lo"}, mem32(32'h5053), 32'h55667788);
    chk32({"MEM T5 hi"}, mem32(32'h5057), 32'h11223344);

    for (g = 0; g < 128; g = g + 1) begin
      off = 32'h4FF0 + g;
      in_target = ((off >= 32'h5000) && (off < 32'h5008)) ||
                  ((off >= 32'h5010) && (off < 32'h5018)) ||
                  ((off >= 32'h5020) && (off < 32'h5028)) ||
                  ((off >= 32'h5041) && (off < 32'h5049)) ||
                  ((off >= 32'h5053) && (off < 32'h505B));
      if (!in_target) begin
        if (mem[off] !== 8'hA5) begin
          $display("CHECK FAIL guard byte at %05x got=%02x exp=a5", off, mem[off]);
          errors = errors + 1;
        end
      end
    end
    $display("CHECK ok   guard region [4ff0,5070) except targets = a5");

    // ---- Write transaction trace / counts ----
    $display("TXN counts T1=%0d T2=%0d T3=%0d T4=%0d T5=%0d",
             t_cnt[0], t_cnt[1], t_cnt[2], t_cnt[3], t_cnt[4]);
    // Fixed atomic contract: exactly one single-transaction 8-byte request
    // per executing equal CMPXCHG8B, zero requests on the unequal path, and
    // zero bus requests (read or write) while T4/T5 are armed before #GP(0).
    chk32({"T1 txn count"}, t_cnt[0], 1);
    chk_tx_first("T1 atomic", 0, 32'h00005000, 2'd3, 4'hF, 64'hBBBBBBBBAAAAAAAA, 1'b1, 0);
    chk32({"T2 txn count"}, t_cnt[1], 1);
    chk_tx_first("T2 atomic", 1, 32'h00005010, 2'd3, 4'hF, 64'hCAFEBABEDEADBEEF, 1'b0, 8);
    chk32({"T3 txn count"}, t_cnt[2], 0);
    chk32({"T4 txn count"}, t_cnt[3], 0);
    chk32({"T5 txn count"}, t_cnt[4], 0);
    chk32({"T4/T5 armed bus read count"}, rd_armed_total, 0);

    if (errors == 0) begin
      $display("RESULT PASS: CMPXCHG8B m64 atomic contract (delay_rsp=%0d): single 8-byte atomic write on equal; error commits zero bytes and leaves ZF/GPRs/ESP precise on #MC; misaligned raises #GP(0) with zero bus requests; equal/unequal/register/memory results correct",
               delay_rsp);
      $finish;
    end else begin
      $display("RESULT FAIL: %0d atomic-contract violations (delay_rsp=%0d)", errors, delay_rsp);
      $fatal(1);
    end
  end
endmodule
