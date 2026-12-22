// xianli32_core.sv -- Xianli-32 in-order core with pipelined fetch/decode.
// Real-mode and 32-bit protected-mode (ring 0, flat GDT/IDT) integer core
// with a byte-serial decoder, line fetch engine, byte-lane data memory engine
// and integer ALU. Protected-mode slice: LGDT/LIDT, MOV CR0/SMSW/LMSW, far JMP
// through a GDT code descriptor, MOV/POP Sreg with GDT segment-cache loads,
// per-mode fetch/stack/data segment translation and limit checks, software
// INT n/INT3/INTO with 32-bit interrupt/trap gates and IRETD, ring-0 far
// CALL/RETF through GDT code descriptors, and the split real/protected-mode
// EFLAGS policy for PUSHF/PUSHFD/POPF/POPFD. Paging (PG), ring 3, TSS, LDT,
// call gates, far CALL r/m (FF /3), 16-bit gates and RETF into DB=0 code are
// not implemented; PG writes raise #GP(0) and unimplemented opcodes raise #UD.
// In real mode faults latch an exception trace and halt, as before; in
// protected mode faults are delivered through the IDT (a delivery failure
// becomes a terminal #DF).
// ASCII only.

module xianli32_core
  import xianli32_pkg::*;
  import xianli32_dec_pkg::*;
