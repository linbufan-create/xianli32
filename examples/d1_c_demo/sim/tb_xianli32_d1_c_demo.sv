// tb_xianli32_d1_c_demo.sv -- D1 cloud slice harness: real compiled C on the
// real accepted S4a5 SoC RTL. Instantiates ONLY xianli32_soc (WAKEABLE_HLT=1);
// preloads the guest image and reset trampoline through the simulation-only
// boot port while reset is asserted. Authoritative output is decoded ONLY from
// the top-level uart_txd_o pin (8N1, 16*div clk per bit, divisor 12 reset
// default). Hierarchical reads are corroboration only; no force/deposit after
// reset release. ASCII only.
`timescale 1ns/1ps
module tb_xianli32_d1_c_demo;
  import xianli32_pkg::*;

  localparam int UART_DIVISOR = 12;
  localparam int BIT_CLKS = 16 * UART_DIVISOR;
  localparam int HALF_CLKS = BIT_CLKS / 2;
  localparam int MAX_RX = 4096;
  localparam int MAX_IMAGE_WORDS = 16384;
  // __bss_start (linker symbol, start of padding after .data) .. __bss_end.
  // The stub clears 0x64 = 100 bytes: 0xC44..0xCA7. The .bss section itself
  // is 0xC50..0xCA8; clearing from 0xC44 also covers the 12 bytes of align pad.
  localparam logic [31:0] BSS_START = 32'h0000_0C44;
  localparam logic [31:0] BSS_END   = 32'h0000_0CA8;
  localparam logic [31:0] G_SEED_ADDR = 32'h0000_0BC8;
  localparam logic [31:0] C_MAIN_EIP = 32'h0000_0080;

  logic        clk;
  logic        rst_n;
  logic        boot_we;
  logic [15:0] boot_waddr;
  logic [31:0] boot_wdata;
  logic [5:0]  dbg_reg;
  logic [31:0] dbg_data;
  xianli32_trace_t     trace;
  xianli32_exc_trace_t exc_trace;
  logic        halted;
  logic        sleeping;
  logic        wakeable_hlt;
  logic        uart_txd;
  logic        uart_rxd;
  logic [31:0] status;

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  xianli32_soc #(
    .MEM_AW(16),
    .TRACE_LEVEL(TRACE_FULL),
    .UART_DEFAULT_DIVISOR(UART_DIVISOR),
    .BOOT_ROM_ENABLE(1'b0),
    .WAKEABLE_HLT(1'b1)
  ) dut (
    .clk_i        (clk),
    .rst_ni       (rst_n),
    .boot_we_i    (boot_we),
    .boot_waddr_i (boot_waddr),
    .boot_wdata_i (boot_wdata),
    .dbg_reg_i    (dbg_reg),
    .dbg_data_o   (dbg_data),
    .trace_o      (trace),
    .exc_trace_o  (exc_trace),
    .halted_o     (halted),
    .sleeping_o   (sleeping),
    .wakeable_hlt_o(wakeable_hlt),
    .uart_txd_o   (uart_txd),
    .uart_rxd_i   (uart_rxd)
  );

  // Hierarchical read-only peek of preloaded RAM (corroboration only).
  function automatic logic [31:0] ram_read32(input logic [31:0] a);
    logic [15:0] row;
    begin
      row = a[17:4];
      case (a[3:2])
        2'd0: ram_read32 = dut.u_ram.bank0[row];
        2'd1: ram_read32 = dut.u_ram.bank1[row];
        2'd2: ram_read32 = dut.u_ram.bank2[row];
        default: ram_read32 = dut.u_ram.bank3[row];
      endcase
    end
  endfunction

  // ---------------------------------------------------------------------
  // Decoder state / buffers (authoritative UART output from uart_txd_o)
  // ---------------------------------------------------------------------
  typedef enum logic [1:0] { RX_IDLE = 2'd0, RX_START = 2'd1, RX_DATA = 2'd2, RX_STOP = 2'd3 } rx_state_t;
  rx_state_t  rx_state;
  logic       txd_prev;
  integer     rx_cnt;
  integer     rx_bit_idx;
  logic [7:0] rx_shift;
  logic [7:0] rx_bytes [0:MAX_RX-1];
  integer     rx_start_cyc [0:MAX_RX-1];
  integer     rx_stop_cyc  [0:MAX_RX-1];
  integer     rx_count;
  integer     frame_err;
  integer     rx_overflow;
  integer     rx_start_cur;
  integer     rx_err_start;
  integer     txd_low_cycles;
  integer     txd_transitions;
  logic       txd_q_prev;

  integer     trace_fd;
  integer     summary_fd;
  logic [31:0] image_words [0:MAX_IMAGE_WORDS-1];
  integer     image_nwords;
  integer     silence_cycles_seen;
  integer     silence_pin_low;

  // ---------------------------------------------------------------------
  // Trace / monitor counters
  // ---------------------------------------------------------------------
  logic [31:0] cyc;
  integer     tr_count;
  integer     exc_count;
  integer     first_exc_cyc;
  integer     first_exc_vec;
  logic [31:0] first_exc_eip;
  logic       halted_d;
  integer     halt_rise_cyc;

  integer     io_total, io_reads, io_writes, io_thr_writes, io_lsr_reads, io_other;
  integer     io_write_bad_size;
  integer     tx_push_count, tx_pop_count, tx_drop_count;
  logic [7:0] io_thr_data [0:MAX_RX-1];
  integer     io_thr_cyc  [0:MAX_RX-1];

  integer     imem_req_count, imem_reset_vec_count, imem_unexpected, imem_misaligned, imem_err_events;
  logic [31:0] imem_first_addr, imem_low_min, imem_low_max;
  logic       imem_first_seen;
  integer     imem_line_ends; // requests that read the top alias line

  integer     dmem_req_count, dmem_reads, dmem_writes, dmem_atomic, dmem_oob, dmem_err_events;
  logic [31:0] dmem_first_addr, dmem_min, dmem_max;
  logic       dmem_first_seen;
  integer     irq_pin_high_cycles;
  integer     uart_irq_high_cycles;
  integer     pit_irq_high_cycles;
  integer     if_flag_cycles;
  integer     state_exc_cycles, state_intr_cycles, state_halt_cycles;

  // ---------------------------------------------------------------------
  // Main clocked monitor + trace dump
  // ---------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cyc <= 0;
      tr_count <= 0;
      exc_count <= 0;
      first_exc_cyc <= -1;
      first_exc_vec <= 0;
      first_exc_eip <= 0;
      halted_d <= 1'b0;
      halt_rise_cyc <= -1;
      silence_cycles_seen <= 0;
      silence_pin_low <= 0;
      io_total <= 0; io_reads <= 0; io_writes <= 0; io_thr_writes <= 0;
      io_lsr_reads <= 0; io_other <= 0; io_write_bad_size <= 0;
      tx_push_count <= 0; tx_pop_count <= 0; tx_drop_count <= 0;
      imem_req_count <= 0; imem_reset_vec_count <= 0; imem_unexpected <= 0;
      imem_misaligned <= 0; imem_err_events <= 0;
      imem_first_addr <= 0; imem_low_min <= 32'hFFFF_FFFF; imem_low_max <= 0;
      imem_first_seen <= 1'b0; imem_line_ends <= 0;
      dmem_req_count <= 0; dmem_reads <= 0; dmem_writes <= 0; dmem_atomic <= 0;
      dmem_oob <= 0; dmem_err_events <= 0; dmem_first_addr <= 0;
      dmem_min <= 32'hFFFF_FFFF; dmem_max <= 0; dmem_first_seen <= 1'b0;
      irq_pin_high_cycles <= 0; uart_irq_high_cycles <= 0; pit_irq_high_cycles <= 0;
      if_flag_cycles <= 0;
      state_exc_cycles <= 0; state_intr_cycles <= 0; state_halt_cycles <= 0;
    end else begin
      cyc <= cyc + 1;
      halted_d <= halted;

      if (trace.valid) begin
        tr_count <= tr_count + 1;
        $fwrite(trace_fd, "T %0d eip=%08x len=%0d ins=%016x efl=%08x cr0=%08x csb=%08x ssb=%08x rep=%0d last=%0d gpr_hi=%032x gpr_lo=%032x seg=%024x\n",
                cyc, trace.eip, trace.len, trace.instr[63:0], trace.eflags, trace.cr0,
                trace.cs_base, trace.ss_base, trace.rep, trace.iter_last,
                trace.gpr[255:128], trace.gpr[127:0], trace.seg_sel);
      end
      if (exc_trace.valid) begin
        exc_count <= exc_count + 1;
        if (first_exc_cyc < 0) begin
          first_exc_cyc <= cyc;
          first_exc_vec <= exc_trace.vector;
          first_exc_eip <= exc_trace.saved_eip;
        end
        $fwrite(trace_fd, "X %0d vec=%02x has_err=%0d err=%08x saved_eip=%08x\n",
                cyc, exc_trace.vector, exc_trace.has_error, exc_trace.error_code, exc_trace.saved_eip);
      end
      if (halted && !halted_d) begin
        halt_rise_cyc <= cyc;
        $fwrite(trace_fd, "H %0d halted_rise\n", cyc);
      end
      if (halted) begin
        silence_cycles_seen <= silence_cycles_seen + 1;
        if (uart_txd !== 1'b1) silence_pin_low <= silence_pin_low + 1;
      end

      // Port I/O accepted by the SoC fabric.
      if (dut.cpu_io_req.valid && dut.cpu_io_req_ready) begin
        io_total <= io_total + 1;
        if (dut.cpu_io_req.write) begin
          io_writes <= io_writes + 1;
          $fwrite(trace_fd, "I %0d wr addr=%04x size=%0d data=%08x\n", cyc, dut.cpu_io_req.addr, dut.cpu_io_req.size, dut.cpu_io_req.wdata);
          if (dut.cpu_io_req.addr == 16'h03F8 && dut.cpu_io_req.size == 2'd0) begin
            if (io_thr_writes < MAX_RX) begin
              io_thr_data[io_thr_writes] <= dut.cpu_io_req.wdata[7:0];
              io_thr_cyc[io_thr_writes] <= cyc;
            end
            io_thr_writes <= io_thr_writes + 1;
            if (dut.cpu_io_req.wdata[31:8] != 24'h0) io_write_bad_size <= io_write_bad_size + 1;
          end else begin
            io_other <= io_other + 1;
          end
        end else begin
          io_reads <= io_reads + 1;
          $fwrite(trace_fd, "I %0d rd addr=%04x size=%0d\n", cyc, dut.cpu_io_req.addr, dut.cpu_io_req.size);
          if (dut.cpu_io_req.addr == 16'h03FD && dut.cpu_io_req.size == 2'd0) io_lsr_reads <= io_lsr_reads + 1;
          else io_other <= io_other + 1;
        end
      end

      // UART internal corroboration (not authoritative output).
      if (dut.u_uart.tx_push) tx_push_count <= tx_push_count + 1;
      if (dut.u_uart.tx_pop) tx_pop_count <= tx_pop_count + 1;
      if (dut.u_uart.wr_en && dut.u_uart.addr_i == 3'd0 && !dut.u_uart.lcr[7] && dut.u_uart.tx_full)
        tx_drop_count <= tx_drop_count + 1;

      // Instruction fetch requests accepted by the fabric.
      if (dut.cpu_imem_req.valid && dut.cpu_imem_req_ready) begin
        imem_req_count <= imem_req_count + 1;
        if (!imem_first_seen) begin imem_first_seen <= 1'b1; imem_first_addr <= dut.cpu_imem_req.addr; end
        if (dut.cpu_imem_req.addr[3:0] != 4'h0) imem_misaligned <= imem_misaligned + 1;
        if (dut.cpu_imem_req.addr == 32'hFFFF_FFF0) imem_reset_vec_count <= imem_reset_vec_count + 1;
        else if (dut.cpu_imem_req.addr >= 32'h0004_0000) imem_unexpected <= imem_unexpected + 1;
        else begin
          if (dut.cpu_imem_req.addr < imem_low_min) imem_low_min <= dut.cpu_imem_req.addr;
          if (dut.cpu_imem_req.addr > imem_low_max) imem_low_max <= dut.cpu_imem_req.addr;
        end
      end
      if (dut.cpu_imem_rsp.valid && dut.cpu_imem_rsp.err) imem_err_events <= imem_err_events + 1;

      // Data memory requests accepted by the fabric.
      if (dut.cpu_dmem_req.valid && dut.cpu_dmem_req_ready) begin
        dmem_req_count <= dmem_req_count + 1;
        if (dut.cpu_dmem_req.write) dmem_writes <= dmem_writes + 1; else dmem_reads <= dmem_reads + 1;
        if (!dmem_first_seen) begin dmem_first_seen <= 1'b1; dmem_first_addr <= dut.cpu_dmem_req.addr; end
        if (dut.cpu_dmem_req.addr < dmem_min) dmem_min <= dut.cpu_dmem_req.addr;
        if (dut.cpu_dmem_req.addr > dmem_max) dmem_max <= dut.cpu_dmem_req.addr;
        if (dut.cpu_dmem_req.size == 2'd3) dmem_atomic <= dmem_atomic + 1;
        if (dut.cpu_dmem_req.addr >= 32'h0004_0000) dmem_oob <= dmem_oob + 1;
      end
      if (dut.cpu_dmem_rsp.valid && dut.cpu_dmem_rsp.err) dmem_err_events <= dmem_err_events + 1;

      if (dut.pic_int === 1'b1) irq_pin_high_cycles <= irq_pin_high_cycles + 1;
      if (dut.uart_irq === 1'b1) uart_irq_high_cycles <= uart_irq_high_cycles + 1;
      if (dut.pit_irq === 1'b1) pit_irq_high_cycles <= pit_irq_high_cycles + 1;
      if (dut.u_core.eflags_q[9] === 1'b1) if_flag_cycles <= if_flag_cycles + 1;
      if (dut.u_core.state_q == 4'd6) state_exc_cycles <= state_exc_cycles + 1;
      if (dut.u_core.state_q == 4'd10) state_intr_cycles <= state_intr_cycles + 1;
      if (dut.u_core.state_q == 4'd5) state_halt_cycles <= state_halt_cycles + 1;
    end
  end

  // ---------------------------------------------------------------------
  // UART 8N1 pin decoder (samples uart_txd_o only; cycle counter = cyc)
  // ---------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state <= RX_IDLE;
      txd_prev <= 1'b1;
      rx_cnt <= 0;
      rx_bit_idx <= 0;
      rx_shift <= 8'h00;
      rx_count <= 0;
      frame_err <= 0;
      rx_overflow <= 0;
      rx_start_cur <= 0;
      rx_err_start <= 0;
      txd_low_cycles <= 0;
      txd_transitions <= 0;
      txd_q_prev <= 1'b1;
    end else begin
      txd_prev <= uart_txd;
      if (uart_txd !== txd_q_prev) txd_transitions <= txd_transitions + 1;
      txd_q_prev <= uart_txd;
      if (uart_txd === 1'b0) txd_low_cycles <= txd_low_cycles + 1;
      case (rx_state)
        RX_IDLE: begin
          if (txd_prev === 1'b1 && uart_txd === 1'b0) begin
            rx_state <= RX_START;
            rx_cnt <= HALF_CLKS - 1;
            rx_start_cur <= cyc;
          end
        end
        RX_START: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b0) begin
              rx_state <= RX_DATA;
              rx_bit_idx <= 0;
              rx_cnt <= BIT_CLKS - 1;
            end else begin
              frame_err <= frame_err + 1;
              rx_err_start <= rx_start_cur;
              rx_state <= RX_IDLE;
            end
          end else rx_cnt <= rx_cnt - 1;
        end
        RX_DATA: begin
          if (rx_cnt == 0) begin
            rx_shift[rx_bit_idx] <= uart_txd;
            rx_cnt <= BIT_CLKS - 1;
            if (rx_bit_idx == 7) rx_state <= RX_STOP;
            else rx_bit_idx <= rx_bit_idx + 1;
          end else rx_cnt <= rx_cnt - 1;
        end
        RX_STOP: begin
          if (rx_cnt == 0) begin
            if (uart_txd === 1'b1) begin
              if (rx_count < MAX_RX) begin
                rx_bytes[rx_count] <= rx_shift;
                rx_start_cyc[rx_count] <= rx_start_cur;
                rx_stop_cyc[rx_count] <= cyc;
              end else rx_overflow <= rx_overflow + 1;
              rx_count <= rx_count + 1;
            end else begin
              frame_err <= frame_err + 1;
              rx_err_start <= rx_start_cur;
            end
            rx_state <= RX_IDLE;
          end else rx_cnt <= rx_cnt - 1;
        end
        default: rx_state <= RX_IDLE;
      endcase
    end
  end

  // ---------------------------------------------------------------------
  // c_main entry checkpoint: peek BSS (must be zero) and data values
  // ---------------------------------------------------------------------
  logic        cmain_seen;
  integer      bss_nonzero_words;
  integer      bss_words_checked;
  logic [31:0] data_g_seed_at_cmain;
  logic [31:0] data_g_fib_at_cmain;
  logic [31:0] c_main_esp, c_main_ebp, c_main_cr0;
  logic [95:0] c_main_seg;
  logic [31:0] c_main_csb, c_main_ssb;
  logic [31:0] history_eip [0:15];

  initial begin : cmain_observer
    integer bi;
    logic [31:0] w;
    cmain_seen = 1'b0;
    bss_nonzero_words = -1;
    bss_words_checked = 0;
    data_g_seed_at_cmain = 32'h0;
    data_g_fib_at_cmain = 32'h0;
    c_main_esp = 0; c_main_ebp = 0; c_main_cr0 = 0; c_main_seg = 0; c_main_csb = 0; c_main_ssb = 0;
    wait (rst_n === 1'b1);
    while (!cmain_seen && cyc < 32'd8_000_000) begin
      @(posedge clk);
      if (trace.valid && trace.eip == C_MAIN_EIP) begin
        cmain_seen = 1'b1;
        bss_nonzero_words = 0;
        for (bi = 0; bi < ((BSS_END - BSS_START) / 4); bi = bi + 1) begin
          w = ram_read32(BSS_START + bi * 4);
          if (w !== 32'h0000_0000) bss_nonzero_words = bss_nonzero_words + 1;
        end
        bss_words_checked = (BSS_END - BSS_START) / 4;
        data_g_seed_at_cmain = ram_read32(G_SEED_ADDR);
        data_g_fib_at_cmain = ram_read32(32'h0000_0BC0);
        c_main_esp = trace.gpr[159:128];
        c_main_ebp = trace.gpr[191:160];
        c_main_cr0 = trace.cr0;
        c_main_seg = trace.seg_sel;
        c_main_csb = trace.cs_base;
        c_main_ssb = trace.ss_base;
        w = ram_read32(32'h0003_EFF0);
      end
    end
  end

  // ---------------------------------------------------------------------
  // Loader + run control (single initial block owns boot port and rst_n)
  // ---------------------------------------------------------------------
  logic [31:0] bss_pre_reset, g_seed_pre_reset, tramp_pre_reset, image_pre_reset;
  logic [31:0] cmain_stack_words_at_reset;
  logic [31:0] stack_pre_reset;
  integer      max_cycles_arg, silence_cycles_arg;

  initial begin : loader_and_run
    integer i;
    integer timeout_flag;
    integer halt_cycle_snap;
    string image_file, trace_file, summary_file;
    rst_n = 1'b0;
    boot_we = 1'b0;
    boot_waddr = 16'd0;
    boot_wdata = 32'd0;
    dbg_reg = 6'd0;
    uart_rxd = 1'b1;
    if (!$value$plusargs("image=%s", image_file)) image_file = "d1_image.hex";
    if (!$value$plusargs("image_words=%d", image_nwords)) image_nwords = 785;
    if (!$value$plusargs("trace=%s", trace_file)) trace_file = "d1_trace.log";
    if (!$value$plusargs("summary=%s", summary_file)) summary_file = "d1_summary.txt";
    if (!$value$plusargs("max_cycles=%d", max_cycles_arg)) max_cycles_arg = 8000000;
    if (!$value$plusargs("silence_cycles=%d", silence_cycles_arg)) silence_cycles_arg = 20000;
    trace_fd = $fopen(trace_file, "w");
    summary_fd = $fopen(summary_file, "w");
    if (trace_fd == 0 || summary_fd == 0) begin
      $display("FATAL: cannot open trace/summary file");
      $finish;
    end
    for (i = 0; i < MAX_IMAGE_WORDS; i = i + 1) image_words[i] = 32'h0000_0000;
    $readmemh(image_file, image_words, 0, image_nwords - 1);
    repeat (5) @(negedge clk);
    // 1) Preload guest bytes at physical 0.. via the simulation-only boot port.
    for (i = 0; i < image_nwords; i = i + 1) begin
      boot_we = 1'b1;
      boot_waddr = i;
      boot_wdata = image_words[i];
      @(negedge clk);
    end
    // 2) Poison the BSS words so the boot stub itself must clear them.
    for (i = (BSS_START / 4); i < (BSS_END / 4); i = i + 1) begin
      boot_we = 1'b1;
      boot_waddr = i;
      boot_wdata = 32'hA5A5_A5A5;
      @(negedge clk);
    end
    // 3) Reset-vector trampoline at physical top alias FFFFFFF0..FFFFFFFF:
    //    cli; xor ax,ax; mov ss,ax; mov sp,0x7000; mov ds,ax; jmp far 0000:0000
    boot_we = 1'b1; boot_waddr = 16'hFFFC; boot_wdata = 32'h8EC0_31FA; @(negedge clk);
    boot_we = 1'b1; boot_waddr = 16'hFFFD; boot_wdata = 32'h7000_BCD0; @(negedge clk);
    boot_we = 1'b1; boot_waddr = 16'hFFFE; boot_wdata = 32'h00EA_D88E; @(negedge clk);
    boot_we = 1'b1; boot_waddr = 16'hFFFF; boot_wdata = 32'h0000_0000; @(negedge clk);
    boot_we = 1'b0; boot_waddr = 16'd0; boot_wdata = 32'd0;
    @(negedge clk);
    bss_pre_reset = ram_read32(BSS_START);
    g_seed_pre_reset = ram_read32(G_SEED_ADDR);
    tramp_pre_reset = ram_read32(32'hFFFF_FFF0);
    image_pre_reset = ram_read32(32'h0000_0000);
    stack_pre_reset = ram_read32(32'h0003_EFFC); // top word just below _stack_top
    cmain_stack_words_at_reset = ram_read32(32'h0003_E000);
    repeat (5) @(negedge clk);
    $fdisplay(summary_fd, "SUMMARY start_rst_release_cyc=0 image=%s image_words=%d max_cycles=%d silence_cycles=%d", image_file, image_nwords, max_cycles_arg, silence_cycles_arg);
    rst_n = 1'b1;

    while ((halted !== 1'b1) && (cyc < max_cycles_arg)) @(posedge clk);
    if (halted !== 1'b1) begin
      timeout_flag = 1;
      halt_cycle_snap = -1;
    end else begin
      timeout_flag = 0;
      // Capture cycle at which halt was first observed; then silent window.
      halt_cycle_snap = cyc;
      repeat (silence_cycles_arg) @(posedge clk);
      @(negedge clk);
    end

    $fdisplay(summary_fd, "SUMMARY timeout=%0d halted=%0d halt_cycle_snap=%0d halt_rise_cyc=%0d final_cyc=%0d", timeout_flag, (halted === 1'b1), halt_cycle_snap, halt_rise_cyc, cyc);
    $fdisplay(summary_fd, "SUMMARY sleeping=%0d wakeable_hlt=%0d", sleeping, wakeable_hlt);
    $fdisplay(summary_fd, "SUMMARY trace_count=%0d exc_count=%0d first_exc_cyc=%0d first_exc_vec=0x%02x first_exc_eip=%08x", tr_count, exc_count, first_exc_cyc, first_exc_vec, first_exc_eip);
    $fdisplay(summary_fd, "SUMMARY state_exc_cycles=%0d state_intr_cycles=%0d state_halt_cycles=%0d if_flag_cycles=%0d", state_exc_cycles, state_intr_cycles, state_halt_cycles, if_flag_cycles);
    $fdisplay(summary_fd, "SUMMARY irq_pin_high_cycles=%0d uart_irq_high_cycles=%0d pit_irq_high_cycles=%0d", irq_pin_high_cycles, uart_irq_high_cycles, pit_irq_high_cycles);
    $fdisplay(summary_fd, "SUMMARY uart_bit_clks=%0d uart_divisor_param=%0d", BIT_CLKS, UART_DIVISOR);
    $fdisplay(summary_fd, "SUMMARY rx_count=%0d frame_err=%0d rx_overflow=%0d txd_low_cycles=%0d txd_transitions=%0d", rx_count, frame_err, rx_overflow, txd_low_cycles, txd_transitions);
    if (rx_count > 0) $fdisplay(summary_fd, "SUMMARY first_rx_start_cyc=%0d first_rx_stop_cyc=%0d", rx_start_cyc[0], rx_stop_cyc[0]);
    if (rx_count > 1) $fdisplay(summary_fd, "SUMMARY last_rx_start_cyc=%0d last_rx_stop_cyc=%0d", rx_start_cyc[(rx_count < MAX_RX ? rx_count : MAX_RX) - 1], rx_stop_cyc[(rx_count < MAX_RX ? rx_count : MAX_RX) - 1]);
    $fdisplay(summary_fd, "SUMMARY silence_cycles_arg=%0d silence_cycles_seen=%0d silence_pin_low=%0d rx_count_at_summary=%0d rx_state_final=%0d", silence_cycles_arg, silence_cycles_seen, silence_pin_low, rx_count, rx_state);
    $fdisplay(summary_fd, "SUMMARY uart_oe=%0d uart_fe=%0d uart_bi=%0d uart_tx_count=%0d uart_tx_state=%0d uart_txd_q=%0d uart_txd_top=%0d uart_rx_count=%0d", dut.u_uart.oe, dut.u_uart.fe, dut.u_uart.bi, dut.u_uart.tx_count, dut.u_uart.tx_state, dut.u_uart.txd_q, uart_txd, dut.u_uart.rx_count);
    $fdisplay(summary_fd, "SUMMARY uart_fifo_en=%0d uart_div_latch=%0d uart_lcr=0x%02x uart_ier=0x%02x uart_mcr=0x%02x uart_scr=0x%02x", dut.u_uart.fifo_en, dut.u_uart.div_latch, dut.u_uart.lcr, dut.u_uart.ier, dut.u_uart.mcr, dut.u_uart.scr);
    $fdisplay(summary_fd, "SUMMARY uart_tx_push_count=%0d uart_tx_pop_count=%0d uart_tx_drop_count=%0d", tx_push_count, tx_pop_count, tx_drop_count);
    $fdisplay(summary_fd, "SUMMARY io_total=%0d io_reads=%0d io_writes=%0d io_thr_writes=%0d io_lsr_reads=%0d io_other=%0d io_write_bad_size=%0d", io_total, io_reads, io_writes, io_thr_writes, io_lsr_reads, io_other, io_write_bad_size);
    $fdisplay(summary_fd, "SUMMARY imem_req_count=%0d imem_reset_vec_count=%0d imem_unexpected=%0d imem_misaligned=%0d imem_err_events=%0d imem_first_addr=%08x imem_low_min=%08x imem_low_max=%08x", imem_req_count, imem_reset_vec_count, imem_unexpected, imem_misaligned, imem_err_events, imem_first_addr, imem_low_min, imem_low_max);
    $fdisplay(summary_fd, "SUMMARY dmem_req_count=%0d dmem_reads=%0d dmem_writes=%0d dmem_atomic=%0d dmem_oob=%0d dmem_err_events=%0d dmem_first_addr=%08x dmem_min=%08x dmem_max=%08x", dmem_req_count, dmem_reads, dmem_writes, dmem_atomic, dmem_oob, dmem_err_events, dmem_first_addr, dmem_min, dmem_max);
    $fdisplay(summary_fd, "SUMMARY preload_bss_word=%08x preload_g_seed=%08x preload_tramp=%08x preload_image_word0=%08x preload_stack_word=%08x preload_stack_4k=%08x", bss_pre_reset, g_seed_pre_reset, tramp_pre_reset, image_pre_reset, stack_pre_reset, cmain_stack_words_at_reset);
    $fdisplay(summary_fd, "SUMMARY cmain_seen=%0d cmain_bss_nonzero_words=%0d cmain_bss_words_checked=%0d cmain_bss_range=%08x..%08x cmain_data_g_seed=%08x cmain_data_g_fib_n=%08x cmain_esp=%08x cmain_ebp=%08x cmain_cr0=%08x cmain_seg=%024x cmain_cs_base=%08x cmain_ss_base=%08x", cmain_seen, bss_nonzero_words, bss_words_checked, BSS_START, BSS_END, data_g_seed_at_cmain, data_g_fib_at_cmain, c_main_esp, c_main_ebp, c_main_cr0, c_main_seg, c_main_csb, c_main_ssb);
    // Raw per-byte output dump: index start_cyc stop_cyc byte.
    for (i = 0; i < rx_count && i < MAX_RX; i = i + 1) begin
      $fdisplay(summary_fd, "RX %0d %0d %0d %02x", i, rx_start_cyc[i], rx_stop_cyc[i], rx_bytes[i]);
    end
    $fclose(summary_fd);
    $fclose(trace_fd);
    $display("D1_SIM_DONE image=%s timeout=%0d halted=%0d tr_count=%0d exc_count=%0d rx_count=%0d frame_err=%0d checksum_marker_rx_count=%0d", image_file, timeout_flag, (halted === 1'b1), tr_count, exc_count, rx_count, frame_err, rx_count);
    $finish;
  end

endmodule
