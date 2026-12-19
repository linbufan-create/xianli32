// xianli32_mem.sv -- byte-lane memory access engine for Xianli-32 (M1).
// Accepts an x86 little-endian operand of width 8/16/32 and drives naturally
// aligned dmem requests. Aligned operands use one request with the native
// size; misaligned 2-byte operands use two byte requests and misaligned
// 4-byte operands use four byte requests. wdata is right-justified on the
// bus; be selects lanes inside the aligned 32-bit word addressed by addr.
// WIDTH_64 is a single atomic 8-byte write: size=2'b11, addr aligned to 8,
// be=4'b1111, wdata=low dword, wdata_hi=high dword. It is never split and
// completes (or errors) as one transaction.
// ASCII only.

module xianli32_mem
  import xianli32_pkg::*;
(
  input  logic            clk_i,
  input  logic            rst_ni,
  input  logic            start_i,
  input  logic            write_i,
  input  xianli32_width_e width_i,
  input  logic [31:0]     addr_i,
  input  logic [31:0]     wdata_i,
  input  logic [31:0]     wdata_hi_i,
  input  logic            flush_i,
  output xianli32_dmem_req_t dmem_req_o,
  input  logic            dmem_req_ready_i,
  input  xianli32_dmem_rsp_t dmem_rsp_i,
  output logic            busy_o,
  output logic            done_o,
  output logic [31:0]     rdata_o,
  output logic            err_o
);

  typedef enum logic [1:0] {M_IDLE, M_REQ, M_WAIT} mstate_e;
  mstate_e state_q;

  logic        write_q;
  xianli32_width_e width_q;
  logic [31:0] addr_q;
  logic [31:0] wdata_q;
  logic [31:0] wdata_hi_q;
  logic        split_q;
  logic [2:0]  idx_q;
  logic [31:0] accum_q;

  logic [3:0]  nbytes;
  logic [3:0]  be_mask;
  logic [31:0] cur_addr;
  logic [7:0]  cur_byte;
  logic [31:0] rsp_word;
  logic [3:0]  last_idx;

  always_comb begin
    case (width_i)
      WIDTH_8:  nbytes = 4'd1;
      WIDTH_16: nbytes = 4'd2;
      WIDTH_32: nbytes = 4'd4;
      default:  nbytes = 4'd8;
    endcase
  end

  always_comb begin
    cur_addr = split_q ? (addr_q + {29'd0, idx_q}) : addr_q;
    cur_byte = 8'(wdata_q >> {idx_q, 3'b000});
    be_mask  = 4'b1111;
    dmem_req_o.valid  = (state_q == M_REQ);
    dmem_req_o.write  = write_q;
    dmem_req_o.addr   = cur_addr;
    dmem_req_o.wdata  = wdata_q;
    dmem_req_o.wdata_hi = 32'd0;
    dmem_req_o.bypass = 1'b0;
    dmem_req_o.size   = 2'd0;
    dmem_req_o.be     = 4'b0000;
    if (split_q) begin
      dmem_req_o.size  = 2'd0;
      dmem_req_o.be    = 4'b0001 << cur_addr[1:0];
      dmem_req_o.wdata = {24'd0, cur_byte};
    end else if (width_q == WIDTH_64) begin
      dmem_req_o.size     = 2'b11;
      dmem_req_o.be       = 4'b1111;
      dmem_req_o.wdata    = wdata_q;
      dmem_req_o.wdata_hi = wdata_hi_q;
    end else begin
      dmem_req_o.size = width_q;
      case (width_q)
        WIDTH_8:  be_mask = 4'b0001;
        WIDTH_16: be_mask = 4'b0011;
        default:  be_mask = 4'b1111;
      endcase
      dmem_req_o.be = be_mask << addr_q[1:0];
      case (width_q)
        WIDTH_8:  dmem_req_o.wdata = {24'd0, wdata_q[7:0]};
        WIDTH_16: dmem_req_o.wdata = {16'd0, wdata_q[15:0]};
        default:  dmem_req_o.wdata = wdata_q;
      endcase
    end
  end

  assign last_idx = nbytes - 4'd1;
  assign busy_o   = (state_q != M_IDLE);
  assign rsp_word = dmem_rsp_i.rdata;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= M_IDLE;
      write_q <= 1'b0;
      width_q <= WIDTH_8;
      addr_q  <= 32'd0;
      wdata_q <= 32'd0;
      wdata_hi_q <= 32'd0;
      split_q <= 1'b0;
      idx_q   <= 3'd0;
      accum_q <= 32'd0;
      done_o  <= 1'b0;
      rdata_o <= 32'd0;
      err_o   <= 1'b0;
    end else if (flush_i) begin
      // Abort an in-flight (possibly multi-byte) access after a precise #PF.
      state_q <= M_IDLE;
      done_o  <= 1'b0;
      err_o   <= 1'b0;
    end else begin
      done_o <= 1'b0;
      err_o  <= 1'b0;
      case (state_q)
        M_IDLE: begin
          if (start_i) begin
            write_q <= write_i;
            width_q <= width_i;
            addr_q  <= addr_i;
            wdata_q <= wdata_i;
            wdata_hi_q <= wdata_hi_i;
            idx_q   <= 3'd0;
            accum_q <= 32'd0;
            rdata_o <= 32'd0;
            if (width_i == WIDTH_64) begin
              split_q <= 1'b0;
            end else if (width_i == WIDTH_16) begin
              split_q <= addr_i[0];
            end else if (width_i == WIDTH_32) begin
              split_q <= (addr_i[1:0] != 2'b00);
            end else begin
              split_q <= 1'b0;
            end
            state_q <= M_REQ;
          end
        end
        M_REQ: begin
          if (dmem_req_ready_i) begin
            if (dmem_rsp_i.valid) begin
              if (dmem_rsp_i.err) begin
                err_o   <= 1'b1;
                done_o  <= 1'b1;
                rdata_o <= 32'd0;
                state_q <= M_IDLE;
              end else if (split_q && ({1'b0, idx_q} != last_idx)) begin
                accum_q <= accum_q | ({24'd0, rsp_word[7:0]} << (8 * idx_q));
                idx_q   <= idx_q + 3'd1;
                state_q <= M_REQ;
              end else begin
                if (split_q) begin
                  rdata_o <= accum_q | ({24'd0, rsp_word[7:0]} << (8 * idx_q));
                end else begin
                  case (width_q)
                    WIDTH_8:  rdata_o <= {24'd0, rsp_word[7:0]};
                    WIDTH_16: rdata_o <= {16'd0, rsp_word[15:0]};
                    default:  rdata_o <= rsp_word;
                  endcase
                end
                done_o  <= 1'b1;
                err_o   <= 1'b0;
                state_q <= M_IDLE;
              end
            end else begin
              state_q <= M_WAIT;
            end
          end
        end
        M_WAIT: begin
          if (dmem_rsp_i.valid) begin
            if (dmem_rsp_i.err) begin
              err_o   <= 1'b1;
              done_o  <= 1'b1;
              rdata_o <= 32'd0;
              state_q <= M_IDLE;
            end else if (split_q && ({1'b0, idx_q} != last_idx)) begin
              accum_q <= accum_q | ({24'd0, rsp_word[7:0]} << (8 * idx_q));
              idx_q   <= idx_q + 3'd1;
              state_q <= M_REQ;
            end else begin
              if (split_q) begin
                rdata_o <= accum_q | ({24'd0, rsp_word[7:0]} << (8 * idx_q));
              end else begin
                case (width_q)
                  WIDTH_8:  rdata_o <= {24'd0, rsp_word[7:0]};
                  WIDTH_16: rdata_o <= {16'd0, rsp_word[15:0]};
                  default:  rdata_o <= rsp_word;
                endcase
              end
              done_o  <= 1'b1;
              err_o   <= 1'b0;
              state_q <= M_IDLE;
            end
          end
        end
        default: state_q <= M_IDLE;
      endcase
    end
  end

endmodule : xianli32_mem
