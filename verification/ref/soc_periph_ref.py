#!/usr/bin/env python3
"""Independent reference model for verification-B (PIC 8259A pair, PIT 8254
channel 0, 16550 UART) and log checkers for the xianli32_soc monitor.

Written from the documented Intel peripheral behaviour / the task contract;
it is NOT generated from the RTL and contains no DUT readback of expected
values. The model is driven only by external stimulus: byte port writes and
reads accepted on the CPU I/O bus, the CPU's int_ack pulse, and the serial
input pin waveform. From those it predicts port read data, the three
interrupt lines and the PIC vector, cycle by cycle.
"""


def lowest_set(bits, default=7):
    for i in range(8):
        if (bits >> i) & 1:
            return i
    return default


# =====================================================================
# PIC 8259A pair
# =====================================================================
class _Pic8259:
    def __init__(self, is_slave):
        self.is_slave = is_slave
        self.vec_hi = 0x0E if is_slave else 0x01
        self.reset()

    def reset(self):
        self.irr = 0
        self.isr = 0
        self.imr = 0
        self.pin_d = 0
        self.vec_hi = 0x0E if self.is_slave else 0x01
        self.cascade = 0
        self.icw3 = 0
        self.lt = 0
        self.sngl = 0
        self.ic4 = 0
        self.aeoi = 0
        self.sfnm = 0
        self.read_isr = 0
        self.phase = 0
        self.ready = 0


