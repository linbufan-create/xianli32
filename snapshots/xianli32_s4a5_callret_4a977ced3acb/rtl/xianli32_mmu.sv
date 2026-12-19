// xianli32_mmu.sv -- Batch 4B S3a-1: paging walker + 16-entry fully
// associative base TLB (xianli32_tlb), clean-room S3a-1 integration.
//
// One serial translation walker shared by:
//   * instruction fetch lines (128-bit physical read issued on imem_*)
//   * data read/write sub-requests from xianli32_mem (ld_* channel)
//   * INS destination write precheck probes (prb_* channel)
//
// Paging mode (CR0.PG=1, non-PAE 4KB two-level):
//   S3a-1: for every paged, non-bypass request the TLB is looked up first
//   (state M_TLB) using the latched request VPN. A hit returns the cached
//   PFN/RW/US candidate, but the permission bits are re-checked against the
//   current request (CPL, CR0.WP, write/read) exactly like the walker's final
//   check; a hit that fails this check raises #PF and changes no TLB state.
//   A miss walks: read PDE (physical, bypass=1) -> P / PS checks -> read PTE
//   (physical, bypass=1) -> P / bit7 / permission checks -> physical address.
//   A successful walk records a PENDING candidate; the TLB entry is installed
//   only when the core pulses tlb_commit_i at the architectural commit
//   boundary (instruction commit / completed REP iteration / event delivery).
//   abort_i or a failed commit discards the pending candidate, so faulting or
//   abandoned attempts never install a new entry and never alter old entries.
//   A/D bits are never modified and never tested. The only physical bypasses
//   are the walker PDE/PTE reads and the final physical memory access itself
//   (all issued with bypass=1 on this MMU's sole bus master ports).
//
// All data writes are staged in an in-order byte-lane write buffer. Reads
// forward from the newest matching buffered lane. Buffered writes become
// architecturally visible on the physical bus only when the core issues a
// commit (end of instruction / completed REP iteration / event delivery).
// abort_i discards every buffered write (precise fault rollback).
//
// ASCII only.

module xianli32_mmu
  import xianli32_pkg::*;
