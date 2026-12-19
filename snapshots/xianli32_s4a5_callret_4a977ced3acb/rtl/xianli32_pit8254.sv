// xianli32_pit8254.sv -- 8254-compatible three-channel interval timer.
// ASCII only, synthesizable SystemVerilog, no vendor IP, no initial blocks.
//
// Bus interface (same style as xianli32_uart16550 / xianli32_pic8259):
//   - addr_i[1:0] selects: 0 = channel 0, 1 = channel 1, 2 = channel 2,
//     3 = control word (write only; reads of 3 return 0x00).
//   - Write: cs_i=1, we_i=1 for one clk_i cycle; the register/counter updates
//     on that rising clock edge. A channel data write also reloads that
//     channel's down counter immediately and overrides any clock tick in the
//     same cycle.
//   - Read: cs_i=1, we_i=0; rdata_o is combinational (valid in the same cycle,
//     0x00 when cs_i=0, we_i=1 or addr_i=3). The read side effects (advance
//     the LSB/MSB read pointer, snapshot the counter for a pending counter
//     latch command) take effect on the rising edge of that cycle. Hold the
//     select for exactly one clock per byte read.
//
// Count clock and outputs:
//   - All channels share clk_i and count on clk_i cycles where clk_en_i=1
//     (a tick enable from the upper-level divider). clk_en_i may be tied to 1
//     for an always-counting timer. One tick = one count decrement.
//   - gate_i[c] is sampled on clk_i. Only ticks with gate_i[c]=1 are
//     effective; see the gate behavior below.
//   - out_o[c] is OUT of channel c (registered). irq_o = out_o[0] is the
//     timer interrupt source (mode 0 / mode 4 rising edge at terminal count;
//     mode 2 pulses high; mode 3 square wave).
//
// Control word (write to addr 3), bits 7:0 = SC1 SC0 RW1 RW0 M2 M1 M0 BCD:
//   SC[7:6]: 00 = channel 0, 01 = channel 1, 10 = channel 2, 11 = read-back
//            command (NOT supported, ignored).
//   RW[5:4]: 00 = counter latch command: snapshots the current 16-bit count
//            of the selected channel and selects LSB-first sequential read.
//            01 = access mode LSB only: write loads the low byte, high byte 0.
//            10 = access mode MSB only: write loads the high byte, low byte 0.
//            11 = access mode LSB then MSB: first write is latched in an
//                 internal temporary byte and updates the counter immediately
//                 (high byte 0, not yet reloaded); the second write loads the
//                 full 16-bit count and reloads the counter. Do not read back
//                 between the two writes of one load.
//   M[3:1]:  000 = mode 0, interrupt on terminal count.
//            010 = mode 2, rate generator (divide by N).
//            011 = mode 3, square wave.
//            100 = mode 4, software triggered strobe (single rising OUT edge).
//            110 behaves as mode 2, 111 behaves as mode 3 (as on the 8254).
//            Mode 1 (001) and mode 5 (101) are NOT supported; a control write
//            with one of those modes is ignored.
//   BCD[0]:  ignored; BCD counting is NOT supported, all counts are binary.
//   Mode-set writes reset the channel's write sequence and force OUT to its
//   initial level (low for modes 0/4, high for modes 2/3); the counter keeps
//   its current value until a data write loads it. Count value 0x0000 means
//   65536 decrements; the 16-bit down counter wraps through 0.
//
// Timing of each mode (N = loaded count, tick = clk_i edge with clk_en_i=1
// and gate open; OUT changes on the tick edge, i.e. registered outputs are
// visible from the next clk_i cycle):
//   mode 0: OUT goes low when a count is written (control write sets it low,
//     data write loads low). Counter decrements once per tick; the tick at
//     which the counter is 1 sets OUT high and the counter wraps to 0. OUT
//     then stays high until a new count is written. No auto-reload.
//   mode 2: OUT is high after a count write. The first tick drives OUT low;
//     the counter decrements each tick and reloads N when it is 1; that
//     terminal tick also drives OUT high for exactly one tick period. Period
//     = N ticks, OUT low for N-1 ticks, high for 1 tick (N=1: always high,
//     N=0: period 65536).
//   mode 3: OUT is high after a count write. The channel keeps a half-period
//     counter: OUT stays high for ceil(N/2) ticks, then low for floor(N/2)
//     ticks, then repeats (N=0: high 32768, low 32768; odd N: the high half
//     is one tick longer). OUT is a registered square wave; the 16-bit
//     counter also decrements for readback purposes but does not time OUT.
//   mode 4: OUT is low after a count write (control or data). On the tick at
//     which the counter is 1 OUT goes high and the counter reloads N; it then
//     keeps counting (decrementing, wrapping) and stays high until the next
//     count write. The strobe is a single rising edge; OUT stays high after
//     it (an edge-sensitive interrupt input sees exactly one edge per load).
//
// Gate behavior (simplified, see gate_i):
//   - A tick is ignored while gate_i[c]=0. Modes 0 and 4 hold the counter and
//     OUT. Modes 2 and 3 force OUT high (inactive) while gate is low.
//   - For modes 2 and 3 only, the first tick with gate_i=1 after a tick with
//     gate_i=0 is a rising-GATE restart tick: it does not decrement; mode 2
//     reloads the counter from N and drives OUT high, mode 3 reloads the half
//     counter to ceil(N/2) and drives OUT high (start of the square wave).
//     Ticks after that count normally.
//   - Modes 0 and 4 count on every tick with gate_i=1 (including the first
//     one after gate was low) and hold while gate_i=0.
//   - After reset gate_d_q is 0, so the first tick of modes 2/3 always acts
//     as a gate-rise restart tick (harmless right after a count write).
//
// Readback:
//   - A physical read of a channel returns the latch_q snapshot: the low byte
//     when the read pointer is LSB and the high byte when it is MSB; the
//     pointer toggles LSB->MSB->LSB on each read of that channel.
//   - The snapshot register latch_q loads the live counter on every clk_i
//     edge at which latch_arm_q is already 1, i.e. starting with the first
//     edge after the latch command was written. With the usual bus timing
//     (>= 1 idle clock between accesses, clk_en_i low during bus cycles) the
//     value read is the counter as it stood right after the latch command.
//     The snapshot keeps tracking the counter on each edge while armed
//     (a new latch command re-arms it); the arm is cleared at the edge where
//     the MSB byte is read (that edge may still refresh latch_q). Repeated
//     LSB/MSB pairs without a new latch command return the same frozen value.
//   - Data writes and mode-set control writes also clear the arm and (re)start
//     the read pointer at LSB.
//   - Reading a channel that was never latched returns the last snapshot
//     (reset value 0x0000).
//
// Reset (rst_ni low, asynchronous): all counters/temps/OUT=1 and pointers
// cleared; channels reset to mode 2, access mode LSB-then-MSB, OUT high.

