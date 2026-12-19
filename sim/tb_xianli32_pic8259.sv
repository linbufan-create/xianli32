// tb_xianli32_pic8259.sv -- self-checking unit testbench for xianli32_pic8259.
// ASCII only. Run with Verilator --binary --timing.
module tb_xianli32_pic8259;

  localparam logic M = 1'b1;   // master chip select helper index
  localparam logic S = 1'b0;   // slave chip select helper index

  logic       clk;
  logic       rst_ni;
  logic [1:0] cs_i;
  logic       a0_i;
  logic       we_i;
  logic [7:0] wdata_i;
  logic [7:0] rdata_o;
  logic [7:0] irq_i;
  logic [7:0] sirq_i;
  logic       int_o;
  logic [7:0] int_vec_o;
  logic       int_ack_i;
  logic [2:0] cas_o;

  xianli32_pic8259 dut (
    .clk_i     (clk),
    .rst_ni    (rst_ni),
    .cs_i      (cs_i),
    .a0_i      (a0_i),
    .we_i      (we_i),
    .wdata_i   (wdata_i),
    .rdata_o   (rdata_o),
    .irq_i     (irq_i),
    .sirq_i    (sirq_i),
    .int_o     (int_o),
    .int_vec_o (int_vec_o),
    .int_ack_i (int_ack_i),
    .cas_o     (cas_o)
  );

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  int checks;
  int errors;
  logic [7:0] v;
  logic [7:0] r;

  task automatic expect1(input string name, input logic got, input logic exp);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL [%0t] %s: got %b exp %b", $time, name, got, exp);
      end
    end
  endtask

  task automatic expect8(input string name, input logic [7:0] got, input logic [7:0] exp);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        errors = errors + 1;
        $display("FAIL [%0t] %s: got 0x%02h exp 0x%02h", $time, name, got, exp);
      end
    end
  endtask

  // sel=1 -> master (cs=01), sel=0 -> slave (cs=10)
  function automatic logic [1:0] csel(input logic s);
    begin
      csel = s ? 2'b01 : 2'b10;
    end
  endfunction

  // One-cycle write. Returns at the negedge after the write clock edge.
  task automatic pic_write(input logic s, input logic a0, input logic [7:0] d);
    begin
      @(negedge clk);
      cs_i    = csel(s);
      a0_i    = a0;
      we_i    = 1'b1;
      wdata_i = d;
      @(posedge clk);
      @(negedge clk);
      cs_i    = 2'b00;
      a0_i    = 1'b0;
      we_i    = 1'b0;
      wdata_i = 8'h00;
    end
  endtask

  // Combinational read, sampled 1 ns after the negedge that drives the select.
  task automatic pic_read(input logic s, input logic a0, output logic [7:0] d);
    begin
      @(negedge clk);
      cs_i    = csel(s);
      a0_i    = a0;
      we_i    = 1'b0;
      wdata_i = 8'h00;
      #1;
      d = rdata_o;
      @(posedge clk);
      @(negedge clk);
      cs_i = 2'b00;
      a0_i = 1'b0;
    end
  endtask

  // Read IRR: OCW3=0x0A then even read.
  task automatic read_irr(input logic s, output logic [7:0] d);
    begin
      pic_write(s, 1'b0, 8'h0A);
      pic_read(s, 1'b0, d);
    end
  endtask

  // Read ISR: OCW3=0x0B then even read.
  task automatic read_isr(input logic s, output logic [7:0] d);
    begin
      pic_write(s, 1'b0, 8'h0B);
      pic_read(s, 1'b0, d);
    end
  endtask

  // One-cycle acknowledge pulse; samples the vector in the ack cycle.
  task automatic pic_ack(output logic [7:0] d);
    begin
      @(negedge clk);
      int_ack_i = 1'b1;
      #1;
      d = int_vec_o;
      @(posedge clk);
      @(negedge clk);
      int_ack_i = 1'b0;
    end
  endtask

  task automatic wait_cycles(input int n);
    begin
      repeat (n) @(posedge clk);
      #1;
    end
  endtask

  task automatic init_chip(input logic s, input logic [7:0] icw1, input logic [7:0] icw2,
                           input logic [7:0] icw3, input logic [7:0] icw4);
    begin
      pic_write(s, 1'b0, icw1);
      pic_write(s, 1'b1, icw2);
      pic_write(s, 1'b1, icw3);
      pic_write(s, 1'b1, icw4);
    end
  endtask

  task automatic init_pair(input logic [7:0] icw1, input logic [7:0] icw4m, input logic [7:0] icw4s);
    begin
      init_chip(M, icw1, 8'h20, 8'h04, icw4m);
      init_chip(S, icw1, 8'h28, 8'h02, icw4s);
    end
  endtask

  initial begin
    checks    = 0;
    errors    = 0;
    rst_ni    = 1'b0;
    cs_i      = 2'b00;
    a0_i      = 1'b0;
    we_i      = 1'b0;
    wdata_i   = 8'h00;
    irq_i     = 8'h00;
    sirq_i    = 8'h00;
    int_ack_i = 1'b0;
    repeat (3) @(posedge clk);
    #1 rst_ni = 1'b1;
    @(negedge clk);

    // ---------------- A. reset state ----------------
    expect1("reset int_o", int_o, 1'b0);
    expect8("reset int_vec", int_vec_o, 8'h0F);
    expect8("reset cas_o", {5'b0, cas_o}, 8'h00);
    expect8("reset rdata idle", rdata_o, 8'h00);

    // ---------------- B. initialization ----------------
    // Master: ICW1=0x11 edge, cascade, IC4 needed; ICW2=0x20; ICW3=0x04 (IR2 has slave);
    //         ICW4=0x01 (8086 mode, normal EOI, normal nesting).
    // Slave : ICW1=0x11; ICW2=0x28; ICW3=0x02 (slave ID 2); ICW4=0x01.
    pic_write(M, 1'b0, 8'h11);
    pic_write(M, 1'b1, 8'h20);
    // Between ICW steps nothing may interrupt.
    expect1("init master not ready", int_o, 1'b0);
    pic_write(M, 1'b1, 8'h04);
    expect1("init master not ready 2", int_o, 1'b0);
    pic_write(M, 1'b1, 8'h01);
    pic_write(S, 1'b0, 8'h11);
    pic_write(S, 1'b1, 8'h28);
    pic_write(S, 1'b1, 8'h02);
    pic_write(S, 1'b1, 8'h01);
    @(negedge clk);
    expect8("cas_o after init", {5'b0, cas_o}, 8'h02);
    expect1("int_o after init", int_o, 1'b0);
    pic_read(M, 1'b1, r);
    expect8("master IMR after init", r, 8'h00);
    pic_read(S, 1'b1, r);
    expect8("slave IMR after init", r, 8'h00);
    pic_read(M, 1'b0, r);
    expect8("master IRR after init", r, 8'h00);
    pic_read(S, 1'b0, r);
    expect8("slave IRR after init", r, 8'h00);

    // OCW1 write/read IMR, both chips.
    pic_write(M, 1'b1, 8'hA5);
    pic_read(M, 1'b1, r);
    expect8("master IMR readback", r, 8'hA5);
    pic_read(S, 1'b1, r);
    expect8("slave IMR independent", r, 8'h00);
    pic_write(M, 1'b1, 8'hFF);
    pic_read(M, 1'b0, r);
    expect8("master IRR read is IRR not IMR", r, 8'h00);
    pic_write(M, 1'b1, 8'h00);
    pic_read(M, 1'b1, r);
    expect8("master IMR cleared", r, 8'h00);
    pic_write(S, 1'b1, 8'h5A);
    pic_read(S, 1'b1, r);
    expect8("slave IMR readback", r, 8'h5A);
    pic_read(M, 1'b1, r);
    expect8("master IMR independent", r, 8'h00);
    pic_write(S, 1'b1, 8'h00);

    // ---------------- C. mask, IRR latch, priority, EOI ----------------
    // Mask IR3, raise it: IRR latches but INT stays low.
    pic_write(M, 1'b1, 8'h08);
    @(negedge clk);
    irq_i[3] = 1'b1;
    wait_cycles(2);
    expect1("masked IR3 no int", int_o, 1'b0);
    pic_read(M, 1'b0, r);
    expect8("masked IR3 latched in IRR", r, 8'h08);
    @(negedge clk);
    irq_i[3] = 1'b0;
    wait_cycles(2);
    pic_read(M, 1'b0, r);
    expect8("IR3 edge stays latched after pin low", r, 8'h08);
    expect1("masked IR3 still no int", int_o, 1'b0);
    // Unmask: IR3 delivered.
    pic_write(M, 1'b1, 8'h00);
    #1;
    expect1("unmasked IR3 int", int_o, 1'b1);
    expect8("unmasked IR3 vector", int_vec_o, 8'h23);
    pic_ack(v);
    expect8("IR3 ack vector", v, 8'h23);
    expect1("IR3 int drops after ack", int_o, 1'b0);
    read_isr(M, r);
    expect8("IR3 in service", r, 8'h08);
    read_irr(M, r);
    expect8("IR3 IRR cleared by ack", r, 8'h00);
    // OCW3 with bit1=0 must not change the read selection (still ISR).
    read_isr(M, r);
    expect8("IR3 in service (reselect ISR)", r, 8'h08);
    pic_write(M, 1'b0, 8'h08);
    pic_read(M, 1'b0, r);
    expect8("OCW3 bit1=0 keeps ISR selection", r, 8'h08);
    read_irr(M, r);
    expect8("OCW3 0x0A back to IRR", r, 8'h00);

    // While IR3 is in service: lower requests IR5/IR7 are held off.
    @(negedge clk);
    irq_i[5] = 1'b1;
    irq_i[7] = 1'b1;
    wait_cycles(2);
    expect1("IR5/IR7 held off by ISR3", int_o, 1'b0);
    pic_read(M, 1'b0, r);
    expect8("IR5/IR7 pending in IRR", r, 8'hA0);
    // Higher request IR1 preempts.
    @(negedge clk);
    irq_i[1] = 1'b1;
    wait_cycles(1);
    expect1("IR1 preempts ISR3", int_o, 1'b1);
    expect8("IR1 preempt vector", int_vec_o, 8'h21);
    pic_read(M, 1'b0, r);
    expect8("IRR with IR1,5,7 pending", r, 8'hA2);
    pic_ack(v);
    expect8("IR1 ack vector", v, 8'h21);
    expect1("only lower pending after IR1 ack", int_o, 1'b0);
    read_isr(M, r);
    expect8("ISR has IR1 and IR3", r, 8'h0A);
    read_irr(M, r);
    expect8("IRR still IR5/IR7", r, 8'hA0);
    // Specific EOI for IR1 leaves IR3 in service.
    pic_write(M, 1'b0, 8'h61);
    read_isr(M, r);
    expect8("specific EOI IR1", r, 8'h08);
    expect1("IR3 blocks IR5/IR7", int_o, 1'b0);
    // Non-specific EOI clears highest priority ISR bit = IR3.
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("non-specific EOI IR3", r, 8'h00);
    @(negedge clk);
    expect1("IR5/IR7 released after EOI", int_o, 1'b1);
    expect8("IR5 chosen over IR7", int_vec_o, 8'h25);
    // Non-specific EOI with empty ISR is a no-op.
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("non-specific EOI with empty ISR", r, 8'h00);
    // Highest is selected dynamically; ack IR5, then IR7 via specific EOI.
    pic_ack(v);
    expect8("IR5 ack vector", v, 8'h25);
    expect1("IR7 held off by ISR5", int_o, 1'b0);
    read_isr(M, r);
    expect8("ISR has IR5", r, 8'h20);
    read_irr(M, r);
    expect8("IRR has IR7", r, 8'h80);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("non-specific EOI IR5", r, 8'h00);
    @(negedge clk);
    expect1("IR7 released", int_o, 1'b1);
    expect8("IR7 vector", int_vec_o, 8'h27);
    pic_ack(v);
    expect8("IR7 ack vector", v, 8'h27);
    read_isr(M, r);
    expect8("ISR has IR7", r, 8'h80);
    pic_write(M, 1'b0, 8'h67);
    read_isr(M, r);
    expect8("specific EOI IR7", r, 8'h00);
    @(negedge clk);
    irq_i = 8'h00;
    wait_cycles(2);
    expect1("idle after priority test", int_o, 1'b0);
    read_irr(M, r);
    expect8("master IRR empty", r, 8'h00);
    read_isr(M, r);
    expect8("master ISR empty", r, 8'h00);
    read_irr(M, r);

    // ---------------- D. same-level block, edge re-trigger ----------------
    @(negedge clk);
    irq_i[4] = 1'b1;
    wait_cycles(1);
    expect1("IR4 int", int_o, 1'b1);
    expect8("IR4 vector", int_vec_o, 8'h24);
    pic_ack(v);
    expect8("IR4 ack vector", v, 8'h24);
    expect1("IR4 blocked by own ISR", int_o, 1'b0);
    read_isr(M, r);
    expect8("IR4 in service", r, 8'h10);
    read_irr(M, r);
    expect8("no IRR re-latch while pin held (edge mode)", r, 8'h00);
    wait_cycles(2);
    expect1("IR4 still held off while pin stays high", int_o, 1'b0);
    // New rising edge on IR4 while IR4 is in service: latched in IRR but blocked.
    @(negedge clk);
    irq_i[4] = 1'b0;
    wait_cycles(1);
    @(negedge clk);
    irq_i[4] = 1'b1;
    wait_cycles(2);
    expect1("same-level IR4 does not re-enter", int_o, 1'b0);
    pic_read(M, 1'b0, r);
    expect8("second IR4 edge pending in IRR", r, 8'h10);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("IR4 EOI", r, 8'h00);
    @(negedge clk);
    expect1("pending IR4 delivered after EOI", int_o, 1'b1);
    expect8("pending IR4 vector", int_vec_o, 8'h24);
    pic_ack(v);
    expect8("second IR4 ack", v, 8'h24);
    pic_write(M, 1'b0, 8'h20);
    @(negedge clk);
    irq_i[4] = 1'b0;
    wait_cycles(2);
    expect1("idle after IR4 test", int_o, 1'b0);
    read_irr(M, r);
    expect8("master IRR clean", r, 8'h00);

    // ---------------- E. cascade ----------------
    // E1. Slave IR3 -> master IR2 -> vector 0x2B.
    @(negedge clk);
    sirq_i[3] = 1'b1;
    wait_cycles(2);
    expect1("slave IR3 drives int", int_o, 1'b1);
    expect8("slave IR3 vector", int_vec_o, 8'h2B);
    pic_read(M, 1'b0, r);
    expect8("master IRR2 set by cascade", r, 8'h04);
    pic_read(S, 1'b0, r);
    expect8("slave IRR3 pending", r, 8'h08);
    read_isr(M, r);
    expect8("master ISR empty before ack", r, 8'h00);
    read_isr(S, r);
    expect8("slave ISR empty before ack", r, 8'h00);
    pic_ack(v);
    expect8("slave IR3 ack vector", v, 8'h2B);
    expect1("int drops after slave ack", int_o, 1'b0);
    read_isr(M, r);
    expect8("master ISR2 in service", r, 8'h04);
    read_isr(S, r);
    expect8("slave ISR3 in service", r, 8'h08);
    read_irr(M, r);
    expect8("master IRR2 cleared by ack", r, 8'h00);
    read_irr(S, r);
    expect8("slave IRR3 cleared by ack", r, 8'h00);
    wait_cycles(2);
    expect1("edge mode: slave pin held high does not retrigger", int_o, 1'b0);

    // E2. Slave IR5 (lower) pending, blocked in slave; slave IR1 cannot pass while master ISR2 set.
    @(negedge clk);
    sirq_i[5] = 1'b1;
    wait_cycles(2);
    expect1("slave IR5 blocked by slave ISR3", int_o, 1'b0);
    pic_read(S, 1'b0, r);
    expect8("slave IRR5 pending", r, 8'h20);
    @(negedge clk);
    sirq_i[1] = 1'b1;
    wait_cycles(2);
    expect1("master ISR2 blocks further slave requests", int_o, 1'b0);
    pic_read(S, 1'b0, r);
    expect8("slave IRR1 and IRR5 pending", r, 8'h22);
    // Early master EOI for IR2 releases the cascade input while slave IR3 is still in service.
    pic_write(M, 1'b0, 8'h62);
    read_isr(M, r);
    expect8("specific EOI master IR2", r, 8'h00);
    wait_cycles(2);
    expect1("slave IR1 preempts slave ISR3", int_o, 1'b1);
    expect8("slave IR1 vector", int_vec_o, 8'h29);
    read_irr(M, r);
    expect8("master IRR2 latched again", r, 8'h04);
    pic_ack(v);
    expect8("slave IR1 ack vector", v, 8'h29);
    expect1("slave IR5 still blocked", int_o, 1'b0);
    read_isr(S, r);
    expect8("slave ISR has IR1 and IR3", r, 8'h0A);
    read_isr(M, r);
    expect8("master ISR2 set again", r, 8'h04);
    read_irr(S, r);
    expect8("slave IRR5 still pending", r, 8'h20);
    // Finish slave IR1: specific EOI to slave; IR5 still blocked by slave ISR3 and master ISR2.
    pic_write(S, 1'b0, 8'h61);
    read_isr(S, r);
    expect8("slave specific EOI IR1", r, 8'h08);
    expect1("IR5 blocked while slave ISR3 and master ISR2 set", int_o, 1'b0);
    // Specific EOI for slave IR3: slave now has IR5 deliverable, but master ISR2 still holds it off.
    pic_write(S, 1'b0, 8'h63);
    read_isr(S, r);
    expect8("slave specific EOI IR3", r, 8'h00);
    wait_cycles(2);
    expect1("slave IR5 waits for master EOI of IR2", int_o, 1'b0);
    read_irr(M, r);
    expect8("master IRR2 latched while ISR2 set", r, 8'h04);
    read_isr(M, r);
    expect8("master ISR2 still in service", r, 8'h04);
    // Master EOI for IR2 lets slave IR5 through.
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("master non-specific EOI IR2", r, 8'h00);
    wait_cycles(2);
    expect1("slave IR5 delivered after master EOI", int_o, 1'b1);
    expect8("slave IR5 vector", int_vec_o, 8'h2D);
    pic_ack(v);
    expect8("slave IR5 ack vector", v, 8'h2D);
    read_isr(S, r);
    expect8("slave ISR has IR5", r, 8'h20);
    read_isr(M, r);
    expect8("master ISR2 set for IR5", r, 8'h04);
    // Non-specific EOI to the slave clears IR5; one to master clears IR2.
    pic_write(S, 1'b0, 8'h20);
    read_isr(S, r);
    expect8("slave non-specific EOI IR5", r, 8'h00);
    expect1("no more slave requests", int_o, 1'b0);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("master ISR cleared", r, 8'h00);
    @(negedge clk);
    sirq_i = 8'h00;
    wait_cycles(2);
    read_irr(M, r);
    expect8("master IRR clean after cascade", r, 8'h00);
    read_irr(S, r);
    expect8("slave IRR clean after cascade", r, 8'h00);

    // E3. Master IR1 beats slave IR0 when both arrive together.
    @(negedge clk);
    sirq_i[0] = 1'b1;
    irq_i[1]  = 1'b1;
    wait_cycles(2);
    expect1("master IR1 + slave IR0 int", int_o, 1'b1);
    expect8("master IR1 wins over cascade", int_vec_o, 8'h21);
    pic_ack(v);
    expect8("IR1 wins ack", v, 8'h21);
    read_isr(S, r);
    expect8("slave not yet in service", r, 8'h00);
    read_irr(M, r);
    expect8("master IR1 ISR and IRR2 pending", r, 8'h04);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("master EOI IR1", r, 8'h00);
    wait_cycles(2);
    expect1("slave IR0 delivered after master EOI", int_o, 1'b1);
    expect8("slave IR0 vector", int_vec_o, 8'h28);
    pic_ack(v);
    expect8("slave IR0 ack vector", v, 8'h28);
    read_isr(S, r);
    expect8("slave ISR0", r, 8'h01);
    read_isr(M, r);
    expect8("master ISR2 for slave IR0", r, 8'h04);
    pic_write(S, 1'b0, 8'h20);
    pic_write(M, 1'b0, 8'h20);
    @(negedge clk);
    sirq_i = 8'h00;
    irq_i  = 8'h00;
    wait_cycles(2);
    expect1("idle after E3", int_o, 1'b0);

    // E4. Master lower request cannot preempt slave service; higher master can.
    @(negedge clk);
    sirq_i[2] = 1'b1;
    wait_cycles(2);
    expect8("slave IR2 vector", int_vec_o, 8'h2A);
    pic_ack(v);
    expect8("slave IR2 ack", v, 8'h2A);
    @(negedge clk);
    irq_i[6] = 1'b1;
    wait_cycles(2);
    expect1("master IR6 blocked by master ISR2", int_o, 1'b0);
    read_irr(M, r);
    expect8("master IRR6 pending only", r, 8'h40);
    @(negedge clk);
    irq_i[0] = 1'b1;
    wait_cycles(1);
    expect1("master IR0 preempts slave service", int_o, 1'b1);
    expect8("master IR0 vector", int_vec_o, 8'h20);
    pic_ack(v);
    expect8("master IR0 ack", v, 8'h20);
    read_isr(M, r);
    expect8("master ISR has IR0 and IR2", r, 8'h05);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("non-specific EOI clears IR0 only", r, 8'h04);
    expect1("IR6 still blocked by ISR2", int_o, 1'b0);
    pic_write(M, 1'b0, 8'h62);
    read_isr(M, r);
    expect8("specific EOI clears IR2", r, 8'h00);
    @(negedge clk);
    expect1("IR6 delivered after IR2 EOI", int_o, 1'b1);
    expect8("IR6 vector", int_vec_o, 8'h26);
    pic_ack(v);
    expect8("IR6 ack", v, 8'h26);
    read_isr(M, r);
    expect8("IR6 in service", r, 8'h40);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("IR6 EOI", r, 8'h00);
    read_isr(S, r);
    expect8("slave IR2 still in service", r, 8'h04);
    pic_write(S, 1'b0, 8'h20);
    read_isr(S, r);
    expect8("slave IR2 EOI", r, 8'h00);
    @(negedge clk);
    irq_i  = 8'h00;
    sirq_i = 8'h00;
    wait_cycles(2);
    expect1("idle after E4", int_o, 1'b0);
    read_irr(M, r);
    expect8("master IRR clean after E4", r, 8'h00);
    read_irr(S, r);
    expect8("slave IRR clean after E4", r, 8'h00);

    // E5. ICW2 low 3 bits are ignored: master vector = {ICW2[7:3], irq}.
    init_chip(M, 8'h11, 8'h27, 8'h04, 8'h01);
    init_chip(S, 8'h11, 8'h2F, 8'h02, 8'h01);
    @(negedge clk);
    irq_i[3] = 1'b1;
    wait_cycles(1);
    expect8("ICW2 low bits masked (master)", int_vec_o, 8'h23);
    pic_ack(v);
    expect8("ICW2 masked ack (master)", v, 8'h23);
    pic_write(M, 1'b0, 8'h20);
    @(negedge clk);
    irq_i[3] = 1'b0;
    wait_cycles(2);
    @(negedge clk);
    sirq_i[4] = 1'b1;
    wait_cycles(2);
    expect8("ICW2 low bits masked (slave)", int_vec_o, 8'h2C);
    pic_ack(v);
    expect8("ICW2 masked ack (slave)", v, 8'h2C);
    pic_write(S, 1'b0, 8'h20);
    pic_write(M, 1'b0, 8'h20);
    @(negedge clk);
    sirq_i[4] = 1'b0;
    wait_cycles(2);
    expect1("idle after E5", int_o, 1'b0);

    // E6. Slave spurious / ID mismatch: master answers {slave_base, 7} and still sets master ISR2.
    init_chip(M, 8'h11, 8'h20, 8'h04, 8'h01);
    init_chip(S, 8'h11, 8'h70, 8'h07, 8'h01);  // slave ID 7 != master cascade ID 4
    @(negedge clk);
    sirq_i[0] = 1'b1;
    wait_cycles(2);
    expect1("ID mismatch still raises int", int_o, 1'b1);
    expect8("slave spurious vector", int_vec_o, 8'h77);
    read_irr(S, r);
    expect8("slave IRR0 pending before spurious ack", r, 8'h01);
    pic_ack(v);
    expect8("slave spurious ack vector", v, 8'h77);
    read_isr(M, r);
    expect8("master ISR2 set by spurious cascade ack", r, 8'h04);
    read_isr(S, r);
    expect8("slave ISR not set by spurious ack", r, 8'h00);
    read_irr(S, r);
    expect8("slave IRR0 not cleared by spurious ack", r, 8'h01);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("master ISR2 EOI after spurious", r, 8'h00);
    @(negedge clk);
    sirq_i[0] = 1'b0;
    // Re-init the slave first: ICW1 clears the latched slave IRR0 (dropping the
    // cascade request line), then re-init the master and restore matching IDs.
    // (Re-initing the master first would let it latch a fresh IR2 edge from the
    // still-pending slave request; that is normal edge-latch behavior.)
    init_chip(S, 8'h11, 8'h28, 8'h02, 8'h01);
    wait_cycles(2);
    init_chip(M, 8'h11, 8'h20, 8'h04, 8'h01);
    @(negedge clk);
    expect1("idle after cascade re-init", int_o, 1'b0);
    read_irr(S, r);
    expect8("slave IRR cleared by ICW1", r, 8'h00);
    read_irr(M, r);
    expect8("master IRR cleared by ICW1", r, 8'h00);
    read_isr(M, r);
    expect8("master ISR cleared by ICW1", r, 8'h00);
    read_irr(M, r);

    // E7. Master spurious IRQ7: nothing deliverable, ack returns {master_base, 7}, no state change.
    @(negedge clk);
    int_ack_i = 1'b1;
    #1;
    // Master base is 0x20 here, so spurious IRQ7 answers {base[7:3], 3'd7} = 0x27.
    expect8("master spurious vector", int_vec_o, 8'h27);
    @(posedge clk);
    @(negedge clk);
    int_ack_i = 1'b0;
    read_isr(M, r);
    expect8("master spurious sets no ISR", r, 8'h00);
    read_irr(M, r);
    expect8("master spurious leaves IRR", r, 8'h00);
    // Real IR7 still works normally after a spurious cycle.
    @(negedge clk);
    irq_i[7] = 1'b1;
    wait_cycles(1);
    expect8("real IR7 vector", int_vec_o, 8'h27);
    pic_ack(v);
    expect8("real IR7 ack", v, 8'h27);
    read_isr(M, r);
    expect8("real IR7 in service", r, 8'h80);
    pic_write(M, 1'b0, 8'h67);
    read_isr(M, r);
    expect8("real IR7 EOI", r, 8'h00);
    @(negedge clk);
    irq_i[7] = 1'b0;
    wait_cycles(2);

    // ---------------- F. AEOI ----------------
    // Put non-zero IMR/ISR state first, then check ICW1 clears IMR (and IRR/ISR).
    pic_write(M, 1'b1, 8'hFF);
    pic_read(M, 1'b1, r);
    expect8("IMR before AEOI re-init", r, 8'hFF);
    init_pair(8'h11, 8'h03, 8'h03);   // ICW4: 8086 + AEOI
    pic_read(M, 1'b1, r);
    expect8("ICW1 cleared master IMR", r, 8'h00);
    @(negedge clk);
    irq_i[3] = 1'b1;
    wait_cycles(1);
    expect1("AEOI IR3 int", int_o, 1'b1);
    expect8("AEOI IR3 vector", int_vec_o, 8'h23);
    pic_ack(v);
    expect8("AEOI IR3 ack", v, 8'h23);
    expect1("AEOI: no re-entry while pin held", int_o, 1'b0);
    read_isr(M, r);
    expect8("AEOI: ISR not set", r, 8'h00);
    read_irr(M, r);
    expect8("AEOI: IRR cleared", r, 8'h00);
    @(negedge clk);
    irq_i[3] = 1'b0;
    wait_cycles(1);
    @(negedge clk);
    irq_i[3] = 1'b1;
    wait_cycles(1);
    expect1("AEOI: new edge interrupts again", int_o, 1'b1);
    expect8("AEOI: second IR3 vector", int_vec_o, 8'h23);
    pic_ack(v);
    expect8("AEOI: second IR3 ack", v, 8'h23);
    @(negedge clk);
    irq_i[3] = 1'b0;
    wait_cycles(2);
    // AEOI cascade: slave ack clears slave ISR, master ISR2 never set.
    @(negedge clk);
    sirq_i[4] = 1'b1;
    wait_cycles(2);
    expect1("AEOI slave IR4 int", int_o, 1'b1);
    expect8("AEOI slave IR4 vector", int_vec_o, 8'h2C);
    pic_ack(v);
    expect8("AEOI slave IR4 ack", v, 8'h2C);
    expect1("AEOI slave: int drops", int_o, 1'b0);
    read_isr(S, r);
    expect8("AEOI: slave ISR not set", r, 8'h00);
    read_isr(M, r);
    expect8("AEOI: master ISR2 not set", r, 8'h00);
    read_irr(S, r);
    expect8("AEOI: slave IRR cleared", r, 8'h00);
    read_irr(M, r);
    expect8("AEOI: master IRR2 cleared", r, 8'h00);
    @(negedge clk);
    sirq_i[4] = 1'b0;
    wait_cycles(2);
    expect1("idle after AEOI", int_o, 1'b0);

    // ---------------- G. SFNM (master ICW4 bit4) ----------------
    init_pair(8'h11, 8'h11, 8'h01);   // master SFNM, slave normal
    @(negedge clk);
    sirq_i[2] = 1'b1;
    wait_cycles(2);
    expect8("SFNM first slave IR2 vector", int_vec_o, 8'h2A);
    pic_ack(v);
    expect8("SFNM first slave IR2 ack", v, 8'h2A);
    read_isr(M, r);
    expect8("SFNM master ISR2 set", r, 8'h04);
    read_isr(S, r);
    expect8("SFNM slave ISR2 set", r, 8'h04);
    // Higher-priority slave IR0 preempts in-service slave IR2 although master ISR2 is set.
    @(negedge clk);
    sirq_i[0] = 1'b1;
    wait_cycles(2);
    expect1("SFNM: slave IR0 preempts IR2 with master ISR2 set", int_o, 1'b1);
    expect8("SFNM: preempt vector", int_vec_o, 8'h28);
    pic_read(M, 1'b0, r);
    expect8("SFNM: master IRR2 latched", r, 8'h04);
    pic_ack(v);
    expect8("SFNM: preempt ack", v, 8'h28);
    read_isr(S, r);
    expect8("SFNM: slave ISR has IR0 and IR2", r, 8'h05);
    read_isr(M, r);
    expect8("SFNM: master ISR2 only", r, 8'h04);
    @(negedge clk);
    sirq_i = 8'h00;
    // Specific EOI clears slave IR0 first (not the in-service IR2).
    pic_write(S, 1'b0, 8'h60);
    read_isr(S, r);
    expect8("SFNM: slave specific EOI IR0", r, 8'h04);
    expect1("no further request", int_o, 1'b0);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("SFNM: master EOI IR2", r, 8'h00);
    pic_write(S, 1'b0, 8'h20);
    read_isr(S, r);
    expect8("SFNM: slave EOI IR2", r, 8'h00);
    wait_cycles(2);
    read_irr(M, r);
    expect8("SFNM: master IRR clean", r, 8'h00);
    read_irr(S, r);
    expect8("SFNM: slave IRR clean", r, 8'h00);

    // ---------------- H. level-triggered mode (ICW1 bit3=1) ----------------
    init_pair(8'h19, 8'h01, 8'h01);   // LTIM=1, cascade, IC4
    @(negedge clk);
    irq_i[4] = 1'b1;
    wait_cycles(1);
    expect1("level IR4 int", int_o, 1'b1);
    expect8("level IR4 vector", int_vec_o, 8'h24);
    pic_read(M, 1'b0, r);
    expect8("level IRR follows pin", r, 8'h10);
    pic_ack(v);
    expect8("level IR4 ack", v, 8'h24);
    expect1("level: in-service IR4 blocks", int_o, 1'b0);
    read_isr(M, r);
    expect8("level ISR has IR4", r, 8'h10);
    read_irr(M, r);
    expect8("level IRR masked by ISR", r, 8'h00);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("level EOI clears ISR", r, 8'h00);
    @(negedge clk);
    expect1("level: still-high pin retriggers after EOI", int_o, 1'b1);
    expect8("level: retrigger vector", int_vec_o, 8'h24);
    irq_i[4] = 1'b0;
    wait_cycles(1);
    expect1("level: pin low withdraws request", int_o, 1'b0);
    read_irr(M, r);
    expect8("level IRR cleared when pin low", r, 8'h00);
    // Level cascade: slave request stays until pin drops or it is acknowledged.
    @(negedge clk);
    sirq_i[6] = 1'b1;
    wait_cycles(2);
    expect1("level slave IR6 int", int_o, 1'b1);
    expect8("level slave IR6 vector", int_vec_o, 8'h2E);
    pic_ack(v);
    expect8("level slave IR6 ack", v, 8'h2E);
    read_isr(M, r);
    expect8("level cascade master ISR2", r, 8'h04);
    read_isr(S, r);
    expect8("level cascade slave ISR6", r, 8'h40);
    pic_write(S, 1'b0, 8'h20);
    read_isr(S, r);
    expect8("level slave EOI", r, 8'h00);
    wait_cycles(2);
    expect1("level cascade held by master ISR2", int_o, 1'b0);
    pic_write(M, 1'b0, 8'h20);
    read_isr(M, r);
    expect8("level cascade master EOI", r, 8'h00);
    @(negedge clk);
    expect1("level cascade retriggers while pin high", int_o, 1'b1);
    expect8("level cascade retrigger vector", int_vec_o, 8'h2E);
    sirq_i[6] = 1'b0;
    wait_cycles(1);
    expect1("level cascade withdrawn when pin low", int_o, 1'b0);
    read_irr(M, r);
    expect8("level cascade master IRR clean", r, 8'h00);
    read_irr(S, r);
    expect8("level cascade slave IRR clean", r, 8'h00);

    // ---------------- I. re-init edge pair sanity ----------------
    init_pair(8'h11, 8'h01, 8'h01);
    @(negedge clk);
    sirq_i[7] = 1'b1;
    wait_cycles(2);
    expect8("final slave IR7 vector", int_vec_o, 8'h2F);
    pic_ack(v);
    expect8("final slave IR7 ack", v, 8'h2F);
    pic_write(S, 1'b0, 8'h67);
    pic_write(M, 1'b0, 8'h62);
    @(negedge clk);
    sirq_i = 8'h00;
    wait_cycles(2);
    expect1("final idle", int_o, 1'b0);
    read_isr(S, r);
    expect8("final slave ISR clean", r, 8'h00);
    read_isr(M, r);
    expect8("final master ISR clean", r, 8'h00);
    read_irr(M, r);
    read_irr(S, r);

    if (errors == 0) begin
      $display("RESULT PASS: tb_xianli32_pic8259 checks=%0d errors=%0d", checks, errors);
      $finish;
    end else begin
      $display("RESULT FAIL: tb_xianli32_pic8259 checks=%0d errors=%0d", checks, errors);
      $fatal(1);
    end
  end

  initial begin
    #20000000;
    $display("RESULT FAIL: tb_xianli32_pic8259 TIMEOUT");
    $fatal(1);
  end

endmodule : tb_xianli32_pic8259
