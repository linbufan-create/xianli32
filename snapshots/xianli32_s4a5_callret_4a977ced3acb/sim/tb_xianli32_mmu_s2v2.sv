// xianli32_mmu S2-v2 directed unit testbench (isolated work copy only).
// Drives the MMU's fetch / probe / ld channels directly against a byte memory
// with non-identity page tables. Checks both the result and the physical bus
// transactions (PDE read, PTE read, final access, direct bypass) of every op.
`timescale 1ns/1ps
module tb_xianli32_mmu_s2v2;
  import xianli32_pkg::*;

  localparam int MEM_BYTES = 32'h0060_0000;
  localparam [31:0] PD_BASE = 32'h0001_0000;
  localparam [31:0] PT_LO   = 32'h0002_0000;
  localparam [31:0] PT_HI   = 32'h0002_1000;
  localparam [31:0] PDE1_A  = 32'h0001_0004;
  localparam [31:0] PDE2_A  = 32'h0001_0008;
  localparam [31:0] PDE3_A  = 32'h0001_000C;
  localparam [31:0] PTE1_0  = 32'h0002_0000;
  localparam [31:0] PTE1_1  = 32'h0002_0004;
  localparam [31:0] PTE1_2  = 32'h0002_0008;
  localparam [31:0] PTE1_3  = 32'h0002_000C;
  localparam [31:0] PTE1_4  = 32'h0002_0010;
  localparam [31:0] PTE1_5  = 32'h0002_0014;
  localparam [31:0] PTE1_6  = 32'h0002_0018;
  localparam [31:0] PTE1_7  = 32'h0002_001C;
  localparam [31:0] PTE1_3FF = 32'h0002_0FFC;
  localparam [31:0] PTE2_0  = 32'h0002_1000;
  localparam [31:0] VA_FETCH = 32'h0040_1000;
  localparam [31:0] VA_LD    = 32'h0040_1234;
  localparam [31:0] VA_PAGE2 = 32'h0040_2000;
  localparam [31:0] VA_RO    = 32'h0040_3000;
  localparam [31:0] VA_NP    = 32'h0040_4000;
  localparam [31:0] VA_SUP   = 32'h0040_5000;
  localparam [31:0] VA_USER  = 32'h0040_6000;
  localparam [31:0] VA_RSVD  = 32'h0040_7000;
  localparam [31:0] VA_HUGE  = 32'h00C0_0000;
  localparam [31:0] VA_XPDE  = 32'h007F_FFFC; // 4 bytes end exactly at 4MB boundary
  localparam [31:0] VA_XPDE2 = 32'h007F_FFFE; // crosses into next PDE
  localparam [31:0] PA_FETCH = 32'h0004_1000;
  localparam [31:0] PA_LD    = 32'h0004_1234;

  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic rst_n;

  logic        cr0_pg, cr0_wp;
  logic [31:0] cr3;
  logic [1:0]  cpl;
  logic        f_req;
  logic [31:0] f_la;
  logic        f_done, f_pf, f_mc, f_line_err;
  logic [4:0]  f_err;
  logic [31:0] f_cr2;
  logic [127:0] f_line_data;
  logic        ld_valid, ld_write, ld_bypass;
  logic [1:0]  ld_size;
  logic [3:0]  ld_be;
  logic [31:0] ld_addr, ld_wdata, ld_whi;
  logic        ld_ready, ld_rsp_valid, ld_err;
  logic [31:0] ld_rdata;
  logic        pf;
  logic [4:0]  pf_err;
  logic [31:0] pf_cr2;
  logic        prb_req, prb_wr;
  logic [31:0] prb_la;
  logic [2:0]  prb_nb;
  logic        prb_done, prb_pf, prb_mc;
  logic [4:0]  prb_err;
  logic [31:0] prb_cr2;
  logic        commit, abort_i;
  logic        commit_done, commit_mc;
  logic        dmem_req_ready, imem_req_ready;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;

  xianli32_mmu dut (
    .clk_i(clk), .rst_ni(rst_n),
    .cr0_pg_i(cr0_pg), .cr0_wp_i(cr0_wp), .cr3_i(cr3), .cpl_i(cpl),
    .f_req_i(f_req), .f_la_i(f_la), .f_done_o(f_done), .f_pf_o(f_pf),
    .f_mc_o(f_mc), .f_err_o(f_err), .f_cr2_o(f_cr2),
    .f_line_err_o(f_line_err), .f_line_data_o(f_line_data),
    .ld_valid_i(ld_valid), .ld_write_i(ld_write), .ld_size_i(ld_size),
    .ld_be_i(ld_be), .ld_addr_i(ld_addr), .ld_wdata_i(ld_wdata),
    .ld_whi_i(ld_whi), .ld_bypass_i(ld_bypass), .ld_ready_o(ld_ready),
    .ld_rsp_valid_o(ld_rsp_valid), .ld_rdata_o(ld_rdata), .ld_err_o(ld_err),
    .pf_o(pf), .pf_err_o(pf_err), .pf_cr2_o(pf_cr2),
    .prb_req_i(prb_req), .prb_wr_i(prb_wr), .prb_la_i(prb_la),
    .prb_nb_i(prb_nb), .prb_done_o(prb_done), .prb_pf_o(prb_pf),
    .prb_mc_o(prb_mc), .prb_err_o(prb_err), .prb_cr2_o(prb_cr2),
    .commit_i(commit), .commit_done_o(commit_done), .commit_mc_o(commit_mc),
    .abort_i(abort_i),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(dmem_req_ready),
    .dmem_rsp_i(dmem_rsp), .imem_req_o(imem_req),
    .imem_req_ready_i(imem_req_ready), .imem_rsp_i(imem_rsp)
  );

  logic [7:0] mem [0:MEM_BYTES-1];

  function automatic [31:0] mread32(input logic [31:0] a);
    return {mem[a+3], mem[a+2], mem[a+1], mem[a]};
  endfunction

  function automatic [127:0] mline(input logic [31:0] a);
    logic [127:0] d;
    for (int j = 0; j < 16; j++) begin
      if ((a + j) < MEM_BYTES) d[8*j +: 8] = mem[a + j];
      else d[8*j +: 8] = 8'hCC;
    end
    return d;
  endfunction

  // Same-cycle response bus model.
  always_comb begin
    dmem_rsp = '0;
    if (dmem_req.valid && dmem_req_ready) begin
      dmem_rsp.valid = 1'b1;
      dmem_rsp.err   = 1'b0;
      if (!dmem_req.write && dmem_req.size == 2'd2 && dmem_req.addr < (MEM_BYTES - 4))
        dmem_rsp.rdata = mread32(dmem_req.addr);
      else
        dmem_rsp.rdata = 32'd0;
    end
    imem_rsp = '0;
    if (imem_req.valid && imem_req_ready) begin
      imem_rsp.valid = 1'b1;
      imem_rsp.err   = 1'b0;
      imem_rsp.data  = mline(imem_req.addr);
    end
  end

  // Bus transaction logs for the current test slice.
  localparam int LOGN = 4096;
  logic [31:0] dm_addr [0:LOGN-1];
  logic        dm_wr   [0:LOGN-1];
  logic        dm_byp  [0:LOGN-1];
  logic [3:0]  dm_be   [0:LOGN-1];
  logic [31:0] dm_wdata[0:LOGN-1];
  integer      dm_wr_i;
  logic [31:0] im_addr [0:LOGN-1];
  logic        im_byp  [0:LOGN-1];
  integer n_dm, n_im;

  always @(posedge clk) begin
    if (rst_n) begin
      if (dmem_req.valid && dmem_req_ready) begin
        dm_addr[n_dm]  = dmem_req.addr;
        dm_wr[n_dm]    = dmem_req.write;
        dm_byp[n_dm]   = dmem_req.bypass;
        dm_be[n_dm]    = dmem_req.be;
        dm_wdata[n_dm] = dmem_req.wdata;
        n_dm = n_dm + 1;
        if (dmem_req.write) begin
          logic [31:0] base;
          logic [63:0] wd;
          integer k;
          base = dmem_req.addr & 32'hFFFF_FFFC;
          if (dmem_req.size == 2'd3) begin
            wd = {dmem_req.wdata_hi, dmem_req.wdata};
            for (int b = 0; b < 8; b++) mem[base + b] = wd[8*b +: 8];
          end else begin
            k = 0;
            for (int l = 0; l < 4; l++) begin
              if (dmem_req.be[l]) begin
                if ((base + l) < MEM_BYTES) mem[base + l] = dmem_req.wdata[8*k +: 8];
                k = k + 1;
              end
            end
          end
        end
      end
      if (imem_req.valid && imem_req_ready) begin
        im_addr[n_im] = imem_req.addr;
        im_byp[n_im]  = imem_req.bypass;
        n_im = n_im + 1;
      end
    end
  end

  integer pass_cnt, fail_cnt;
  integer reset_pass, reset_fail;
  integer matrix_pass, matrix_fail;
  integer byp_pass, byp_fail;
  integer perm_pass, perm_fail;
  integer prb_pass, prb_fail;
  integer pf_events;
  string cur_tag;

  task automatic chk(input bit cond, input string label);
    begin
      if (cond) begin
        pass_cnt = pass_cnt + 1;
      end else begin
        fail_cnt = fail_cnt + 1;
        $display("CHECK FAIL [%s] %s", cur_tag, label);
      end
    end
  endtask

  // ---------------------------------------------------------------------------
  // MMU channel drivers (call at any time away from posedge)
  // ---------------------------------------------------------------------------
  task automatic op_fetch(input logic [31:0] la, input bit cpl3,
                          output bit done, output bit got_pf,
                          output logic [4:0] err, output logic [31:0] cr2,
                          output logic [127:0] data);
    integer t;
    begin
      f_la     = {la[31:4], 4'b0000};
      cpl      = cpl3 ? 2'd3 : 2'd0;
      f_req    = 1'b1;
      done = 0; got_pf = 0; err = 0; cr2 = 0; data = 0;
      for (t = 0; t < 200 && !done; t++) begin
        @(posedge clk); #1;
        if (f_done) begin
          done = 1; got_pf = f_pf; err = f_err; cr2 = f_cr2; data = f_line_data;
        end
      end
      f_req = 1'b0;
      @(posedge clk); #1;
    end
  endtask

  task automatic op_prb(input logic [31:0] la, input logic [2:0] nb, input bit wr,
                        input bit cpl3, output bit done, output bit got_pf,
                        output logic [4:0] err, output logic [31:0] cr2);
    integer t;
    begin
      prb_la  = la;
      prb_nb  = nb;
      prb_wr  = wr;
      cpl     = cpl3 ? 2'd3 : 2'd0;
      prb_req = 1'b1;
      done = 0; got_pf = 0; err = 0; cr2 = 0;
      for (t = 0; t < 200 && !done; t++) begin
        @(posedge clk); #1;
        if (prb_done) begin
          done = 1; got_pf = prb_pf; err = prb_err; cr2 = prb_cr2;
        end
      end
      prb_req = 1'b0;
      @(posedge clk); #1;
    end
  endtask

  task automatic op_ld(input bit is_write, input logic [31:0] la,
                       input logic [31:0] wd, input bit bypass, input bit cpl3,
                       output bit got_rsp, output bit got_pf, output bit bus_err,
                       output logic [31:0] rdata, output logic [4:0] perr,
                       output logic [31:0] cr2);
    integer t;
    bit accepted;
    begin
      ld_addr   = la;
      ld_write  = is_write;
      ld_size   = 2'd2;
      ld_be     = 4'hF;
      ld_wdata  = wd;
      ld_whi    = 32'd0;
      ld_bypass = bypass;
      cpl       = cpl3 ? 2'd3 : 2'd0;
      ld_valid  = 1'b1;
      accepted  = 0;
      for (t = 0; t < 100 && !accepted; t++) begin
        @(negedge clk);
        if (ld_ready) accepted = 1;
      end
      @(posedge clk); #1;
      ld_valid = 1'b0;
      got_rsp = 0; got_pf = 0; bus_err = 0; rdata = 0; perr = 0; cr2 = 0;
      for (t = 0; t < 200 && !(got_rsp && got_pf) && !got_rsp && !got_pf; t++) begin
        @(posedge clk); #1;
        if (ld_rsp_valid) begin got_rsp = 1; bus_err = ld_err; rdata = ld_rdata; end
        if (pf) begin got_pf = 1; perr = pf_err; cr2 = pf_cr2; end
      end
      // Allow the other same-cycle pulse to be observed too.
      if (got_rsp ^ got_pf) begin
        @(posedge clk); #1;
        if (pf) begin got_pf = 1; perr = pf_err; cr2 = pf_cr2; end
        if (ld_rsp_valid) begin got_rsp = 1; bus_err = ld_err; rdata = ld_rdata; end
      end
      @(posedge clk); #1;
    end
  endtask

  task automatic op_commit(output bit done, output bit mc);
    integer t;
    begin
      commit = 1'b1;
      done = 0; mc = 0;
      for (t = 0; t < 200 && !done; t++) begin
        @(posedge clk); #1;
        if (commit_done) begin done = 1; mc = commit_mc; end
      end
      commit = 1'b0;
      @(posedge clk); #1;
    end
  endtask

  task automatic do_reset;
    begin
      rst_n = 1'b0;
      f_req = 0; prb_req = 0; ld_valid = 0; commit = 0; abort_i = 0;
      cr0_pg = 0; cr0_wp = 1; cr3 = PD_BASE; cpl = 0;
      f_la = 0; prb_la = 0; prb_nb = 0; prb_wr = 1; ld_addr = 0;
      ld_write = 0; ld_size = 2; ld_be = 4'hF; ld_wdata = 0; ld_whi = 0; ld_bypass = 0;
      repeat (3) @(posedge clk);
      @(negedge clk);
      rst_n = 1'b1;
      @(posedge clk); #1;
    end
  endtask

  // Walk trace checks for a normal translation: the first two data-bus reads
  // must be physical PDE then PTE reads (walk reads are bypass=1).
  function automatic bit walk2(input integer base, input logic [31:0] pdea,
                               input logic [31:0] ptea);
    if ((base + 1) >= n_dm) return 0;
    return (dm_addr[base] == pdea) && (dm_addr[base+1] == ptea) &&
           !dm_wr[base] && !dm_wr[base+1] && dm_byp[base] && dm_byp[base+1];
  endfunction

  task automatic op_prev(input integer kind);
    bit done, gp, be, mc;
    logic [4:0] er;
    logic [31:0] cr, rd;
    logic [127:0] ldta;
    begin
      case (kind)
        0: op_fetch(VA_FETCH, 1'b0, done, gp, er, cr, ldta);
        1: op_prb(VA_LD, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
        2: op_ld(1'b0, VA_LD, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
        3: begin
          op_ld(1'b1, VA_LD, 32'h1111_0000, 1'b0, 1'b0, done, gp, be, rd, er, cr);
          op_commit(done, mc);
        end
        4: op_ld(1'b0, VA_FETCH, 32'd0, 1'b1, 1'b0, done, gp, be, rd, er, cr);
        default: begin
          op_ld(1'b1, 32'h0040_1008, 32'h2222_0000, 1'b1, 1'b0, done, gp, be, rd, er, cr);
          op_commit(done, mc);
        end
      endcase
    end
  endtask

  // Normal target operations. Each checks its own physical trace and result.
  task automatic run_target(input integer tgt, input string tag);
    integer d0, i0, cnt, cim, f0;
    bit done, gp, be, mc;
    logic [4:0] er;
    logic [31:0] cr, rd;
    logic [127:0] ldta;
    logic [31:0] wv, dexp;
    begin
      cur_tag = tag;
      f0 = fail_cnt;
      d0 = n_dm; i0 = n_im;
      case (tgt)
        0: begin // FETCH normal: non-identity VA_FETCH -> PA_FETCH
          op_fetch(VA_FETCH, 1'b0, done, gp, er, cr, ldta);
          cnt = n_dm - d0; cim = n_im - i0;
          chk(done && !gp && !f_mc, "fetch completes without fault");
          chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_1), "fetch trace: PDE@10004 then PTE@20004, bypass reads");
          chk(cim == 1 && im_addr[i0] == PA_FETCH && im_byp[i0], "fetch final physical imem@00041000, not VA 00401000");
          chk(ldta == mline(PA_FETCH), "fetch line data from mapped PA 00041000");
          chk(f_line_err == 1'b0, "fetch line_err clear");
        end
        1: begin // PRB normal, 4-byte write probe inside one page
          op_prb(VA_LD, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
          cnt = n_dm - d0; cim = n_im - i0;
          chk(done && !gp && !prb_mc, "prb completes without fault");
          chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_1), "prb trace: PDE@10004 then PTE@20004, bypass reads");
          chk(cim == 0, "prb issues no imem request");
        end
        2: begin // LD read normal
          op_ld(1'b0, VA_LD, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
          cnt = n_dm - d0;
          chk(done && !gp && !be, "ld read completes without fault or bus error");
          chk(cnt == 3 && walk2(d0, PDE1_A, PTE1_1), "ld read trace: PDE@10004, PTE@20004 then final");
          chk(cnt == 3 && dm_addr[d0+2] == PA_LD && !dm_wr[d0+2], "ld read final physical dmem@00041234, not VA 00401234");
          chk(rd == mread32(PA_LD), "ld read data from mapped PA 00041234");
        end
        default: begin // LD write normal + commit
          wv = 32'hA500_0000 ^ (n_dm << 8) ^ n_im ^ 32'h0000_005E;
          dexp = mread32(32'h0040_1234);
          op_ld(1'b1, VA_LD, wv, 1'b0, 1'b0, done, gp, be, rd, er, cr);
          op_commit(done, mc);
          cnt = n_dm - d0;
          chk(done && !be && !gp && !mc, "ld write buffers and commit completes clean");
          chk(cnt == 3 && walk2(d0, PDE1_A, PTE1_1), "ld write trace: PDE@10004, PTE@20004 then commit write");
          chk(cnt == 3 && dm_addr[d0+2] == PA_LD && dm_wr[d0+2], "commit writes physical dword@00041234");
          chk(mread32(PA_LD) == wv, "mapped PA 00041234 holds committed value");
          chk(mread32(32'h0040_1234) == dexp, "direct-VA physical decoy 00401234 untouched by normal write");
        end
      endcase
      if (tgt == 3) begin
        // cur_tag was overwritten by op_commit only internally; nothing to do.
      end
      if (fail_cnt == f0) $display("COVER PASS %s", tag);
      else $display("COVER FAIL %s", tag);
    end
  endtask

  // ---------------------------------------------------------------------------
  // Tests
  // ---------------------------------------------------------------------------
  initial begin
    pass_cnt = 0; fail_cnt = 0; n_dm = 0; n_im = 0;
    reset_pass = 0; reset_fail = 0; matrix_pass = 0; matrix_fail = 0;
    byp_pass = 0; byp_fail = 0; perm_pass = 0; perm_fail = 0;
    prb_pass = 0; prb_fail = 0; pf_events = 0;
    cur_tag = "INIT";
    dmem_req_ready = 1'b1; imem_req_ready = 1'b1;
    rst_n = 1'b0;

    // Memory image.
    for (int i = 0; i < MEM_BYTES; i++) mem[i] = 8'hCC;
    // Mapped physical pages 0x00040000..0x0004FFFF: 0x5A pattern.
    for (int i = 32'h0004_0000; i < 32'h0005_0000; i++) mem[i] = i[7:0] ^ 8'h5A;
    // Direct-VA decoy physical region 0x00401000..0x0040AFFF: 0xD0 pattern.
    for (int i = 32'h0040_1000; i < 32'h0040_B000; i++) mem[i] = i[7:0] ^ 8'hD0;
    // Page tables zeroed then populated.
    for (int i = 32'h0001_0000; i < 32'h0001_1000; i++) mem[i] = 8'h00;
    for (int i = 32'h0002_0000; i < 32'h0002_2000; i++) mem[i] = 8'h00;
    // PDE[1] -> PT_LO, PDE[2] -> PT_HI, both user RW present; PDE[3] = PS huge/reserved.
    mem[PDE1_A+0] = 8'h07; mem[PDE1_A+1] = 8'h00; mem[PDE1_A+2] = 8'h02; mem[PDE1_A+3] = 8'h00;
    mem[PDE2_A+0] = 8'h07; mem[PDE2_A+1] = 8'h10; mem[PDE2_A+2] = 8'h02; mem[PDE2_A+3] = 8'h00;
    mem[PDE3_A+0] = 8'h87; mem[PDE3_A+1] = 8'h00; mem[PDE3_A+2] = 8'h00; mem[PDE3_A+3] = 8'h00;
    // PT_LO entries: idx 0..8 and 0x3FF.
    mem[PTE1_0+0]   = 8'h07; mem[PTE1_0+1]   = 8'h00; mem[PTE1_0+2]   = 8'h04; mem[PTE1_0+3]   = 8'h00; // PA 0x40000
    mem[PTE1_1+0]   = 8'h07; mem[PTE1_1+1]   = 8'h10; mem[PTE1_1+2]   = 8'h04; mem[PTE1_1+3]   = 8'h00; // PA 0x41000
    mem[PTE1_2+0]   = 8'h07; mem[PTE1_2+1]   = 8'h20; mem[PTE1_2+2]   = 8'h04; mem[PTE1_2+3]   = 8'h00; // PA 0x42000
    mem[PTE1_3FF+0] = 8'h07; mem[PTE1_3FF+1] = 8'h90; mem[PTE1_3FF+2] = 8'h04; mem[PTE1_3FF+3] = 8'h00; // PA 0x49000
    // idx3: PA 0x43000, P=1 RW=0 US=0 (supervisor read-only)
    mem[PTE1_3+0] = 8'h01; mem[PTE1_3+1] = 8'h30; mem[PTE1_3+2] = 8'h04; mem[PTE1_3+3] = 8'h00;
    // idx4: PA 0x44000, P=0 (not present, address bits non-zero decoy)
    mem[PTE1_4+0] = 8'h00; mem[PTE1_4+1] = 8'h40; mem[PTE1_4+2] = 8'h04; mem[PTE1_4+3] = 8'h00;
    // idx5: PA 0x45000, P=1 RW=1 US=0 (supervisor RW)
    mem[PTE1_5+0] = 8'h03; mem[PTE1_5+1] = 8'h50; mem[PTE1_5+2] = 8'h04; mem[PTE1_5+3] = 8'h00;
    // idx6: PA 0x46000, P=1 RW=1 US=1 (user RW)
    mem[PTE1_6+0] = 8'h07; mem[PTE1_6+1] = 8'h60; mem[PTE1_6+2] = 8'h04; mem[PTE1_6+3] = 8'h00;
    // idx7: PA 0x47000, P=1 RW=1 US=1 bit7 reserved=1
    mem[PTE1_7+0] = 8'h87; mem[PTE1_7+1] = 8'h70; mem[PTE1_7+2] = 8'h04; mem[PTE1_7+3] = 8'h00;
    // PT_HI idx0: PA 0x48000, user RW present.
    mem[PTE2_0+0] = 8'h07; mem[PTE2_0+1] = 8'h80; mem[PTE2_0+2] = 8'h04; mem[PTE2_0+3] = 8'h00;

    // =========================================================================
    // G1: reset + first request with PG enabled on each channel.
    // =========================================================================
    $display("=== G1 reset first-request non-identity (PG enabled at reset deassert) ===");
    for (int t = 0; t < 4; t++) begin
      string tn;
      case (t) 0: tn = "FETCH"; 1: tn = "PRB"; 2: tn = "LD_RD"; default: tn = "LD_WR"; endcase
      begin
        integer f0;
        do_reset();
        cr0_pg = 1'b1; cr0_wp = 1'b1; cr3 = PD_BASE; cpl = 2'd0;
        @(posedge clk); #1; // control stable before request
        f0 = fail_cnt;
        run_target(t, $sformatf("RESET_FIRST->%s", tn));
        if (fail_cnt == f0) reset_pass++; else reset_fail++;
      end
    end

    // =========================================================================
    // G2: ordered pairs prev in {FETCH,PRB,LD_RD,LD_WR,XB_RD,XB_WR} -> next in
    // {FETCH,PRB,LD_RD,LD_WR}, each pair starts from reset with PG enabled.
    // =========================================================================
    $display("=== G2 transition matrix prev->next (all non-identity, PG=1) ===");
    for (int p = 0; p < 6; p++) begin
      for (int t = 0; t < 4; t++) begin
        string pn, tn;
        integer f0;
        case (p)
          0: pn = "FETCH"; 1: pn = "PRB"; 2: pn = "LD_RD"; 3: pn = "LD_WR";
          4: pn = "XB_RD"; default: pn = "XB_WR";
        endcase
        case (t) 0: tn = "FETCH"; 1: tn = "PRB"; 2: tn = "LD_RD"; default: tn = "LD_WR"; endcase
        do_reset();
        cr0_pg = 1'b1; cr0_wp = 1'b1; cr3 = PD_BASE; cpl = 2'd0;
        @(posedge clk); #1;
        op_prev(p);
        f0 = fail_cnt;
        run_target(t, $sformatf("PREV_%s->%s", pn, tn));
        if (fail_cnt == f0) matrix_pass++; else matrix_fail++;
        cr0_pg = 1'b0;
      end
    end

    // =========================================================================
    // G3: normal request then bypass ld read / bypass ld write must stay direct.
    // =========================================================================
    $display("=== G3 normal-then-bypass must bypass ===");
    for (int p = 0; p < 4; p++) begin
      for (int bw = 0; bw < 2; bw++) begin
        string pn;
        integer f0, d0, cnt;
        bit done, gp, be, mc;
        logic [4:0] er;
        logic [31:0] cr, rd, dexp_va, dexp_pa, dpre_pa, dpre_va;
        case (p) 0: pn = "FETCH"; 1: pn = "PRB"; 2: pn = "LD_RD"; default: pn = "LD_WR"; endcase
        do_reset();
        cr0_pg = 1'b1; cr0_wp = 1'b1; cr3 = PD_BASE; cpl = 2'd0;
        @(posedge clk); #1;
        op_prev(p);
        f0 = fail_cnt;
        if (bw == 0) begin
          cur_tag = $sformatf("POST_%s->XB_RD", pn);
          d0 = n_dm;
          op_ld(1'b0, VA_LD, 32'd0, 1'b1, 1'b0, done, gp, be, rd, er, cr);
          cnt = n_dm - d0;
          chk(done && !gp && !be, "bypass read completes without fault");
          chk(cnt == 1 && dm_addr[d0] == VA_LD && !dm_wr[d0], "bypass read is single direct dmem@00401234 (no PDE/PTE)");
          chk(rd == mread32(VA_LD), "bypass read returns decoy physical data at VA numeric address");
        end else begin
          cur_tag = $sformatf("POST_%s->XB_WR", pn);
          d0 = n_dm;
          dexp_va = mread32(32'h0040_1008);
          // Restore decoy/mapped probes to a known pair first (direct physical writes).
          mem[32'h0040_1008] = 8'h11; mem[32'h0040_1009] = 8'h22;
          mem[32'h0040_100A] = 8'h33; mem[32'h0040_100B] = 8'h44;
          mem[32'h0004_1008] = 8'hAA; mem[32'h0004_1009] = 8'hBB;
          mem[32'h0004_100A] = 8'hCC; mem[32'h0004_100B] = 8'hDD;
          op_ld(1'b1, 32'h0040_1008, 32'hDEAD_BEEF, 1'b1, 1'b0, done, gp, be, rd, er, cr);
          op_commit(done, mc);
          cnt = n_dm - d0;
          chk(done && !gp && !be && !mc, "bypass write buffers and commits clean");
          chk(cnt == 1 && dm_addr[d0] == 32'h0040_1008 && dm_wr[d0], "bypass write commit is single direct dmem@00401008 (no PDE/PTE)");
          chk(mread32(32'h0040_1008) == 32'hDEAD_BEEF, "bypass write lands at direct physical 00401008");
          chk(mread32(32'h0004_1008) == 32'hDDCC_BBAA, "mapped physical 00041008 untouched by bypass write");
        end
        if (fail_cnt == f0) byp_pass++; else byp_fail++;
        $display("COVER %s %s", (fail_cnt == f0) ? "PASS" : "FAIL", cur_tag);
        cr0_pg = 1'b0;
      end
    end

    // =========================================================================
    // G4: non-identity + permission / reserved / not-present / WP page faults.
    // =========================================================================
    $display("=== G4 non-identity permission + page-fault behavior ===");
    begin : g4
      integer f0, d0, i0, cnt, cim;
      bit done, gp, be, mc;
      logic [4:0] er;
      logic [31:0] cr, rd, pre_pa, pre_va;
      logic [127:0] ldta;

      // --- PT-1 supervisor read-only page: supervisor read OK ---
      cur_tag = "PF_PT1_SUP_READ_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_RO + 32'h234, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      chk(done && !gp && !be && rd == mread32(32'h0004_3234), "CPL0 read RO page allowed through mapped PA 00043234");
      chk(cnt == 3 && walk2(d0, PDE1_A, PTE1_3) && dm_addr[d0+2] == 32'h0004_3234, "RO page read trace PDE,PTE,final mapped PA");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-2 supervisor write to RO page with WP=1 faults ---
      cur_tag = "PF_PT2_SUP_WP_WRITE_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      pre_pa = mread32(32'h0004_3234);
      d0 = n_dm;
      op_ld(1'b1, VA_RO + 32'h234, 32'hCAFE_F00D, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "CPL0 WP=1 write to RO page raises page fault, ld_rsp pulses err=0");
      chk(er == 5'h03 && cr == (VA_RO + 32'h234), "fault err=0x03 (P=1,W/R=1), cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_3), "fault trace only PDE,PTE reads; no final write on bus");
      chk(mread32(32'h0004_3234) == pre_pa, "mapped memory unchanged after faulted write");
      // commit must find an empty buffer: no bus write, clean done.
      d0 = n_dm;
      cr0_pg = 1'b0; @(posedge clk); #1;
      op_commit(done, mc);
      chk(done && !mc && (n_dm == d0), "commit after faulted write has nothing buffered, no bus write");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-3 same supervisor write with WP=0 succeeds through mapped PA ---
      cur_tag = "PF_PT3_SUP_WP0_WRITE_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b0; @(posedge clk); #1;
      pre_va = mread32(32'h0040_3234);
      d0 = n_dm;
      op_ld(1'b1, VA_RO + 32'h234, 32'h0BAD_F00D, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      op_commit(done, mc);
      cnt = n_dm - d0;
      chk(!gp && !be && done && !mc, "CPL0 WP=0 write to supervisor RO page completes and commits");
      chk(cnt == 3 && walk2(d0, PDE1_A, PTE1_3) && dm_addr[d0+2] == 32'h0004_3234 && dm_wr[d0+2], "trace PDE,PTE,commit write@00043234");
      chk(mread32(32'h0004_3234) == 32'h0BAD_F00D, "mapped PA updated with written data");
      chk(mread32(32'h0040_3234) == pre_va, "decoy direct VA physical untouched");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-4 CPL3 read of supervisor-only page faults ---
      cur_tag = "PF_PT4_USER_READ_SUPERVISOR_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; cpl = 2'd3; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_SUP + 32'h388, 32'd0, 1'b0, 1'b1, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "CPL3 read of supervisor page raises page fault");
      chk(er == 5'h05 && cr == (VA_SUP + 32'h388), "fault err=0x05 (P=1,U/S=1), cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_5), "fault trace only PDE,PTE reads, no final data read");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-5 CPL3 write of supervisor-only page faults (P|WR|US = 0x07) ---
      cur_tag = "PF_PT5_USER_WRITE_SUPERVISOR_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; cpl = 2'd3; @(posedge clk); #1;
      pre_pa = mread32(32'h0004_5388);
      d0 = n_dm;
      op_ld(1'b1, VA_SUP + 32'h388, 32'h1234_5678, 1'b0, 1'b1, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "CPL3 write of supervisor page raises page fault");
      chk(er == 5'h07 && cr == (VA_SUP + 32'h388), "fault err=0x07 (P=1,W/R=1,U/S=1), cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_5), "fault trace only PDE,PTE reads, no final write");
      chk(mread32(32'h0004_5388) == pre_pa, "mapped memory unchanged");
      cr0_pg = 1'b0; @(posedge clk); #1; op_commit(done, mc);
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-6 CPL0 read supervisor RW page OK ---
      cur_tag = "PF_PT6_SUP_RW_READ_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_SUP + 32'h388, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && !be && rd == mread32(32'h0004_5388), "CPL0 read supervisor RW page allowed via mapped PA");
      chk((n_dm - d0) == 3 && dm_addr[d0+2] == 32'h0004_5388, "trace final mapped PA 00045388");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-7 CPL3 user RW page read and write allowed ---
      cur_tag = "PF_PT7_USER_RW_PAGE_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; cpl = 2'd3; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_USER + 32'h244, 32'd0, 1'b0, 1'b1, done, gp, be, rd, er, cr);
      chk(done && !gp && !be && rd == mread32(32'h0004_6244), "CPL3 read user page allowed via mapped PA 00046244");
      op_ld(1'b1, VA_USER + 32'h244, 32'h600D_F00D, 1'b0, 1'b1, done, gp, be, rd, er, cr);
      op_commit(done, mc);
      chk(done && !gp && !be && !mc, "CPL3 write user page commits clean");
      chk(mread32(32'h0004_6244) == 32'h600D_F00D, "CPL3 write lands at mapped PA 00046244");
      chk(mread32(32'h0040_6244) != 32'h600D_F00D, "CPL3 write does not land at decoy direct VA");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-8 CPL3 fetch of supervisor page faults (fetch bit + U) ---
      cur_tag = "PF_PT8_USER_FETCH_SUPERVISOR_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_fetch(VA_SUP + 32'hABC, 1'b1, done, gp, er, cr, ldta);
      cnt = n_dm - d0; cim = n_im - i0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !f_mc, "CPL3 fetch of supervisor page faults");
      chk(er == 5'h15 && cr == (VA_SUP + 32'hAB0), "fetch fault err=0x15 (I/D=1,U/S=1,P=1), cr2=aligned line 00405AB0");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_5) && cim == 0, "fetch fault trace only PDE,PTE reads, no imem access");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PT-9 fetch of supervisor RO page at CPL0 is allowed (read/execute) ---
      cur_tag = "PF_PT9_SUP_RO_FETCH_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_fetch(VA_RO + 32'h100, 1'b0, done, gp, er, cr, ldta);
      cnt = n_dm - d0; cim = n_im - i0;
      chk(done && !gp && ldta == mline(32'h0004_3100), "CPL0 fetch of supervisor RO page allowed, data from mapped PA 00043100");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_3) && cim == 1 && im_addr[i0] == 32'h0004_3100, "fetch trace PDE,PTE,imem@00043100");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- NP-1 not-present PTE, supervisor read: err P=0 (0x00), cr2=LA ---
      cur_tag = "PF_NP1_SUP_READ_NOT_PRESENT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_NP + 32'h210, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "not-present PTE read faults instead of bypassing to decoy data");
      chk(er == 5'h00 && cr == (VA_NP + 32'h210), "NP read err=0x00 (P=0), cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_0010), "NP fault trace only PDE@10004,PTE@20010 reads, no final read");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- NP-2 not-present PTE, CPL3 write: err P=0,W/R,U/S => 0x06 ---
      cur_tag = "PF_NP2_USER_WRITE_NOT_PRESENT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; cpl = 2'd3; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b1, VA_NP + 32'h214, 32'hFFFF_0000, 1'b0, 1'b1, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "CPL3 write not-present PTE faults");
      chk(er == 5'h06 && cr == (VA_NP + 32'h214), "NP user write err=0x06, cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_0010), "NP user write trace only PDE,PTE reads");
      cr0_pg = 1'b0; @(posedge clk); #1; op_commit(done, mc);
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- RS-1 present PTE with reserved bit7: err P|RSVD = 0x09 ---
      cur_tag = "PF_RS1_PTE_RESERVED_BIT7"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_RSVD + 32'h144, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "PTE bit7 reserved present faults");
      chk(er == 5'h09 && cr == (VA_RSVD + 32'h144), "RSVD PTE err=0x09 (P=1,RSVD=1), cr2=LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_001C), "RSVD fault trace only PDE,PTE reads (PTE idx7@2001C)");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- RS-2 fetch of reserved PTE: err 0x10|0x09 = 0x19 ---
      cur_tag = "PF_RS2_FETCH_PTE_RESERVED"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_fetch(VA_RSVD + 32'h144, 1'b0, done, gp, er, cr, ldta);
      cnt = n_dm - d0; cim = n_im - i0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && er == 5'h19 && cr == (VA_RSVD + 32'h140), "fetch RSVD PTE err=0x19, cr2=aligned line 00407140");
      chk(cnt == 2 && cim == 0, "fetch RSVD trace only PDE,PTE reads, no imem");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- RS-3 PDE PS(huge)/reserved: err 0x09, only PDE read ---
      cur_tag = "PF_RS3_PDE_PS_RESERVED"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_ld(1'b0, VA_HUGE + 32'h55C, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !be, "PDE PS/reserved present faults");
      chk(er == 5'h09 && cr == (VA_HUGE + 32'h55C), "PDE PS fault err=0x09, cr2=LA");
      chk(cnt == 1 && dm_addr[d0] == PDE3_A && !dm_wr[d0] && dm_byp[d0], "PDE PS fault trace single PDE read@1000C, no PTE read");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- NP-3 fetch of not-present PTE: err I/D=1 P=0 => 0x10 ---
      cur_tag = "PF_NP3_FETCH_NOT_PRESENT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_fetch(VA_NP + 32'h210, 1'b0, done, gp, er, cr, ldta);
      cnt = n_dm - d0; cim = n_im - i0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && er == 5'h10 && cr == (VA_NP + 32'h210), "fetch NP PTE err=0x10, cr2=aligned line 00404210");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_0010) && cim == 0, "fetch NP trace only PDE,PTE reads, no imem");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;

      // --- PF-1 normal fetch line path (non-identity, aligned line) ---
      cur_tag = "PF_X1_FETCH_NORMAL_PATH"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_fetch(32'h0040_1A37, 1'b0, done, gp, er, cr, ldta); // unaligned LA -> line 0x00401A30
      cnt = n_dm - d0; cim = n_im - i0;
      chk(done && !gp && !f_mc && !f_line_err && ldta == mline(32'h0004_1A30), "normal fetch returns mapped line 00041A30 data");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_1) && cim == 1 && im_addr[i0] == 32'h0004_1A30, "normal fetch trace PDE,PTE,imem@00041A30");
      if (fail_cnt == f0) perm_pass++; else perm_fail++;
    end

    // =========================================================================
    // G5: prb channel direct evidence incl. non-identity and page-crossing.
    // =========================================================================
    $display("=== G5 probe channel non-identity / crossing / permission ===");
    begin : g5
      integer f0, d0, i0, cnt, cim;
      bit done, gp, be, mc;
      logic [4:0] er;
      logic [31:0] cr, rd;

      // P1 probe normal single page, 1 byte / 2 bytes / 4 bytes at non-identity LA.
      cur_tag = "PRB1_NORMAL_NONIDENTITY_NB1"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_LD + 32'h3, 3'd1, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      chk(done && !gp && !prb_mc && cnt == 2 && walk2(d0, PDE1_A, PTE1_1), "prb nb=1 walks PDE@10004,PTE@20004 and done");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      cur_tag = "PRB2_NORMAL_NONIDENTITY_NB2"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_LD + 32'h2, 3'd2, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      chk(done && !gp && !prb_mc && cnt == 2 && walk2(d0, PDE1_A, PTE1_1), "prb nb=2 walks PDE@10004,PTE@20004 and done");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P3 probe ending exactly at page boundary does NOT cross.
      cur_tag = "PRB3_END_AT_BOUNDARY_NO_CROSS"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_FETCH + 32'hFFC, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      chk(done && !gp && cnt == 2 && walk2(d0, PDE1_A, PTE1_1), "prb at offset FFC nb=4 ends at 1000, stays single walk");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P4 probe crossing a page but staying in same PDE: known S1 limitation
      // (not the S2 stale-state defect) is NOT asserted here; see report.
      // P5 probe crossing a 4MB PDE boundary: first VA 0x007FFFFE nb=4.
      cur_tag = "PRB4_CROSS_PDE_BOUNDARY_TWO_WALKS"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm; i0 = n_im;
      op_prb(VA_XPDE2, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0; cim = n_im - i0;
      chk(done && !gp && !prb_mc, "crossing probe completes");
      chk(cnt == 4, "crossing probe performs two full walks (4 dmem reads, no data access)");
      chk(cnt == 4 && dm_addr[d0] == PDE1_A && dm_addr[d0+1] == PTE1_3FF, "crossing walk #1: PDE@10004, PTE@20FFC (VA 7FFFF000)");
      chk(cnt == 4 && dm_addr[d0+2] == PDE2_A && dm_addr[d0+3] == PTE2_0, "crossing walk #2: PDE@10008, PTE@21000 (VA 80000000)");
      chk(cnt == 4 && !dm_wr[d0] && !dm_wr[d0+1] && !dm_wr[d0+2] && !dm_wr[d0+3], "probe crossing only reads tables, never writes");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P6 probe on supervisor-only page as CPL3 write: P|WR|US = 0x07.
      cur_tag = "PRB5_USER_WRITE_SUPERVISOR_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; cpl = 2'd3; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_SUP + 32'h244, 3'd4, 1'b1, 1'b1, done, gp, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !prb_mc, "CPL3 probe write on supervisor page faults");
      chk(er == 5'h07 && cr == (VA_SUP + 32'h244), "prb fault err=0x07, cr2=probe LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_5), "prb fault trace only PDE,PTE reads");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P7 probe write on supervisor RO page at CPL0 with WP=1: P|WR = 0x03.
      cur_tag = "PRB6_SUP_WP_WRITE_RO_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_RO + 32'h244, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && !prb_mc && er == 5'h03 && cr == (VA_RO + 32'h244), "CPL0 WP=1 prb write on RO page err=0x03, cr2=probe LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, PTE1_3), "RO probe fault trace only PDE,PTE reads");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P8 probe read-only direction on RO page allowed (prb_wr=0).
      cur_tag = "PRB7_READ_PROBE_RO_OK"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_RO + 32'h244, 3'd4, 1'b0, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      chk(done && !gp && cnt == 2 && walk2(d0, PDE1_A, PTE1_3), "read-direction prb on RO page allowed after walk");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P9 probe not-present PTE: P=0, wr bit => err 0x02.
      cur_tag = "PRB8_NOT_PRESENT_WRITE_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_NP + 32'h244, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && er == 5'h02 && cr == (VA_NP + 32'h244), "prb NP write err=0x02, cr2=probe LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_0010), "prb NP fault trace PDE@10004,PTE@20010 reads");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;

      // P10 probe reserved bit7: P|WR|RSVD = 0x0B.
      cur_tag = "PRB9_RESERVED_PTE_WRITE_FAULT"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      d0 = n_dm;
      op_prb(VA_RSVD + 32'h244, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      cnt = n_dm - d0;
      if (gp) pf_events = pf_events + 1;
      chk(done && gp && er == 5'h0B && cr == (VA_RSVD + 32'h244), "prb RSVD PTE write err=0x0B, cr2=probe LA");
      chk(cnt == 2 && walk2(d0, PDE1_A, 32'h0002_001C), "prb RSVD fault trace PDE@10004,PTE@2001C");
      if (fail_cnt == f0) prb_pass++; else prb_fail++;
    end

    // =========================================================================
    // G6: sustained fetch<->prb<->ld<->bypass alternating chain.
    // =========================================================================
    $display("=== G6 alternating chain non-identity PG=1 ===");
    begin : g6
      integer d0, f0, guard;
      bit done, gp, be, mc;
      logic [4:0] er;
      logic [31:0] cr, rd;
      logic [127:0] ldta;
      cur_tag = "CHAIN_XB_F_P_XB_L_XBW_P_L_XB"; f0 = fail_cnt;
      do_reset(); cr0_pg = 1'b1; cr0_wp = 1'b1; @(posedge clk); #1;
      // 1 bypass read -> decoy
      d0 = n_dm; op_ld(1'b0, VA_LD, 32'd0, 1'b1, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && rd == mread32(VA_LD) && (n_dm - d0) == 1 && dm_addr[d0] == VA_LD, "chain1 bypass read direct decoy");
      // 2 normal fetch -> mapped PA
      d0 = n_dm; guard = n_im; op_fetch(VA_FETCH, 1'b0, done, gp, er, cr, ldta);
      chk(done && !gp && ldta == mline(PA_FETCH) && (n_dm - d0) == 2 && walk2(d0, PDE1_A, PTE1_1) && n_im == guard + 1 && im_addr[guard] == PA_FETCH, "chain2 normal fetch walks -> mapped PA");
      // 3 normal prb -> walks
      d0 = n_dm; op_prb(VA_LD, 3'd4, 1'b1, 1'b0, done, gp, er, cr);
      chk(done && !gp && (n_dm - d0) == 2 && walk2(d0, PDE1_A, PTE1_1), "chain3 normal prb walks");
      // 4 bypass read -> decoy
      d0 = n_dm; op_ld(1'b0, VA_LD, 32'd0, 1'b1, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && rd == mread32(VA_LD) && (n_dm - d0) == 1 && dm_addr[d0] == VA_LD, "chain4 bypass read direct decoy after prb");
      // 5 normal ld read -> mapped
      d0 = n_dm; op_ld(1'b0, VA_LD, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && rd == mread32(PA_LD) && (n_dm - d0) == 3 && dm_addr[d0+2] == PA_LD, "chain5 normal ld read walks -> mapped PA");
      // 6 bypass write -> direct decoy physical VA_LD+4
      mem[VA_LD+4] = 8'h00; mem[VA_LD+5] = 8'h00; mem[VA_LD+6] = 8'h00; mem[VA_LD+7] = 8'h00;
      mem[PA_LD+4] = 8'h77; mem[PA_LD+5] = 8'h66; mem[PA_LD+6] = 8'h55; mem[PA_LD+7] = 8'h44;
      d0 = n_dm; op_ld(1'b1, VA_LD + 4, 32'h1357_9BDF, 1'b1, 1'b0, done, gp, be, rd, er, cr); op_commit(done, mc);
      chk(done && !gp && !be && !mc && (n_dm - d0) == 1 && dm_addr[d0] == VA_LD + 4 && dm_wr[d0], "chain6 bypass write direct single commit");
      chk(mread32(VA_LD + 4) == 32'h1357_9BDF && mread32(PA_LD + 4) == 32'h4455_6677, "chain6 bypass write hits decoy physical, mapped untouched");
      // 7 normal write -> mapped, commit -> mapped
      d0 = n_dm; op_ld(1'b1, VA_LD + 4, 32'h2468_ACE0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && !be && (n_dm - d0) == 2 && walk2(d0, PDE1_A, PTE1_1), "chain7 normal write walks through tables");
      op_commit(done, mc);
      chk(done && !mc && mread32(PA_LD + 4) == 32'h2468_ACE0 && mread32(VA_LD + 4) == 32'h1357_9BDF, "chain7 normal write commit lands at mapped PA only");
      // 8 normal ld read -> mapped sees its committed value
      d0 = n_dm; op_ld(1'b0, VA_LD + 4, 32'd0, 1'b0, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && rd == 32'h2468_ACE0 && (n_dm - d0) == 3 && dm_addr[d0+2] == PA_LD + 4, "chain8 normal read sees mapped committed value");
      // 9 bypass read again -> decoy
      d0 = n_dm; op_ld(1'b0, VA_LD + 4, 32'd0, 1'b1, 1'b0, done, gp, be, rd, er, cr);
      chk(done && !gp && rd == 32'h1357_9BDF && (n_dm - d0) == 1 && dm_addr[d0] == VA_LD + 4, "chain9 final bypass read direct decoy");
      if (fail_cnt == f0) byp_pass++; else byp_fail++;
      $display("COVER %s %s", (fail_cnt == f0) ? "PASS" : "FAIL", cur_tag);
    end

    $display("DIRECTED_MMU_SUMMARY checks_passed=%0d checks_failed=%0d reset_first_pass=%0d reset_first_fail=%0d matrix_pass=%0d matrix_fail=%0d bypass_pass=%0d bypass_fail=%0d perm_pass=%0d perm_fail=%0d prb_pass=%0d prb_fail=%0d mmu_pf_events=%0d",
             pass_cnt, fail_cnt, reset_pass, reset_fail, matrix_pass, matrix_fail,
             byp_pass, byp_fail, perm_pass, perm_fail, prb_pass, prb_fail, pf_events);
    if (fail_cnt != 0) begin
      $display("DIRECTED_MMU_RESULT FAIL");
      $fatal(1, "directed MMU regression failures: %0d", fail_cnt);
    end else begin
      $display("DIRECTED_MMU_RESULT PASS");
      $finish;
    end
  end

  initial begin
    #20_000_000;
    $display("TIMEOUT");
    $fatal(1, "timeout");
  end
endmodule
