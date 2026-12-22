// xianli32_soc.sv -- Xianli-32 bring-up SoC with 8259A PIC, 8254 PIT and
// 16550 COM1 UART.
// Instantiates the real xianli32_core, the parameterized on-chip bring-up
// RAM (xianli32_bringup_ram), one real 16550-compatible UART
// (xianli32_uart16550), a cascaded pair of 8259A-compatible interrupt
// controllers (xianli32_pic8259) and an 8254-compatible interval timer
// (xianli32_pit8254). This is still a simulation-first bring-up wiring SoC,
// NOT the final Linux SoC:
//   - memory: 256 KiB default bring-up RAM, not a DRAM controller and not
//     the final main memory; the imem line / dmem word ports are the clean
//     boundary where a board-selected hard memory controller will attach;
//   - port I/O: only 8-bit IN/OUT accesses (size 0 = byte access) reach the
//     on-chip peripherals. Decoded standard PC port ranges:
//       0x3F8-0x3FF  COM1 16550 UART (addr[2:0])
//       0x20/0x21    master 8259A PIC (addr[0] = A0: even/odd register)
//       0xA0/0xA1    slave  8259A PIC (addr[0] = A0)
//       0x40-0x43    8254 PIT (addr[1:0]: channel 0/1/2, control word)
//     Each chip select is asserted only on the accepting clock edge of a
//     byte access, so each slave read side effect (UART RBR pop / LSR / MSR
//     / IIR effects, PIT read pointer advance / counter latch arm clear)
//     happens exactly once. Wider accesses in those ranges, and all
//     accesses to other ports, complete with zero read data and no side
//     effects;
//   - interrupts: the real PIC and PIT are wired into the core interrupt
//     interface. Master PIC IRQ0 is driven by PIT channel 0 OUT (irq_o),
//     master IRQ4 is driven by the UART irq_o; master IRQ2 is the internal
//     slave-cascade input (irq_i[2] is unused by the PIC when cascade is
//     enabled), the remaining master IRQ pins and the slave request pins
//     (sirq_i) are tied to 0. The slave register ports are decoded and its
//     pins are tied inactive in this bring-up wiring. pic.int_o drives
//     core.irq_i and core.int_vec_valid_i, pic.int_vec_o drives
//     core.int_vec_i, and core.int_ack_o drives pic.int_ack_i (one-clock
//     acknowledge pulse; the core samples the PIC vector in the same
//     cycle); core.nmi_i is tied 0;
//   - PIT count clock: clk_en_i is a free-running internal tick, one tick
//     every PIT_TICK_DIV clk_i cycles (PIT_TICK_DIV = 1 ticks every clock;
//     default 4). The actual one-count period is therefore PIT_TICK_DIV
//     clk_i cycles and the board-level PIT input frequency is
//     f(clk_i) / PIT_TICK_DIV. All PIT gates are tied high (3'b111);
//   - optional boot ROM: BOOT_ROM_ENABLE (default 0) keeps the original
//     preload-only behavior. When enabled, instruction fetches with
//     addr[31:16] == 16'hFFFF are served from xianli32_boot_rom instead of
//     the bring-up RAM.
// The boot preload port is a synchronous word-write port for testbenches and
// early bring-up only; it is not an x86-visible interface.
//
// Port I/O handshake (core side unchanged):
//   - cpu_io_req.valid is held by the core until io_req_ready_i is sampled
//     high; the request is accepted on that clock edge.
//   - io_req_ready_i is high only while the responder is idle.
//   - The accepted access is performed exactly once, on the accepting clock
//     edge, and the response is returned during the next clock cycle as a
//     one-cycle io_rsp_i.done pulse with io_rsp_i.rdata.
//   - Slave cs_i is asserted only on the accepting edge, and only when the
//     access is an 8-bit (size == 0) access, so every read side effect
//     happens exactly once and wide accesses have none.
// ASCII only.

module xianli32_soc
  import xianli32_pkg::*;
