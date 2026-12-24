// GW2AR 64 Mbit SDR SDRAM, 27 MHz only. BL=1, CL=2, auto-precharge.
// Byte request and payload stay stable until done. No outstanding queue.
// All signals except the forwarded inverted clock change on clk_i rising edges.
// Bank [22:21], row [20:10], column [9:2], byte [1:0].
`ifndef XIANLI32_SDRAM_SV
`define XIANLI32_SDRAM_SV
module xianli32_sdram (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        req_i,
  input  logic        we_i,
  input  logic [22:0] addr_i,
  input  logic [7:0]  wdata_i,
  output logic        done_o,
  output logic [7:0]  rdata_o,
  output logic        init_o,
  output logic [3:0]  cmd_o,
  output logic [10:0] addr_o,
  output logic [1:0]  bank_o,
  output logic [3:0]  dqm_o,
  output logic        drive_o,
  output logic [31:0] dq_o,
  input  logic [31:0] dq_i
);
  // {CS_n, RAS_n, CAS_n, WE_n}
  localparam logic [3:0] CMD_NOP = 4'b0111;
  localparam logic [3:0] CMD_PRE = 4'b0010;
  localparam logic [3:0] CMD_REF = 4'b0001;
  localparam logic [3:0] CMD_MRS = 4'b0000;
  localparam logic [3:0] CMD_ACT = 4'b0011;
  localparam logic [3:0] CMD_RD  = 4'b0101;
  localparam logic [3:0] CMD_WR  = 4'b0100;
  typedef enum logic [3:0] {
    S_POWER, S_PRE, S_INIT_REF, S_MODE, S_READY, S_COLUMN,
    S_WAIT1, S_WAIT2, S_SAMPLE, S_ACK, S_REFRESH
  } state_e;
  state_e state_q;
  logic [12:0] power_q;
  logic [2:0] init_count_q;
  logic [1:0] delay_q;
  logic [8:0] refresh_q;
  logic [31:0] sample_q;

  assign done_o = (state_q == S_ACK);
  assign rdata_o = sample_q[{addr_i[1:0], 3'd0} +: 8];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= S_POWER;
      power_q <= 13'd0;
      init_count_q <= 3'd0;
      delay_q <= 2'd0;
      refresh_q <= 9'd0;
      init_o <= 1'b0;
      cmd_o <= 4'b1111;
      addr_o <= 11'd0;
      bank_o <= 2'd0;
      dqm_o <= 4'hF;
      drive_o <= 1'b0;
      dq_o <= 32'd0;
      sample_q <= 32'd0;
    end else begin
      cmd_o <= CMD_NOP;
      drive_o <= 1'b0;
      dqm_o <= init_o ? 4'h0 : 4'hF;
      if (init_o) refresh_q <= refresh_q + 9'd1;
      if (delay_q != 2'd0) begin
        delay_q <= delay_q - 2'd1;
      end else begin
        case (state_q)
          S_POWER: begin
            // 8192 clocks = 303 us with CKE asserted and DQM masked.
            power_q <= power_q + 13'd1;
            if (&power_q) state_q <= S_PRE;
          end
          S_PRE: begin
            cmd_o <= CMD_PRE;
            addr_o <= 11'h400;
            delay_q <= 2'd2;
            state_q <= S_INIT_REF;
          end
          S_INIT_REF: begin
            cmd_o <= CMD_REF;
            init_count_q <= init_count_q + 3'd1;
            delay_q <= 2'd3;
            if (&init_count_q) state_q <= S_MODE;
          end
          S_MODE: begin
            cmd_o <= CMD_MRS;
            addr_o <= 11'h020;
            bank_o <= 2'd0;
            delay_q <= 2'd3;
            state_q <= S_READY;
          end
          S_READY: begin
            init_o <= 1'b1;
            // Finish at most one in-flight transfer before refreshing.
            if (refresh_q >= 9'd319) begin
              cmd_o <= CMD_REF;
              refresh_q <= 9'd0;
              delay_q <= 2'd2;
              state_q <= S_REFRESH;
            end else if (req_i && init_o) begin
              cmd_o <= CMD_ACT;
              bank_o <= addr_i[22:21];
              addr_o <= addr_i[20:10];
              state_q <= S_COLUMN;
            end
          end
          S_REFRESH: state_q <= S_READY;
          S_COLUMN: begin
            cmd_o <= we_i ? CMD_WR : CMD_RD;
            addr_o <= {3'b100, addr_i[9:2]};
            drive_o <= we_i;
            dq_o <= {4{wdata_i}};
            if (we_i) dqm_o <= ~(4'b0001 << addr_i[1:0]);
            state_q <= S_WAIT1;
          end
          S_WAIT1: state_q <= S_WAIT2;
          S_WAIT2: state_q <= S_SAMPLE;
          S_SAMPLE: begin
            // Read data is valid half a cycle after the second SDR rising edge.
            sample_q <= dq_i;
            state_q <= S_ACK;
          end
          S_ACK: state_q <= S_READY;
          default: state_q <= S_POWER;
        endcase
      end
    end
  end
endmodule : xianli32_sdram
`endif
