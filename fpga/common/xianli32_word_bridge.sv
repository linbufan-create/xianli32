// One held compact byte request maps to one aligned word transaction.
// Both reads and writes require a response. The master holds its byte lane
// through done, even if valid stays asserted for the next byte.
`ifndef XIANLI32_WORD_BRIDGE_SV
`define XIANLI32_WORD_BRIDGE_SV
module xianli32_word_bridge (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        req_i,
  input  logic        we_i,
  input  logic [22:0] addr_i,
  input  logic [7:0]  wdata_i,
  output logic        done_o,
  output logic [7:0]  rdata_o,
  output logic        valid_o,
  output logic [20:0] word_addr_o,
  output logic [3:0]  wstrb_o,
  output logic [31:0] word_data_o,
  input  logic        ready_i,
  input  logic        rsp_valid_i,
  input  logic [31:0] rsp_data_i
);
  logic pending_q;
  logic accept_c;

  assign valid_o = rst_ni && req_i && !pending_q;
  assign accept_c = valid_o && ready_i;
  assign done_o = rst_ni && (pending_q || accept_c) && rsp_valid_i;
  assign word_addr_o = addr_i[22:2];
  assign wstrb_o = we_i ? (4'b0001 << addr_i[1:0]) : 4'd0;
  assign word_data_o = {4{wdata_i}};
  assign rdata_o = rsp_data_i[{addr_i[1:0], 3'b000} +: 8];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) pending_q <= 1'b0;
    else if (done_o) pending_q <= 1'b0;
    else if (accept_c) pending_q <= 1'b1;
  end
endmodule : xianli32_word_bridge
`endif
