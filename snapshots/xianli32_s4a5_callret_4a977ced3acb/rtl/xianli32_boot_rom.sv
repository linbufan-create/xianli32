// xianli32_boot_rom.sv -- optional on-chip boot ROM stub for xianli32_soc.
// ASCII only, synthesizable SystemVerilog, no vendor IP, no external init
// file required: the ROM contents are localparam/case constants.
//
// Mapped by xianli32_soc only when BOOT_ROM_ENABLE=1, over the top 64 KiB
// of the 32-bit address space (0xFFFF0000-0xFFFFFFFF). The core resets with
// CS base 0xFFFF0000 and EIP 0xFFF0, i.e. at FFFFFFF0 which is line 0xFFF
// of this ROM. The stub at FFFFFFF0 does `cli; jmp near start` and wraps
// the 16-bit offset to 0x0000, where a short bring-up program initializes
// COM1 and transmits the marker "XIANLI32-SOC-PASS\r\n" using only
// register/immediate operations (real-mode segment loads cannot recreate
// the reset CS base 0xFFFF0000, so the ROM program does not use DS/stack).
//
// Instruction fetch only, same one-cycle line handshake shape as
// xianli32_bringup_ram: ready while idle; a valid request latches the
// 128-bit line and sets rsp.valid for one cycle. Data reads/writes to the
// top 64 KiB are not served by this ROM (they still reach the bring-up RAM).
// Contents are generated from sim/tests/soc_uart_hello.asm assembled with
// -DBOOTROM by scripts/run_soc_uart_bootrom_test.ps1; the script also
// cross-checks these constants against the freshly assembled binary.
`ifndef XIANLI32_BOOT_ROM_SV
`define XIANLI32_BOOT_ROM_SV

