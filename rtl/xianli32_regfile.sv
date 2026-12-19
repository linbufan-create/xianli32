// xianli32_regfile.sv -- 16 x 32-bit register file, M0 first-batch leaf.
// Entries 0..7 are architectural EAX..EDI, entries 8..14 are microcode
// temporaries T0..T6, entry 15 is reserved as "none" (writes ignored).
// Three combinational read ports and one synchronous write port.
// Reset clears the array for deterministic simulation; architectural GPR
// values are still treated as undefined by software until written.
// ASCII only.

module xianli32_regfile (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        we_i,
  input  logic [3:0]  waddr_i,
  input  logic [31:0] wdata_i,
  input  logic [3:0]  raddr_a_i,
  input  logic [3:0]  raddr_b_i,
  input  logic [3:0]  raddr_c_i,
  output logic [31:0] rdata_a_o,
  output logic [31:0] rdata_b_o,
  output logic [31:0] rdata_c_o,
  // Read-only view of the eight architectural registers for commit trace and
  // debug. No write path is exposed through this port.
  output logic [255:0] gprs_o
);

  localparam int unsigned REG_COUNT = 16;
  localparam logic [3:0] REG_NONE = 4'd15;

  logic [31:0] regs_q [REG_COUNT];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int i = 0; i < REG_COUNT; i++) begin
        regs_q[i] <= 32'd0;
      end
    end else if (we_i && (waddr_i != REG_NONE)) begin
      regs_q[waddr_i] <= wdata_i;
    end
  end

  assign rdata_a_o = (raddr_a_i == REG_NONE) ? 32'd0 : regs_q[raddr_a_i];
  assign rdata_b_o = (raddr_b_i == REG_NONE) ? 32'd0 : regs_q[raddr_b_i];
  assign rdata_c_o = (raddr_c_i == REG_NONE) ? 32'd0 : regs_q[raddr_c_i];
  always_comb begin
    for (int i = 0; i < 8; i++) begin
      gprs_o[i*32 +: 32] = regs_q[i];
    end
  end

endmodule : xianli32_regfile
