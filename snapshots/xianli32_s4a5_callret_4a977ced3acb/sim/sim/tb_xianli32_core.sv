// tb_xianli32_core.sv -- M1 real-mode self-checking smoke for xianli32_core.
// ASCII only. Boots at FFFFFFF0, far-jumps to CS=0 IP=0, runs integer, flag,
// stack, call/ret, memory RMW, unaligned, and segment-base tests, then HLTs.
`timescale 1ns/1ps
module tb_xianli32_core;
  import xianli32_pkg::*;

  logic clk;
  logic rst_n;
  xianli32_imem_req_t imem_req;
  xianli32_imem_rsp_t imem_rsp;
  xianli32_dmem_req_t dmem_req;
  xianli32_dmem_rsp_t dmem_rsp;
  xianli32_io_req_t   io_req;
  xianli32_io_rsp_t   io_rsp;
  logic irq, int_vec_valid, nmi, int_ack;
  logic [7:0] int_vec;
  xianli32_trace_t trace;
  xianli32_exc_trace_t exc_trace;
  logic [5:0] dbg_reg;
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
  assign io_rsp = '0;
  assign irq = 1'b0;
  assign int_vec_valid = 1'b0;
  assign int_vec = 8'h00;
  assign nmi = 1'b0;

  // Flat 1 MiB byte memory. The low 20 address bits alias the reset line:
  // physical FFFFFFF0 maps to memory index FFFF0.
  logic [7:0] mem [0:1048575];
  logic [19:0] lbase;
  integer i;
  always_comb begin
    imem_rsp = '0;
    imem_rsp.valid = imem_req.valid;
    lbase = {imem_req.addr[19:4], 4'b0000};
    for (i = 0; i < 16; i = i + 1)
      imem_rsp.data[i*8 +: 8] = mem[lbase + i[19:0]];
    imem_rsp.err = 1'b0;
  end

  // Simple byte-lane data RAM with combinational response.
  integer bk;
  integer ridx;
  integer widx;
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
    dmem_rsp.err = 1'b0;
  end

  integer wbk;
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

  // Commit trace ring for diagnostics.
  logic [31:0] tr_eip [0:255];
  logic [31:0] tr_eax [0:255];
  logic [3:0]  tr_len [0:255];
  integer tr_count;
  integer exc_seen;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tr_count <= 0;
      exc_seen <= 0;
    end else begin
      if (trace.valid) begin
        tr_eip[tr_count[7:0]] <= trace.eip;
        tr_eax[tr_count[7:0]] <= trace.gpr[31:0];
        tr_len[tr_count[7:0]] <= trace.len;
        tr_count <= tr_count + 1;
      end
      if (exc_trace.valid) begin
        exc_seen <= exc_seen + 1;
        if ($test$plusargs("VERBOSE"))
          $display("EXC vector=%0d saved_eip=%08x has_error=%0d err=%08x",
                   exc_trace.vector, exc_trace.saved_eip, exc_trace.has_error, exc_trace.error_code);
      end
    end
  end

  // Tiny one-pass assembler.
  integer code_pc;
  integer fix_n;
  integer fix_pos [0:255];
  integer fix_lab [0:255];
  integer fix_kind [0:255];
  integer labels [0:15];

  task automatic e8(input logic [7:0] b);
    mem[code_pc[19:0]] = b;
    code_pc = code_pc + 1;
  endtask
  task automatic e16(input logic [15:0] v);
    e8(v[7:0]); e8(v[15:8]);
  endtask
  task automatic e32(input logic [31:0] v);
    e8(v[7:0]); e8(v[15:8]); e8(v[23:16]); e8(v[31:24]);
  endtask
  task automatic jcc16(input logic [3:0] cc, input integer lab);
    e8(8'h0F); e8({4'h8, cc});
    fix_pos[fix_n] = code_pc; fix_lab[fix_n] = lab; fix_kind[fix_n] = 2; fix_n = fix_n + 1;
    e16(16'h0000);
  endtask
  task automatic jcc8(input logic [7:0] opc, input integer lab);
    e8(opc);
    fix_pos[fix_n] = code_pc; fix_lab[fix_n] = lab; fix_kind[fix_n] = 1; fix_n = fix_n + 1;
    e8(8'h00);
  endtask
  task automatic jmp16(input integer lab);
    e8(8'hE9);
    fix_pos[fix_n] = code_pc; fix_lab[fix_n] = lab; fix_kind[fix_n] = 2; fix_n = fix_n + 1;
    e16(16'h0000);
  endtask
  task automatic call16(input integer lab);
    e8(8'hE8);
    fix_pos[fix_n] = code_pc; fix_lab[fix_n] = lab; fix_kind[fix_n] = 2; fix_n = fix_n + 1;
    e16(16'h0000);
  endtask
  task automatic set_label(input integer id);
    labels[id] = code_pc;
  endtask
  task automatic patch_fixups;
    integer j;
    integer d;
    d = 0;
    for (j = 0; j < fix_n; j = j + 1) begin
      d = labels[fix_lab[j]] - (fix_pos[j] + ((fix_kind[j] == 1) ? 1 : 2));
      if (fix_kind[j] == 1) begin
        if (d < -128 || d > 127) $fatal(1, "rel8 out of range fixup %0d d=%0d", j, d);
        mem[fix_pos[j]] = d[7:0];
      end else begin
        mem[fix_pos[j]] = d[7:0];
        mem[fix_pos[j] + 1] = d[15:8];
      end
    end
  endtask

  localparam integer L_FAIL = 1;
  localparam integer L_PASS = 2;
  localparam integer L_DEAD = 3;
  localparam integer L_SUB1 = 4;
  localparam integer L_SUB2 = 5;
  localparam integer L_LOOP = 6;

  integer k;
  integer last_n;
  logic [31:0] final_eax;

  task automatic report_and_fail(input string why);
    integer m;
    $display("RESULT FAIL: %s (traces=%0d)", why, tr_count);
    last_n = (tr_count < 40) ? tr_count : 40;
    for (m = tr_count - last_n; m < tr_count; m = m + 1)
      $display("  trace[%0d] eip=%08x len=%0d eax=%08x", m, tr_eip[m & 255], tr_len[m & 255], tr_eax[m & 255]);
    $fatal(1, "xianli32 core smoke failed");
  endtask

  initial begin
    clk = 1'b0;
    rst_n = 1'b0;
    dbg_reg = DBG_EAX;
    for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'h00;

    // Reset vector at FFFFFFF0: EA 00 00 00 00 = JMP FAR 0000:0000.
    mem[20'hFFFF0] = 8'hEA;
    mem[20'hFFFF1] = 8'h00; mem[20'hFFFF2] = 8'h00;
    mem[20'hFFFF3] = 8'h00; mem[20'hFFFF4] = 8'h00;

    code_pc = 0;
    fix_n = 0;
    set_label(0);

    // T1: 16-bit add overflow, cmp, doubled add carry/zero, sub.
    e8(8'hB8); e16(16'h7FFF);            // mov ax,7FFF
    e8(8'h05); e16(16'h0001);            // add ax,1 -> 8000 OF=1
    jcc16(4'h1, L_FAIL);                 // JNO fail (add overflowed, OF must be 1)
    e8(8'h3D); e16(16'h8000);            // cmp ax,8000
    jcc16(4'h5, L_FAIL);                 // JNZ fail
    e8(8'h01); e8(8'hC0);                // add ax,ax -> 0 CF ZF OF PF
    jcc16(4'h3, L_FAIL);                 // JNC fail
    jcc16(4'h5, L_FAIL);                 // JNZ fail
    jcc16(4'h1, L_FAIL);                 // JNO fail
    jcc16(4'hB, L_FAIL);                 // JNP fail
    e8(8'hBB); e16(16'h0005);            // mov bx,5
    e8(8'h29); e8(8'hC3);                // sub bx,ax -> 5
    e8(8'h83); e8(8'hFB); e8(8'h05);     // cmp bx,5
    jcc16(4'h5, L_FAIL);

    // T2: 32-bit immediate/moves, AH/AL split, xchg.
    e8(8'h66); e8(8'hB8); e32(32'h11223344);
    e8(8'hB4); e8(8'hAA);                // mov ah,AA
    e8(8'h04); e8(8'h10);                // add al,10 -> 54
    e8(8'h66); e8(8'h3D); e32(32'h1122AA54);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'h89); e8(8'hC3);     // mov ebx,eax
    e8(8'h66); e8(8'h39); e8(8'hD8);     // cmp eax,ebx
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hB9); e32(32'h00000005); // mov ecx,5
    e8(8'h66); e8(8'h87); e8(8'hC8);     // xchg eax,ecx
    e8(8'h66); e8(8'h83); e8(8'hF8); e8(8'h05); // cmp eax,5
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'h81); e8(8'hF9); e32(32'h1122AA54);
    jcc16(4'h5, L_FAIL);

    // T3: add/adc, carry flag ops, inc/neg/not/dec.
    e8(8'h66); e8(8'hBA); e32(32'hFFFFFFFF);
    e8(8'h66); e8(8'h83); e8(8'hC2); e8(8'h01); // add edx,1 -> 0 CF=1
    e8(8'h66); e8(8'h83); e8(8'hD2); e8(8'h00); // adc edx,0 -> 1 CF=0
    e8(8'h66); e8(8'h83); e8(8'hFA); e8(8'h01); // cmp edx,1
    jcc16(4'h5, L_FAIL);
    e8(8'hF9); e8(8'hF5);                // stc; cmc -> CF=0
    jcc16(4'h2, L_FAIL);                 // JC fail
    e8(8'hF8); e8(8'hF9); e8(8'hF5);     // clc; stc; cmc -> CF=0
    jcc16(4'h2, L_FAIL);
    e8(8'h66); e8(8'hBB); e32(32'h7FFFFFFF);
    e8(8'h66); e8(8'hFF); e8(8'hC3);     // inc ebx -> 80000000 OF=1
    jcc16(4'h1, L_FAIL);                 // JNO fail (inc overflowed, OF must be 1)
    e8(8'h66); e8(8'h81); e8(8'hFB); e32(32'h80000000);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hF7); e8(8'hDB);     // neg ebx CF=1 OF=1
    jcc16(4'h3, L_FAIL);                 // JNC fail
    jcc16(4'h1, L_FAIL);                 // JNO fail (neg INT_MIN sets OF=1)
    e8(8'h66); e8(8'h81); e8(8'hFB); e32(32'h80000000);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hF7); e8(8'hD3);     // not ebx -> 7FFFFFFF
    e8(8'h66); e8(8'h81); e8(8'hFB); e32(32'h7FFFFFFF);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hFF); e8(8'hCB);     // dec ebx -> 7FFFFFFE
    e8(8'h66); e8(8'h81); e8(8'hFB); e32(32'h7FFFFFFE);
    jcc16(4'h5, L_FAIL);

    // T4: loop with short backward JNZ and LEA with 16-bit addressing.
    e8(8'hB9); e16(16'h0005);            // mov cx,5
    e8(8'h31); e8(8'hC0);                // xor ax,ax
    set_label(L_LOOP);
    e8(8'h40);                           // inc ax
    e8(8'h49);                           // dec cx
    jcc8(8'h75, L_LOOP);                 // jnz loop
    e8(8'h3D); e16(16'h0005);
    jcc16(4'h5, L_FAIL);
    e8(8'hBB); e16(16'h0100);            // mov bx,100
    e8(8'hBE); e16(16'h0020);            // mov si,20
    e8(8'h8D); e8(8'h50); e8(8'h04);     // lea dx,[bx+si+4]
    e8(8'h81); e8(8'hFA); e16(16'h0124);
    jcc16(4'h5, L_FAIL);

    // T5: aligned dword store/load, byte and word RMW, unaligned accesses.
    e8(8'h66); e8(8'hB8); e32(32'hCAFEBABE);
    e8(8'h66); e8(8'h89); e8(8'h06); e16(16'h2000); // mov [2000],eax
    e8(8'h66); e8(8'h31); e8(8'hC0);     // xor eax,eax
    e8(8'h66); e8(8'h8B); e8(8'h1E); e16(16'h2000); // mov ebx,[2000]
    e8(8'h66); e8(8'h81); e8(8'hFB); e32(32'hCAFEBABE);
    jcc16(4'h5, L_FAIL);
    e8(8'hC6); e8(8'h06); e16(16'h2004); e8(8'h7F); // mov byte [2004],7F
    e8(8'hFE); e8(8'h06); e16(16'h2004);            // inc byte [2004] -> 80
    e8(8'h80); e8(8'h3E); e16(16'h2004); e8(8'h80); // cmp byte [2004],80
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hC7); e8(8'h06); e16(16'h2006); e16(16'h1234);
    e8(8'h66); e8(8'h81); e8(8'h06); e16(16'h2006); e16(16'h0102);
    e8(8'h66); e8(8'h81); e8(8'h3E); e16(16'h2006); e16(16'h1336);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'hB8); e32(32'h01020304);
    e8(8'h66); e8(8'h89); e8(8'h06); e16(16'h2011); // mov [2011],eax (unaligned)
    e8(8'h66); e8(8'h8B); e8(8'h1E); e16(16'h2011); // mov ebx,[2011]
    e8(8'h66); e8(8'h39); e8(8'hC3);                 // cmp ebx,eax
    jcc16(4'h5, L_FAIL);
    e8(8'hB8); e16(16'hBEEF);
    e8(8'h89); e8(8'h06); e16(16'h2021); // mov word [2021],ax (unaligned)
    e8(8'h8B); e8(8'h0E); e16(16'h2021); // mov cx,[2021]
    e8(8'h81); e8(8'hF9); e16(16'hBEEF);
    jcc16(4'h5, L_FAIL);

    // T6: stack, call/ret, ret imm16, subroutines.
    e8(8'hBC); e16(16'h3000);            // mov sp,3000
    e8(8'h89); e8(8'hE5);                // mov bp,sp
    e8(8'hB8); e16(16'h1111);
    e8(8'h50);                           // push ax
    e8(8'hB8); e16(16'h2222);
    e8(8'h50);                           // push ax
    e8(8'h5B);                           // pop bx -> 2222
    e8(8'h81); e8(8'hFB); e16(16'h2222);
    jcc16(4'h5, L_FAIL);
    e8(8'h59);                           // pop cx -> 1111
    e8(8'h81); e8(8'hF9); e16(16'h1111);
    jcc16(4'h5, L_FAIL);
    e8(8'h81); e8(8'hFC); e16(16'h3000); // cmp sp,3000
    jcc16(4'h5, L_FAIL);
    e8(8'h6A); e8(8'h7F);                // push imm8 7F
    e8(8'h5A);                           // pop dx
    e8(8'h83); e8(8'hFA); e8(8'h7F);     // cmp dx,7F
    jcc16(4'h5, L_FAIL);
    e8(8'h68); e16(16'h1234);            // push imm16 1234
    e8(8'h5E);                           // pop si
    e8(8'h81); e8(8'hFE); e16(16'h1234);
    jcc16(4'h5, L_FAIL);
    call16(L_SUB1);
    e8(8'h3D); e16(16'h4321);
    jcc16(4'h5, L_FAIL);
    e8(8'h81); e8(8'hFC); e16(16'h3000);
    jcc16(4'h5, L_FAIL);
    e8(8'h6A); e8(8'h55);                // push arg 55
    call16(L_SUB2);
    e8(8'h81); e8(8'hFC); e16(16'h3000);
    jcc16(4'h5, L_FAIL);
    e8(8'h3D); e16(16'h0055);
    jcc16(4'h5, L_FAIL);

    // T7: DS reload and ES override memory addressing.
    e8(8'hB8); e16(16'h1234);
    e8(8'h8E); e8(8'hD8);                // mov ds,ax
    e8(8'hC7); e8(8'h06); e16(16'h0010); e16(16'h55AA); // mov word [0010],55AA via DS
    e8(8'h8B); e8(8'h06); e16(16'h0010);                // mov ax,[0010]
    e8(8'h3D); e16(16'h55AA);
    jcc16(4'h5, L_FAIL);
    e8(8'h66); e8(8'h31); e8(8'hC0);     // xor eax,eax
    e8(8'h8E); e8(8'hD8);                // mov ds,ax (restore DS=0)
    e8(8'hB8); e16(16'h2000);
    e8(8'h8E); e8(8'hC0);                // mov es,ax
    e8(8'h66); e8(8'h31); e8(8'hC0);     // xor eax,eax
    e8(8'hB8); e16(16'hBEEF);
    e8(8'h26); e8(8'h66); e8(8'h89); e8(8'h06); e16(16'h0010); // mov [es:10],eax
    e8(8'h66); e8(8'h31); e8(8'hC0);
    e8(8'h26); e8(8'h66); e8(8'h8B); e8(8'h06); e16(16'h0010); // mov eax,[es:10]
    e8(8'h66); e8(8'h3D); e32(32'h0000BEEF);
    jcc16(4'h5, L_FAIL);

    jmp16(L_PASS);                       // E9 rel16 over dead code
    set_label(L_DEAD);
    e8(8'h66); e8(8'hB8); e32(32'hDEADBEEF); e8(8'hF4);
    set_label(L_PASS);
    e8(8'h66); e8(8'hB8); e32(32'h600D600D);
    e8(8'hF4);                           // HLT
    set_label(L_FAIL);
    e8(8'h66); e8(8'hB8); e32(32'hBAD0BEEF);
    e8(8'hF4);
    set_label(L_SUB1);
    e8(8'hB8); e16(16'h4321);
    e8(8'hC3);                           // ret
    set_label(L_SUB2);
    e8(8'h89); e8(8'hE5);                // mov bp,sp
    e8(8'h8B); e8(8'h46); e8(8'h02);     // mov ax,[bp+2] (mod=01 reg=000 rm=110 BP)
    e8(8'hC2); e16(16'h0002);            // ret 2

    patch_fixups();
    if ($test$plusargs("VERBOSE"))
      $display("CODE_END %0d bytes, labels pass=%0d fail=%0d sub1=%0d sub2=%0d",
               code_pc, labels[L_PASS], labels[L_FAIL], labels[L_SUB1], labels[L_SUB2]);

    repeat (4) @(posedge clk);
    rst_n = 1'b1;

    for (k = 0; k < 40000; k = k + 1) begin
      @(posedge clk);
      #1;
      if (halted) k = 40000;
    end
    repeat (4) @(posedge clk);
    #1;

    if (!halted) begin
      report_and_fail($sformatf("core did not halt: traces=%0d last_trace_eip=%08x",
                                tr_count, tr_eip[(tr_count-1) & 255]));
    end
    if (exc_seen != 0) report_and_fail("unexpected exception trace");
    if (tr_count < 80) report_and_fail("too few committed instructions");
    if (tr_eip[0] !== 32'h0000FFF0) report_and_fail("first trace eip is not reset FFF0");
    if (tr_eip[1] !== 32'h00000000) report_and_fail("second trace eip is not 0000 after far jump");
    if (mem[20'h12350] !== 8'hAA || mem[20'h12351] !== 8'h55)
      report_and_fail("DS-relative store did not land at 12350");
    if (mem[20'h20010] !== 8'hEF || mem[20'h20011] !== 8'hBE ||
        mem[20'h20012] !== 8'h00 || mem[20'h20013] !== 8'h00)
      report_and_fail("ES-override store did not land at 20010");

    dbg_reg = DBG_EAX; #1;
    final_eax = dbg_data;
    if (final_eax !== 32'h600D600D)
      report_and_fail($sformatf("final EAX=%08x expected 600D600D", final_eax));
    dbg_reg = DBG_CS; #1;
    if (dbg_data[15:0] !== 16'h0000) report_and_fail("CS selector not zero after far jump");
    dbg_reg = DBG_CS_BASE; #1;
    if (dbg_data !== 32'h00000000) report_and_fail("CS base not zero after far jump");
    dbg_reg = DBG_DS; #1;
    if (dbg_data[15:0] !== 16'h0000) report_and_fail("DS not restored to zero");
    dbg_reg = DBG_ES; #1;
    if (dbg_data[15:0] !== 16'h2000) report_and_fail("ES selector not 2000");

    $display("RESULT PASS: xianli32_core M1 smoke, %0d committed instructions, final EAX=%08x",
             tr_count, final_eax);
    $finish;
  end

  initial begin
    #10000000;
    report_and_fail($sformatf("simulation timeout: traces=%0d last_trace_eip=%08x",
                              tr_count, tr_eip[(tr_count-1) & 255]));
  end

endmodule