#(
  parameter int TRACE_LEVEL = TRACE_FULL,
  // S4a: 0 keeps the legacy terminal HLT behavior of earlier milestones.
  // 1 opts in to the wakeable HLT contract (park when IF=0, sleep when IF=1).
  parameter bit WAKEABLE_HLT = 1'b0,
  // 0 keeps the non-overlapped fetch schedule for comparison.
  parameter bit PIPELINE = 1'b1
) (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  output xianli32_imem_req_t   imem_req_o,
  input  logic                 imem_req_ready_i,
  input  xianli32_imem_rsp_t   imem_rsp_i,
  output xianli32_dmem_req_t   dmem_req_o,
  input  logic                 dmem_req_ready_i,
  input  xianli32_dmem_rsp_t   dmem_rsp_i,
  output xianli32_io_req_t     io_req_o,
  input  logic                 io_req_ready_i,
  input  xianli32_io_rsp_t     io_rsp_i,
  input  logic                 irq_i,
  input  logic                 int_vec_valid_i,
  input  logic [7:0]           int_vec_i,
  input  logic                 nmi_i,
  output logic                 int_ack_o,
  output xianli32_trace_t      trace_o,
  output xianli32_exc_trace_t  exc_trace_o,
  input  logic [5:0]           dbg_reg_i,
  output logic [31:0]          dbg_data_o,
  output logic                 halted_o,
  // S3a-1 non-architectural TLB observability (isolated draft interface).
  output logic [15:0]          tlb_valid_o,
  output logic                 tlb_pend_valid_o,
  // S4a observability: wakeable_hlt_o reflects the elaborated parameter;
  // sleeping_o is high only in the interruptible S_SLEEP state.
  output logic                 wakeable_hlt_o,
  output logic                 sleeping_o
);

  // --------------------------------------------------------------------------
  // Architectural state
  // --------------------------------------------------------------------------
  logic [31:0] gpr_q [0:7];
  logic [31:0] temps_q [0:6];
  logic [15:0] seg_sel_q [0:5];
  logic [31:0] seg_base_q [0:5];
  logic [31:0] eflags_q /* verilator public_flat_rw */;
  logic [31:0] cr0_q;
  logic [31:0] cr2_q, cr3_q, cr4_q;
  logic [31:0] dr_q [0:7];
  logic [63:0] tsc_q;
  logic [15:0] ldtr_sel_q, tr_sel_q;
  logic [31:0] ldt_base_q, ldt_limit_q, tr_base_q, tr_limit_q;
  logic [7:0]  ldt_acc_q, tr_acc_q;
  logic        ldt_valid_q, tr_valid_q;
  // Scratch latches for the S_SYS microcode (selector and descriptor low).
  logic [15:0] sys_sel_q;
  logic [31:0] sys_lo_q;
  logic [31:0] pc_q;
  logic        code32_q;

  // --------------------------------------------------------------------------
  // Fetch / decoder state
  // --------------------------------------------------------------------------
  typedef enum logic [3:0] {
    S_FETCH    = 4'd0,
    S_EXEC     = 4'd1,
    S_MEM_RD   = 4'd2,
    S_MEM_WR   = 4'd3,
    S_TRACE    = 4'd4,
    S_HALT     = 4'd5,
    S_EXC      = 4'd6,
    S_EXC_HALT = 4'd7,
    S_IO       = 4'd8,
    S_DESC     = 4'd9,
    S_INTR     = 4'd10,
    S_SYS      = 4'd11,
    S_IRET     = 4'd12,
    S_COMMIT   = 4'd13,
    S_PRB      = 4'd14,
    S_SLEEP    = 4'd15
  } state_e;
  state_e state_q;

  logic         line_valid_q;
  logic         line_err_q;
  logic [31:0]  line_base_q;
  logic [127:0] line_data_q;
  logic         imem_pending_q;
  logic         line_hit;
  logic [7:0]   fetch_byte;

  logic         dec_active_q;
  logic         dec_start_q;
  logic         dec_byte_valid_c;
  logic [7:0]   dec_byte_c;
  logic         dec_byte_req;
  logic         dec_done;
  xianli32_dec_t dec;            // Stable execution-stage packet, including REP retries.
  xianli32_dec_t decoded_c;      // Output of the shared byte decoder.
  logic [119:0] insn_buf_q;
  logic [3:0]   insn_len_q;
  logic [31:0]  insn_start_q;

  // One younger instruction may use the current line. It has its own cursor
  // and byte history, but never owns an MMU request or reads the operands.
  logic         pipe_start_c, pipe_feed_c, pipe_take_c;
  logic         pipe_valid_q, pipe_done_q;
  logic [31:0]  pipe_start_q, pipe_pc_q;
  logic [3:0]   pipe_len_q;
  logic [119:0] pipe_buf_q;
  logic [31:0]  fetch_cursor_c, fetch_next_c;
  logic [3:0]   fetch_len_c;

  logic [2:0]   step_q;
  logic [31:0]  mem_data_q;
  logic         pend_sp_q;
  logic [31:0]  pend_sp_val_q;
  xianli32_width_e pend_sp_w_q;
  logic [31:0]  pop_dest_off_q;
  // ISA gap batch 2 microarchitectural temporaries.
  logic [31:0]  op_tmp_q;        // XADD old destination
  logic [31:0]  cmpx_lo_q;       // CMPXCHG8B memory low dword
  logic [31:0]  lds_val_q;       // LSS/LFS/LGS low half (offset/pointer)
  logic [2:0]   lds_reg_q;       // LSS/LFS/LGS destination GPR
  logic         lds_pend_q;      // S_DESC completion also commits GPR

  // Protected-mode state: control registers, descriptor tables and the
  // per-segment hidden cache (limit is the effective byte limit, valid is the
  // hidden "present/usable" cache bit, acc is the raw access byte).
  logic [31:0] gdtr_base_q, idtr_base_q;
  logic [31:0] gdtr_limit_q, idtr_limit_q;
  logic [31:0] seg_limit_q [0:5];
  logic [7:0]  seg_acc_q [0:5];
  logic        seg_valid_q [0:5];
  logic [15:0] desc_sel_q;
  logic [2:0]  desc_dst_q, desc_kind_q;
  logic [31:0] desc_off_q, desc_lo_q;
  logic        seg_pop_pend_q;
  logic [15:0] intr_vec_q, intr_cs_sel_q;
  /* verilator lint_off UNUSEDSIGNAL */
  logic        intr_sw_q, intr_trap_q, df_halt_q, intr_ecode_q; // df_halt_q observed only by testbench debug
  /* verilator lint_on UNUSEDSIGNAL */
  logic [1:0]  intr_cnt_q;
  logic [31:0] intr_errval_q;
  logic [31:0] intr_ret_q, intr_esp_q, intr_eflags_q;
  logic [31:0] intr_d0_q, intr_gate_off_q, intr_gdt_addr_q;
  logic [31:0] intr_cs_base_q, intr_cs_limit_q, intr_off_q;
  logic [7:0]  intr_cs_acc_q;
  logic [31:0] iret_eip_q, iret_efl_q;
  logic [15:0] iret_cs_q;
  // Batch 4A: current privilege level and privilege-transition state.
  logic [1:0]  cpl_q;
  logic        intr_ext_q;        // vector came from the external IRQ pin
  logic        intr_derived_q;    // delivering an exception raised by a failed delivery
  logic        exc_derived_q;     // raise_exc_f source is a delivery failure
  logic [3:0]  intr_ph_q;
  logic [1:0]  intr_new_cpl_q;
  // S2: privilege seen by the MMU for a load/store. Interrupt/exception
  // delivery (S_INTR) performs its IDT/GDT/TSS descriptor reads and its
  // outer frame pushes as supervisor accesses; when the delivery stays at
  // the same privilege level (CPL3 -> CPL3 software interrupt gate) the
  // frame push is checked with the old CPL3 like any other user write.
  logic [1:0]  mmu_cpl_c;
  always_comb begin
    if ((state_q == S_INTR) && ((intr_ph_q < 4'd10) || (intr_new_cpl_q < cpl_q)))
      mmu_cpl_c = 2'd0;
    else
      mmu_cpl_c = cpl_q;
  end
  logic [31:0] intr_esp0_q;
  logic [15:0] intr_ss0_q;
  logic [31:0] intr_ss0_base_q, intr_ss0_limit_q;
  logic [7:0]  intr_ss0_acc_q;
  logic [31:0] intr_frame_base_q, intr_frame_top_q;
  logic [2:0]  intr_slot_q, intr_nslots_q;
  logic [31:0] sys_base_q, sys_limit_q;
  logic [7:0]  sys_acc_q;
  logic [3:0]  iret_ph_q;
  logic [31:0] iret_esp_q;
  logic [15:0] iret_ss_q;
  logic [31:0] iret_cs_base_q, iret_cs_limit_q;
  logic [7:0]  iret_cs_acc_q;
  logic        iret_outer_q;
  // External maskable IRQ state: shadow_q suppresses acceptance for exactly
  // one instruction boundary after STI or a committed MOV SS / POP SS.
  // int_ack_q is a registered one-clock acknowledge pulse per acceptance.
  logic        shadow_q;
  logic        int_ack_q;
  // Set when POPF/POPFD actually raises IF from 0 to 1; consulted at S_TRACE
  // commit so only a real 0->1 transition arms the one-instruction shadow.
  logic        popf_if_rise_q;
  // Set only when a legal STI actually raises the committed architectural
  // IF from 0 to 1. Consulted at S_TRACE so STI with IF already 1 does not
  // arm another one-instruction shadow.
  logic        sti_if_rise_q;
  // Far CALL/RETF microcode: validated target CS attributes and push phase
  // (1 = return-CS slot in flight, 2 = return-EIP slot in flight). CS, EIP
  // and ESP are committed only after both stack writes complete.
  logic [31:0] far_base_q, far_limit_q;
  logic [7:0]  far_acc_q;
  logic        far_db_q;
  logic [1:0]  far_phase_q;

  localparam logic [2:0] DK_DATA    = 3'd0;
  localparam logic [2:0] DK_SS      = 3'd1;
  localparam logic [2:0] DK_CS_JMP  = 3'd2;
  localparam logic [2:0] DK_CS_IRET = 3'd3;
  localparam logic [2:0] DK_CS_CALL = 3'd4;
  localparam logic [2:0] DK_CS_RETF = 3'd5;

  // Software-visible/writable EFLAGS bits. Bit 1 is always forced to one.
  // Protected-mode CPL0 may also write IOPL (12:13) and NT (14). Real mode
  // can only write the low 16-bit subset and keeps bits 31:16 zero.
  localparam logic [31:0] EFLAGS_PM_MASK = 32'h0000_7FD5;
  localparam logic [31:0] EFLAGS_RM_MASK = 32'h0000_0FD5;

  // Memory engine launch registers.
  logic         mem_start_q;
  logic         mem_write_req_q;
  xianli32_width_e mem_width_req_q;
  logic [31:0]  mem_addr_req_q;
  logic [31:0]  mem_wdata_req_q;
  logic [31:0]  mem_wdata_hi_req_q;
  logic         mem_done;
  logic         mem_err;
  logic [31:0]  mem_rdata;

  // --------------------------------------------------------------------------
  // Batch 4B S1: walker-only paging MMU integration.
  // --------------------------------------------------------------------------
  logic         mmu_pg_c, mmu_wp_c;
  assign mmu_pg_c = cr0_q[31];
  assign mmu_wp_c = cr0_q[16];

  // Fetch line translation channel.
  logic         mmu_f_req_q;
  logic [31:0]  mmu_f_la_q;
  logic         mmu_f_done, mmu_f_pf, mmu_f_mc;
  logic [4:0]   mmu_f_err;
  logic [31:0]  mmu_f_cr2;
  logic         mmu_f_line_err;
  logic [127:0] mmu_f_line_data;

  // Internal data bus between u_mem (request generator) and the MMU.
  xianli32_dmem_req_t ld_req;
  xianli32_dmem_rsp_t ld_rsp;
  logic         mmu_ld_ready;
  logic         mmu_pf;
  logic [4:0]   mmu_pf_err;
  logic [31:0]  mmu_pf_cr2;

  // INS destination write-permission probe channel.
  logic         mmu_prb_req_q;
  logic [31:0]  mmu_prb_la_q;
  logic [2:0]   mmu_prb_nb_q;
  logic         mmu_prb_done, mmu_prb_pf, mmu_prb_mc;
  logic [4:0]   mmu_prb_err;
  logic [31:0]  mmu_prb_cr2;

  // Commit / abort controls.
  logic         mmu_commit, mmu_commit_done, mmu_commit_mc, mmu_abort_q;
  logic         commit_skip_trace_q;
  assign mmu_commit = (state_q == S_COMMIT);

  // S3a-1 TLB control. tlb_commit_c is the commit-stage install enable; the
  // MMU itself installs the pending translation only on the clock edge where
  // the commit actually completes successfully (buffer empty, or last
  // buffered write acknowledged without a bus error). A failed commit (#MC)
  // or an abort therefore never installs anything. TLB maintenance operations
  // are single-cycle pulses consumed by the MMU one clock later (the
  // maintenance instruction itself commits on that edge); a flush/INVLPG
  // pulse coincides with that commit's completion edge and takes priority
  // over the fill inside the TLB.
  logic         tlb_commit_c;
  logic         tlb_flush_all_q;
  logic         tlb_invlpg_q;
  logic [19:0]  tlb_invlpg_vpn_q;
  logic [31:0]  tlb_invlpg_la_c;
  assign tlb_commit_c = mmu_commit;
  assign tlb_invlpg_la_c = seg_base_q[dec.seg] + ea_off_c;

  // Pre-instruction architectural snapshot for precise #PF rollback.
  logic [31:0]  gpr_s [0:7];
  logic [31:0]  temps_s [0:6];
  logic [31:0]  eflags_s;
  logic [31:0]  pc_s;
  logic         code32_s;
  logic [1:0]   cpl_s;
  logic [15:0]  seg_sel_s [0:5];
  logic [31:0]  seg_base_s [0:5];
  logic [31:0]  seg_limit_s [0:5];
  logic [7:0]   seg_acc_s [0:5];
  logic         seg_valid_s [0:5];
  logic [31:0]  mem_data_s;
  logic         pend_sp_s;
  logic [31:0]  pend_sp_val_s;
  xianli32_width_e pend_sp_w_s;
  logic [31:0]  pop_dest_off_s;
  logic [31:0]  op_tmp_s;
  logic [31:0]  cmpx_lo_s;
  logic [31:0]  lds_val_s;
  logic [2:0]   lds_reg_s;
  logic         lds_pend_s;
  logic [31:0]  gdtr_base_s, gdtr_limit_s, idtr_base_s, idtr_limit_s;
  logic [31:0]  ldt_base_s, ldt_limit_s;
  logic [7:0]   ldt_acc_s;
  logic         ldt_valid_s;
  logic [15:0]  tr_sel_s;
  logic [31:0]  tr_base_s, tr_limit_s;
  logic [7:0]   tr_acc_s;
  logic         tr_valid_s;
  logic [15:0]  sys_sel_s;
  logic [31:0]  sys_lo_s;
  logic [15:0]  desc_sel_s;
  logic [2:0]   desc_dst_s, desc_kind_s;
  logic [31:0]  desc_off_s, desc_lo_s;
  logic         seg_pop_pend_s;
  logic [31:0]  iret_eip_s, iret_efl_s;
  logic [15:0]  iret_cs_s;
  logic [3:0]   iret_ph_s;
  logic [31:0]  iret_esp_s;
  logic [15:0]  iret_ss_s;
  logic [31:0]  iret_cs_base_s, iret_cs_limit_s;
  logic [7:0]   iret_cs_acc_s;
  logic         iret_outer_s;
  logic [31:0]  far_base_s, far_limit_s;
  logic [7:0]   far_acc_s;
  logic         far_db_s;
  logic [1:0]   far_phase_s;
  logic         popf_if_rise_s;
  logic         sti_if_rise_s;
  logic         io_write_s, io_accepted_s;
  logic [15:0]  io_addr_s;
  logic [1:0]   io_size_s;
  logic [31:0]  io_wdata_s;

  // Trace / exception capture.
  logic [31:0]  trace_eip_q;
  logic         trace_halt_q;
  // S4a wakeable HLT: set only by OP_HLT with WAKEABLE_HLT=1 and IF=1.
  // Consumed in S_TRACE to enter S_SLEEP; cleared on every other completion
  // path so it can never leak into a later instruction's trace.
  logic         trace_sleep_q;
  logic         trace_rep_q;
  logic         trace_iter_last_q;
  logic         trace_continue_q;
  logic [31:0]  md_lo, md_hi;
  logic [5:0]   md_flags;
  logic         _unused_ok;
  assign _unused_ok = &{1'b0, md_flags[4:1], ldt_acc_q, tr_acc_q[7:4], tr_acc_q[0],
                        intr_cnt_q, intr_esp_q, imem_pending_q};
  logic         md_err;
  logic [3:0]   md_op;
  logic [31:0]  md_a, md_b, md_hi_in;
  logic         io_write_q;
  logic [15:0]  io_addr_q;
  logic [1:0]   io_size_q;
  logic [31:0]  io_wdata_q;
  logic         io_accepted_q;
  logic [7:0]   exc_vec_q;
  logic [31:0]  exc_err_q;
  logic         exc_has_err_q;
  logic [31:0]  exc_saved_eip_q;

  // --------------------------------------------------------------------------
  // Decoder instance
  // --------------------------------------------------------------------------
  xianli32_decoder u_decoder (
    .clk_i       (clk_i),
    .rst_ni      (rst_ni),
    .start_i     (dec_start_q || pipe_start_c),
    .d32_i       (code32_q),
    .byte_req_o  (dec_byte_req),
    .byte_valid_i(dec_byte_valid_c),
    .byte_i      (dec_byte_c),
    .dec_o       (decoded_c),
    .done_o      (dec_done)
  );

  // --------------------------------------------------------------------------
  // ALU instance and operand selection
  // --------------------------------------------------------------------------
  xianli32_alu_op_e alu_op_c;
  logic [31:0]      alu_a_c;
  logic [31:0]      alu_b_c;
  logic             alu_cin_c;
  xianli32_width_e  alu_w_c;
  logic [31:0]      alu_res;
  xianli32_alu_flags_t alu_flags;

  function automatic xianli32_alu_op_e alu_map_f(input logic [2:0] sel);
    begin
      case (sel[2:0])
        3'd0: alu_map_f = ALU_ADD;
        3'd1: alu_map_f = ALU_OR;
        3'd2: alu_map_f = ALU_ADC;
        3'd3: alu_map_f = ALU_SBB;
        3'd4: alu_map_f = ALU_AND;
        3'd5: alu_map_f = ALU_SUB;
        3'd6: alu_map_f = ALU_XOR;
        default: alu_map_f = ALU_SUB;
      endcase
    end
  endfunction

  function automatic logic [31:0] read_gpr_f(input logic [3:0] idx, input xianli32_width_e w);
    logic [31:0] v;
    begin
      v = 32'd0;
      if (idx < 4'd8) begin
        case (w)
          WIDTH_8: begin
            if (idx < 4'd4) v = {24'd0, gpr_q[idx[2:0]][7:0]};
            else            v = {24'd0, gpr_q[idx[2:0] - 3'd4][15:8]};
          end
          WIDTH_16: v = {16'd0, gpr_q[idx[2:0]][15:0]};
          default:  v = gpr_q[idx[2:0]];
        endcase
      end else if (idx <= REG_T6) begin
        v = temps_q[idx[2:0]];
      end
      read_gpr_f = v;
    end
  endfunction

  task automatic write_gpr_f(input logic [3:0] idx, input logic [31:0] data, input xianli32_width_e w);
    begin
      if (idx < 4'd8) begin
        case (w)
          WIDTH_8: begin
            if (idx < 4'd4) gpr_q[idx[2:0]][7:0] <= data[7:0];
            else            gpr_q[idx[2:0] - 3'd4][15:8] <= data[7:0];
          end
          WIDTH_16: gpr_q[idx[2:0]][15:0] <= data[15:0];
          default:  gpr_q[idx[2:0]] <= data;
        endcase
      end else if (idx <= REG_T6) begin
        case (w)
          WIDTH_8:  temps_q[idx[2:0]] <= {24'd0, data[7:0]};
          WIDTH_16: temps_q[idx[2:0]] <= {16'd0, data[15:0]};
          default:  temps_q[idx[2:0]] <= data;
        endcase
      end
    end
  endtask

  function automatic [31:0] width_mask_f(input xianli32_width_e w);
    begin
      case (w)
        WIDTH_8:  width_mask_f = 32'h0000_00FF;
        WIDTH_16: width_mask_f = 32'h0000_FFFF;
        default:  width_mask_f = 32'hFFFF_FFFF;
      endcase
    end
  endfunction

  function automatic [2:0] nbytes_f(input xianli32_width_e w);
    begin
      case (w)
        WIDTH_8:  nbytes_f = 3'd1;
        WIDTH_16: nbytes_f = 3'd2;
        default:  nbytes_f = 3'd4;
      endcase
    end
  endfunction

  function automatic [31:0] stack_sub_f(input logic [31:0] esp, input logic [2:0] n, input xianli32_width_e w);
    begin
      if (w == WIDTH_32) stack_sub_f = esp - {29'd0, n};
      else               stack_sub_f = {esp[31:16], (esp[15:0] - {13'd0, n})};
    end
  endfunction

  // ENTER allocates a 16-bit immediate byte count; subtract it in the
  // operand-size stack width without truncating the upper half in 16-bit mode.
  function automatic [31:0] stack_sub_alloc_f(input logic [31:0] esp, input logic [15:0] n, input xianli32_width_e w);
    begin
      if (w == WIDTH_32) stack_sub_alloc_f = esp - {16'd0, n};
      else               stack_sub_alloc_f = {esp[31:16], (esp[15:0] - n)};
    end
  endfunction

  function automatic [31:0] stack_add_f(input logic [31:0] esp, input logic [31:0] inc, input xianli32_width_e w);
    begin
      if (w == WIDTH_32) stack_add_f = esp + inc;
      else               stack_add_f = {esp[31:16], (esp[15:0] + inc[15:0])};
    end
  endfunction

  function automatic [31:0] stack_off_f(input logic [31:0] esp, input xianli32_width_e w);
    begin
      if (w == WIDTH_32) stack_off_f = esp;
      else               stack_off_f = {16'd0, esp[15:0]};
    end
  endfunction

  function automatic [31:0] rel_target_f(input logic [31:0] base, input logic [31:0] disp, input xianli32_width_e w);
    begin
      if (w == WIDTH_32) rel_target_f = base + disp;
      else               rel_target_f = {base[31:16], (base[15:0] + disp[15:0])};
    end
  endfunction

  function automatic logic cond_true_f(input logic [3:0] cc, input logic [31:0] fl);
    begin
      case (cc)
        4'h0: cond_true_f = fl[FLAG_OF_BIT];
        4'h1: cond_true_f = ~fl[FLAG_OF_BIT];
        4'h2: cond_true_f = fl[FLAG_CF_BIT];
        4'h3: cond_true_f = ~fl[FLAG_CF_BIT];
        4'h4: cond_true_f = fl[FLAG_ZF_BIT];
        4'h5: cond_true_f = ~fl[FLAG_ZF_BIT];
        4'h6: cond_true_f = fl[FLAG_CF_BIT] | fl[FLAG_ZF_BIT];
        4'h7: cond_true_f = ~(fl[FLAG_CF_BIT] | fl[FLAG_ZF_BIT]);
        4'h8: cond_true_f = fl[FLAG_SF_BIT];
        4'h9: cond_true_f = ~fl[FLAG_SF_BIT];
        4'hA: cond_true_f = fl[FLAG_PF_BIT];
        4'hB: cond_true_f = ~fl[FLAG_PF_BIT];
        4'hC: cond_true_f = fl[FLAG_SF_BIT] ^ fl[FLAG_OF_BIT];
        4'hD: cond_true_f = ~(fl[FLAG_SF_BIT] ^ fl[FLAG_OF_BIT]);
        4'hE: cond_true_f = fl[FLAG_ZF_BIT] | (fl[FLAG_SF_BIT] ^ fl[FLAG_OF_BIT]);
        default: cond_true_f = (~fl[FLAG_ZF_BIT]) & ~(fl[FLAG_SF_BIT] ^ fl[FLAG_OF_BIT]);
      endcase
    end
  endfunction

  logic [31:0] rm_val_c, reg_val_c, acc_val_c, ea_off_c;
  logic [2:0]  seg_idx_c;
  logic [31:0] shift_res_c;
  logic        shift_cf_c, shift_of_c, shift_count1_c;
  logic [31:0] shldsd_res_c;
  logic        shldsd_cf_c, shldsd_of_c;
  logic [4:0]  shift_amt_c;
  logic [31:0] str_si_off_c, str_di_off_c, str_count_c;
  logic [31:0] zx_src_c;
  logic signed [63:0] imul_a_c, imul_b_c, imul_p_c;
  logic [31:0] imul_lo_c;
  logic        imul_ovf_c;
  logic [31:0] movzx_val_c, movsx_val_c;
  logic [31:0] bt_raw_off_c, bt_byte_off_c;
  logic [4:0]  bt_bit_c;
  logic [7:0]  bt_mask_c, bt_new_byte_c;
  logic        bt_bitval_c;
  logic [31:0] bs_val_c, bs_idx_c;
  logic        bs_zero_c;

  function automatic [31:0] addr_inc_f(input logic [31:0] v, input logic [31:0] delta, input logic wide);
    begin
      if (wide) addr_inc_f = v + delta;
      else      addr_inc_f = {v[31:16], (v[15:0] + delta[15:0])};
    end
  endfunction

  // Protected-mode segment check: offset+size-1 may not wrap and must stay
  // within the cached effective limit. Writes need a writable data segment,
  // code reads need the readable bit; code is never writable through DS/ES.
  function automatic logic seg_xlate_ok_f(input logic [2:0] seg, input logic [31:0] off,
                                          input logic [2:0] nb, input logic wr);
    logic [32:0] last;
    begin
      last = {1'b0, off} + {30'd0, nb} - 33'd1;
      seg_xlate_ok_f = 1'b0;
      if (seg_valid_q[seg] && (last[32] == 1'b0) && (last[31:0] <= seg_limit_q[seg])) begin
        if (seg_acc_q[seg][3]) seg_xlate_ok_f = (!wr) && seg_acc_q[seg][1];
        else                   seg_xlate_ok_f = (!wr) || seg_acc_q[seg][1];
      end
    end
  endfunction

  // 8-byte range variant for CMPXCHG8B m64: off+7 may not wrap and the
  // whole qword must lie inside the cached effective segment limit.
  function automatic logic seg_xlate_ok8_f(input logic [2:0] seg, input logic [31:0] off, input logic wr);
    logic [32:0] last;
    begin
      last = {1'b0, off} + 33'd7;
      seg_xlate_ok8_f = 1'b0;
      if (seg_valid_q[seg] && (last[32] == 1'b0) && (last[31:0] <= seg_limit_q[seg])) begin
        if (seg_acc_q[seg][3]) seg_xlate_ok8_f = (!wr) && seg_acc_q[seg][1];
        else                   seg_xlate_ok8_f = (!wr) || seg_acc_q[seg][1];
      end
    end
  endfunction

  always_comb begin
    seg_idx_c = (dec.alu_sel[2:0] > 3'd5) ? 3'd0 : dec.alu_sel[2:0];
  end

  always_comb begin
    if (dec.is_mem) rm_val_c = mem_data_q;
    else            rm_val_c = read_gpr_f({1'b0, dec.rm_f}, dec.width);
  end
  assign reg_val_c = read_gpr_f({1'b0, dec.reg_f}, dec.width);
  assign acc_val_c = read_gpr_f(4'd0, dec.width);

  always_comb begin
    ea_off_c = dec.ea_disp;
    if (dec.ea_has_base) begin
      ea_off_c = ea_off_c + read_gpr_f({1'b0, dec.ea_base}, dec.addr32 ? WIDTH_32 : WIDTH_16);
    end
    if (dec.ea_has_index) begin
      ea_off_c = ea_off_c + (read_gpr_f({1'b0, dec.ea_index}, dec.addr32 ? WIDTH_32 : WIDTH_16) << dec.ea_scale);
    end
    if (!dec.addr32) ea_off_c = {16'd0, ea_off_c[15:0]};
  end

  // Combinational group-2 shift/rotate unit, including SHLD/SHRD datapath.
  // Bit widths deliberately follow x86 32/64-bit intermediate arithmetic.
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  /* verilator lint_off UNUSEDSIGNAL */
  always_comb begin : shift_unit
    logic [63:0] x64, y64, s64;
    logic [31:0] mask, val, res;
    logic [4:0]  c;
    logic [2:0]  digit;
    logic        oldcf, cfn;
    logic [5:0]  wbits;
    logic [31:0] dh, sh;
    mask = 32'hFFFF_FFFF;
    wbits = 6'd32;
    case (dec.width)
      WIDTH_8:  begin mask = 32'h0000_00FF; wbits = 6'd8;  end
      WIDTH_16: begin mask = 32'h0000_FFFF; wbits = 6'd16; end
      default:  begin mask = 32'hFFFF_FFFF; wbits = 6'd32; end
    endcase
    shift_amt_c = (dec.alu_sel[3] ? gpr_q[1][7:0] : (dec.alu_sel[4] ? 8'd1 : dec.imm[7:0]));
    c = shift_amt_c[4:0];
    digit = dec.alu_sel[2:0];
    if (digit == 3'd6) digit = 3'd4; // SAL is an alias of SHL
    x64 = {32'd0, (rm_val_c & mask)};
    y64 = 64'd0;
    s64 = 64'd0;
    val = rm_val_c & mask;
    res = val;
    oldcf = eflags_q[FLAG_CF_BIT];
    cfn = oldcf;
    shift_res_c = val;
    shift_cf_c = oldcf;
    shift_of_c = eflags_q[FLAG_OF_BIT];
    if (c != 5'd0) begin
      case (digit[1:0])
        2'd0: begin // digit 0 = ROL, digit 4 = SHL
          if (!digit[2]) begin
            y64 = ({32'd0, val} << (c % wbits)) | ({32'd0, val} >> (wbits - (c % wbits)));
            if ((c % wbits) == 5'd0) y64 = {32'd0, val};
            res = y64[31:0] & mask;
            shift_res_c = res;
            shift_cf_c = res[0];
            shift_of_c = shift_count1_c ? (res[wbits-1] ^ res[0]) : eflags_q[FLAG_OF_BIT];
          end else begin
            x64 = ({32'd0, val} << c);
            res = x64[31:0] & mask;
            shift_res_c = res;
            shift_cf_c = x64[wbits];
            shift_of_c = shift_count1_c ? (res[wbits-1] ^ x64[wbits]) : eflags_q[FLAG_OF_BIT];
          end
        end
        2'd1: begin // digit 1 = ROR, digit 5 = SHR
          if (!digit[2]) begin
            y64 = ({32'd0, val} >> (c % wbits)) | ({32'd0, val} << (wbits - (c % wbits)));
            if ((c % wbits) == 5'd0) y64 = {32'd0, val};
            res = y64[31:0] & mask;
            shift_res_c = res;
            shift_cf_c = res[wbits-1];
            shift_of_c = shift_count1_c ? (res[wbits-1] ^ res[wbits-2]) : eflags_q[FLAG_OF_BIT];
          end else begin
            x64 = {32'd0, val};
            res = (x64 >> c) & mask;
            shift_res_c = res;
            shift_cf_c = (c <= wbits) ? x64[c-1] : 1'b0;
            shift_of_c = shift_count1_c ? x64[wbits-1] : eflags_q[FLAG_OF_BIT];
          end
        end
        2'd2: begin // RCL (digit 6 was folded to 4 = SHL)
          val = rm_val_c & mask;
          oldcf = eflags_q[FLAG_CF_BIT];
          for (int k = 0; k < 32; k++) begin
            if (k < int'(c)) begin
              cfn = val[wbits-1];
              val = ((val << 1) & mask) | {31'd0, oldcf};
              oldcf = cfn;
            end
          end
          shift_res_c = val;
          shift_cf_c = oldcf;
          if (shift_count1_c) shift_of_c = val[wbits-1] ^ oldcf;
        end
        default: begin // digit 3 = RCR, digit 7 = SAR
          if (digit == 3'd7) begin
            if (dec.width == WIDTH_8)       s64 = {{56{val[7]}}, val[7:0]};
            else if (dec.width == WIDTH_16) s64 = {{48{val[15]}}, val[15:0]};
            else                            s64 = {{32{val[31]}}, val};
            x64 = $signed(s64) >>> c;
            res = x64[31:0] & mask;
            shift_res_c = res;
            shift_cf_c = (c <= wbits) ? s64[c-1] : val[wbits-1];
            shift_of_c = shift_count1_c ? 1'b0 : eflags_q[FLAG_OF_BIT];
          end else begin
            val = rm_val_c & mask;
            oldcf = eflags_q[FLAG_CF_BIT];
            for (int k = 0; k < 32; k++) begin
              if (k < int'(c)) begin
                cfn = val[0];
                val = (val >> 1) | ({31'd0, oldcf} << (wbits-1));
                oldcf = cfn;
              end
            end
            shift_res_c = val;
            shift_cf_c = oldcf;
            if (shift_count1_c) shift_of_c = val[wbits-1] ^ val[wbits-2];
          end
      end
      endcase
  end
    // SHLD/SHRD (16/32-bit): dst = r/m, src = ModRM.reg, count CL or imm8.
    shldsd_res_c = rm_val_c & mask;
    shldsd_cf_c = eflags_q[FLAG_CF_BIT];
    shldsd_of_c = eflags_q[FLAG_OF_BIT];
    dh = rm_val_c & mask;
    sh = reg_val_c & mask;
    if (c != 5'd0) begin
      if (dec.op == OP_SHLD_RM_REG) begin
        if (c < wbits) begin
          y64 = ({32'd0, dh} << c) | ({32'd0, sh} >> (wbits - c));
          shldsd_cf_c = dh[wbits - c];
        end else begin
          y64 = ({32'd0, sh} << (c - wbits));
          shldsd_cf_c = dh[0];
        end
        res = y64[31:0] & mask;
        shldsd_res_c = res;
        if (shift_count1_c) shldsd_of_c = res[wbits-1] ^ dh[wbits-1];
      end else begin
        if (c < wbits) begin
          y64 = ({32'd0, dh} >> c) | ({32'd0, sh} << (wbits - c));
          shldsd_cf_c = dh[c - 1];
        end else begin
          y64 = ({32'd0, sh} >> (c - wbits));
          shldsd_cf_c = dh[wbits-1];
        end
        res = y64[31:0] & mask;
        shldsd_res_c = res;
        if (shift_count1_c) shldsd_of_c = res[wbits-1] ^ dh[wbits-1];
      end
    end
  end
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_on WIDTHTRUNC */
  /* verilator lint_on WIDTHEXPAND */

  assign shift_count1_c = (shift_amt_c == 5'd1);

  // String operand helpers.
  always_comb begin
    str_si_off_c = dec.addr32 ? gpr_q[6] : {16'd0, gpr_q[6][15:0]};
    str_di_off_c = dec.addr32 ? gpr_q[7] : {16'd0, gpr_q[7][15:0]};
    str_count_c  = dec.addr32 ? gpr_q[1] : {16'd0, gpr_q[1][15:0]};
    zx_src_c = rm_val_c & ((dec.alu_sel[0] == 1'b0) ? 32'h0000_00FF : 32'h0000_FFFF);
    if (dec.alu_sel[0] == 1'b0) movzx_val_c = zx_src_c;
    else                        movzx_val_c = zx_src_c;
    if (dec.alu_sel[0] == 1'b0) movsx_val_c = {{24{zx_src_c[7]}}, zx_src_c[7:0]};
    else                        movsx_val_c = {{16{zx_src_c[15]}}, zx_src_c[15:0]};
  end

  // Bit test (BT/BTS/BTR/BTC) and bit scan (BSF/BSR) operands.
  always_comb begin
    bt_raw_off_c = 32'd0;
    bt_byte_off_c = 32'd0;
    if (dec.op == OP_BT_RM_IMM) begin
      bt_raw_off_c = {24'd0, dec.imm[7:0]};
      bt_byte_off_c = {{27{dec.imm[7]}}, dec.imm[7:3]};
    end else begin
      bt_raw_off_c = read_gpr_f({1'b0, dec.reg_f}, dec.width);
      if (dec.width == WIDTH_16) bt_byte_off_c = {{19{bt_raw_off_c[15]}}, bt_raw_off_c[15:3]};
      else                       bt_byte_off_c = {{3{bt_raw_off_c[31]}}, bt_raw_off_c[31:3]};
    end
    if (dec.is_mem)                   bt_bit_c = {2'b00, bt_raw_off_c[2:0]};
    else if (dec.width == WIDTH_16)   bt_bit_c = {1'b0, bt_raw_off_c[3:0]};
    else                              bt_bit_c = bt_raw_off_c[4:0];
    bt_mask_c = 8'd1 << bt_bit_c[2:0];
    bt_bitval_c = dec.is_mem ? mem_data_q[{2'b00, bt_bit_c[2:0]}] : rm_val_c[bt_bit_c];
    case (dec.alu_sel[2:0])
      3'd1: bt_new_byte_c = mem_data_q[7:0] | bt_mask_c;
      3'd2: bt_new_byte_c = mem_data_q[7:0] & ~bt_mask_c;
      3'd3: bt_new_byte_c = mem_data_q[7:0] ^ bt_mask_c;
      default: bt_new_byte_c = mem_data_q[7:0];
    endcase
  end

  always_comb begin
    bs_val_c = rm_val_c & width_mask_f(dec.width);
    bs_idx_c = 32'd0;
    if (dec.alu_sel[0] == 1'b0) begin
      for (int i = 31; i >= 0; i--) if (bs_val_c[i]) bs_idx_c = 32'(i);
    end else begin
      for (int i = 0; i < 32; i++) if (bs_val_c[i]) bs_idx_c = 32'(i);
    end
    bs_zero_c = (bs_val_c == 32'd0);
  end

  // Two/three-operand IMUL low-half product and overflow flags.
  always_comb begin : imul_unit
    logic [31:0] oa, ob;
    if (dec.op == OP_IMUL_R_RM_IMM) begin oa = rm_val_c; ob = dec.imm; end
    else begin oa = reg_val_c; ob = rm_val_c; end
    if (dec.width == WIDTH_16) begin
      imul_a_c = {{48{oa[15]}}, oa[15:0]};
      imul_b_c = {{48{ob[15]}}, ob[15:0]};
    end else begin
      imul_a_c = {{32{oa[31]}}, oa};
      imul_b_c = {{32{ob[31]}}, ob};
    end
    imul_p_c = imul_a_c * imul_b_c;
    imul_lo_c = imul_p_c[31:0];
    if (dec.width == WIDTH_16) imul_ovf_c = (imul_p_c != {{48{imul_p_c[15]}}, imul_p_c[15:0]});
    else                       imul_ovf_c = (imul_p_c != {{32{imul_p_c[31]}}, imul_p_c[31:0]});
  end

  always_comb begin
    alu_op_c  = ALU_ADD;
    alu_a_c   = 32'd0;
    alu_b_c   = 32'd0;
    alu_w_c   = dec.width;
    alu_cin_c = 1'b0;
    case (dec.op)
      OP_ALU_RM_REG: begin alu_op_c = alu_map_f(dec.alu_sel[2:0]); alu_a_c = rm_val_c;  alu_b_c = reg_val_c; end
      OP_ALU_REG_RM: begin alu_op_c = alu_map_f(dec.alu_sel[2:0]); alu_a_c = reg_val_c; alu_b_c = rm_val_c;  end
      OP_ALU_RM_IMM: begin alu_op_c = alu_map_f(dec.alu_sel[2:0]); alu_a_c = rm_val_c;  alu_b_c = dec.imm;   end
      OP_ALU_ACC_IMM: begin alu_op_c = alu_map_f(dec.alu_sel[2:0]); alu_a_c = acc_val_c; alu_b_c = dec.imm;  end
      OP_TEST_RM_REG, OP_TEST_RM_IMM, OP_TEST_ACC_IMM: begin
        alu_op_c = ALU_AND; alu_a_c = (dec.op == OP_TEST_ACC_IMM) ? acc_val_c : rm_val_c;
        alu_b_c = (dec.op == OP_TEST_RM_REG) ? reg_val_c : dec.imm;
      end
      OP_STRING: begin
        alu_op_c = ALU_SUB;
        alu_a_c = (dec.alu_sel[2:0] == STR_SCAS) ? acc_val_c : temps_q[0];
        alu_b_c = mem_data_q;
      end
      OP_UNARY_REG, OP_UNARY_RM: begin
        alu_a_c = (dec.op == OP_UNARY_REG) ? reg_val_c : rm_val_c;
        case (dec.alu_sel[1:0])
          2'd0: alu_op_c = ALU_INC_A;
          2'd1: alu_op_c = ALU_DEC_A;
          2'd2: alu_op_c = ALU_NOT_A;
          default: alu_op_c = ALU_NEG_A;
        endcase
      end
      // XADD flags are the ADD flags of dest+src. CMPXCHG flags are the
      // compare flags of accumulator-dest (a=acc, b=rm_val_c).
      OP_XADD: begin alu_op_c = ALU_ADD; alu_a_c = rm_val_c; alu_b_c = reg_val_c; end
      OP_CMPXCHG: begin alu_op_c = ALU_SUB; alu_a_c = acc_val_c; alu_b_c = rm_val_c; end
      default: begin end
    endcase
    if ((dec.op == OP_ALU_RM_REG || dec.op == OP_ALU_REG_RM || dec.op == OP_ALU_RM_IMM || dec.op == OP_ALU_ACC_IMM) &&
        (alu_op_c == ALU_ADC || alu_op_c == ALU_SBB)) begin
      alu_cin_c = eflags_q[FLAG_CF_BIT];
    end
    if ((dec.op == OP_UNARY_REG || dec.op == OP_UNARY_RM) &&
        (dec.alu_sel[1:0] == 2'd0 || dec.alu_sel[1:0] == 2'd1)) begin
      alu_cin_c = eflags_q[FLAG_CF_BIT];
    end
  end

  xianli32_alu u_alu (
    .op_i       (alu_op_c),
    .width_i    (alu_w_c),
    .a_i        (alu_a_c),
    .b_i        (alu_b_c),
    .carry_in_i (alu_cin_c),
    .result_o   (alu_res),
    .flags_o    (alu_flags)
  );

  always_comb begin
    case (dec.op)
      OP_MUL_RM:  md_op = 4'd0;
      OP_IMUL_RM: md_op = 4'd1;
      OP_DIV_RM:  md_op = 4'd2;
      OP_IDIV_RM: md_op = 4'd3;
      default:    md_op = 4'd0;
    endcase
    md_a = acc_val_c;
    md_b = rm_val_c;
    case (dec.width)
      WIDTH_8:  md_hi_in = {24'd0, gpr_q[0][15:8]};
      WIDTH_16: md_hi_in = {16'd0, gpr_q[2][15:0]};
      default:  md_hi_in = gpr_q[2];
    endcase
  end

  xianli32_muldiv u_muldiv (
    .op_i        (md_op),
    .width_i     (dec.width),
    .a_i         (md_a),
    .b_i         (md_b),
    .hi_i        (md_hi_in),
    .lo_o        (md_lo),
    .hi_o        (md_hi),
    .flags_o     (md_flags),
    .div_error_o (md_err)
  );

  // --------------------------------------------------------------------------
  // Data memory engine
  // --------------------------------------------------------------------------
  logic mem_busy_unused;
  xianli32_mem u_mem (
    .clk_i            (clk_i),
    .rst_ni           (rst_ni),
    .start_i          (mem_start_q),
    .write_i          (mem_write_req_q),
    .width_i          (mem_width_req_q),
    .addr_i           (mem_addr_req_q),
    .wdata_i          (mem_wdata_req_q),
    .wdata_hi_i       (mem_wdata_hi_req_q),
    .flush_i          (mmu_abort_q),
    .dmem_req_o       (ld_req),
    .dmem_req_ready_i (mmu_ld_ready),
    .dmem_rsp_i       (ld_rsp),
    .busy_o           (mem_busy_unused),
    .done_o           (mem_done),
    .rdata_o          (mem_rdata),
    .err_o            (mem_err)
  );

  // --------------------------------------------------------------------------
  // Fetch interface
  // --------------------------------------------------------------------------
  logic [31:0] fetch_pc_c;
  logic fetch_pm_ok_c;
  // A positive list excludes stores (including implicit stack writes),
  // serializing operations, changes to CS, string iterations and port I/O.
  // A taken relative branch discards the fall-through by its start EIP.
  function automatic logic overlap_ok_f(input xianli32_op_e op, input logic is_mem);
    case (op)
      OP_NOP, OP_MOV_REG_IMM, OP_MOV_REG_RM, OP_MOVZX, OP_MOVSX, OP_LEA,
      OP_ALU_REG_RM, OP_ALU_ACC_IMM, OP_TEST_RM_REG, OP_TEST_ACC_IMM,
      OP_TEST_RM_IMM, OP_UNARY_REG, OP_XCHG_REG, OP_BSWAP, OP_CMOVCC,
      OP_CLC, OP_STC, OP_CMC, OP_CLD, OP_STD, OP_LAHF, OP_SAHF,
      OP_CBW_CWDE, OP_CWD_CDQ, OP_IMUL_R_RM, OP_IMUL_R_RM_IMM,
      OP_MUL_RM, OP_IMUL_RM, OP_DIV_RM, OP_IDIV_RM, OP_BITSCAN,
      OP_JCC_REL, OP_LOOP: overlap_ok_f = 1'b1;
      OP_MOV_RM_REG, OP_MOV_RM_IMM, OP_ALU_RM_REG, OP_ALU_RM_IMM,
      OP_UNARY_RM, OP_SHIFT_RM, OP_SHLD_RM_REG, OP_SHRD_RM_REG,
      OP_XCHG_RM_REG, OP_SETCC: overlap_ok_f = !is_mem;
      default: overlap_ok_f = 1'b0;
    endcase
  endfunction

  // Start the next decode on the same edge that captures this packet for
  // execution. Keep paged fetches on the normal path so permissions, TLB
  // candidates and page faults remain tied to a single instruction.
  assign pipe_start_c = PIPELINE && (state_q == S_FETCH) && dec_active_q &&
                        !dec_start_q && (dec_done || pipe_done_q) && !mmu_pg_c &&
                        !mmu_f_pf && !mmu_pf && line_hit && !line_err_q &&
                        fetch_pm_ok_c && overlap_ok_f(decoded_c.op, decoded_c.is_mem);
  assign pipe_feed_c = pipe_valid_q && ((state_q == S_EXEC) || (state_q == S_MEM_RD) ||
                       (state_q == S_COMMIT) || (state_q == S_TRACE));
  assign pipe_take_c = pipe_valid_q && (pc_q == pipe_start_q) && line_valid_q;
  assign fetch_cursor_c = pipe_valid_q ? pipe_pc_q : pc_q;
  assign fetch_len_c = pipe_valid_q ? pipe_len_q : insn_len_q;
  assign fetch_next_c = code32_q ? (fetch_cursor_c + 32'd1) :
                        {16'd0, (fetch_cursor_c[15:0] + 16'd1)};
  assign fetch_pc_c = seg_base_q[1] + fetch_cursor_c;
  assign fetch_pm_ok_c = !cr0_q[0] || (seg_valid_q[1] && seg_acc_q[1][3] &&
                                        (fetch_cursor_c <= seg_limit_q[1]));
  assign line_hit = line_valid_q && (line_base_q == {fetch_pc_c[31:4], 4'b0000});
  assign fetch_byte = line_data_q[{fetch_pc_c[3:0], 3'b000} +: 8];

  // D_POST needs no byte, including after byte 15 or the last byte of CS.
  // Only foreground fetch may raise a fault or refill a missing line.
  assign dec_byte_valid_c = (pipe_feed_c || ((state_q == S_FETCH) && dec_active_q &&
                            !dec_start_q)) && !dec_done && !pipe_done_q &&
                            (!dec_byte_req || ((fetch_len_c < 4'd15) && fetch_pm_ok_c &&
                             line_hit && !line_err_q));
  assign dec_byte_c = fetch_byte;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pipe_valid_q <= 1'b0;
      pipe_done_q <= 1'b0;
      pipe_start_q <= 32'd0;
      pipe_pc_q <= 32'd0;
      pipe_len_q <= 4'd0;
      pipe_buf_q <= 120'd0;
    end else if (pipe_start_c) begin
      pipe_valid_q <= 1'b1;
      pipe_done_q <= 1'b0;
      pipe_start_q <= pc_q;
      pipe_pc_q <= pc_q;
      pipe_len_q <= 4'd0;
      pipe_buf_q <= 120'd0;
    end else begin
      // The decoder holds D_DONE until restarted, but pulses done only
      // once. Keep that pulse through the hand-off at the IRQ boundary.
      pipe_valid_q <= pipe_feed_c;
      pipe_done_q <= pipe_valid_q && (dec_done || pipe_done_q);
      if (pipe_feed_c && dec_byte_valid_c && dec_byte_req) begin
        pipe_buf_q[8 * pipe_len_q +: 8] <= fetch_byte;
        pipe_len_q <= pipe_len_q + 4'd1;
        pipe_pc_q <= fetch_next_c;
      end
    end
  end

  // --------------------------------------------------------------------------
  // Paging MMU: single walker + write-staging buffer, sole physical bus master.
  // --------------------------------------------------------------------------
  logic unused_ld_req;
  assign unused_ld_req = &{1'b0, ld_req.wdata_hi};
  xianli32_mmu u_mmu (
    .clk_i            (clk_i),
    .rst_ni           (rst_ni),
    .cr0_pg_i         (mmu_pg_c),
    .cr0_wp_i         (mmu_wp_c),
    .cr3_i            (cr3_q),
    .cpl_i            (mmu_cpl_c),
    .f_req_i          (mmu_f_req_q),
    .f_la_i           (mmu_f_la_q),
    .f_done_o         (mmu_f_done),
    .f_pf_o           (mmu_f_pf),
    .f_mc_o           (mmu_f_mc),
    .f_err_o          (mmu_f_err),
    .f_cr2_o          (mmu_f_cr2),
    .f_line_err_o     (mmu_f_line_err),
    .f_line_data_o    (mmu_f_line_data),
    .ld_valid_i       (ld_req.valid),
    .ld_write_i       (ld_req.write),
    .ld_size_i        (ld_req.size),
    .ld_be_i          (ld_req.be),
    .ld_addr_i        (ld_req.addr),
    .ld_wdata_i       (ld_req.wdata),
    .ld_whi_i         (ld_req.wdata_hi),
    .ld_bypass_i      (ld_req.bypass),
    .ld_ready_o       (mmu_ld_ready),
    .ld_rsp_valid_o   (ld_rsp.valid),
    .ld_rdata_o       (ld_rsp.rdata),
    .ld_err_o         (ld_rsp.err),
    .pf_o             (mmu_pf),
    .pf_err_o         (mmu_pf_err),
    .pf_cr2_o         (mmu_pf_cr2),
    .prb_req_i        (mmu_prb_req_q),
    .prb_wr_i         (1'b1),
    .prb_la_i         (mmu_prb_la_q),
    .prb_nb_i         (mmu_prb_nb_q),
    .prb_done_o       (mmu_prb_done),
    .prb_pf_o         (mmu_prb_pf),
    .prb_mc_o         (mmu_prb_mc),
    .prb_err_o        (mmu_prb_err),
    .prb_cr2_o        (mmu_prb_cr2),
    .commit_i         (mmu_commit),
    .commit_done_o    (mmu_commit_done),
    .commit_mc_o      (mmu_commit_mc),
    .abort_i          (mmu_abort_q),
    .tlb_commit_i     (tlb_commit_c),
    .tlb_flush_all_i  (tlb_flush_all_q),
    .tlb_invlpg_i     (tlb_invlpg_q),
    .tlb_invlpg_vpn_i (tlb_invlpg_vpn_q),
    .tlb_valid_o      (tlb_valid_o),
    .tlb_pend_valid_o (tlb_pend_valid_o),
    .dmem_req_o       (dmem_req_o),
    .dmem_req_ready_i (dmem_req_ready_i),
    .dmem_rsp_i       (dmem_rsp_i),
    .imem_req_o       (imem_req_o),
    .imem_req_ready_i (imem_req_ready_i),
    .imem_rsp_i       (imem_rsp_i)
  );
  logic unused_mmu;
  assign unused_mmu = &{1'b0, mmu_f_err, mmu_f_cr2, mmu_f_line_err, mmu_f_line_data,
                        mmu_prb_pf, mmu_prb_mc, mmu_prb_err, mmu_prb_cr2, mmu_pf_err, mmu_pf_cr2,
                        tlb_invlpg_la_c[11:0]};

  // Port I/O request driven in S_IO; interrupts are not delivered yet.
  always_comb begin
    io_req_o.valid = (state_q == S_IO) && !io_accepted_q;
    io_req_o.write = io_write_q;
    io_req_o.addr  = io_addr_q;
    io_req_o.size  = io_size_q;
    io_req_o.wdata = io_wdata_q;
  end
  assign int_ack_o = int_ack_q;
  assign wakeable_hlt_o = WAKEABLE_HLT;
  assign sleeping_o = (state_q == S_SLEEP);
  logic unused_inputs;
  assign unused_inputs = &{1'b0, dec, fetch_pc_c[3:0], nmi_i, mem_busy_unused};

  // --------------------------------------------------------------------------
  // Debug / trace outputs
  // --------------------------------------------------------------------------
  logic [255:0] gprs_flat;
  assign gprs_flat = {gpr_q[7], gpr_q[6], gpr_q[5], gpr_q[4], gpr_q[3], gpr_q[2], gpr_q[1], gpr_q[0]};

  always_comb begin
    dbg_data_o = 32'd0;
    case (dbg_reg_i)
      DBG_EAX: dbg_data_o = gpr_q[0];
      DBG_ECX: dbg_data_o = gpr_q[1];
      DBG_EDX: dbg_data_o = gpr_q[2];
      DBG_EBX: dbg_data_o = gpr_q[3];
      DBG_ESP: dbg_data_o = gpr_q[4];
      DBG_EBP: dbg_data_o = gpr_q[5];
      DBG_ESI: dbg_data_o = gpr_q[6];
      DBG_EDI: dbg_data_o = gpr_q[7];
      DBG_EIP: dbg_data_o = ((state_q == S_EXC) || (state_q == S_EXC_HALT)) ? exc_saved_eip_q : pc_q;
      DBG_EFLAGS: dbg_data_o = eflags_q;
      DBG_CR0: dbg_data_o = cr0_q;
      DBG_CR2: dbg_data_o = cr2_q;
      DBG_CR3: dbg_data_o = cr3_q;
      DBG_CR4: dbg_data_o = cr4_q;
      DBG_TR: dbg_data_o = {16'd0, tr_sel_q};
      DBG_LDTR: dbg_data_o = {16'd0, ldtr_sel_q};
      DBG_CS: dbg_data_o = {16'd0, seg_sel_q[1]};
      DBG_DS: dbg_data_o = {16'd0, seg_sel_q[3]};
      DBG_ES: dbg_data_o = {16'd0, seg_sel_q[0]};
      DBG_SS: dbg_data_o = {16'd0, seg_sel_q[2]};
      DBG_FS: dbg_data_o = {16'd0, seg_sel_q[4]};
      DBG_GS: dbg_data_o = {16'd0, seg_sel_q[5]};
      DBG_CS_BASE: dbg_data_o = seg_base_q[1];
      DBG_SS_BASE: dbg_data_o = seg_base_q[2];
      DBG_GDTR_BASE: dbg_data_o = gdtr_base_q;
      DBG_GDTR_LIMIT: dbg_data_o = gdtr_limit_q;
      DBG_IDTR_BASE: dbg_data_o = idtr_base_q;
      DBG_IDTR_LIMIT: dbg_data_o = idtr_limit_q;
      default: dbg_data_o = 32'd0;
    endcase
  end

  always_comb begin
    trace_o = '0;
    exc_trace_o = '0;
    if (TRACE_LEVEL != TRACE_NONE) begin
      if (state_q == S_TRACE) begin
        trace_o.valid = 1'b1;
        trace_o.eip = trace_eip_q;
        trace_o.len = insn_len_q;
        trace_o.eflags = eflags_q;
        trace_o.rep = trace_rep_q;
        trace_o.iter_last = trace_iter_last_q;
        if (TRACE_LEVEL == TRACE_FULL) begin
          trace_o.instr = insn_buf_q;
          trace_o.gpr = gprs_flat;
          trace_o.cr0 = cr0_q;
          trace_o.cr2 = cr2_q;
          trace_o.cr3 = cr3_q;
          // pkg comment order, low to high: CS, DS, ES, SS, FS, GS.
          // Internal q index map: q0=ES, q1=CS, q2=SS, q3=DS, q4=FS, q5=GS.
          trace_o.seg_sel = {seg_sel_q[5], seg_sel_q[4], seg_sel_q[2], seg_sel_q[0], seg_sel_q[3], seg_sel_q[1]};
          trace_o.cs_base = seg_base_q[1];
          trace_o.ss_base = seg_base_q[2];
        end
      end
      if (state_q == S_EXC) begin
        exc_trace_o.valid = 1'b1;
        exc_trace_o.vector = exc_vec_q;
        exc_trace_o.error_code = exc_err_q;
        exc_trace_o.has_error = exc_has_err_q;
        exc_trace_o.saved_eip = exc_saved_eip_q;
      end
    end
  end

  assign halted_o = (state_q == S_HALT) || (state_q == S_EXC) || (state_q == S_EXC_HALT) ||
                    ((state_q == S_TRACE) && trace_halt_q);

  // --------------------------------------------------------------------------
  // Control tasks (all assignments are nonblocking to state/registers)
  // --------------------------------------------------------------------------
  task automatic finish_insn_f;
    begin
      trace_eip_q <= insn_start_q;
      trace_halt_q <= 1'b0;
      trace_sleep_q <= 1'b0;
      trace_rep_q <= 1'b0;
      trace_iter_last_q <= 1'b0;
      trace_continue_q <= 1'b0;
      dec_active_q <= 1'b0;
      state_q <= S_COMMIT;
    end
  endtask

  task automatic finish_rep_f(input logic is_rep, input logic is_last, input logic [31:0] ret_eip, input logic cont);
    begin
      trace_eip_q <= ret_eip;
      trace_halt_q <= 1'b0;
      trace_sleep_q <= 1'b0;
      trace_rep_q <= is_rep;
      trace_iter_last_q <= is_last;
      trace_continue_q <= cont;
      if (!cont) dec_active_q <= 1'b0;
      state_q <= S_COMMIT;
    end
  endtask

  task automatic string_commit_f(input logic zf_after);
    logic is_rep, is_last, cond;
    begin
      is_rep = dec.rep || dec.repne;
      if (!is_rep) begin
        finish_insn_f();
      end else begin
        is_last = (str_count_c == 32'd1);
        // Only CMPS/SCAS (OP_STRING) are conditional repeats. For INS/OUTS
        // the low alu_sel bit encodes direction, so REP/REPNE always iterate
        // the full count regardless of ZF.
        if ((dec.op == OP_STRING) &&
            ((dec.alu_sel[2:0] == STR_CMPS) || (dec.alu_sel[2:0] == STR_SCAS))) begin
          cond = dec.repne ? !zf_after : zf_after;
          if (!cond) is_last = 1'b1;
        end
        if (is_last) finish_rep_f(1'b1, 1'b1, pc_q, 1'b0);
        else         finish_rep_f(1'b1, 1'b0, insn_start_q, 1'b1);
      end
    end
  endtask

  task automatic string_advance_f;
    logic [2:0]  sop;
    logic [31:0] delta, nv;
    begin
      sop = dec.alu_sel[2:0];
      delta = eflags_q[FLAG_DF_BIT] ? (32'd0 - {29'd0, nbytes_f(dec.width)}) : {29'd0, nbytes_f(dec.width)};
      if (dec.op == OP_IO_STRING) begin
        // INS updates EDI (ES destination); OUTS updates ESI (DS source).
        if (dec.alu_sel[0] == 1'b0) begin
          nv = addr_inc_f(gpr_q[7], delta, dec.addr32);
          write_gpr_f(REG_EDI, nv, dec.addr32 ? WIDTH_32 : WIDTH_16);
        end else begin
          nv = addr_inc_f(gpr_q[6], delta, dec.addr32);
          write_gpr_f(REG_ESI, nv, dec.addr32 ? WIDTH_32 : WIDTH_16);
        end
      end else begin
        if (sop == STR_MOVS || sop == STR_CMPS || sop == STR_LODS) begin
          nv = addr_inc_f(gpr_q[6], delta, dec.addr32);
          write_gpr_f(REG_ESI, nv, dec.addr32 ? WIDTH_32 : WIDTH_16);
        end
        if (sop == STR_MOVS || sop == STR_CMPS || sop == STR_STOS || sop == STR_SCAS) begin
          nv = addr_inc_f(gpr_q[7], delta, dec.addr32);
          write_gpr_f(REG_EDI, nv, dec.addr32 ? WIDTH_32 : WIDTH_16);
        end
      end
      if (dec.rep || dec.repne) begin
        nv = addr_inc_f(gpr_q[1], 32'hFFFF_FFFF, dec.addr32);
        write_gpr_f(REG_ECX, nv, dec.addr32 ? WIDTH_32 : WIDTH_16);
      end
    end
  endtask

  task automatic raise_exc_f(input logic [7:0] vec, input logic [31:0] err, input logic has_err, input logic [31:0] saved);
    begin
      exc_vec_q <= vec;
      exc_err_q <= err;
      exc_has_err_q <= has_err;
      exc_saved_eip_q <= saved;
      exc_derived_q <= 1'b0;
      // A faulting LSS/LFS/LGS or POP Sreg must abandon any pending GPR/ESP
      // commit latched for the S_DESC completion path; otherwise a later,
      // unrelated descriptor load would replay the stale write.
      lds_pend_q <= 1'b0;
      seg_pop_pend_q <= 1'b0;
      mmu_abort_q <= 1'b1;
      state_q <= S_EXC;
    end
  endtask

  // Batch 4A: a failed protected-mode event delivery raises the architectural
  // fault (#TS/#NP/#GP/#SS) with the target selector as error code. That
  // derived fault is then delivered through the IDT. If the derived delivery
  // itself fails, or #DF delivery fails, escalate to #DF(0) / halt.
  task automatic intr_fault_f(input logic [7:0] vec, input logic [31:0] err);
    begin
      if (intr_vec_q == 16'd8) begin
        df_halt_q <= 1'b1;
        mmu_abort_q <= 1'b1;
        state_q <= S_EXC_HALT;
      end else if (intr_derived_q) begin
        df_halt_q <= 1'b0;
        raise_exc_f(EXC_DF, 32'd0, 1'b1, exc_saved_eip_q);
      end else begin
        exc_vec_q <= vec;
        exc_err_q <= err;
        exc_has_err_q <= 1'b1;
        exc_saved_eip_q <= intr_sw_q ? insn_start_q : exc_saved_eip_q;
        exc_derived_q <= 1'b1;
        lds_pend_q <= 1'b0;
        seg_pop_pend_q <= 1'b0;
        mmu_abort_q <= 1'b1;
        state_q <= S_EXC;
      end
    end
  endtask

  // Bus error while reading a descriptor during event delivery keeps the
  // earlier escalation shape (software INT -> #GP, others -> #DF(0), #DF -> halt).
  task automatic intr_bus_fail_f;
    begin
      logic [31:0] gcode;
      gcode = {21'd0, intr_vec_q[7:0], 3'b010} | {31'd0, intr_ext_q};
      if (intr_sw_q) begin
        raise_exc_f(EXC_GP, gcode, 1'b1, insn_start_q);
      end else if (intr_vec_q != 16'd8) begin
        df_halt_q <= 1'b0;
        raise_exc_f(EXC_DF, 32'd0, 1'b1, exc_saved_eip_q);
      end else begin
        df_halt_q <= 1'b1;
        mmu_abort_q <= 1'b1;
        state_q <= S_EXC_HALT;
      end
    end
  endtask

  task automatic mem_launch_f(input logic wr, input xianli32_width_e w, input logic [31:0] addr, input logic [31:0] data, input logic is_wr);
    begin
      mem_start_q <= 1'b1;
      mem_write_req_q <= wr;
      mem_width_req_q <= w;
      mem_addr_req_q <= addr;
      mem_wdata_req_q <= data;
      mem_wdata_hi_req_q <= 32'd0;
      state_q <= is_wr ? S_MEM_WR : S_MEM_RD;
    end
  endtask

  // Single-transaction 8-byte atomic write (CMPXCHG8B equal path). The
  // linear address must be 8-byte aligned and must not wrap past 4 GiB; the
  // full 8-byte range is re-checked against the segment limit and write
  // permission before the one size=2'b11 write is launched. No byte is sent
  // on the bus when either check fails, and this core has no paging/TLB yet
  // (a future MMU must validate both 4 KiB pages' rights before this point).
  task automatic mem_atomic64_write_f(input logic [31:0] off, input logic [31:0] lo, input logic [31:0] hi);
    logic [31:0] lin;
    begin
      lin = seg_base_q[dec.seg] + off;
      if ((lin[2:0] != 3'b000) || (lin[31:3] == 29'h1FFF_FFFF)) begin
        raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
      end else if (cr0_q[31] && (lin[11:0] == 12'hFF8)) begin
        raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
      end else if (cr0_q[0] && !seg_xlate_ok8_f(dec.seg, off, 1'b1)) begin
        if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
        else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
      end else begin
        mem_start_q <= 1'b1;
        mem_write_req_q <= 1'b1;
        mem_width_req_q <= WIDTH_64;
        mem_addr_req_q <= lin;
        mem_wdata_req_q <= lo;
        mem_wdata_hi_req_q <= hi;
        state_q <= S_MEM_WR;
      end
    end
  endtask

  // Segment-aware operand access. In real mode this is the old base+offset
  // add; in protected mode it validates the hidden cache and limit first and
  // raises #SS(0) for stack-segment violations or #GP(0) otherwise.
  task automatic mem_seg_f(input logic wr, input xianli32_width_e w, input logic [2:0] seg,
                           input logic [31:0] off, input logic [31:0] data, input logic is_wr);
    logic [31:0] lin;
    begin
      if (!cr0_q[0]) begin
        mem_launch_f(wr, w, seg_base_q[seg] + off, data, is_wr);
      end else if (!seg_xlate_ok_f(seg, off, nbytes_f(w), wr)) begin
        if (seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
        else             raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
      end else begin
        lin = seg_base_q[seg] + off;
        mem_launch_f(wr, w, lin, data, is_wr);
      end
    end
  endtask

  task automatic mem_ea_f(input logic wr, input xianli32_width_e w, input logic [31:0] off,
                          input logic [31:0] data, input logic is_wr);
    begin
      mem_seg_f(wr, w, dec.seg, off, data, is_wr);
    end
  endtask

  task automatic mem_ss_f(input logic wr, input xianli32_width_e w, input logic [31:0] off,
                          input logic [31:0] data, input logic is_wr);
    begin
      mem_seg_f(wr, w, 3'd2, off, data, is_wr);
    end
  endtask

  task automatic mem_es_f(input logic wr, input xianli32_width_e w, input logic [31:0] off,
                          input logic [31:0] data, input logic is_wr);
    begin
      mem_seg_f(wr, w, 3'd0, off, data, is_wr);
    end
  endtask

  // Far CALL common tail: validate both return-frame stack slots before any
  // write (failure is a precise #SS(0) with untouched ESP and no pushed
  // slots), then write the return-CS slot first and the return-EIP slot
  // second. CS/EIP/ESP are committed together in S_MEM_WR after both writes.
  task automatic far_call_launch_f;
    logic [31:0] nsp1, nsp2, off1, off2;
    logic ok1, ok2;
    begin
      nsp1 = stack_sub_f(gpr_q[4], nbytes_f(dec.width), dec.width);
      nsp2 = stack_sub_f(nsp1, nbytes_f(dec.width), dec.width);
      off1 = stack_off_f(nsp1, dec.width);
      off2 = stack_off_f(nsp2, dec.width);
      ok1 = seg_xlate_ok_f(3'd2, off1, nbytes_f(dec.width), 1'b1);
      ok2 = seg_xlate_ok_f(3'd2, off2, nbytes_f(dec.width), 1'b1);
      if (!ok1 || !ok2) begin
        raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
      end else begin
        pend_sp_q <= 1'b0;
        far_phase_q <= 2'd1;
        mem_ss_f(1'b1, dec.width, off1, {16'd0, seg_sel_q[1]}, 1'b1);
      end
    end
  endtask

  // Raw linear reads/writes used by the descriptor and interrupt microcode.
  // These stay in the calling state and wait for mem_done.
  task automatic mem_raw_read_f(input logic [31:0] addr, input xianli32_width_e w);
    begin
      mem_start_q <= 1'b1;
      mem_write_req_q <= 1'b0;
      mem_width_req_q <= w;
      mem_addr_req_q <= addr;
      mem_wdata_req_q <= 32'd0;
      mem_wdata_hi_req_q <= 32'd0;
    end
  endtask

  task automatic mem_raw_write_f(input logic [31:0] addr, input logic [31:0] data);
    begin
      mem_start_q <= 1'b1;
      mem_write_req_q <= 1'b1;
      mem_width_req_q <= WIDTH_32;
      mem_addr_req_q <= addr;
      mem_wdata_req_q <= data;
      mem_wdata_hi_req_q <= 32'd0;
    end
  endtask

  // S1: architected writes are handed to the MMU which translates them and
  // buffers them; the physical write happens in S_COMMIT (no partial commit
  // on #PF). Same handshake as mem_raw_write_f.
  task automatic mem_stage_write_f(input logic [31:0] addr, input logic [31:0] data);
    begin
      mem_start_q <= 1'b1;
      mem_write_req_q <= 1'b1;
      mem_width_req_q <= WIDTH_32;
      mem_addr_req_q <= addr;
      mem_wdata_req_q <= data;
      mem_wdata_hi_req_q <= 32'd0;
    end
  endtask

  // Entering protected mode keeps the real-mode-derived bases and marks the
  // hidden caches valid with 64K limits (legacy-compatible until reloaded).
  task automatic enter_pm_f;
    begin
      // Clear real-mode-inaccessible bits (IOPL/NT/...) when entering PM.
      eflags_q <= (eflags_q & EFLAGS_PM_MASK) | 32'h0000_0002;
      for (int i = 0; i < 6; i++) begin
        seg_limit_q[i] <= 32'h0000_FFFF;
        seg_valid_q[i] <= 1'b1;
        seg_acc_q[i] <= (i == 1) ? 8'h9B : 8'h93;
      end
      code32_q <= 1'b0;
      cpl_q <= 2'd0;
    end
  endtask

  // Returning to real mode restores 64K limits and 16-bit default code while
  // keeping the hidden bases until the required real-mode far jump and
  // segment reloads rebuild them from the selectors.
  task automatic leave_pm_f;
    begin
      // Real mode cannot retain IOPL/NT or any high-half software bits.
      eflags_q <= (eflags_q & EFLAGS_RM_MASK) | 32'h0000_0002;
      for (int i = 0; i < 6; i++) begin
        seg_limit_q[i] <= 32'h0000_FFFF;
        seg_valid_q[i] <= 1'b1;
        seg_acc_q[i] <= (i == 1) ? 8'h9B : 8'h93;
      end
      code32_q <= 1'b0;
      cpl_q <= 2'd0;
    end
  endtask

  // Fault while delivering an IDT event. A software-INT gate error becomes a
  // normal #GP(ext) with the INT instruction as the saved EIP. Any error while
  // delivering a hardware exception escalates to #DF with error code 0 (SDM):
  // the original faulting EIP is kept as the saved EIP, the #DF frame is
  // delivered through IDT[8] (the processor switches to the task's ring0
  // stack on this nested exception as usual). Only if delivering #DF itself
  // fails (intr_vec_q == 8) does the core stop in S_EXC_HALT.
  task automatic intr_deliver_fail_f;
    begin
      if (intr_sw_q) begin
        // Software-INT gate error code: vector * 16 + 2 (EXT bit set), the
        // core's verified convention (e.g. INT 0x80 -> 0x802).
        raise_exc_f(EXC_GP, {12'd0, intr_vec_q[15:0], 4'b0010}, 1'b1, insn_start_q);
      end else if (intr_vec_q != 16'd8) begin
        df_halt_q <= 1'b0;
        raise_exc_f(EXC_DF, 32'd0, 1'b1, exc_saved_eip_q);
      end else begin
        df_halt_q <= 1'b1;
        mmu_abort_q <= 1'b1;
        state_q <= S_EXC_HALT;
      end
    end
  endtask

  task automatic apply_flags_f;
    begin
      eflags_q[FLAG_CF_BIT] <= alu_flags.cf;
      eflags_q[FLAG_PF_BIT] <= alu_flags.pf;
      eflags_q[FLAG_AF_BIT] <= alu_flags.af;
      eflags_q[FLAG_ZF_BIT] <= alu_flags.zf;
      eflags_q[FLAG_SF_BIT] <= alu_flags.sf;
      eflags_q[FLAG_OF_BIT] <= alu_flags.of;
    end
  endtask

  // Pre-instruction snapshot. Taken at every instruction boundary and at the
  // start of each completed REP iteration. Used to roll back every partial
  // register/flag/segment/cache update when the instruction's data access (or
  // INS write probe) raises #PF. The MMU separately discards buffered writes.
  task automatic take_snap_f;
    begin
      for (int i = 0; i < 8; i++) gpr_s[i] <= gpr_q[i];
      for (int i = 0; i < 7; i++) temps_s[i] <= temps_q[i];
      eflags_s <= eflags_q;
      pc_s <= pc_q;
      code32_s <= code32_q;
      cpl_s <= cpl_q;
      for (int i = 0; i < 6; i++) begin
        seg_sel_s[i] <= seg_sel_q[i];
        seg_base_s[i] <= seg_base_q[i];
        seg_limit_s[i] <= seg_limit_q[i];
        seg_acc_s[i] <= seg_acc_q[i];
        seg_valid_s[i] <= seg_valid_q[i];
      end
      mem_data_s <= mem_data_q;
      pend_sp_s <= pend_sp_q;
      pend_sp_val_s <= pend_sp_val_q;
      pend_sp_w_s <= pend_sp_w_q;
      pop_dest_off_s <= pop_dest_off_q;
      op_tmp_s <= op_tmp_q;
      cmpx_lo_s <= cmpx_lo_q;
      lds_val_s <= lds_val_q;
      lds_reg_s <= lds_reg_q;
      lds_pend_s <= lds_pend_q;
      gdtr_base_s <= gdtr_base_q;
      gdtr_limit_s <= gdtr_limit_q;
      idtr_base_s <= idtr_base_q;
      idtr_limit_s <= idtr_limit_q;
      ldt_base_s <= ldt_base_q;
      ldt_limit_s <= ldt_limit_q;
      ldt_acc_s <= ldt_acc_q;
      ldt_valid_s <= ldt_valid_q;
      tr_sel_s <= tr_sel_q;
      tr_base_s <= tr_base_q;
      tr_limit_s <= tr_limit_q;
      tr_acc_s <= tr_acc_q;
      tr_valid_s <= tr_valid_q;
      sys_sel_s <= sys_sel_q;
      sys_lo_s <= sys_lo_q;
      desc_sel_s <= desc_sel_q;
      desc_dst_s <= desc_dst_q;
      desc_kind_s <= desc_kind_q;
      desc_off_s <= desc_off_q;
      desc_lo_s <= desc_lo_q;
      seg_pop_pend_s <= seg_pop_pend_q;
      iret_eip_s <= iret_eip_q;
      iret_efl_s <= iret_efl_q;
      iret_cs_s <= iret_cs_q;
      iret_ph_s <= iret_ph_q;
      iret_esp_s <= iret_esp_q;
      iret_ss_s <= iret_ss_q;
      iret_cs_base_s <= iret_cs_base_q;
      iret_cs_limit_s <= iret_cs_limit_q;
      iret_cs_acc_s <= iret_cs_acc_q;
      iret_outer_s <= iret_outer_q;
      far_base_s <= far_base_q;
      far_limit_s <= far_limit_q;
      far_acc_s <= far_acc_q;
      far_db_s <= far_db_q;
      far_phase_s <= far_phase_q;
      popf_if_rise_s <= popf_if_rise_q;
      sti_if_rise_s <= sti_if_rise_q;
      io_write_s <= io_write_q;
      io_addr_s <= io_addr_q;
      io_size_s <= io_size_q;
      io_wdata_s <= io_wdata_q;
      io_accepted_s <= io_accepted_q;
    end
  endtask

  task automatic restore_snap_f;
    begin
      for (int i = 0; i < 8; i++) gpr_q[i] <= gpr_s[i];
      for (int i = 0; i < 7; i++) temps_q[i] <= temps_s[i];
      eflags_q <= eflags_s;
      pc_q <= pc_s;
      code32_q <= code32_s;
      cpl_q <= cpl_s;
      for (int i = 0; i < 6; i++) begin
        seg_sel_q[i] <= seg_sel_s[i];
        seg_base_q[i] <= seg_base_s[i];
        seg_limit_q[i] <= seg_limit_s[i];
        seg_acc_q[i] <= seg_acc_s[i];
        seg_valid_q[i] <= seg_valid_s[i];
      end
      mem_data_q <= mem_data_s;
      pend_sp_q <= pend_sp_s;
      pend_sp_val_q <= pend_sp_val_s;
      pend_sp_w_q <= pend_sp_w_s;
      pop_dest_off_q <= pop_dest_off_s;
      op_tmp_q <= op_tmp_s;
      cmpx_lo_q <= cmpx_lo_s;
      lds_val_q <= lds_val_s;
      lds_reg_q <= lds_reg_s;
      lds_pend_q <= lds_pend_s;
      gdtr_base_q <= gdtr_base_s;
      gdtr_limit_q <= gdtr_limit_s;
      idtr_base_q <= idtr_base_s;
      idtr_limit_q <= idtr_limit_s;
      ldt_base_q <= ldt_base_s;
      ldt_limit_q <= ldt_limit_s;
      ldt_acc_q <= ldt_acc_s;
      ldt_valid_q <= ldt_valid_s;
      tr_sel_q <= tr_sel_s;
      tr_base_q <= tr_base_s;
      tr_limit_q <= tr_limit_s;
      tr_acc_q <= tr_acc_s;
      tr_valid_q <= tr_valid_s;
      sys_sel_q <= sys_sel_s;
      sys_lo_q <= sys_lo_s;
      desc_sel_q <= desc_sel_s;
      desc_dst_q <= desc_dst_s;
      desc_kind_q <= desc_kind_s;
      desc_off_q <= desc_off_s;
      desc_lo_q <= desc_lo_s;
      seg_pop_pend_q <= seg_pop_pend_s;
      iret_eip_q <= iret_eip_s;
      iret_efl_q <= iret_efl_s;
      iret_cs_q <= iret_cs_s;
      iret_ph_q <= iret_ph_s;
      iret_esp_q <= iret_esp_s;
      iret_ss_q <= iret_ss_s;
      iret_cs_base_q <= iret_cs_base_s;
      iret_cs_limit_q <= iret_cs_limit_s;
      iret_cs_acc_q <= iret_cs_acc_s;
      iret_outer_q <= iret_outer_s;
      far_base_q <= far_base_s;
      far_limit_q <= far_limit_s;
      far_acc_q <= far_acc_s;
      far_db_q <= far_db_s;
      far_phase_q <= far_phase_s;
      popf_if_rise_q <= popf_if_rise_s;
      sti_if_rise_q <= sti_if_rise_s;
      io_write_q <= io_write_s;
      io_addr_q <= io_addr_s;
      io_size_q <= io_size_s;
      io_wdata_q <= io_wdata_s;
      io_accepted_q <= io_accepted_s;
    end
  endtask

  // --------------------------------------------------------------------------
  // Main FSM
  // --------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int i = 0; i < 8; i++) gpr_q[i] <= 32'd0;
      for (int i = 0; i < 7; i++) temps_q[i] <= 32'd0;
      for (int i = 0; i < 6; i++) begin
        seg_sel_q[i] <= 16'd0;
        seg_base_q[i] <= 32'd0;
        seg_limit_q[i] <= 32'h0000_FFFF;
        seg_acc_q[i] <= (i == 1) ? 8'h9B : 8'h93;
        seg_valid_q[i] <= 1'b1;
      end
      seg_sel_q[1] <= 16'hF000;
      seg_base_q[1] <= RESET_CS_BASE;
      eflags_q <= RESET_EFLAGS;
      cr0_q <= RESET_CR0;
      cr2_q <= 32'd0;
      cr3_q <= 32'd0;
      cr4_q <= 32'd0;
      for (int i = 0; i < 8; i++) dr_q[i] <= 32'd0;
      dr_q[6] <= 32'hFFFF_0FF0;
      dr_q[7] <= 32'h0000_0400;
      tsc_q <= 64'd0;
      ldtr_sel_q <= 16'd0;
      tr_sel_q <= 16'd0;
      ldt_base_q <= 32'd0;
      ldt_limit_q <= 32'd0;
      ldt_acc_q <= 8'd0;
      ldt_valid_q <= 1'b0;
      tr_base_q <= 32'd0;
      tr_limit_q <= 32'd0;
      tr_acc_q <= 8'd0;
      tr_valid_q <= 1'b0;
      sys_sel_q <= 16'd0;
      sys_lo_q <= 32'd0;
      pc_q <= RESET_EIP;
      code32_q <= 1'b0;
      state_q <= S_FETCH;
      line_valid_q <= 1'b0;
      line_err_q <= 1'b0;
      line_base_q <= 32'd0;
      line_data_q <= 128'd0;
      imem_pending_q <= 1'b0;
      dec_active_q <= 1'b0;
      dec_start_q <= 1'b0;
      dec <= '0;
      insn_buf_q <= 120'd0;
      insn_len_q <= 4'd0;
      insn_start_q <= RESET_EIP;
      step_q <= 3'd0;
      mem_data_q <= 32'd0;
      pend_sp_q <= 1'b0;
      pend_sp_val_q <= 32'd0;
      pend_sp_w_q <= WIDTH_16;
      pop_dest_off_q <= 32'd0;
      op_tmp_q <= 32'd0;
      cmpx_lo_q <= 32'd0;
      lds_val_q <= 32'd0;
      lds_reg_q <= 3'd0;
      lds_pend_q <= 1'b0;
      gdtr_base_q <= 32'd0;
      gdtr_limit_q <= 32'h0000_FFFF;
      idtr_base_q <= 32'd0;
      idtr_limit_q <= 32'h0000_03FF;
      desc_sel_q <= 16'd0;
      desc_dst_q <= 3'd0;
      desc_kind_q <= DK_DATA;
      desc_off_q <= 32'd0;
      desc_lo_q <= 32'd0;
      seg_pop_pend_q <= 1'b0;
      intr_vec_q <= 16'd0;
      intr_cs_sel_q <= 16'd0;
      intr_sw_q <= 1'b0;
      intr_trap_q <= 1'b0;
      intr_ecode_q <= 1'b0;
      intr_errval_q <= 32'd0;
      intr_cnt_q <= 2'd0;
      df_halt_q <= 1'b0;
      intr_ret_q <= 32'd0;
      intr_esp_q <= 32'd0;
      intr_eflags_q <= 32'd0;
      intr_d0_q <= 32'd0;
      intr_gate_off_q <= 32'd0;
      intr_gdt_addr_q <= 32'd0;
      intr_cs_base_q <= 32'd0;
      intr_cs_limit_q <= 32'd0;
      intr_off_q <= 32'd0;
      intr_cs_acc_q <= 8'd0;
      iret_eip_q <= 32'd0;
      iret_efl_q <= 32'd0;
      iret_cs_q <= 16'd0;
      cpl_q <= 2'd0;
      intr_ext_q <= 1'b0;
      intr_derived_q <= 1'b0;
      exc_derived_q <= 1'b0;
      intr_ph_q <= 4'd0;
      intr_new_cpl_q <= 2'd0;
      intr_esp0_q <= 32'd0;
      intr_ss0_q <= 16'd0;
      intr_ss0_base_q <= 32'd0;
      intr_ss0_limit_q <= 32'd0;
      intr_ss0_acc_q <= 8'd0;
      intr_frame_base_q <= 32'd0;
      intr_frame_top_q <= 32'd0;
      intr_slot_q <= 3'd0;
      intr_nslots_q <= 3'd0;
      sys_base_q <= 32'd0;
      sys_limit_q <= 32'd0;
      sys_acc_q <= 8'd0;
      iret_ph_q <= 4'd0;
      iret_esp_q <= 32'd0;
      iret_ss_q <= 16'd0;
      iret_cs_base_q <= 32'd0;
      iret_cs_limit_q <= 32'd0;
      iret_cs_acc_q <= 8'd0;
      iret_outer_q <= 1'b0;
      shadow_q <= 1'b0;
      int_ack_q <= 1'b0;
      popf_if_rise_q <= 1'b0;
      sti_if_rise_q <= 1'b0;
      far_base_q <= 32'd0;
      far_limit_q <= 32'd0;
      far_acc_q <= 8'd0;
      far_db_q <= 1'b0;
      far_phase_q <= 2'd0;
      mem_start_q <= 1'b0;
      mem_write_req_q <= 1'b0;
      mem_width_req_q <= WIDTH_8;
      mem_addr_req_q <= 32'd0;
      mem_wdata_req_q <= 32'd0;
      mem_wdata_hi_req_q <= 32'd0;
      trace_eip_q <= 32'd0;
      trace_halt_q <= 1'b0;
      trace_sleep_q <= 1'b0;
      trace_rep_q <= 1'b0;
      trace_iter_last_q <= 1'b0;
      trace_continue_q <= 1'b0;
      io_write_q <= 1'b0;
      io_addr_q <= 16'd0;
      io_size_q <= 2'd0;
      io_wdata_q <= 32'd0;
      io_accepted_q <= 1'b0;
      exc_vec_q <= 8'd0;
      exc_err_q <= 32'd0;
      exc_has_err_q <= 1'b0;
      exc_saved_eip_q <= 32'd0;
      mmu_f_req_q <= 1'b0;
      mmu_f_la_q <= 32'd0;
      mmu_prb_req_q <= 1'b0;
      mmu_prb_la_q <= 32'd0;
      mmu_prb_nb_q <= 3'd0;
      mmu_abort_q <= 1'b0;
      commit_skip_trace_q <= 1'b0;
      tlb_flush_all_q <= 1'b0;
      tlb_invlpg_q <= 1'b0;
      tlb_invlpg_vpn_q <= 20'd0;
    end else begin
      dec_start_q <= 1'b0;
      mem_start_q <= 1'b0;
      int_ack_q <= 1'b0;
      mmu_abort_q <= 1'b0;
      tlb_flush_all_q <= 1'b0;
      tlb_invlpg_q <= 1'b0;
      // Free-running architectural timestamp counter: one increment per clock.
      tsc_q <= tsc_q + 64'd1;

      if (mmu_f_pf) begin
        // #PF on an instruction fetch line: saved EIP is the instruction
        // start, CR2 is the 16-byte line base supplied by the MMU.
        restore_snap_f();
        cr2_q <= mmu_f_cr2;
        mmu_f_req_q <= 1'b0;
        raise_exc_f(EXC_PF, {27'd0, mmu_f_err}, 1'b1, insn_start_q);
      end else if (mmu_pf && (state_q == S_INTR)) begin
        // S1 delivery-failure policy (plan 5.4): a page fault raised while
        // reading IDT/TSS/GDT or while staging the exception frame follows
        // the existing delivery-failure upgrade: software INT -> #GP(ext),
        // hardware exception/IRQ -> #DF(0) with the original saved EIP, and
        // #DF itself failing -> halt. CR2 records the delivery fault address.
        cr2_q <= mmu_pf_cr2;
        intr_deliver_fail_f();
      end else if (mmu_pf) begin
        // ------------------------------------------------------------------
        // Precise #PF (data path, fetch line, or INS probe): roll back every
        // uncommitted architectural update, discard buffered writes in the
        // MMU (abort pulse), latch CR2 and raise #PF(14) with error code.
        // The handler is delivered through S_INTR; delivery-time faults take
        // their own upgrade path (raise_exc_f -> #DF / halt).
        // ------------------------------------------------------------------
        restore_snap_f();
        cr2_q <= mmu_pf_cr2;
        mmu_f_req_q <= 1'b0;
        mmu_prb_req_q <= 1'b0;
        raise_exc_f(EXC_PF, {27'd0, mmu_pf_err}, 1'b1, insn_start_q);
      end else begin
      case (state_q)
        // ------------------------------------------------------------------
        S_FETCH: begin
          if (!dec_active_q) begin
            if (!dec_start_q) begin
              // Instruction boundary (no fetch/decoder activity in flight).
              // Sample external maskable IRQ only in protected mode with
              // IF=1, shadow clear, irq_i asserted and a valid vector.
              if (cr0_q[0] && eflags_q[FLAG_IF_BIT] && !shadow_q &&
                  irq_i && int_vec_valid_i) begin
                // Accept: latch vector, pulse ack once, enter S_INTR with the
                // same delivery path as software/exceptions. Return EIP is the
                // current pc_q (next not-yet-executed instruction). No commit
                // trace and no exception event are produced for the IRQ itself.
                line_valid_q <= 1'b0;
                exc_saved_eip_q <= pc_q;
                intr_vec_q <= {8'd0, int_vec_i};
                intr_ret_q <= pc_q;
                intr_sw_q <= 1'b0;
                intr_ext_q <= 1'b1;
                intr_derived_q <= 1'b0;
                intr_ecode_q <= 1'b0;
                intr_errval_q <= 32'd0;
                intr_cnt_q <= 2'd0;
                intr_ph_q <= 4'd0;
                df_halt_q <= 1'b0;
                shadow_q <= 1'b0;
                int_ack_q <= 1'b1;
                step_q <= 3'd0;
                state_q <= S_INTR;
              end else begin
                // Normal fetch start; a pending shadow suppress flag covers
                // exactly this boundary and is consumed here.
                take_snap_f();
                shadow_q <= 1'b0;
                // IRQ acceptance above wins even if decoding has completed.
                // Resume a partial packet (e.g. a line split) without replay.
                dec_active_q <= 1'b1;
                insn_start_q <= pc_q;
                if (pipe_take_c) begin
                  pc_q <= pipe_pc_q;
                  insn_buf_q <= pipe_buf_q;
                  insn_len_q <= pipe_len_q;
                end else begin
                  dec_start_q <= 1'b1;
                  insn_buf_q <= 120'd0;
                  insn_len_q <= 4'd0;
                end
              end
            end
          end else if (dec_start_q) begin
            // Starting the decoder discards stale requests from a flushed packet.
          end else if (dec_done || pipe_done_q) begin
            dec <= decoded_c;
            step_q <= 3'd0;
            state_q <= S_EXEC;
          end else begin
            // Consume one instruction byte when the decoder asks and the
            // previous byte has been delivered.
            if (dec_byte_req && (insn_len_q >= 4'd15)) begin
              raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
            end else if (dec_byte_req && !fetch_pm_ok_c) begin
              raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
            end else if (dec_byte_req && line_hit) begin
              if (line_err_q) begin
                raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
              end else begin
                insn_buf_q <= insn_buf_q | ({112'd0, fetch_byte} << (8 * insn_len_q));
                insn_len_q <= insn_len_q + 4'd1;
                pc_q <= fetch_next_c;
              end
            end
            // Instruction line fill through the paging MMU (S1: every
            // instruction line is translated; the MMU owns imem_req_o).
            if (mmu_f_req_q) begin
              if (mmu_f_done) begin
                mmu_f_req_q <= 1'b0;
                if (mmu_f_mc) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else if (!mmu_f_pf) begin
                  line_valid_q <= 1'b1;
                  line_err_q <= mmu_f_line_err;
                  line_base_q <= {mmu_f_la_q[31:4], 4'b0000};
                  line_data_q <= mmu_f_line_data;
                end
              end
            end else if (dec_byte_req && !line_hit && fetch_pm_ok_c &&
                         (insn_len_q < 4'd15)) begin
              mmu_f_req_q <= 1'b1;
              mmu_f_la_q <= {fetch_pc_c[31:4], 4'b0000};
            end
          end
        end

        // ------------------------------------------------------------------
        S_EXEC: begin
          // r = read stack helper address
          case (dec.op)
            OP_NOP: finish_insn_f();

            OP_CLC: begin eflags_q[FLAG_CF_BIT] <= 1'b0; finish_insn_f(); end
            OP_STC: begin eflags_q[FLAG_CF_BIT] <= 1'b1; finish_insn_f(); end
            OP_CMC: begin eflags_q[FLAG_CF_BIT] <= ~eflags_q[FLAG_CF_BIT]; finish_insn_f(); end
            OP_CLD: begin eflags_q[FLAG_DF_BIT] <= 1'b0; finish_insn_f(); end
            OP_STD: begin eflags_q[FLAG_DF_BIT] <= 1'b1; finish_insn_f(); end
            // CLI/STI only touch IF here (allowed in real mode, and in ring 0
            // or when CPL <= IOPL). The interrupt shadow after a committed
            // STI is armed in S_TRACE; see the S4a classification comment
            // there (legacy STI arms it even when IF was already 1).
            OP_CLI: begin
              if (cr0_q[0] && (cpl_q > eflags_q[13:12]))
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              else begin
                eflags_q[FLAG_IF_BIT] <= 1'b0;
                finish_insn_f();
              end
            end
            OP_STI: begin
              if (cr0_q[0] && (cpl_q > eflags_q[13:12]))
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              else begin
                sti_if_rise_q <= !eflags_q[FLAG_IF_BIT];
                eflags_q[FLAG_IF_BIT] <= 1'b1;
                finish_insn_f();
              end
            end

            OP_ALU_RM_REG, OP_ALU_REG_RM, OP_ALU_RM_IMM, OP_ALU_ACC_IMM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                apply_flags_f();
                if (dec.alu_sel[2:0] == 3'd7) begin
                  // CMP: flags only.
                  finish_insn_f();
                end else begin
                  case (dec.op)
                    OP_ALU_RM_REG, OP_ALU_RM_IMM: begin
                      if (dec.is_mem) begin
                        mem_ea_f(1'b1, dec.width, ea_off_c, alu_res, 1'b1);
                      end else begin
                        write_gpr_f({1'b0, dec.rm_f}, alu_res, dec.width);
                        finish_insn_f();
                      end
                    end
                    OP_ALU_REG_RM: begin
                      write_gpr_f({1'b0, dec.reg_f}, alu_res, dec.width);
                      finish_insn_f();
                    end
                    default: begin // OP_ALU_ACC_IMM
                      write_gpr_f(REG_EAX, alu_res, dec.width);
                      finish_insn_f();
                    end
                  endcase
                end
              end
            end

            OP_TEST_RM_REG, OP_TEST_RM_IMM, OP_TEST_ACC_IMM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                apply_flags_f();
                finish_insn_f();
              end
            end

            OP_MOV_RM_REG: begin
              if (dec.is_mem) begin
                mem_ea_f(1'b1, dec.width, ea_off_c, reg_val_c, 1'b1);
              end else begin
                write_gpr_f({1'b0, dec.rm_f}, reg_val_c, dec.width);
                finish_insn_f();
              end
            end

            OP_MOV_REG_RM: begin
              if (dec.is_mem) begin
                if (step_q == 3'd0) begin
                  mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
                end else begin
                  write_gpr_f({1'b0, dec.reg_f}, mem_data_q, dec.width);
                  finish_insn_f();
                end
              end else begin
                write_gpr_f({1'b0, dec.reg_f}, rm_val_c, dec.width);
                finish_insn_f();
              end
            end

            // CMOVcc: the condition is sampled from the unchanged flags of
            // the previous instruction. A memory source is always read so
            // that a not-present page faults even when the condition is false
            // (allowed by the architecture); a false condition only skips the
            // destination write.
            OP_CMOVCC: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                logic [31:0] src;
                src = dec.is_mem ? mem_data_q : rm_val_c;
                if (cond_true_f(dec.alu_sel[3:0], eflags_q)) begin
                  write_gpr_f({1'b0, dec.reg_f}, src, dec.width);
                end
                finish_insn_f();
              end
            end

            OP_MOV_RM_IMM: begin
              if (dec.is_mem) begin
                mem_ea_f(1'b1, dec.width, ea_off_c, dec.imm & width_mask_f(dec.width), 1'b1);
              end else begin
                write_gpr_f({1'b0, dec.rm_f}, dec.imm, dec.width);
                finish_insn_f();
              end
            end

            OP_MOV_REG_IMM: begin
              write_gpr_f({1'b0, dec.reg_f}, dec.imm, dec.width);
              finish_insn_f();
            end

            OP_MOV_RM_SREG: begin
              if (dec.is_mem) begin
                mem_ea_f(1'b1, WIDTH_16, ea_off_c, {16'd0, seg_sel_q[seg_idx_c]}, 1'b1);
              end else begin
                // Hotfix D1: register destination follows effective operand
                // size: r32 zero-extends the selector, r16 preserves the high half.
                write_gpr_f({1'b0, dec.rm_f}, {16'd0, seg_sel_q[seg_idx_c]}, dec.width);
                finish_insn_f();
              end
            end

            OP_MOV_SREG_RM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, WIDTH_16, ea_off_c, 32'd0, 1'b0);
              end else if (!cr0_q[0]) begin
                seg_sel_q[seg_idx_c] <= rm_val_c[15:0];
                seg_base_q[seg_idx_c] <= {12'd0, rm_val_c[15:0], 4'b0000};
                finish_insn_f();
              end else if (seg_idx_c == 3'd1) begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end else begin
                desc_sel_q <= rm_val_c[15:0];
                desc_dst_q <= seg_idx_c;
                desc_kind_q <= (seg_idx_c == 3'd2) ? DK_SS : DK_DATA;
                desc_off_q <= 32'd0;
                seg_pop_pend_q <= 1'b0;
                step_q <= 3'd0;
                state_q <= S_DESC;
              end
            end

            OP_LEA: begin
              write_gpr_f({1'b0, dec.reg_f}, ea_off_c, dec.width);
              finish_insn_f();
            end

            // XLAT: AL <- DS:[(E)BX + unsigned AL], honoring address size and
            // a DS segment override. The offset wraps at 16 bits when addr16.
            OP_XLAT: begin
              if (step_q == 3'd0) begin
                logic [31:0] xoff;
                if (dec.addr32) xoff = gpr_q[3] + {24'd0, gpr_q[0][7:0]};
                else            xoff = {16'd0, (gpr_q[3][15:0] + {8'd0, gpr_q[0][7:0]})};
                mem_seg_f(1'b0, WIDTH_8, dec.seg, xoff, 32'd0, 1'b0);
              end else begin
                write_gpr_f(REG_EAX, mem_data_q, WIDTH_8);
                finish_insn_f();
              end
            end

            // CPUID (0F A2). Leaf 0: max basic leaf = 1 and vendor string
            // "Xianli32RTL " in EBX:EDX:ECX. Leaf 1 and every other leaf
            // (including unsupported extended leaves): family 6 model 1
            // stepping 1, EBX=0, ECX=0, EDX = CMOV (bit 15) | CX8 (bit 8).
            // No FPU/MMX/SSE/PAE/TSC/MSR/APIC/etc. is advertised. Flags are
            // never modified. 66 is ignored (operand size is always 32).
            OP_CPUID: begin
              if (gpr_q[0] == 32'd0) begin
                write_gpr_f(REG_EAX, 32'd1, WIDTH_32);
                write_gpr_f(REG_EBX, 32'h6E61_6958, WIDTH_32); // "Xian"
                write_gpr_f(REG_EDX, 32'h3233_696C, WIDTH_32); // "li32"
                write_gpr_f(REG_ECX, 32'h204C_5452, WIDTH_32); // "RTL "
              end else begin
                write_gpr_f(REG_EAX, 32'h0000_0611, WIDTH_32);
                write_gpr_f(REG_EBX, 32'd0, WIDTH_32);
                write_gpr_f(REG_ECX, 32'd0, WIDTH_32);
                write_gpr_f(REG_EDX, 32'h0000_8100, WIDTH_32);
              end
              finish_insn_f();
            end

            // XADD r/m, r (0F C0/C1): temp = dest; dest = dest + src;
            // src = temp. Flags are the ADD flags. Memory destination is a
            // single read then single write; the source GPR and flags commit
            // only after the write completes.
            OP_XADD: begin
              if (dec.is_mem) begin
                if (step_q == 3'd0) begin
                  mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
                end else begin
                  op_tmp_q <= mem_data_q;
                  mem_ea_f(1'b1, dec.width, ea_off_c, alu_res, 1'b1);
                end
              end else begin
                logic [31:0] old_dest;
                old_dest = rm_val_c;
                apply_flags_f();
                write_gpr_f({1'b0, dec.reg_f}, old_dest, dec.width);
                write_gpr_f({1'b0, dec.rm_f}, alu_res, dec.width);
                finish_insn_f();
              end
            end

            // CMPXCHG r/m, r (0F B0/B1): compare accumulator with dest.
            // Equal: ZF=1, dest = src. Not equal: ZF=0, accumulator = dest.
            // CF/PF/AF/SF/OF come from accumulator - dest. The memory form
            // reads then, only when equal, performs one write of src; when
            // unequal the memory operand is left untouched and the
            // accumulator is loaded after the read completes.
            OP_CMPXCHG: begin
              if (dec.is_mem) begin
                if (step_q == 3'd0) begin
                  mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
                end else if ((acc_val_c & width_mask_f(dec.width)) ==
                             (mem_data_q & width_mask_f(dec.width))) begin
                  mem_ea_f(1'b1, dec.width, ea_off_c, reg_val_c, 1'b1);
                end else begin
                  apply_flags_f();
                  write_gpr_f(REG_EAX, mem_data_q, dec.width);
                  finish_insn_f();
                end
              end else begin
                apply_flags_f();
                if ((acc_val_c & width_mask_f(dec.width)) ==
                    (rm_val_c & width_mask_f(dec.width))) begin
                  write_gpr_f({1'b0, dec.rm_f}, reg_val_c, dec.width);
                end else begin
                  write_gpr_f(REG_EAX, rm_val_c, dec.width);
                end
                finish_insn_f();
              end
            end

            // CMPXCHG8B m64 (0F C7 /1): two 32-bit reads, then either one
            // single-transaction atomic 64-bit write of ECX:EBX (equal) or
            // EDX:EAX = m64 (not equal, ZF=0). Only ZF is modified. The m64
            // must have an 8-byte-aligned linear address that does not wrap
            // past 4 GiB; otherwise #GP(0) is raised before any bus access.
            // On equal, ZF is set only after the atomic write succeeds; a
            // bus error raises #MC with both dwords, ZF and all GPRs unchanged.
            OP_CMPXCHG8B: begin
              logic [31:0] cmp8_lin;
              cmp8_lin = seg_base_q[dec.seg] + ea_off_c;
              if (step_q == 3'd0) begin
                if ((cmp8_lin[2:0] != 3'b000) || (cmp8_lin[31:3] == 29'h1FFF_FFFF)) begin
                  raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else if (cr0_q[31] && (cmp8_lin[11:0] == 12'hFF8)) begin
                  // S1: PG=1 atomic 8-byte operand must not cross a 4 KiB page.
                  raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else begin
                  mem_ea_f(1'b0, WIDTH_32, ea_off_c, 32'd0, 1'b0);
                end
              end else if (step_q == 3'd1) begin
                cmpx_lo_q <= mem_data_q;
                mem_ea_f(1'b0, WIDTH_32, addr_inc_f(ea_off_c, 32'd4, dec.addr32), 32'd0, 1'b0);
              end else if ((gpr_q[0] == cmpx_lo_q) && (gpr_q[2] == mem_data_q)) begin
                mem_atomic64_write_f(ea_off_c, gpr_q[3], gpr_q[1]);
              end else begin
                eflags_q[FLAG_ZF_BIT] <= 1'b0;
                write_gpr_f(REG_EAX, cmpx_lo_q, WIDTH_32);
                write_gpr_f(REG_EDX, mem_data_q, WIDTH_32);
                finish_insn_f();
              end
            end

            // LSS/LFS/LGS r, m16:16/32 (0F B2/B4/B5): read low half, read
            // high half (selector), validate descriptor in S_DESC, then
            // commit segment and destination register together. No partial
            // commit occurs on any fault.
            OP_LSS, OP_LFS, OP_LGS: begin
              if (step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else if (step_q == 3'd1) begin
                lds_val_q <= mem_data_q;
                mem_ea_f(1'b0, dec.width, addr_inc_f(ea_off_c, {29'd0, nbytes_f(dec.width)}, dec.addr32), 32'd0, 1'b0);
              end else begin
                lds_reg_q <= dec.reg_f;
                lds_pend_q <= 1'b1;
                desc_sel_q <= mem_data_q[15:0];
                desc_dst_q <= (dec.op == OP_LSS) ? 3'd2 : ((dec.op == OP_LFS) ? 3'd4 : 3'd5);
                desc_kind_q <= (dec.op == OP_LSS) ? DK_SS : DK_DATA;
                desc_off_q <= 32'd0;
                seg_pop_pend_q <= 1'b0;
                step_q <= 3'd0;
                state_q <= S_DESC;
              end
            end

            // INS/OUTS (6C-6F) with optional REP/REPNE count in (E)CX and
            // address size from 67. Port is always DX. I/O privilege matches
            // existing IN/OUT (always allowed at the core's ring-0-only model).
            OP_IO_STRING: begin
              if (cr0_q[0] && ((cpl_q > eflags_q[13:12]) ||
                               ((cpl_q != 2'd0) && (eflags_q[13:12] != 2'd3)))) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if ((step_q == 3'd0) && (dec.rep || dec.repne) && (str_count_c == 32'd0)) begin
                finish_rep_f(1'b0, 1'b0, pc_q, 1'b0);
              end else if (dec.alu_sel[0] == 1'b0) begin
                if (step_q == 3'd0) begin
                  if (cr0_q[0] && !seg_xlate_ok_f(3'd0, str_di_off_c, nbytes_f(dec.width), 1'b1)) begin
                    raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                  end else begin
                    // S1: validate the destination write permission for this
                    // iteration (both pages if it crosses a 4 KiB boundary)
                    // BEFORE the port read handshake. A #PF here leaves the
                    // port untouched and the iteration uncommitted.
                    mmu_prb_req_q <= 1'b1;
                    mmu_prb_la_q  <= seg_base_q[0] + str_di_off_c;
                    mmu_prb_nb_q  <= (dec.width == WIDTH_8) ? 3'd1 :
                                     ((dec.width == WIDTH_16) ? 3'd2 : 3'd4);
                    state_q <= S_PRB;
                  end
                end else begin
                  string_advance_f();
                  string_commit_f(1'b1);
                end
              end else begin
                if (step_q == 3'd0) begin
                  mem_ea_f(1'b0, dec.width, str_si_off_c, 32'd0, 1'b0);
                end else begin
                  io_write_q   <= 1'b1;
                  io_addr_q    <= gpr_q[2][15:0];
                  io_size_q    <= (dec.width == WIDTH_8) ? 2'd0 : ((dec.width == WIDTH_16) ? 2'd1 : 2'd2);
                  io_wdata_q   <= mem_data_q;
                  io_accepted_q <= 1'b0;
                  state_q <= S_IO;
                end
              end
            end

            OP_XCHG_REG: begin
              logic [31:0] tmp;
              tmp = read_gpr_f(REG_EAX, dec.width);
              write_gpr_f(REG_EAX, read_gpr_f({1'b0, dec.reg_f}, dec.width), dec.width);
              write_gpr_f({1'b0, dec.reg_f}, tmp, dec.width);
              finish_insn_f();
            end

            OP_XCHG_RM_REG: begin
              if (dec.is_mem) begin
                if (step_q == 3'd0) begin
                  mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
                end else begin
                  mem_ea_f(1'b1, dec.width, ea_off_c, reg_val_c, 1'b1);
                end
              end else begin
                logic [31:0] tmp;
                tmp = rm_val_c;
                write_gpr_f({1'b0, dec.rm_f}, reg_val_c, dec.width);
                write_gpr_f({1'b0, dec.reg_f}, tmp, dec.width);
                finish_insn_f();
              end
            end

            OP_UNARY_REG: begin
              write_gpr_f({1'b0, dec.reg_f}, alu_res, dec.width);
              if (dec.alu_sel[1:0] != 2'd2) apply_flags_f();
              finish_insn_f();
            end

            OP_UNARY_RM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                if (dec.alu_sel[1:0] != 2'd2) apply_flags_f();
                if (dec.is_mem) begin
                  mem_ea_f(1'b1, dec.width, ea_off_c, alu_res, 1'b1);
                end else begin
                  write_gpr_f({1'b0, dec.rm_f}, alu_res, dec.width);
                  finish_insn_f();
                end
              end
            end

            // PUSHA/PUSHAD: push EAX,ECX,EDX,EBX,original ESP,EBP,ESI,EDI
            // on eight consecutive bus writes. ESP commits only after the
            // last write succeeds; a fault on a later write leaves ESP and
            // the GPRs unchanged, with the already-written stack slots as
            // memory side effects (exact restart is not provided here).
            OP_PUSHA: begin
              logic [31:0] orig;
              logic [31:0] step_bytes;
              logic [31:0] slot_esp;
              logic [31:0] data;
              orig = (step_q == 3'd0) ? gpr_q[4] : temps_q[1];
              if (step_q == 3'd0) temps_q[1] <= gpr_q[4];
              step_bytes = {29'd0, nbytes_f(dec.width)} * ({29'd0, step_q} + 32'd1);
              slot_esp = addr_inc_f(orig, 32'd0 - step_bytes, dec.width == WIDTH_32);
              case (step_q)
                3'd0: data = read_gpr_f(REG_EAX, dec.width);
                3'd1: data = read_gpr_f(REG_ECX, dec.width);
                3'd2: data = read_gpr_f(REG_EDX, dec.width);
                3'd3: data = read_gpr_f(REG_EBX, dec.width);
                3'd4: data = read_gpr_f(REG_ESP, dec.width);
                3'd5: data = read_gpr_f(REG_EBP, dec.width);
                3'd6: data = read_gpr_f(REG_ESI, dec.width);
                default: data = read_gpr_f(REG_EDI, dec.width);
              endcase
              mem_ss_f(1'b1, dec.width, stack_off_f(slot_esp, dec.width), data, 1'b1);
            end

            // POPA/POPAD: read EDI,ESI,EBP,(skip ESP slot),EBX,EDX,ECX,EAX.
            // The skipped ESP slot is still read; the final ESP is the
            // original value plus 8 operand-size words, not the popped slot.
            // GPRs written by earlier completed pops remain if a later read
            // faults; the final EAX/ESP pair commits only with the last slot.
            OP_POPA: begin
              logic [31:0] orig;
              logic [31:0] step_bytes;
              logic [31:0] slot_esp;
              orig = (step_q == 3'd0) ? gpr_q[4] : temps_q[1];
              if (step_q == 3'd0) temps_q[1] <= gpr_q[4];
              step_bytes = {29'd0, nbytes_f(dec.width)} * {29'd0, step_q};
              slot_esp = addr_inc_f(orig, step_bytes, dec.width == WIDTH_32);
              mem_ss_f(1'b0, dec.width, stack_off_f(slot_esp, dec.width), 32'd0, 1'b0);
            end

            // LEAVE: ESP <- EBP + operand size (16-bit updates SP only);
            // EBP <- SS:[EBP] (16-bit updates BP only). The EBP value used for
            // the ESP update is the value before the load.
            OP_LEAVE: begin
              mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[5], dec.width), 32'd0, 1'b0);
            end

            // ENTER imm16, imm8 (microcoded). Phase numbers in step_q:
            // 0 initial push EBP; 1 after initial push (decision); 2 after
            // each inner-frame read (push copy); 3 after each inner push;
            // 4 final Push(FrameTemp) issued; 5 after final push (commit).
            OP_ENTER: begin
              logic [31:0] level;
              logic [2:0]  nb;
              logic [31:0] nsp;
              logic [31:0] ptr;
              logic [31:0] frame;
              logic [31:0] fin_sp;
              level = {27'd0, dec.imm[20:16]};
              nb = nbytes_f(dec.width);
              case (step_q)
                3'd0: begin
                  temps_q[2] <= gpr_q[5];
                  temps_q[3] <= level;
                  nsp = stack_sub_f(gpr_q[4], nb, dec.width);
                  pend_sp_q <= 1'b1;
                  pend_sp_val_q <= nsp;
                  pend_sp_w_q <= dec.width;
                  mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), gpr_q[5], 1'b1);
                end
                3'd1: begin
                  frame = gpr_q[4];
                  temps_q[4] <= frame;
                  if (level == 32'd0) begin
                    write_gpr_f(REG_EBP, frame, dec.width);
                    fin_sp = stack_sub_alloc_f(gpr_q[4], dec.imm[15:0], dec.width);
                    write_gpr_f(REG_ESP, fin_sp, dec.width);
                    finish_insn_f();
                  end else begin
                    temps_q[3] <= level - 32'd1;
                    temps_q[5] <= temps_q[2];
                    if (level == 32'd1) begin
                      nsp = stack_sub_f(gpr_q[4], nb, dec.width);
                      pend_sp_q <= 1'b1;
                      pend_sp_val_q <= nsp;
                      pend_sp_w_q <= dec.width;
                      step_q <= 3'd4;
                      mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), frame, 1'b1);
                    end else begin
                      ptr = addr_inc_f(temps_q[2], 32'd0 - {29'd0, nb}, dec.width == WIDTH_32);
                      temps_q[5] <= ptr;
                      mem_ss_f(1'b0, dec.width, stack_off_f(ptr, dec.width), 32'd0, 1'b0);
                    end
                  end
                end
                3'd2: begin
                  nsp = stack_sub_f(gpr_q[4], nb, dec.width);
                  pend_sp_q <= 1'b1;
                  pend_sp_val_q <= nsp;
                  pend_sp_w_q <= dec.width;
                  temps_q[3] <= temps_q[3] - 32'd1;
                  mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), mem_data_q, 1'b1);
                end
                3'd3: begin
                  if (temps_q[3] != 32'd0) begin
                    ptr = addr_inc_f(temps_q[5], 32'd0 - {29'd0, nb}, dec.width == WIDTH_32);
                    temps_q[5] <= ptr;
                    // Read completion (S_MEM_RD) increments 1 -> 2.
                    step_q <= 3'd1;
                    mem_ss_f(1'b0, dec.width, stack_off_f(ptr, dec.width), 32'd0, 1'b0);
                  end else begin
                    nsp = stack_sub_f(gpr_q[4], nb, dec.width);
                    pend_sp_q <= 1'b1;
                    pend_sp_val_q <= nsp;
                    pend_sp_w_q <= dec.width;
                    step_q <= 3'd4;
                    mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), temps_q[4], 1'b1);
                  end
                end
                default: begin // phase 5
                  frame = temps_q[4];
                  write_gpr_f(REG_EBP, frame, dec.width);
                  fin_sp = stack_sub_alloc_f(gpr_q[4], dec.imm[15:0], dec.width);
                  write_gpr_f(REG_ESP, fin_sp, dec.width);
                  finish_insn_f();
                end
              endcase
            end

            OP_PUSH_REG, OP_PUSH_IMM, OP_PUSH_SEG, OP_PUSHF, OP_PUSH_RM: begin
              if (dec.op == OP_PUSH_RM && dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                logic [31:0] data;
                logic [31:0] nsp;
                data = 32'd0;
                case (dec.op)
                  OP_PUSH_REG: data = reg_val_c;
                  OP_PUSH_IMM: data = dec.imm;
                  OP_PUSH_SEG: data = {16'd0, seg_sel_q[seg_idx_c]};
                  OP_PUSHF: begin
                    // PM CPL0 exposes IOPL/NT plus IF. Real mode pushes the
                    // zero-extended low 16 bits without IOPL/NT.
                    if (cr0_q[0] && dec.width == WIDTH_32) data = (eflags_q & EFLAGS_PM_MASK) | 32'h0000_0002;
                    else if (cr0_q[0]) data = {16'd0, ((eflags_q[15:0] & 16'h7FD5) | 16'h0002)};
                    else data = {16'd0, ((eflags_q[15:0] & 16'h0FD5) | 16'h0002)};
                  end
                  default: data = rm_val_c;
                endcase
                nsp = stack_sub_f(gpr_q[4], nbytes_f(dec.width), dec.width);
                pend_sp_q <= 1'b1;
                pend_sp_val_q <= nsp;
                pend_sp_w_q <= dec.width;
                mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), data, 1'b1);
              end
            end

            OP_POP_REG, OP_POP_SEG, OP_POPF: begin
              mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[4], dec.width), 32'd0, 1'b0);
            end

            OP_POP_RM: begin
              if (!dec.is_mem) begin
                if (step_q == 3'd0) begin
                  mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[4], dec.width), 32'd0, 1'b0);
                end else begin
                  logic [31:0] old_esp;
                  old_esp = gpr_q[4];
                  write_gpr_f({1'b0, dec.rm_f}, mem_data_q, dec.width);
                  if (dec.rm_f != 3'd4) begin
                    write_gpr_f(REG_ESP, stack_add_f(old_esp, {29'd0, nbytes_f(dec.width)}, dec.width), dec.width);
                  end
                  finish_insn_f();
                end
              end else begin
                if (step_q == 3'd0) begin
                  pop_dest_off_q <= ea_off_c;
                  mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[4], dec.width), 32'd0, 1'b0);
                end else begin
                  logic [31:0] nsp;
                  nsp = stack_add_f(gpr_q[4], {29'd0, nbytes_f(dec.width)}, dec.width);
                  pend_sp_q <= 1'b1;
                  pend_sp_val_q <= nsp;
                  pend_sp_w_q <= dec.width;
                  mem_ea_f(1'b1, dec.width, pop_dest_off_q, mem_data_q, 1'b1);
                end
              end
            end

            OP_CALL_REL: begin
              logic [31:0] nsp;
              nsp = stack_sub_f(gpr_q[4], nbytes_f(dec.width), dec.width);
              pend_sp_q <= 1'b1;
              pend_sp_val_q <= nsp;
              pend_sp_w_q <= dec.width;
              mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), pc_q, 1'b1);
            end

            // Near indirect CALL (FF /2): read the target if memory, save it
            // in temps_q[1], push the return EIP, then branch in S_MEM_WR.
            OP_CALL_RM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                logic [31:0] target;
                logic [31:0] nsp;
                target = dec.is_mem ? mem_data_q : rm_val_c;
                if (dec.width != WIDTH_32) target = {16'd0, target[15:0]};
                temps_q[1] <= target;
                nsp = stack_sub_f(gpr_q[4], nbytes_f(dec.width), dec.width);
                pend_sp_q <= 1'b1;
                pend_sp_val_q <= nsp;
                pend_sp_w_q <= dec.width;
                mem_ss_f(1'b1, dec.width, stack_off_f(nsp, dec.width), pc_q, 1'b1);
              end
            end

            OP_RET, OP_RET_IMM: begin
              mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[4], dec.width), 32'd0, 1'b0);
            end

            OP_JMP_REL: begin
              pc_q <= rel_target_f(pc_q, dec.imm, dec.width);
              finish_insn_f();
            end

            // Near indirect JMP (FF /4). A 16-bit operand loads only IP, so
            // the upper EIP bits are cleared; a 32-bit operand loads all EIP.
            // No memory slot is needed here because pc_q is written only on
            // the second execution cycle after the read has completed.
            OP_JMP_RM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                logic [31:0] target;
                target = dec.is_mem ? mem_data_q : rm_val_c;
                if (dec.width != WIDTH_32) target = {16'd0, target[15:0]};
                pc_q <= target;
                finish_insn_f();
              end
            end

            OP_JMP_FAR: begin
              // Far jump: for o32, dec.imm is the offset and dec.imm2[15:0]
              // the selector. For o16 the 4 immediate bytes are packed into
              // dec.imm as {selector[15:0], offset[15:0]} (imm2 is zero).
              // Real mode reloads the base directly; protected mode loads
              // the CS cache from the GDT.
              logic [15:0] jmp_sel;
              logic [31:0] jmp_off;
              jmp_sel = (dec.width == WIDTH_32) ? dec.imm2[15:0] : dec.imm[31:16];
              jmp_off = (dec.width == WIDTH_32) ? dec.imm : {16'd0, dec.imm[15:0]};
              if (!cr0_q[0]) begin
                seg_sel_q[1] <= jmp_sel;
                seg_base_q[1] <= {12'd0, jmp_sel, 4'b0000};
                pc_q <= jmp_off;
                code32_q <= 1'b0;
                finish_insn_f();
              end else begin
                desc_sel_q <= jmp_sel;
                desc_dst_q <= 3'd1;
                desc_kind_q <= DK_CS_JMP;
                desc_off_q <= jmp_off;
                step_q <= 3'd0;
                state_q <= S_DESC;
              end
            end

            OP_CALL_FAR: begin
              // Far CALL ptr16:32 / (o16) ptr16:16. Real mode pushes the
              // frame and switches base directly; PM resolves the target GDT
              // code descriptor first, then pushes CS and EIP in S_MEM_WR.
              // o32: offset in dec.imm, selector in dec.imm2[15:0].
              // o16: the 4 immediate bytes are {selector, offset} in dec.imm.
              logic [15:0] call_sel;
              logic [31:0] call_off;
              call_sel = (dec.width == WIDTH_32) ? dec.imm2[15:0] : dec.imm[31:16];
              call_off = (dec.width == WIDTH_32) ? dec.imm : {16'd0, dec.imm[15:0]};
              desc_sel_q <= call_sel;
              desc_dst_q <= 3'd1;
              desc_kind_q <= DK_CS_CALL;
              desc_off_q <= call_off;
              if (!cr0_q[0]) begin
                far_base_q <= {12'd0, call_sel, 4'b0000};
                far_limit_q <= 32'h0000_FFFF;
                far_acc_q <= 8'h9B;
                far_db_q <= 1'b0;
                far_call_launch_f();
              end else begin
                step_q <= 3'd0;
                state_q <= S_DESC;
              end
            end

            OP_RETF, OP_RETF_IMM: begin
              // Far return microcode: pop EIP then CS from the current stack.
              // Real mode restores CS base directly; PM validates the new CS
              // descriptor in S_DESC before committing ESP/CS/EIP.
              if (step_q == 3'd0) begin
                mem_ss_f(1'b0, dec.width, stack_off_f(gpr_q[4], dec.width), 32'd0, 1'b0);
              end else if (step_q == 3'd1) begin
                logic [31:0] old_esp, nslot;
                old_esp = gpr_q[4];
                nslot = {29'd0, nbytes_f(dec.width)};
                iret_eip_q <= (dec.width == WIDTH_32) ? mem_data_q : {16'd0, mem_data_q[15:0]};
                mem_ss_f(1'b0, dec.width, stack_off_f(stack_add_f(old_esp, nslot, dec.width), dec.width), 32'd0, 1'b0);
              end else if (step_q == 3'd2) begin
                if (!cr0_q[0]) begin
                  logic [15:0] new_cs;
                  logic [31:0] nslot, addend, nesp, neip;
                  new_cs = mem_data_q[15:0];
                  nslot = {29'd0, nbytes_f(dec.width)};
                  addend = nslot + nslot;
                  if (dec.op == OP_RETF_IMM) addend = addend + {16'd0, dec.imm[15:0]};
                  nesp = stack_add_f(gpr_q[4], addend, dec.width);
                  neip = (dec.width == WIDTH_32) ? iret_eip_q : {16'd0, iret_eip_q[15:0]};
                  seg_sel_q[1] <= new_cs;
                  seg_base_q[1] <= {12'd0, new_cs, 4'b0000};
                  seg_limit_q[1] <= 32'h0000_FFFF;
                  seg_acc_q[1] <= 8'h9B;
                  seg_valid_q[1] <= 1'b1;
                  code32_q <= 1'b0;
                  pc_q <= neip;
                  write_gpr_f(REG_ESP, nesp, dec.width);
                  finish_insn_f();
                end else begin
                  // Let S_DESC validate the popped selector; ESP, CS and EIP
                  // stay untouched until the descriptor is fully accepted.
                  desc_sel_q <= mem_data_q[15:0];
                  desc_dst_q <= 3'd1;
                  desc_kind_q <= DK_CS_RETF;
                  desc_off_q <= iret_eip_q;
                  step_q <= 3'd0;
                  state_q <= S_DESC;
                end
              end
            end

            OP_JCC_REL: begin
              if (cond_true_f(dec.alu_sel[3:0], eflags_q)) begin
                pc_q <= rel_target_f(pc_q, dec.imm, dec.width);
              end
              finish_insn_f();
            end

            // LOOPNE/LOOPE/LOOP/JECXZ (E0..E3). The count register and its
            // width follow address size; the branch displacement follows
            // operand size via rel_target_f. Flags are not changed.
            OP_LOOP: begin
              logic [31:0] cnt_next;
              logic cnt_nz;
              logic take;
              cnt_next = addr_inc_f(gpr_q[1], 32'hFFFF_FFFF, dec.addr32);
              cnt_nz = dec.addr32 ? (cnt_next != 32'd0) : (cnt_next[15:0] != 16'd0);
              case (dec.alu_sel[1:0])
                2'b00: take = cnt_nz && !eflags_q[FLAG_ZF_BIT];
                2'b01: take = cnt_nz && eflags_q[FLAG_ZF_BIT];
                2'b10: take = cnt_nz;
                default: take = dec.addr32 ? (gpr_q[1] == 32'd0) : (gpr_q[1][15:0] == 16'd0);
              endcase
              if (dec.alu_sel[1:0] != 2'b11) begin
                write_gpr_f(REG_ECX, cnt_next, dec.addr32 ? WIDTH_32 : WIDTH_16);
              end
              if (take) pc_q <= rel_target_f(pc_q, dec.imm, dec.width);
              finish_insn_f();
            end

            OP_CBW_CWDE: begin
              if (dec.width == WIDTH_32) begin
                write_gpr_f(REG_EAX, {{16{gpr_q[0][15]}}, gpr_q[0][15:0]}, WIDTH_32);
              end else begin
                write_gpr_f(REG_EAX, {16'd0, {8{gpr_q[0][7]}}, gpr_q[0][7:0]}, WIDTH_16);
              end
              finish_insn_f();
            end

            OP_CWD_CDQ: begin
              if (dec.width == WIDTH_32) begin
                write_gpr_f(REG_EDX, {32{gpr_q[0][31]}}, WIDTH_32);
              end else begin
                write_gpr_f(REG_EDX, {16'd0, {16{gpr_q[0][15]}}}, WIDTH_16);
              end
              finish_insn_f();
            end

            OP_SAHF: begin
              eflags_q[FLAG_CF_BIT] <= gpr_q[0][8];
              eflags_q[FLAG_PF_BIT] <= gpr_q[0][10];
              eflags_q[FLAG_AF_BIT] <= gpr_q[0][12];
              eflags_q[FLAG_ZF_BIT] <= gpr_q[0][14];
              eflags_q[FLAG_SF_BIT] <= gpr_q[0][15];
              finish_insn_f();
            end

            OP_LAHF: begin
              logic [7:0] ah;
              ah = {eflags_q[FLAG_SF_BIT], eflags_q[FLAG_ZF_BIT], 1'b0, eflags_q[FLAG_AF_BIT],
                    1'b0, eflags_q[FLAG_PF_BIT], 1'b1, eflags_q[FLAG_CF_BIT]};
              write_gpr_f(4'd4, {24'd0, ah}, WIDTH_8);
              finish_insn_f();
            end

            OP_SHIFT_RM: begin
              if (shift_amt_c == 5'd0) begin
                finish_insn_f();
              end else if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                if (dec.alu_sel[2:0] <= 3'd3) begin
                  eflags_q[FLAG_CF_BIT] <= shift_cf_c;
                  if (shift_count1_c) eflags_q[FLAG_OF_BIT] <= shift_of_c;
                end else begin
                  eflags_q[FLAG_CF_BIT] <= shift_cf_c;
                  eflags_q[FLAG_AF_BIT] <= 1'b0;
                  eflags_q[FLAG_PF_BIT] <= ~^shift_res_c[7:0];
                  eflags_q[FLAG_ZF_BIT] <= ((shift_res_c & width_mask_f(dec.width)) == 32'd0);
                  if (dec.width == WIDTH_8)       eflags_q[FLAG_SF_BIT] <= shift_res_c[7];
                  else if (dec.width == WIDTH_16) eflags_q[FLAG_SF_BIT] <= shift_res_c[15];
                  else                            eflags_q[FLAG_SF_BIT] <= shift_res_c[31];
                  eflags_q[FLAG_OF_BIT] <= shift_of_c;
                end
                if (dec.is_mem) begin
                mem_ea_f(1'b1, dec.width, ea_off_c, shift_res_c, 1'b1);
                end else begin
                  write_gpr_f({1'b0, dec.rm_f}, shift_res_c, dec.width);
                  finish_insn_f();
                end
              end
            end

            OP_SHLD_RM_REG, OP_SHRD_RM_REG: begin
              if (shift_amt_c == 5'd0) begin
                finish_insn_f();
              end else if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                eflags_q[FLAG_CF_BIT] <= shldsd_cf_c;
                eflags_q[FLAG_AF_BIT] <= 1'b0;
                eflags_q[FLAG_PF_BIT] <= ~^shldsd_res_c[7:0];
                eflags_q[FLAG_ZF_BIT] <= ((shldsd_res_c & width_mask_f(dec.width)) == 32'd0);
                if (dec.width == WIDTH_16) eflags_q[FLAG_SF_BIT] <= shldsd_res_c[15];
                else                       eflags_q[FLAG_SF_BIT] <= shldsd_res_c[31];
                if (shift_count1_c) eflags_q[FLAG_OF_BIT] <= shldsd_of_c;
                if (dec.is_mem) begin
                  mem_ea_f(1'b1, dec.width, ea_off_c, shldsd_res_c, 1'b1);
                end else begin
                  write_gpr_f({1'b0, dec.rm_f}, shldsd_res_c, dec.width);
                  finish_insn_f();
                end
              end
            end

            OP_MOVZX, OP_MOVSX: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.alu_sel[0] ? WIDTH_16 : WIDTH_8, ea_off_c, 32'd0, 1'b0);
              end else begin
                write_gpr_f({1'b0, dec.reg_f}, (dec.op == OP_MOVZX) ? movzx_val_c : movsx_val_c, dec.width);
                finish_insn_f();
              end
            end

            OP_BSWAP: begin
              write_gpr_f({1'b0, dec.reg_f}, {reg_val_c[7:0], reg_val_c[15:8], reg_val_c[23:16], reg_val_c[31:24]}, WIDTH_32);
              finish_insn_f();
            end

            OP_SETCC: begin
              logic [31:0] sv;
              sv = {31'd0, cond_true_f(dec.alu_sel[3:0], eflags_q)};
              if (dec.is_mem) begin
                mem_ea_f(1'b1, WIDTH_8, ea_off_c, sv, 1'b1);
              end else begin
                write_gpr_f({1'b0, dec.rm_f}, sv, WIDTH_8);
                finish_insn_f();
              end
            end

            OP_BT_RM_REG, OP_BT_RM_IMM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, WIDTH_8, ea_off_c + bt_byte_off_c, 32'd0, 1'b0);
              end else begin
                eflags_q[FLAG_CF_BIT] <= bt_bitval_c;
                if (dec.is_mem) begin
                  if (dec.alu_sel[2:0] != 3'd0) begin
                    mem_ea_f(1'b1, WIDTH_8, ea_off_c + bt_byte_off_c, {24'd0, bt_new_byte_c}, 1'b1);
                  end else begin
                    finish_insn_f();
                  end
                end else begin
                  logic [31:0] bmask;
                  logic [31:0] rmnew;
                  bmask = 32'd1 << bt_bit_c;
                  rmnew = rm_val_c;
                  case (dec.alu_sel[2:0])
                    3'd1: rmnew = rm_val_c | bmask;
                    3'd2: rmnew = rm_val_c & ~bmask;
                    3'd3: rmnew = rm_val_c ^ bmask;
                    default: rmnew = rm_val_c;
                  endcase
                  if (dec.alu_sel[2:0] != 3'd0) write_gpr_f({1'b0, dec.rm_f}, rmnew, dec.width);
                  finish_insn_f();
                end
              end
            end

            OP_BITSCAN: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                eflags_q[FLAG_ZF_BIT] <= bs_zero_c;
                if (!bs_zero_c) write_gpr_f({1'b0, dec.reg_f}, bs_idx_c, dec.width);
                finish_insn_f();
              end
            end

            OP_IMUL_R_RM, OP_IMUL_R_RM_IMM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else begin
                write_gpr_f({1'b0, dec.reg_f}, imul_lo_c, dec.width);
                eflags_q[FLAG_CF_BIT] <= imul_ovf_c;
                eflags_q[FLAG_OF_BIT] <= imul_ovf_c;
                finish_insn_f();
              end
            end

            OP_MUL_RM, OP_IMUL_RM, OP_DIV_RM, OP_IDIV_RM: begin
              if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, dec.width, ea_off_c, 32'd0, 1'b0);
              end else if (dec.op == OP_MUL_RM || dec.op == OP_IMUL_RM) begin
                if (dec.width == WIDTH_8) begin
                  write_gpr_f(REG_EAX, {24'd0, md_lo[7:0]}, WIDTH_8);
                  write_gpr_f(4'd4, {24'd0, md_hi[7:0]}, WIDTH_8);
                end else if (dec.width == WIDTH_16) begin
                  write_gpr_f(REG_EAX, {16'd0, md_lo[15:0]}, WIDTH_16);
                  write_gpr_f(REG_EDX, {16'd0, md_hi[15:0]}, WIDTH_16);
                end else begin
                  write_gpr_f(REG_EAX, md_lo, WIDTH_32);
                  write_gpr_f(REG_EDX, md_hi, WIDTH_32);
                end
                eflags_q[FLAG_CF_BIT] <= md_flags[5];
                eflags_q[FLAG_OF_BIT] <= md_flags[0];
                finish_insn_f();
              end else if (md_err) begin
                raise_exc_f(EXC_DE, 32'd0, 1'b0, insn_start_q);
              end else begin
                if (dec.width == WIDTH_8) begin
                  write_gpr_f(REG_EAX, {24'd0, md_lo[7:0]}, WIDTH_8);
                  write_gpr_f(4'd4, {24'd0, md_hi[7:0]}, WIDTH_8);
                end else if (dec.width == WIDTH_16) begin
                  write_gpr_f(REG_EAX, {16'd0, md_lo[15:0]}, WIDTH_16);
                  write_gpr_f(REG_EDX, {16'd0, md_hi[15:0]}, WIDTH_16);
                end else begin
                  write_gpr_f(REG_EAX, md_lo, WIDTH_32);
                  write_gpr_f(REG_EDX, md_hi, WIDTH_32);
                end
                finish_insn_f();
              end
            end

            OP_STRING: begin
              if (step_q == 3'd0 && (dec.rep || dec.repne) && (str_count_c == 32'd0)) begin
                finish_rep_f(1'b0, 1'b0, pc_q, 1'b0);
              end else begin
                case (dec.alu_sel[2:0])
                  STR_MOVS: begin
                    if (step_q == 3'd0)      mem_ea_f(1'b0, dec.width, str_si_off_c, 32'd0, 1'b0);
                    else if (step_q == 3'd1) mem_es_f(1'b1, dec.width, str_di_off_c, mem_data_q, 1'b1);
                    else begin string_advance_f(); string_commit_f(1'b1); end
                  end
                  STR_CMPS: begin
                    if (step_q == 3'd0) mem_ea_f(1'b0, dec.width, str_si_off_c, 32'd0, 1'b0);
                    else if (step_q == 3'd1) begin
                      temps_q[0] <= mem_data_q;
                      mem_es_f(1'b0, dec.width, str_di_off_c, 32'd0, 1'b0);
                    end else begin
                      apply_flags_f();
                      string_advance_f();
                      string_commit_f(((alu_res & width_mask_f(dec.width)) == 32'd0));
                    end
                  end
                  STR_STOS: begin
                    if (step_q == 3'd0) mem_es_f(1'b1, dec.width, str_di_off_c, acc_val_c, 1'b1);
                    else begin string_advance_f(); string_commit_f(1'b1); end
                  end
                  STR_LODS: begin
                    if (step_q == 3'd0) mem_ea_f(1'b0, dec.width, str_si_off_c, 32'd0, 1'b0);
                    else begin
                      write_gpr_f(REG_EAX, mem_data_q, dec.width);
                      string_advance_f();
                      string_commit_f(1'b1);
                    end
                  end
                  default: begin // STR_SCAS
                    if (step_q == 3'd0) mem_es_f(1'b0, dec.width, str_di_off_c, 32'd0, 1'b0);
                    else begin
                      apply_flags_f();
                      string_advance_f();
                      string_commit_f(((alu_res & width_mask_f(dec.width)) == 32'd0));
                    end
                  end
                endcase
              end
            end

            OP_IN, OP_OUT: begin
              if (cr0_q[0] && ((cpl_q > eflags_q[13:12]) ||
                               ((cpl_q != 2'd0) && (eflags_q[13:12] != 2'd3)))) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else begin
                io_write_q <= (dec.op == OP_OUT);
                io_addr_q  <= dec.alu_sel[1] ? gpr_q[2][15:0] : {8'd0, dec.imm[7:0]};
                io_size_q  <= (dec.width == WIDTH_8) ? 2'd0 : ((dec.width == WIDTH_16) ? 2'd1 : 2'd2);
                io_wdata_q <= acc_val_c;
                io_accepted_q <= 1'b0;
                state_q <= S_IO;
              end
            end

            OP_HLT: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (WAKEABLE_HLT) begin
                // S4a: emit a normal HLT-start trace. IF=0 parks in S_HALT
                // (halted=1, sleeping=0, reset-only exit). Protected-mode
                // CPL=0 with IF=1 enters S_SLEEP after S_TRACE and can be
                // woken only by a deliverable IRQ (S_FETCH delivery baseline
                // is protected-mode only, so real-mode HLT parks instead).
                trace_eip_q <= insn_start_q;
                trace_halt_q <= !(cr0_q[0] && eflags_q[FLAG_IF_BIT]);
                trace_sleep_q <= cr0_q[0] && eflags_q[FLAG_IF_BIT];
                trace_rep_q <= 1'b0;
                trace_iter_last_q <= 1'b0;
                trace_continue_q <= 1'b0;
                dec_active_q <= 1'b0;
                state_q <= S_COMMIT;
              end else begin
                // Legacy (WAKEABLE_HLT=0): unchanged historical behavior.
                trace_eip_q <= pc_q;
                trace_halt_q <= 1'b1;
                trace_sleep_q <= 1'b0;
                trace_rep_q <= 1'b0;
                trace_iter_last_q <= 1'b0;
                trace_continue_q <= 1'b0;
                dec_active_q <= 1'b0;
                state_q <= S_COMMIT;
              end
            end

            OP_LGDT, OP_LIDT: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (step_q == 3'd0) begin
                mem_ea_f(1'b0, WIDTH_32, ea_off_c, 32'd0, 1'b0);
              end else if (step_q == 3'd1) begin
                desc_lo_q <= mem_data_q;
                mem_ea_f(1'b0, WIDTH_16, ea_off_c + 32'd4, 32'd0, 1'b0);
              end else begin
                if (dec.op == OP_LGDT) begin
                  gdtr_limit_q <= {16'd0, desc_lo_q[15:0]};
                  gdtr_base_q <= {mem_data_q[15:0], desc_lo_q[31:16]};
                end else begin
                  idtr_limit_q <= {16'd0, desc_lo_q[15:0]};
                  idtr_base_q <= {mem_data_q[15:0], desc_lo_q[31:16]};
                end
                finish_insn_f();
              end
            end

            OP_SMSW: begin
              if (dec.is_mem) begin
                mem_ea_f(1'b1, WIDTH_16, ea_off_c, {16'd0, cr0_q[15:0]}, 1'b1);
              end else begin
                // Hotfix D2: effective r32 zero-extends CR0[15:0] by this
                // core's contract; effective r16 writes only the low half.
                write_gpr_f({1'b0, dec.rm_f}, {16'd0, cr0_q[15:0]}, dec.width);
                finish_insn_f();
              end
            end

            OP_LMSW: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (dec.is_mem && step_q == 3'd0) begin
                mem_ea_f(1'b0, WIDTH_16, ea_off_c, 32'd0, 1'b0);
              end else begin
                // LMSW: bits 15:4 keep their old value (bits 7:4 are not
                // writable by LMSW), bits 3:1 come from the source operand
                // (MP/EM/TS), and PE (bit 0) can be set but not cleared.
                if (!cr0_q[0] && (dec.is_mem ? mem_data_q[0] : rm_val_c[0])) enter_pm_f();
                // Hotfix O2: CR0[3:1] <- src[3:1] (MP, EM, TS); PE is sticky;
                // bits 31:4 are preserved; ET (bit 4) stays read-only 1.
                cr0_q <= {cr0_q[31:16], cr0_q[15:4],
                          (dec.is_mem ? mem_data_q[3:1] : rm_val_c[3:1]),
                          (cr0_q[0] | (dec.is_mem ? mem_data_q[0] : rm_val_c[0]))};
                finish_insn_f();
              end
            end

            OP_MOV_CR: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (dec.alu_sel[0] == 1'b0) begin
                case (dec.reg_f)
                  3'd0: write_gpr_f({1'b0, dec.rm_f}, cr0_q, WIDTH_32);
                  3'd2: write_gpr_f({1'b0, dec.rm_f}, cr2_q, WIDTH_32);
                  3'd3: write_gpr_f({1'b0, dec.rm_f}, cr3_q, WIDTH_32);
                  default: write_gpr_f({1'b0, dec.rm_f}, cr4_q, WIDTH_32);
                endcase
                finish_insn_f();
              end else begin
                case (dec.reg_f)
                  3'd0: begin
                    // S1 CR0 write contract (32-bit MOV to CR0):
                    //   MASK = 0xE001_003F, RESET = 0x6000_0010.
                    //   (new & ~MASK) != 0 -> #GP(0), state kept
                    //   new.PG && !new.PE  -> #GP(0), state kept
                    //   old.PG && !new.PE  -> #GP(0), state kept
                    //   otherwise commit new & MASK.
                    // PG may be set or cleared (only while PE stays 1);
                    // clearing PG leaves PE protected-mode state intact.
                    if ((rm_val_c & ~32'hE001_003F) != 32'd0) begin
                      raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                    end else if (rm_val_c[31] && !rm_val_c[0]) begin
                      raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                    end else if (cr0_q[31] && !rm_val_c[0]) begin
                      raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                  end else begin
                    if (!cr0_q[0] && rm_val_c[0]) enter_pm_f();
                    if (cr0_q[0] && !rm_val_c[0]) leave_pm_f();
                    // S3a-1: a legal CR0 write that changes PG or PE flushes
                    // every TLB entry. WP-only changes keep the entries; hit
                    // permissions are re-checked against the current WP.
                    if ((cr0_q[31] != rm_val_c[31]) || (cr0_q[0] != rm_val_c[0]))
                      tlb_flush_all_q <= 1'b1;
                    cr0_q <= rm_val_c & 32'hE001_003F;
                    line_valid_q <= 1'b0;
                    finish_insn_f();
                  end
                  end
                  3'd2: begin
                    // CR2: page-fault linear address storage (no paging yet).
                    cr2_q <= rm_val_c;
                    finish_insn_f();
                  end
                  3'd3: begin
                    // CR3: bits 11:5 are reserved (32-bit non-PAE); bits
                    // 2:0 are ignored on write and read back zero.
                    if (rm_val_c[11:5] != 7'd0) begin
                      raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                    end else begin
                      // S3a-1: every legal CR3 write - including a write of
                      // the same value - flushes the whole TLB. An illegal
                      // write (#GP) changes nothing.
                      tlb_flush_all_q <= 1'b1;
                      cr3_q <= rm_val_c & 32'hFFFF_F018;
                      line_valid_q <= 1'b0;
                      finish_insn_f();
                    end
                  end
                  default: begin
                    // CR4: only DE (bit 3) and MCE (bit 6) are implemented
                    // storage; every other bit is reserved and faults.
                    if ((rm_val_c & ~32'h0000_0048) != 32'd0) begin
                      raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                    end else begin
                      cr4_q <= rm_val_c & 32'h0000_0048;
                      finish_insn_f();
                    end
                  end
                endcase
              end
            end

            OP_MOV_DR: begin
              // DR0-DR3, DR6, DR7 are plain 32-bit storage (no breakpoint
              // hardware). DR4/DR5 alias DR6/DR7 only when CR4.DE=1, else #UD.
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if ((dec.reg_f[2:1] == 2'b10) && !cr4_q[3]) begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end else if (dec.alu_sel[0] == 1'b0) begin
                write_gpr_f({1'b0, dec.rm_f},
                            dr_q[(dec.reg_f[2:1] == 2'b10) ? {2'b11, dec.reg_f[0]} : dec.reg_f],
                            WIDTH_32);
                finish_insn_f();
              end else begin
                dr_q[(dec.reg_f[2:1] == 2'b10) ? {2'b11, dec.reg_f[0]} : dec.reg_f] <= rm_val_c;
                finish_insn_f();
              end
            end

            OP_RDTSC: begin
              write_gpr_f(REG_EAX, tsc_q[31:0], WIDTH_32);
              write_gpr_f(REG_EDX, tsc_q[63:32], WIDTH_32);
              finish_insn_f();
            end

            OP_RDMSR: begin
              // Minimal MSR file: only IA32_TIME_STAMP_COUNTER (0x10).
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (!cr0_q[0] || (read_gpr_f(REG_ECX, WIDTH_32) != 32'h0000_0010)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else begin
                write_gpr_f(REG_EAX, tsc_q[31:0], WIDTH_32);
                write_gpr_f(REG_EDX, tsc_q[63:32], WIDTH_32);
                finish_insn_f();
              end
            end

            OP_WRMSR: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (!cr0_q[0] || (read_gpr_f(REG_ECX, WIDTH_32) != 32'h0000_0010)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else begin
                tsc_q <= {read_gpr_f(REG_EDX, WIDTH_32), read_gpr_f(REG_EAX, WIDTH_32)};
                finish_insn_f();
              end
            end

            OP_CLTS: begin
              if (cr0_q[0] && (cpl_q != 2'd0)) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else begin
                cr0_q[3] <= 1'b0;
                finish_insn_f();
              end
            end

            OP_SLDT, OP_STR, OP_LLDT, OP_LTR, OP_VERR, OP_VERW,
            OP_SGDT, OP_SIDT, OP_INVLPG, OP_LAR, OP_LSL: begin
              step_q <= 3'd0;
              state_q <= S_SYS;
            end

            OP_INT, OP_INT3, OP_INTO: begin
              logic [15:0] vec;
              vec = 16'd0;
              if (dec.op == OP_INT) vec = {8'd0, dec.imm[7:0]};
              else if (dec.op == OP_INT3) vec = 16'd3;
              else vec = 16'd4;
              if ((dec.op == OP_INTO) && !eflags_q[FLAG_OF_BIT]) begin
                finish_insn_f();
              end else if (!cr0_q[0]) begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end else begin
                intr_vec_q <= vec;
                intr_sw_q <= 1'b1;
                intr_ext_q <= 1'b0;
                intr_derived_q <= 1'b0;
                intr_ecode_q <= 1'b0;
                intr_ret_q <= pc_q;
                intr_ph_q <= 4'd0;
                df_halt_q <= 1'b0;
                step_q <= 3'd0;
                state_q <= S_INTR;
              end
            end

            OP_IRET: begin
              if (!cr0_q[0] || (dec.width != WIDTH_32)) begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end else if (step_q == 3'd0) begin
                mem_ss_f(1'b0, WIDTH_32, stack_off_f(gpr_q[4], WIDTH_32), 32'd0, 1'b0);
              end else if (step_q == 3'd1) begin
                iret_eip_q <= mem_data_q;
                mem_ss_f(1'b0, WIDTH_32, stack_off_f(gpr_q[4] + 32'd4, WIDTH_32), 32'd0, 1'b0);
              end else if (step_q == 3'd2) begin
                iret_cs_q <= mem_data_q[15:0];
                mem_ss_f(1'b0, WIDTH_32, stack_off_f(gpr_q[4] + 32'd8, WIDTH_32), 32'd0, 1'b0);
              end else if (step_q == 3'd3) begin
                iret_efl_q <= mem_data_q;
                if (iret_cs_q[1:0] > cpl_q) begin
                  mem_ss_f(1'b0, WIDTH_32, stack_off_f(gpr_q[4] + 32'd12, WIDTH_32), 32'd0, 1'b0);
                end else begin
                  iret_ph_q <= 4'd0;
                  iret_outer_q <= 1'b0;
                  state_q <= S_IRET;
                end
              end else if (step_q == 3'd4) begin
                iret_esp_q <= mem_data_q;
                mem_ss_f(1'b0, WIDTH_32, stack_off_f(gpr_q[4] + 32'd16, WIDTH_32), 32'd0, 1'b0);
              end else if (step_q == 3'd5) begin
                iret_ss_q <= mem_data_q[15:0];
                iret_ph_q <= 4'd0;
                iret_outer_q <= 1'b1;
                state_q <= S_IRET;
              end
            end

            default: begin
              raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
            end
          endcase
        end

        // ------------------------------------------------------------------
        S_MEM_RD: begin
          if (mem_done) begin
            if (mem_err) begin
              raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
            end else begin
              mem_data_q <= mem_rdata;
              step_q <= step_q + 3'd1;
              state_q <= S_EXEC;
              case (dec.op)
                OP_POP_REG: begin
                  logic [31:0] old_esp;
                  old_esp = gpr_q[4];
                  write_gpr_f({1'b0, dec.reg_f}, mem_rdata, dec.width);
                  if (dec.reg_f != 3'd4) begin
                    write_gpr_f(REG_ESP, stack_add_f(old_esp, {29'd0, nbytes_f(dec.width)}, dec.width), dec.width);
                  end
                  finish_insn_f();
                end
                OP_POP_SEG: begin
                  if (!cr0_q[0]) begin
                    logic [31:0] old_esp;
                    old_esp = gpr_q[4];
                    seg_sel_q[seg_idx_c] <= mem_rdata[15:0];
                    seg_base_q[seg_idx_c] <= {12'd0, mem_rdata[15:0], 4'b0000};
                    write_gpr_f(REG_ESP, stack_add_f(old_esp, {29'd0, nbytes_f(dec.width)}, dec.width), dec.width);
                    finish_insn_f();
                  end else if (seg_idx_c == 3'd1) begin
                    raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
                  end else begin
                    desc_sel_q <= mem_rdata[15:0];
                    desc_dst_q <= seg_idx_c;
                    desc_kind_q <= (seg_idx_c == 3'd2) ? DK_SS : DK_DATA;
                    desc_off_q <= 32'd0;
                    seg_pop_pend_q <= 1'b1;
                    step_q <= 3'd0;
                    state_q <= S_DESC;
                  end
                end
                OP_LEAVE: begin
                  logic [31:0] old_ebp;
                  old_ebp = gpr_q[5];
                  write_gpr_f(REG_EBP, mem_rdata, dec.width);
                  write_gpr_f(REG_ESP, stack_add_f(old_ebp, {29'd0, nbytes_f(dec.width)}, dec.width), dec.width);
                  finish_insn_f();
                end
                OP_POPA: begin
                  logic [31:0] orig;
                  logic [31:0] fin_sp;
                  orig = temps_q[1];
                  case (step_q)
                    3'd0: write_gpr_f(REG_EDI, mem_rdata, dec.width);
                    3'd1: write_gpr_f(REG_ESI, mem_rdata, dec.width);
                    3'd2: write_gpr_f(REG_EBP, mem_rdata, dec.width);
                    3'd3: begin end // architectural discard of the saved ESP slot
                    3'd4: write_gpr_f(REG_EBX, mem_rdata, dec.width);
                    3'd5: write_gpr_f(REG_EDX, mem_rdata, dec.width);
                    3'd6: write_gpr_f(REG_ECX, mem_rdata, dec.width);
                    default: begin
                      write_gpr_f(REG_EAX, mem_rdata, dec.width);
                      fin_sp = addr_inc_f(orig, {29'd0, nbytes_f(dec.width)} * 32'd8, dec.width == WIDTH_32);
                      write_gpr_f(REG_ESP, fin_sp, dec.width);
                      finish_insn_f();
                    end
                  endcase
                end
                OP_POPF: begin
                  logic [31:0] old_esp;
                  logic [31:0] new_efl;
                  old_esp = gpr_q[4];
                  // PM CPL0 POPFD/POPF may write IOPL/NT/IF; POPF only
                  // replaces the low 16 bits. Real mode only writes the low
                  // 0x0FD5 subset and keeps bits 31:16 zero.
                  if (cr0_q[0]) begin
                    if (dec.width == WIDTH_32) new_efl = (mem_rdata & EFLAGS_PM_MASK) | 32'h0000_0002;
                    else new_efl = {eflags_q[31:16], ((mem_rdata[15:0] & 16'h7FD5) | 16'h0002)};
                    // Batch 4A: CPL>0 silently ignores IOPL writes; IF is
                    // writable only when CPL <= current IOPL.
                    if (cpl_q != 2'd0) begin
                      new_efl[13:12] = eflags_q[13:12];
                      if (cpl_q > eflags_q[13:12]) new_efl[FLAG_IF_BIT] = eflags_q[FLAG_IF_BIT];
                    end
                  end else begin
                    new_efl = {16'd0, ((mem_rdata[15:0] & 16'h0FD5) | 16'h0002)};
                  end
                  // Intel semantics: POPF/POPFD that enables IF (old IF=0,
                  // new IF=1) defers external interrupts for one instruction.
                  popf_if_rise_q <= !eflags_q[FLAG_IF_BIT] && new_efl[FLAG_IF_BIT];
                  eflags_q <= new_efl;
                  write_gpr_f(REG_ESP, stack_add_f(old_esp, {29'd0, nbytes_f(dec.width)}, dec.width), dec.width);
                  finish_insn_f();
                end
                OP_RET, OP_RET_IMM: begin
                  logic [31:0] old_esp;
                  logic [31:0] addend;
                  old_esp = gpr_q[4];
                  if (dec.width == WIDTH_32) pc_q <= mem_rdata;
                  else pc_q <= {16'd0, mem_rdata[15:0]};
                  addend = {29'd0, nbytes_f(dec.width)};
                  if (dec.op == OP_RET_IMM) addend = addend + {16'd0, dec.imm[15:0]};
                  write_gpr_f(REG_ESP, stack_add_f(old_esp, addend, dec.width), dec.width);
                  finish_insn_f();
                end
                OP_RETF, OP_RETF_IMM: begin
                  // Popped slot buffered in mem_data_q; S_EXEC continues
                  // with step_q == 1 (first slot) or step_q == 2 (second).
                end
                default: begin
                  // Continue in S_EXEC with mem_data_q loaded (step_q == 2).
                end
              endcase
            end
          end
        end

        // ------------------------------------------------------------------
        S_MEM_WR: begin
          if (mem_done) begin
            if (mem_err) begin
              raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
            end else if (dec.op == OP_CALL_FAR) begin
              // Two-slot return frame: CS first (low slot), then EIP.(high
              // slot). CS/EIP/ESP commit together only after the second
              // write completes; a write error raises #MC without commit.
              logic [31:0] nsp1, nsp2;
              nsp1 = stack_sub_f(gpr_q[4], nbytes_f(dec.width), dec.width);
              nsp2 = stack_sub_f(nsp1, nbytes_f(dec.width), dec.width);
              if (far_phase_q == 2'd1) begin
                far_phase_q <= 2'd2;
                mem_ss_f(1'b1, dec.width, stack_off_f(nsp2, dec.width), pc_q, 1'b1);
              end else if (far_phase_q == 2'd2) begin
                seg_sel_q[1] <= desc_sel_q;
                seg_base_q[1] <= far_base_q;
                seg_limit_q[1] <= far_limit_q;
                seg_acc_q[1] <= far_acc_q;
                seg_valid_q[1] <= 1'b1;
                code32_q <= far_db_q;
                pc_q <= far_db_q ? desc_off_q : {16'd0, desc_off_q[15:0]};
                write_gpr_f(REG_ESP, nsp2, dec.width);
                far_phase_q <= 2'd0;
                step_q <= step_q + 3'd1;
                finish_insn_f();
              end else begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end
            end else if (dec.op == OP_PUSHA) begin
              // ESP commits only after the eighth push completes.
              if (step_q == 3'd7) begin
                logic [31:0] total_bytes;
                logic [31:0] fin_sp;
                total_bytes = {29'd0, nbytes_f(dec.width)} * 32'd8;
                fin_sp = addr_inc_f(temps_q[1], 32'd0 - total_bytes, dec.width == WIDTH_32);
                write_gpr_f(REG_ESP, fin_sp, dec.width);
                finish_insn_f();
              end else begin
                step_q <= step_q + 3'd1;
                state_q <= S_EXEC;
              end
            end else if (dec.op == OP_ENTER) begin
              // Each ENTER stack write commits its pending ESP here; the
              // microcode then advances to the next logical phase.
              if (pend_sp_q) begin
                write_gpr_f(REG_ESP, pend_sp_val_q, pend_sp_w_q);
                pend_sp_q <= 1'b0;
              end
              state_q <= S_EXEC;
              case (step_q)
                3'd0: step_q <= 3'd1;
                3'd2: step_q <= 3'd3;
                3'd4: step_q <= 3'd5;
                default: raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              endcase
            end else if (dec.op == OP_CMPXCHG8B) begin
              // The single atomic 64-bit write of ECX:EBX (low=EBX,
              // high=ECX) has completed. Commit ZF only now; ZF stays
              // unchanged on any earlier fault.
              if (step_q == 3'd2) begin
                eflags_q[FLAG_ZF_BIT] <= 1'b1;
                finish_insn_f();
              end else begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end
            end else begin
              if (pend_sp_q) begin
                write_gpr_f(REG_ESP, pend_sp_val_q, pend_sp_w_q);
                pend_sp_q <= 1'b0;
              end
              step_q <= step_q + 3'd1;
              if ((dec.op == OP_XCHG_RM_REG) && (step_q == 3'd1)) begin
                write_gpr_f({1'b0, dec.reg_f}, mem_data_q, dec.width);
              end
              if ((dec.op == OP_XADD) && (step_q == 3'd1)) begin
                apply_flags_f();
                write_gpr_f({1'b0, dec.reg_f}, op_tmp_q, dec.width);
              end
              if ((dec.op == OP_CMPXCHG) && (step_q == 3'd1)) begin
                apply_flags_f();
              end
              if (dec.op == OP_CALL_REL) begin
                pc_q <= rel_target_f(pc_q, dec.imm, dec.width);
              end
              if (dec.op == OP_CALL_RM) begin
                pc_q <= temps_q[1];
              end
              if (dec.op == OP_IO_STRING) begin
                // INS: the port data has been written to ES:(E)DI. Advance
                // (E)DI and (E)CX exactly once per completed iteration, then
                // finish or repeat. OUTS never reaches S_MEM_WR (it advances
                // in S_IO after the port write completes).
                string_advance_f();
                string_commit_f(1'b1);
              end else if (dec.op == OP_STRING) begin
                // String iterations finish in S_EXEC after advancing ESI/EDI/ECX.
                state_q <= S_EXEC;
              end else begin
                finish_insn_f();
              end
            end
          end
        end

        // ------------------------------------------------------------------
        S_TRACE: begin
          popf_if_rise_q <= 1'b0;
          sti_if_rise_q <= 1'b0;
          commit_skip_trace_q <= 1'b0;
          if (trace_halt_q) state_q <= S_HALT;
          else if (trace_sleep_q) begin
            trace_sleep_q <= 1'b0;
            state_q <= S_SLEEP;
          end
          else if (trace_continue_q) begin
            take_snap_f();
            state_q <= S_EXEC;
            step_q <= 3'd0;
          end
          else begin
            // S4a4-sti-fix: STI arms the one-instruction shadow only when
            // its legal execution raised IF from 0 to 1 (sti_if_rise_q).
            // MOV SS / POP SS always arm here. POPF/POPFD or IRET/IRETD
            // arm only when IF rose 0->1; those two arming cases remain
            // documented implementation approximations, not claimed as
            // guaranteed x86 behavior. Faulting STI never reaches S_TRACE.
            // Faulting attempts never reach S_TRACE, so they never arm it.
            if ((dec.op == OP_STI && sti_if_rise_q) ||
                ((dec.op == OP_MOV_SREG_RM || dec.op == OP_POP_SEG) &&
                 (seg_idx_c == 3'd2)) ||
                (dec.op == OP_POPF && popf_if_rise_q) ||
                (dec.op == OP_IRET && popf_if_rise_q))
              shadow_q <= 1'b1;
            state_q <= S_FETCH;
          end
        end

        // ------------------------------------------------------------------
        // S_COMMIT: drain the MMU write-staging buffer to the physical bus.
        // A bus error here cannot be attributed to a restartable instruction
        // (earlier accesses already committed), so it is reported as #MC with
        // saved EIP = current instruction start. #PF is impossible: all
        // permissions were resolved at buffer time.
        // ------------------------------------------------------------------
        S_COMMIT: begin
          if (mmu_commit_done) begin
            if (mmu_commit_mc) begin
              commit_skip_trace_q <= 1'b0;
              restore_snap_f();
              raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
            end else if (commit_skip_trace_q) begin
              // Any successful data write conservatively invalidates the
              // 16-byte fetch line buffer (self-modifying code visibility).
              line_valid_q <= 1'b0;
              commit_skip_trace_q <= 1'b0;
              state_q <= S_FETCH;
            end else begin
              // Reuse only a safe sequential line. Stores, redirects and
              // translation changes all force a new demand fetch.
              line_valid_q <= pipe_take_c;
              state_q <= S_TRACE;
            end
          end
        end

        // ------------------------------------------------------------------
        // S_PRB: INS destination write-permission probe (one page).
        // Done before the port handshake; a fault rolls back the iteration.
        // ------------------------------------------------------------------
        S_PRB: begin
          if (mmu_prb_done) begin
            mmu_prb_req_q <= 1'b0;
            if (mmu_prb_mc) begin
              raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
            end else if (mmu_prb_pf) begin
              restore_snap_f();
              cr2_q <= mmu_prb_cr2;
              raise_exc_f(EXC_PF, {27'd0, mmu_prb_err}, 1'b1, insn_start_q);
            end else begin
              io_write_q    <= 1'b0;
              io_addr_q     <= gpr_q[2][15:0];
              io_size_q     <= (dec.width == WIDTH_8) ? 2'd0 :
                               ((dec.width == WIDTH_16) ? 2'd1 : 2'd2);
              io_wdata_q    <= 32'd0;
              io_accepted_q <= 1'b0;
              state_q <= S_IO;
            end
          end
        end

        S_IO: begin
          if (io_rsp_i.done) begin
            io_accepted_q <= 1'b0;
            if (dec.op == OP_IO_STRING) begin
              if (!io_write_q) begin
                // INS: write the port data into ES:(E)DI as one dword or
                // byte-lane write; S_MEM_WR returns to S_EXEC (step 1).
                mem_es_f(1'b1, dec.width, str_di_off_c, io_rsp_i.rdata, 1'b1);
              end else begin
                // OUTS: the port write has completed; advance and repeat.
                string_advance_f();
                string_commit_f(1'b1);
              end
            end else begin
              if (!io_write_q) write_gpr_f(REG_EAX, io_rsp_i.rdata, dec.width);
              finish_insn_f();
            end
          end else if (!io_accepted_q && io_req_ready_i) begin
            io_accepted_q <= 1'b1;
          end
        end

        S_HALT: begin
          // Parked: legacy terminal HLT, or S4a WAKEABLE_HLT HLT with IF=0.
          // Wait for reset; maskable interrupts cannot leave this state.
        end

        // ------------------------------------------------------------------
        // S4a: interruptible HLT sleep. Entry is only from S_TRACE after a
        // committed WAKEABLE_HLT HLT with IF=1. While sleeping, no fetch,
        // decode, data write or trace occurs. Acceptance mirrors S_FETCH:
        // protected mode, IF=1, shadow clear, PIC IRQ and vector valid.
        // saved/return EIP is pc_q, which already points after HLT.
        // ------------------------------------------------------------------
        S_SLEEP: begin
          if (cr0_q[0] && eflags_q[FLAG_IF_BIT] && !shadow_q &&
              irq_i && int_vec_valid_i) begin
            exc_saved_eip_q <= pc_q;
            intr_vec_q <= {8'd0, int_vec_i};
            intr_ret_q <= pc_q;
            intr_sw_q <= 1'b0;
            intr_ext_q <= 1'b1;
            intr_derived_q <= 1'b0;
            intr_ecode_q <= 1'b0;
            intr_errval_q <= 32'd0;
            intr_cnt_q <= 2'd0;
            intr_ph_q <= 4'd0;
            df_halt_q <= 1'b0;
            shadow_q <= 1'b0;
            int_ack_q <= 1'b1;
            step_q <= 3'd0;
            state_q <= S_INTR;
          end
        end

        // ------------------------------------------------------------------
        // Protected-mode descriptor load microcode (segment registers and
        // far JMP/IRET). All checks are ring-0 flat-model semantics.
        S_DESC: begin
          logic [15:0] sel;
          logic [31:0] idx32;
          logic [31:0] base, limit;
          logic [7:0] acc;
          logic [31:0] nsp;
          logic [31:0] nslot, addend, nesp;
          sel = desc_sel_q;
          idx32 = {16'd0, sel[15:3], 3'b000};
          base = 32'd0; limit = 32'd0;
          acc = 8'd0;
          nsp = 32'd0;
          nslot = 32'd0; addend = 32'd0; nesp = 32'd0;
          case (step_q)
            3'd0: begin
              if (!cr0_q[0] && ((desc_kind_q == DK_DATA) || (desc_kind_q == DK_SS))) begin
                // Real mode (CR0.PE=0): LSS/LFS/LGS load the segment register
                // directly from the 16-bit selector, exactly like MOV Sreg.
                // No GDT lookup and no descriptor validation take place.
                seg_sel_q[desc_dst_q] <= sel;
                seg_base_q[desc_dst_q] <= {12'd0, sel, 4'b0000};
                if (lds_pend_q) begin
                  write_gpr_f({1'b0, lds_reg_q}, lds_val_q, dec.width);
                  lds_pend_q <= 1'b0;
                end
                finish_insn_f();
              end else if ((cpl_q != 2'd0) &&
                           ((desc_kind_q == DK_CS_JMP) || (desc_kind_q == DK_CS_CALL) ||
                            (desc_kind_q == DK_CS_RETF))) begin
                // 4A has no cross-privilege far control transfer; ring3 far
                // jumps/calls/returns fault visibly instead of bypassing CPL.
                raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
              end else if (sel[15:3] == 13'd0) begin
                if (desc_kind_q == DK_DATA) begin
                  seg_sel_q[desc_dst_q] <= sel;
                  seg_base_q[desc_dst_q] <= 32'd0;
                  seg_limit_q[desc_dst_q] <= 32'd0;
                  seg_acc_q[desc_dst_q] <= 8'd0;
                  seg_valid_q[desc_dst_q] <= 1'b0;
                  if (seg_pop_pend_q) begin
                    nsp = gpr_q[4] + {29'd0, nbytes_f(dec.width)};
                    write_gpr_f(REG_ESP, nsp, dec.width);
                    seg_pop_pend_q <= 1'b0;
                  end
                  if (lds_pend_q) begin
                    write_gpr_f({1'b0, lds_reg_q}, lds_val_q, dec.width);
                    lds_pend_q <= 1'b0;
                  end
                  finish_insn_f();
                end else if ((desc_kind_q == DK_SS) && (cpl_q != 2'd0)) begin
                  raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                end else begin
                  raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end
              end else if (sel[2] || ((idx32 + 32'd7) > gdtr_limit_q)) begin
                if ((desc_kind_q == DK_SS) && (cpl_q != 2'd0))
                  raise_exc_f(EXC_SS, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                else
                  raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
              end else if ((desc_kind_q != DK_DATA) && (sel[1:0] != 2'b00) &&
                           !((desc_kind_q == DK_SS) && (cpl_q != 2'd0))) begin
                raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
              end else begin
                mem_raw_read_f(gdtr_base_q + idx32, WIDTH_32);
                step_q <= 3'd1;
              end
            end
            3'd1: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  desc_lo_q <= mem_rdata;
                  mem_raw_read_f(gdtr_base_q + idx32 + 32'd4, WIDTH_32);
                  step_q <= 3'd2;
                end
              end
            end
            3'd2: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  base = {mem_rdata[31:24], mem_rdata[7:0], desc_lo_q[31:16]};
                  if (mem_rdata[23])
                    limit = {mem_rdata[19:16], desc_lo_q[15:0], 12'hFFF};
                  else
                    limit = {12'd0, mem_rdata[19:16], desc_lo_q[15:0]};
                  acc = mem_rdata[15:8];
                  case (desc_kind_q)
                    DK_DATA: begin
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!(acc[4] && !acc[3] && !acc[2]) || (sel[1:0] > acc[6:5]) ||
                                   (cpl_q > acc[6:5])) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        seg_sel_q[desc_dst_q] <= sel;
                        seg_base_q[desc_dst_q] <= base;
                        seg_limit_q[desc_dst_q] <= limit;
                        seg_acc_q[desc_dst_q] <= acc;
                        seg_valid_q[desc_dst_q] <= 1'b1;
                        if (seg_pop_pend_q) begin
                          nsp = gpr_q[4] + {29'd0, nbytes_f(dec.width)};
                          write_gpr_f(REG_ESP, nsp, dec.width);
                          seg_pop_pend_q <= 1'b0;
                        end
                        if (lds_pend_q) begin
                          write_gpr_f({1'b0, lds_reg_q}, lds_val_q, dec.width);
                          lds_pend_q <= 1'b0;
                        end
                        finish_insn_f();
                      end
                    end
                    DK_SS: begin
                      // Hotfix O1: not present -> #SS; present non-writable
                      // data/code, or DPL != 0 -> #GP. Present writable data
                      // (including expand-down) with DPL 0 loads.
                      // Batch 4A: at CPL>0 every non-null SS violation is #SS
                      // and RPL=DPL=CPL plus writable present data is required.
                      // CPL0 keeps the earlier error codes.
                      if ((cpl_q != 2'd0) &&
                          (!acc[7] || !(acc[4] && !acc[3] && acc[1]) ||
                           (acc[6:5] != cpl_q) || (sel[1:0] != cpl_q))) begin
                        raise_exc_f(EXC_SS, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if ((cpl_q == 2'd0) && !acc[7]) begin
                        raise_exc_f(EXC_SS, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if ((cpl_q == 2'd0) &&
                                   (!(acc[4] && !acc[3] && acc[1]) || (acc[6:5] != 2'd0))) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        seg_sel_q[desc_dst_q] <= sel;
                        seg_base_q[desc_dst_q] <= base;
                        seg_limit_q[desc_dst_q] <= limit;
                        seg_acc_q[desc_dst_q] <= acc;
                        seg_valid_q[desc_dst_q] <= 1'b1;
                        if (seg_pop_pend_q) begin
                          nsp = gpr_q[4] + {29'd0, nbytes_f(dec.width)};
                          write_gpr_f(REG_ESP, nsp, dec.width);
                          seg_pop_pend_q <= 1'b0;
                        end
                        if (lds_pend_q) begin
                          write_gpr_f({1'b0, lds_reg_q}, lds_val_q, dec.width);
                          lds_pend_q <= 1'b0;
                        end
                        finish_insn_f();
                      end
                    end
                    DK_CS_JMP: begin
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!(acc[4] && acc[3] && !acc[2]) || (acc[6:5] != 2'd0)) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        seg_sel_q[1] <= sel;
                        seg_base_q[1] <= base;
                        seg_limit_q[1] <= limit;
                        seg_acc_q[1] <= acc;
                        seg_valid_q[1] <= 1'b1;
                        code32_q <= mem_rdata[22];
                        pc_q <= mem_rdata[22] ? desc_off_q : {16'd0, desc_off_q[15:0]};
                        finish_insn_f();
                      end
                    end
                    DK_CS_CALL: begin
                      // Same ring-0 non-conforming executable check as
                      // DK_CS_JMP; DB selects the target's default width.
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!(acc[4] && acc[3] && !acc[2]) || (acc[6:5] != 2'd0)) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        far_base_q <= base;
                        far_limit_q <= limit;
                        far_acc_q <= acc;
                        far_db_q <= mem_rdata[22];
                        far_call_launch_f();
                      end
                    end
                    DK_CS_RETF: begin
                      // RETF accepts only present ring-0 non-conforming
                      // 32-bit code segments; everything is validated before
                      // CS/ESP/EIP (or even the return address) are committed.
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!(acc[4] && acc[3] && !acc[2]) || (acc[6:5] != 2'd0) || !mem_rdata[22]) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        nslot = {29'd0, nbytes_f(dec.width)};
                        addend = nslot + nslot;
                        if (dec.op == OP_RETF_IMM) addend = addend + {16'd0, dec.imm[15:0]};
                        nesp = stack_add_f(gpr_q[4], addend, dec.width);
                        seg_sel_q[1] <= sel;
                        seg_base_q[1] <= base;
                        seg_limit_q[1] <= limit;
                        seg_acc_q[1] <= acc;
                        seg_valid_q[1] <= 1'b1;
                        code32_q <= 1'b1;
                        pc_q <= desc_off_q;
                        write_gpr_f(REG_ESP, nesp, dec.width);
                        finish_insn_f();
                      end
                    end
                    DK_CS_IRET: begin
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!(acc[4] && acc[3] && !acc[2]) || (acc[6:5] != 2'd0) || !mem_rdata[22]) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        seg_sel_q[1] <= sel;
                        seg_base_q[1] <= base;
                        seg_limit_q[1] <= limit;
                        seg_acc_q[1] <= acc;
                        seg_valid_q[1] <= 1'b1;
                        code32_q <= 1'b1;
                        pc_q <= desc_off_q;
                        write_gpr_f(REG_ESP, gpr_q[4] + 32'd12, WIDTH_32);
                        eflags_q <= (iret_efl_q & 32'h0000_7FD5) | 32'h0000_0002;
                        finish_insn_f();
                      end
                    end
                    default: raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
                  endcase
                end
              end
            end
            default: raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
          endcase
        end

        // ------------------------------------------------------------------
        // Batch 4A: protected-mode 32-bit interrupt/trap gate delivery. The
        // gate, target CS descriptor and (for CPL3 -> ring0) the TSS/SS0/stack
        // capacity are fully validated before the first stack write. Frame
        // slots are then written one by one and all architectural state is
        // committed only after the last write completes. Software INT commits
        // at the end; faults delivered through the IDT resume fetch without a
        // commit trace.
        S_INTR: begin
          logic [31:0] gcode, gbase, glimit, pushed_efl, newefl;
          logic [31:0] wdata, waddr, nd, nesp, fbytes;
          logic [15:0] tgt_sel, ss0_sel;
          logic [2:0]  ns;
          logic [7:0]  acc;
          logic [3:0]  gtype, nslots;
          logic [1:0]  tdpl, trpl;
          logic        ok;
          gbase = 32'd0; glimit = 32'd0; acc = 8'd0; gtype = 4'd0;
          tdpl = 2'd0; trpl = 2'd0; ok = 1'b0;
          wdata = 32'd0; waddr = 32'd0; nd = 32'd0; ns = 3'd0;
          nesp = 32'd0; fbytes = 32'd0;
          nslots = 4'd0;
          gcode = {21'd0, intr_vec_q[7:0], 3'b010} | {31'd0, intr_ext_q};
          pushed_efl = (intr_eflags_q & EFLAGS_PM_MASK) | 32'h0000_0002;
          newefl = pushed_efl;
          newefl[FLAG_TF_BIT] = 1'b0;
          newefl[14] = 1'b0;
          if (!intr_trap_q) newefl[FLAG_IF_BIT] = 1'b0;
          tgt_sel = intr_cs_sel_q;
          ss0_sel = intr_ss0_q;
          case (intr_ph_q)
            4'd0: begin
              if (({12'd0, intr_vec_q, 3'b000} + 32'd7) > idtr_limit_q) begin
                intr_fault_f(EXC_GP, gcode);
              end else begin
                mem_raw_read_f(idtr_base_q + {12'd0, intr_vec_q, 3'b000}, WIDTH_32);
                intr_ph_q <= 4'd1;
              end
            end
            4'd1: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, intr_sw_q ? insn_start_q : exc_saved_eip_q);
                end else begin
                  intr_d0_q <= mem_rdata;
                  mem_raw_read_f(idtr_base_q + {12'd0, intr_vec_q, 3'b000} + 32'd4, WIDTH_32);
                  intr_ph_q <= 4'd2;
                end
              end
            end
            4'd2: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, intr_sw_q ? insn_start_q : exc_saved_eip_q);
                end else begin
                  gtype = mem_rdata[11:8];
                  tdpl  = mem_rdata[14:13];
                  ok = (mem_rdata[4:0] == 5'd0) &&
                       ((gtype == 4'hE) || (gtype == 4'hF));
                  if (!mem_rdata[15]) begin
                    // Batch 4A contract 3.3: a not-present or null IDT gate is a
                    // #NP(11) with error code (vector<<3)|2|ext.
                    intr_fault_f(EXC_NP, gcode);
                  end else if (!ok) begin
                    intr_fault_f(EXC_GP, gcode);
                  end else if (intr_sw_q && (tdpl < cpl_q)) begin
                    intr_fault_f(EXC_GP, gcode);
                  end else begin
                    tgt_sel = intr_d0_q[31:16];
                    intr_trap_q <= (gtype == 4'hF);
                    intr_gate_off_q <= {mem_rdata[31:16], intr_d0_q[15:0]};
                    intr_cs_sel_q <= tgt_sel;
                    if ((tgt_sel[15:3] == 13'd0) || intr_d0_q[18] ||
                        (({16'd0, tgt_sel[15:3], 3'b000} + 32'd7) > gdtr_limit_q)) begin
                      intr_fault_f(EXC_GP, {16'd0, tgt_sel[15:2], 2'b00});
                    end else begin
                      intr_gdt_addr_q <= gdtr_base_q + {16'd0, tgt_sel[15:3], 3'b000};
                      mem_raw_read_f(gdtr_base_q + {16'd0, tgt_sel[15:3], 3'b000}, WIDTH_32);
                      intr_ph_q <= 4'd3;
                    end
                  end
                end
              end
            end
            4'd3: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  intr_d0_q <= mem_rdata;
                  mem_raw_read_f(intr_gdt_addr_q + 32'd4, WIDTH_32);
                  intr_ph_q <= 4'd4;
                end
              end
            end
            4'd4: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  gbase = {mem_rdata[31:24], mem_rdata[7:0], intr_d0_q[31:16]};
                  if (mem_rdata[23])
                    glimit = {mem_rdata[19:16], intr_d0_q[15:0], 12'hFFF};
                  else
                    glimit = {12'd0, mem_rdata[19:16], intr_d0_q[15:0]};
                  acc = mem_rdata[15:8];
                  tgt_sel = intr_cs_sel_q;
                  trpl = tgt_sel[1:0];
                  tdpl = acc[6:5];
                  if (!acc[7]) begin
                    intr_fault_f(EXC_NP, {16'd0, tgt_sel[15:2], 2'b00});
                  // Target CS must be present, non-conforming readable code
                  // (S=1, E=1, DC=0, RW=1) with the 32-bit default flag.
                  end else if (!(acc[4] && acc[3] && !acc[2] && acc[1] && mem_rdata[22])) begin
                    intr_fault_f(EXC_GP, {16'd0, tgt_sel[15:2], 2'b00});
                  end else if (!(((trpl == 2'd0) && (tdpl == 2'd0)) ||
                                 ((trpl == 2'd3) && (tdpl == 2'd3)))) begin
                    intr_fault_f(EXC_GP, {16'd0, tgt_sel[15:2], 2'b00});
                  end else if (tdpl > cpl_q) begin
                    intr_fault_f(EXC_GP, {16'd0, tgt_sel[15:2], 2'b00});
                  end else if (intr_gate_off_q > glimit) begin
                    intr_fault_f(EXC_GP, {16'd0, tgt_sel[15:2], 2'b00});
                  end else begin
                    intr_cs_base_q <= gbase;
                    intr_cs_limit_q <= glimit;
                    intr_cs_acc_q <= acc;
                    intr_off_q <= intr_gate_off_q;
                    intr_eflags_q <= eflags_q;
                    intr_new_cpl_q <= tdpl;
                    if (tdpl < cpl_q) begin
                      // CPL3 -> ring0: stack switch through the TSS.
                      intr_ph_q <= 4'd5;
                    end else begin
                      // Same-level (CPL0 -> ring0) frame on the current SS:ESP.
                      nslots = 4'd3 + {3'd0, intr_ecode_q};
                      ok = seg_valid_q[2] && !seg_acc_q[2][3] && seg_acc_q[2][1] &&
                           (gpr_q[4] >= ({28'd0, nslots} << 2)) &&
                           ((gpr_q[4] - 32'd1) <= seg_limit_q[2]);
                      if (!ok) begin
                        if (intr_sw_q) begin
                          raise_exc_f(EXC_GP, gcode, 1'b1, insn_start_q);
                        end else if (intr_vec_q != 16'd8) begin
                          df_halt_q <= 1'b0;
                          raise_exc_f(EXC_DF, 32'd0, 1'b1, exc_saved_eip_q);
                        end else begin
                          df_halt_q <= 1'b1;
                          state_q <= S_EXC_HALT;
                        end
                      end else begin
                        intr_frame_base_q <= seg_base_q[2];
                        intr_frame_top_q <= gpr_q[4];
                        intr_nslots_q <= nslots[2:0];
                        intr_slot_q <= 3'd0;
                        intr_ph_q <= 4'd10;
                      end
                    end
                  end
                end
              end
            end
            4'd5: begin
              ok = tr_valid_q &&
                   ((tr_acc_q[3:0] == 4'h9) || (tr_acc_q[3:0] == 4'hB)) &&
                   (tr_limit_q >= 32'h0000_0067);
              if (!ok) begin
                intr_fault_f(EXC_TS, {16'd0, tr_sel_q[15:2], 2'b00});
              end else begin
                mem_raw_read_f(tr_base_q + 32'd4, WIDTH_32);
                intr_ph_q <= 4'd6;
              end
            end
            4'd6: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  intr_esp0_q <= mem_rdata;
                  mem_raw_read_f(tr_base_q + 32'd8, WIDTH_32);
                  intr_ph_q <= 4'd7;
                end
              end
            end
            4'd7: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  ss0_sel = mem_rdata[15:0];
                  if (ss0_sel[15:3] == 13'd0) begin
                    intr_fault_f(EXC_TS, 32'd0);
                  end else if ((ss0_sel[1:0] != 2'd0) || ss0_sel[2] ||
                               (({16'd0, ss0_sel[15:3], 3'b000} + 32'd7) > gdtr_limit_q)) begin
                    intr_fault_f(EXC_TS, {16'd0, ss0_sel[15:2], 2'b00});
                  end else begin
                    intr_ss0_q <= ss0_sel;
                    intr_gdt_addr_q <= gdtr_base_q + {16'd0, ss0_sel[15:3], 3'b000};
                    mem_raw_read_f(gdtr_base_q + {16'd0, ss0_sel[15:3], 3'b000}, WIDTH_32);
                    intr_ph_q <= 4'd8;
                  end
                end
              end
            end
            4'd8: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  intr_d0_q <= mem_rdata;
                  mem_raw_read_f(intr_gdt_addr_q + 32'd4, WIDTH_32);
                  intr_ph_q <= 4'd9;
                end
              end
            end
            4'd9: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else begin
                  gbase = {mem_rdata[31:24], mem_rdata[7:0], intr_d0_q[31:16]};
                  if (mem_rdata[23])
                    glimit = {mem_rdata[19:16], intr_d0_q[15:0], 12'hFFF};
                  else
                    glimit = {12'd0, mem_rdata[19:16], intr_d0_q[15:0]};
                  acc = mem_rdata[15:8];
                  nslots = 4'd5 + {3'd0, intr_ecode_q};
                  fbytes = {26'd0, nslots, 2'b00};
                  ss0_sel = intr_ss0_q;
                  // TSS.ss0 must name a present, writable, DPL0 data segment.
                  ok = acc[7] && acc[4] && !acc[3] && acc[1] && (acc[6:5] == 2'd0);
                  if (!ok || (intr_esp0_q < fbytes) || ((intr_esp0_q - 32'd1) > glimit)) begin
                    intr_fault_f(EXC_TS, {16'd0, ss0_sel[15:2], 2'b00});
                  end else begin
                    intr_ss0_base_q <= gbase;
                    intr_ss0_limit_q <= glimit;
                    intr_ss0_acc_q <= acc;
                    intr_frame_base_q <= gbase;
                    intr_frame_top_q <= intr_esp0_q;
                    intr_nslots_q <= nslots[2:0];
                    intr_slot_q <= 3'd0;
                    intr_ph_q <= 4'd10;
                  end
                end
              end
            end
            4'd10: begin
              // Slots are written from the highest address downward. The
              // contract frame is Intel order from low to high:
              //   outer   : EIP, CS, EFLAGS, oldESP, oldSS [, error code]
              //   same CPL: EIP, CS, EFLAGS [, error code]
              // so slot 0 (top-4) is the first-pushed word.
              if (intr_new_cpl_q < cpl_q) begin
                if (intr_slot_q == 3'd0) wdata = {16'd0, seg_sel_q[2]};
                else if (intr_slot_q == 3'd1) wdata = gpr_q[4];
                else if (intr_slot_q == 3'd2) wdata = pushed_efl;
                else if (intr_slot_q == 3'd3) wdata = {16'd0, seg_sel_q[1]};
                else if (intr_slot_q == 3'd4) wdata = intr_ret_q;
                else wdata = intr_errval_q;
              end else begin
                if (intr_slot_q == 3'd0) wdata = pushed_efl;
                else if (intr_slot_q == 3'd1) wdata = {16'd0, seg_sel_q[1]};
                else if (intr_slot_q == 3'd2) wdata = intr_ret_q;
                else wdata = intr_errval_q;
              end
              waddr = intr_frame_base_q + intr_frame_top_q -
                      (({29'd0, intr_slot_q} + 32'd1) << 2);
              // Stage the frame word; the MMU translates it (paging active)
              // and buffers it until the whole frame is validated.
              mem_stage_write_f(waddr, wdata);
              intr_slot_q <= 3'd1;
              intr_ph_q <= 4'd11;
            end
            4'd11: begin
              if (mem_done) begin
                if (mem_err) begin
                  intr_bus_fail_f();
                end else if ({29'd0, intr_slot_q} >= {29'd0, intr_nslots_q}) begin
                  intr_ph_q <= 4'd12;
                end else begin
                  ns = intr_slot_q;
                  if (intr_new_cpl_q < cpl_q) begin
                    if (ns == 3'd0) nd = {16'd0, seg_sel_q[2]};
                    else if (ns == 3'd1) nd = gpr_q[4];
                    else if (ns == 3'd2) nd = pushed_efl;
                    else if (ns == 3'd3) nd = {16'd0, seg_sel_q[1]};
                    else if (ns == 3'd4) nd = intr_ret_q;
                    else nd = intr_errval_q;
                  end else begin
                    if (ns == 3'd0) nd = pushed_efl;
                    else if (ns == 3'd1) nd = {16'd0, seg_sel_q[1]};
                    else if (ns == 3'd2) nd = intr_ret_q;
                    else nd = intr_errval_q;
                  end
                  waddr = intr_frame_base_q + intr_frame_top_q -
                          (({29'd0, ns} + 32'd1) << 2);
                  intr_slot_q <= ns + 3'd1;
                  mem_stage_write_f(waddr, nd);
                end
              end
            end
            4'd12: begin
              nslots = {1'b0, intr_nslots_q};
              fbytes = {26'd0, nslots, 2'b00};
              nesp = intr_frame_top_q - fbytes;
              write_gpr_f(REG_ESP, nesp, WIDTH_32);
              seg_sel_q[1] <= intr_cs_sel_q;
              seg_base_q[1] <= intr_cs_base_q;
              seg_limit_q[1] <= intr_cs_limit_q;
              seg_acc_q[1] <= intr_cs_acc_q;
              seg_valid_q[1] <= 1'b1;
              code32_q <= 1'b1;
              pc_q <= intr_off_q;
              if (intr_new_cpl_q < cpl_q) begin
                seg_sel_q[2] <= intr_ss0_q;
                seg_base_q[2] <= intr_ss0_base_q;
                seg_limit_q[2] <= intr_ss0_limit_q;
                seg_acc_q[2] <= intr_ss0_acc_q;
                seg_valid_q[2] <= 1'b1;
              end
              cpl_q <= intr_new_cpl_q;
              eflags_q <= newefl;
              shadow_q <= 1'b0;
              if (intr_sw_q) begin
                finish_insn_f();
                trace_eip_q <= intr_ret_q;
              end else begin
                trace_eip_q <= intr_ret_q;
                trace_halt_q <= 1'b0;
                trace_sleep_q <= 1'b0;
                trace_rep_q <= 1'b0;
                trace_iter_last_q <= 1'b0;
                trace_continue_q <= 1'b0;
                dec_active_q <= 1'b0;
                commit_skip_trace_q <= 1'b1;
                state_q <= S_COMMIT;
              end
            end
            default: raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
          endcase
        end

        // ------------------------------------------------------------------
        // Batch 4A: protected-mode 32-bit IRETD descriptor validation and
        // atomic commit. EIP/CS/EFLAGS (and newESP/newSS for an outer return)
        // were already read from the current stack by S_EXEC; that stack is
        // never written. CS is checked first, then SS for an outer return.
        // Any failure leaves CS/SS/ESP/EIP/EFLAGS/CPL unchanged.
        S_IRET: begin
          logic [15:0] cs_sel, ss_sel;
          logic [31:0] base, limit, newefl, oldm;
          logic [7:0]  acc;
          logic [1:0]  tdpl, trpl;
          logic        cs_ok;
          cs_sel = iret_cs_q;
          ss_sel = iret_ss_q;
          base = 32'd0; limit = 32'd0; acc = 8'd0;
          tdpl = 2'd0; trpl = 2'd0; cs_ok = 1'b0;
          oldm = EFLAGS_PM_MASK;
          newefl = (eflags_q & ~oldm) | (iret_efl_q & oldm) | 32'h0000_0002;
          if (cpl_q != 2'd0) begin
            newefl[13:12] = eflags_q[13:12];
            if (cpl_q > eflags_q[13:12]) newefl[FLAG_IF_BIT] = eflags_q[FLAG_IF_BIT];
          end
          case (iret_ph_q)
            4'd0: begin
              if (cs_sel[15:3] == 13'd0) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (cs_sel[2] ||
                           (({16'd0, cs_sel[15:3], 3'b000} + 32'd7) > gdtr_limit_q)) begin
                raise_exc_f(EXC_GP, {16'd0, cs_sel[15:2], 2'b00}, 1'b1, insn_start_q);
              end else begin
                mem_raw_read_f(gdtr_base_q + {16'd0, cs_sel[15:3], 3'b000}, WIDTH_32);
                iret_ph_q <= 4'd4;
              end
            end
            4'd4: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  desc_lo_q <= mem_rdata;
                  mem_raw_read_f(gdtr_base_q + {16'd0, cs_sel[15:3], 3'b000} + 32'd4, WIDTH_32);
                  iret_ph_q <= 4'd5;
                end
              end
            end
            4'd5: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  base = {mem_rdata[31:24], mem_rdata[7:0], desc_lo_q[31:16]};
                  if (mem_rdata[23])
                    limit = {mem_rdata[19:16], desc_lo_q[15:0], 12'hFFF};
                  else
                    limit = {12'd0, mem_rdata[19:16], desc_lo_q[15:0]};
                  acc = mem_rdata[15:8];
                  tdpl = acc[6:5];
                  trpl = cs_sel[1:0];
                  // Same-level: RPL=DPL=CPL. Outer (only ring0->ring3):
                  // RPL=DPL=3 with old CPL=0. RPL=DPL invariant is common.
                  // Target CS must be non-conforming readable code
                  // (S=1, E=1, DC=0, RW=1) with the 32-bit default flag.
                  cs_ok = acc[4] && acc[3] && !acc[2] && acc[1] && mem_rdata[22] &&
                          (trpl == tdpl);
                  if (iret_outer_q) cs_ok = cs_ok && (cpl_q == 2'd0) &&
                                            (trpl == 2'd3) && (tdpl == 2'd3);
                  else              cs_ok = cs_ok && (trpl == cpl_q);
                  if (!acc[7]) begin
                    raise_exc_f(EXC_NP, {16'd0, cs_sel[15:2], 2'b00}, 1'b1, insn_start_q);
                  end else if (!cs_ok || (iret_eip_q > limit)) begin
                    raise_exc_f(EXC_GP, {16'd0, cs_sel[15:2], 2'b00}, 1'b1, insn_start_q);
                  end else begin
                    iret_cs_base_q <= base;
                    iret_cs_limit_q <= limit;
                    iret_cs_acc_q <= acc;
                    if (!iret_outer_q) begin
                      // Same-level return: commit CS, EIP, ESP, EFLAGS atomically.
                      seg_sel_q[1] <= cs_sel;
                      seg_base_q[1] <= base;
                      seg_limit_q[1] <= limit;
                      seg_acc_q[1] <= acc;
                      seg_valid_q[1] <= 1'b1;
                      code32_q <= 1'b1;
                      pc_q <= iret_eip_q;
                      write_gpr_f(REG_ESP, gpr_q[4] + 32'd12, WIDTH_32);
                      eflags_q <= newefl;
                      popf_if_rise_q <= !eflags_q[FLAG_IF_BIT] && newefl[FLAG_IF_BIT];
                      finish_insn_f();
                    end else begin
                      // Outer return: validate newSS before committing anything.
                      if (ss_sel[15:3] == 13'd0) begin
                        raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                      end else if (ss_sel[2] ||
                                   (({16'd0, ss_sel[15:3], 3'b000} + 32'd7) > gdtr_limit_q)) begin
                        raise_exc_f(EXC_SS, {16'd0, ss_sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        mem_raw_read_f(gdtr_base_q + {16'd0, ss_sel[15:3], 3'b000}, WIDTH_32);
                        iret_ph_q <= 4'd6;
                      end
                    end
                  end
                end
              end
            end
            4'd6: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  desc_lo_q <= mem_rdata;
                  mem_raw_read_f(gdtr_base_q + {16'd0, ss_sel[15:3], 3'b000} + 32'd4, WIDTH_32);
                  iret_ph_q <= 4'd7;
                end
              end
            end
            4'd7: begin
              if (mem_done) begin
                if (mem_err) begin
                  raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                end else begin
                  base = {mem_rdata[31:24], mem_rdata[7:0], desc_lo_q[31:16]};
                  if (mem_rdata[23])
                    limit = {mem_rdata[19:16], desc_lo_q[15:0], 12'hFFF};
                  else
                    limit = {12'd0, mem_rdata[19:16], desc_lo_q[15:0]};
                  acc = mem_rdata[15:8];
                  cs_ok = acc[7] && acc[4] && !acc[3] && acc[1] &&
                          (acc[6:5] == 2'd3) && (ss_sel[1:0] == 2'd3);
                  if (!cs_ok || (iret_esp_q > limit)) begin
                    raise_exc_f(EXC_SS, {16'd0, ss_sel[15:2], 2'b00}, 1'b1, insn_start_q);
                  end else begin
                    // All five slots validated: single atomic outer commit.
                    seg_sel_q[1] <= cs_sel;
                    seg_base_q[1] <= iret_cs_base_q;
                    seg_limit_q[1] <= iret_cs_limit_q;
                    seg_acc_q[1] <= iret_cs_acc_q;
                    seg_valid_q[1] <= 1'b1;
                    code32_q <= 1'b1;
                    pc_q <= iret_eip_q;
                    seg_sel_q[2] <= ss_sel;
                    seg_base_q[2] <= base;
                    seg_limit_q[2] <= limit;
                    seg_acc_q[2] <= acc;
                    seg_valid_q[2] <= 1'b1;
                    write_gpr_f(REG_ESP, iret_esp_q, WIDTH_32);
                    cpl_q <= 2'd3;
                    eflags_q <= newefl;
                    popf_if_rise_q <= !eflags_q[FLAG_IF_BIT] && newefl[FLAG_IF_BIT];
                    finish_insn_f();
                  end
                end
              end
            end
            default: raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
          endcase
        end

        // ------------------------------------------------------------------
        // ISA gap batch 3: system instructions. Raw descriptor-table memory
        // accesses and explicit operand accesses share the mem engine and
        // report errors through step_q/mem_done. All descriptor checks are
        // CPL0 flat-model semantics.
        S_SYS: begin
          logic [15:0] sel;
          logic [31:0] idx, tbl_base, tbl_limit, eff, res32;
          logic [7:0]  acc;
          logic [3:0]  ty;
          logic        present, is_sys, conform, priv_ok, ok64, type_ok;
          logic [31:0] tss_limit;
          sel = sys_sel_q;
          idx = {16'd0, sel[15:3], 3'b000};
          tbl_base = sel[2] ? ldt_base_q : gdtr_base_q;
          tbl_limit = sel[2] ? ldt_limit_q : gdtr_limit_q;
          acc = 8'd0;
          ty = 4'd0;
          present = 1'b0;
          is_sys = 1'b0;
          conform = 1'b0;
          priv_ok = 1'b0;
          ok64 = 1'b0;
          type_ok = 1'b0;
          eff = 32'd0;
          res32 = 32'd0;
          tss_limit = 32'd0;
          case (dec.op)
            OP_SLDT, OP_STR: begin
              if (!dec.is_mem) begin
                write_gpr_f({1'b0, dec.rm_f},
                            {16'd0, (dec.op == OP_SLDT) ? ldtr_sel_q : tr_sel_q}, WIDTH_16);
                finish_insn_f();
              end else if (step_q == 3'd0) begin
                if (cr0_q[0] && !seg_xlate_ok_f(dec.seg, ea_off_c, 3'd2, 1'b1)) begin
                  if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                  else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b1;
                  mem_width_req_q <= WIDTH_16;
                  mem_addr_req_q <= seg_base_q[dec.seg] + ea_off_c;
                  mem_wdata_req_q <= {16'd0, (dec.op == OP_SLDT) ? ldtr_sel_q : tr_sel_q};
                  step_q <= 3'd1;
                end
              end else if (mem_done) begin
                if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                else finish_insn_f();
              end
            end

            OP_LLDT, OP_LTR: begin
              if (step_q == 3'd0) begin
                if (!cr0_q[0]) begin
                  raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
                end else if (cpl_q != 2'd0) begin
                  raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else if (!dec.is_mem) begin
                  sys_sel_q <= rm_val_c[15:0];
                  step_q <= 3'd2;
                end else if (!seg_xlate_ok_f(dec.seg, ea_off_c, 3'd2, 1'b0)) begin
                  if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                  else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b0;
                  mem_width_req_q <= WIDTH_16;
                  mem_addr_req_q <= seg_base_q[dec.seg] + ea_off_c;
                  mem_wdata_req_q <= 32'd0;
                  step_q <= 3'd1;
                end
              end else if (step_q == 3'd1) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    sys_sel_q <= mem_rdata[15:0];
                    step_q <= 3'd2;
                  end
                end
              end else if (step_q == 3'd2) begin
                if ((sel[15:3] == 13'd0) && !sel[2]) begin
                  if (dec.op == OP_LLDT) begin
                    ldtr_sel_q <= sel;
                    ldt_base_q <= 32'd0;
                    ldt_limit_q <= 32'd0;
                    ldt_acc_q <= 8'd0;
                    ldt_valid_q <= 1'b0;
                    finish_insn_f();
                  end else begin
                    // Batch 4A LTR: a null source selector is #NP(0).
                    raise_exc_f(EXC_NP, 32'd0, 1'b1, insn_start_q);
                  end
                end else if (sel[2]) begin
                  if (dec.op == OP_LTR)
                    raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                  else
                    raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                end else if (({1'b0, idx} + 33'd7) > {1'b0, gdtr_limit_q}) begin
                  if (dec.op == OP_LTR)
                    raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                  else
                    raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b0;
                  mem_width_req_q <= WIDTH_32;
                  mem_addr_req_q <= gdtr_base_q + idx;
                  mem_wdata_req_q <= 32'd0;
                  step_q <= 3'd3;
                end
              end else if (step_q == 3'd3) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    sys_lo_q <= mem_rdata;
                    mem_start_q <= 1'b1;
                    mem_write_req_q <= 1'b0;
                    mem_width_req_q <= WIDTH_32;
                    mem_addr_req_q <= gdtr_base_q + idx + 32'd4;
                    mem_wdata_req_q <= 32'd0;
                    step_q <= 3'd4;
                  end
                end
              end else if (step_q == 3'd4) begin
                if (mem_done) begin
                  if (mem_err) begin
                    raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  end else begin
                    acc = mem_rdata[15:8];
                    ty = acc[3:0];
                    tss_limit = mem_rdata[23] ?
                                {mem_rdata[19:16], sys_lo_q[15:0], 12'hFFF} :
                                {12'd0, mem_rdata[19:16], sys_lo_q[15:0]};
                    if (dec.op == OP_LLDT) begin
                      type_ok = (!acc[4]) && (ty == 4'h2);
                      if (!acc[7]) begin
                        raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else if (!type_ok) begin
                        raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                      end else begin
                        ldtr_sel_q <= sel;
                        ldt_base_q <= {mem_rdata[31:24], mem_rdata[7:0], sys_lo_q[31:16]};
                        ldt_limit_q <= {12'd0, mem_rdata[19:16], sys_lo_q[15:0]};
                        ldt_acc_q <= acc;
                        ldt_valid_q <= 1'b1;
                        finish_insn_f();
                      end
                    end else if (!acc[7]) begin
                      // Batch 4A LTR: not present -> #NP first.
                      raise_exc_f(EXC_NP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                    end else if (acc[4] || (ty != 4'h9)) begin
                      // Only present 32-bit available TSS descriptors load.
                      raise_exc_f(EXC_GP, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                    end else if (tss_limit < 32'h0000_0067) begin
                      raise_exc_f(EXC_TS, {16'd0, sel[15:2], 2'b00}, 1'b1, insn_start_q);
                    end else begin
                      // Stage the TR hidden cache, then mark the available TSS
                      // busy by writing the type back to the GDT. TR commits
                      // only when the busy write completes.
                      sys_base_q <= {mem_rdata[31:24], mem_rdata[7:0], sys_lo_q[31:16]};
                      sys_limit_q <= tss_limit;
                      sys_acc_q <= acc | 8'h02;
                      mem_start_q <= 1'b1;
                      mem_write_req_q <= 1'b1;
                      mem_width_req_q <= WIDTH_32;
                      mem_addr_req_q <= gdtr_base_q + idx + 32'd4;
                      mem_wdata_req_q <= {mem_rdata[31:16], (acc | 8'h02), mem_rdata[7:0]};
                      step_q <= 3'd5;
                    end
                  end
                end
              end else if (step_q == 3'd5) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    tr_sel_q <= sel;
                    tr_base_q <= sys_base_q;
                    tr_limit_q <= sys_limit_q;
                    tr_acc_q <= sys_acc_q;
                    tr_valid_q <= 1'b1;
                    finish_insn_f();
                  end
                end
              end
            end

            OP_SGDT, OP_SIDT: begin
              if (step_q == 3'd0) begin
                if (cr0_q[0] && (!seg_xlate_ok_f(dec.seg, ea_off_c, 3'd2, 1'b1) ||
                                 !seg_xlate_ok_f(dec.seg, ea_off_c + 32'd2, 3'd4, 1'b1))) begin
                  if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                  else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b1;
                  mem_width_req_q <= WIDTH_16;
                  mem_addr_req_q <= seg_base_q[dec.seg] + ea_off_c;
                  mem_wdata_req_q <= {16'd0, (dec.op == OP_SGDT) ? gdtr_limit_q[15:0] : idtr_limit_q[15:0]};
                  step_q <= 3'd1;
                end
              end else if (step_q == 3'd1) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    mem_start_q <= 1'b1;
                    mem_write_req_q <= 1'b1;
                    mem_width_req_q <= WIDTH_32;
                    mem_addr_req_q <= seg_base_q[dec.seg] + ea_off_c + 32'd2;
                    if (dec.op == OP_SGDT)
                      mem_wdata_req_q <= (dec.width == WIDTH_32) ? gdtr_base_q : {8'h00, gdtr_base_q[23:0]};
                    else
                      mem_wdata_req_q <= (dec.width == WIDTH_32) ? idtr_base_q : {8'h00, idtr_base_q[23:0]};
                    step_q <= 3'd2;
                  end
                end
              end else if (step_q == 3'd2) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else finish_insn_f();
                end
              end
            end

            OP_INVLPG: begin
              if (!cr0_q[0]) begin
                raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
              end else if (cpl_q != 2'd0) begin
                raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else if (!seg_xlate_ok_f(dec.seg, ea_off_c, 3'd1, 1'b0)) begin
                if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
              end else begin
                // S3a-1: validated INVLPG invalidates only the TLB entry whose
                // tag matches linear[31:12] (the TLB ignores the low 12 bits
                // itself). No memory operand is accessed and no architectural
                // register or memory state changes. The cached fetch line is
                // dropped too: a stale prefetched line for the same page must
                // not survive the invalidation.
                tlb_invlpg_q     <= 1'b1;
                tlb_invlpg_vpn_q <= tlb_invlpg_la_c[31:12];
                line_valid_q     <= 1'b0;
                finish_insn_f();
              end
            end

            OP_LAR, OP_LSL, OP_VERR, OP_VERW: begin
              if (step_q == 3'd0) begin
                if (!cr0_q[0]) begin
                  raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
                end else if (!dec.is_mem) begin
                  sys_sel_q <= rm_val_c[15:0];
                  step_q <= 3'd2;
                end else if (!seg_xlate_ok_f(dec.seg, ea_off_c, 3'd2, 1'b0)) begin
                  if (dec.seg == 3'd2) raise_exc_f(EXC_SS, 32'd0, 1'b1, insn_start_q);
                  else                 raise_exc_f(EXC_GP, 32'd0, 1'b1, insn_start_q);
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b0;
                  mem_width_req_q <= WIDTH_16;
                  mem_addr_req_q <= seg_base_q[dec.seg] + ea_off_c;
                  mem_wdata_req_q <= 32'd0;
                  step_q <= 3'd1;
                end
              end else if (step_q == 3'd1) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    sys_sel_q <= mem_rdata[15:0];
                    step_q <= 3'd2;
                  end
                end
              end else if (step_q == 3'd2) begin
                if (((sel[15:3] == 13'd0) && !sel[2]) || (sel[2] && !ldt_valid_q) ||
                    (({1'b0, idx} + 33'd7) > {1'b0, tbl_limit})) begin
                  eflags_q[FLAG_ZF_BIT] <= 1'b0;
                  finish_insn_f();
                end else begin
                  mem_start_q <= 1'b1;
                  mem_write_req_q <= 1'b0;
                  mem_width_req_q <= WIDTH_32;
                  mem_addr_req_q <= tbl_base + idx;
                  mem_wdata_req_q <= 32'd0;
                  step_q <= 3'd3;
                end
              end else if (step_q == 3'd3) begin
                if (mem_done) begin
                  if (mem_err) raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  else begin
                    sys_lo_q <= mem_rdata;
                    mem_start_q <= 1'b1;
                    mem_write_req_q <= 1'b0;
                    mem_width_req_q <= WIDTH_32;
                    mem_addr_req_q <= tbl_base + idx + 32'd4;
                    mem_wdata_req_q <= 32'd0;
                    step_q <= 3'd4;
                  end
                end
              end else if (step_q == 3'd4) begin
                if (mem_done) begin
                  if (mem_err) begin
                    raise_exc_f(EXC_MC, 32'd0, 1'b0, insn_start_q);
                  end else begin
                    acc = mem_rdata[15:8];
                    ty = acc[3:0];
                    present = acc[7];
                    is_sys = !acc[4];
                    conform = acc[3] && acc[2];
                    priv_ok = conform || (sel[1:0] <= acc[6:5]);
                    if (dec.op == OP_VERR) begin
                      ok64 = present && !is_sys && priv_ok && (acc[3] ? acc[1] : 1'b1);
                      eflags_q[FLAG_ZF_BIT] <= ok64;
                    end else if (dec.op == OP_VERW) begin
                      ok64 = present && !is_sys && priv_ok && (!acc[3]) && acc[1];
                      eflags_q[FLAG_ZF_BIT] <= ok64;
                    end else if (dec.op == OP_LAR) begin
                      if (is_sys)
                        type_ok = (ty == 4'h1) || (ty == 4'h2) || (ty == 4'h3) || (ty == 4'h4) ||
                                  (ty == 4'h5) || (ty == 4'h9) || (ty == 4'hB) || (ty == 4'hC);
                      else
                        type_ok = 1'b1;
                      ok64 = present && type_ok && priv_ok;
                      if (ok64) begin
                        if (dec.width == WIDTH_32)
                          res32 = {8'h00, mem_rdata[23:16], mem_rdata[15:8], 8'h00};
                        else
                          res32 = {16'd0, mem_rdata[15:8], 8'h00};
                        write_gpr_f({1'b0, dec.reg_f}, res32, WIDTH_32);
                      end
                      eflags_q[FLAG_ZF_BIT] <= ok64;
                    end else begin
                      // LSL: all code/data segments are valid; system segments
                      // only 16/32-bit TSS (available or busy) and LDT.
                      if (is_sys)
                        type_ok = (ty == 4'h1) || (ty == 4'h2) || (ty == 4'h3) ||
                                  (ty == 4'h9) || (ty == 4'hB);
                      else
                        type_ok = 1'b1;
                      ok64 = present && type_ok && priv_ok;
                      if (mem_rdata[23])
                        eff = {mem_rdata[19:16], sys_lo_q[15:0], 12'hFFF};
                      else
                        eff = {12'd0, mem_rdata[19:16], sys_lo_q[15:0]};
                      if (ok64) begin
                        res32 = (dec.width == WIDTH_32) ? eff : {16'd0, eff[15:0]};
                        write_gpr_f({1'b0, dec.reg_f}, res32, WIDTH_32);
                      end
                      eflags_q[FLAG_ZF_BIT] <= ok64;
                    end
                    finish_insn_f();
                  end
                end
              end
            end

            default: begin
              raise_exc_f(EXC_UD, 32'd0, 1'b0, insn_start_q);
            end
          endcase
        end

        S_EXC: begin
          shadow_q <= 1'b0;
          if (!cr0_q[0]) begin
            state_q <= S_EXC_HALT;
          end else begin
            intr_vec_q <= {8'd0, exc_vec_q};
            intr_ret_q <= exc_saved_eip_q;
            intr_sw_q <= 1'b0;
            intr_ext_q <= 1'b0;
            intr_derived_q <= exc_derived_q;
            intr_ecode_q <= exc_has_err_q;
            intr_errval_q <= exc_err_q;
            intr_cnt_q <= 2'd0;
            intr_ph_q <= 4'd0;
            df_halt_q <= 1'b0;
            step_q <= 3'd0;
            state_q <= S_INTR;
          end
        end

        S_EXC_HALT: begin
          // Wait for reset.
        end

        default: state_q <= S_HALT;
      endcase
      end
    end
  end

endmodule : xianli32_core