class Pic8259Pair:
    def __init__(self):
        self.m = _Pic8259(False)
        self.s = _Pic8259(True)

    def eval(self, irq_lines):
        """Combinational outputs from current state + external IRQ lines."""
        m, s = self.m, self.s
        pins = [irq_lines.get(i, 0) for i in range(8)]
        irq = sum((p & 1) << i for i, p in enumerate(pins))
        cascade_en = (m.ready and not m.sngl and m.cascade)
        # slave
        s_pin = irq
        s_eff = (s_pin & ~s.isr & 0xFF) if s.lt else s.irr
        s_req = s_eff & ~s.imr & 0xFF
        s_block = 0
        for j in range(8):
            if s.isr & ((1 << (j + 1)) - 1):
                s_block |= (1 << j)
        s_cand = s_req & ~s_block & 0xFF
        s_has_req = bool(s.ready and s_cand)
        s_idx = lowest_set(s_cand)
        s_rising = s_pin & ~s.pin_d & 0xFF
        # master
        if cascade_en:
            m_pin = (irq & 0xFB) | ((1 if s_has_req else 0) << 2)
        else:
            m_pin = irq
        m_eff = (m_pin & ~m.isr & 0xFF) if m.lt else m.irr
        m_req = m_eff & ~m.imr & 0xFF
        m_block = 0
        for j in range(8):
            if m.isr & ((1 << (j + 1)) - 1):
                m_block |= (1 << j)
        m_cand = m_req & ~m_block & 0xFF
        if m.sfnm and cascade_en:
            if m_req & 0x04:
                m_cand = (m_cand & ~0x04) | (0x04 if not (m_block & 0x02) else 0)
        m_has_req = bool(m.ready and m_cand)
        m_idx = lowest_set(m_cand)
        m_rising = m_pin & ~m.pin_d & 0xFF
        cascade_sel = bool(m_has_req and m_idx == 2 and cascade_en)
        slave_resp = bool(s_has_req and s.icw3 == 2)
        s_vec = ((s.vec_hi << 3) | s_idx) if slave_resp else ((s.vec_hi << 3) | 7)
        m_vec = s_vec if cascade_sel else ((m.vec_hi << 3) | m_idx)
        return {
            "irq": irq, "s_pin": s_pin, "s_has_req": s_has_req, "s_idx": s_idx,
            "s_rising": s_rising, "s_cand": s_cand,
            "cascade_en": cascade_en, "m_pin": m_pin, "m_has_req": m_has_req,
            "m_idx": m_idx, "m_rising": m_rising, "m_cand": m_cand,
            "cascade_sel": cascade_sel, "slave_resp": slave_resp,
            "has_req": m_has_req, "vec": m_vec,
        }

    def read(self, dev, a0, irq_lines):
        p = self.m if dev == 0 else self.s
        ev = self.eval(irq_lines)
        if a0 == 1:
            return p.imr
        if p.read_isr:
            return p.isr
        if p.lt:
            pin = ev["m_pin"] if dev == 0 else ev["s_pin"]
            return pin & ~p.isr & 0xFF
        return p.irr

    def clock_edge(self, irq_lines, ack, write=None):
        m, s = self.m, self.s
        ev = self.eval(irq_lines)
        m_ack_fire = bool(ack and ev["m_has_req"])
        m_ack_casc = bool(m_ack_fire and ev["cascade_sel"])
        s_ack_fire = bool(m_ack_casc and ev["slave_resp"])

        # ---- next state, master ----
        m_icw1 = False
        m_eoi_clear_mask = 0
        if write is not None and write[0] == 0:
            a0, val = write[1], write[2] & 0xFF
            if a0 == 1:
                if m.phase == 1:
                    m.vec_hi = (val >> 3) & 0x1F
                    if m.sngl:
                        m.phase = 3 if m.ic4 else 0
                        if not m.ic4:
                            m.ready = 1
                    else:
                        m.phase = 2
                elif m.phase == 2:
                    m.cascade = (val >> 2) & 1
                    m.phase = 3 if m.ic4 else 0
                    if not m.ic4:
                        m.ready = 1
                elif m.phase == 3:
                    m.aeoi = (val >> 1) & 1
                    m.sfnm = (val >> 4) & 1
                    m.phase = 0
                    m.ready = 1
                else:
                    m.imr = val
            else:
                if val & 0x10:
                    m_icw1 = True
                    m.irr = 0
                    m.isr = 0
                    m.imr = 0
                    m.ready = 0
                    m.lt = (val >> 3) & 1
                    m.sngl = (val >> 1) & 1
                    m.ic4 = val & 1
                    m.read_isr = 0
                    m.cascade = 0
                    m.aeoi = 0
                    m.sfnm = 0
                    m.vec_hi = 0x01
                    m.phase = 1
                elif (val & 0x08) == 0:
                    cmd = (val >> 5) & 0x07
                    if cmd == 0x01:
                        m_eoi_clear_mask = 1 << lowest_set(m.isr)
                    elif cmd == 0x03:
                        m_eoi_clear_mask = 1 << (val & 0x07)
                else:
                    if val & 0x02:
                        m.read_isr = val & 0x01
        m_irr_next = m.irr
        m_isr_next = m.isr
        if m_icw1:
            m_irr_next = 0
            m_isr_next = 0
        else:
            if m_ack_fire:
                m_irr_next &= ~(1 << ev["m_idx"]) & 0xFF
            if m.ready and not m.lt:
                m_irr_next |= ev["m_rising"]
            m_isr_next &= ~m_eoi_clear_mask & 0xFF
            if m_ack_fire and not m.aeoi:
                m_isr_next |= (1 << ev["m_idx"]) & 0xFF
        m.irr = m_irr_next & 0xFF
        m.isr = m_isr_next & 0xFF
        m.pin_d = ev["m_pin"] & 0xFF

        # ---- next state, slave ----
        s_icw1 = False
        s_eoi_clear_mask = 0
        if write is not None and write[0] == 1:
            a0, val = write[1], write[2] & 0xFF
            if a0 == 1:
                if s.phase == 1:
                    s.vec_hi = (val >> 3) & 0x1F
                    if s.sngl:
                        s.phase = 3 if s.ic4 else 0
                        if not s.ic4:
                            s.ready = 1
                    else:
                        s.phase = 2
                elif s.phase == 2:
                    s.icw3 = val & 0x07
                    s.phase = 3 if s.ic4 else 0
                    if not s.ic4:
                        s.ready = 1
                elif s.phase == 3:
                    s.aeoi = (val >> 1) & 1
                    s.phase = 0
                    s.ready = 1
                else:
                    s.imr = val
            else:
                if val & 0x10:
                    s_icw1 = True
                    s.irr = 0
                    s.isr = 0
                    s.imr = 0
                    s.ready = 0
                    s.lt = (val >> 3) & 1
                    s.sngl = (val >> 1) & 1
                    s.ic4 = val & 1
                    s.read_isr = 0
                    s.icw3 = 0
                    s.aeoi = 0
                    s.sfnm = 0
                    s.vec_hi = 0x0E
                    s.phase = 1
                elif (val & 0x08) == 0:
                    cmd = (val >> 5) & 0x07
                    if cmd == 0x01:
                        s_eoi_clear_mask = 1 << lowest_set(s.isr)
                    elif cmd == 0x03:
                        s_eoi_clear_mask = 1 << (val & 0x07)
                else:
                    if val & 0x02:
                        s.read_isr = val & 0x01
        s_irr_next = s.irr
        s_isr_next = s.isr
        if s_icw1:
            s_irr_next = 0
            s_isr_next = 0
        else:
            if s_ack_fire:
                s_irr_next &= ~(1 << ev["s_idx"]) & 0xFF
            if s.ready and not s.lt:
                s_irr_next |= ev["s_rising"]
            s_isr_next &= ~s_eoi_clear_mask & 0xFF
            if s_ack_fire and not s.aeoi:
                s_isr_next |= (1 << ev["s_idx"]) & 0xFF
        s.irr = s_irr_next & 0xFF
        s.isr = s_isr_next & 0xFF
        s.pin_d = ev["s_pin"] & 0xFF


