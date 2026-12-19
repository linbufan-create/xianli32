#!/usr/bin/env python3
"""Independent verification-B runner for xianli32_soc.

Builds the observation-only testbench (verification/tests/soc/tb_soc_b_monitor.sv)
with Verilator into a temporary directory, assembles our own test programs,
runs them on the real SoC RTL and writes full transcripts to
verification/results/soc_b_*.log. Pass/fail comes only from the independent
reference model/checkers in verification/ref/soc_periph_ref.py plus the
hand-derived expectations written below (one per test program).

Usage:
  python verification/tools/soc_b_soc.py build
  python verification/tools/soc_b_soc.py sanity
  python verification/tools/soc_b_soc.py test [t1] [t2] [t3] [units]
  python verification/tools/soc_b_soc.py all
"""
import datetime
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "verification", "ref"))
import soc_periph_ref as ref  # noqa: E402

RESULTS = os.path.join(ROOT, "verification", "results")
TEST_DIR = os.path.join(ROOT, "verification", "tests", "soc")
RTL_DIR = os.path.join(ROOT, "rtl")
LOG_PREFIX = "soc_b"
VERILATOR = r"C:\msys64\ucrt64\bin\verilator_bin.exe"
VERILATOR_ROOT = r"C:\msys64\ucrt64\share\verilator"
NASM = shutil.which("nasm") or r"C:\Strawberry\c\bin\nasm.exe"
WORK = os.path.join(tempfile.gettempdir(), "soc_b_build")
OBJ = os.path.join(WORK, "obj_soc_b")
EXE = os.path.join(OBJ, "soc_b_monitor.exe")

RTL_FILES = [
    "xianli32_pkg.sv", "xianli32_dec_pkg.sv", "xianli32_alu.sv",
    "xianli32_decoder.sv", "xianli32_mem.sv", "xianli32_muldiv.sv",
    "xianli32_mmu.sv", "xianli32_tlb.sv",
    "xianli32_core.sv", "xianli32_bringup_ram.sv", "xianli32_uart16550.sv",
    "xianli32_boot_rom.sv", "xianli32_pic8259.sv", "xianli32_pit8254.sv",
    "xianli32_soc.sv",
]


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def now():
    return datetime.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S %z")


def rtl_hashes():
    out = []
    for name in RTL_FILES:
        p = os.path.join(RTL_DIR, name)
        out.append("RTL_SHA256 %s %s" % (sha256_file(p), p))
    for rel in ["verification/tests/soc/tb_soc_b_monitor.sv",
                "verification/ref/soc_periph_ref.py",
                "verification/tools/soc_b_soc.py"]:
        p = os.path.join(ROOT, rel)
        if os.path.exists(p):
            out.append("REF_SHA256 %s %s" % (sha256_file(p), rel))
    return out


def build():
    os.makedirs(WORK, exist_ok=True)
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = VERILATOR_ROOT
    files = [os.path.join(RTL_DIR, n) for n in RTL_FILES]
    files.append(os.path.join(TEST_DIR, "tb_soc_b_monitor.sv"))
    cmd = [VERILATOR, "--binary", "--timing", "-Wno-fatal", "-Wno-DECLFILENAME",
           "-Wno-UNUSED", "--top-module", "tb_soc_b_monitor", "--Mdir", OBJ,
           "-o", "soc_b_monitor.exe", "--build-jobs", "0"] + files
    t0 = datetime.datetime.now()
    p = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, errors="replace")
    elapsed = (datetime.datetime.now() - t0).total_seconds()
    lines = [l for l in p.stdout.splitlines()
             if ("%Error" in l or "%Warning" in l or "Error-" in l or "Exe built" in l
                 or "Built" in l)]
    with open(os.path.join(RESULTS, LOG_PREFIX + "_build.log"), "w", encoding="ascii",
              errors="replace") as f:
        f.write("SOC_B_BUILD time=%s elapsed_s=%.1f exit=%d\n" % (now(), elapsed, p.returncode))
        f.write("\n".join(rtl_hashes()) + "\n")
        f.write("CMD " + " ".join(cmd) + "\n")
        f.write("\n".join(lines) + "\n")
        f.write(p.stdout[-4000:])
    print("build exit=%d elapsed=%.1fs exe=%s" % (p.returncode, elapsed, os.path.exists(EXE)))
    for l in lines[-15:]:
        print(l)
    return p.returncode


