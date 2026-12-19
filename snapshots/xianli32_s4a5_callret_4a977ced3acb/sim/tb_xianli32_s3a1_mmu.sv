// tb_xianli32_s3a1_mmu.sv -- S3a-1 directed self-test for xianli32_mmu + TLB.
// Drives the MMU directly with a small physical-memory bus model (1 MiB) and
// checks: walk -> pending -> commit-boundary install, hit without walker,
// stale translations until INVLPG, selective/full invalidation, permission
// re-check on hits under CPL / CR0.WP changes, PDE/PTE effective bits,
// reserved/PS/non-present faults never installing, abort and failed-commit
// discard, fetch and probe channels (including crossing probes), and the
// S2-v2 explicit pg/bypass semantics at request acceptance.

module tb_xianli32_s3a1_mmu;
  import xianli32_pkg::*;

  localparam logic [31:0] PD_PHYS  = 32'h0001_0000;
  localparam logic [31:0] PT0_PHYS = 32'h0001_1000; // linear 0x40000000
  localparam logic [31:0] PT1_PHYS = 32'h0001_2000; // linear 0x00400000
  localparam logic [31:0] PT2_PHYS = 32'h0001_3000; // linear 0x00800000
  localparam logic [31:0] PT3_PHYS = 32'h0001_4000; // linear 0x00C00000
  localparam logic [31:0] LA0      = 32'h4000_0000; // VPN 0x40000 + i
  localparam logic [31:0] LAF      = 32'h0040_0000; // VPN 0x00400 + i
  localparam logic [31:0] LA2      = 32'h0080_0000; // VPN 0x00800 + i

  logic        clk, rst_n;
  logic        cr0_pg_i, cr0_wp_i;
  logic [31:0] cr3_i;
  logic [1:0]  cpl_i;
  logic        f_req_i;
  logic [31:0] f_la_i;
  logic        f_done_o, f_pf_o, f_mc_o;
  logic [4:0]  f_err_o;
  logic [31:0] f_cr2_o;
  logic        f_line_err_o;
  logic [127:0] f_line_data_o;
  logic        ld_valid_i, ld_write_i;
  logic [1:0]  ld_size_i;
  logic [3:0]  ld_be_i;
  logic [31:0] ld_addr_i, ld_wdata_i, ld_whi_i;
  logic        ld_bypass_i;
  logic        ld_ready_o, ld_rsp_valid_o;
  logic [31:0] ld_rdata_o;
  logic        ld_err_o;
  logic        pf_o;
  logic [4:0]  pf_err_o;
  logic [31:0] pf_cr2_o;
  logic        prb_req_i, prb_wr_i;
  logic [31:0] prb_la_i;
  logic [2:0]  prb_nb_i;
  logic        prb_done_o, prb_pf_o, prb_mc_o;
  logic [4:0]  prb_err_o;
  logic [31:0] prb_cr2_o;
  logic        commit_i, abort_i;
  logic        commit_done_o, commit_mc_o;
  logic        tlb_commit_i, tlb_flush_all_i, tlb_invlpg_i;
  logic [19:0] tlb_invlpg_vpn_i;
  logic [15:0] tlb_valid_o;
  logic        tlb_pend_valid_o;
  xianli32_dmem_req_t dmem_req_o;
  logic               dmem_req_ready_i;
  xianli32_dmem_rsp_t dmem_rsp_i;
  xianli32_imem_req_t imem_req_o;
  logic               imem_req_ready_i;
  xianli32_imem_rsp_t imem_rsp_i;

  xianli32_mmu dut (
    .clk_i            (clk),
    .rst_ni           (rst_n),
    .cr0_pg_i         (cr0_pg_i),
    .cr0_wp_i         (cr0_wp_i),
    .cr3_i            (cr3_i),
    .cpl_i            (cpl_i),
    .f_req_i          (f_req_i),
    .f_la_i           (f_la_i),
    .f_done_o         (f_done_o),
    .f_pf_o           (f_pf_o),
    .f_mc_o           (f_mc_o),
    .f_err_o          (f_err_o),
    .f_cr2_o          (f_cr2_o),
    .f_line_err_o     (f_line_err_o),
    .f_line_data_o    (f_line_data_o),
    .ld_valid_i       (ld_valid_i),
    .ld_write_i       (ld_write_i),
    .ld_size_i        (ld_size_i),
    .ld_be_i          (ld_be_i),
    .ld_addr_i        (ld_addr_i),
    .ld_wdata_i       (ld_wdata_i),
    .ld_whi_i         (ld_whi_i),
    .ld_bypass_i      (ld_bypass_i),
    .ld_ready_o       (ld_ready_o),
    .ld_rsp_valid_o   (ld_rsp_valid_o),
    .ld_rdata_o       (ld_rdata_o),
    .ld_err_o         (ld_err_o),
    .pf_o             (pf_o),
    .pf_err_o         (pf_err_o),
    .pf_cr2_o         (pf_cr2_o),
    .prb_req_i        (prb_req_i),
    .prb_wr_i         (prb_wr_i),
    .prb_la_i         (prb_la_i),
    .prb_nb_i         (prb_nb_i),
    .prb_done_o       (prb_done_o),
    .prb_pf_o         (prb_pf_o),
    .prb_mc_o         (prb_mc_o),
    .prb_err_o        (prb_err_o),
    .prb_cr2_o        (prb_cr2_o),
    .commit_i         (commit_i),
    .commit_done_o    (commit_done_o),
    .commit_mc_o      (commit_mc_o),
    .abort_i          (abort_i),
    .tlb_commit_i     (tlb_commit_i),
    .tlb_flush_all_i  (tlb_flush_all_i),
    .tlb_invlpg_i     (tlb_invlpg_i),
    .tlb_invlpg_vpn_i (tlb_invlpg_vpn_i),
    .tlb_valid_o      (tlb_valid_o),
    .tlb_pend_valid_o (tlb_pend_valid_o),
    .dmem_req_o       (dmem_req_o),
    .dmem_req_ready_i (dmem_req_ready_i),
    .dmem_rsp_i       (dmem_rsp_i),
    .imem_req_o       (imem_req_o),
    .imem_req_ready_i (imem_req_ready_i),
    .imem_rsp_i       (imem_rsp_i)
  );

  initial clk = 1'b0;
  always #5 clk = ~clk;

  // --------------------------------------------------------------------------
  // Physical memory model (1 MiB) and bus responder (1-cycle response).
  // --------------------------------------------------------------------------
  logic [7:0] mem [0:1048575];
  int checks = 0;
  int errors = 0;
  int dmem_reads = 0;
  int walk_reads = 0;
  int dmem_writes = 0;
  logic inject_rd_err = 1'b0;
  logic [19:0] inject_addr = 20'd0;
  logic inject_wr_err = 1'b0;
  logic inject_imem_err = 1'b0;

  task automatic wr8(input logic [31:0] a, input logic [7:0] v);
    begin
      mem[a[19:0]] = v;
    end
  endtask

  task automatic wr32(input logic [31:0] a, input logic [31:0] v);
    begin
      mem[a[19:0]]           = v[7:0];
      mem[(a[19:0] + 20'd1)] = v[15:8];
      mem[(a[19:0] + 20'd2)] = v[23:16];
      mem[(a[19:0] + 20'd3)] = v[31:24];
    end
  endtask

  function automatic logic [31:0] rd32(input logic [31:0] a);
    begin
      rd32 = {mem[(a[19:0] + 20'd3)], mem[(a[19:0] + 20'd2)],
              mem[(a[19:0] + 20'd1)], mem[a[19:0]]};
    end
  endfunction

  function automatic logic [31:0] rd_line_lo(input logic [31:0] a);
    begin
      rd_line_lo = {mem[(a[19:0] + 20'd3)], mem[(a[19:0] + 20'd2)],
                    mem[(a[19:0] + 20'd1)], mem[a[19:0]]};
    end
  endfunction

  function automatic int popcount16(input logic [15:0] v);
    int c;
    begin
      c = 0;
      for (int i = 0; i < 16; i++) if (v[i]) c++;
      popcount16 = c;
    end
  endfunction

  assign dmem_req_ready_i = 1'b1;
  assign imem_req_ready_i = 1'b1;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      dmem_rsp_i <= '0;
      imem_rsp_i <= '0;
    end else begin
      dmem_rsp_i <= '0;
      imem_rsp_i <= '0;
      if (dmem_req_o.valid && dmem_req_ready_i) begin
        dmem_rsp_i.valid <= 1'b1;
        if (dmem_req_o.write) begin
          dmem_writes = dmem_writes + 1;
          if (inject_wr_err) begin
            dmem_rsp_i.err <= 1'b1;
          end else begin
            if (dmem_req_o.size == 2'b11) begin
              wr32(dmem_req_o.addr, dmem_req_o.wdata);
              wr32(dmem_req_o.addr + 32'd4, dmem_req_o.wdata_hi);
            end else begin
              automatic int k = 0;
              automatic logic [31:0] base = {dmem_req_o.addr[31:2], 2'b00};
              for (int l = 0; l < 4; l++) begin
                if (dmem_req_o.be[l]) begin
                  mem[(base + l) & 32'h000F_FFFF] = dmem_req_o.wdata[8*k +: 8];
                  k++;
                end
              end
            end
          end
        end else begin
          dmem_reads = dmem_reads + 1;
          if (dmem_req_o.addr[19:0] < 20'h20000) walk_reads = walk_reads + 1;
          if (inject_rd_err && (dmem_req_o.addr[19:0] == inject_addr)) begin
            dmem_rsp_i.err   <= 1'b1;
            dmem_rsp_i.rdata <= 32'd0;
          end else begin
            case (dmem_req_o.size)
              2'd2: dmem_rsp_i.rdata <= rd32(dmem_req_o.addr);
              2'd1: dmem_rsp_i.rdata <= {16'd0,
                                         mem[(dmem_req_o.addr[19:0] + 20'd1)],
                                         mem[dmem_req_o.addr[19:0]]};
              2'd0: dmem_rsp_i.rdata <= {24'd0, mem[dmem_req_o.addr[19:0]]};
              default: dmem_rsp_i.rdata <= 32'd0;
            endcase
          end
        end
      end
      if (imem_req_o.valid && imem_req_ready_i) begin
        imem_rsp_i.valid <= 1'b1;
        imem_rsp_i.err   <= inject_imem_err;
        for (int b = 0; b < 16; b++) begin
          imem_rsp_i.data[8*b +: 8] <= mem[(imem_req_o.addr[19:0] + b[19:0]) & 20'hFFFFF];
        end
      end
    end
  end

  // --------------------------------------------------------------------------
  // Checking helpers
  // --------------------------------------------------------------------------
  task automatic chk(input logic cond, input string msg);
    begin
      checks++;
      if (cond !== 1'b1) begin
        errors++;
        $display("FAIL: %s (t=%0t)", msg, $time);
      end
    end
  endtask

  task automatic idle(input int n);
    begin
      repeat (n) begin @(posedge clk); #1; end
    end
  endtask

  // --------------------------------------------------------------------------
  // Driver tasks
  // --------------------------------------------------------------------------
  task automatic reset_dut;
    begin
      rst_n = 1'b0;
      cr0_pg_i = 1'b1; cr0_wp_i = 1'b0; cr3_i = PD_PHYS; cpl_i = 2'd0;
      f_req_i = 1'b0; f_la_i = 32'd0;
      ld_valid_i = 1'b0; ld_write_i = 1'b0; ld_size_i = 2'd2; ld_be_i = 4'hF;
      ld_addr_i = 32'd0; ld_wdata_i = 32'd0; ld_whi_i = 32'd0; ld_bypass_i = 1'b0;
      prb_req_i = 1'b0; prb_wr_i = 1'b0; prb_la_i = 32'd0; prb_nb_i = 3'd0;
      commit_i = 1'b0; abort_i = 1'b0; tlb_commit_i = 1'b0;
      tlb_flush_all_i = 1'b0; tlb_invlpg_i = 1'b0; tlb_invlpg_vpn_i = 20'd0;
      inject_rd_err = 1'b0; inject_wr_err = 1'b0; inject_imem_err = 1'b0; inject_addr = 20'd0;
      repeat (3) @(posedge clk);
      #1; rst_n = 1'b1;
      idle(1);
    end
  endtask

  task automatic do_commit(input logic install, output logic mc);
    begin
      commit_i = 1'b1;
      tlb_commit_i = install;
      mc = 1'b0;
      begin : wait_c
        int guard;
        guard = 0;
        forever begin
          @(posedge clk); #1;
          if (commit_done_o) begin
            mc = commit_mc_o;
            break;
          end
          guard++;
          if (guard > 100000) begin errors++; $fatal(1, "commit timeout"); end
        end
      end
      commit_i = 1'b0;
      tlb_commit_i = 1'b0;
      idle(1);
    end
  endtask

  task automatic do_abort;
    begin
      abort_i = 1'b1;
      @(posedge clk); #1;
      abort_i = 1'b0;
    end
  endtask

  task automatic do_flush;
    begin
      tlb_flush_all_i = 1'b1;
      @(posedge clk); #1;
      tlb_flush_all_i = 1'b0;
    end
  endtask

  task automatic do_invlpg(input logic [19:0] vpn);
    begin
      tlb_invlpg_vpn_i = vpn;
      tlb_invlpg_i = 1'b1;
      @(posedge clk); #1;
      tlb_invlpg_i = 1'b0;
      tlb_invlpg_vpn_i = 20'd0;
    end
  endtask

  task automatic ld_raw(input logic [31:0] la, input logic wr, input logic [31:0] wd,
                        input logic [1:0] cpl, input logic wp, input logic byp,
                        output logic [31:0] rdata, output logic pf, output logic [4:0] pferr,
                        output logic [31:0] pfcr2, output logic buserr);
    begin
      cpl_i = cpl; cr0_wp_i = wp;
      ld_valid_i = 1'b1; ld_write_i = wr; ld_size_i = 2'd2; ld_be_i = 4'hF;
      ld_addr_i = la; ld_wdata_i = wd; ld_whi_i = 32'd0; ld_bypass_i = byp;
      begin : wait_accept
        int guard;
        guard = 0;
        forever begin
          @(posedge clk);
          if (ld_ready_o) break;
          guard++;
          if (guard > 100000) begin errors++; $fatal(1, "ld accept timeout"); end
        end
      end
      #1;
      ld_valid_i = 1'b0;
      begin : wait_rsp
        int guard;
        guard = 0;
        forever begin
          @(posedge clk); #1;
          if (ld_rsp_valid_o) begin
            rdata = ld_rdata_o; pf = pf_o; pferr = pf_err_o; pfcr2 = pf_cr2_o; buserr = ld_err_o;
            break;
          end
          guard++;
          if (guard > 100000) begin errors++; $fatal(1, "ld rsp timeout"); end
        end
      end
    end
  endtask

  task automatic f_raw(input logic [31:0] la, input logic [1:0] cpl,
                       output logic pf, output logic [4:0] ferr, output logic [31:0] fcr2,
                       output logic [127:0] data, output logic mc);
    begin
      cpl_i = cpl; f_la_i = la; f_req_i = 1'b1;
      begin : wait_f
        int guard;
        guard = 0;
        forever begin
          @(posedge clk); #1;
          if (f_done_o) begin
            pf = f_pf_o; ferr = f_err_o; fcr2 = f_cr2_o; data = f_line_data_o; mc = f_mc_o;
            break;
          end
          guard++;
          if (guard > 100000) begin errors++; $fatal(1, "fetch timeout"); end
        end
      end
      f_req_i = 1'b0;
      idle(1);
    end
  endtask

  task automatic p_raw(input logic [31:0] la, input logic wr, input logic [2:0] nb,
                       input logic [1:0] cpl, input logic wp,
                       output logic pf, output logic [4:0] perr, output logic [31:0] pcr2,
                       output logic mc);
    begin
      cpl_i = cpl; cr0_wp_i = wp;
      prb_req_i = 1'b1; prb_wr_i = wr; prb_la_i = la; prb_nb_i = nb;
      begin : wait_p
        int guard;
        guard = 0;
        forever begin
          @(posedge clk); #1;
          if (prb_done_o) begin
            pf = prb_pf_o; perr = prb_err_o; pcr2 = prb_cr2_o; mc = prb_mc_o;
            break;
          end
          guard++;
          if (guard > 100000) begin errors++; $fatal(1, "probe timeout"); end
        end
      end
      prb_req_i = 1'b0;
      idle(1);
    end
  endtask

  // ld_ok: expected successful data access; auto_commit installs any pending
  // candidate. pend check when auto=0 is left to the caller.
  task automatic ld_ok(input logic [31:0] la, input logic wr, input logic [31:0] wd,
                       input logic [1:0] cpl, input logic wp, input logic byp,
                       input logic auto_commit, input logic [31:0] exp_rdata, input string msg);
    logic [31:0] rdata, cr2;
    logic pf, buserr, mc;
    logic [4:0] perr;
    begin
      ld_raw(la, wr, wd, cpl, wp, byp, rdata, pf, perr, cr2, buserr);
      chk(pf === 1'b0, {msg, ": unexpected #PF"});
      chk(buserr === 1'b0, {msg, ": unexpected bus error"});
      if (!wr) chk(rdata === exp_rdata, $sformatf("%s: rdata %08x expected %08x", msg, rdata, exp_rdata));
      if (auto_commit) do_commit(1'b1, mc);
    end
  endtask

  task automatic ld_pf(input logic [31:0] la, input logic wr, input logic [31:0] wd,
                       input logic [1:0] cpl, input logic wp, input logic byp,
                       input logic auto_commit, input logic [4:0] exp_err,
                       input logic [31:0] exp_cr2, input string msg);
    logic [31:0] rdata, cr2;
    logic pf, buserr, mc;
    logic [4:0] perr;
    begin
      ld_raw(la, wr, wd, cpl, wp, byp, rdata, pf, perr, cr2, buserr);
      chk(pf === 1'b1, {msg, ": expected #PF"});
      chk(buserr === 1'b0, {msg, ": bus error instead of #PF"});
      chk(perr === exp_err, $sformatf("%s: pf_err %0d expected %0d", msg, perr, exp_err));
      chk(cr2 === exp_cr2, $sformatf("%s: pf_cr2 %08x expected %08x", msg, cr2, exp_cr2));
      if (auto_commit) do_commit(1'b1, mc);
    end
  endtask

  // --------------------------------------------------------------------------
  // Page-table setup
  // --------------------------------------------------------------------------
  task automatic init_mem;
    begin
      for (int i = 0; i < 1048576; i++) mem[i] = 8'h00;
      // Page directory.
      wr32(PD_PHYS + 4*0,   32'h0001_5007); // linear 0x00000000 -> PT 0x15000
      wr32(PD_PHYS + 4*1,   32'h0001_2007); // linear 0x00400000 -> PT 0x12000
      wr32(PD_PHYS + 4*2,   32'h0001_3007); // linear 0x00800000 -> PT 0x13000
      wr32(PD_PHYS + 4*3,   32'h0001_4007); // linear 0x00C00000 -> PT 0x14000
      wr32(PD_PHYS + 4*256, 32'h0001_1007); // linear 0x40000000 -> PT 0x11000

      // PT0: linear 0x40000000 + i*0x1000 -> phys 0x20000 + i*0x1000, RW US.
      for (int i = 0; i < 16; i++) begin
        automatic logic [31:0] phys = 32'h0002_0000 + i*32'h1000;
        wr32(PT0_PHYS + 4*i, phys | 32'h7);
        // Signatures: +0 = page tag, +0x40 = D0000000|i, +0x80 = E0000000|i.
        wr32(phys + 32'h00, 32'hC0DE_0000 | i);
        wr32(phys + 32'h40, 32'hD000_0000 | i);
        wr32(phys + 32'h80, 32'hE000_0000 | i);
      end
      // 17th VPN (VPN 0x40010, linear 0x40010000) -> dedicated phys 0x70000.
      wr32(PT0_PHYS + 4*16, 32'h0007_0007);
      wr32(32'h0007_0040, 32'hD000_0010);

      // PT1: fetch region (physical pages 0x38000/0x39000/0x3A000).
      wr32(PT1_PHYS + 4*0, 32'h0003_8007);  // 0x00400000 -> 0x38000 (RW US)
      wr32(PT1_PHYS + 4*1, 32'h0003_A003);  // 0x00401000 -> 0x3A000 (RW, sup)
      // Fetch line bytes at +0x40.
      for (int b = 0; b < 16; b++) begin
        wr8(32'h0003_8040 + b, 8'h10 + b[7:0]); // primary page
        wr8(32'h0003_9040 + b, 8'hA0 + b[7:0]); // remap target
        wr8(32'h0003_A040 + b, 8'h50 + b[7:0]); // supervisor page
      end

      // PT2: protection matrix region (linear 0x00800000 + i*0x1000).
      //  0: user RW page      phys 0x40000
      //  1: user RO page      phys 0x41000
      //  2: supervisor RW     phys 0x42000
      //  3: supervisor RO     phys 0x43000
      //  4: PTE with bit7 set phys 0x44000 (reserved fault)
      //  5: non-present (0)
      //  6: non-present with low flags (P=0)
      //  7: user RO           phys 0x47000
      //  8: user RW           phys 0x48000
      wr32(PT2_PHYS + 4*0, 32'h0004_0007);
      wr32(PT2_PHYS + 4*1, 32'h0004_1005);
      wr32(PT2_PHYS + 4*2, 32'h0004_2003);
      wr32(PT2_PHYS + 4*3, 32'h0004_3001);
      wr32(PT2_PHYS + 4*4, 32'h0004_4087);
      wr32(PT2_PHYS + 4*5, 32'h0000_0000);
      wr32(PT2_PHYS + 4*6, 32'h0000_0006); // P=0, RW=1, US=1
      wr32(PT2_PHYS + 4*7, 32'h0004_7005);
      wr32(PT2_PHYS + 4*8, 32'h0004_8007);
      wr32(PT2_PHYS + 4*9, 32'h0000_0000);
      for (int i = 0; i <= 8; i++) begin
        automatic logic [31:0] phys = 32'h0004_0000 + i*32'h1000;
        wr32(phys + 32'h00, 32'hBEEF_0000 | i);
        wr32(phys + 32'h40, 32'h8400_0000 | i);
        wr32(phys + 32'h80, 32'h9400_0000 | i);
        wr32(phys + 32'h100, 32'hA400_0000 | i);
      end

      // PT3: region for PDE-level tests.
      wr32(PT3_PHYS + 4*0, 32'h0005_0007);
      wr32(32'h0005_0040, 32'h5500_0000);
    end
  endtask

  // --------------------------------------------------------------------------
  // Main test sequence
  // --------------------------------------------------------------------------
  logic [31:0] rd, cr2;
  logic        pf, buserr, mc;
  logic [4:0]  perr;
  logic [127:0] fdata;
  logic        fmc;
  logic [4:0]  ferr;
  logic [31:0] fcr2;
  int          w0, r0, wr0;
  logic        p_pf, p_mc;
  logic [4:0]  p_err;
  logic [31:0] p_cr2;

  initial begin
    $display("== tb_xianli32_s3a1_mmu: start ==");
    init_mem;
    reset_dut;

    // ======================= M1: walk / pending / commit / hit / stale =======================
    $display("-- M1 basic walk, pending, commit, hit, stale, INVLPG --");
    do_flush;
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M1 clean TLB after flush");
    w0 = walk_reads;
    ld_raw(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0, "M1 first read succeeds");
    chk(rd === 32'hD000_0000, "M1 first read data");
    chk(walk_reads == w0 + 2, $sformatf("M1 miss walks PDE+PTE (walk delta %0d)", walk_reads - w0));
    chk(tlb_pend_valid_o === 1'b1, "M1 pending candidate set after successful walk");
    chk(tlb_valid_o === 16'h0000, "M1 no TLB entry installed before commit");
    idle(5);
    chk(tlb_pend_valid_o === 1'b1, "M1 pending candidate survives idle clocks");
    chk(tlb_valid_o === 16'h0000, "M1 still not installed during idle clocks");
    do_commit(1'b1, mc);
    chk(mc === 1'b0, "M1 commit ok");
    chk(tlb_pend_valid_o === 1'b0, "M1 pending cleared by commit");
    chk(tlb_valid_o === 16'h0001, "M1 entry installed in slot 0");
    w0 = walk_reads;
    ld_raw(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'hD000_0000, "M1 hit read succeeds with data");
    chk(walk_reads == w0, "M1 hit does not walk");
    chk(tlb_pend_valid_o === 1'b0, "M1 hit creates no pending candidate");
    do_commit(1'b1, mc);
    chk(mc === 1'b0 && tlb_valid_o === 16'h0001, "M1 commit after hit changes nothing");
    // Offset within the page is preserved by the hit path.
    ld_ok(LA0 + 32'h80, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hE000_0000, "M1 hit offset 0x80");
    chk(walk_reads == w0, "M1 offset-0x80 hit does not walk");

    // Modify PTE 0 in memory to point at PFN 0x60 and change that page's data.
    // No INVLPG: the stale translation must still be used (old PFN).
    wr32(PT0_PHYS + 4*0, 32'h0006_0007);
    wr32(32'h0006_0040, 32'hDEAD_BEEF);
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M1 stale mapping after PTE update without INVLPG");
    chk(walk_reads == w0, "M1 stale hit does not walk");
    ld_ok(LA0 + 32'h80, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hE000_0000, "M1 stale mapping second offset");
    chk(walk_reads == w0, "M1 stale second offset does not walk");
    // INVLPG of an unrelated VPN must not drop our stale entry.
    do_invlpg(20'h40001);
    chk(tlb_valid_o === 16'h0001, "M1 unrelated INVLPG keeps entry");
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M1 stale mapping after unrelated INVLPG");
    chk(walk_reads == w0, "M1 unrelated INVLPG: still hit");
    // INVLPG of the matching VPN: next access walks and sees the new mapping.
    do_invlpg(20'h40000);
    chk(tlb_valid_o === 16'h0000, "M1 matching INVLPG clears entry");
    ld_raw(LA0 + 32'h40, 1'b0, 32'd0, 2'd1, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'hDEAD_BEEF, "M1 new mapping active after INVLPG");
    chk(walk_reads == w0 + 2, "M1 post-INVLPG access walks again");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M1 new candidate pending before commit");
    do_commit(1'b1, mc);
    // The first fill used slot 0; INVLPG does not rewind the replacement
    // pointer, so the refilled translation lands in slot 1.
    chk(tlb_valid_o === 16'h0002 && tlb_pend_valid_o === 1'b0, "M1 new mapping installed at commit (slot 1)");
    // Restore old PTE: without INVLPG the TLB still serves DEADBEEF (stale
    // in the other direction).
    wr32(PT0_PHYS + 4*0, 32'h0002_0007);
    w0 = walk_reads;
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hDEAD_BEEF, "M1 stale reverse mapping (PTE restored, no INVLPG)");
    chk(walk_reads == w0, "M1 reverse stale hit does not walk");
    do_invlpg(20'h40000);
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M1 restored mapping after INVLPG");
    chk(walk_reads == w0 + 2, "M1 restored mapping walks");

    // ======================= M2: 16-entry residency, replacement, selective invalidation =====
    $display("-- M2 16-VPN residency, round-robin replacement, selective INVLPG --");
    do_flush;
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M2 clean after flush");
    w0 = walk_reads;
    for (int i = 0; i < 16; i++) begin
      ld_ok(LA0 + i*32'h1000 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b0,
            32'hD000_0000 | i, $sformatf("M2 fill vpn %0d read", i));
      chk(tlb_pend_valid_o === 1'b1, $sformatf("M2 vpn %0d pending before commit", i));
      chk(popcount16(tlb_valid_o) == i, $sformatf("M2 vpn %0d not yet installed", i));
      do_commit(1'b1, mc);
      chk(mc === 1'b0, $sformatf("M2 vpn %0d commit ok", i));
      chk(tlb_pend_valid_o === 1'b0, $sformatf("M2 vpn %0d pending cleared", i));
      chk(popcount16(tlb_valid_o) == i + 1, $sformatf("M2 vpn %0d installed count", i));
      chk(tlb_valid_o[i] === 1'b1, $sformatf("M2 vpn %0d in slot %0d", i, i));
      chk(walk_reads == w0 + 2*(i + 1), $sformatf("M2 vpn %0d walk delta", i));
      // Previously installed pages keep hitting.
      for (int j = 0; j <= i; j++) begin
        ld_ok(LA0 + j*32'h1000 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1,
              32'hD000_0000 | j, $sformatf("M2 resident vpn %0d after fill %0d", j, i));
      end
      chk(walk_reads == w0 + 2*(i + 1), $sformatf("M2 resident hits vpn %0d no walk", i));
    end
    chk(tlb_valid_o === 16'hFFFF, "M2 all 16 entries resident");
    chk(walk_reads == w0 + 32, "M2 all 16 pages walked exactly once");

    // Replacement order. Replacement pointer is 0 here.
    // (1) 17th distinct VPN (VPN 16): miss, walk, fills slot 0 -> evicts VPN 0.
    ld_ok(LA0 + 32'h0001_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0010, "M2 17th VPN read");
    chk(walk_reads == w0 + 34, "M2 17th VPN walks");
    chk(tlb_valid_o === 16'hFFFF, "M2 still 16 valid after replacement");
    w0 = walk_reads;
    for (int j = 1; j <= 15; j++) begin
      ld_ok(LA0 + j*32'h1000 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1,
            32'hD000_0000 | j, $sformatf("M2 vpn %0d survives eviction of vpn 0", j));
    end
    ld_ok(LA0 + 32'h0001_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0010, "M2 vpn 16 hit");
    chk(walk_reads == w0, "M2 VPNs 1..16 all hit after eviction of VPN 0");
    // (2) VPN 0 was evicted -> miss, walk, fills slot 1 -> evicts VPN 1.
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M2 vpn 0 refill walk");
    chk(walk_reads == w0 + 2, "M2 evicted vpn 0 walks on refill");
    chk(tlb_valid_o === 16'hFFFF, "M2 valid still full");
    w0 = walk_reads;
    // (3) VPN 1 is the victim: it must miss now (its refill evicts VPN 2).
    ld_ok(LA0 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0001, "M2 evicted vpn 1 walks");
    chk(walk_reads == w0 + 2, "M2 VPN 1 was evicted by round-robin (walk)");
    w0 = walk_reads;
    // (4) VPN 2 is the next victim: miss, refill -> evicts VPN 3.
    ld_ok(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0002, "M2 evicted vpn 2 walks");
    chk(walk_reads == w0 + 2, "M2 VPN 2 was evicted by round-robin (walk)");
    w0 = walk_reads;
    // Everything not yet evicted still hits without walking.
    for (int j = 4; j <= 15; j++) begin
      ld_ok(LA0 + j*32'h1000 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1,
            32'hD000_0000 | j, $sformatf("M2 vpn %0d hit after refill of vpn 0..2", j));
    end
    ld_ok(LA0 + 32'h0001_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0010, "M2 vpn 16 hit again");
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M2 vpn 0 hit after refill");
    ld_ok(LA0 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0001, "M2 vpn 1 hit after refill");
    ld_ok(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0002, "M2 vpn 2 hit after refill");
    chk(walk_reads == w0, "M2 hits after round-robin refills");
    // VPN 3 was evicted by the VPN 2 refill: confirm one walk, then the refill
    // lands in slot 4 and evicts VPN 4. Slots now: 0:16,1:0,2:1,3:2,4:3,5:5..15:15,
    // replacement pointer = 5.
    ld_ok(LA0 + 32'h3040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0003, "M2 evicted vpn 3 walks");
    chk(walk_reads == w0 + 2, "M2 VPN 3 was evicted by round-robin (walk)");
    chk(tlb_valid_o === 16'hFFFF, "M2 full before selective INVLPG");
    // Selective INVLPG: VPN 5 is resident in slot 5; only bit 5 clears.
    do_invlpg(20'h40005);
    chk(tlb_valid_o === 16'hFFDF, "M2 INVLPG VPN 5 clears only bit 5");
    chk(tlb_pend_valid_o === 1'b0, "M2 INVLPG leaves no pending");
    w0 = walk_reads;
    ld_ok(LA0 + 32'h6040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0006, "M2 VPN 6 still hits");
    ld_ok(LA0 + 32'hF040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_000F, "M2 VPN 15 still hits");
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M2 VPN 0 still hits");
    ld_ok(LA0 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0001, "M2 VPN 1 still hits");
    ld_ok(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0002, "M2 VPN 2 still hits");
    ld_ok(LA0 + 32'h3040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0003, "M2 VPN 3 still hits");
    ld_ok(LA0 + 32'h0001_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0010, "M2 VPN 16 still hits");
    chk(walk_reads == w0, "M2 unrelated stale entries kept by selective INVLPG");
    // Invalidated VPN 5: walk + pending, not installed until commit. The
    // replacement pointer is 5 here, so the refill lands in the slot-5 hole.
    ld_raw(LA0 + 32'h5040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'hD000_0005, "M2 invalidated VPN 5 walks and reads");
    chk(walk_reads == w0 + 2, "M2 VPN 5 misses after INVLPG");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'hFFDF, "M2 VPN 5 pending; valid still has slot-5 hole");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'hFFFF, "M2 refill lands in the slot-5 hole at replacement pointer");
    w0 = walk_reads;
    ld_ok(LA0 + 32'h5040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0005, "M2 refilled VPN 5 hits");
    chk(walk_reads == w0, "M2 VPN 5 now resident");
    // VPN 4 was evicted by the VPN 3 refill; its refill lands in slot 6 and
    // evicts VPN 6 (replacement pointer 5 -> 6).
    ld_ok(LA0 + 32'h4040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0004, "M2 evicted VPN 4 walks");
    chk(walk_reads == w0 + 2, "M2 VPN 4 was evicted by the VPN 3 refill (walk)");
    chk(tlb_valid_o === 16'hFFFF, "M2 full after refilling VPN 4");
    w0 = walk_reads;
    ld_ok(LA0 + 32'h5040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0005, "M2 VPN 5 hit after VPN 4 refill");
    ld_ok(LA0 + 32'h4040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0004, "M2 VPN 4 hit after refill");
    ld_ok(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0002, "M2 VPN 2 hit again");
    for (int j = 7; j <= 15; j++) begin
      ld_ok(LA0 + j*32'h1000 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1,
            32'hD000_0000 | j, $sformatf("M2 vpn %0d hit after VPN 4 refill", j));
    end
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M2 VPN 0 hit after VPN 4 refill");
    ld_ok(LA0 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0001, "M2 VPN 1 hit after VPN 4 refill");
    ld_ok(LA0 + 32'h3040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0003, "M2 VPN 3 hit after VPN 4 refill");
    ld_ok(LA0 + 32'h0001_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0010, "M2 VPN 16 hit after VPN 4 refill");
    chk(walk_reads == w0, "M2 resident entries hit after hole refill (VPN 6 is the victim)");
    // VPN 6 was the round-robin victim of the VPN 4 refill: it misses, walks,
    // and its commit refill installs into slot 7.
    ld_raw(LA0 + 32'h6040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'hD000_0006 && walk_reads == w0 + 2, "M2 evicted VPN 6 walks");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'hFFFF, "M2 VPN 6 pending, 16 valid kept");
    do_commit(1'b1, mc);
    w0 = walk_reads;
    ld_ok(LA0 + 32'h6040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0006, "M2 refilled VPN 6 hits");
    chk(walk_reads == w0, "M2 VPN 6 resident again without walk");

    // ======================= M3: permission re-check on TLB hits =======================
    $display("-- M3 permission re-check on hits (CPL / CR0.WP / RW / US) --");
    do_flush;
    w0 = walk_reads;
    // (a) user RW page idx0: eff rw=1, us=1
    ld_raw(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0000 && walk_reads == w0 + 2, "M3a walk cpl0 user-RW page");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M3a pending before commit");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M3a installed");
    w0 = walk_reads;
    ld_ok(LA2 + 32'h40, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 32'h8400_0000, "M3a cpl3 read hit allowed");
    ld_ok(LA2 + 32'h80, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 32'h9400_0000, "M3a cpl3 read hit allowed offset 0x80");
    chk(walk_reads == w0, "M3a user hits do not walk");
    // cpl3 write on user-RW page: allowed (rw=1, us=1).
    ld_ok(LA2 + 32'h100, 1'b1, 32'h1111_1111, 2'd3, 1'b0, 1'b0, 1'b1, 32'd0, "M3a cpl3 write hit allowed");
    chk(walk_reads == w0, "M3a cpl3 write hit does not walk");
    chk(rd32(32'h0004_0100) === 32'h1111_1111, "M3a cpl3 write committed to physical page");
    chk(tlb_valid_o === 16'h0001, "M3a entry unchanged after write hit");
    // cpl0 wp1 write on user-RW page: allowed.
    ld_ok(LA2 + 32'h100, 1'b1, 32'h2222_2222, 2'd0, 1'b1, 1'b0, 1'b1, 32'd0, "M3a cpl0 wp1 write hit allowed on RW page");
    chk(rd32(32'h0004_0100) === 32'h2222_2222, "M3a cpl0 wp1 write committed");
    chk(walk_reads == w0, "M3a still no walk");
    wr32(32'h0004_0100, 32'hA400_0000);

    // (b) user RO page idx1: eff rw=0, us=1
    ld_raw(LA2 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0001, "M3b walk cpl0 read user-RO page ok");
    chk(tlb_pend_valid_o === 1'b1, "M3b pending");
    do_commit(1'b1, mc);
    chk(popcount16(tlb_valid_o) == 2, "M3b two entries cached");
    w0 = walk_reads;
    ld_ok(LA2 + 32'h1040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 32'h8400_0001, "M3b cpl3 read hit allowed on user-RO");
    ld_ok(LA2 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b1, 1'b0, 1'b1, 32'h8400_0001, "M3b cpl0 wp1 read hit allowed on user-RO");
    chk(walk_reads == w0, "M3b read hits do not walk");
    // cpl3 write -> #PF P|W|U = 7 on the HIT (no walker).
    ld_pf(LA2 + 32'h1040, 1'b1, 32'h3333_3333, 2'd3, 1'b0, 1'b0, 1'b1, 5'd7, LA2 + 32'h1040, "M3b cpl3 write to user-RO hit faults P|W|U");
    chk(walk_reads == w0, "M3b hit permission fault did not walk");
    chk(popcount16(tlb_valid_o) == 2, "M3b hit permission fault kept entries");
    chk(tlb_pend_valid_o === 1'b0, "M3b hit permission fault created no pending");
    chk(rd32(32'h0004_1040) === 32'h8400_0001, "M3b faulted write changed no memory");
    // cpl0 wp1 write -> #PF P|W = 3 on the HIT.
    ld_pf(LA2 + 32'h1040, 1'b1, 32'h3333_3333, 2'd0, 1'b1, 1'b0, 1'b1, 5'd3, LA2 + 32'h1040, "M3b cpl0 wp1 write to RO hit faults P|W");
    chk(walk_reads == w0, "M3b WP hit fault did not walk");
    chk(popcount16(tlb_valid_o) == 2 && tlb_pend_valid_o === 1'b0, "M3b WP hit fault kept entries, no pending");
    chk(rd32(32'h0004_1040) === 32'h8400_0001, "M3b faulted WP write changed no memory");
    // cpl0 wp0 write -> allowed (write buffer, commit commits).
    ld_ok(LA2 + 32'h1040, 1'b1, 32'h4444_4444, 2'd0, 1'b0, 1'b0, 1'b1, 32'd0, "M3b cpl0 wp0 write to RO page allowed");
    chk(rd32(32'h0004_1040) === 32'h4444_4444, "M3b cpl0 wp0 write committed");
    chk(walk_reads == w0 && popcount16(tlb_valid_o) == 2, "M3b still hit, entries intact");
    wr32(32'h0004_1040, 32'h8400_0001);

    // (c) supervisor RW page idx2: eff rw=1, us=0
    ld_raw(LA2 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0002, "M3c walk cpl0 supervisor-RW page ok");
    do_commit(1'b1, mc);
    chk(popcount16(tlb_valid_o) == 3, "M3c third entry cached");
    w0 = walk_reads;
    ld_ok(LA2 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'h8400_0002, "M3c cpl0 read hit");
    ld_pf(LA2 + 32'h2040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 5'd5, LA2 + 32'h2040, "M3c cpl3 read hit on supervisor page faults P|U");
    chk(walk_reads == w0, "M3c cpl3 read hit did not walk");
    chk(popcount16(tlb_valid_o) == 3 && tlb_pend_valid_o === 1'b0, "M3c entries kept after cpl3 read fault");
    ld_pf(LA2 + 32'h2040, 1'b1, 32'h5555_5555, 2'd3, 1'b0, 1'b0, 1'b1, 5'd7, LA2 + 32'h2040, "M3c cpl3 write hit on supervisor page faults P|W|U");
    chk(walk_reads == w0 && popcount16(tlb_valid_o) == 3, "M3c cpl3 write hit fault did not walk, entries kept");
    chk(rd32(32'h0004_2040) === 32'h8400_0002, "M3c faulted user write changed no memory");
    // cpl0 wp1 write allowed: rw=1.
    ld_ok(LA2 + 32'h2100, 1'b1, 32'h6666_6666, 2'd0, 1'b1, 1'b0, 1'b1, 32'd0, "M3c cpl0 wp1 write hit allowed on supervisor-RW");
    chk(rd32(32'h0004_2100) === 32'h6666_6666 && walk_reads == w0, "M3c supervisor write committed via hit");
    wr32(32'h0004_2100, 32'hA400_0002);

    // (d) supervisor RO page idx3: eff rw=0, us=0
    ld_raw(LA2 + 32'h3040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0003, "M3d walk cpl0 supervisor-RO page ok");
    do_commit(1'b1, mc);
    chk(popcount16(tlb_valid_o) == 4, "M3d fourth entry cached");
    w0 = walk_reads;
    // cpl0 wp0 write -> allowed on hit.
    ld_ok(LA2 + 32'h3100, 1'b1, 32'h7777_7777, 2'd0, 1'b0, 1'b0, 1'b1, 32'd0, "M3d cpl0 wp0 write to supervisor-RO hit allowed");
    chk(rd32(32'h0004_3100) === 32'h7777_7777 && walk_reads == w0, "M3d cpl0 wp0 write committed via hit");
    wr32(32'h0004_3100, 32'hA400_0003);
    // cpl0 wp1 write -> #PF P|W = 3 on hit.
    ld_pf(LA2 + 32'h3040, 1'b1, 32'h8888_8888, 2'd0, 1'b1, 1'b0, 1'b1, 5'd3, LA2 + 32'h3040, "M3d cpl0 wp1 write hit on supervisor-RO faults P|W");
    chk(rd32(32'h0004_3040) === 32'h8400_0003 && walk_reads == w0, "M3d WP hit fault: no walk, no memory change");
    chk(popcount16(tlb_valid_o) == 4 && tlb_pend_valid_o === 1'b0, "M3d WP hit fault kept entries");
    // cpl0 wp1 read -> allowed on hit.
    ld_ok(LA2 + 32'h3040, 1'b0, 32'd0, 2'd0, 1'b1, 1'b0, 1'b1, 32'h8400_0003, "M3d cpl0 wp1 read hit allowed");
    // cpl3 read -> #PF P|U = 5 on hit.
    ld_pf(LA2 + 32'h3040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 5'd5, LA2 + 32'h3040, "M3d cpl3 read hit on supervisor-RO faults P|U");
    // cpl3 write -> #PF P|W|U = 7 on hit.
    ld_pf(LA2 + 32'h3040, 1'b1, 32'h8888_8888, 2'd3, 1'b0, 1'b0, 1'b1, 5'd7, LA2 + 32'h3040, "M3d cpl3 write hit on supervisor-RO faults P|W|U");
    chk(walk_reads == w0 && popcount16(tlb_valid_o) == 4 && tlb_pend_valid_o === 1'b0, "M3d faulting hits never walked or altered TLB");
    chk(rd32(32'h0004_3040) === 32'h8400_0003, "M3d no faulted write reached memory");

    // (e) effective RW/US are (PDE & PTE) captured at walk time.
    // Fresh VPN idx8 (0x00808000), not yet cached. Make PDE[2] supervisor RO.
    wr32(PD_PHYS + 4*2, 32'h0001_3001);
    ld_raw(LA2 + 32'h8040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0008, "M3e walk with RW=0 US=0 PDE and RW=1 US=1 PTE");
    do_commit(1'b1, mc);
    chk(popcount16(tlb_valid_o) == 5, "M3e idx8 cached");
    // Restore the PDE in memory (as if OS fixed it) WITHOUT invalidating: the
    // cached entry must keep the restrictive effective bits.
    wr32(PD_PHYS + 4*2, 32'h0001_3007);
    w0 = walk_reads;
    ld_pf(LA2 + 32'h8040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 5'd5, LA2 + 32'h8040, "M3e cpl3 read hit uses cached us=0 even after PDE restored");
    ld_pf(LA2 + 32'h8040, 1'b1, 32'h9999_9999, 2'd0, 1'b1, 1'b0, 1'b1, 5'd3, LA2 + 32'h8040, "M3e cpl0 wp1 write hit uses cached rw=0 even after PDE restored");
    chk(walk_reads == w0, "M3e cached-effective-bit faults did not walk");
    chk(popcount16(tlb_valid_o) == 5 && tlb_pend_valid_o === 1'b0, "M3e entries intact");
    // Invalidate idx8 and rewalk: now PDE grants RW/US, so no fault and the
    // newly cached entry is permissive on hits.
    do_invlpg(20'h00808);
    ld_ok(LA2 + 32'h8040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b0, 32'h8400_0008, "M3e after INVLPG cpl3 read walks and succeeds");
    chk(walk_reads == w0 + 2, "M3e rewalk after INVLPG");
    chk(tlb_pend_valid_o === 1'b1, "M3e pending after rewalk");
    do_commit(1'b1, mc);
    w0 = walk_reads;
    ld_ok(LA2 + 32'h8040, 1'b1, 32'hAAAA_AAAA, 2'd3, 1'b0, 1'b0, 1'b1, 32'd0, "M3e cpl3 write hit allowed on refreshed entry");
    chk(rd32(32'h0004_8040) === 32'hAAAA_AAAA && walk_reads == w0, "M3e refreshed entry write committed via hit");
    wr32(32'h0004_8040, 32'h8400_0008);

    // ======================= M4: failing walks / abort / failed commit =======================
    $display("-- M4 faulting walks, abort, failed commit never install --");
    do_flush;
    chk(tlb_valid_o === 16'h0000, "M4 clean");
    // Non-present PTE, cpl0 read: #PF P=0.
    w0 = walk_reads;
    ld_pf(LA2 + 32'h5040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b0, 5'd0, LA2 + 32'h5040, "M4 non-present PTE cpl0 read");
    chk(tlb_pend_valid_o === 1'b0, "M4 non-present PTE: no pending");
    chk(tlb_valid_o === 16'h0000, "M4 non-present PTE: not installed");
    chk(walk_reads == w0 + 2, "M4 non-present PTE walked");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M4 commit after fault installs nothing");
    // Non-present PTE with low flag bits set (P=0), cpl3 write: #PF P|W|U = 6.
    ld_pf(LA2 + 32'h6040, 1'b1, 32'h1234_5678, 2'd3, 1'b0, 1'b0, 1'b1, 5'd6, LA2 + 32'h6040, "M4 non-present-flag PTE cpl3 write");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 non-present-flag PTE installs nothing");
    // Non-present PDE at cpl3 read: #PF P|U = 4, only PDE read.
    w0 = walk_reads;
    ld_pf(32'h0100_0040, 1'b0, 32'd0, 2'd3, 1'b0, 1'b0, 1'b1, 5'd4, 32'h0100_0040, "M4 non-present PDE cpl3 read");
    chk(walk_reads == w0 + 1, "M4 non-present PDE stops after PDE read");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 non-present PDE installs nothing");
    // Non-present PDE at cpl0 write wp1: #PF P|W = 2.
    ld_pf(32'h0140_0080, 1'b1, 32'h1, 2'd0, 1'b1, 1'b0, 1'b1, 5'd2, 32'h0140_0080, "M4 non-present PDE cpl0 wp1 write");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 non-present PDE write installs nothing");
    // PTE with reserved bit7 set: #PF P|RSVD = 9 (cpl0 read and cpl3 write).
    w0 = walk_reads;
    ld_pf(LA2 + 32'h4040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 5'd9, LA2 + 32'h4040, "M4 PTE bit7 cpl0 read -> P|RSVD");
    chk(walk_reads == w0 + 2, "M4 PTE bit7 walked");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 PTE bit7 installs nothing");
    // cpl3 write on PTE bit7: ec = {0,0,1,1,0}=12 | 9 = 13.
    ld_pf(LA2 + 32'h4040, 1'b1, 32'h5555_5555, 2'd3, 1'b0, 1'b0, 1'b1, 5'd15, LA2 + 32'h4040, "M4 PTE bit7 cpl3 write -> P|W|U|RSVD = 15");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 PTE bit7 write installs nothing");
    // PDE with PS bit7 set and P=1: #PF P|RSVD = 9, only PDE read.
    wr32(PD_PHYS + 4*3, 32'h0001_4087);
    w0 = walk_reads;
    ld_pf(32'h00C0_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 5'd9, 32'h00C0_0040, "M4 PDE PS present -> P|RSVD");
    chk(walk_reads == w0 + 1, "M4 PDE PS fault stops after PDE read");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 PDE PS installs nothing");
    wr32(PD_PHYS + 4*3, 32'h0001_4007);
    // Bus error on PTE read: ld_err_o=1, no #PF, no pending, no install.
    inject_rd_err = 1'b1; inject_addr = PT2_PHYS[19:0] + 20'd8;
    ld_raw(LA2 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(buserr === 1'b1 && pf === 1'b0, "M4 PTE bus error reported as bus error, not #PF");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 PTE bus error installs nothing");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M4 commit after bus error installs nothing");
    inject_rd_err = 1'b0;
    // Bus error on PDE read.
    inject_rd_err = 1'b1; inject_addr = PD_PHYS[19:0] + 20'd8;
    w0 = walk_reads;
    ld_raw(LA2 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(buserr === 1'b1 && pf === 1'b0, "M4 PDE bus error reported");
    chk(walk_reads == w0 + 1, "M4 PDE bus error stops after PDE read");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M4 PDE bus error installs nothing");
    inject_rd_err = 1'b0;
    do_commit(1'b1, mc);

    // Successful walk then abort: candidate discarded, nothing installed.
    ld_raw(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0000, "M4 walk before abort ok");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M4 pending after walk, not installed");
    do_abort;
    chk(tlb_pend_valid_o === 1'b0, "M4 abort clears pending");
    chk(tlb_valid_o === 16'h0000, "M4 abort installs nothing");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M4 commit after abort installs nothing");
    w0 = walk_reads;
    // Pending persists until the commit boundary, then installs.
    ld_raw(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0000 && walk_reads == w0 + 2, "M4 re-walk after abort");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M4 pending again");
    idle(4);
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M4 pending waits for commit boundary");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M4 commit installs pending");
    // Now a faulting attempt on another VPN must not alter the cached entry.
    w0 = walk_reads;
    ld_pf(LA2 + 32'h5040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 5'd0, LA2 + 32'h5040, "M4 fault with existing cached entry");
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M4 fault left old entry intact, nothing new");
    chk(walk_reads == w0 + 2, "M4 fault walked its own (failing) translation");
    w0 = walk_reads;
    ld_ok(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'h8400_0000, "M4 old cached entry still hits after fault");
    chk(walk_reads == w0, "M4 old entry hit after fault (no walk)");

    // Failed commit (write bus error during commit): pending discarded, old
    // entries unchanged, no new entry installed, memory unchanged.
    do_flush;
    ld_ok(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'h8400_0000, "M4 prep cache idx0");
    chk(tlb_valid_o === 16'h0001, "M4 prep cache idx0 valid");
    // Walked write to idx2 offset 0x100 (phys 0x42100), buffered, not committed.
    ld_raw(LA2 + 32'h2100, 1'b1, 32'h5555_AAAA, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0, "M4 buffered write accepted");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0001, "M4 idx2 pending, not installed");
    inject_wr_err = 1'b1;
    do_commit(1'b1, mc);
    chk(mc === 1'b1, "M4 commit reports machine check on write bus error");
    chk(tlb_pend_valid_o === 1'b0, "M4 failed commit clears pending");
    chk(tlb_valid_o === 16'h0001, "M4 failed commit installs nothing; old entry intact");
    chk(rd32(32'h0004_2100) === 32'hA400_0002, "M4 failed write changed no memory");
    inject_wr_err = 1'b0;
    // The old entry still hits; idx2 was never installed so it walks.
    w0 = walk_reads;
    ld_ok(LA2 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'h8400_0000, "M4 old entry hits after failed commit");
    chk(walk_reads == w0, "M4 old entry hit does not walk");
    ld_ok(LA2 + 32'h2100, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hA400_0002, "M4 idx2 walks (was not installed)");
    chk(walk_reads == w0 + 2, "M4 idx2 walks after failed commit");
    chk(popcount16(tlb_valid_o) == 2, "M4 idx2 now installed by successful commit");

    // ======================= M5: fetch channel =======================
    $display("-- M5 fetch channel: walk/hit/stale/INVLPG/permission --");
    do_flush;
    chk(tlb_valid_o === 16'h0000, "M5 clean");
    w0 = walk_reads;
    f_raw(LAF + 32'h40, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fmc === 1'b0, "M5 first fetch ok");
    chk(fdata[7:0] === 8'h10 && fdata[15:8] === 8'h11 && fdata[127:120] === 8'h1F, "M5 first fetch line data from phys 0x30040");
    chk(walk_reads == w0 + 2, "M5 fetch miss walks");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M5 fetch walk pending, not installed");
    idle(3);
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M5 fetch pending waits for commit");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M5 fetch commit installs VPN 0x00400");
    w0 = walk_reads;
    f_raw(LAF + 32'h40, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fmc === 1'b0 && fdata[7:0] === 8'h10 && fdata[127:120] === 8'h1F, "M5 fetch hit data");
    chk(walk_reads == w0 && tlb_pend_valid_o === 1'b0, "M5 fetch hit does not walk, no pending");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M5 commit after fetch hit: nothing new");
    // User fetch on US=1 page hits.
    f_raw(LAF + 32'h40, 2'd3, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fdata[7:0] === 8'h10 && walk_reads == w0, "M5 cpl3 fetch hit on user page");
    do_commit(1'b1, mc);
    // Remap PT1[0] to phys 0x39000 without INVLPG: stale line from 0x38000.
    wr32(PT1_PHYS + 4*0, 32'h0003_9007);
    f_raw(LAF + 32'h40, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fmc === 1'b0 && fdata[7:0] === 8'h10 && fdata[15:8] === 8'h11, "M5 fetch stale line after PTE update without INVLPG");
    chk(walk_reads == w0, "M5 stale fetch hit does not walk");
    do_commit(1'b1, mc);
    // INVLPG VPN 0x00400: next fetch walks and fetches from the new page.
    do_invlpg(20'h00400);
    chk(tlb_valid_o === 16'h0000, "M5 INVLPG clears fetch VPN");
    f_raw(LAF + 32'h40, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fmc === 1'b0, "M5 fetch after INVLPG ok");
    chk(fdata[7:0] === 8'hA0 && fdata[15:8] === 8'hA1 && fdata[127:120] === 8'hAF, "M5 fetch after INVLPG sees new physical line");
    chk(walk_reads == w0 + 2 && tlb_pend_valid_o === 1'b1, "M5 fetch after INVLPG walks and pends");
    do_commit(1'b1, mc);
    // First fill used slot 0; INVLPG does not rewind the pointer, so the
    // refilled fetch translation lands in slot 1.
    chk(tlb_valid_o === 16'h0002, "M5 new fetch mapping installed (slot 1)");
    // Restore PT1[0] and invalidate.
    wr32(PT1_PHYS + 4*0, 32'h0003_8007);
    do_invlpg(20'h00400);
    w0 = walk_reads;
    // Supervisor-only fetch page 0x00401000 (VPN 0x00401): cpl3 fetch ->
    // #PF with P=1, U/S=1 and the fetch (I/D) bit 4 set = 16+4+1 = 21.
    f_raw(LAF + 32'h1040, 2'd3, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b1 && ferr === 5'd21 && fcr2 === LAF + 32'h1040, "M5 cpl3 fetch on supervisor page -> #PF P|U|ID = 21");
    chk(walk_reads == w0 + 2, "M5 faulting fetch walks");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M5 faulting fetch installs nothing");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M5 commit after fetch fault installs nothing");
    // cpl0 fetch: walks, succeeds, installs.
    f_raw(LAF + 32'h1040, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b0 && fmc === 1'b0 && fdata[7:0] === 8'h50 && fdata[127:120] === 8'h5F, "M5 cpl0 fetch supervisor page ok");
    chk(walk_reads == w0 + 4 && tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M5 supervisor fetch walked and pended");
    do_commit(1'b1, mc);
    // Slot 1 was cleared by the INVLPG above; the pointer is at 2 now.
    chk(tlb_valid_o === 16'h0004 && tlb_pend_valid_o === 1'b0, "M5 supervisor fetch entry installed (slot 2)");
    w0 = walk_reads;
    // cpl3 fetch on the now-cached supervisor page: hit + permission #PF.
    f_raw(LAF + 32'h1040, 2'd3, pf, ferr, fcr2, fdata, fmc);
    chk(pf === 1'b1 && ferr === 5'd21 && fcr2 === LAF + 32'h1040, "M5 cpl3 fetch hit on supervisor page -> #PF P|U|ID = 21");
    chk(walk_reads == w0, "M5 permission-failing fetch hit did not walk");
    chk(tlb_valid_o === 16'h0004 && tlb_pend_valid_o === 1'b0, "M5 fetch hit fault kept entry, no pending");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0004, "M5 commit after fetch hit fault keeps entry");
    // cpl0 fetch with WP=1: read access unaffected by WP.
    f_raw(LAF + 32'h1040, 2'd0, pf, ferr, fcr2, fdata, fmc);
    cr0_wp_i = 1'b0;
    chk(pf === 1'b0 && fdata[7:0] === 8'h50 && walk_reads == w0, "M5 cpl0 fetch hit ok");
    do_commit(1'b1, mc);
    // Fetch line bus error after a successful walk: S2-v2 reports it via
    // f_done_o + f_line_err_o (the core raises #MC when the line is consumed
    // and aborts); f_mc_o stays 0 for this data-phase error.
    do_flush;
    inject_imem_err = 1'b1;
    f_raw(LAF + 32'h40, 2'd0, pf, ferr, fcr2, fdata, fmc);
    chk(fmc === 1'b0 && f_line_err_o === 1'b1 && pf === 1'b0, "M5 fetch line bus error flagged via f_line_err_o");
    chk(tlb_pend_valid_o === 1'b1, "M5 walker candidate exists before core abort on fetch #MC");
    chk(tlb_valid_o === 16'h0000, "M5 fetch bus error did not install");
    do_abort;
    inject_imem_err = 1'b0;
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M5 abort after fetch bus error discards pending");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M5 commit after abort installs nothing");

    // ======================= M6: probe channel =======================
    $display("-- M6 probe channel: hit/miss/permission/crossing --");
    do_flush;
    w0 = walk_reads;
    p_raw(LA2 + 32'h40, 1'b0, 3'd4, 2'd0, 1'b0, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b0 && p_mc === 1'b0, "M6 probe read ok");
    chk(walk_reads == w0 + 2 && tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0000, "M6 probe miss walked and pended");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M6 probe entry installed");
    w0 = walk_reads;
    p_raw(LA2 + 32'h40, 1'b0, 3'd4, 2'd0, 1'b0, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b0 && p_mc === 1'b0 && walk_reads == w0 && tlb_pend_valid_o === 1'b0, "M6 probe hit does not walk, no pending");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001, "M6 commit after probe hit unchanged");
    // Probe write on user-RO page (idx1, miss) at cpl3: #PF P|W|U = 7.
    p_raw(LA2 + 32'h1040, 1'b1, 3'd4, 2'd3, 1'b0, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b1 && p_err === 5'd7 && p_cr2 === LA2 + 32'h1040, "M6 cpl3 probe write on user-RO -> #PF P|W|U");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0001, "M6 faulting probe installs nothing, keeps old entry");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001, "M6 commit after probe fault unchanged");
    // Probe write on supervisor-RO page (idx3) at cpl0 wp1: #PF P|W = 3.
    w0 = walk_reads;
    p_raw(LA2 + 32'h3040, 1'b1, 3'd4, 2'd0, 1'b1, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b1 && p_err === 5'd3 && p_cr2 === LA2 + 32'h3040, "M6 cpl0 wp1 probe write on supervisor-RO -> #PF P|W");
    chk(walk_reads == w0 + 2 && tlb_pend_valid_o === 1'b0, "M6 probe wp1 write walked and faulted, no pending");
    do_commit(1'b1, mc);
    // Probe on non-present page: #PF P=0 (cpl0 read), nothing installed.
    p_raw(LA2 + 32'h5040, 1'b0, 3'd4, 2'd0, 1'b0, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b1 && p_err === 5'd0 && p_cr2 === LA2 + 32'h5040, "M6 probe non-present -> #PF P=0");
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0001, "M6 non-present probe installs nothing");
    do_commit(1'b1, mc);
    // Crossing probe with both pages resident (idx0 cached already; cache idx1 via a read).
    ld_ok(LA2 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'h8400_0001, "M6 cache idx1 via read");
    chk(popcount16(tlb_valid_o) == 2, "M6 idx0 and idx1 cached");
    w0 = walk_reads;
    // prb_nb_i is 3 bits (max 7): offset 0xFFA + 7 = 0x1001 crosses the page.
    p_raw(LA2 + 32'h0FFA, 1'b0, 3'd7, 2'd0, 1'b0, p_pf, p_err, p_cr2, p_mc);
    chk(p_pf === 1'b0 && p_mc === 1'b0, "M6 crossing probe read ok");
    chk(walk_reads == w0, "M6 crossing probe both pages hit (no walk)");
    chk(tlb_pend_valid_o === 1'b0 && popcount16(tlb_valid_o) == 2, "M6 crossing probe hit: no pending, entries same");
    do_commit(1'b1, mc);
    // Crossing probe where the first page misses (walks) and the second page
    // is non-present: #PF on second page, first page candidate must be
    // discarded by the core's abort.
    do_flush;
    w0 = walk_reads;
    p_raw(LA2 + 32'h08FFA, 1'b0, 3'd7, 2'd0, 1'b0, p_pf, p_err, p_cr2, p_mc);
    // Wait: idx8 is at VPN 0x00808 -> LA2 + 0x8000; page at 0x00809 is idx9 (non-present).
    chk(p_pf === 1'b1 && p_err === 5'd0 && p_cr2 === LA2 + 32'h9000, "M6 crossing probe second page non-present -> #PF at second page base");
    chk(walk_reads == w0 + 4, "M6 crossing probe walked both pages (PDE+PTE each)");
    chk(tlb_pend_valid_o === 1'b1, "M6 first-page candidate pending until core abort");
    chk(tlb_valid_o === 16'h0000, "M6 nothing installed before abort/commit");
    do_abort;
    chk(tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M6 abort discards first-page candidate");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M6 commit after abort installs nothing");

    // ======================= M7: explicit pg / bypass at M_IDLE =======================
    $display("-- M7 S2-v2 explicit pg/bypass semantics preserved --");
    do_flush;
    w0 = walk_reads;
    // PG=0: direct physical read, no walk, no pending, no fill.
    cr0_pg_i = 1'b0;
    ld_raw(32'h0004_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'h8400_0000, "M7 pg=0 direct physical read");
    chk(walk_reads == w0 && tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M7 pg=0 no walk, no pending, no install");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M7 pg=0 commit installs nothing");
    // PG=0 write direct physical.
    cr0_pg_i = 1'b0;
    ld_raw(32'h0002_0080, 1'b1, 32'hCAFE_BABE, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && walk_reads == w0, "M7 pg=0 write accepted without walk");
    do_commit(1'b1, mc);
    chk(rd32(32'h0002_0080) === 32'hCAFE_BABE, "M7 pg=0 write committed to physical address");
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M7 pg=0 write installed nothing");
    wr32(32'h0002_0080, 32'hE000_0000);
    // PG=1 bypass=1: direct physical read, no walk, no fill.
    cr0_pg_i = 1'b1;
    w0 = walk_reads;
    ld_raw(32'h0004_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b1, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'h8400_0000, "M7 pg=1 bypass read direct physical");
    chk(walk_reads == w0 && tlb_pend_valid_o === 1'b0 && tlb_valid_o === 16'h0000, "M7 bypass: no walk, no pending, no install");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000, "M7 bypass commit installs nothing");
    // PG=1 bypass=1 write direct physical.
    ld_raw(32'h0004_0080, 1'b1, 32'h1234_5678, 2'd0, 1'b0, 1'b1, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && walk_reads == w0, "M7 bypass write accepted without walk");
    do_commit(1'b1, mc);
    chk(rd32(32'h0004_0080) === 32'h1234_5678, "M7 bypass write committed to physical address");
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M7 bypass write installed nothing");
    wr32(32'h0004_0080, 32'h9400_0000);
    // First paged non-bypass request after enabling PG is translated (not a
    // stale raw physical access): linear 0x40000040 -> phys 0x20040, while
    // raw phys 0x40000040 does not exist / differs.
    cr0_pg_i = 1'b1;
    ld_raw(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && buserr === 1'b0 && rd === 32'hD000_0000, "M7 first paged request after PG=1 is translated");
    chk(walk_reads == w0 + 2 && tlb_pend_valid_o === 1'b1, "M7 first paged request walked and pended");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001, "M7 installed after commit");
    // Quick PG toggle: pg=0 direct then immediately pg=1 translated.
    do_flush;
    cr0_pg_i = 1'b0;
    ld_raw(32'h0004_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'h8400_0000 && tlb_valid_o === 16'h0000, "M7 pg=0 direct after toggle");
    w0 = walk_reads;
    cr0_pg_i = 1'b1;
    ld_raw(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'hD000_0000 && walk_reads == w0 + 2, "M7 pg=1 immediately translated after toggle");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001, "M7 installed after toggle");
    // bypass request while an entry exists: served directly, entry untouched.
    w0 = walk_reads;
    ld_raw(32'h0002_0040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b1, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'hD000_0000 && walk_reads == w0, "M7 bypass with resident TLB entry is direct");
    chk(tlb_valid_o === 16'h0001 && tlb_pend_valid_o === 1'b0, "M7 bypass leaves TLB and pending untouched");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0001, "M7 commit after bypass keeps old entry");

    // ======================= M8: full flush semantics =======================
    $display("-- M8 full flush (CR3 same-value write model) --");
    ld_ok(LA0 + 32'h1040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0001, "M8 cache second VPN");
    chk(popcount16(tlb_valid_o) == 2, "M8 two entries cached");
    do_flush;
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M8 flush clears all entries");
    w0 = walk_reads;
    ld_ok(LA0 + 32'h40, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0000, "M8 refill after flush walks and reads");
    chk(walk_reads == w0 + 2 && tlb_valid_o === 16'h0001, "M8 refill walks once and installs");
    // Flush with an uncommitted pending candidate: candidate discarded, and a
    // later commit cannot install the pre-flush translation.
    ld_raw(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, rd, pf, perr, cr2, buserr);
    chk(pf === 1'b0 && rd === 32'hD000_0002, "M8 pending walk ok");
    chk(tlb_pend_valid_o === 1'b1 && tlb_valid_o === 16'h0001, "M8 pending present, old entry retained");
    do_flush;
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M8 flush also discards pending candidate");
    do_commit(1'b1, mc);
    chk(tlb_valid_o === 16'h0000 && tlb_pend_valid_o === 1'b0, "M8 commit after flush installs nothing");
    w0 = walk_reads;
    ld_ok(LA0 + 32'h2040, 1'b0, 32'd0, 2'd0, 1'b0, 1'b0, 1'b1, 32'hD000_0002, "M8 pre-flush pending was not installed (miss walks)");
    chk(walk_reads == w0 + 2 && tlb_valid_o === 16'h0001, "M8 rewalk after discarded candidate");

    // ======================= done =======================
    $display("== tb_xianli32_s3a1_mmu: done checks=%0d errors=%0d ==", checks, errors);
    if (errors != 0) begin
      $display("S3A1 MMU DIRECTED FAIL");
      $fatal(1, "mmu directed errors");
    end
    $display("S3A1 MMU DIRECTED PASS");
    $finish;
  end
endmodule
