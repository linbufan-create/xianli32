// tb_xianli32_batch3.sv -- directed self-test bench for ISA gap batch 3.
// Phase 1 (protected mode): runs sim/tests/batch3_selftest.asm to a signature
// halt, then checks scratch memory and debug registers against independent
// expected values.
// Phase 2 (real mode): runs sim/tests/batch3_rm.asm slots and checks positive
// real-mode behavior plus #UD/#GP triple-fault vectors and saved EIPs.
`timescale 1ns/1ps
module tb_xianli32_batch3;
  import xianli32_pkg::*;

  // Independently counted from the directed test: 24 LLDT/LTR faults
  // (17 + 7 hotfix D3 selector-error-code cases) + 19 MOV CR faults
  // + 12 MOV DR faults + 7 MSR faults + 11 invalid/INVLPG = 73.
  localparam integer EXPECTED_EXC = 73;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic irq = 1'b0, int_vec_valid = 1'b0, nmi = 1'b0, int_ack;
  logic [7:0] int_vec = 8'h00;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg = 6'd0;
  logic [31:0] dbg_data;
  logic halted;

  xianli32_core #(.TRACE_LEVEL(TRACE_FULL)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_o(imem_req), .imem_req_ready_i(1'b1), .imem_rsp_i(imem_rsp),
    .dmem_req_o(dmem_req), .dmem_req_ready_i(1'b1), .dmem_rsp_i(dmem_rsp),
    .io_req_o(io_req), .io_req_ready_i(1'b0), .io_rsp_i(io_rsp),
    .irq_i(irq), .int_vec_valid_i(int_vec_valid), .int_vec_i(int_vec),
    .nmi_i(nmi), .int_ack_o(int_ack),
    .trace_o(trace), .exc_trace_o(exc_trace),
    .dbg_reg_i(dbg_reg), .dbg_data_o(dbg_data), .halted_o(halted)
  );

  always #5 clk = ~clk;

  logic [7:0] mem [0:1048575];
  logic [19:0] ibase;
  integer i;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    ibase = {imem_req.addr[19:4], 4'b0000};
    for (i = 0; i < 16; i = i + 1)
      imem_rsp.data[i*8 +: 8] = mem[ibase + i[19:0]];
  end

  integer bk, ridx, widx, wbk;
  logic [19:0] wbase;
  always_comb begin
    dmem_rsp = '0;
    dmem_rsp.valid = dmem_req.valid;
    ridx = 0;
    wbase = {dmem_req.addr[19:2], 2'b00};
    for (bk = 0; bk < 4; bk = bk + 1) begin
      if (dmem_req.be[bk]) begin
        if (!dmem_req.write)
          dmem_rsp.rdata[ridx*8 +: 8] = mem[wbase + bk[19:0]];
        ridx = ridx + 1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst_n && dmem_req.valid && dmem_req.write) begin
      widx = 0;
      for (wbk = 0; wbk < 4; wbk = wbk + 1) begin
        if (dmem_req.be[wbk]) begin
          mem[{dmem_req.addr[19:2], 2'b00} + wbk[19:0]] <= 8'(dmem_req.wdata >> (8 * widx));
          widx = widx + 1;
        end
      end
    end
  end

  integer tr_count = 0;
  integer exc_seen = 0;
  logic [31:0] last_eip = 32'd0;
  logic [7:0] last_exc_vec = 8'd0;
  logic [31:0] last_exc_eip = 32'd0;
  logic [31:0] last_exc_err = 32'd0;
  logic last_exc_has_err = 1'b0;
  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (trace.valid) begin
        tr_count <= tr_count + 1;
        last_eip <= trace.eip;
      end
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        last_exc_vec <= exc_trace.vector;
        last_exc_eip <= exc_trace.saved_eip;
        last_exc_err <= exc_trace.error_code;
        last_exc_has_err <= exc_trace.has_error;
      end
    end
  end

  function automatic [31:0] rd32(input [19:0] a);
    rd32 = {mem[a + 20'd3], mem[a + 20'd2], mem[a + 20'd1], mem[a]};
  endfunction
  function automatic [15:0] rd16(input [19:0] a);
    rd16 = {mem[a + 20'd1], mem[a]};
  endfunction

  task automatic chk(input logic cond, input string msg);
    begin
      if (!cond) begin
        $display("RESULT FAIL: %s (state=%0d tr=%0d exc_seen=%0d last_eip=%08x)", msg, dut.state_q, tr_count, exc_seen, last_eip);
        $fatal(1);
      end
    end
  endtask

  task automatic run_until_stop(input integer maxc);
    integer n;
    logic done;
    begin
      done = 1'b0;
      for (n = 0; n < maxc && !done; n = n + 1) begin
        @(posedge clk); #1;
        if ((dut.state_q == 4'd5) || (dut.state_q == 4'd7))
          done = 1'b1;
      end
      if (!done) begin
        $display("RESULT FAIL: timeout state=%0d tr=%0d exc_seen=%0d last_eip=%08x", dut.state_q, tr_count, exc_seen, last_eip);
        $display("MEMDBG 1000=%08x 2FF0=%08x 2FF8=%08x 3000=%08x 3004=%08x 20000=%08x 20004=%08x 21000=%08x 22000=%08x 22020=%08x 23000=%08x", rd32(20'h01000), rd32(20'h02FF0), rd32(20'h02FF8), rd32(20'h03000), rd32(20'h03004), rd32(20'h20000), rd32(20'h20004), rd32(20'h21000), rd32(20'h22000), rd32(20'h22020), rd32(20'h23000));
        $fatal(1);
      end
    end
  endtask

  task automatic rd_dbg(input [5:0] sel, output [31:0] val);
    begin
      dbg_reg = sel;
      #1;
      val = dbg_data;
    end
  endtask

  task automatic set_tramp(input [15:0] cs, input [15:0] ip);
    begin
      mem[20'hFFFF0] = 8'hEA;
      mem[20'hFFFF1] = ip[7:0];
      mem[20'hFFFF2] = ip[15:8];
      mem[20'hFFFF3] = cs[7:0];
      mem[20'hFFFF4] = cs[15:8];
    end
  endtask

  task automatic start_rm(input [15:0] cs, input [15:0] ip);
    begin
      rst_n = 1'b0;
      set_tramp(cs, ip);
      repeat (4) @(posedge clk);
      #1;
      rst_n = 1'b1;
    end
  endtask

  task automatic run_rm_fault(input [15:0] cs, input [15:0] ip, input [7:0] vec, input [31:0] eip, input logic has_err);
    integer exc_before;
    begin
      exc_before = exc_seen;
      start_rm(cs, ip);
      run_until_stop(20000);
      chk(dut.state_q == 4'd7, "RM fault phase did not end in S_EXC_HALT");
      chk(exc_seen == exc_before + 1, "RM fault phase exception count");
      chk(last_exc_vec == vec, "RM fault vector");
      chk(last_exc_eip == eip, "RM fault saved_eip");
      chk(last_exc_has_err == has_err, "RM fault has_error");
      $display("PHASE RM fault at cs=%04x ip=%04x -> vector %0d saved_eip=%08x has_error=%0d err=%08x", cs, ip, vec, eip, last_exc_has_err, last_exc_err);
    end
  endtask

  integer k;
  integer base_exc;
  logic [31:0] v;
  initial begin
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;
    $readmemh("C:/Tools/x86_cpu_from_scratch/build/c190_batch3/build/batch3.hex", mem);
    set_tramp(16'h0000, 16'h1000);
    repeat (4) @(posedge clk);
    #1;
    rst_n = 1'b1;
    run_until_stop(1500000);

    // ---------------- Phase 1: protected mode ----------------
    chk(dut.state_q == 4'd5, "PM phase did not end in S_HALT");
    rd_dbg(DBG_EAX, v);
    $display("INFO PM: tr=%0d exc=%0d signature=%08x fault_tests=%0d early=%08x eax=%08x", tr_count, exc_seen, rd32(20'hC0F0), rd32(20'hC0F4), rd32(20'hC0F8), v);
    chk(exc_seen == EXPECTED_EXC, "PM hardware exception count");
    chk(rd32(20'hC0F0) == 32'h600D3B03, "PM signature scratch [C0F0]");
    chk(rd32(20'hC0F4) == EXPECTED_EXC, "PM fault_tests counter [C0F4]");
    chk(rd32(20'hC0F8) == 32'd0, "PM guard word [C0F8]");

    rd_dbg(DBG_EAX, v); chk(v == 32'h600D3B03, "PM EAX signature");
    rd_dbg(DBG_CR2, v); chk(v == 32'hDEADBEEF, "PM CR2 final");
    rd_dbg(DBG_CR3, v); chk(v == 32'h00321000, "PM CR3 final");
    rd_dbg(DBG_CR4, v); chk(v == 32'h00000040, "PM CR4 final (MCE only; DE cleared)");
    rd_dbg(DBG_TR, v);  chk(v == 32'h00000050, "PM TR final");
    rd_dbg(DBG_LDTR, v); chk(v == 32'h00000038, "PM LDTR final");
    rd_dbg(DBG_GDTR_BASE, v); chk(v == 32'h00020000, "PM GDTR base final");
    rd_dbg(DBG_GDTR_LIMIT, v); chk(v == 32'h000000B7, "PM GDTR limit final");
    rd_dbg(DBG_IDTR_BASE, v); chk(v == 32'h00021000, "PM IDTR base final");
    rd_dbg(DBG_IDTR_LIMIT, v); chk(v == 32'h0000006F, "PM IDTR limit final");

    // Sentinel observations from SGDT/SIDT/SLDT/STR memory forms.
    chk(rd16(20'hC000) == 16'h01FF, "SGDT alt limit");
    chk(rd32(20'hC002) == 32'h12345678, "SGDT alt base");
    chk(rd32(20'hC006) == 32'hCCCCCCCC, "SGDT alt trailing sentinel");
    chk(rd16(20'hC010) == 16'h01FF, "o16 SGDT alt limit");
    chk(rd32(20'hC012) == 32'h00345678, "o16 SGDT alt base low 24 bits");
    chk(rd32(20'hC016) == 32'hCCCCCCCC, "o16 SGDT alt trailing sentinel");
    chk(rd16(20'hC020) == 16'h00B7, "SGDT limit");
    chk(rd32(20'hC022) == 32'h00020000, "SGDT base");
    chk(rd32(20'hC026) == 32'hCCCCCCCC, "SGDT trailing sentinel");
    chk(rd16(20'hC030) == 16'h00B7, "o16 SGDT limit");
    chk(rd32(20'hC032) == 32'h00020000, "o16 SGDT base low 24 bits");
    chk(rd32(20'hC036) == 32'hCCCCCCCC, "o16 SGDT trailing sentinel");
    chk(rd16(20'hC040) == 16'h03FF, "SIDT alt limit");
    chk(rd32(20'hC042) == 32'h89ABCDEF, "SIDT alt base");
    chk(rd32(20'hC046) == 32'hCCCCCCCC, "SIDT trailing sentinel");
    chk(rd16(20'hC050) == 16'h03FF, "o16 SIDT alt limit");
    chk(rd32(20'hC052) == 32'h00ABCDEF, "o16 SIDT alt base low 24 bits");
    chk(rd32(20'hC056) == 32'hCCCCCCCC, "o16 SIDT alt trailing sentinel");
    chk(rd16(20'hC060) == 16'h006F, "SIDT limit after LIDT restore");
    chk(rd32(20'hC062) == 32'h00021000, "SIDT base after LIDT restore");
    chk(rd32(20'hC066) == 32'hCCCCCCCC, "SIDT trailing sentinel after LIDT restore");
    chk(rd16(20'hC070) == 16'h006F, "o16 SIDT limit after LIDT restore");
    chk(rd32(20'hC072) == 32'h00021000, "o16 SIDT base after LIDT restore");
    chk(rd32(20'hC076) == 32'hCCCCCCCC, "o16 SIDT trailing sentinel after LIDT restore");
    chk(rd32(20'hC080) == 32'hAABB0038, "SLDT mem32 after LLDT: 2-byte write, upper bytes preserved");
    chk(rd32(20'hC088) == 32'h11220050, "STR mem32 after LTR: 2-byte write, upper bytes preserved");
    chk(rd16(20'hC0A8) == 16'h00B7, "final SGDT limit");
    chk(rd32(20'hC0AA) == 32'h00020000, "final SGDT base");
    chk(rd32(20'hC0AE) == 32'hCCCCCCCC, "final SGDT trailing sentinel");

    // GDT side effects of LLDT and LTR, checked directly in memory.
    chk(rd32(20'h20048) == 32'h30000067, "GDT[9] low dword after LTR");
    chk(rd32(20'h2004C) == 32'h00008B00, "GDT[9] high dword: busy bit set by LTR");
    chk(rd32(20'h20050) == 32'h30000067, "GDT[10] low dword after LTR");
    chk(rd32(20'h20054) == 32'h00008300, "GDT[10] high dword: busy bit set by LTR");
    chk(rd32(20'h20040) == 32'h0000FFFF, "GDT[8] low dword untouched");
    chk(rd32(20'h20044) == 32'h00CF1200, "GDT[8] high dword untouched");
    chk(rd32(20'h20058) == 32'h30000067, "GDT[11] low dword untouched");
    chk(rd32(20'h2005C) == 32'h00008B00, "GDT[11] high dword untouched (already busy)");

    $display("PHASE PM PASS: exc_seen=%0d tr_count=%0d signature=%08x", exc_seen, tr_count, rd32(20'hC0F0));

    // ---------------- Phase 2: real-mode positive ----------------
    base_exc = exc_seen;
    start_rm(16'h3000, 16'h0000);
    run_until_stop(200000);
    rd_dbg(DBG_EAX, v);
    chk(dut.state_q == 4'd5, "RM positive phase did not end in S_HALT");
    chk(v == 32'h0000B001, "RM positive phase final EAX");
    chk(exc_seen == base_exc, "RM positive phase unexpected exceptions");
    chk(rd16(20'hC0B8) == 16'hFFFF, "RM SGDT limit = reset 0xFFFF");
    chk(rd32(20'hC0BA) == 32'h00000000, "RM SGDT base bytes C0BA..C0BD = 0");
    chk(mem[20'hC0BE] == 8'hCC && mem[20'hC0BF] == 8'hCC, "RM SGDT trailing sentinel");
    chk(rd16(20'hC0C0) == 16'h03FF, "RM SIDT limit = reset 0x03FF");
    chk(rd32(20'hC0C2) == 32'h00000000, "RM SIDT base bytes C0C2..C0C5 = 0");
    chk(mem[20'hC0C6] == 8'hCC && mem[20'hC0C7] == 8'hCC, "RM SIDT trailing sentinel");
    $display("PHASE RM positive PASS: eax=%08x", v);

    // ---------------- Phase 3: real-mode negative ----------------
    run_rm_fault(16'h3000, 16'h0100, 8'd6,  32'h00000100, 1'b0); // LAR
    run_rm_fault(16'h3000, 16'h0200, 8'd6,  32'h00000200, 1'b0); // VERR
    run_rm_fault(16'h3000, 16'h0300, 8'd6,  32'h00000300, 1'b0); // LLDT
    run_rm_fault(16'h3000, 16'h0400, 8'd6,  32'h00000400, 1'b0); // INVLPG
    run_rm_fault(16'h3000, 16'h0500, 8'd6,  32'h00000500, 1'b0); // LSL
    run_rm_fault(16'h3000, 16'h0600, 8'd13, 32'h00000606, 1'b1); // RDMSR in real mode
    run_rm_fault(16'h3000, 16'h0700, 8'd13, 32'h00000706, 1'b1); // WRMSR in real mode
    run_rm_fault(16'h3000, 16'h0800, 8'd6,  32'h00000800, 1'b0); // MOV eax, CR1

    $display("RESULT PASS: xianli32_core batch3 directed selftest: %0d PM hardware exceptions, %0d RM phases, %0d committed instructions", EXPECTED_EXC, 9, tr_count);
    $finish;
  end
endmodule