// Ports are deliberately plain signals (no package import) so this module
// lints standalone; xianli32_soc packs them into xianli32_imem_rsp_t.
module xianli32_boot_rom (
  input  logic         clk_i,
  input  logic         rst_ni,
  input  logic         imem_req_valid_i,
  input  logic [31:0]  imem_req_addr_i,
  output logic         imem_req_ready_o,
  output logic         imem_rsp_valid_o,
  output logic [127:0] imem_rsp_data_o,
  output logic         imem_rsp_err_o
);

  logic         pending_q;
  logic [127:0] rdata_q;
  logic [127:0] line_c;

  // Return the 16-byte instruction line `line` (byte 0 in bits [7:0]).
  function automatic logic [127:0] rom_line_f(input logic [11:0] line);
    begin
      case (line)
        // file offsets 0x0000-0x000F
        12'h000: rom_line_f = 128'h03F8BAEE80B003FBBAEEC03003F9BAFA;
        // file offsets 0x0010-0x001F
        12'h001: rom_line_f = 128'hBAEE03B003FBBAEEC03003F9BAEE01B0;
        // file offsets 0x0020-0x002F
        12'h002: rom_line_f = 128'h3CEC03FBBAEE03B003FCBAEE07B003FA;
        // file offsets 0x0030-0x003F
        12'h003: rom_line_f = 128'h850F013CEC03F8BAEE83B00159850F03;
        // file offsets 0x0040-0x004F
        12'h004: rom_line_f = 128'hB003FBBA0152850F003CEC03F9BA0154;
        // file offsets 0x0050-0x005F
        12'h005: rom_line_f = 128'hECEEA5B003FFBA014D850F033CECEE03;
        // file offsets 0x0060-0x006F
        12'h006: rom_line_f = 128'h0146850F5A3CECEE5AB00148850FA53C;
        // file offsets 0x0070-0x007F
        12'h007: rom_line_f = 128'hFDBAEE58B003F8BAF87420A8EC03FDBA;
        // file offsets 0x0080-0x008F
        12'h008: rom_line_f = 128'hEC03FDBAEE49B003F8BAF87420A8EC03;
        // file offsets 0x0090-0x009F
        12'h009: rom_line_f = 128'h20A8EC03FDBAEE41B003F8BAF87420A8;
        // file offsets 0x00A0-0x00AF
        12'h00A: rom_line_f = 128'hF87420A8EC03FDBAEE4EB003F8BAF874;
        // file offsets 0x00B0-0x00BF
        12'h00B: rom_line_f = 128'hF8BAF87420A8EC03FDBAEE4CB003F8BA;
        // file offsets 0x00C0-0x00CF
        12'h00C: rom_line_f = 128'hB003F8BAF87420A8EC03FDBAEE49B003;
        // file offsets 0x00D0-0x00DF
        12'h00D: rom_line_f = 128'hEE32B003F8BAF87420A8EC03FDBAEE33;
        // file offsets 0x00E0-0x00EF
        12'h00E: rom_line_f = 128'hFDBAEE2DB003F8BAF87420A8EC03FDBA;
        // file offsets 0x00F0-0x00FF
        12'h00F: rom_line_f = 128'hEC03FDBAEE53B003F8BAF87420A8EC03;
        // file offsets 0x0100-0x010F
        12'h010: rom_line_f = 128'h20A8EC03FDBAEE4FB003F8BAF87420A8;
        // file offsets 0x0110-0x011F
        12'h011: rom_line_f = 128'hF87420A8EC03FDBAEE43B003F8BAF874;
        // file offsets 0x0120-0x012F
        12'h012: rom_line_f = 128'hF8BAF87420A8EC03FDBAEE2DB003F8BA;
        // file offsets 0x0130-0x013F
        12'h013: rom_line_f = 128'hB003F8BAF87420A8EC03FDBAEE50B003;
        // file offsets 0x0140-0x014F
        12'h014: rom_line_f = 128'hEE53B003F8BAF87420A8EC03FDBAEE41;
        // file offsets 0x0150-0x015F
        12'h015: rom_line_f = 128'hFDBAEE53B003F8BAF87420A8EC03FDBA;
        // file offsets 0x0160-0x016F
        12'h016: rom_line_f = 128'hEC03FDBAEE0DB003F8BAF87420A8EC03;
        // file offsets 0x0170-0x017F
        12'h017: rom_line_f = 128'h40A8EC03FDBAEE0AB003F8BAF87420A8;
        // file offsets 0x0180-0x018F
        12'h018: rom_line_f = 128'hB86638EB55415254B866387420A8F874;
        // file offsets 0x0190-0x019F
        12'h019: rom_line_f = 128'hB86628EBBAD00002B86630EBBAD00001;
        // file offsets 0x01A0-0x01AF
        12'h01A: rom_line_f = 128'hB86618EBBAD00004B86620EBBAD00003;
        // file offsets 0x01B0-0x01BF
        12'h01B: rom_line_f = 128'hB86608EBBAD00006B86610EBBAD00005;
        // file offsets 0x01C0-0x01CF
        12'h01C: rom_line_f = 128'h90909090909090FDEBF400EBBAD00007;
        // file offsets 0xFFF0-0xFFFF: reset stub cli; jmp near 0x0000
        12'hFFF: rom_line_f = 128'h909090909090909090909090000CE9FA;
        // Unprogrammed lines read as NOP fill, matching the image padding.
        default: rom_line_f = {16{8'h90}};
      endcase
    end
  endfunction

  assign line_c             = rom_line_f(imem_req_addr_i[15:4]);
  assign imem_req_ready_o   = !pending_q;
  assign imem_rsp_valid_o   = pending_q;
  assign imem_rsp_data_o    = rdata_q;
  assign imem_rsp_err_o     = 1'b0;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pending_q <= 1'b0;
      rdata_q   <= 128'd0;
    end else if (pending_q) begin
      pending_q <= 1'b0;
    end else if (imem_req_valid_i) begin
      rdata_q   <= line_c;
      pending_q <= 1'b1;
    end
  end

  logic _unused_ok;
  assign _unused_ok = &{1'b0, imem_req_addr_i[31:16], imem_req_addr_i[3:0]};

endmodule : xianli32_boot_rom

`endif // XIANLI32_BOOT_ROM_SV
