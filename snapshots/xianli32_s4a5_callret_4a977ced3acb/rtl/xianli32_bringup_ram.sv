// xianli32_bringup_ram.sv -- on-chip bring-up RAM for the M0 SoC skeleton.
// NOT the final Linux main memory and NOT an SDRAM/DDR controller. It is a
// small, vendor-independent dual-port array used to prove the core/SoC wiring
// in simulation. The default 2^MEM_AW 32-bit words = 256 KiB is parameterized;
// byte addresses wrap modulo the array size. Four 32-bit banks implement one
// 16-byte instruction line read per imem request and one byte-enabled data
// word per dmem request. Both ports return their response one cycle after the
// request handshake. dmem responses are right-justified and zero-extended
// according to size; wdata is right-justified on input and shifted into lanes
// by be. dmem size=2'b11 is an atomic 8-byte write: on the accepting edge both
// 32-bit words (wdata at addr, wdata_hi at addr+4) are written together when
// addr is 8-byte aligned and be=4'b1111; any other size=3 request (read,
// misaligned, partial be) commits no byte and returns err=1. There is no
// failure injection inside this RAM: a well-formed atomic write always commits
// all 8 bytes on one edge. ASCII only.

module xianli32_bringup_ram
  import xianli32_pkg::*;
#(
  parameter int MEM_AW = 16
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  // Simulation / bring-up preload port, word address, full 32-bit writes.
  input  logic             boot_we_i,
  input  logic [MEM_AW-1:0] boot_waddr_i,
  input  logic [31:0]      boot_wdata_i,
  input  xianli32_imem_req_t imem_req_i,
  output logic             imem_req_ready_o,
  output xianli32_imem_rsp_t imem_rsp_o,
  input  xianli32_dmem_req_t dmem_req_i,
  output logic             dmem_req_ready_o,
  output xianli32_dmem_rsp_t dmem_rsp_o
);

  localparam int ROW_AW  = MEM_AW - 2;
  localparam int ROWS    = 1 << ROW_AW;
  localparam int BYTE_AW = MEM_AW + 2;

  logic [31:0] bank0 [0:ROWS-1];
  logic [31:0] bank1 [0:ROWS-1];
  logic [31:0] bank2 [0:ROWS-1];
  logic [31:0] bank3 [0:ROWS-1];

  logic        imem_pending_q;
  logic [127:0] imem_rdata_q;
  logic        dmem_pending_q;
  logic [31:0] dmem_rdata_q;
  logic        dmem_err_q;

  assign imem_req_ready_o = !imem_pending_q;
  assign imem_rsp_o.valid = imem_pending_q;
  assign imem_rsp_o.data  = imem_rdata_q;
  assign imem_rsp_o.err   = 1'b0;

  assign dmem_req_ready_o = !dmem_pending_q;
  assign dmem_rsp_o.valid = dmem_pending_q;
  assign dmem_rsp_o.rdata = dmem_rdata_q;
  assign dmem_rsp_o.err   = dmem_err_q;

  logic        dmsel;
  logic [1:0]  dbank;
  logic [ROW_AW-1:0] drow;
  logic [ROW_AW-1:0] irow;
  logic        dacc;
  logic [31:0] dwrite_aligned;
  logic [31:0] dword_raw;
  logic [31:0] dword_shifted;
  logic [31:0] dsize_mask;
  logic        datomic_bad;

  assign dacc = dmem_req_i.valid && dmem_req_ready_o;
  assign dmsel = dmem_req_i.write;
  assign datomic_bad = (dmem_req_i.size == 2'b11) &&
                       !(dmem_req_i.write && (dmem_req_i.be == 4'b1111) &&
                         (dmem_req_i.addr[2:0] == 3'b000));
  assign dbank = dmem_req_i.addr[3:2];
  assign drow  = dmem_req_i.addr[BYTE_AW-1:4];
  assign irow  = imem_req_i.addr[BYTE_AW-1:4];
  assign dwrite_aligned = dmem_req_i.wdata << {dmem_req_i.addr[1:0], 3'b000};

  always_comb begin
    case (dbank)
      2'd0: dword_raw = bank0[drow];
      2'd1: dword_raw = bank1[drow];
      2'd2: dword_raw = bank2[drow];
      default: dword_raw = bank3[drow];
    endcase
  end
  assign dword_shifted = dword_raw >> {dmem_req_i.addr[1:0], 3'b000};
  always_comb begin
    case (dmem_req_i.size)
      2'd0: dsize_mask = 32'h0000_00FF;
      2'd1: dsize_mask = 32'h0000_FFFF;
      default: dsize_mask = 32'hFFFF_FFFF;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      imem_pending_q <= 1'b0;
      imem_rdata_q   <= 128'd0;
      dmem_pending_q <= 1'b0;
      dmem_rdata_q   <= 32'd0;
      dmem_err_q     <= 1'b0;
    end else begin
      if (imem_pending_q) begin
        imem_pending_q <= 1'b0;
      end else if (imem_req_i.valid) begin
        imem_rdata_q <= {bank3[irow], bank2[irow], bank1[irow], bank0[irow]};
        imem_pending_q <= 1'b1;
      end
      if (dmem_pending_q) begin
        dmem_pending_q <= 1'b0;
      end else if (dmem_req_i.valid) begin
        dmem_err_q <= datomic_bad;
        if (dmsel || (dmem_req_i.size == 2'b11) || datomic_bad) begin
          dmem_rdata_q <= 32'd0;
        end else begin
          dmem_rdata_q <= dword_shifted & dsize_mask;
        end
        dmem_pending_q <= 1'b1;
      end
    end
  end

  // Storage writes: bring-up preload plus byte-enabled data writes.
  always_ff @(posedge clk_i) begin
    if (boot_we_i) begin
      case (boot_waddr_i[1:0])
        2'd0: bank0[boot_waddr_i[MEM_AW-1:2]] <= boot_wdata_i;
        2'd1: bank1[boot_waddr_i[MEM_AW-1:2]] <= boot_wdata_i;
        2'd2: bank2[boot_waddr_i[MEM_AW-1:2]] <= boot_wdata_i;
        default: bank3[boot_waddr_i[MEM_AW-1:2]] <= boot_wdata_i;
      endcase
    end
    if (dacc && dmsel) begin
      if (dmem_req_i.size == 2'b11) begin
        if (!datomic_bad) begin
          if (dmem_req_i.addr[3]) begin
            bank2[drow] <= dmem_req_i.wdata;
            bank3[drow] <= dmem_req_i.wdata_hi;
          end else begin
            bank0[drow] <= dmem_req_i.wdata;
            bank1[drow] <= dmem_req_i.wdata_hi;
          end
        end
      end else case (dbank)
        2'd0: begin
          if (dmem_req_i.be[0]) bank0[drow][7:0]   <= dwrite_aligned[7:0];
          if (dmem_req_i.be[1]) bank0[drow][15:8]  <= dwrite_aligned[15:8];
          if (dmem_req_i.be[2]) bank0[drow][23:16] <= dwrite_aligned[23:16];
          if (dmem_req_i.be[3]) bank0[drow][31:24] <= dwrite_aligned[31:24];
        end
        2'd1: begin
          if (dmem_req_i.be[0]) bank1[drow][7:0]   <= dwrite_aligned[7:0];
          if (dmem_req_i.be[1]) bank1[drow][15:8]  <= dwrite_aligned[15:8];
          if (dmem_req_i.be[2]) bank1[drow][23:16] <= dwrite_aligned[23:16];
          if (dmem_req_i.be[3]) bank1[drow][31:24] <= dwrite_aligned[31:24];
        end
        2'd2: begin
          if (dmem_req_i.be[0]) bank2[drow][7:0]   <= dwrite_aligned[7:0];
          if (dmem_req_i.be[1]) bank2[drow][15:8]  <= dwrite_aligned[15:8];
          if (dmem_req_i.be[2]) bank2[drow][23:16] <= dwrite_aligned[23:16];
          if (dmem_req_i.be[3]) bank2[drow][31:24] <= dwrite_aligned[31:24];
        end
        default: begin
          if (dmem_req_i.be[0]) bank3[drow][7:0]   <= dwrite_aligned[7:0];
          if (dmem_req_i.be[1]) bank3[drow][15:8]  <= dwrite_aligned[15:8];
          if (dmem_req_i.be[2]) bank3[drow][23:16] <= dwrite_aligned[23:16];
          if (dmem_req_i.be[3]) bank3[drow][31:24] <= dwrite_aligned[31:24];
        end
      endcase
    end
  end

  logic _unused_ok;
  assign _unused_ok = &{1'b0, imem_req_i.bypass, imem_req_i.addr[3:0],
                        dmem_req_i.bypass};

endmodule : xianli32_bringup_ram