# =====================================================================
# PIT 8254 channel 0 (modes 0, 2, 4 modeled; other channels ignored)
# =====================================================================
class Pit8254:
    def __init__(self):
        self.mode = 2
        self.rw = 3
        self.wr_state = 0
        self.cr_low = 0
        self.count = 0
        self.reload = 0
        self.latch = 0
        self.read_msb = 0
        self.latch_arm = 0
        self.out = 1
        self.hc = 0
        self.gate_d = 0
        self._wr = None
        self._rd = None

    def write(self, addr, val):
        self._wr = (addr & 3, val & 0xFF)

    def read(self, addr):
        self._rd = addr & 3
        if self._rd in (0, 1):
            return ((self.latch >> 8) & 0xFF) if self.read_msb else (self.latch & 0xFF)
        return 0

    def clock_edge(self, tick):
        old = {
            "count": self.count, "reload": self.reload, "mode": self.mode,
            "rw": self.rw, "wr_state": self.wr_state, "cr": self.cr_low,
            "latch_arm": self.latch_arm, "read_msb": self.read_msb,
            "out": self.out, "hc": self.hc, "gate_d": getattr(self, "gate_d", 0),
        }
        st = dict(old)
        wr, rd = self._wr, self._rd
        self._wr = None
        self._rd = None
        wr_ctrl = wr is not None and wr[0] == 3
        wr_data = wr is not None and wr[0] == 0

        def hi(r):
            return 0x8000 if r == 0 else ((r >> 1) + (r & 1))

        def lo(r):
            return 0x8000 if r == 0 else (r >> 1)

        # 1) read side effects
        if rd is not None and rd in (0, 1):
            if old["read_msb"]:
                st["read_msb"] = 0
                st["latch_arm"] = 0
            else:
                st["read_msb"] = 1
        # 2) control word write
        if wr_ctrl:
            val = wr[1]
            sc = (val >> 6) & 3
            rw_w = (val >> 4) & 3
            mode_w = (val >> 1) & 7
            if sc != 3:
                if rw_w == 0:
                    st["latch_arm"] = 1
                    st["read_msb"] = 0
                    st["wr_state"] = 0
                else:
                    canon = {2: 2, 6: 2, 3: 3, 7: 3, 4: 4, 0: 0}.get(mode_w)
                    if canon is not None:
                        st["mode"] = canon
                        st["rw"] = rw_w
                        st["latch_arm"] = 0
                        st["wr_state"] = 0
                        st["out"] = 1 if canon in (2, 3) else 0
        # 3) channel data write (takes the pre-edge mode / rw)
        if wr_data and old["rw"] != 0:
            val = wr[1]
            st["latch_arm"] = 0
            rw_o, mode_o = old["rw"], old["mode"]
            if rw_o == 1:
                st["count"] = val
                st["reload"] = val
                if mode_o == 3:
                    st["hc"] = hi(val)
                st["out"] = 1 if mode_o in (2, 3) else 0
            elif rw_o == 2:
                st["count"] = (val << 8) & 0xFFFF
                st["reload"] = (val << 8) & 0xFFFF
                if mode_o == 3:
                    st["hc"] = hi((val << 8) & 0xFFFF)
                st["out"] = 1 if mode_o in (2, 3) else 0
            elif rw_o == 3:
                if old["wr_state"] == 0:
                    st["cr"] = val
                    st["count"] = val
                    st["wr_state"] = 1
                    st["out"] = 1 if mode_o in (2, 3) else 0
                else:
                    full = ((val << 8) | old["cr"]) & 0xFFFF
                    st["cr"] = val
                    st["count"] = full
                    st["reload"] = full
                    st["wr_state"] = 0
                    if mode_o == 3:
                        st["hc"] = hi(full)
                    st["out"] = 1 if mode_o in (2, 3) else 0
        # 4) counter latch snapshot (pre-edge counter and arm state)
        if old["latch_arm"]:
            self.latch = old["count"] & 0xFFFF
        # 5) GATE history and counting (pre-edge mode / reload / counter)
        if tick:
            st["gate_d"] = 1
            if not wr_data:
                m = old["mode"]
                if old["gate_d"] == 0 and m in (2, 3):
                    if m == 2:
                        st["count"] = old["reload"]
                        st["out"] = 1
                    else:
                        st["hc"] = hi(old["reload"])
                        st["out"] = 1
                elif m == 0:
                    st["count"] = (old["count"] - 1) & 0xFFFF
                    if old["count"] == 1:
                        st["out"] = 1
                elif m == 4:
                    if old["count"] == 1:
                        st["count"] = old["reload"]
                        st["out"] = 1
                    else:
                        st["count"] = (old["count"] - 1) & 0xFFFF
                elif m == 2:
                    if old["count"] == 1:
                        st["count"] = old["reload"]
                        st["out"] = 1
                    else:
                        st["count"] = (old["count"] - 1) & 0xFFFF
                        st["out"] = 0
                else:  # mode 3 registered square wave
                    if old["out"]:
                        if old["hc"] == 1:
                            if lo(old["reload"]) == 0:
                                st["hc"] = hi(old["reload"])
                                st["out"] = 1
                            else:
                                st["hc"] = lo(old["reload"])
                                st["out"] = 0
                        else:
                            st["hc"] = (old["hc"] - 1) & 0xFFFF
                    else:
                        if old["hc"] == 1:
                            st["hc"] = hi(old["reload"])
                            st["out"] = 1
                        else:
                            st["hc"] = (old["hc"] - 1) & 0xFFFF
        self.count = st["count"] & 0xFFFF
        self.reload = st["reload"] & 0xFFFF
        self.mode = st["mode"]
        self.rw = st["rw"]
        self.wr_state = st["wr_state"]
        self.cr_low = st["cr"] & 0xFF
        self.latch_arm = st["latch_arm"]
        self.read_msb = st["read_msb"]
        self.out = st["out"] & 1
        self.hc = st["hc"] & 0xFFFF
        self.gate_d = st["gate_d"]


