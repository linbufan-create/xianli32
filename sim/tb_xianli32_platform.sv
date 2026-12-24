// scripts/run_platform.ps1: generic ROM, byte masks, turnaround and cancellation.
// Real XL33 serial traffic. Expected bytes come from NASM and the guest contract.
// The 32-bit guest pushes 0x12345678 and a return address at the top of memory.
module tb_xianli32_platform;
  import xianli32_pkg::*;
  localparam int BIT_CYCLES = 48;
  logic clk;
  logic reset_n;
  logic live;
  logic rx;
  logic tx;
  logic status;
  logic halted;
  logic fault;
  logic rom_valid;
  logic rom_ready;
  logic rom_response;
  logic rom_error;
  logic [11:0] line;
  logic [127:0] rom_data;
  logic [7:0] rom [0:65535];
  logic [7:0] image [0:145];
  logic [31:0] words [0:2097151];
  logic valid;
  logic ready;
  logic response;
  logic [20:0] address;
  logic [3:0] mask;
  logic [31:0] data;
  logic [31:0] result;
  logic slow;
  logic [2:0] delay_q;
  logic [31:0] saved_q;
  logic [56:0] stalled_data_q;
  logic stalled_q;
  logic [11:0] rom_line_q;
  logic rom_busy_q;
  logic saw_halt;
  int ticks;
  int accepts;
  int replies;
  int stalls;
  int image_writes;
  int errors;

  xianli32_platform dut (
    // input
    .clk_i           (clk),
    .rst_ni          (reset_n),
    .uart_rxd_i      (rx),
    .rom_ready_i     (rom_ready),
    .rom_rsp_valid_i (rom_response),
    .rom_rsp_data_i  (rom_data),
    .rom_rsp_err_i   (rom_error),
    .mem_ready_i     (ready),
    .mem_rsp_valid_i (response),
    .mem_rsp_data_i  (result),
    // output
    .platform_rst_no (live),
    .uart_txd_o      (tx),
    .status_o        (status),
    .halted_o        (halted),
    .fault_o         (fault),
    .rom_valid_o     (rom_valid),
    .rom_line_o      (line),
    .mem_valid_o     (valid),
    .mem_word_addr_o (address),
    .mem_wstrb_o     (mask),
    .mem_wdata_o     (data)
  );

  initial begin
    clk = 1'b0;
    forever #5 clk = !clk;
  end
  initial begin
    repeat (4000000) @(posedge clk);
    $fatal(1, "FAIL platform timeout");
  end

  assign rom_ready = !slow || (!rom_busy_q && ticks[1:0] != 2'd0);
  assign rom_response = slow ? rom_busy_q : rom_valid && rom_ready;
  always_comb begin
    for (int k = 0; k < 16; k++)
      rom_data[k*8 +: 8] = rom[{slow ? rom_line_q : line, k[3:0]}];
  end

  assign ready = !slow || (delay_q == 0 && ticks[1:0] == 2'd3);
  assign response = slow ? (delay_q == 1) : valid && ready;
  assign result = slow ? saved_q : words[address];

  always @(posedge clk or negedge live) begin
    if (!live) begin
      ticks <= 0;
      delay_q <= 0;
      stalled_q <= 0;
      stalled_data_q <= 0;
      saved_q <= 0;
      rom_busy_q <= 0;
      rom_line_q <= 0;
      accepts <= 0;
      replies <= 0;
      stalls <= 0;
      image_writes <= 0;
      saw_halt <= 0;
    end else begin
      ticks <= ticks + 1;
      rom_busy_q <= slow && rom_valid && rom_ready;
      if (rom_valid && rom_ready) rom_line_q <= line;
      if (rom_busy_q && rom_valid) $fatal(1, "FAIL duplicate ROM fetch");
      if (fault && !rom_error) $fatal(1, "FAIL guest fault");
      if (halted) saw_halt <= 1;
      if (stalled_q && (!valid || {address,mask,data} !== stalled_data_q))
        $fatal(1, "FAIL unstable request at tick %d", ticks);
      stalled_q <= valid && !ready;
      stalled_data_q <= {address,mask,data};
      if (valid && !ready) stalls <= stalls + 1;
      if (delay_q != 0) begin
        if (valid) $fatal(1, "FAIL reissue during response delay");
        delay_q <= delay_q - 3'd1;
      end
      if (response) replies <= replies + 1;
      if (valid && ready) begin
        accepts <= accepts + 1;
        if (slow) delay_q <= 3'd2 + {1'b0, ticks[3:2]};
        saved_q <= words[address];
        if (mask != 0) begin
          if (!$onehot(mask)) $fatal(1, "FAIL byte strobe");
          if (address >= 2048 && address < 2085) begin
            if (image_writes >= 146 || int'(address) != 2048 + image_writes / 4 ||
                mask !== (4'b0001 << image_writes[1:0]) ||
                data[image_writes[1:0]*8 +: 8] !== image[image_writes])
              $fatal(1, "FAIL payload lane or byte %d", image_writes);
            image_writes <= image_writes + 1;
          end
        end
      end
    end
  end

  always @(posedge clk) begin
    if (valid && ready) begin
      for (int k = 0; k < 4; k++)
        if (mask[k]) words[address][k*8 +: 8] <= data[k*8 +: 8];
    end
  end

  task automatic send_byte(input logic [7:0] value);
    rx = 0;
    repeat (BIT_CYCLES) @(negedge clk);
    for (int i = 0; i < 8; i++) begin
      rx = value[i];
      repeat (BIT_CYCLES) @(negedge clk);
    end
    rx = 1;
    repeat (BIT_CYCLES) @(negedge clk);
  endtask

  task automatic check_line(input string expected);
    logic [7:0] b;
    for (int i = 0; i < expected.len(); i++) begin
      while (tx) @(negedge clk);
      repeat (BIT_CYCLES/2) @(negedge clk);
      if (tx !== 0) $fatal(1, "FAIL start");
      for (int j = 0; j < 8; j++) begin
        repeat (BIT_CYCLES) @(negedge clk);
        b[j] = tx;
      end
      repeat (BIT_CYCLES) @(negedge clk);
      if (tx !== 1 || b !== expected[i]) begin
        errors++;
        $fatal(1, "FAIL serial %h expected %h", b, expected[i]);
      end
    end
  endtask

  task automatic restart(input bit delayed, bad_rom);
    reset_n = 0;
    slow = delayed;
    rom_error = bad_rom;
    repeat (4) @(negedge clk);
    if (live || valid || rom_valid || status || response) $fatal(1, "FAIL reset");
    reset_n = 1;
    @(negedge clk);
    if (live) $fatal(1, "FAIL early release");
    @(negedge clk);
    if (!live) $fatal(1, "FAIL late release");
  endtask

  task automatic check_guest(input bit delayed);
    restart(delayed, 0);
    check_line("XL32 READY\r\n");
    if (!status) $fatal(1, "FAIL ready status");
    send_byte("X");
    send_byte("L");
    send_byte("3");
    send_byte("3");
    send_byte(146);
    repeat (3) send_byte(0);
    send_byte(8'hB7);
    send_byte(8'h60);
    check_line("XL32 SEND\r\n");
    for (int n = 0; n < 146; n++) send_byte(image[n]);
    check_line("XL32 RUN\r\n32\r\nXL32 DONE\r\nXL32 READY\r\n");
    repeat (200) @(negedge clk);
    if (!saw_halt || !status || image_writes != 146 || accepts != replies ||
        (delayed && stalls == 0) || (!delayed && stalls != 0) ||
        words[2097151] !== 32'h1234_5678 || words[2097150] !== 32'h0000_202B)
      $fatal(1, "FAIL completion or stack");
    $display("ok delayed=%b accepted=%0d replies=%0d stalls=%0d", delayed, accepts, replies, stalls);
  endtask

  initial begin
    int fd;
    errors = 0;
    rx = 1;
    fd = $fopen("rom.bin", "rb");
    if (fd == 0 || $fread(rom, fd) != 65536) $fatal(1, "FAIL ROM");
    $fclose(fd);
    fd = $fopen("flat32.bin", "rb");
    if (fd == 0 || $fread(image, fd) != 146) $fatal(1, "FAIL guest");
    $fclose(fd);
    restart(0, 1);
    repeat (20) @(negedge clk);
    if (!fault) $fatal(1, "FAIL ROM error did not halt");
    restart(1, 0);
    while (delay_q == 0) @(negedge clk);
    if (accepts != 1 || replies != 0) $fatal(1, "FAIL reset injection point");
    check_guest(0);
    check_guest(1);
    if (errors == 0) $display("PLATFORM PASS");
    $finish;
  end
endmodule : tb_xianli32_platform
