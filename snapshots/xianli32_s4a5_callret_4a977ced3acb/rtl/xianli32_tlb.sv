// xianli32_tlb.sv -- Batch 4B S3a-1: 16-entry fully-associative base TLB.
//
// Clean-room implementation from the public S3a-1 design contract:
//   * ENTRIES (default 16) fully-associative entries, each holding
//     valid, VPN[19:0], PFN[19:0], RW and US.
//   * Combinational lookup matched by VPN only. Permission bits (RW/US) are
//     returned alongside the PFN; the MMU re-checks them against the current
//     CPL, CR0.WP and access type on every hit. This module never decides
//     whether an access is allowed.
//   * fill_i (one-cycle pulse) installs a translation:
//       - if a valid entry already holds the same VPN, it is updated in place
//         (PFN/RW/US overwritten, no duplicate tag, replacement pointer stays);
//       - otherwise the entry at the round-robin pointer is replaced and the
//         pointer advances by one (wrapping at ENTRIES).
//   * Invalidation priority in the same clock edge:
//       flush_all_i > invlpg_i > fill_i.
//     flush_all_i clears every valid bit (and rewinds the replacement pointer);
//     invlpg_i clears only valid entries whose tag equals invlpg_vpn_i and
//     suppresses a same-cycle fill; fill_i is ignored while either is asserted.
//   * No combinational loop: hit outputs depend only on registers and
//     lookup_vpn_i; fill/invalidate only feed the sequential update.
//
// Synthesizable SystemVerilog-2012, ASCII only.

module xianli32_tlb #(
  parameter int ENTRIES = 16
) (
  input  logic                            clk_i,
  input  logic                            rst_ni,
  // Combinational lookup port (VPN only).
  input  logic [19:0]                     lookup_vpn_i,
  output logic                            hit_o,
  output logic [19:0]                     hit_pfn_o,
  output logic                            hit_rw_o,
  output logic                            hit_us_o,
  // Fill port (installed at a commit boundary by the MMU pending logic).
  input  logic                            fill_i,
  input  logic [19:0]                     fill_vpn_i,
  input  logic [19:0]                     fill_pfn_i,
  input  logic                            fill_rw_i,
  input  logic                            fill_us_i,
  // Selective invalidate port.
  input  logic                            invlpg_i,
  input  logic [19:0]                     invlpg_vpn_i,
  // Full flush port.
  input  logic                            flush_all_i,
  // Observability (non-architectural): valid bit per entry and replacement ptr.
  output logic [ENTRIES-1:0]              valid_o,
  output logic [$clog2(ENTRIES)-1:0]      repl_o
);

  localparam int ENTRY_W = (ENTRIES > 1) ? $clog2(ENTRIES) : 1;

  logic [ENTRIES-1:0] valid_q;
  logic [19:0]        vpn_q  [0:ENTRIES-1];
  logic [19:0]        pfn_q  [0:ENTRIES-1];
  logic [ENTRIES-1:0] rw_q;
  logic [ENTRIES-1:0] us_q;
  logic [ENTRY_W-1:0] repl_q;

  // --------------------------------------------------------------------------
  // Combinational lookup: VPN match only. Tags are unique by construction
  // (fill de-duplicates), so at most one entry matches.
  // --------------------------------------------------------------------------
  always_comb begin
    hit_o     = 1'b0;
    hit_pfn_o = 20'd0;
    hit_rw_o  = 1'b0;
    hit_us_o  = 1'b0;
    for (int i = 0; i < ENTRIES; i++) begin
      if (valid_q[i] && (vpn_q[i] == lookup_vpn_i)) begin
        hit_o     = 1'b1;
        hit_pfn_o = pfn_q[i];
        hit_rw_o  = rw_q[i];
        hit_us_o  = us_q[i];
      end
    end
  end

  // Fill tag-compare: update an existing valid entry with the same VPN.
  logic               fill_match_c;
  logic [ENTRY_W-1:0] fill_match_idx_c;
  always_comb begin
    fill_match_c     = 1'b0;
    fill_match_idx_c = '0;
    for (int i = 0; i < ENTRIES; i++) begin
      if (valid_q[i] && (vpn_q[i] == fill_vpn_i)) begin
        fill_match_c     = 1'b1;
        fill_match_idx_c = ENTRY_W'(i);
      end
    end
  end

  // --------------------------------------------------------------------------
  // Sequential update. Priority: flush_all > invlpg > fill.
  // --------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      valid_q <= '0;
      rw_q    <= '0;
      us_q    <= '0;
      repl_q  <= '0;
      for (int i = 0; i < ENTRIES; i++) begin
        vpn_q[i] <= 20'd0;
        pfn_q[i] <= 20'd0;
      end
    end else if (flush_all_i) begin
      valid_q <= '0;
      repl_q  <= '0;
    end else if (invlpg_i) begin
      for (int i = 0; i < ENTRIES; i++) begin
        if (valid_q[i] && (vpn_q[i] == invlpg_vpn_i)) begin
          valid_q[i] <= 1'b0;
        end
      end
    end else if (fill_i) begin
      if (fill_match_c) begin
        // Same-VPN fill updates the resident entry in place.
        pfn_q[fill_match_idx_c] <= fill_pfn_i;
        rw_q[fill_match_idx_c]  <= fill_rw_i;
        us_q[fill_match_idx_c]  <= fill_us_i;
      end else begin
        // New tag: round-robin replacement.
        valid_q[repl_q] <= 1'b1;
        vpn_q[repl_q]   <= fill_vpn_i;
        pfn_q[repl_q]   <= fill_pfn_i;
        rw_q[repl_q]    <= fill_rw_i;
        us_q[repl_q]    <= fill_us_i;
        repl_q          <= repl_q + ENTRY_W'(1);
      end
    end
  end

  assign valid_o = valid_q;
  assign repl_o  = repl_q;

endmodule : xianli32_tlb