`ifndef XIANLI32_PIT8254_SV
`define XIANLI32_PIT8254_SV

module xianli32_pit8254 (
  input  logic       clk_i,
  input  logic       rst_ni,
  // CPU register bus
  input  logic       cs_i,
  input  logic       we_i,
  input  logic [1:0] addr_i,
  input  logic [7:0] wdata_i,
  output logic [7:0] rdata_o,
  // Count tick enable (shared by all channels)
  input  logic       clk_en_i,
  // GATE pins, active high
  input  logic [2:0] gate_i,
  // OUT pins; irq_o mirrors channel 0 OUT
  output logic [2:0] out_o,
  output logic       irq_o
);

  // Number of ticks OUT is high in the first half of a mode 3 period.
  function automatic logic [15:0] hi_ticks(input logic [15:0] r);
    begin
      if (r == 16'h0000) hi_ticks = 16'h8000;          // N = 65536
      else               hi_ticks = r[15:1] + {15'd0, r[0]};  // ceil(r / 2)
    end
  endfunction

  // Number of ticks OUT is low in the second half of a mode 3 period.
  function automatic logic [15:0] lo_ticks(input logic [15:0] r);
    begin
      lo_ticks = (r == 16'h0000) ? 16'h8000 : {1'b0, r[15:1]};
    end
  endfunction

  // -------------------------------------------------------------------
  // State
  // -------------------------------------------------------------------
  logic [15:0] count_q [0:2];
  logic [15:0] reload_q [0:2];
  logic [15:0] latch_q [0:2];
  logic [7:0]  cr_q [0:2];      // write holding byte for LSB-then-MSB
  logic [15:0] hc_q [0:2];      // mode 3 half-period ticks remaining
  logic [2:0]  mode_q [0:2];    // mode number 0/2/3/4 (3 bits to hold 4)
  logic [1:0]  rw_q [0:2];
  logic [2:0]  wr_state_q;      // 1 = low byte written, high byte expected
  logic [2:0]  read_msb_q;      // 0 = next read is LSB, 1 = next read is MSB
  logic [2:0]  latch_arm_q;     // counter latch command pending
  logic [2:0]  gate_d_q;        // GATE value at the previous tick
  logic [2:0]  out_q;

  // -------------------------------------------------------------------
  // Bus decode
  // -------------------------------------------------------------------
  logic       wr, rd;
  logic [2:0] wr_data;
  logic [2:0] rd_data;
  logic       wr_ctrl;
  logic [2:0] ctrl_ch;

  assign wr = cs_i && we_i;
  assign rd = cs_i && !we_i;

  assign wr_data[0] = wr && (addr_i == 2'd0);
  assign wr_data[1] = wr && (addr_i == 2'd1);
  assign wr_data[2] = wr && (addr_i == 2'd2);
  assign rd_data[0] = rd && (addr_i == 2'd0);
  assign rd_data[1] = rd && (addr_i == 2'd1);
  assign rd_data[2] = rd && (addr_i == 2'd2);
  assign wr_ctrl    = wr && (addr_i == 2'd3);

  always_comb begin
    ctrl_ch = 3'b000;
    if (wr_ctrl) begin
      case (wdata_i[7:6])
        2'd0:    ctrl_ch = 3'b001;
        2'd1:    ctrl_ch = 3'b010;
        2'd2:    ctrl_ch = 3'b100;
        default: ctrl_ch = 3'b000;
      endcase
    end
  end

  // -------------------------------------------------------------------
  // Channel state update
  // -------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int c = 0; c < 3; c = c + 1) begin
        count_q[c]  <= 16'h0000;
        reload_q[c] <= 16'h0000;
        latch_q[c]  <= 16'h0000;
        cr_q[c]     <= 8'h00;
        hc_q[c]     <= 16'h0000;
        mode_q[c]   <= 3'd2;
        rw_q[c]     <= 2'b11;
      end
      wr_state_q  <= 3'b000;
      read_msb_q  <= 3'b000;
      latch_arm_q <= 3'b000;
      gate_d_q    <= 3'b000;
      out_q       <= 3'b111;
    end else begin
      for (int c = 0; c < 3; c = c + 1) begin
        // ---- read side effects ----
        if (rd_data[c]) begin
          if (!read_msb_q[c]) begin
            read_msb_q[c] <= 1'b1;
          end else begin
            read_msb_q[c] <= 1'b0;
            latch_arm_q[c] <= 1'b0;
          end
        end
        // ---- control word write ----
        if (wr_ctrl && ctrl_ch[c]) begin
          if (wdata_i[5:4] == 2'b00) begin
            // Counter latch command: snapshot now, read pointer to LSB.
            latch_arm_q[c] <= 1'b1;
            read_msb_q[c]  <= 1'b0;
            wr_state_q[c]  <= 1'b0;
          end else begin
            case (wdata_i[3:1])
              3'b010: begin
                mode_q[c]      <= 3'd2;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b1;
              end
              3'b011: begin
                mode_q[c]      <= 3'd3;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b1;
              end
              3'b100: begin
                mode_q[c]      <= 3'd4;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b0;
              end
              3'b110: begin
                mode_q[c]      <= 3'd2;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b1;
              end
              3'b111: begin
                mode_q[c]      <= 3'd3;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b1;
              end
              3'b000: begin
                mode_q[c]      <= 3'd0;
                rw_q[c]        <= wdata_i[5:4];
                latch_arm_q[c] <= 1'b0;
                wr_state_q[c]  <= 1'b0;
                out_q[c]       <= 1'b0;
              end
              default: begin
                // 001 (mode 1), 101 (mode 5) and 3'b001-style values: ignored.
              end
            endcase
          end
        end

        // ---- channel data write: load / reload counter immediately ----
        if (wr_data[c]) begin
          latch_arm_q[c] <= 1'b0;
          case (rw_q[c])
            2'b01: begin
              count_q[c]  <= {8'h00, wdata_i};
              reload_q[c] <= {8'h00, wdata_i};
              if (mode_q[c] == 3'd3) hc_q[c] <= hi_ticks({8'h00, wdata_i});
              if ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3)) out_q[c] <= 1'b1;
              else out_q[c] <= 1'b0;
            end
            2'b10: begin
              count_q[c]  <= {wdata_i, 8'h00};
              reload_q[c] <= {wdata_i, 8'h00};
              if (mode_q[c] == 3'd3) hc_q[c] <= hi_ticks({wdata_i, 8'h00});
              if ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3)) out_q[c] <= 1'b1;
              else out_q[c] <= 1'b0;
            end
            2'b11: begin
              if (!wr_state_q[c]) begin
                cr_q[c]     <= wdata_i;
                count_q[c]  <= {8'h00, wdata_i};
                wr_state_q[c] <= 1'b1;
                if ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3)) out_q[c] <= 1'b1;
                else out_q[c] <= 1'b0;
              end else begin
                cr_q[c]     <= wdata_i;
                count_q[c]  <= {wdata_i, cr_q[c]};
                reload_q[c] <= {wdata_i, cr_q[c]};
                wr_state_q[c] <= 1'b0;
                if (mode_q[c] == 3'd3) hc_q[c] <= hi_ticks({wdata_i, cr_q[c]});
                if ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3)) out_q[c] <= 1'b1;
                else out_q[c] <= 1'b0;
              end
            end
            default: begin
              // rw=00 cannot be stored; no write.
            end
          endcase
        end

        // ---- counter latch snapshot (pre-edge counter and arm state) ----
        if (latch_arm_q[c]) latch_q[c] <= count_q[c];

        // ---- GATE history and counting ----
        if (clk_en_i) begin
          gate_d_q[c] <= gate_i[c];
          if (!wr_data[c]) begin
            if (!gate_i[c]) begin
              // Gate closed: pause. Modes 0/4 hold counter and OUT.
              if ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3)) out_q[c] <= 1'b1;
            end else if (!gate_d_q[c] && ((mode_q[c] == 3'd2) || (mode_q[c] == 3'd3))) begin
              // Rising GATE on a mode 2/3 channel: synchronous restart.
              if (mode_q[c] == 3'd2) begin
                count_q[c] <= reload_q[c];
                out_q[c]   <= 1'b1;
              end else begin
                hc_q[c]  <= hi_ticks(reload_q[c]);
                out_q[c] <= 1'b1;
              end
            end else begin
              case (mode_q[c])
                3'd0: begin
                  count_q[c] <= count_q[c] - 16'd1;
                  if (count_q[c] == 16'd1) out_q[c] <= 1'b1;
                end
                3'd4: begin
                  if (count_q[c] == 16'd1) begin
                    count_q[c] <= reload_q[c];
                    out_q[c]   <= 1'b1;
                  end else begin
                    count_q[c] <= count_q[c] - 16'd1;
                  end
                end
                3'd2: begin
                  if (count_q[c] == 16'd1) begin
                    count_q[c] <= reload_q[c];
                    out_q[c]   <= 1'b1;
                  end else begin
                    count_q[c] <= count_q[c] - 16'd1;
                    out_q[c]   <= 1'b0;
                  end
                end
                default: begin
                  // mode 3: registered square wave from the half counter
                  if (out_q[c]) begin
                    if (hc_q[c] == 16'd1) begin
                      if (lo_ticks(reload_q[c]) == 16'd0) begin
                        hc_q[c]  <= hi_ticks(reload_q[c]);
                        out_q[c] <= 1'b1;
                      end else begin
                        hc_q[c]  <= lo_ticks(reload_q[c]);
                        out_q[c] <= 1'b0;
                      end
                    end else begin
                      hc_q[c] <= hc_q[c] - 16'd1;
                    end
                  end else begin
                    if (hc_q[c] == 16'd1) begin
                      hc_q[c]  <= hi_ticks(reload_q[c]);
                      out_q[c] <= 1'b1;
                    end else begin
                      hc_q[c] <= hc_q[c] - 16'd1;
                    end
                  end
                end
              endcase
            end
          end
        end
      end
    end
  end

  // -------------------------------------------------------------------
  // Outputs
  // -------------------------------------------------------------------
  assign out_o = out_q;
  assign irq_o = out_q[0];

  always_comb begin
    rdata_o = 8'h00;
    if (rd) begin
      case (addr_i)
        2'd0: rdata_o = read_msb_q[0] ? latch_q[0][15:8] : latch_q[0][7:0];
        2'd1: rdata_o = read_msb_q[1] ? latch_q[1][15:8] : latch_q[1][7:0];
        2'd2: rdata_o = read_msb_q[2] ? latch_q[2][15:8] : latch_q[2][7:0];
        default: rdata_o = 8'h00;
      endcase
    end
  end

endmodule : xianli32_pit8254

`endif // XIANLI32_PIT8254_SV