# =====================================================================
# 16550 UART (FIFO mode, 8N1-oriented model as used by the SoC wiring)
# =====================================================================
class Uart16550:
    def __init__(self, default_divisor=12):
        self.def_div = default_divisor
        self._wr = None
        self._rd = None
        self.reset()

    def reset(self):
        self.lcr = 0x03
        self.ier = 0
        self.mcr = 0
        self.scr = 0
        self.fifo_en = 0
        self.div = self.def_div & 0xFFFF
        self.dll = self.div & 0xFF
        self.dlm = (self.div >> 8) & 0xFF
        self.tick_cnt = 0
        self.tx_fifo = [0] * 16
        self.tx_wr_ptr = 0
        self.tx_rd_ptr = 0
        self.tx_count = 0
        self.tx_state = 0  # 0 idle, 1 active
        self.tx_shift = 0x1FF
        self.tx_bits_left = 0
        self.tx_tick_cnt = 0
        self.txd_q = 1
        self.rx_sync = 0b11
        self.rx_state = 0
        self.rx_tick_cnt = 0
        self.rx_bit_idx = 0
        self.rx_shift = 0
        self.rx_fifo = [0] * 16
        self.rx_wr_ptr = 0
        self.rx_rd_ptr = 0
        self.rx_count = 0
        self.oe = 0
        self.fe = 0
        self.bi = 0
        self.thre_pending = 0
        self.msr_line_q = 0
        self.msr_delta = 0
        self._wr = None
        self._rd = None

    # ---- combinational helpers on current state ----
    def _dlab(self):
        return (self.lcr >> 7) & 1

    def _tick_limit(self):
        return 0xFFFF if self.div == 0 else (self.div - 1) & 0xFFFF

    def _msr_line(self):
        if self.mcr & 0x10:
            return (((self.mcr >> 3) & 1) << 3) | (((self.mcr >> 2) & 1) << 2) | \
                   ((self.mcr & 1) << 1) | ((self.mcr >> 1) & 1)
        return 0

    def irq_val(self):
        rls = bool((self.ier & 0x04) and (self.oe or self.fe or self.bi))
        rda = bool((self.ier & 0x01) and self.rx_count != 0)
        thre = bool((self.ier & 0x02) and self.tx_count == 0 and self.thre_pending)
        msi = bool((self.ier & 0x08) and self.msr_delta)
        return rls or rda or thre or msi

    def iir_val(self):
        bits = 0b1100 if self.fifo_en else 0b0000
        if (self.ier & 0x04) and (self.oe or self.fe or self.bi):
            return (bits << 4) | 0x06
        if (self.ier & 0x01) and self.rx_count != 0:
            return (bits << 4) | 0x04
        if (self.ier & 0x02) and self.tx_count == 0 and self.thre_pending:
            return (bits << 4) | 0x02
        if (self.ier & 0x08) and self.msr_delta:
            return (bits << 4) | 0x00
        return (bits << 4) | 0x01

    def lsr_val(self):
        thre = self.tx_count == 0
        return (((1 if (self.fifo_en and (self.fe or self.bi)) else 0) << 7) |
                ((1 if (self.tx_state == 0 and thre) else 0) << 6) |
                ((1 if thre else 0) << 5) |
                ((1 if self.bi else 0) << 4) |
                ((1 if self.fe else 0) << 3) |
                ((1 if self.oe else 0) << 1) |
                (1 if self.rx_count != 0 else 0))

    def write(self, addr, val):
        self._wr = (addr & 7, val & 0xFF)

    def read(self, addr):
        addr &= 7
        self._rd = addr
        dlab = self._dlab()
        if addr == 0:
            if dlab:
                return self.div & 0xFF
            return self.rx_fifo[self.rx_rd_ptr] if self.rx_count != 0 else 0
        if addr == 1:
            if dlab:
                return (self.div >> 8) & 0xFF
            return self.ier & 0x0F
        if addr == 2:
            return self.iir_val()
        if addr == 3:
            return self.lcr
        if addr == 4:
            return self.mcr & 0x1F
        if addr == 5:
            return self.lsr_val()
        if addr == 6:
            return ((self._msr_line() << 4) | (self.msr_delta & 0x0F)) & 0xFF
        return self.scr

    def clock_edge(self, rxd=1):
        rxd = 1 if rxd else 0
        wr, rd = self._wr, self._rd
        self._wr = None
        self._rd = None
        dlab = self._dlab()
        wr_thr = wr is not None and wr[0] == 0 and not dlab
        wr_ier = wr is not None and wr[0] == 1 and not dlab
        wr_fcr = wr is not None and wr[0] == 2
        wr_lcr = wr is not None and wr[0] == 3
        wr_mcr = wr is not None and wr[0] == 4
        wr_scr = wr is not None and wr[0] == 7
        wr_dll = wr is not None and wr[0] == 0 and dlab
        wr_dlm = wr is not None and wr[0] == 1 and dlab
        rd_rbr = rd is not None and rd == 0 and not dlab
        rd_iir = rd is not None and rd == 2
        rd_lsr = rd is not None and rd == 5
        rd_msr = rd is not None and rd == 6

        tick_limit = self._tick_limit()
        tick = self.tick_cnt >= tick_limit
        rx_line = 1 if (self.mcr & 0x10) else ((self.rx_sync >> 1) & 1)
        thre_now = self.tx_count == 0
        tx_full = (self.tx_count == 16) if self.fifo_en else (self.tx_count != 0)
        rx_full = (self.rx_count == 16) if self.fifo_en else (self.rx_count != 0)
        fcr_rx_clear = bool(wr_fcr and (wr[1] & 0x02))
        fcr_tx_clear = bool(wr_fcr and (wr[1] & 0x04))

        # ---------------- TX ----------------
        pre_tx_count = self.tx_count
        tx_pop = (self.tx_state == 0) and (self.tx_count != 0)
        tx_push = bool(wr_thr and not tx_full)
        thre_rise = bool((tx_pop and self.tx_count == 1 and not tx_push) or
                         (fcr_tx_clear and self.tx_count != 0))
        pop_byte = self.tx_fifo[self.tx_rd_ptr]
        # FIFO pointers/counters
        if fcr_tx_clear:
            self.tx_wr_ptr = 0
            self.tx_rd_ptr = 0
            self.tx_count = 0
        else:
            if tx_push:
                self.tx_fifo[self.tx_wr_ptr] = wr[1]
                self.tx_wr_ptr = (self.tx_wr_ptr + 1) & 15
                self.tx_count += 1
            if tx_pop:
                self.tx_rd_ptr = (self.tx_rd_ptr + 1) & 15
                self.tx_count -= 1
        # shifter
        if self.tx_state == 0:
            self.tx_tick_cnt = 0
            if pre_tx_count != 0:  # pre-edge count decides the pop
                self.tx_shift = 0x100 | pop_byte
                self.tx_bits_left = 9
                self.txd_q = 0
                self.tx_state = 1
            else:
                self.txd_q = 1
        else:
            if tick:
                if self.tx_tick_cnt == 15:
                    self.tx_tick_cnt = 0
                    if self.tx_bits_left != 0:
                        self.txd_q = self.tx_shift & 1
                        self.tx_shift = (self.tx_shift >> 1) | 0x100
                        self.tx_bits_left -= 1
                    else:
                        self.txd_q = 1
                        self.tx_state = 0
                else:
                    self.tx_tick_cnt += 1

        # ---------------- RX ----------------
        rx_byte_done = (self.rx_state == 3) and tick and (self.rx_tick_cnt == 15)
        rx_stop_bit = rx_line
        rx_shift_now = self.rx_shift
        rx_push = bool(rx_byte_done and not rx_full and not fcr_rx_clear)
        rx_pop = bool(rd_rbr and self.rx_count != 0)
        rx_byte = self.rx_fifo[self.rx_rd_ptr]
        # state machine (uses pre-edge state)
        if self.rx_state == 0:  # IDLE
            self.rx_tick_cnt = 0
            if not rx_line:
                self.rx_state = 1
        elif self.rx_state == 1:  # START
            if tick:
                if self.rx_tick_cnt == 7:
                    self.rx_tick_cnt = 0
                    if not rx_line:
                        self.rx_state = 2
                        self.rx_bit_idx = 0
                        self.rx_shift = 0
                    else:
                        self.rx_state = 0
                else:
                    self.rx_tick_cnt += 1
        elif self.rx_state == 2:  # DATA
            if tick:
                if self.rx_tick_cnt == 15:
                    self.rx_tick_cnt = 0
                    if rx_line:
                        self.rx_shift |= (1 << self.rx_bit_idx)
                    if self.rx_bit_idx == 7:
                        self.rx_state = 3
                    else:
                        self.rx_bit_idx += 1
                else:
                    self.rx_tick_cnt += 1
        elif self.rx_state == 3:  # STOP
            if tick:
                if self.rx_tick_cnt == 15:
                    self.rx_tick_cnt = 0
                    self.rx_state = 0 if rx_line else 4
                else:
                    self.rx_tick_cnt += 1
        else:  # WAITHIGH
            self.rx_tick_cnt = 0
            if rx_line:
                self.rx_state = 0
        # FIFO update
        if fcr_rx_clear:
            self.rx_wr_ptr = 0
            self.rx_rd_ptr = 0
            self.rx_count = 0
        else:
            if rx_push:
                self.rx_fifo[self.rx_wr_ptr] = rx_shift_now
                self.rx_wr_ptr = (self.rx_wr_ptr + 1) & 15
                self.rx_count += 1
            if rx_pop:
                self.rx_rd_ptr = (self.rx_rd_ptr + 1) & 15
                self.rx_count -= 1
        # line status errors
        if rd_lsr or fcr_rx_clear:
            self.oe = 0
            self.fe = 0
            self.bi = 0
        if rx_byte_done and not fcr_rx_clear:
            if rx_full:
                self.oe = 1
            if not rx_stop_bit:
                self.fe = 1
                if rx_shift_now == 0:
                    self.bi = 1

        # ---------------- THRE pending ----------------
        ier_thre_rise = bool(wr_ier and (wr[1] & 0x02) and not (self.ier & 0x02))
        if rd_iir:
            self.thre_pending = 0
        if thre_rise or (ier_thre_rise and thre_now):
            self.thre_pending = 1

        # ---------------- register writes ----------------
        if wr_ier:
            self.ier = wr[1] & 0x0F
        if wr_fcr:
            self.fifo_en = wr[1] & 0x01
        if wr_lcr:
            self.lcr = wr[1]
        if wr_mcr:
            self.mcr = wr[1] & 0x1F
        if wr_scr:
            self.scr = wr[1]
        if wr_dll:
            self.div = (self.div & 0xFF00) | wr[1]
        if wr_dlm:
            self.div = (self.div & 0x00FF) | ((wr[1] & 0xFF) << 8)

        # ---------------- modem status delta ----------------
        msr_line = self._msr_line()
        self.msr_delta = ((0 if rd_msr else self.msr_delta) |
                          (msr_line ^ self.msr_line_q)) & 0x0F
        self.msr_line_q = msr_line

        # ---------------- baud tick generator, RX synchronizer ----------------
        if tick:
            self.tick_cnt = 0
        else:
            self.tick_cnt = self.tick_cnt + 1
        old_sync = self.rx_sync
        self.rx_sync = ((old_sync << 1) | rxd) & 0b11


