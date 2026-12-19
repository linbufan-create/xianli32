// xianli32_pic8259.sv -- cascaded pair of 8259A-compatible interrupt controllers.
// ASCII only, synthesizable SystemVerilog, no vendor IP, no initial blocks.
//
// One module contains both chips:
//   cs_i[0] = master, ports 0x20 (a0_i=0) / 0x21 (a0_i=1)
//   cs_i[1] = slave,  ports 0xA0 (a0_i=0) / 0xA1 (a0_i=1)
// The upper layer decodes the CPU I/O address into cs_i and a0_i. cs_i is
// expected to be one-hot; each bit is an independent byte-wide slave.
//
// Bus protocol (same style as xianli32_uart16550):
//   - Write: cs_i[n]=1, we_i=1 during one clk_i cycle; the register updates
//     on that rising clock edge.
//   - Read:  cs_i[n]=1, we_i=0; rdata_o is combinational (valid in the same
//     cycle, 0 when cs_i==0 or we_i==1) and has no read side effects. Hold the
//     select for exactly one clock per read.
//
// Cascade wiring:
//   The slave INT output is wired internally to the master IR2 input when the
//   master is initialized for cascade with ICW3[2]=1 (cascade_en). Master
//   irq_i[2] is then ignored; slave request pins are sirq_i[7:0]. The slave
//   sits on master IR2, so the cascade address is 3'd2: cas_o = 3'd2 while
//   the cascade is enabled and 3'd0 otherwise. A slave acknowledge is
//   accepted only when slave ICW3[2:0] == 3'd2. Master ICW3 bit2 enables the
//   cascade input; the other master ICW3 bits are ignored (only IR2 is a
//   cascade input in this pair). Slave ICW2/ICW3/ICW4 are still programmed
//   through cs_i[1].
//
// Register model per chip:
//   ICW1 (even write, bit4=1): restarts initialization. Clears IRR, ISR and
//     IMR, selects IRR as the read register, clears AEOI/SFNM. latches
//     LTIM=bit3, SNGL=bit1, IC4=bit0. The next odd-port writes are taken in
//     order as ICW2, ICW3 (only when SNGL=0), ICW4 (only when IC4=1).
//     LTIM follows the Intel 8259A datasheet: 1 = level triggered,
//     0 = edge triggered. ICW1=0x11 (bit3=0) is edge-triggered cascade mode;
//     ICW1=0x19 (bit3=1) is level-triggered cascade mode.
//   ICW2: only bits 7:3 are stored. Vectors are formed as {ICW2[7:3], irq},
//     i.e. the low 3 bits of ICW2 are ignored (standard 8259A masking).
//   ICW3: master bit2 = 1 enables the IR2 cascade input (other master bits
//     ignored); slave bits 2:0 = slave ID, which must be 3'd2 to match the
//     master IR2 cascade line.
//   ICW4: bit1 = AEOI, bit4 = SFNM (master only). uPM (bit0) and BUF/MS
//     (bits 3:2) are ignored: the pair always behaves as 8086-mode,
//     non-buffered parts.
//   OCW1 (odd write when not in init): write IMR; odd read returns IMR.
//   OCW2 (even write, bit4=0, bit3=0): 0x20 non-specific EOI (clears the
//     highest-priority set ISR bit), 0x60|irq specific EOI. Rotate/set-priority
//     commands (bit7:5 not 001/011) are ignored.
//   OCW3 (even write, bit4=0, bit3=1): bit1:0 = 10 selects IRR for even
//     reads, 11 selects ISR. Other bit1:0 values leave the selection
//     unchanged. Poll (bit2) and special mask mode (bits 6:5) are ignored.
//   Even read returns IRR or ISR per the OCW3 selection.
//
// Request capture (synchronous to clk_i, pins are sampled every clock):
//   - Edge mode (LTIM=0): a rising edge on a pin sets the IRR bit, whether or
//     not it is masked. The IRR bit stays set until acknowledged (or ICW1).
//   - Level mode (LTIM=1): IRR is not a latch; the visible IRR bit is
//     pin AND NOT ISR. A request disappears when the pin drops or when it is
//     acknowledged; it reappears after EOI if the pin is still high.
//
// Priority and interrupt output:
//   Fixed priority IR0 > IR1 > ... > IR7, no rotation. A pending unmasked bit
//   j is deliverable when no ISR bit with index <= j is set (same or higher
//   priority in service). INT is asserted when the highest-priority
//   deliverable request exists. Because the slave INT is a level "deliverable
//   request" signal that drops at acknowledge, an edge-triggered master
//   latches one IR2 edge per slave interrupt exactly like the real pair.
//   SFNM (master ICW4 bit4): the master IR2 cascade input may preempt an
//   in-service master IR2 (ISR2), but still loses to in-service IR0/IR1.
//   Master ISR2 is cleared only by a master EOI, or never set with AEOI.
//
// Acknowledge handshake (int_ack_i):
//   int_ack_i is a synchronous one-clock pulse (8086 INTA replacement).
//   int_vec_o is combinational from the pre-acknowledge state and is always
//   the vector that an int_ack_i pulse in this cycle returns:
//     - int_o=1, master request IRj (j != 2 or no cascade): {m_base, j}
//     - int_o=1, cascade IR2 and slave deliverable with matching ID:
//       {s_base, slave_irq}
//     - int_o=1, cascade IR2 but slave not deliverable / ID mismatch:
//       {s_base, 7} (spurious slave / IRQ15), master ISR2 is still set
//     - int_o=0 (no deliverable master request): {m_base, 7} (spurious
//       master / IRQ7), no state changes.
//   On the rising clock edge of the pulse: the acknowledged master IRR bit is
//   cleared, master ISR bit is set unless AEOI; for a cascade acknowledge the
//   slave IRR/ISR bits are updated the same way (unless the slave answer is
//   spurious, in which case slave ISR is not set). The CPU must sample
//   int_vec_o in the same clock cycle in which it asserts int_ack_i; after the
//   edge int_vec_o already reflects the next pending request (or the master
//   spurious vector when nothing is left). A second ack would start the next
//   interrupt.
//   AEOI: the acknowledged ISR bit is not left set (ISR reads 0 for it).
//   Non-AEOI: the slave request needs an EOI to the slave and a separate EOI
//   to the master (ISR2), in either order as far as this RTL is concerned.
//
// Reset (rst_ni low, asynchronous): IRR/ISR/IMR/pin history cleared, both
// chips uninitialized (ready=0, no interrupts, acks ignored). Vector bases
// reset to master 0x08, slave 0x70 so int_vec_o reads 0x0F while idle.