def assemble(asm_path, tag):
    os.makedirs(WORK, exist_ok=True)
    binp = os.path.join(WORK, tag + ".bin")
    hexp = os.path.join(WORK, tag + ".hex")
    p = subprocess.run([NASM, "-f", "bin", "-o", binp, asm_path], cwd=ROOT,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if p.returncode != 0:
        raise RuntimeError("nasm failed for %s:\n%s" % (asm_path, p.stdout))
    data = open(binp, "rb").read()
    if not (1 <= len(data) <= 4096):
        raise RuntimeError("bad image size %d for %s" % (len(data), asm_path))
    words = []
    for w in range(1024):
        chunk = data[w * 4:(w + 1) * 4]
        chunk = chunk + b"\x00" * (4 - len(chunk))
        words.append("%08X" % int.from_bytes(chunk, "little"))
    with open(hexp, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(words) + "\n")
    return binp, hexp, len(data)


def run_monitor(hexp, plusargs, timeout=180):
    cmd = [EXE, "+hex=" + hexp] + list(plusargs)
    p = subprocess.run(cmd, cwd=WORK, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, errors="replace",
                       timeout=timeout)
    return p.stdout, p.returncode, cmd


def sanity():
    """Harness sanity only: run the designers own image on OUR monitor to show
    that our observation harness sees the same pins. NOT independent evidence."""
    data = open(os.path.join(ROOT, "build", "soc_irq_selftest.hex"), "r").read()
    hexp = os.path.join(WORK, "designer_selftest_copy.hex")
    os.makedirs(WORK, exist_ok=True)
    open(hexp, "w", encoding="ascii", newline="\n").write(data)
    out, rc, cmd = run_monitor(hexp, ["+tx_div=1", "+timeout=200000"])
    logp = os.path.join(RESULTS, LOG_PREFIX + "_harness_sanity.log")
    with open(logp, "w", encoding="ascii", errors="replace") as f:
        f.write("SOC_B_HARNESS_SANITY (not independent evidence; designer image on our monitor)\n")
        f.write("time=%s\n" % now())
        f.write("\n".join(rtl_hashes()) + "\n")
        f.write("EXE_SHA256 %s\n" % sha256_file(EXE))
        f.write("HEX_SHA256 %s build/soc_irq_selftest.hex (copied, designer artifact)\n"
                % sha256_file(os.path.join(ROOT, "build", "soc_irq_selftest.hex")))
        f.write("CMD " + " ".join(cmd) + "\n")
        f.write(out)
    res = ref.check_designer_image_sanity(out)
    print("sanity rc=%d %s" % (rc, res))
    return 0 if res.get("ok") else 1


# =====================================================================
# Hand-derived expectations for our own programs (independent of DUT).
# RAM variables are pinned at 0x0E00 in each .asm; every expected value is
# derived from the program text + the public PIC/PIT/UART programming model.
# =====================================================================
T1_ASM = os.path.join(TEST_DIR, "soc_b_timer_variant.asm")
T1_SIG = 0x42310001
T1_EXPECT = {
    0xE00: ("timer_count", 11),
    0xE04: ("eoi_count", 11),
    0xE08: ("isr_sample", 0x01),
    0xE0C: ("irr_in_isr", 0x00),
    0xE10: ("bad_count", 0),
    0xE14: ("imr_first", 0xFE),
    0xE18: ("imr_final", 0xFF),
    0xE1C: ("final_isr", 0x00),
    0xE20: ("fail_code", 0),
    0xE24: ("done_flag", 1),
}

T2_ASM = os.path.join(TEST_DIR, "soc_b_uart_variant.asm")
T2_SIG = 0x42320002
T2_MSG = b"U2:uart-B-ok\n"
T2_EXPECT = {
    0xE00: ("uart_isr_count", 11),
    0xE04: ("last_iir", 0xC2),
    0xE08: ("tx_index", 13),
    0xE0C: ("uart_tx_ptr", 0xE40 + 13),
    0xE10: ("uart_done", 1),
    0xE14: ("bad_count", 0),
    0xE18: ("irr_masked", 0x01),
    0xE1C: ("imr_ir4", 0xEF),
    0xE20: ("timer_count", 1),
    0xE24: ("imr_timer_readback", 0xFE),
    0xE2C: ("fail_code", 0),
    0xE30: ("done_flag", 1),
    0xE34: ("timer_final_isr", 0x00),
    0xE38: ("uart_eoi_count", 11),
    0xE3C: ("timer_eoi_count", 1),
    0xE50: ("lcr_rb", 0x03),
    0xE54: ("dll_rb", 0x03),
    0xE58: ("dlm_rb", 0x00),
    0xE5C: ("scr_rb", 0xA5),
    0xE60: ("ier_rb", 0x02),
    0xE64: ("ier_final_rb", 0x00),
    0xE68: ("imr_all_rb", 0xFF),
    0xE6C: ("isr_masked_rb", 0x00),
    0xE70: ("imr_after_timer", 0xFF),
}

T3_ASM = os.path.join(TEST_DIR, "soc_b_uart_rx.asm")
T3_SIG = 0x42330003
T3_EXPECT = {
    0xE00: ("rx_isr_count", 1),
    0xE04: ("last_iir", 0xC4),
    0xE08: ("rx_byte", 0x96),
    0xE0C: ("lsr_idle", 0x60),
    0xE10: ("lsr_after", 0x60),
    0xE14: ("bad_count", 0),
    0xE18: ("rx_done", 1),
    0xE20: ("fail_code", 0),
    0xE24: ("done_flag", 1),
    0xE28: ("lcr_rb", 0x03),
    0xE2C: ("dll_rb", 0x02),
    0xE30: ("dlm_rb", 0x00),
    0xE34: ("scr_rb", 0x3C),
    0xE38: ("ier_rb", 0x01),
    0xE3C: ("imr_rb", 0xEF),
    0xE40: ("ier_final_rb", 0x00),
    0xE44: ("final_isr", 0x00),
    0xE48: ("final_irr", 0x00),
}


class Checks:
    def __init__(self):
        self.items = []

    def eq(self, name, got, want):
        self.items.append((name, got == want, "got=%r want=%r" % (got, want)))

    def true(self, name, cond, detail=""):
        self.items.append((name, bool(cond), detail))

    @property
    def ok(self):
        return all(ok for (_, ok, _) in self.items)


def _common(checks, ev, end, sig, expect, cycles_lo=None):
    checks.eq("END.halted", end.get("halted"), 1)
    checks.eq("END.eax", end.get("eax"), sig)
    checks.eq("END.exceptions", len(ev["exc"]), 0)
    checks.true("END.cycles sane", end.get("cycles", 0) > 200, "cycles=%r" % end.get("cycles"))
    if cycles_lo is not None:
        checks.true("END.cycles lower bound", end.get("cycles", 0) >= cycles_lo,
                    "cycles=%r lower=%d" % (end.get("cycles"), cycles_lo))
    for addr in sorted(expect):
        name, want = expect[addr]
        got = ev["ram"].get(addr)
        checks.eq("RAM[%04X] %s" % (addr, name), got, want)
    for addr in (0xE28, 0xE1C) if expect is T2_EXPECT else ((0xE28,) if expect is T1_EXPECT else (0xE1C,)):
        got = ev["ram"].get(addr)
        checks.true("RAM[%04X] loop counter > 0" % addr, isinstance(got, int) and got > 0,
                    "got=%r" % got)
    checks.true("no unparsed log lines", len(ev["unparsed"]) == 0,
                "unparsed=%r" % ev["unparsed"][:5])


def _replay(checks, out, pit_tick_div=4, uart_default_divisor=12):
    r = ref.replay_check(out, pit_tick_div=pit_tick_div,
                         uart_default_divisor=uart_default_divisor)
    checks.true("replay_model.ok", r["ok"],
                "mismatch_counts=%r first=%r" % (r["mismatch_counts"], r["mismatches"][:12]))
    checks.true("replay_model.parsed_end", r["parsed_end"], "")
    checks.eq("replay_model.unparsed", r["unparsed"], [])
    checks.true("replay_model.io_reads_checked", r["io_reads_checked"] > 0,
                "io_reads_checked=%d io_req=%d" % (r["io_reads_checked"], r["io_req"]))
    checks.true("replay_model.acks_checked", r["acks_checked"] > 0,
                "acks_checked=%d" % r["acks_checked"])
    return r


def check_t1(out):
    """T1: timer IRQ0 only, base 0x30, count 400, specific EOI 0x60, ISR/IRR reads."""
    c = Checks()
    ev = ref.parse_log(out)
    end = ev["end"]
    _common(c, ev, end, T1_SIG, T1_EXPECT)
    acks = ev["acks"]
    c.eq("acks count", len(acks), 11)
    c.eq("acks vectors", [a[1] for a in acks], [0x30] * 11)
    c.true("acks pic_int/pic_vec sampled high/valid",
           all(a[2] == 1 and a[3] == 0x30 for a in acks), "acks=%r" % acks[:3])
    c.true("ack cycles strictly increasing", all(acks[i][0] < acks[i + 1][0] for i in range(len(acks) - 1)), "")
    # Hand-derived PIT timing: mode 2, count 400, tick divisor 4 -> OUT period 1600 clk.
    rises = []
    prev = None
    for (cyc, pit, uart, pint, pvec) in ev["sigs"]:
        if prev is not None and prev == 0 and pit == 1:
            rises.append(cyc)
        prev = pit
    # Ignore OUT activity during/just after PIT programming; measure only the
    # free-running periodic OUT waveform after the last PIT write.
    pit_write_cyc = [cyc for cyc, req in ev["io_req"].items()
                     if req[0] == "wr" and req[1] in (0x40, 0x43)]
    last_pit_write = max(pit_write_cyc)
    rises_active = [x for x in rises if x > last_pit_write + 4]
    # The mode-set/low/high writes above produce OUT transitions (932/959/976)
    # whose edge is latched in the PIC while IF=0; the first ACK (1009) is for
    # that latched programming request. Expected delivery: 1 programming edge
    # + 10 periodic edges = 11 total ACKs before the program halts.
    c.true("periodic pit_irq rising edges after last PIT write >= 10", len(rises_active) >= 10,
           "all_rises=%r" % rises)
    gaps = [rises_active[i + 1] - rises_active[i] for i in range(len(rises_active) - 1)]
    c.true("pit_irq period == 1600 clk (400*4)", len(gaps) > 0 and all(g == 1600 for g in gaps),
           "gaps=%r" % gaps)
    # The guest stops after consuming its fixed workload.  A PIT edge that occurs
    # after the last ACK while the guest is already shutting down is still a real
    # rise but must not be required to have been acknowledged.  Pair each later
    # ACK with its own preceding periodic rise; any extra rises may only lie
    # after the final ACK.  (With a faster no-TLB core the last edge could happen
    # after the final halt, so len(rises_active) used to equal acks-1 by luck.)
    acked_periodic = len(acks) - 1
    c.true("at least as many periodic rises as later ACKs",
           acked_periodic >= 0 and len(rises_active) >= acked_periodic,
           "acks=%d rises_active=%d rises=%r" % (len(acks), len(rises_active), rises_active))
    c.true("each later ack follows its own periodic pit_irq rising edge",
           acked_periodic >= 0 and len(rises_active) >= acked_periodic and
           all(rises_active[i] < acks[i + 1][0] and
               (i + 1 >= acked_periodic or acks[i + 1][0] < rises_active[i + 1])
               for i in range(acked_periodic)) and
           all(r > acks[-1][0] for r in rises_active[acked_periodic:]), "")
    c.true("first ack (programming-latched pending request) precedes the periodic train",
           bool(acks) and bool(rises_active) and acks[0][0] < rises_active[0],
           "first_ack=%r first_periodic_rise=%r" % (acks[0][0] if acks else None,
                                                     rises_active[0] if rises_active else None))
    c.true("uart_irq never asserted", all(s[2] == 0 for s in ev["sigs"]), "")
    c.eq("no UART TX frames", len(ev["rx"]), 0)
    c.eq("END.rx_count", end.get("rx_count"), 0)
    # Only PIC (0x20/0x21, 0xA0/0xA1) and PIT (0x40/0x43) were ever touched.
    addr_seen = sorted(set(req[1] for req in ev["io_req"].values()))
    c.eq("IO address set", addr_seen, [0x20, 0x21, 0x40, 0x43, 0xA0, 0xA1])
    eoi_writes = [req for req in ev["io_req"].values() if req[0] == "wr" and req[1] == 0x20 and req[2] == 0x60]
    c.eq("specific EOI 0x60 writes to 0x20", len(eoi_writes), 11)
    r = _replay(c, out)
    info = {"cycles": end.get("cycles"), "rises_all": rises, "rises_active": len(rises_active),
            "gaps": sorted(set(gaps)),
            "acks": [(a[0], hex(a[1])) for a in acks], "replay": {k: r[k] for k in
            ("ok", "cycles_simulated", "io_req", "io_reads_checked", "acks_checked", "mismatch_counts")}}
    return c, info, ev


def check_t2(out):
    """T2: UART THRE on IRQ4 only (base 0x50, divisor 3, specific EOI 0x64)
    while PIT runs masked; latched IRQ0 must then be delivered once at 0x50."""
    c = Checks()
    ev = ref.parse_log(out)
    end = ev["end"]
    _common(c, ev, end, T2_SIG, T2_EXPECT)
    acks = ev["acks"]
    c.eq("acks vectors sequence", [a[1] for a in acks], [0x54] * 11 + [0x50])
    c.true("acks pic_int/pic_vec consistent",
           all(a[2] == 1 and a[3] == a[1] for a in acks), "acks=%r" % [(a[0], hex(a[1]), a[2], hex(a[3])) for a in acks])
    uart_acks = [a for a in acks if a[1] == 0x54]
    timer_acks = [a for a in acks if a[1] == 0x50]
    c.eq("uart_irq4 acks", len(uart_acks), 11)
    c.eq("timer_irq0 acks", len(timer_acks), 1)
    c.true("timer ack is last", len(timer_acks) == 1 and acks[-1][1] == 0x50, "")
    # UART TX: 13 bytes decoded on uart_txd_o: "U2:uart-B-ok\n", stop bit valid
    frames = ev["rx"]
    c.eq("UART TX frames decoded", len(frames), 13)
    c.true("UART TX stop bits valid", all(f[3] == 1 for f in frames), "frames=%r" % frames[:3])
    c.eq("UART TX bytes", bytes(f[2] for f in frames if f[2] >= 0), T2_MSG)
    c.eq("END.rx_count", end.get("rx_count"), 13)
    c.eq("END.frame_err", end.get("frame_err"), 0)
    # uart_irq line pulses: rises must equal THRE service events, no RDA.
    ur = []
    prev = None
    for (cyc, pit, uart, pint, pvec) in ev["sigs"]:
        if prev is not None and prev[0] == 0 and uart == 1:
            ur.append(cyc)
        prev = (uart,)
    c.true("uart_irq rising edges observed", len(ur) >= 11, "rises=%d first=%r" % (len(ur), ur[:4]))
    # IER writes: exactly one 0x02 enable of THRE, final zero write done by ISR.
    ier_writes = [req[2] for req in ev["io_req"].values() if req[0] == "wr" and req[1] == 0x3F9]
    c.true("IER write stream starts 0, enables 0x02 once, ISR clears to 0",
           len(ier_writes) > 0 and ier_writes[0] == 0 and ier_writes.count(0x02) == 1 and ier_writes.count(0) >= 3,
           "ier_writes=%r" % ier_writes)
    c.eq("first IER 0x02 written before first UART ack", True,
         any(req[0] == "wr" and req[1] == 0x3F9 and req[2] == 0x02 and cyc < uart_acks[0][0]
             for cyc, req in ev["io_req"].items()) if uart_acks else False)
    # Timer ISR must have masked IR0 before its EOI: last 0x21 write is 0xFF, last 0x20 write is 0x60.
    data_writes = [(cyc, req[2]) for cyc, req in ev["io_req"].items() if req[0] == "wr" and req[1] == 0x21]
    cmd_writes = [(cyc, req[2]) for cyc, req in ev["io_req"].items() if req[0] == "wr" and req[1] == 0x20]
    c.true("last master data write is 0xFF after timer ack",
           len(timer_acks) == 1 and any(v == 0xFF and cyc > timer_acks[0][0] for cyc, v in data_writes),
           "last=%r" % (data_writes[-3:],))
    c.true("specific EOI 0x64 written 11 times to master cmd",
           sum(1 for _, v in cmd_writes if v == 0x60) == 1 and sum(1 for _, v in cmd_writes if v == 0x64) == 11,
           "cmd_tail=%r" % cmd_writes[-6:])
    r = _replay(c, out)
    info = {"cycles": end.get("cycles"), "frames": bytes(f[2] for f in frames if f[2] >= 0),
            "acks": [(a[0], hex(a[1])) for a in acks],
            "uart_irq_rises": len(ur), "ier_writes": ier_writes,
            "replay": {k: r[k] for k in ("ok", "cycles_simulated", "io_req", "io_reads_checked", "acks_checked", "mismatch_counts")}}
    return c, info, ev


def check_t3(out, rx_start=5000, rx_div=2):
    """T3: external RXD byte 0x96 at divisor 2 raises RDA on IRQ4 once."""
    c = Checks()
    ev = ref.parse_log(out)
    end = ev["end"]
    _common(c, ev, end, T3_SIG, T3_EXPECT)
    acks = ev["acks"]
    c.eq("acks count", len(acks), 1)
    if acks:
        c.eq("ack vector", acks[0][1], 0x64)
        c.eq("ack pic_int/pic_vec", (acks[0][2], acks[0][3]), (1, 0x64))
    c.eq("no UART TX frames", len(ev["rx"]), 0)
    c.eq("END.rx_count", end.get("rx_count"), 0)
    # External stimulus seen at the top-level pin: decode RXD log into one frame.
    rxd = ev["rxd"]
    lows = [cyc for (cyc, lv) in rxd if lv == 0]
    # Idle-high -> start = 1 edge, plus 0x96 (LSB first: 0,1,1,0,1,0,0,1) gives
    # rises/falls at bit1, bit3, bit4, bit5, bit7 = 5 edges: 1 + 5 + initial=7.
    c.true("RXD waveform log has initial + at least 6 transitions", len(rxd) >= 7,
           "transitions=%d first=%r" % (len(rxd), rxd[:12]))
    if lows:
        c0 = lows[0]
        bit_clks = 16 * rx_div
        val = 0
        bits = []
        for k in range(8):
            sample_at = c0 + bit_clks + bit_clks // 2 + k * bit_clks
            lvl = 1
            for (cc, lv) in rxd:
                if cc <= sample_at:
                    lvl = lv
            bits.append(lvl)
            val |= lvl << k
        c.eq("RXD decoded byte at pin", val, 0x96)
        c.true("RXD start low near configured rx_start", abs(c0 - rx_start) <= 64,
               "first_low_cycle=%d rx_start=%d" % (c0, rx_start))
        ur = [s[0] for i, s in enumerate(ev["sigs"]) if s[2] == 1 and (i == 0 or ev["sigs"][i - 1][2] == 0)]
        c.true("uart_irq asserted for RDA", len(ur) >= 1, "rises=%r" % ur[:5])
        c.true("RDA ack follows the received frame", acks and acks[0][0] > c0 + 9 * bit_clks,
               "ack=%r frame_start=%d" % (acks[0][0] if acks else None, c0))
    else:
        c.true("RXD waveform had a low start bit", False, "rxd=%r" % rxd[:12])
    # External RXD only: timer never initialized, no PIT writes to 0x40/0x43.
    pit_writes = [req for req in ev["io_req"].values() if req[0] == "wr" and req[1] in (0x40, 0x43)]
    c.eq("no PIT initialization writes", len(pit_writes), 0)
    r = _replay(c, out)
    info = {"cycles": end.get("cycles"), "acks": [(a[0], hex(a[1])) for a in acks],
            "rxd_transitions": len(rxd), "rxd_first": rxd[:4],
            "replay": {k: r[k] for k in ("ok", "cycles_simulated", "io_req", "io_reads_checked", "acks_checked", "mismatch_counts")}}
    return c, info, ev


def check_moffs(out):
    """Observation test (not a peripheral requirement): legacy A3 moffs store.

    Expected values come from Intel SDM MOV moffs32,EAX semantics under the
    flat protected-mode DS=0x10 setup used by the program itself."""
    c = Checks()
    ev = ref.parse_log(out)
    end = ev["end"]
    c.eq("END.halted", end.get("halted"), 1)
    c.eq("END.exceptions (no #UD expected)", len(ev["exc"]), 0)
    c.eq("RAM[0E00] A3 store result", ev["ram"].get(0xE00), 0x11223344)
    c.eq("RAM[0E04] C7 05 control store", ev["ram"].get(0xE04), 0x55667788)
    c.eq("RAM[0E08] following store executed", ev["ram"].get(0xE08), 0x99AABBCC)
    info = {"cycles": end.get("cycles"), "end": end, "exceptions": ev["exc"][:4],
            "ram_E00_E08": [ev["ram"].get(a) for a in (0xE00, 0xE04, 0xE08)]}
    return c, info, ev


TESTS = {
    "t1": {"asm": T1_ASM, "title": "timer IRQ0 variant (base 0x30, PIT mode2 count400, specific EOI 0x60, ISR/IRR reads)",
           "check": check_t1, "plusargs": ["+tx_div=1", "+timeout=120000"]},
    "t2": {"asm": T2_ASM, "title": "UART THRE IRQ4 variant (base 0x50, divisor 3, specific EOI 0x64, masked PIT pending then single IRQ0)",
           "check": check_t2, "plusargs": ["+tx_div=3", "+timeout=200000"]},
    "t3": {"asm": T3_ASM, "title": "external RXD pin byte 0x96, divisor 2, RDA IRQ4 at vector 0x64, specific EOI 0x64",
           "check": check_t3, "plusargs": ["+tx_div=2", "+rx_start=5000", "+rx_div=2", "+rx0=0x96", "+timeout=200000"]},
    "moffs": {"asm": os.path.join(ROOT, "verification", "tests", "soc", "soc_b_moffs_store.asm"),
              "title": "A3 MOV moffs32,EAX store observation (pre-fix finding; expected PASS on fixed decoder)",
              "check": check_moffs, "plusargs": ["+tx_div=1", "+timeout=30000"], "log": "obs_moffs"},
}


def run_test(tag):
    t = TESTS[tag]
    asm = t["asm"]
    binp, hexp, size = assemble(asm, "soc_b_" + tag)
    out, rc, cmd = run_monitor(hexp, t["plusargs"])
    checks, info, ev = t["check"](out)
    passed = checks.ok
    logp = os.path.join(RESULTS, "%s_%s.log" % (LOG_PREFIX, t.get("log", tag)))
    with open(logp, "w", encoding="ascii", errors="replace", newline="\n") as f:
        f.write("SOC_B_TEST %s title=%s\n" % (tag, t["title"]))
        f.write("time=%s\n" % now())
        f.write("\n".join(rtl_hashes()) + "\n")
        f.write("# ASM_SHA256 %s %s\n" % (sha256_file(asm), os.path.relpath(asm, ROOT).replace("\\", "/")))
        f.write("# BIN_SHA256 %s bytes=%d\n" % (sha256_file(binp), size))
        f.write("EXE_SHA256 %s\n" % sha256_file(EXE))
        f.write("HEX_SHA256 %s (generated from our own .asm)\n" % sha256_file(hexp))
        f.write("CMD " + " ".join(cmd) + "  (rc=%d)\n" % rc)
        f.write(out)
        if not out.endswith("\n"):
            f.write("\n")
        f.write("# ---------------- independent checker ----------------\n")
        npass = 0
        for (name, ok, detail) in checks.items:
            if ok:
                npass += 1
            f.write("CHECK %s %s %s\n" % ("PASS" if ok else "FAIL", name, detail if not ok else ""))
        f.write("INFO " + repr(info) + "\n")
        f.write("VERDICT %s passed=%d total=%d\n" % ("PASS" if passed else "FAIL", npass, len(checks.items)))
    print("== %s: %s (%d/%d checks) rc=%d log=%s" % (tag, "PASS" if passed else "FAIL", npass, len(checks.items), rc, logp))
    print("   info:", {k: v for k, v in info.items() if k not in ("frames",)})
    if not passed:
        for (name, ok, detail) in checks.items:
            if not ok:
                print("   FAIL", name, detail)
        r = [x for x in checks.items if x[0] == "replay_model.ok"]
        if r and not r[0][1]:
            # show first model mismatches explicitly for debugging
            rp = ref.replay_check(out)
            for m in rp["mismatches"][:15]:
                print("     model:", m)
    return passed


def main():
    global RTL_DIR, LOG_PREFIX, WORK, OBJ, EXE
    args = list(sys.argv[1:])
    cmd = args.pop(0) if args else "all"
    positional = []
    i = 0
    while i < len(args):
        if args[i] in ("--rtl-dir", "--log-prefix") and i + 1 < len(args):
            value = args[i + 1]
            if args[i] == "--rtl-dir":
                RTL_DIR = os.path.abspath(value)
            else:
                if os.path.basename(value) != value:
                    raise SystemExit("--log-prefix must be a basename")
                LOG_PREFIX = value
            i += 2
        else:
            positional.append(args[i])
            i += 1
    if any(not os.path.isfile(os.path.join(RTL_DIR, n)) for n in RTL_FILES):
        raise SystemExit("missing SoC RTL files in " + RTL_DIR)
    if RTL_DIR != os.path.join(ROOT, "rtl"):
        tag = "".join(ch if ch.isalnum() else "_" for ch in os.path.basename(os.path.dirname(RTL_DIR)))[-40:]
        WORK = os.path.join(tempfile.gettempdir(), "soc_b_build_" + tag)
        OBJ = os.path.join(WORK, "obj_soc_b")
        EXE = os.path.join(OBJ, "soc_b_monitor.exe")
        os.makedirs(OBJ, exist_ok=True)
    args = positional
    if cmd == "build":
        return build()
    if cmd == "sanity":
        return sanity()
    if cmd == "test":
        tags = positional or ["t1", "t2", "t3"]
        ok = True
        for tag in tags:
            if tag == "units":
                import soc_b_unit
                ok = soc_b_unit.run() and ok
            elif tag in TESTS:
                ok = run_test(tag) and ok
            else:
                print("unknown test", tag)
                return 2
        return 0 if ok else 1
    if cmd == "all":
        ok = True
        for tag in ["t1", "t2", "t3"]:
            ok = run_test(tag) and ok
        try:
            import soc_b_unit
            ok = soc_b_unit.run() and ok
        except ImportError:
            print("units runner not present")
        return 0 if ok else 1
    print("unknown command", cmd)
    return 2


if __name__ == "__main__":
    sys.exit(main())