# =====================================================================
# SoC peripheral map wrapper: byte I/O decode + PIT tick divider
# =====================================================================
class SocPeriphModel:
    def __init__(self, pit_tick_div=4, uart_default_divisor=12, pic_reset_irq=None):
        self.pic = Pic8259Pair()
        self.pit = Pit8254()
        self.uart = Uart16550(uart_default_divisor)
        self.pit_tick_div = pit_tick_div
        self.divcnt = 0

    def step(self, io=None, ack=0, rxd=1):
        """Advance one clk edge. io = ('wr'|'rd', addr, data) or None for the
        byte bus transfer accepted at this edge. Returns pre-edge predicted
        outputs and (for reads) the predicted read data."""
        irq_lines = {i: 0 for i in range(8)}
        irq_lines[0] = self.pit.out & 1
        irq_lines[4] = 1 if self.uart.irq_val() else 0
        ev = self.pic.eval(irq_lines)
        pre = {
            "pit_irq": self.pit.out & 1,
            "uart_irq": irq_lines[4],
            "pic_int": 1 if ev["has_req"] else 0,
            "pic_vec": ev["vec"] & 0xFF,
            "rdata": None,
        }
        pic_write = None
        if io is not None:
            kind, addr, data = io
            addr &= 0xFFFF
            if 0x3F8 <= addr <= 0x3FF:
                if kind == "wr":
                    self.uart.write(addr & 7, data)
                else:
                    pre["rdata"] = self.uart.read(addr & 7)
            elif addr in (0x20, 0x21, 0xA0, 0xA1):
                dev = 0 if addr in (0x20, 0x21) else 1
                a0 = addr & 1
                if kind == "wr":
                    pic_write = (dev, a0, data)
                else:
                    pre["rdata"] = self.pic.read(dev, a0, irq_lines)
            elif 0x40 <= addr <= 0x43:
                if kind == "wr":
                    self.pit.write(addr & 3, data)
                else:
                    pre["rdata"] = self.pit.read(addr & 3)
            else:
                if kind == "rd":
                    pre["rdata"] = 0
        div = self.pit_tick_div
        if div <= 1:
            tick = True
        else:
            tick = (self.divcnt == div - 1)
        self.pic.clock_edge(irq_lines, ack=bool(ack), write=pic_write)
        self.pit.clock_edge(tick)
        self.uart.clock_edge(rxd)
        if div > 1:
            self.divcnt = (self.divcnt + 1) % div
        return pre

    def state_snapshot(self):
        return {
            "m_irr": self.pic.m.irr, "m_isr": self.pic.m.isr, "m_imr": self.pic.m.imr,
            "s_irr": self.pic.s.irr, "s_isr": self.pic.s.isr, "s_imr": self.pic.s.imr,
            "pit_count": self.pit.count, "pit_out": self.pit.out,
            "uart_tx_count": self.uart.tx_count, "uart_rx_count": self.uart.rx_count,
            "uart_thre_pending": self.uart.thre_pending,
        }