`ifndef XIANLI32_PIC8259_SV
`define XIANLI32_PIC8259_SV

module xianli32_pic8259 (
  input  logic       clk_i,
  input  logic       rst_ni,
  // CPU register bus
  input  logic [1:0] cs_i,
  input  logic       a0_i,
  input  logic       we_i,
  input  logic [7:0] wdata_i,
  output logic [7:0] rdata_o,
  // Interrupt request pins, active high
  input  logic [7:0] irq_i,
  input  logic [7:0] sirq_i,
  // CPU interrupt handshake
  output logic       int_o,
  output logic [7:0] int_vec_o,
  input  logic       int_ack_i,
  // Cascade address driven by the master: 3'd2 while the IR2 cascade is
  // enabled, 3'd0 otherwise.
  output logic [2:0] cas_o
);

  localparam logic [1:0] INIT_IDLE = 2'd0;
  localparam logic [1:0] INIT_ICW2 = 2'd1;
  localparam logic [1:0] INIT_ICW3 = 2'd2;
  localparam logic [1:0] INIT_ICW4 = 2'd3;

  localparam logic [4:0] MASTER_BASE_RST = 5'b00001;  // 0x08 >> 3
  localparam logic [4:0] SLAVE_BASE_RST  = 5'b01110;  // 0x70 >> 3
  localparam logic [2:0] CASCADE_ID      = 3'd2;      // slave is on master IR2

  // Lowest numbered (highest priority) set bit; 3'd7 when v == 0.
  function automatic logic [2:0] lowest_set(input logic [7:0] v);
    logic [2:0] idx;
    begin
      idx = 3'd7;
      for (int i = 7; i >= 0; i = i - 1) begin
        if (v[i]) idx = i[2:0];
      end
      lowest_set = idx;
    end
  endfunction

  // Bit j set when any ISR bit at index <= j is set (in-service block mask).
  function automatic logic [7:0] block_mask(input logic [7:0] isr);
    logic [7:0] m;
    logic       seen;
    begin
      seen = 1'b0;
      m    = 8'h00;
      for (int j = 0; j < 8; j = j + 1) begin
        seen = seen | isr[j];
        m[j] = seen;
      end
      block_mask = m;
    end
  endfunction

  // -------------------------------------------------------------------
  // State
  // -------------------------------------------------------------------
  logic [7:0] m_irr_q, m_isr_q, m_imr_q, m_pin_d_q;
  logic [4:0] m_vec_hi_q;
  logic       m_cascade_q;
  logic [1:0] m_init_q;
  logic       m_ready_q, m_ltim_q, m_sngl_q, m_ic4_q, m_read_isr_q;
  logic       m_aeoi_q, m_sfnm_q;

  logic [7:0] s_irr_q, s_isr_q, s_imr_q, s_pin_d_q;
  logic [4:0] s_vec_hi_q;
  logic [2:0] s_icw3_q;
  logic [1:0] s_init_q;
  logic       s_ready_q, s_ltim_q, s_sngl_q, s_ic4_q, s_read_isr_q, s_aeoi_q;

  // -------------------------------------------------------------------
  // Bus write decode
  // -------------------------------------------------------------------
  logic m_wr, s_wr, m_even_wr, m_odd_wr, s_even_wr, s_odd_wr;
  logic m_icw1_wr, m_ocw2_wr, m_ocw3_wr, m_eoi_nonspec, m_eoi_spec;
  logic s_icw1_wr, s_ocw2_wr, s_ocw3_wr, s_eoi_nonspec, s_eoi_spec;

  assign m_wr     = cs_i[0] && we_i;
  assign s_wr     = cs_i[1] && we_i;
  assign m_even_wr = m_wr && !a0_i;
  assign m_odd_wr  = m_wr &&  a0_i;
  assign s_even_wr = s_wr && !a0_i;
  assign s_odd_wr  = s_wr &&  a0_i;

  assign m_icw1_wr = m_even_wr && wdata_i[4];
  assign m_ocw2_wr = m_even_wr && !wdata_i[4] && !wdata_i[3];
  assign m_ocw3_wr = m_even_wr && !wdata_i[4] &&  wdata_i[3];
  assign m_eoi_nonspec = m_ocw2_wr && (wdata_i[7:5] == 3'b001);
  assign m_eoi_spec    = m_ocw2_wr && (wdata_i[7:5] == 3'b011);

  assign s_icw1_wr = s_even_wr && wdata_i[4];
  assign s_ocw2_wr = s_even_wr && !wdata_i[4] && !wdata_i[3];
  assign s_ocw3_wr = s_even_wr && !wdata_i[4] &&  wdata_i[3];
  assign s_eoi_nonspec = s_ocw2_wr && (wdata_i[7:5] == 3'b001);
  assign s_eoi_spec    = s_ocw2_wr && (wdata_i[7:5] == 3'b011);

  // -------------------------------------------------------------------
  // Slave request qualification
  // -------------------------------------------------------------------
  logic [7:0] s_eff_irr, s_req, s_block, s_cand, s_rising;
  logic       s_has_req;
  logic [2:0] s_idx;

  assign s_eff_irr = s_ltim_q ? (sirq_i & ~s_isr_q) : s_irr_q;
  assign s_req     = s_eff_irr & ~s_imr_q;
  assign s_block   = block_mask(s_isr_q);
  assign s_cand    = s_req & ~s_block;
  assign s_has_req = s_ready_q && (|s_cand);
  assign s_idx     = lowest_set(s_cand);
  assign s_rising  = sirq_i & ~s_pin_d_q;

  // -------------------------------------------------------------------
  // Master request qualification (slave INT feeds master IR2)
  // -------------------------------------------------------------------
  logic [7:0] m_pin, m_eff_irr, m_req, m_block, m_cand, m_rising;
  logic       cascade_en, m_has_req;
  logic [2:0] m_idx;

  assign cascade_en = m_ready_q && !m_sngl_q && m_cascade_q;
  assign m_pin      = cascade_en ? {irq_i[7:3], s_has_req, irq_i[1:0]} : irq_i;
  assign m_eff_irr  = m_ltim_q ? (m_pin & ~m_isr_q) : m_irr_q;
  assign m_req      = m_eff_irr & ~m_imr_q;
  assign m_block    = block_mask(m_isr_q);
  always_comb begin
    m_cand = m_req & ~m_block;
    if (m_sfnm_q && cascade_en) m_cand[2] = m_req[2] & ~m_block[1];
  end
  assign m_has_req = m_ready_q && (|m_cand);
  assign m_idx     = lowest_set(m_cand);
  assign m_rising  = m_pin & ~m_pin_d_q;

  // -------------------------------------------------------------------
  // Vector selection and acknowledge handshake
  // -------------------------------------------------------------------
  logic       cascade_sel, slave_resp, m_ack_fire, m_ack_casc, s_ack_fire;
  logic [7:0] s_vec, m_vec;

  assign cascade_sel = m_has_req && (m_idx == 3'd2) && cascade_en;
  assign slave_resp  = s_has_req && (s_icw3_q == CASCADE_ID);
  assign s_vec       = slave_resp ? {s_vec_hi_q, s_idx} : {s_vec_hi_q, 3'd7};
  assign m_vec       = cascade_sel ? s_vec : {m_vec_hi_q, m_idx};
  assign int_o       = m_has_req;
  assign int_vec_o   = m_vec;
  assign cas_o       = cascade_en ? CASCADE_ID : 3'd0;

  assign m_ack_fire = int_ack_i && m_has_req;
  assign m_ack_casc = m_ack_fire && cascade_sel;
  assign s_ack_fire = m_ack_casc && slave_resp;

  // -------------------------------------------------------------------
  // Next-state logic for IRR / ISR
  // -------------------------------------------------------------------
  logic [7:0] m_irr_next, m_isr_next;
  logic [2:0] m_eoi_ns_idx;
  logic       m_edge_cap;

  assign m_eoi_ns_idx = lowest_set(m_isr_q);
  assign m_edge_cap   = m_ready_q && !m_ltim_q;

  always_comb begin
    m_irr_next = m_irr_q;
    if (m_ack_fire) m_irr_next[m_idx] = 1'b0;
    if (m_edge_cap) m_irr_next = m_irr_next | m_rising;
    if (m_icw1_wr)  m_irr_next = 8'h00;

    m_isr_next = m_isr_q;
    if (m_eoi_nonspec) m_isr_next[m_eoi_ns_idx] = 1'b0;
    if (m_eoi_spec)    m_isr_next[wdata_i[2:0]] = 1'b0;
    if (m_ack_fire && !m_aeoi_q) m_isr_next[m_idx] = 1'b1;
    if (m_icw1_wr)     m_isr_next = 8'h00;
  end

  logic [7:0] s_irr_next, s_isr_next;
  logic [2:0] s_eoi_ns_idx;
  logic       s_edge_cap;

  assign s_eoi_ns_idx = lowest_set(s_isr_q);
  assign s_edge_cap   = s_ready_q && !s_ltim_q;

  always_comb begin
    s_irr_next = s_irr_q;
    if (s_ack_fire) s_irr_next[s_idx] = 1'b0;
    if (s_edge_cap) s_irr_next = s_irr_next | s_rising;
    if (s_icw1_wr)  s_irr_next = 8'h00;

    s_isr_next = s_isr_q;
    if (s_eoi_nonspec) s_isr_next[s_eoi_ns_idx] = 1'b0;
    if (s_eoi_spec)    s_isr_next[wdata_i[2:0]] = 1'b0;
    if (s_ack_fire && !s_aeoi_q) s_isr_next[s_idx] = 1'b1;
    if (s_icw1_wr)     s_isr_next = 8'h00;
  end

  // -------------------------------------------------------------------
  // Master registers
  // -------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      m_irr_q      <= 8'h00;
      m_isr_q      <= 8'h00;
      m_imr_q      <= 8'h00;
      m_pin_d_q    <= 8'h00;
      m_vec_hi_q   <= MASTER_BASE_RST;
      m_cascade_q  <= 1'b0;
      m_init_q     <= INIT_IDLE;
      m_ready_q    <= 1'b0;
      m_ltim_q     <= 1'b0;
      m_sngl_q     <= 1'b0;
      m_ic4_q      <= 1'b0;
      m_read_isr_q <= 1'b0;
      m_aeoi_q     <= 1'b0;
      m_sfnm_q     <= 1'b0;
    end else begin
      m_pin_d_q <= m_pin;
      m_irr_q   <= m_irr_next;
      m_isr_q   <= m_isr_next;
      if (m_icw1_wr) begin
        m_init_q     <= INIT_ICW2;
        m_ready_q    <= 1'b0;
        m_ltim_q     <= wdata_i[3];
        m_sngl_q     <= wdata_i[1];
        m_ic4_q      <= wdata_i[0];
        m_imr_q      <= 8'h00;
        m_read_isr_q <= 1'b0;
        m_cascade_q  <= 1'b0;
        m_aeoi_q     <= 1'b0;
        m_sfnm_q     <= 1'b0;
        m_vec_hi_q   <= MASTER_BASE_RST;
      end else begin
        if (m_ocw3_wr && wdata_i[1]) m_read_isr_q <= wdata_i[0];
        if (m_odd_wr) begin
          case (m_init_q)
            INIT_ICW2: begin
              m_vec_hi_q <= wdata_i[7:3];
              if (!m_sngl_q)      m_init_q <= INIT_ICW3;
              else if (m_ic4_q)   m_init_q <= INIT_ICW4;
              else begin
                m_init_q  <= INIT_IDLE;
                m_ready_q <= 1'b1;
              end
            end
            INIT_ICW3: begin
              m_cascade_q <= wdata_i[2];
              if (m_ic4_q) m_init_q <= INIT_ICW4;
              else begin
                m_init_q  <= INIT_IDLE;
                m_ready_q <= 1'b1;
              end
            end
            INIT_ICW4: begin
              m_aeoi_q  <= wdata_i[1];
              m_sfnm_q  <= wdata_i[4];
              m_init_q  <= INIT_IDLE;
              m_ready_q <= 1'b1;
            end
            default: m_imr_q <= wdata_i;  // INIT_IDLE: OCW1
          endcase
        end
      end
    end
  end

  // -------------------------------------------------------------------
  // Slave registers
  // -------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      s_irr_q      <= 8'h00;
      s_isr_q      <= 8'h00;
      s_imr_q      <= 8'h00;
      s_pin_d_q    <= 8'h00;
      s_vec_hi_q   <= SLAVE_BASE_RST;
      s_icw3_q     <= 3'b000;
      s_init_q     <= INIT_IDLE;
      s_ready_q    <= 1'b0;
      s_ltim_q     <= 1'b0;
      s_sngl_q     <= 1'b0;
      s_ic4_q      <= 1'b0;
      s_read_isr_q <= 1'b0;
      s_aeoi_q     <= 1'b0;
    end else begin
      s_pin_d_q <= sirq_i;
      s_irr_q   <= s_irr_next;
      s_isr_q   <= s_isr_next;
      if (s_icw1_wr) begin
        s_init_q     <= INIT_ICW2;
        s_ready_q    <= 1'b0;
        s_ltim_q     <= wdata_i[3];
        s_sngl_q     <= wdata_i[1];
        s_ic4_q      <= wdata_i[0];
        s_imr_q      <= 8'h00;
        s_read_isr_q <= 1'b0;
        s_icw3_q     <= 3'b000;
        s_aeoi_q     <= 1'b0;
        s_vec_hi_q   <= SLAVE_BASE_RST;
      end else begin
        if (s_ocw3_wr && wdata_i[1]) s_read_isr_q <= wdata_i[0];
        if (s_odd_wr) begin
          case (s_init_q)
            INIT_ICW2: begin
              s_vec_hi_q <= wdata_i[7:3];
              if (!s_sngl_q)      s_init_q <= INIT_ICW3;
              else if (s_ic4_q)   s_init_q <= INIT_ICW4;
              else begin
                s_init_q  <= INIT_IDLE;
                s_ready_q <= 1'b1;
              end
            end
            INIT_ICW3: begin
              s_icw3_q <= wdata_i[2:0];
              if (s_ic4_q) s_init_q <= INIT_ICW4;
              else begin
                s_init_q  <= INIT_IDLE;
                s_ready_q <= 1'b1;
              end
            end
            INIT_ICW4: begin
              s_aeoi_q  <= wdata_i[1];
              s_init_q  <= INIT_IDLE;
              s_ready_q <= 1'b1;
            end
            default: s_imr_q <= wdata_i;  // INIT_IDLE: OCW1
          endcase
        end
      end
    end
  end

  // -------------------------------------------------------------------
  // Read data mux (combinational)
  // -------------------------------------------------------------------
  always_comb begin
    rdata_o = 8'h00;
    if (cs_i[0] && !we_i) begin
      if (a0_i)              rdata_o = m_imr_q;
      else if (m_read_isr_q) rdata_o = m_isr_q;
      else                   rdata_o = m_eff_irr;
    end else if (cs_i[1] && !we_i) begin
      if (a0_i)              rdata_o = s_imr_q;
      else if (s_read_isr_q) rdata_o = s_isr_q;
      else                   rdata_o = s_eff_irr;
    end
  end

endmodule : xianli32_pic8259

`endif // XIANLI32_PIC8259_SV