#(
  parameter int MEM_AW = 16,
  parameter int TRACE_LEVEL = TRACE_COMPACT,
  parameter int unsigned UART_DEFAULT_DIVISOR = 12,
  parameter bit BOOT_ROM_ENABLE = 1'b0,
  parameter int unsigned PIT_TICK_DIV = 4,
  // S4a: default 0 preserves the legacy terminal-HLT SoC behavior.
  parameter bit WAKEABLE_HLT = 1'b0,
  parameter bit PIPELINE = 1'b1
) (
  input  logic                  clk_i,
  input  logic                  rst_ni,
  input  logic                  boot_we_i,
  input  logic [MEM_AW-1:0]     boot_waddr_i,
  input  logic [31:0]           boot_wdata_i,
  input  logic [5:0]            dbg_reg_i,
  output logic [31:0]           dbg_data_o,
  output xianli32_trace_t       trace_o,
  output xianli32_exc_trace_t   exc_trace_o,
  output logic                  halted_o,
  output logic                  uart_txd_o,
  input  logic                  uart_rxd_i,
  output logic                  sleeping_o,
  output logic                  wakeable_hlt_o
);

  // ---------------------------------------------------------------------
  // Core interconnect and interrupt-controller wires
  // ---------------------------------------------------------------------
  xianli32_imem_req_t cpu_imem_req;
  logic               cpu_imem_req_ready;
  xianli32_imem_rsp_t cpu_imem_rsp;
  xianli32_dmem_req_t cpu_dmem_req;
  logic               cpu_dmem_req_ready;
  xianli32_dmem_rsp_t cpu_dmem_rsp;
  xianli32_io_req_t   cpu_io_req;
  logic               cpu_io_req_ready;
  logic               cpu_io_rsp_done;
  logic [31:0]        cpu_io_rsp_rdata;
  xianli32_io_rsp_t   cpu_io_rsp;
  logic               cpu_int_ack;

  logic               pic_int;
  logic [7:0]         pic_int_vec;

  assign cpu_io_rsp.done  = cpu_io_rsp_done;
  assign cpu_io_rsp.rdata = cpu_io_rsp_rdata;

  // S3a-1 non-architectural TLB observability: not exported by the SoC.
  logic [15:0]                  tlb_valid_unused;
  logic                         tlb_pend_valid_unused;
  xianli32_core #(
    .TRACE_LEVEL(TRACE_LEVEL),
    .WAKEABLE_HLT(WAKEABLE_HLT),
    .PIPELINE(PIPELINE)
  ) u_core (
    .clk_i              (clk_i),
    .rst_ni             (rst_ni),
    .imem_req_o         (cpu_imem_req),
    .imem_req_ready_i   (cpu_imem_req_ready),
    .imem_rsp_i         (cpu_imem_rsp),
    .dmem_req_o         (cpu_dmem_req),
    .dmem_req_ready_i   (cpu_dmem_req_ready),
    .dmem_rsp_i         (cpu_dmem_rsp),
    .io_req_o           (cpu_io_req),
    .io_req_ready_i     (cpu_io_req_ready),
    .io_rsp_i           (cpu_io_rsp),
    .irq_i              (pic_int),
    .int_vec_valid_i    (pic_int),
    .int_vec_i          (pic_int_vec),
    .nmi_i              (1'b0),
    .int_ack_o          (cpu_int_ack),
    .trace_o            (trace_o),
    .exc_trace_o        (exc_trace_o),
    .dbg_reg_i          (dbg_reg_i),
    .dbg_data_o         (dbg_data_o),
    .halted_o           (halted_o),
    .tlb_valid_o        (tlb_valid_unused),
    .tlb_pend_valid_o   (tlb_pend_valid_unused),
    .wakeable_hlt_o     (wakeable_hlt_o),
    .sleeping_o         (sleeping_o)
  );

  // ---------------------------------------------------------------------
  // Optional boot ROM at the top 64 KiB of the 32-bit address space
  // (x86 reset vector FFFFFFF0 lives at offset FFF0). Default disabled.
  // ---------------------------------------------------------------------
  logic               rom_imem_req_valid;
  logic               rom_imem_req_ready;
  logic               rom_imem_rsp_valid;
  logic [127:0]       rom_imem_rsp_data;
  logic               rom_imem_rsp_err;
  logic               rom_sel;
  logic               ram_imem_req_valid;
  logic               ram_imem_req_ready;
  xianli32_imem_rsp_t ram_imem_rsp;
  logic               imem_rom_sel_q;

  assign rom_sel              = BOOT_ROM_ENABLE && (cpu_imem_req.addr[31:16] == 16'hFFFF);
  assign rom_imem_req_valid   = cpu_imem_req.valid && rom_sel;
  assign ram_imem_req_valid   = cpu_imem_req.valid && !rom_sel;

  assign cpu_imem_req_ready   = rom_sel ? rom_imem_req_ready : ram_imem_req_ready;
  // Responses arrive one cycle after the request, when the core has already
  // dropped imem_req.addr back to 0. Route the response using the selector
  // captured at request acceptance, not the live request address.
  always_comb begin
    if (imem_rom_sel_q) begin
      cpu_imem_rsp.valid = rom_imem_rsp_valid;
      cpu_imem_rsp.data  = rom_imem_rsp_data;
      cpu_imem_rsp.err   = rom_imem_rsp_err;
    end else begin
      cpu_imem_rsp = ram_imem_rsp;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni)
      imem_rom_sel_q <= 1'b0;
    else if (cpu_imem_req.valid && cpu_imem_req_ready)
      imem_rom_sel_q <= rom_sel;
  end

  xianli32_boot_rom u_boot_rom (
    .clk_i            (clk_i),
    .rst_ni           (rst_ni),
    .imem_req_valid_i (rom_imem_req_valid),
    .imem_req_addr_i  (cpu_imem_req.addr),
    .imem_req_ready_o (rom_imem_req_ready),
    .imem_rsp_valid_o (rom_imem_rsp_valid),
    .imem_rsp_data_o  (rom_imem_rsp_data),
    .imem_rsp_err_o   (rom_imem_rsp_err)
  );

  // ---------------------------------------------------------------------
  // Bring-up RAM (instruction fetches for non-ROM addresses, all data)
  // ---------------------------------------------------------------------
  xianli32_imem_req_t ram_imem_req;
  always_comb begin
    ram_imem_req = cpu_imem_req;
    ram_imem_req.valid = ram_imem_req_valid;
  end

  xianli32_bringup_ram #(.MEM_AW(MEM_AW)) u_ram (
    .clk_i            (clk_i),
    .rst_ni           (rst_ni),
    .boot_we_i        (boot_we_i),
    .boot_waddr_i     (boot_waddr_i),
    .boot_wdata_i     (boot_wdata_i),
    .imem_req_i       (ram_imem_req),
    .imem_req_ready_o (ram_imem_req_ready),
    .imem_rsp_o       (ram_imem_rsp),
    .dmem_req_i       (cpu_dmem_req),
    .dmem_req_ready_o (cpu_dmem_req_ready),
    .dmem_rsp_o       (cpu_dmem_rsp)
  );

  // ---------------------------------------------------------------------
  // Byte-wide port I/O responder and peripheral chip selects
  // ---------------------------------------------------------------------
  logic        io_busy_q;
  logic [31:0] io_rdata_q;
  logic        io_accept;
  logic        io_byte_access;
  logic        io_in_uart_range;
  logic        io_in_pic_m_range;
  logic        io_in_pic_s_range;
  logic        io_in_pit_range;
  logic        io_uart_access;
  logic [1:0]  io_pic_cs;
  logic        io_pit_access;

  logic [7:0]  uart_rdata;
  logic        uart_irq;
  logic [7:0]  pic_rdata;
  logic [2:0]  pic_cas;
  logic [7:0]  pit_rdata;
  logic [2:0]  pit_out;
  logic        pit_irq;

  assign cpu_io_req_ready = !io_busy_q;
  assign io_accept        = cpu_io_req.valid && cpu_io_req_ready;
  assign io_in_uart_range = (cpu_io_req.addr[15:3] == 13'h007F); // 0x3F8-0x3FF
  assign io_in_pic_m_range = (cpu_io_req.addr[15:1] == 15'h0010); // 0x20/0x21
  assign io_in_pic_s_range = (cpu_io_req.addr[15:1] == 15'h0050); // 0xA0/0xA1
  assign io_in_pit_range  = (cpu_io_req.addr[15:2] == 14'h0010); // 0x40-0x43

  // Only 8-bit (size == 0) accesses assert any chip select. The selects are
  // high only during the single accepting clock cycle.
  assign io_byte_access   = io_accept && (cpu_io_req.size == 2'd0);
  assign io_uart_access   = io_byte_access && io_in_uart_range;
  assign io_pic_cs[0]     = io_byte_access && io_in_pic_m_range;
  assign io_pic_cs[1]     = io_byte_access && io_in_pic_s_range;
  assign io_pit_access    = io_byte_access && io_in_pit_range;

  // ---------------------------------------------------------------------
  // COM1 16550 UART (0x3F8-0x3FF)
  // ---------------------------------------------------------------------
  xianli32_uart16550 #(
    .DEFAULT_DIVISOR (UART_DEFAULT_DIVISOR)
  ) u_uart (
    .clk_i   (clk_i),
    .rst_ni  (rst_ni),
    .cs_i    (io_uart_access),
    .we_i    (cpu_io_req.write),
    .addr_i  (cpu_io_req.addr[2:0]),
    .wdata_i (cpu_io_req.wdata[7:0]),
    .rdata_o (uart_rdata),
    .txd_o   (uart_txd_o),
    .rxd_i   (uart_rxd_i),
    .irq_o   (uart_irq)
  );

  // ---------------------------------------------------------------------
  // Free-running PIT count tick: one single-cycle tick every PIT_TICK_DIV
  // clk_i cycles. PIT_TICK_DIV == 1 ticks on every clock.
  // ---------------------------------------------------------------------
  logic pit_tick;

  generate
    if (PIT_TICK_DIV <= 1) begin : gen_pit_tick_every_clk
      assign pit_tick = 1'b1;
    end else begin : gen_pit_tick_div
      localparam int unsigned PIT_CNT_W = $clog2(PIT_TICK_DIV);
      localparam logic [PIT_CNT_W-1:0] PIT_TICK_LAST =
        PIT_CNT_W'(PIT_TICK_DIV - 1);
      logic [PIT_CNT_W-1:0] pit_tick_cnt_q;

      always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni)
          pit_tick_cnt_q <= '0;
        else if (pit_tick_cnt_q == PIT_TICK_LAST)
          pit_tick_cnt_q <= '0;
        else
          pit_tick_cnt_q <= pit_tick_cnt_q + PIT_CNT_W'(1);
      end

      assign pit_tick = (pit_tick_cnt_q == PIT_TICK_LAST);
    end
  endgenerate

  // ---------------------------------------------------------------------
  // 8254 PIT (0x40-0x43), channel 0 OUT feeds master PIC IRQ0
  // ---------------------------------------------------------------------
  xianli32_pit8254 u_pit (
    .clk_i    (clk_i),
    .rst_ni   (rst_ni),
    .cs_i     (io_pit_access),
    .we_i     (cpu_io_req.write),
    .addr_i   (cpu_io_req.addr[1:0]),
    .wdata_i  (cpu_io_req.wdata[7:0]),
    .rdata_o  (pit_rdata),
    .clk_en_i (pit_tick),
    .gate_i   (3'b111),
    .out_o    (pit_out),
    .irq_o    (pit_irq)
  );

  // ---------------------------------------------------------------------
  // Cascaded 8259A PIC pair:
  //   cs_i[0] = master 0x20/0x21, cs_i[1] = slave 0xA0/0xA1
  //   master IRQ0 = PIT channel 0 OUT, master IRQ4 = UART irq
  //   master IRQ2 = internal slave cascade (irq_i[2] tied 0; slave pins 0)
  // ---------------------------------------------------------------------
  logic [7:0] pic_irq;

  assign pic_irq = {3'b000, uart_irq, 3'b000, pit_irq};

  xianli32_pic8259 u_pic (
    .clk_i     (clk_i),
    .rst_ni    (rst_ni),
    .cs_i      (io_pic_cs),
    .a0_i      (cpu_io_req.addr[0]),
    .we_i      (cpu_io_req.write),
    .wdata_i   (cpu_io_req.wdata[7:0]),
    .rdata_o   (pic_rdata),
    .irq_i     (pic_irq),
    .sirq_i    (8'h00),
    .int_o     (pic_int),
    .int_vec_o (pic_int_vec),
    .int_ack_i (cpu_int_ack),
    .cas_o     (pic_cas)
  );

  // ---------------------------------------------------------------------
  // Port I/O response: sample the selected slave's combinational read data
  // on the accepting clock edge (the same edge that performs any read side
  // effect). All non-byte or unmapped accesses return 0 with no effects.
  // ---------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      io_busy_q  <= 1'b0;
      io_rdata_q <= 32'd0;
    end else begin
      io_busy_q <= io_accept;
      if (io_accept) begin
        if (cpu_io_req.size == 2'd0 && !cpu_io_req.write) begin
          if (io_in_uart_range)
            io_rdata_q <= {24'h000000, uart_rdata};
          else if (io_in_pic_m_range || io_in_pic_s_range)
            io_rdata_q <= {24'h000000, pic_rdata};
          else if (io_in_pit_range)
            io_rdata_q <= {24'h000000, pit_rdata};
          else
            io_rdata_q <= 32'd0;
        end else begin
          io_rdata_q <= 32'd0;
        end
      end
    end
  end

  assign cpu_io_rsp_done  = io_busy_q;
  assign cpu_io_rsp_rdata = io_rdata_q;

  // Cascade address (the slave IRQ pins are tied inactive) and the full PIT
  // OUT bus (channel 0 is routed through pit_irq) are intentionally unused.
  logic _unused_ok;
  assign _unused_ok = &{1'b0, pic_cas, pit_out, tlb_valid_unused, tlb_pend_valid_unused};

endmodule : xianli32_soc
