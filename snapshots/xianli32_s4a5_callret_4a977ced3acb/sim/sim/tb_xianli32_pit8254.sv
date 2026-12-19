// tb_xianli32_pit8254.sv -- self-checking unit testbench for xianli32_pit8254.
// ASCII only. Verilator --binary --timing.
//
// Tick convention used by the checks: tick(n) asserts clk_en_i for n clk_i
// cycles; out_o is inspected after the last of those n rising edges.

module tb_xianli32_pit8254;

  logic       clk;
  logic       rst_n;
  logic       cs;
  logic       we;
  logic [1:0] addr;
  logic [7:0] wdata;
  logic [7:0] rdata;
  logic       clk_en;
  logic [2:0] gate;
  logic [2:0] out;
  logic       irq;

  always #5 clk = ~clk;

  xianli32_pit8254 dut (
    .clk_i   (clk),
    .rst_ni  (rst_n),
    .cs_i    (cs),
    .we_i    (we),
    .addr_i  (addr),
    .wdata_i (wdata),
    .rdata_o (rdata),
    .clk_en_i(clk_en),
    .gate_i  (gate),
    .out_o   (out),
    .irq_o   (irq)
  );

  int checks = 0;
  int errors = 0;

  // Generic expected-value checks.
  task automatic chk(input string name, input logic got, input logic exp);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL [%0t] %s: got %b expected %b", $time, name, got, exp);
      end
    end
  endtask

  task automatic chk8(input string name, input logic [7:0] got, input logic [7:0] exp);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL [%0t] %s: got 0x%02h expected 0x%02h", $time, name, got, exp);
      end
    end
  endtask

  // One-cycle register write. Returns at the negedge after the write edge.
  task automatic pit_write(input logic [1:0] a, input logic [7:0] d);
    begin
      @(negedge clk);
      clk_en = 1'b0;
      cs     = 1'b1;
      we     = 1'b1;
      addr   = a;
      wdata  = d;
      @(posedge clk);
      @(negedge clk);
      cs     = 1'b0;
      we     = 1'b0;
      addr   = 2'd0;
      wdata  = 8'h00;
    end
  endtask

  // One-cycle register read: rdata is combinational, sample it in the cycle.
  task automatic pit_read(input logic [1:0] a, output logic [7:0] d);
    begin
      @(negedge clk);
      clk_en = 1'b0;
      cs     = 1'b1;
      we     = 1'b0;
      addr   = a;
      wdata  = 8'h00;
      #1;
      d = rdata;
      @(posedge clk);
      @(negedge clk);
      cs     = 1'b0;
      addr   = 2'd0;
    end
  endtask

  // Apply n count ticks. Returns at the negedge after the n-th tick edge.
  task automatic tick(input int unsigned n);
    begin
      @(negedge clk);
      cs    = 1'b0;
      we    = 1'b0;
      clk_en = 1'b1;
      repeat (n) @(posedge clk);
      @(negedge clk);
      clk_en = 1'b0;
    end
  endtask

  // Write a LSB-then-MSB count to a channel.
  task automatic load_count(input logic [1:0] ch, input logic [15:0] n);
    begin
      pit_write(ch, n[7:0]);
      pit_write(ch, n[15:8]);
    end
  endtask

  // Counter latch command + two reads (LSB then MSB) of channel ch.
  task automatic latch_read(input logic [1:0] ch, output logic [15:0] val);
    logic [7:0] lo, hi;
    begin
      pit_write(2'd3, {ch, 6'b000000});   // SC = ch, RW = 00 (counter latch)
      pit_read(ch, lo);
      pit_read(ch, hi);
      val = {hi, lo};
    end
  endtask

  logic [7:0]  r;
  logic [15:0] v;
  logic [7:0]  seq8;
  logic [9:0]  seq10;
  int          hi_count;

  initial begin
    clk    = 1'b0;
    rst_n  = 1'b0;
    cs     = 1'b0;
    we     = 1'b0;
    addr   = 2'd0;
    wdata  = 8'h00;
    clk_en = 1'b0;
    gate   = 3'b000;
    repeat (3) @(negedge clk);
    // ---- A: reset state ----
    chk8("A reset out_o", {5'b0, out}, 8'h07);
    chk("A reset irq_o mirrors out[0]", irq, 1'b1);
    chk8("A reset rdata_o", rdata, 8'h00);

    rst_n = 1'b1;
    @(negedge clk);
    // Open all gates and give one tick so gate history is "open" everywhere.
    gate = 3'b111;
    tick(1);
    chk8("A after reset+1 tick out_o", {5'b0, out}, 8'h07);
    chk("A after reset+1 tick irq_o", irq, 1'b1);
    pit_read(2'd3, r);
    chk8("A read of control address returns 0", r, 8'h00);

    // ---- B: mode 0, LSB then MSB, terminal count, OUT held ----
    pit_write(2'd3, 8'h30);                 // ch0, LSB then MSB, mode 0, binary
    chk("B mode0 ctrl clears out0", out[0], 1'b0);
    chk("B mode0 ctrl leaves out[2:1]", (out[2:1] == 2'b11), 1'b1);
    pit_write(2'd0, 8'h05);                 // LSB = 0x05
    chk("B after LSB write out0 low", out[0], 1'b0);
    pit_write(2'd0, 8'h00);                 // MSB = 0x00 -> N = 5
    tick(4);
    chk("B mode0 N=5: after 4 ticks out0 low", out[0], 1'b0);
    chk("B mode0 N=5: after 4 ticks irq low", irq, 1'b0);
    tick(1);
    chk("B mode0 N=5: after 5 ticks out0 high", out[0], 1'b1);
    chk("B mode0 N=5: after 5 ticks irq high", irq, 1'b1);
    tick(20);
    chk("B mode0: out0 stays high after terminal count", out[0], 1'b1);
    chk("B mode0: irq stays high after terminal count", irq, 1'b1);

    // ---- C: writing a new count takes effect immediately (mode 0) ----
    pit_write(2'd0, 8'h03);                 // LSB only so far
    chk("C new count write clears out0", out[0], 1'b0);
    pit_write(2'd0, 8'h00);                 // N = 3
    tick(2);
    chk("C new count 3: after 2 ticks out0 low", out[0], 1'b0);
    tick(1);
    chk("C new count 3: after 3 ticks out0 high", out[0], 1'b1);

    // ---- D: mode 2 rate generator, period N = 6 ----
    pit_write(2'd3, 8'h34);                 // ch0, LSB then MSB, mode 2
    chk("D mode2 ctrl sets out0 high", out[0], 1'b1);
    load_count(2'd0, 16'd6);
    chk("D mode2 load keeps out0 high", out[0], 1'b1);
    hi_count = 0;
    for (int i = 1; i <= 18; i++) begin
      tick(1);
      chk($sformatf("D mode2 N=6 tick %0d out0", i), out[0], (i % 6 == 0) ? 1'b1 : 1'b0);
      chk($sformatf("D mode2 N=6 tick %0d irq mirrors out[0]", i), irq, out[0]);
      if (out[0]) hi_count = hi_count + 1;
    end
    chk($sformatf("D mode2 N=6: 3 high ticks in 18 (got %0d)", hi_count), (hi_count == 3), 1'b1);

    // ---- E: counter latch and MSB/LSB readback ----
    pit_write(2'd3, 8'h34);
    load_count(2'd0, 16'h0300);             // N = 768
    tick(266);                              // count = 768 - 266 = 502 = 0x01F6
    chk("E after 266 ticks out0 low (counting)", out[0], 1'b0);
    pit_write(2'd3, 8'h00);                 // counter latch ch0
    pit_read(2'd0, r);
    chk8("E latch snapshot LSB = 0xF6", r, 8'hF6);
    tick(256);                              // count = 502 - 256 = 246 = 0x00F6
    pit_read(2'd0, r);
    chk8("E armed snapshot refreshed: MSB now 0x00", r, 8'h00);
    // Snapshot is frozen now (arm cleared by the MSB read).
    tick(1);                                // count = 245 = 0x00F5, no new latch
    pit_read(2'd0, r);
    chk8("E frozen snapshot LSB still 0xF6", r, 8'hF6);
    pit_read(2'd0, r);
    chk8("E frozen snapshot MSB still 0x00", r, 8'h00);
    // A new latch command captures the current count 245 = 0x00F5.
    pit_write(2'd3, 8'h00);
    pit_read(2'd0, r);
    chk8("E new latch LSB = 0xF5", r, 8'hF5);
    pit_read(2'd0, r);
    chk8("E new latch MSB = 0x00", r, 8'h00);
    chk("E counter never reached terminal count (out0 low)", out[0], 1'b0);

    // ---- F: rewrite count while running (mode 2) ----
    pit_write(2'd3, 8'h34);
    load_count(2'd0, 16'd4);
    tick(2);                                // 4 -> 3 -> 2, out low after tick 1
    chk("F mode2 N=4: after 2 ticks out0 low", out[0], 1'b0);
    load_count(2'd0, 16'd3);                // new count mid-run
    chk("F rewrite N=3 drives out0 high", out[0], 1'b1);
    tick(2);
    chk("F rewritten N=3: after 2 ticks out0 low", out[0], 1'b0);
    tick(1);
    chk("F rewritten N=3: after 3 ticks out0 high", out[0], 1'b1);
    tick(1);
    chk("F rewritten N=3: after 4 ticks out0 low", out[0], 1'b0);

    // F2: LSB-only access mode on ch2 (control 0x94)
    pit_write(2'd3, 8'h94);
    chk("F2 ch2 LSB-only mode2 ctrl sets out2 high", out[2], 1'b1);
    pit_write(2'd2, 8'h03);                 // LSB only: N = 3, high byte cleared
    chk("F2 ch2 LSB-only write keeps out2 high", out[2], 1'b1);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 1 out2 low", out[2], 1'b0);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 2 out2 low", out[2], 1'b0);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 3 out2 high", out[2], 1'b1);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 4 out2 low", out[2], 1'b0);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 5 out2 low", out[2], 1'b0);
    tick(1); chk("F2 ch2 LSB-only N=3 tick 6 out2 high", out[2], 1'b1);
    tick(1);                                // count 3 -> 2
    chk("F2 ch2 LSB-only N=3 tick 7 out2 low", out[2], 1'b0);
    latch_read(2'd2, v);
    chk8("F2 ch2 LSB-only latch readback = 0x0002", v[7:0], 8'h02);
    chk8("F2 ch2 LSB-only latch high byte zero", v[15:8], 8'h00);

    // F3: MSB-only access mode on ch1 (control 0x64)
    pit_write(2'd3, 8'h64);
    chk("F3 ch1 MSB-only mode2 ctrl sets out1 high", out[1], 1'b1);
    pit_write(2'd1, 8'h02);                 // MSB only: N = 0x0200
    latch_read(2'd1, v);
    chk8("F3 ch1 MSB-only latch LSB = 0x00", v[7:0], 8'h00);
    chk8("F3 ch1 MSB-only latch MSB = 0x02", v[15:8], 8'h02);
    tick(1);                                // count 0x0200 -> 0x01FF
    chk("F3 ch1 MSB-only after 1 tick out1 low", out[1], 1'b0);
    latch_read(2'd1, v);
    chk8("F3 ch1 MSB-only tick1 latch LSB = 0xFF", v[7:0], 8'hFF);
    chk8("F3 ch1 MSB-only tick1 latch MSB = 0x01", v[15:8], 8'h01);

    // ---- G: mode 3 square wave ----
    // ch1, N = 5: high 3 ticks, low 2 ticks -> t1..t10 = 1,1,0,0,1,1,1,0,0,1
    pit_write(2'd3, 8'h76);                 // ch1, LSB then MSB, mode 3
    chk("G ch1 mode3 ctrl sets out1 high", out[1], 1'b1);
    load_count(2'd1, 16'd5);
    chk("G ch1 mode3 load keeps out1 high", out[1], 1'b1);
    seq10 = 10'b10_0111_0011;
    hi_count = 0;
    for (int i = 0; i < 40; i++) begin
      tick(1);
      chk($sformatf("G ch1 mode3 N=5 tick %0d out1", i + 1), out[1], seq10[i % 10]);
      if (out[1]) hi_count = hi_count + 1;
    end
    chk($sformatf("G ch1 mode3 N=5: 24 high ticks in 40 (got %0d)", hi_count), (hi_count == 24), 1'b1);

    // ch2, N = 4: high 2 ticks, low 2 ticks -> t1..t8 = 1,0,0,1,1,0,0,1
    pit_write(2'd3, 8'hB6);                 // ch2, LSB then MSB, mode 3
    chk("G ch2 mode3 ctrl sets out2 high", out[2], 1'b1);
    load_count(2'd2, 16'd4);
    chk("G ch2 mode3 load keeps out2 high", out[2], 1'b1);
    seq8 = 8'b1001_1001;
    hi_count = 0;
    for (int i = 0; i < 40; i++) begin
      tick(1);
      chk($sformatf("G ch2 mode3 N=4 tick %0d out2", i + 1), out[2], seq8[i % 8]);
      if (out[2]) hi_count = hi_count + 1;
    end
    chk($sformatf("G ch2 mode3 N=4: 20 high ticks in 40 (got %0d)", hi_count), (hi_count == 20), 1'b1);

    // ---- H: mode 4 software triggered strobe (single rising OUT edge) ----
    pit_write(2'd3, 8'hB8);                 // ch2, LSB then MSB, mode 4
    chk("H ch2 mode4 ctrl drives out2 low", out[2], 1'b0);
    load_count(2'd2, 16'd4);
    chk("H ch2 mode4 load keeps out2 low", out[2], 1'b0);
    for (int i = 1; i <= 12; i++) begin
      tick(1);
      chk($sformatf("H ch2 mode4 N=4 tick %0d out2", i), out[2], (i >= 4) ? 1'b1 : 1'b0);
    end
    // A new count re-arms the strobe: OUT low, next edge after N=2 ticks.
    load_count(2'd2, 16'd2);
    chk("H ch2 mode4 rewrite N=2 drives out2 low", out[2], 1'b0);
    tick(1);
    chk("H ch2 mode4 N=2 tick 1 out2 low", out[2], 1'b0);
    for (int i = 2; i <= 8; i++) begin
      tick(1);
      chk($sformatf("H ch2 mode4 N=2 tick %0d out2 stays high", i), out[2], 1'b1);
    end

    // ---- I: GATE behavior ----
    // I1: mode 0 on ch0, gate low pauses the counter, stays low, resumes.
    pit_write(2'd3, 8'h30);
    load_count(2'd0, 16'd5);
    tick(2);                                // count 5 -> 3
    chk("I1 mode0 ch0 tick 2 out0 low", out[0], 1'b0);
    @(negedge clk);
    gate[0] = 1'b0;
    tick(4);
    chk("I1 gate[0] low: out0 stays low for 4 ticks", out[0], 1'b0);
    latch_read(2'd0, v);
    chk8("I1 gate[0] low: counter held at 3 (LSB)", v[7:0], 8'h03);
    chk8("I1 gate[0] low: counter held at 3 (MSB)", v[15:8], 8'h00);
    @(negedge clk);
    gate[0] = 1'b1;
    tick(2);
    chk("I1 gate[0] high: 2 ticks later out0 still low", out[0], 1'b0);
    tick(1);
    chk("I1 gate[0] high: 3rd tick later out0 high", out[0], 1'b1);

    // I2: mode 2 on ch0, gate low forces OUT high and freezes the counter;
    // rising GATE restarts from the reload value N = 4.
    pit_write(2'd3, 8'h34);
    load_count(2'd0, 16'd4);
    tick(1);                                // count 4 -> 3, out0 low
    chk("I2 mode2 ch0 tick 1 out0 low", out[0], 1'b0);
    @(negedge clk);
    gate[0] = 1'b0;
    tick(1);
    chk("I2 gate[0] low forces out0 high", out[0], 1'b1);
    tick(2);
    chk("I2 gate[0] low holds out0 high", out[0], 1'b1);
    latch_read(2'd0, v);
    chk8("I2 gate[0] low: counter frozen at 3 (LSB)", v[7:0], 8'h03);
    chk8("I2 gate[0] low: counter frozen at 3 (MSB)", v[15:8], 8'h00);
    @(negedge clk);
    gate[0] = 1'b1;
    tick(1);                                // rising-GATE restart tick
    chk("I2 gate rise restart tick out0 high", out[0], 1'b1);
    latch_read(2'd0, v);
    chk8("I2 after gate restart counter reloaded to 4 (LSB)", v[7:0], 8'h04);
    chk8("I2 after gate restart counter reloaded to 4 (MSB)", v[15:8], 8'h00);
    tick(3);
    chk("I2 after restart: 3 ticks later out0 low", out[0], 1'b0);
    tick(1);
    chk("I2 after restart: 4th tick out0 high", out[0], 1'b1);
    tick(1);
    chk("I2 after restart: 5th tick out0 low", out[0], 1'b0);

    // I3: mode 3 on ch1, gate low forces OUT high; rising GATE restarts the
    // square wave from the high half with N = 4 (high 2, low 2).
    pit_write(2'd3, 8'h76);
    load_count(2'd1, 16'd4);
    chk("I3 ch1 mode3 N=4 load keeps out1 high", out[1], 1'b1);
    tick(2);
    chk("I3 ch1 mode3 after 2 ticks out1 low", out[1], 1'b0);
    @(negedge clk);
    gate[1] = 1'b0;
    tick(1);
    chk("I3 gate[1] low forces out1 high", out[1], 1'b1);
    tick(2);
    chk("I3 gate[1] low holds out1 high", out[1], 1'b1);
    @(negedge clk);
    gate[1] = 1'b1;
    tick(1);
    chk("I3 gate rise restart tick out1 high", out[1], 1'b1);
    tick(1); chk("I3 post-rise tick 2 out1 high", out[1], 1'b1);
    tick(1); chk("I3 post-rise tick 3 out1 low", out[1], 1'b0);
    tick(1); chk("I3 post-rise tick 4 out1 low", out[1], 1'b0);
    tick(1); chk("I3 post-rise tick 5 out1 high", out[1], 1'b1);
    tick(1); chk("I3 post-rise tick 6 out1 high", out[1], 1'b1);
    tick(1); chk("I3 post-rise tick 7 out1 low", out[1], 1'b0);
    tick(1); chk("I3 post-rise tick 8 out1 low", out[1], 1'b0);
    tick(1); chk("I3 post-rise tick 9 out1 high", out[1], 1'b1);
    // Gate isolation: gate[0] and gate[2] stayed high during I3.

    // ---- J: unsupported / ignored control fields ----
    // J1: BCD bit is ignored: control 0xB1 (ch2, mode 0, BCD=1) counts in
    // binary, so count 0x0010 = 16 ticks (not 10 as BCD would give).
    @(negedge clk);
    gate[2] = 1'b1;
    pit_write(2'd3, 8'hB1);
    chk("J1 ch2 BCD-bit ctrl acts as binary mode0: out2 low", out[2], 1'b0);
    load_count(2'd2, 16'h0010);
    tick(15);
    chk("J1 binary count 0x10: after 15 ticks out2 low", out[2], 1'b0);
    latch_read(2'd2, v);
    chk8("J1 count at 15 ticks is 1 (LSB)", v[7:0], 8'h01);
    chk8("J1 count at 15 ticks is 1 (MSB)", v[15:8], 8'h00);
    tick(1);
    chk("J1 binary count 0x10: after 16 ticks out2 high", out[2], 1'b1);
    tick(3);                                // counter wraps: 0 -> FFFF -> FFFE -> FFFD
    // J2: unsupported mode 1 control word (0xB2) is ignored: OUT stays high,
    // mode stays 0 (otherwise the counter would be reloaded / OUT changed).
    pit_write(2'd3, 8'hB2);
    chk("J2 unsupported mode1 ctrl ignored: out2 stays high", out[2], 1'b1);
    latch_read(2'd2, v);
    chk8("J2 mode0 wrapped counter after 3 more ticks (LSB 0xFD)", v[7:0], 8'hFD);
    chk8("J2 mode0 wrapped counter after 3 more ticks (MSB 0xFF)", v[15:8], 8'hFF);
    // J3: unsupported read-back command / mode 5 / mode 1 controls are ignored:
    // 0xC0 (SC=11), 0xBA (mode 5), 0x9A (mode 1), 0xB8? no: just check out/count
    pit_write(2'd3, 8'hC0);
    chk("J3 read-back command ignored: out2 still high", out[2], 1'b1);
    pit_write(2'd3, 8'hBA);
    chk("J3 mode 5 control ignored: out2 still high", out[2], 1'b1);
    pit_write(2'd3, 8'h9A);
    chk("J3 ch2 mode 1 control ignored: out2 still high", out[2], 1'b1);
    latch_read(2'd2, v);
    chk8("J3 counter unchanged after ignored commands (LSB 0xFD)", v[7:0], 8'hFD);
    chk8("J3 counter unchanged after ignored commands (MSB 0xFF)", v[15:8], 8'hFF);
    // J4: writes to the control address during? and idle bus: rdata_o is 0
    // when cs=0.
    @(negedge clk);
    chk8("J4 rdata_o 0 when not selected", rdata, 8'h00);

    $display("tb_xianli32_pit8254: checks=%0d errors=%0d", checks, errors);
    if (errors == 0) begin
      $display("RESULT PASS: tb_xianli32_pit8254 checks=%0d errors=0", checks);
    end else begin
      $display("RESULT FAIL: tb_xianli32_pit8254 checks=%0d errors=%0d", checks, errors);
    end
    $finish;
  end

endmodule : tb_xianli32_pit8254
