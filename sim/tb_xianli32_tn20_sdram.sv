// SDRAM pin-level model for the short x86 sweep and UART, not a timing sign-off.
// Check BL1/CL2 commands, refresh spacing, byte lanes and actual write addresses.
// scripts/run_tn20_sdram.ps1 expects TN20 SDRAM SIM PASS.
module tb_xianli32_tn20_sdram;
  logic [7:0] patch_image [0:51];
  logic [7:0] flat_image [0:145];
  logic clk, reset, tx, rx, led_n, inject;
  logic sclk, cke, cs_n, ras_n, cas_n, we_n;
  logic [10:0] addr;
  logic [1:0] bank;
  logic [3:0] dqm;
  tri [31:0] dq;
  logic [31:0] memory [0:2097151];
  logic [10:0] row_q;
  logic [1:0] bank_q;
  logic [2:0] pipe_q;
  logic [31:0] read_q;
  logic active_q, initialized_q, precharged_q;
  logic [3:0] banks_q;
  int ticks, last_refresh, refs, writes, reads, errors;
  logic [20:0] index_c;
  logic [31:0] expected_c;
  assign expected_c = (32'h1357_9BDF + 32'h9E37_79B9 * {27'd0, writes[6:2]}) ^
                      {32{writes[7]}};
  assign index_c = {bank, row_q, addr[7:0]};
  assign dq = pipe_q[2] ? read_q : 32'bz;

`ifdef XIANLI32_LOADER_TEST
  localparam bit LOADER = 1'b1;
`else
  localparam bit LOADER = 1'b0;
`endif
  localparam int BIT_CLOCKS = LOADER ? 48 : 704;
  xianli32_tn20_sdram #(.UNIFIED(LOADER)) dut (
    .clk_i(clk), .rst_i(reset), .uart_rxd_i(rx), .uart_txd_o(tx), .led_no(led_n),
    .O_sdram_clk(sclk), .O_sdram_cke(cke), .O_sdram_cs_n(cs_n),
    .O_sdram_ras_n(ras_n), .O_sdram_cas_n(cas_n), .O_sdram_wen_n(we_n),
    .O_sdram_addr(addr), .O_sdram_ba(bank), .O_sdram_dqm(dqm), .IO_sdram_dq(dq)
  );
  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  always @(posedge sclk) begin
    if (reset) begin
      ticks <= 0;
      refs <= 0;
      last_refresh <= 0;
      initialized_q <= 0;
      precharged_q <= 0;
      active_q <= 0;
      pipe_q <= 0;
      row_q <= 0;
      bank_q <= 0;
      banks_q <= 0;
      writes <= 0;
      reads <= 0;
      read_q <= 0;
    end else begin
      ticks <= ticks + 1;
      pipe_q <= {pipe_q[1:0], 1'b0};
      if (!cke || (initialized_q && ticks - last_refresh > 420))
        $fatal(1, "FAIL clock or overdue refresh");
      if (dut.drive && (pipe_q[2] || {cs_n,ras_n,cas_n,we_n} != 4'b0100))
        $fatal(1, "FAIL data bus ownership");
      case ({cs_n,ras_n,cas_n,we_n})
        4'b0010: begin
          if (!addr[10] || ticks < 5400) $fatal(1, "FAIL initialization delay/precharge");
          precharged_q <= 1;
        end
        4'b0001: begin
          if (!precharged_q || active_q || (ticks - last_refresh < 2))
            $fatal(1, "FAIL refresh");
          last_refresh <= ticks;
          refs <= refs + 1;
        end
        4'b0000: begin
          if (refs < 8 || addr != 11'h020 || bank != 0) $fatal(1, "FAIL mode");
          initialized_q <= 1;
        end
        4'b0011: begin
          if (!initialized_q || active_q) $fatal(1, "FAIL activation");
          active_q <= 1;
          row_q <= addr;
          bank_q <= bank;
        end
        4'b0100, 4'b0101: begin
          if (!active_q || bank != bank_q || addr[10:8] != 3'b100)
            $fatal(1, "FAIL column or auto-precharge");
          active_q <= 0;
          banks_q[bank] <= 1;
          if (we_n) begin
            if (dqm != 0 || dut.drive) $fatal(1, "FAIL read masks");
            // On the second boot corrupt just DQ0 on the first read.
            read_q <= memory[index_c] ^ ((inject && reads == 0) ? 32'd1 : 32'd0);
            pipe_q[0] <= 1;
            reads <= reads + 1;
          end else begin
            if (!$onehot(~dqm) || !dut.drive) $fatal(1, "FAIL write masks");
            if (!LOADER && writes < 256) begin
              if (index_c != {writes[6:2], 16'd0} || dqm != ~(4'b0001 << writes[1:0]))
                $fatal(1, "FAIL sweep address %d index=%h mask=%h", writes, index_c, dqm);
              if (dq[{writes[1:0], 3'b000} +: 8] !== expected_c[{writes[1:0], 3'b000} +: 8])
                $fatal(1, "FAIL sweep data byte %d", writes);
            end
            for (int i = 0; i < 4; i++) begin
              if (!dqm[i]) memory[index_c][8*i +: 8] <= dq[8*i +: 8];
            end
            writes <= writes + 1;
          end
        end
        4'b1111, 4'b0111: begin end
        default: $fatal(1, "FAIL invalid command");
      endcase
    end
  end

  task automatic check_line(input string expected);
    logic [7:0] b;
    int wait_clocks;
    for (int i = 0; i < expected.len(); i++) begin
      wait_clocks = 0;
      while (tx && wait_clocks < 500000) begin
        @(negedge clk);
        wait_clocks++;
      end
      if (wait_clocks >= 500000)
        $fatal(1, "FAIL timeout ip=%h fault=%b", dut.u_system.ip, dut.u_system.fault);
      repeat (BIT_CLOCKS/2) @(negedge clk);
      if (tx) $fatal(1, "FAIL UART start bit");
      for (int j = 0; j < 8; j++) begin
        repeat (BIT_CLOCKS) @(negedge clk);
        b[j] = tx;
      end
      repeat (BIT_CLOCKS) @(negedge clk);
      if (!tx || b !== expected[i]) begin
        errors++;
        $display("FAIL UART byte %d %h/%h", i, b, expected[i]);
      end
    end
    if (errors == 0) $display("ok %s", expected);
  endtask

  task automatic send_byte(input logic [7:0] value);
    rx = 0;
    repeat (BIT_CLOCKS) @(negedge clk);
    for (int i = 0; i < 8; i++) begin
      rx = value[i];
      repeat (BIT_CLOCKS) @(negedge clk);
    end
    rx = 1;
    repeat (BIT_CLOCKS) @(negedge clk);
  endtask

  task automatic header(input logic [15:0] size, crc);
    send_byte("X");
    send_byte("L");
    send_byte("3");
    send_byte("2");
    send_byte(size[7:0]);
    send_byte(size[15:8]);
    send_byte(crc[7:0]);
    send_byte(crc[15:8]);
    check_line("XL32 SEND\r\n");
  endtask

  task automatic length32(input logic [31:0] size);
    send_byte("X");
    send_byte("L");
    send_byte("3");
    send_byte("3");
    for (int i = 0; i < 4; i++) send_byte(size[i*8 +: 8]);
  endtask

  // Derive the wire CRC bit by bit, independent of the ROM lookup table.
  task automatic check_c(input string path, expected);
    logic [7:0] image [0:4095];
    logic [15:0] crc;
    int fd, count;
    fd = $fopen(path, "rb");
    if (fd == 0) $fatal(1, "FAIL opening C guest");
    count = $fread(image, fd);
    $fclose(fd);
    if (count <= 0 || count >= 4096) $fatal(1, "FAIL C image size");
    crc = 16'hFFFF;
    for (int i = 0; i < count; i++) begin
      crc = crc ^ {8'd0, image[i]};
      for (int j = 0; j < 8; j++)
        crc = (crc >> 1) ^ (crc[0] ? 16'hA001 : 16'd0);
    end
    length32(count);
    send_byte(crc[7:0]);
    send_byte(crc[15:8]);
    check_line("XL32 SEND\r\n");
    for (int i = 0; i < count; i++) send_byte(image[i]);
    check_line({"XL32 RUN\r\n", expected, "\r\nXL32 DONE\r\nXL32 READY\r\n"});
  endtask

  initial begin
    errors = 0;
    inject = 0;
    reset = 1;
    rx = 1;
    repeat (12) @(negedge clk);
    reset = 0;
    if (LOADER) begin
      check_line("XL32 READY\r\n");
      send_byte("?");
      check_line("XL32 READY\r\n");
      header(1, 0);
      send_byte(8'hF4);
      check_line("XL32 CRC\r\nXL32 READY\r\n");
      header(2, 16'h8745);
      send_byte(8'h0F);
      send_byte(8'h0B);
      check_line("XL32 RUN\r\nXL32 FAULT\r\nXL32 READY\r\n");
      header(1, 16'hc7be);
      send_byte(8'hF4);
      check_line("XL32 RUN\r\nXL32 DONE\r\nXL32 READY\r\n");
      if (errors != 0 || led_n || banks_q != 1 || memory[2048][7:0] !== 8'hF4)
        $fatal(1, "FAIL loader state");
      $readmemh("patch.hex", patch_image);
      header(52, 16'h35D5);
      for (int i = 0; i < 52; i++) send_byte(patch_image[i]);
      check_line("XL32 RUN\r\nB\r\nXL32 DONE\r\nXL32 READY\r\n");
      if (errors != 0 || banks_q != 4'b1001 || memory[2097151] !== 32'hE3FF_42B0)
        $fatal(1, "FAIL patched instruction at top of SDRAM");
      length32(32'h007E_E001);
      check_line("XL32 LENGTH\r\nXL32 READY\r\n");
      length32(32'h0100_0001);
      check_line("XL32 LENGTH\r\nXL32 READY\r\n");
      $readmemh("flat32.hex", flat_image);
      length32(146);
      send_byte(8'hB7);
      send_byte(8'h60);
      check_line("XL32 SEND\r\n");
      for (int i = 0; i < 146; i++) send_byte(flat_image[i]);
      check_line("XL32 RUN\r\n32\r\nXL32 DONE\r\nXL32 READY\r\n");
      if (memory[2097151] !== 32'h1234_5678 || memory[2097150] !== 32'h0000_202B)
        $fatal(1, "FAIL 32-bit stack argument or saved return address");
      header(1, 16'hC7BE);
      send_byte(8'hF4);
      check_line("XL32 RUN\r\nXL32 DONE\r\nXL32 READY\r\n");
      check_c("memory.bin", "C memory OK");
      // The second invocation must clear values[] left behind by the first.
      check_c("hello.bin", "Xianli C sum=0xE8");
      check_c("hello.bin", "Xianli C sum=0xE8");
      if (errors != 0) $fatal(1, "FAIL C guest, 32-bit loader or legacy recovery");
      $display("TN20 LOADER SIM PASS");
      $finish;
    end
    check_line("SHORT\r\nW0\r\nR0\r\nW1\r\nR1\r\nDQM OK\r\n");
    check_line("XIANLI32-TN20 PASS 55415254\r\n");
    if (led_n || banks_q != 4'hF || refs < 100 || writes < 256 || reads < 256)
      $fatal(1, "FAIL incomplete coverage");
    for (int i = 0; i < 32; i++) begin
      // The cross-bank unaligned store replaces the word at 0x200000.
      if (memory[i * 65536] !== ((i == 8) ? 32'h55AA_BBCC :
                                 ~(32'h1357_9BDF + 32'h9E37_79B9 * i)))
        $fatal(1, "FAIL wrong stored pattern at slot %d", i);
    end
    repeat (BIT_CLOCKS) @(negedge clk);
    rx = 0;
    repeat (BIT_CLOCKS) @(negedge clk);
    rx = 1;
    repeat (BIT_CLOCKS*8) @(negedge clk);
    check_line("XIANLI32-TN20 PASS 13355775\r\n");
    if (memory[2097151] !== 32'h1335_5775 || errors != 0) $fatal(1, "FAIL last word");
    $display("ok writes=%0d reads=%0d refreshes=%0d", writes, reads, refs);
    reset = 1;
    inject = 1;
    repeat (12) @(negedge clk);
    reset = 0;
    check_line("SHORT\r\nW0\r\nFAIL\r\n00000000 13579BDF 13579BDE \r\n");
    repeat (BIT_CLOCKS) @(negedge clk);
    if (errors != 0 || !dut.u_system.halted || !led_n || reads != 4 || writes != 128)
      $fatal(1, "FAIL corrupted word was not rejected");
    $display("TN20 SDRAM SIM PASS including DQ0 fault detection");
    $finish;
  end
endmodule : tb_xianli32_tn20_sdram
