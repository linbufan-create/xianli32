// tb_xianli32_pipeline.sv -- compare complete in-order commit streams.
// Hand-encoded real-mode cases exercise RAW dependencies, wrong-path HLT,
// line splits, wrap, a code patch, a 15-byte NOP and a faulting divide.
// Run scripts/run_pipeline_test.ps1. Success marker: PIPELINE PASS.
module tb_xianli32_pipeline;
  import xianli32_pkg::*;

  logic clk;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  logic [7:0] image [0:255];
  xianli32_imem_req_t ireq [0:1];
  xianli32_imem_rsp_t irsp [0:1];
  xianli32_dmem_req_t dreq [0:1];
  xianli32_dmem_rsp_t drsp [0:1];
  xianli32_trace_t tr [0:1];
  xianli32_exc_trace_t ex [0:1];
  xianli32_trace_t history [0:1][0:63];
  logic halted [0:1];
  logic patched [0:1];
  logic [31:0] eax [0:1];
  int cycles [0:1], commits [0:1], requests [0:1], writes [0:1];
  int errors, overlap, redirects, partials, held;
  int test_case;
  logic [1:0] stopped;
  localparam logic [7:0] PATCH_ADDR = RESET_EIP[7:0] + 8'd37;

  for (genvar g = 0; g < 2; g++) begin : cpu
    logic iready;
    assign iready = (cycles[g] % 3 != 0);
    xianli32_core #(.TRACE_LEVEL(TRACE_FULL), .PIPELINE(g == 1)) dut (
      .clk_i(clk), .rst_ni(rst_n),
      .imem_req_o(ireq[g]), .imem_req_ready_i(iready), .imem_rsp_i(irsp[g]),
      .dmem_req_o(dreq[g]), .dmem_req_ready_i(1'b1), .dmem_rsp_i(drsp[g]),
      .io_req_o(), .io_req_ready_i(1'b1), .io_rsp_i('0),
      .irq_i(1'b0), .int_vec_valid_i(1'b0), .int_vec_i(8'd0), .nmi_i(1'b0),
      .int_ack_o(), .trace_o(tr[g]), .exc_trace_o(ex[g]),
      .dbg_reg_i(DBG_EAX), .dbg_data_o(eax[g]), .halted_o(halted[g]),
      .tlb_valid_o(), .tlb_pend_valid_o(), .wakeable_hlt_o(), .sleeping_o()
    );

    // Mirror a 256-byte memory across the reset segment and low data
    // addresses. Responses are registered. The only legal store updates
    // the very next opcode in the current fetch line, F4 -> 40.
    function automatic logic [7:0] read_byte(input logic [7:0] addr);
      if (patched[g] && (addr == PATCH_ADDR)) read_byte = 8'h40;
      else read_byte = image[addr - RESET_EIP[7:0]];
    endfunction
    always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin
        irsp[g] <= '0;
        drsp[g] <= '0;
        patched[g] <= 1'b0;
        writes[g] <= 0;
        requests[g] <= 0;
      end else begin
        irsp[g].valid <= ireq[g].valid && iready;
        if (ireq[g].valid && iready) begin
          requests[g] <= requests[g] + 1;
          for (int j = 0; j < 16; j++)
            irsp[g].data[j*8 +: 8] <= read_byte(ireq[g].addr[7:0] + j[7:0]);
        end
        drsp[g].valid <= dreq[g].valid;
        if (dreq[g].valid) begin
          if (!dreq[g].write || (dreq[g].addr[7:0] !== PATCH_ADDR) ||
              (dreq[g].size !== 2'd0) || (dreq[g].wdata[7:0] !== 8'h40))
            $fatal(1, "FAIL unexpected data access on CPU %0d", g);
          writes[g] <= writes[g] + 1;
          patched[g] <= 1'b1;
        end
      end
    end
  end

  task automatic check_ok(input logic condition, input string what);
    if (condition !== 1'b1) begin
      errors++;
      $display("FAIL case=%0d %s", test_case, what);
    end
  endtask

  task automatic run_case(input int which);
    int pos;
    test_case = which;
    rst_n = 1'b0;
    stopped = '0;
    overlap = 0;
    redirects = 0;
    partials = 0;
    held = 0;
    for (int g = 0; g < 2; g++) begin
      cycles[g] = 0;
      commits[g] = 0;
    end
    for (int i = 0; i < 256; i++) image[i] = 8'hF4;
    if (which == 0) begin
      // AX=1; inc; adc 3; cmp 5; je +2. Both skipped bytes are poison.
      image[0]=8'hB8; image[1]=1; image[2]=0; image[3]=8'h40;
      image[4]=8'h83; image[5]=8'hD0; image[6]=3;
      image[7]=8'h3D; image[8]=5; image[9]=0;
      image[10]=8'h74; image[11]=2; image[14]=8'h90;
      // MOV BX,1234h straddles the line and the real-mode IP wrap.
      image[15]=8'hBB; image[16]=8'h34; image[17]=8'h12;
      image[18]=8'h01; image[19]=8'hD8; image[20]=8'h89; image[21]=8'hC2;
      image[22]=8'hB9; image[23]=8; image[24]=0;
      image[25]=8'h40; image[26]=8'hE2; image[27]=8'hFD;
      for (int i = 28; i < 32; i++) image[i]=8'h90;
      image[32]=8'hC6; image[33]=8'h06; image[34]=PATCH_ADDR;
      image[35]=0; image[36]=8'h40; image[37]=8'hF4; image[38]=8'h90;
      for (int i = 39; i < 53; i++) image[i]=8'h66;
      image[53]=8'h90;
    end else if (which == 1) begin
      // MOV AX,7; MOV BX,0; DIV BX; INC AX. INC must not retire.
      image[0]=8'hB8; image[1]=7; image[2]=0;
      image[3]=8'hBB; image[4]=0; image[5]=0;
      image[6]=8'hF7; image[7]=8'hF3; image[8]=8'h40;
    end else begin
      image[0]=8'h90;
      for (int i = 1; i <= 15; i++) image[i]=8'h66;
      image[16]=8'h90;
    end
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    for (int tick = 0; tick < 3000 && stopped != 2'b11; tick++) begin
      @(negedge clk);
      if (cpu[1].dut.pipe_feed_c && cpu[1].dut.dec_byte_valid_c &&
          cpu[1].dut.dec_byte_req && (cpu[1].dut.state_q == 4'd1)) overlap++;
      if (cpu[1].dut.pipe_valid_q && (cpu[1].dut.state_q == 4'd0)) begin
        if (!cpu[1].dut.pipe_take_c) redirects++;
        else if (cpu[1].dut.dec_byte_req && !cpu[1].dut.line_hit) partials++;
        else if (cpu[1].dut.pipe_done_q) held++;
      end
      for (int g = 0; g < 2; g++) begin
        if (!stopped[g]) begin
          cycles[g]++;
          if (tr[g].valid) begin
            if (commits[g] >= 64) $fatal(1, "FAIL runaway trace");
            history[g][commits[g]] = tr[g];
            commits[g]++;
          end
          if (ex[g].valid) begin
            check_ok(which != 0, "unexpected exception");
            check_ok(ex[g].vector == (which == 1 ? EXC_DE : EXC_UD), "fault vector");
            check_ok(ex[g].saved_eip == RESET_EIP + (which == 1 ? 6 : 1), "fault EIP");
            stopped[g] = 1'b1;
          end else if (halted[g]) begin
            check_ok(which == 0, "halted without expected fault");
            stopped[g] = 1'b1;
          end
        end
      end
    end
    check_ok(stopped == 2'b11, "timeout");
    check_ok(commits[0] == commits[1], "commit count mismatch");
    for (int i = 0; i < commits[0]; i++) begin
      if (history[0][i] !== history[1][i]) begin
        errors++;
        $display("FAIL trace %0d serial=%h pipe=%h", i, history[0][i], history[1][i]);
      end
    end
    for (int g = 0; g < 2; g++) begin
      check_ok(writes[g] == (which == 0 ? 1 : 0), "store count");
      check_ok(commits[g] == (which == 0 ? 35 : (which == 1 ? 2 : 1)), "retired count");
      if (which == 0) begin
        check_ok(eax[g] == 32'h0000_1242, "AX after branch, loop and code patch");
        pos = commits[g] - 2;
        if (pos >= 0) check_ok(history[g][pos].len == 15, "15-byte instruction");
      end else if (which == 1) check_ok(eax[g] == 7, "younger INC leaked");
    end
    if (which == 0) begin
      check_ok(overlap > 0 && held > 0, "no concurrent execution and decode");
      check_ok(redirects == 8, "missing branch squashes");
      check_ok(partials > 0, "missing partial decode at line end");
      check_ok(cycles[1] < cycles[0], "no cycle reduction");
      check_ok(requests[1] < requests[0], "no line reuse");
    end
    $display("case=%0d commits=%0d cycles=%0d/%0d fetches=%0d/%0d overlap=%0d flush=%0d split=%0d held=%0d",
             which, commits[1], cycles[0], cycles[1], requests[0], requests[1],
             overlap, redirects, partials, held);
  endtask

  initial begin
    clk = 1'b0;
    errors = 0;
    for (int test_id = 0; test_id < 3; test_id++) run_case(test_id);
    if (errors != 0) $fatal(1, "PIPELINE FAIL errors=%0d", errors);
    $display("PIPELINE PASS");
    $finish;
  end
endmodule : tb_xianli32_pipeline