(
  input  logic                 clk_i,
  input  logic                 rst_ni,
  // Paging control state (architectural, owned by the core)
  input  logic                 cr0_pg_i,
  input  logic                 cr0_wp_i,
  input  logic [31:0]          cr3_i,
  input  logic [1:0]           cpl_i,
  // Instruction fetch line channel (16-byte aligned linear line address)
  input  logic                 f_req_i,
  input  logic [31:0]          f_la_i,
  output logic                 f_done_o,
  output logic                 f_pf_o,
  output logic                 f_mc_o,
  output logic [4:0]           f_err_o,
  output logic [31:0]          f_cr2_o,
  output logic                 f_line_err_o,
  output logic [127:0]         f_line_data_o,
  // Data channel from xianli32_mem
  input  logic                 ld_valid_i,
  input  logic                 ld_write_i,
  input  logic [1:0]           ld_size_i,
  input  logic [3:0]           ld_be_i,
  input  logic [31:0]          ld_addr_i,
  input  logic [31:0]          ld_wdata_i,
  input  logic [31:0]          ld_whi_i,
  input  logic                 ld_bypass_i,
  output logic                 ld_ready_o,
  output logic                 ld_rsp_valid_o,
  output logic [31:0]          ld_rdata_o,
  output logic                 ld_err_o,
  // Page-fault notification for the data/probe/IRET/INTR channels. For an
  // ld-channel fault ld_rsp_valid_o also pulses (with ld_err_o=0) so that the
  // memory engine is released; the core must take the pf_o path, never the
  // ld_err_o path.
  output logic                 pf_o,
  output logic [4:0]           pf_err_o,
  output logic [31:0]          pf_cr2_o,
  // INS precheck probe channel
  input  logic                 prb_req_i,
  input  logic                 prb_wr_i,
  input  logic [31:0]          prb_la_i,
  input  logic [2:0]           prb_nb_i,
  output logic                 prb_done_o,
  output logic                 prb_pf_o,
  output logic                 prb_mc_o,
  output logic [4:0]           prb_err_o,
  output logic [31:0]          prb_cr2_o,
  // Commit / abort
  input  logic                 commit_i,
  output logic                 commit_done_o,
  output logic                 commit_mc_o,
  input  logic                 abort_i,
  // S3a-1 TLB control from the core and non-architectural observability.
  input  logic                 tlb_commit_i,      // install pending at commit boundary
  input  logic                 tlb_flush_all_i,   // CR3 legal write / CR0 PG-PE switch
  input  logic                 tlb_invlpg_i,      // selective invalidation (INVLPG)
  input  logic [19:0]          tlb_invlpg_vpn_i,
  output logic [15:0]          tlb_valid_o,
  output logic                 tlb_pend_valid_o,
  // Physical memory buses (sole master)
  output xianli32_dmem_req_t   dmem_req_o,
  input  logic                 dmem_req_ready_i,
  input  xianli32_dmem_rsp_t   dmem_rsp_i,
  output xianli32_imem_req_t   imem_req_o,
  input  logic                 imem_req_ready_i,
  input  xianli32_imem_rsp_t   imem_rsp_i
);

  // 128 byte-lane entries. Worst legal single-instruction staged write volume:
  // ENTER L=31 pushes L+1=32 dwords; with a non-dword-aligned stack each dword
  // is split by u_mem into 4 byte writes = 128 entries. Count is 8 bits so the
  // full value 128 is representable; head/offset are 7-bit modulo BUF_N.
  localparam int BUF_N = 128;
  localparam int TLB_ENTRIES = 16;

  localparam logic [1:0] C_FETCH = 2'd0;
  localparam logic [1:0] C_LD    = 2'd1;
  localparam logic [1:0] C_PRB   = 2'd2;

  typedef enum logic [3:0] {
    M_IDLE     = 4'd0,
    M_PDE_REQ  = 4'd1,
    M_PDE_WAIT = 4'd2,
    M_PTE_REQ  = 4'd3,
    M_PTE_WAIT = 4'd4,
    M_EVAL     = 4'd5,
    M_MEM_REQ  = 4'd6,
    M_MEM_WAIT = 4'd7,
    M_WR_REQ   = 4'd8,
    M_WR_WAIT  = 4'd9,
    M_TLB      = 4'd10
  } mstate_e;
  mstate_e state_q;
  // S2: page-level protection uses the real CPL captured with each request.
  // A request is "user" only at CPL3 (cpl3_q); CPL0..2 are supervisor views
  // (this core only ever runs at CPL0 or CPL3). The same latched bit drives
  // both the U/S, R/W permission check and the U bit of the #PF error code.

  // Latched request context.
  logic [1:0]  ctx_q;
  logic [31:0] la_q;         // current linear address being translated
  logic        wr_q;
  logic        pg_q;
  logic        cpl3_q;
  logic [1:0]  size_q;
  logic [3:0]  be_q;
  logic [31:0] wdata_q, whi_q;
  logic [31:0] op_la_q;      // original operand address (probe crossing check)
  logic [2:0]  nb_q;
  logic        prb_stage_q;

  logic [31:0] pde_addr_q, pte_addr_q;
  logic [31:0] pde_q, pa_q;

  // Request-hold trackers (level requests are accepted once per assertion).
  logic f_seen_q, prb_seen_q, commit_seen_q;

  // Write buffer: circular FIFO, head_q oldest, count_q entries.
  logic [31:0] buf_addr [0:BUF_N-1];   // bus address as translated (low bits kept)
  logic [1:0]  buf_size [0:BUF_N-1];
  logic [3:0]  buf_be   [0:BUF_N-1];
  logic        buf_is64 [0:BUF_N-1];
  logic [63:0] buf_data [0:BUF_N-1];   // natural lane positions, byte j = [8j+:8]
  logic [6:0]  buf_head_q;
  logic [7:0]  buf_count_q;

  logic [4:0] ec_base_c;
  assign ec_base_c = {(ctx_q == C_FETCH), 1'b0, cpl3_q, wr_q, 1'b0};

  // --------------------------------------------------------------------------
  // S3a-1 TLB and pending-candidate state.
  //   pend_*_q : candidate latched by the most recent successful walker
  //              translation of the current instruction/iteration. Cleared on
  //              reset, on abort_i, on a failed commit, or when installed.
  //   fill     : pending valid && tlb_commit_i && the commit completes
  //              successfully at this edge -> TLB write at this edge.
  //   lookup   : la_q[31:12] (settled whenever state_q == M_TLB).
  // --------------------------------------------------------------------------
  logic        tlb_pend_valid_q;
  logic [19:0] tlb_pend_vpn_q, tlb_pend_pfn_q;
  logic        tlb_pend_rw_q, tlb_pend_us_q;
  logic        tlb_hit_c, tlb_hit_rw_c, tlb_hit_us_c;
  logic [19:0] tlb_hit_pfn_c;
  logic        tlb_perm_ok_c;
  logic        tlb_fill_c;
  logic        commit_ok_c;
  logic [3:0]  tlb_repl_unused;

  // Commit-completion strobe (combinational, true only for the edge on which
  // the MMU finishes a commit successfully):
  //   * M_IDLE : commit accepted and there is nothing to drain;
  //   * M_WR_REQ / M_WR_WAIT : last buffered write acknowledged without error.
  // A pending TLB candidate is installed only on this strobe, so a buffered
  // write that ends in a bus error cannot leave a speculative entry behind:
  // wr_result_f() clears the candidate and commit_ok_c stays 0.
  always_comb begin
    commit_ok_c = 1'b0;
    if (state_q == M_IDLE)
      commit_ok_c = !abort_i && commit_i && !commit_seen_q && (buf_count_q == 8'd0);
    else if (state_q == M_WR_REQ)
      commit_ok_c = dmem_req_ready_i && dmem_rsp_i.valid && !dmem_rsp_i.err &&
                    (buf_count_q == 8'd1);
    else if (state_q == M_WR_WAIT)
      commit_ok_c = dmem_rsp_i.valid && !dmem_rsp_i.err && (buf_count_q == 8'd1);
  end
  assign tlb_fill_c = commit_ok_c && tlb_commit_i && tlb_pend_valid_q;
  assign tlb_pend_valid_o = tlb_pend_valid_q;

  // Permission re-check on a TLB hit: same rule as the walker's pte_result_f
  // ok test, using the cached (PDE.RW & PTE.RW) and
  // (PDE.US & PTE.US) bits against the CURRENT CPL, CR0.WP and access type.
  always_comb begin
    tlb_perm_ok_c = 1'b1;
    if (wr_q) begin
      if (cpl3_q) begin
        tlb_perm_ok_c = tlb_hit_rw_c && tlb_hit_us_c;
      end else if (cr0_wp_i) begin
        tlb_perm_ok_c = tlb_hit_rw_c;
      end
    end else if (cpl3_q) begin
      tlb_perm_ok_c = tlb_hit_us_c;
    end
  end

  xianli32_tlb #(.ENTRIES(TLB_ENTRIES)) u_tlb (
    .clk_i        (clk_i),
    .rst_ni       (rst_ni),
    .lookup_vpn_i (la_q[31:12]),
    .hit_o        (tlb_hit_c),
    .hit_pfn_o    (tlb_hit_pfn_c),
    .hit_rw_o     (tlb_hit_rw_c),
    .hit_us_o     (tlb_hit_us_c),
    .fill_i       (tlb_fill_c),
    .fill_vpn_i   (tlb_pend_vpn_q),
    .fill_pfn_i   (tlb_pend_pfn_q),
    .fill_rw_i    (tlb_pend_rw_q),
    .fill_us_i    (tlb_pend_us_q),
    .invlpg_i     (tlb_invlpg_i),
    .invlpg_vpn_i (tlb_invlpg_vpn_i),
    .flush_all_i  (tlb_flush_all_i),
    .valid_o      (tlb_valid_o),
    .repl_o       (tlb_repl_unused)
  );

  // Pack natural-positioned lanes back into the bus right-justified layout.
  function automatic [31:0] pack_be_f(input logic [63:0] d, input logic [3:0] be);
    logic [31:0] p;
    integer k;
    begin
      p = 32'd0;
      k = 0;
      for (int l = 0; l < 4; l++) begin
        if (be[l]) begin
          p[8*k +: 8] = d[8*l +: 8];
          k = k + 1;
        end
      end
      return p;
    end
  endfunction

  // --------------------------------------------------------------------------
  // Bus master outputs
  // --------------------------------------------------------------------------
  always_comb begin
    dmem_req_o = '0;
    imem_req_o = '0;
    case (state_q)
      M_PDE_REQ: begin
        dmem_req_o.valid  = 1'b1;
        dmem_req_o.write  = 1'b0;
        dmem_req_o.size   = 2'd2;
        dmem_req_o.be     = 4'hF;
        dmem_req_o.addr   = pde_addr_q;
        dmem_req_o.bypass = 1'b1;
      end
      M_PTE_REQ: begin
        dmem_req_o.valid  = 1'b1;
        dmem_req_o.write  = 1'b0;
        dmem_req_o.size   = 2'd2;
        dmem_req_o.be     = 4'hF;
        dmem_req_o.addr   = pte_addr_q;
        dmem_req_o.bypass = 1'b1;
      end
      M_MEM_REQ: begin
        if (ctx_q == C_FETCH) begin
          imem_req_o.valid  = 1'b1;
          imem_req_o.addr   = {pa_q[31:4], 4'b0000};
          imem_req_o.bypass = 1'b1;
        end else begin
          dmem_req_o.valid    = 1'b1;
          dmem_req_o.write    = 1'b0;
          dmem_req_o.size     = size_q;
          dmem_req_o.be       = be_q;
          dmem_req_o.addr     = pa_q;
          dmem_req_o.wdata    = 32'd0;
          dmem_req_o.wdata_hi = 32'd0;
          dmem_req_o.bypass   = 1'b1;
        end
      end
      M_WR_REQ: begin
        dmem_req_o.valid  = 1'b1;
        dmem_req_o.write  = 1'b1;
        dmem_req_o.bypass = 1'b1;
        dmem_req_o.addr   = buf_addr[buf_head_q];
        if (buf_is64[buf_head_q]) begin
          dmem_req_o.size     = 2'b11;
          dmem_req_o.be       = 4'b1111;
          dmem_req_o.wdata    = buf_data[buf_head_q][31:0];
          dmem_req_o.wdata_hi = buf_data[buf_head_q][63:32];
        end else begin
          dmem_req_o.size     = buf_size[buf_head_q];
          dmem_req_o.be       = buf_be[buf_head_q];
          dmem_req_o.wdata    = pack_be_f(buf_data[buf_head_q], buf_be[buf_head_q]);
          dmem_req_o.wdata_hi = 32'd0;
        end
      end
      default: ;
    endcase
  end

  assign ld_ready_o = (state_q == M_IDLE) && !abort_i && !commit_i && !f_req_i &&
                      !prb_req_i && !ld_rsp_valid_o && !pf_o && !prb_done_o && !f_done_o;
  // Linear (16-byte aligned) address of the fetch line most recently walked.

  // --------------------------------------------------------------------------
  // Response / result tasks (all nonblocking assignments to state/outputs)
  // --------------------------------------------------------------------------
  task automatic finish_pf_f(input logic [4:0] ec);
    begin
      case (ctx_q)
        C_FETCH: begin
          f_done_o <= 1'b1;
          f_pf_o   <= 1'b1;
          f_err_o  <= ec;
          f_cr2_o  <= la_q;
        end
        C_LD: begin
          pf_o           <= 1'b1;
          pf_err_o       <= ec;
          pf_cr2_o       <= la_q;
          ld_rsp_valid_o <= 1'b1;
          ld_err_o       <= 1'b0;
          ld_rdata_o     <= 32'd0;
        end
        default: begin
          prb_done_o <= 1'b1;
          prb_pf_o   <= 1'b1;
          prb_err_o  <= ec;
          prb_cr2_o  <= la_q;
        end
      endcase
      state_q <= M_IDLE;
    end
  endtask

  task automatic finish_busfail_f;
    begin
      case (ctx_q)
        C_FETCH: begin
          f_done_o <= 1'b1;
          f_mc_o   <= 1'b1;
        end
        C_LD: begin
          ld_rsp_valid_o <= 1'b1;
          ld_err_o       <= 1'b1;
          ld_rdata_o     <= 32'd0;
        end
        default: begin
          prb_done_o <= 1'b1;
          prb_mc_o   <= 1'b1;
        end
      endcase
      state_q <= M_IDLE;
    end
  endtask

  task automatic pde_result_f(input logic err, input logic [31:0] data);
    begin
      if (err) begin
        finish_busfail_f();
      end else if (!data[0]) begin
        finish_pf_f(ec_base_c | 5'b00000);
      end else if (data[7]) begin
        // P=1 present huge-page (PS) / reserved-bit fault: error code has
        // P=1 and RSVD=1 (priority over permissions).
        finish_pf_f(ec_base_c | 5'b01001);
      end else begin
        pde_q      <= data;
        pte_addr_q <= {data[31:12], la_q[21:12], 2'b00};
        state_q    <= M_PTE_REQ;
      end
    end
  endtask

  /* verilator lint_off UNUSEDSIGNAL */
  task automatic pte_result_f(input logic [31:0] data);
    logic ok;
    begin
      ok = 1'b1;
      if (wr_q) begin
        if (cpl3_q) begin
          // User write: both levels user-accessible and writable.
          ok = data[1] && pde_q[1] && data[2] && pde_q[2];
        end else if (cr0_wp_i) begin
          // Supervisor write with WP=1: both levels writable.
          ok = data[1] && pde_q[1];
        end
      end else if (cpl3_q) begin
        // User read/fetch: both levels user-accessible.
        ok = data[2] && pde_q[2];
      end
      if (!data[0]) begin
        finish_pf_f(ec_base_c | 5'b00000);
      end else if (data[7]) begin
        // P=1 present PTE with reserved bit7 set: P=1, RSVD=1.
        finish_pf_f(ec_base_c | 5'b01001);
      end else if (!ok) begin
        finish_pf_f(ec_base_c | 5'b00001);
      end else begin
        pa_q    <= {data[31:12], la_q[11:0]};
        // S3a-1: record the pending candidate only after every P/PS/RSVD and
        // permission check has passed. Installed later at the commit boundary.
        tlb_pend_valid_q <= 1'b1;
        tlb_pend_vpn_q   <= la_q[31:12];
        tlb_pend_pfn_q   <= data[31:12];
        tlb_pend_rw_q    <= data[1] && pde_q[1];
        tlb_pend_us_q    <= data[2] && pde_q[2];
        state_q <= M_EVAL;
      end
    end
  endtask

  /* verilator lint_on UNUSEDSIGNAL */
  task automatic push_write_f;
    logic [63:0] nat;
    integer k;
    logic [6:0] pos;
    begin
      if (buf_count_q >= 8'd128) begin
        // Buffer full: report an error to the requester and leave every entry,
        // the head pointer and the count untouched (no write, no wrap).
        ld_rsp_valid_o <= 1'b1;
        ld_err_o       <= 1'b1;
        ld_rdata_o     <= 32'd0;
        state_q        <= M_IDLE;
      end else begin
        nat = 64'd0;
        k = 0;
        if (size_q == 2'b11) begin
          nat = {whi_q, wdata_q};
        end else begin
          for (int l = 0; l < 4; l++) begin
            if (be_q[l]) begin
              nat[8*l +: 8] = wdata_q[8*k +: 8];
              k = k + 1;
            end
          end
        end
        pos = buf_head_q + buf_count_q[6:0];
        buf_addr[pos] <= pa_q;
        buf_size[pos] <= size_q;
        buf_be[pos]   <= be_q;
        buf_is64[pos] <= (size_q == 2'b11);
        buf_data[pos] <= nat;
        buf_count_q   <= buf_count_q + 8'd1;
        ld_rsp_valid_o <= 1'b1;
        ld_err_o       <= 1'b0;
        ld_rdata_o     <= 32'd0;
        state_q        <= M_IDLE;
      end
    end
  endtask

  task automatic deliver_ld_f(input logic err, input logic [31:0] bus_rdata);
    logic [31:0] res;
    logic [31:0] nat;
      logic [6:0]  idx;
    integer      kk;
    begin
      // The u_mem <-> MMU internal channel keeps the external bus convention:
      // read data is right-justified over the enabled byte lanes. Unpack the
      // bus dword into natural lane positions first, forward buffered bytes
      // per lane, then repack right-justified for u_mem.
      nat = 32'd0;
      kk  = 0;
      for (int l = 0; l < 4; l++) begin
        if (be_q[l]) begin
          nat[8*l +: 8] = bus_rdata[8*kk +: 8];
          kk = kk + 1;
        end
      end
      res = nat;
      if (!err && (size_q != 2'b11)) begin
        // Forward from the write buffer, oldest to newest (newest wins).
        for (int k = 0; k < BUF_N; k++) begin
          if (k < $unsigned(buf_count_q)) begin
            idx = buf_head_q + k[6:0];
            for (int l = 0; l < 4; l++) begin
              if (be_q[l]) begin
                if (buf_is64[idx]) begin
                  if ({buf_addr[idx][31:3], 1'b0} == pa_q[31:2])
                    res[8*l +: 8] = buf_data[idx][8*l +: 8];
                  else if ({buf_addr[idx][31:3], 1'b1} == pa_q[31:2])
                    res[8*l +: 8] = buf_data[idx][8*(4+l) +: 8];
                end else if ((buf_addr[idx][31:2] == pa_q[31:2]) && buf_be[idx][l]) begin
                  res[8*l +: 8] = buf_data[idx][8*l +: 8];
                end
              end
            end
          end
        end
      end
      ld_rsp_valid_o <= 1'b1;
      ld_err_o       <= err;
      ld_rdata_o     <= err ? 32'd0 : pack_be_f({32'd0, res}, be_q);
      state_q        <= M_IDLE;
    end
  endtask

  task automatic wr_result_f(input logic err);
    begin
      if (err) begin
        commit_done_o <= 1'b1;
        commit_mc_o   <= 1'b1;
        buf_count_q   <= 8'd0;
        buf_head_q    <= 7'd0;
        tlb_pend_valid_q <= 1'b0;
        state_q       <= M_IDLE;
      end else begin
        buf_head_q  <= buf_head_q + 7'd1;
        buf_count_q <= buf_count_q - 8'd1;
        if (buf_count_q == 8'd1) begin
          commit_done_o <= 1'b1;
          state_q       <= M_IDLE;
        end else begin
          state_q       <= M_WR_REQ;
        end
      end
    end
  endtask

  // S2-v2: paging enable and bypass are explicit inputs. They used to be read
  // from pg_q/byp_q, which M_IDLE updates with nonblocking assignments in the
  // same cycle it calls this task, so the walk decision used stale state.
  // S3a-1: a paged non-bypass request enters M_TLB for one cycle (lookup with
  // the latched request context); only a miss proceeds to the PDE walk.
  task automatic start_walk_f(input logic [31:0] wla, input logic pg_en,
                              input logic bypass);
    begin
      if (pg_en && !bypass) begin
        state_q    <= M_TLB;
      end else begin
        pa_q    <= wla;
        state_q <= M_EVAL;
      end
    end
  endtask

  // --------------------------------------------------------------------------
  // Main sequential machine
  // --------------------------------------------------------------------------
  logic _unused_ok;
  assign _unused_ok = &{1'b0, cr3_i[11:0], f_la_i[3:0], pde_q[31:3], pde_q[0], prb_wr_i,
                        tlb_repl_unused};
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q        <= M_IDLE;
      ctx_q          <= C_FETCH;
      la_q           <= 32'd0;
      wr_q           <= 1'b0;
      pg_q           <= 1'b0;
      cpl3_q         <= 1'b0;
      size_q         <= 2'd0;
      be_q           <= 4'd0;
      wdata_q        <= 32'd0;
      whi_q          <= 32'd0;
      op_la_q        <= 32'd0;
      nb_q           <= 3'd0;
      prb_stage_q    <= 1'b0;
      pde_addr_q     <= 32'd0;
      pte_addr_q     <= 32'd0;
      pde_q          <= 32'd0;
      pa_q           <= 32'd0;
      f_seen_q       <= 1'b0;
      prb_seen_q     <= 1'b0;
      commit_seen_q  <= 1'b0;
      buf_head_q     <= 7'd0;
      buf_count_q    <= 8'd0;
      f_done_o       <= 1'b0;
      f_pf_o         <= 1'b0;
      f_mc_o         <= 1'b0;
      f_err_o        <= 5'd0;
      f_cr2_o        <= 32'd0;
      f_line_err_o   <= 1'b0;
      f_line_data_o  <= 128'd0;
      ld_rsp_valid_o <= 1'b0;
      ld_rdata_o     <= 32'd0;
      ld_err_o       <= 1'b0;
      pf_o           <= 1'b0;
      pf_err_o       <= 5'd0;
      pf_cr2_o       <= 32'd0;
      prb_done_o     <= 1'b0;
      prb_pf_o       <= 1'b0;
      prb_mc_o       <= 1'b0;
      prb_err_o      <= 5'd0;
      prb_cr2_o      <= 32'd0;
      commit_done_o  <= 1'b0;
      commit_mc_o    <= 1'b0;
      tlb_pend_valid_q <= 1'b0;
      tlb_pend_vpn_q   <= 20'd0;
      tlb_pend_pfn_q   <= 20'd0;
      tlb_pend_rw_q    <= 1'b0;
      tlb_pend_us_q    <= 1'b0;
    end else begin
      // One-cycle response pulses.
      f_done_o       <= 1'b0;
      f_pf_o         <= 1'b0;
      f_mc_o         <= 1'b0;
      ld_rsp_valid_o <= 1'b0;
      pf_o           <= 1'b0;
      prb_done_o     <= 1'b0;
      prb_pf_o       <= 1'b0;
      prb_mc_o       <= 1'b0;
      commit_done_o  <= 1'b0;
      commit_mc_o    <= 1'b0;

      // Level-request trackers drop when the requester releases the level.
      if (!f_req_i)     f_seen_q      <= 1'b0;
      if (!prb_req_i)   prb_seen_q    <= 1'b0;
      if (!commit_i)    commit_seen_q <= 1'b0;

      case (state_q)
        M_IDLE: begin
          if (abort_i) begin
            buf_count_q <= 8'd0;
            buf_head_q  <= 7'd0;
          end else if (commit_i && !commit_seen_q) begin
            commit_seen_q <= 1'b1;
            if (buf_count_q == 8'd0) begin
              commit_done_o <= 1'b1;
            end else begin
              state_q <= M_WR_REQ;
            end
          end else if (f_req_i && !f_seen_q) begin
            f_seen_q    <= 1'b1;
            ctx_q       <= C_FETCH;
            la_q        <= {f_la_i[31:4], 4'b0000};
            op_la_q     <= {f_la_i[31:4], 4'b0000};
            wr_q        <= 1'b0;
            pg_q        <= cr0_pg_i;
            cpl3_q      <= (cpl_i == 2'd3);
            size_q      <= 2'b11;
            be_q        <= 4'b1111;
            wdata_q     <= 32'd0;
            whi_q       <= 32'd0;
            nb_q        <= 3'd0;
            prb_stage_q <= 1'b0;
            start_walk_f({f_la_i[31:4], 4'b0000}, cr0_pg_i, 1'b0);
          end else if (prb_req_i && !prb_seen_q) begin
            prb_seen_q  <= 1'b1;
            ctx_q       <= C_PRB;
            la_q        <= prb_la_i;
            op_la_q     <= prb_la_i;
            wr_q        <= prb_wr_i;
            pg_q        <= cr0_pg_i;
            cpl3_q      <= (cpl_i == 2'd3);
            size_q      <= 2'd0;
            be_q        <= 4'b0001;
            wdata_q     <= 32'd0;
            whi_q       <= 32'd0;
            nb_q        <= prb_nb_i;
            prb_stage_q <= 1'b0;
            start_walk_f(prb_la_i, cr0_pg_i, 1'b0);
          end else if (ld_valid_i && ld_ready_o) begin
            ctx_q       <= C_LD;
            la_q        <= ld_addr_i;
            op_la_q     <= ld_addr_i;
            wr_q        <= ld_write_i;
            pg_q        <= cr0_pg_i;
            cpl3_q      <= (cpl_i == 2'd3);
            size_q      <= ld_size_i;
            be_q        <= ld_be_i;
            wdata_q     <= ld_wdata_i;
            whi_q       <= ld_whi_i;
            nb_q        <= 3'd0;
            prb_stage_q <= 1'b0;
            start_walk_f(ld_addr_i, cr0_pg_i, ld_bypass_i);
          end
        end

        M_PDE_REQ: begin
          if (dmem_req_ready_i) begin
            if (dmem_rsp_i.valid) begin
              if (dmem_rsp_i.err) finish_busfail_f();
              else pde_result_f(1'b0, dmem_rsp_i.rdata);
            end else begin
              state_q <= M_PDE_WAIT;
            end
          end
        end
        M_PDE_WAIT: begin
          if (dmem_rsp_i.valid) begin
            if (dmem_rsp_i.err) finish_busfail_f();
            else pde_result_f(1'b0, dmem_rsp_i.rdata);
          end
        end

        M_PTE_REQ: begin
          if (dmem_req_ready_i) begin
            if (dmem_rsp_i.valid) begin
              if (dmem_rsp_i.err) finish_busfail_f();
              else pte_result_f(dmem_rsp_i.rdata);
            end else begin
              state_q <= M_PTE_WAIT;
            end
          end
        end
        M_PTE_WAIT: begin
          if (dmem_rsp_i.valid) begin
            if (dmem_rsp_i.err) finish_busfail_f();
            else pte_result_f(dmem_rsp_i.rdata);
          end
        end

        M_TLB: begin
          if (tlb_hit_c) begin
            if (!tlb_perm_ok_c) begin
              // Hit, but current CPL / CR0.WP / access type forbids it:
              // #PF(P=1, W/R, U/S) with the faulting linear address.
              finish_pf_f(ec_base_c | 5'b00001);
            end else begin
              pa_q    <= {tlb_hit_pfn_c, la_q[11:0]};
              state_q <= M_EVAL;
            end
          end else begin
            // Miss: start the two-level walk with the latched context.
            pde_addr_q <= {cr3_i[31:12], la_q[31:22], 2'b00};
            state_q    <= M_PDE_REQ;
          end
        end

        M_EVAL: begin
          case (ctx_q)
            C_FETCH: begin
              state_q <= M_MEM_REQ;
            end
            C_PRB: begin
              if (!prb_stage_q && pg_q &&
                  (({1'b0, op_la_q[11:0]} + {10'd0, nb_q}) > 13'h1000)) begin
                prb_stage_q <= 1'b1;
                la_q        <= {op_la_q[31:12] + 20'd1, 12'h000};
                // Second page of a crossing probe: same TLB lookup path.
                state_q     <= M_TLB;
              end else begin
                prb_done_o <= 1'b1;
                state_q    <= M_IDLE;
              end
            end
            default: begin // C_LD
              if (wr_q) begin
                push_write_f();
              end else begin
                state_q <= M_MEM_REQ;
              end
            end
          endcase
        end

        M_MEM_REQ: begin
          if (ctx_q == C_FETCH) begin
            if (imem_req_ready_i) begin
              if (imem_rsp_i.valid) begin
                f_done_o      <= 1'b1;
                f_line_err_o  <= imem_rsp_i.err;
                f_line_data_o <= imem_rsp_i.data;
                state_q       <= M_IDLE;
              end else begin
                state_q <= M_MEM_WAIT;
              end
            end
          end else begin
            if (dmem_req_ready_i) begin
              if (dmem_rsp_i.valid) deliver_ld_f(dmem_rsp_i.err, dmem_rsp_i.rdata);
              else state_q <= M_MEM_WAIT;
            end
          end
        end
        M_MEM_WAIT: begin
          if (ctx_q == C_FETCH) begin
            if (imem_rsp_i.valid) begin
              f_done_o      <= 1'b1;
              f_line_err_o  <= imem_rsp_i.err;
              f_line_data_o <= imem_rsp_i.data;
              state_q       <= M_IDLE;
            end
          end else begin
            if (dmem_rsp_i.valid) deliver_ld_f(dmem_rsp_i.err, dmem_rsp_i.rdata);
          end
        end

        M_WR_REQ: begin
          if (dmem_req_ready_i) begin
            if (dmem_rsp_i.valid) wr_result_f(dmem_rsp_i.err);
            else state_q <= M_WR_WAIT;
          end
        end
        M_WR_WAIT: begin
          if (dmem_rsp_i.valid) wr_result_f(dmem_rsp_i.err);
        end

        default: state_q <= M_IDLE;
      endcase

      // S3a-1 pending-candidate lifecycle (overrides any set above when an
      // abort coincides with a walker completion; fill implies a commit).
      // A full flush also discards any uncommitted candidate, so a stale
      // pre-flush translation can never be installed by a later commit.
      if (abort_i || tlb_flush_all_i) begin
        tlb_pend_valid_q <= 1'b0;
      end else if (tlb_fill_c) begin
        tlb_pend_valid_q <= 1'b0;
      end
    end
  end

endmodule : xianli32_mmu