# =====================================================================
# Monitor log parsing and replay checker
# =====================================================================
def parse_log(text):
    ev = {
        "io_req": {}, "io_rsp": {}, "sigs": [], "acks": [], "rx": [],
        "rxd": [], "ram": {}, "end": {}, "exc": [], "unparsed": [],
    }
    for line in text.splitlines():
        line = line.strip()
        try:
            if line.startswith("IO_REQ "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                cyc = int(f["cyc"])
                kind = "wr" if int(f["wr"]) else "rd"
                ev["io_req"][cyc] = (kind, int(f["addr"], 16), int(f["wdata"], 16), int(f["size"]))
            elif line.startswith("IO_RSP "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["io_rsp"][int(f["cyc"])] = int(f["rdata"], 16)
            elif line.startswith("SIG "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["sigs"].append((int(f["cyc"]), int(f["pit_irq"]), int(f["uart_irq"]),
                                   int(f["pic_int"]), int(f["pic_vec"], 16)))
            elif line.startswith("ACK "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["acks"].append((int(f["cyc"]), int(f["vec"], 16), int(f["pic_int"]),
                                   int(f["pic_vec"], 16)))
            elif line.startswith("RX "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["rx"].append((int(f["cyc"]), int(f["idx"]), int(f["byte"], 16), int(f["stop"])))
            elif line.startswith("RX_ERR "):
                ev["rx"].append((-1, -1, -1, 0))
            elif line.startswith("RXD "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["rxd"].append((int(f["cyc"]), int(f["level"])))
            elif line.startswith("RAM "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["ram"][int(f["addr"], 16)] = int(f["data"], 16)
            elif line.startswith("END "):
                f = dict(kv.split("=", 1) for kv in line.split()[1:])
                ev["end"] = {k: int(v, 0) for k, v in f.items()}
            elif line.startswith("EXC "):
                ev["exc"].append(line)
            elif line.startswith(("INFO ", "RTL_SHA", "REF_SHA", "VERDICT", "CHECK", "#")):
                pass
            elif line != "" and not line.startswith(("time=", "EXE_SHA", "HEX_SHA", "CMD ", "SOC_B",
                                                     "DESIGNER", "- ", "-", "Verilator", "S i m")):
                ev["unparsed"].append(line)
        except Exception as exc:  # keep the raw line for debugging
            ev["unparsed"].append("%s (%s)" % (line, exc))
    return ev


def _dut_sig_at(ev, cycle):
    """Return (pit_irq, uart_irq, pic_int, pic_vec) DUT values at 1-based cycle."""
    cur = None
    for (c, pit, uart, pint, pvec) in ev["sigs"]:
        if c <= cycle:
            cur = (pit, uart, pint, pvec)
        else:
            break
    return cur


def replay_check(text, pit_tick_div=4, uart_default_divisor=12, max_store=40):
    """Replay the external stimulus in the log through the independent model
    and compare every port read response, interrupt line and ack vector."""
    ev = parse_log(text)
    end = ev["end"]
    res = {
        "ok": False, "parsed_end": bool(end), "mismatch_counts": {},
        "mismatches": [], "cycles_simulated": 0, "io_req": len(ev["io_req"]),
        "io_reads_checked": 0, "sig_cycles_checked": 0, "acks_checked": 0,
        "unparsed": ev["unparsed"][:10],
    }
    if not end:
        return res

    def mismatch(cat, cycle, detail):
        res["mismatch_counts"][cat] = res["mismatch_counts"].get(cat, 0) + 1
        if len(res["mismatches"]) < max_store:
            res["mismatches"].append("%s cyc=%d %s" % (cat, cycle, detail))

    ackset = {}
    for (cyc, vec, pint, pvec) in ev["acks"]:
        ackset[cyc] = ackset.get(cyc, 0) + 1
    rxd_events = sorted(ev["rxd"])

    def rxd_level(c):
        lvl = 1
        for (cc, lv) in rxd_events:
            if cc <= c:
                lvl = lv
            else:
                break
        return lvl

    model = SocPeriphModel(pit_tick_div=pit_tick_div, uart_default_divisor=uart_default_divisor)
    total = end["cycles"]
    for c in range(1, total + 1):
        req = ev["io_req"].get(c)
        io = None
        if req is not None:
            kind, addr, wdata, size = req
            if size != 0:
                mismatch("io_size", c, "size=%d" % size)
            io = (kind, addr, wdata)
        ack = 1 if ackset.get(c, 0) else 0
        if ackset.get(c, 0) > 1:
            mismatch("ack_multi", c, "count=%d" % ackset[c])
        pre = model.step(io=io, ack=ack, rxd=rxd_level(c))
        res["cycles_simulated"] = c
        dut = _dut_sig_at(ev, c)
        if dut is not None:
            res["sig_cycles_checked"] += 1
            mod = (pre["pit_irq"], pre["uart_irq"], pre["pic_int"], pre["pic_vec"])
            if dut != mod:
                mismatch("sig", c, "dut(pit=%d uart=%d pic_int=%d vec=0x%02x) model(pit=%d uart=%d pic_int=%d vec=0x%02x)" %
                         (dut + mod))
        if ack:
            res["acks_checked"] += 1
            if not pre["pic_int"]:
                mismatch("ack_when_no_irq", c, "model pic_int=0")
            elif ev["acks"]:
                pass
        if req is not None and req[0] == "rd":
            want = pre["rdata"]
            got = ev["io_rsp"].get(c + 1)
            res["io_reads_checked"] += 1
            if got is None:
                mismatch("io_rsp_missing", c, "addr=0x%04x want=0x%02x" % (req[1], want))
            elif got != want:
                mismatch("io_rdata", c, "addr=0x%04x dut=0x%02x model=0x%02x" % (req[1], got, want))
    # Ack vector check needs the model pre-edge vector at the ack cycle; recompute
    # cheaply by recording it during a second replay pass.
    model2 = SocPeriphModel(pit_tick_div=pit_tick_div, uart_default_divisor=uart_default_divisor)
    for c in range(1, total + 1):
        req = ev["io_req"].get(c)
        io = None
        if req is not None:
            io = ("wr" if req[0] == "wr" else "rd", req[1], req[2])
        pre = model2.step(io=io, ack=1 if ackset.get(c, 0) else 0, rxd=rxd_level(c))
        if ackset.get(c, 0):
            for (cyc, vec, pint, pvec) in ev["acks"]:
                if cyc == c:
                    if pre["pic_int"] != 1 or pre["pic_vec"] != vec:
                        mismatch("ack_vector", c, "dut_vec=0x%02x model(pic_int=%d vec=0x%02x)" %
                                 (vec, pre["pic_int"], pre["pic_vec"]))
    # Every read response must correspond to a request at the previous cycle.
    for cyc in ev["io_rsp"]:
        if (cyc - 1) not in ev["io_req"]:
            mismatch("orphan_rsp", cyc, "rdata=0x%02x" % ev["io_rsp"][cyc])
    res["ok"] = (len(res["mismatch_counts"]) == 0 and len(res["unparsed"]) == 0)
    return res


def check_designer_image_sanity(text):
    """Harness sanity only (designer image, designer program); checks that our
    observation harness reproduces the known designer-reported summary."""
    ev = parse_log(text)
    end = ev["end"]
    ram = ev["ram"]
    rxbytes = bytes(b for (_, _, b, s) in ev["rx"] if s == 1 and b >= 0)
    acks = ev["acks"]
    out = {
        "halted": end.get("halted"), "eax": end.get("eax"), "cycles": end.get("cycles"),
        "timer_count": ram.get(0xE00), "uart_isr_count": ram.get(0xE0C),
        "done_flag": ram.get(0xE24), "rx": rxbytes,
        "ack_vec20": sum(1 for a in acks if a[1] == 0x20),
        "ack_vec24": sum(1 for a in acks if a[1] == 0x24),
        "ack_other": sum(1 for a in acks if a[1] not in (0x20, 0x24)),
    }
    out["ok"] = (out["halted"] == 1 and out["eax"] == 0x534F4351 and
                 out["timer_count"] == 23 and out["uart_isr_count"] == 10 and
                 out["done_flag"] == 1 and out["rx"] == b"SOC-IRQ PASS\n" and
                 out["ack_vec20"] == 23 and out["ack_vec24"] == 10 and out["ack_other"] == 0)
    return out


if __name__ == "__main__":
    for cls in (Pic8259Pair, Pit8254, Uart16550, SocPeriphModel):
        obj = cls()
        print(cls.__name__, "constructed ok")
