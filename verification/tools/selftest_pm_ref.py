#!/usr/bin/env python3
"""Hand-calculated checks for the independent protected-mode reference.

These expectations come from the Intel SDM rules plus the explicitly marked
pm-core contract (PM CPL0 flags mask 0x7FD5, real-mode 0x0FD5, no privilege
checks or STI shadow), and from the deliberately tiny assembly programs, NOT
from the RTL or from the generated golden files.
Run after assembling verification/tests/pm/*.asm to build/pm/*.bin:
    python verification/tools/selftest_pm_ref.py
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "ref"))

from pm_ref import (  # noqa: E402
    CR0_WRITE_MASK, IRET_MASK, PMMachine, decode_descriptor,
)

checks = 0


def check(cond: bool, message: str) -> None:
    global checks
    checks += 1
    if not cond:
        raise AssertionError(message)


def machine(name: str) -> PMMachine:
    m = PMMachine()
    path = ROOT / "build" / "pm" / (name + ".bin")
    if not path.exists():
        raise FileNotFoundError(f"assemble {name}.asm to {path} first")
    m.load_image(path)
    m.run()
    return m


def exceptions(m: PMMachine) -> list[dict]:
    return [e for e in m.events if e["kind"] == "exception"]


def test_descriptors() -> None:
    # Intel SDM descriptor layout is checked against values derived by hand.
    code = decode_descriptor(bytes.fromhex("ffff00000f9acf00"))
    check(code["base"] == 0x000F0000, "code base")
    check(code["limit"] == 0xFFFFFFFF, "code granular limit")
    check(code["p"] == 1 and code["dpl"] == 0 and code["db"] == 1, "code access")
    check(code["type"] == 0xA and code["gran"] == 1, "code type/granularity")
    small = decode_descriptor(bytes.fromhex("ff0f002000924000"))
    check(small["base"] == 0x2000 and small["limit"] == 0xFFF, "4KiB data limit/base")
    check(small["db"] == 1 and small["gran"] == 0 and small["type"] == 2, "4KiB data attrs")
    check(CR0_WRITE_MASK == 0x6000003F, "CR0 write mask preserves CD/NW+low6")
    check((IRET_MASK & (1 << 9)) != 0, "IRETD mask must restore IF")
    check((IRET_MASK & 0x2) == 0, "bit1 comes from fixed-1 rule, not the mask")


def test_flat_boot() -> None:
    m = machine("T-PM-001_flat_boot")
    check(m.halted and m.last_reason is None, "boot halts without fault")
    check(m.cr0 == 0x60000011, "CR0 after reset+OR1 writeback")
    check(m.eflags == 0x6, "OR EAX,1 result 0x60000011 sets PF; reset bit1 stays")
    check(m.regs == [0x10, 0x0BADF00D, 0, 0x12345678, 0x800, 0, 0, 0],
          "flat boot final GPRs")
    check(m.eip == 0xF070, "flat boot HLT EIP from listing lengths")
    check(m.events[-1]["instr"] == "hlt" and m.events[-1]["eip"] == "0xf070",
          "HLT commit trace EIP names the following instruction")
    check(m.read_phys(0x1200, 4) == 0x12345678, "RAM 0x1200 little-endian")
    check(m.read_phys(0x1204, 4) == 0xCAFEBABE, "RAM 0x1204 little-endian")
    cs = m.seg["CS"]
    check((cs["sel"], cs["base"], cs["db"], cs["limit"]) == (8, 0xF0000, 1, 0xFFFFFFFF),
          "far jump installed GDT code cache")
    check(not exceptions(m), "smoke takes no exception")
    # The commit after the far jump must resume at EIP 0xF040 under CS base.
    far_idx = next(i for i, e in enumerate(m.events) if e.get("instr") == "jmp far")
    check(m.events[far_idx]["cs_sel"] == "0x8", "far jump trace selector")
    check(m.events[far_idx + 1]["eip"] == "0xf040", "first protected-mode commit EIP")


def test_segment_caches() -> None:
    m = machine("T-PM-002_segment_caches")
    check(m.halted and m.last_reason is None, "cache test halts without fault")
    check(m.regs == [0x13572468, 0x13572468, 0x33334444, 0x24681357,
                     0x800, 0x11112222, 0x55556666, 0x77778888], "cache test GPRs")
    check(m.eip == 0xF0E4, "cache test HLT EIP from listing lengths")
    check(m.events[-1]["instr"] == "hlt" and m.events[-1]["eip"] == "0xf0e4",
          "cache test HLT trace EIP")
    for sel, base, name in [(0x18, 0x2000, "DS"), (0x20, 0x6000, "ES"),
                            (0x28, 0x3000, "SS"), (0x30, 0x7000, "FS"),
                            (0x38, 0x4000, "GS")]:
        s = m.seg[name]
        check((s["sel"], s["base"], s["limit"], s["db"]) == (sel, base, 0xFFF, 1),
              f"{name} hidden cache")
    check(not exceptions(m), "cache loads/accesses take no exception")
    # Each dword proves base addition: physical = cache.base + logical offset.
    expect = [(0x2010, 0x11112222), (0x5100, 0xA1A2A3A4), (0x6020, 0x33334444),
              (0x7030, 0x55556666), (0x4040, 0x77778888),
              (0x37F8, 0x24681357), (0x37FC, 0x13572468)]
    for addr, want in expect:
        check(m.read_phys(addr, 4) == want, f"physical {addr:#x} value")
    check(m.read_phys(0x07F8, 4) == 0, "flat address 0x7F8 untouched by SS push")
    check(m.eflags == 0x6, "data moves/push/pop leave flags at entry value")


def test_divide_retry() -> None:
    m = machine("T-PM-003_divide_error_retry")
    check(m.halted and m.last_reason is None, "retry test halts without terminal fault")
    ex = exceptions(m)
    check(len(ex) == 1, "exactly one exception")
    e = ex[0]
    check(e["name"] == "#DE" and e["vector"] == 0 and e["error_code"] is None,
          "#DE vector 0 pushes no error code")
    fault_eip = 0xF06D
    check(e["fault_eip"] == hex(fault_eip), "fault EIP is the DIV start")
    check(e["eip"] == hex(fault_eip), "exception trace names saved EIP")
    # STI set IF(0x200); vector-0 gate clears IF/TF/NT before handler runs.
    check(e["eflags"] == "0x6", "interrupt gate clears IF in handler")
    check(e["gpr"][4] == "0x7f4", "gate pushed three dwords")
    check([x["instr"] for x in m.events].count("div r/m32") == 1,
          "only the successful retry commits DIV")
    div = next(x for x in m.events if x.get("instr") == "div r/m32")
    check(div["eip"] == hex(fault_eip), "retry resumes at same DIV")
    check(div["eflags"] == "0x206", "IRET restored saved IF before retry")
    # Final regs: quotient 100/7=14, remainder 2, sentinels untouched.
    check(m.regs == [14, 0x2468ACE0, 2, 0x13579BDF, 0x800, 0, 14, 2],
          "DIV retry GPRs and sentinels")
    check(m.eflags == 0x206, "IRETD restored IF and pre-fault flag value")
    check(m.eip == 0xF084, "retry HLT EIP")
    check(m.events[-1]["instr"] == "hlt" and m.events[-1]["eip"] == "0xf084",
          "retry HLT trace EIP")
    # Original interrupt frame remains in RAM after IRETD popped it.
    check(m.read_phys(0x7F4, 4) == fault_eip, "saved EIP at SS:ESP")
    check(m.read_phys(0x7F8, 4) == 0x8, "saved CS pushed as 32-bit zero-extended")
    check(m.read_phys(0x7FC, 4) == 0x206, "saved EFLAGS includes IF before gate clear")
    check(m.read_phys(0x1200, 4) == 0xDEADBEEF, "handler marker written once")
    check(m.read_phys(0x1210, 4) == 7, "handler patched divisor")
    check(m.read_phys(0x1220, 4) == 14, "stored quotient")
    check(m.read_phys(0x1224, 4) == 2, "stored remainder")


def test_invalid_opcode() -> None:
    m = machine("T-PM-004_invalid_opcode_skip")
    check(m.halted and m.last_reason is None, "skip test halts without terminal fault")
    ex = exceptions(m)
    check(len(ex) == 1, "exactly one #UD")
    e = ex[0]
    fault_eip = 0xF05E
    fixed_eip = fault_eip + 2
    check(e["name"] == "#UD" and e["vector"] == 6 and e["error_code"] is None,
          "#UD vector 6 pushes no error code")
    check(e["fault_eip"] == hex(fault_eip) and e["eip"] == hex(fault_eip),
          "fault EIP points at FE F8 start")
    check(e["eflags"] == "0x206", "trap gate preserves IF at handler entry")
    check(e["gpr"][4] == "0x7f4", "trap gate pushed three dwords")
    # HLT commits with the architectural EIP of the following instruction,
    # which here is also the handler's POP address; exclude it by mnemonic.
    handler = {x["eip"]: x for x in m.events
               if x["eip"] in ("0xf075", "0xf076", "0xf079", "0xf07a")
               and x.get("instr") != "hlt"}
    check(handler["0xf075"]["instr"] == "pop r32" and
          handler["0xf075"]["eflags"] == "0x206", "first handler POP still sees IF=1")
    check(handler["0xf076"]["instr"] == "add r32,imm8" and
          handler["0xf076"]["eflags"] == "0x216", "ADD inside trap handler keeps IF")
    check(handler["0xf079"]["eflags"] == "0x216" and
          handler["0xf07a"]["eflags"] == "0x216", "frame repair keeps IF set")
    check(handler["0xf075"]["gpr"][4] == "0x7f8" and
          handler["0xf076"]["gpr"][0] == "0xf060", "handler POP/ADD values")
    iretd = next(x for x in m.events if x.get("instr") == "iretd")
    check(iretd["eflags"] == "0x206", "IRETD restores saved EFLAGS including IF")
    check(m.events[-1]["instr"] == "hlt" and m.events[-1]["eip"] == "0xf075",
          "skip test HLT trace EIP names following instruction")
    check(m.regs == [fixed_eip, 0, 0xA5A5A5A5, 0x06060606, 0x800, 0, 0x1234ABCD, 0],
          "skip test final GPRs")
    check(m.eflags == 0x206 and m.eip == 0xF075, "IRETD restored flags; final HLT EIP")
    check(m.read_phys(0x1240, 4) == 0x55445544, "handler marker")
    check(m.read_phys(0x1244, 4) == 0x0BADCAFE, "resumed payload marker")
    # Handler popped EIP, added 2 and pushed it back; final frame has repaired EIP.
    check(m.read_phys(0x7F4, 4) == fixed_eip, "repaired saved EIP in frame")
    check(m.read_phys(0x7F8, 4) == 0x8, "saved CS in frame")
    check(m.read_phys(0x7FC, 4) == 0x206, "saved EFLAGS in frame")
    check([x.get("instr") for x in m.events].count("sti") == 1, "STI executed once")
    check(sum(1 for x in m.events if x.get("instr") == "iretd") == 1, "one IRETD")


def test_flags_stack() -> None:
    m = machine("T-PM-005_flags_stack")
    check(m.halted and m.last_reason is None, "flags/stack test halts without terminal fault")
    check(not exceptions(m), "flags/stack test raises no exceptions")
    pushes = [e for e in m.events if e.get("instr") == "pushfd"]
    check(len(pushes) == 7, "seven PUSHFD snapshots in payload")
    check([int(e["gpr"][4], 16) for e in pushes] ==
          [0x7FC, 0x7FC, 0x7FC, 0x7FC, 0x7FC, 0x7FC, 0x7F8],
          "PUSHFD always subtracts four from ESP")
    check([int(e["eflags"], 16) for e in pushes] ==
          [0x7FD7, 0x7DD7, 0x7FD7, 0x77D7, 0x202, 0x2, 0x7202],
          "PM PUSHFD preserves the full 0x7FD5 subset and never mutates EFLAGS")
    pops = [e for e in m.events if e.get("instr") == "popfd"]
    check(len(pops) == 3, "three POPFD instructions")
    check([int(e["gpr"][4], 16) for e in pops] == [0x800, 0x800, 0x800],
          "POPFD reads four bytes and adds four to ESP")
    check([int(e["eflags"], 16) for e in pops] == [0x7FD7, 0x77D7, 0x2],
          "POPFD applies the PM 0x7FD5 mask and forces bit1")
    clis = [e for e in m.events if e.get("instr") == "cli"]
    stis = [e for e in m.events if e.get("instr") == "sti"]
    check([int(e["eflags"], 16) for e in clis] == [0x7DD7, 0x2],
          "CLI clears only IF and commits immediately")
    check([int(e["eflags"], 16) for e in stis] == [0x7FD7, 0x202],
          "STI sets only IF and commits immediately")
    records = [m.read_phys(0x1200 + 4 * i, 4) for i in range(7)]
    check(records == [0x7FD7, 0x7DD7, 0x7FD7, 0x77D7, 0x202, 0x2, 0x7202],
          "stored PUSHFD/POP EBX records match hand-calculated flags")
    iretd = next(e for e in m.events if e.get("instr") == "iretd")
    check(int(iretd["eflags"], 16) == 0x7202 and int(iretd["gpr"][4], 16) == 0x124C,
          "IRETD seeds IOPL=3, NT=1, bit1 and consumes the 12-byte frame")
    check(m.read_phys(0x1244, 4) == 8 and m.read_phys(0x1248, 4) == 0x7202,
          "IRETD leaves the hand-built CS/EFLAGS frame words in RAM")
    pushfw = next(e for e in m.events if e.get("instr") == "pushfw")
    check(int(pushfw["gpr"][4], 16) == 0x7F2 and int(pushfw["eflags"], 16) == 0x7202,
          "PUSHFW subtracts two from ESP and leaves upper EFLAGS live")
    check(m.read_phys(0x7F2, 2) == 0x7202,
          "PUSHFW stores low16 of PM 0x7FD5-masked flags 0x7202")
    check(m.read_phys(0x7F8, 4) == 0x00007202,
          "PM PUSHFD with IOPL/NT set stores full image 0x00007202")
    popfw = next(e for e in m.events if e.get("instr") == "popfw")
    check(int(popfw["gpr"][4], 16) == 0x7EA and int(popfw["eflags"], 16) == 0x7FD7,
          "POPFW adds two to ESP, writes low16 with 0x7FD5 mask, keeps old upper16=0")
    check(m.read_phys(0x7E8, 4) == 0x1234FFFF,
          "POPFW consumes only the low word and leaves the next word untouched")
    check(m.read_phys(0x7FC, 4) == 2 and m.read_phys(0x7F0, 2) == 0,
          "final stack retains low CLI snapshot and untouched lower bytes")
    check(m.regs == [0, 0, 0, 0x7202, 0x7EA, 0, 0, 0],
          "flags/stack final GPRs, including ESP after 16-bit POPFW")
    check(m.eflags == 0x7FD7 and m.last_eflags_mask == 0xFFFFFFFF and m.events[-1]["instr"] == "hlt",
          "final EFLAGS retained in full 32 bits through HLT")


def test_software_int() -> None:
    m = machine("T-PM-006_software_int")
    check(m.halted and m.last_reason is None and not exceptions(m),
          "software interrupt test halts with no terminal fault")
    check(len(m.events) == 45, "45 architectural steps by instruction count")
    check([e["instr"] for e in m.events[24:28]] ==
          ["int 0x80", "mov r/m32,imm", "iretd", "mov r/m32,imm"],
          "interrupt gate delivery, handler marker, IRETD, resumed caller")

    # Interrupt gates clear IF/TF/NT.  OF was set by the IRETD seed, so
    # (0x4B02 & 0x7FD5) | 2 = 0x0802, and the handler runs with CS=0x18.
    first = m.events[24]
    check(first["eip"] == "0xf07b" and first["bytes"] == "cd80",
          "INT 0x80 commits with sequential trace EIP at its two-byte start")
    check(first["cs_sel"] == "0x18" and first["eflags"] == "0x802" and
          int(first["gpr"][4], 16) == 0x7EC,
          "INT 0x80 enters selector 0x18 with OF+bit1 and 12-byte frame")
    check(m.events[25]["eip"] == "0xf0bb" and m.events[25]["cs_sel"] == "0x18",
          "INT 0x80 handler executes at the interrupt-gate target")
    back = m.events[26]
    check(back["cs_sel"] == "0x8" and back["eflags"] == "0x4b02" and
          int(back["gpr"][4], 16) == 0x7F8,
          "IRETD restores caller CS/EFLAGS/stack after INT 0x80")
    check(m.events[27]["eip"] == "0xf07b" and m.events[27]["cs_sel"] == "0x8",
          "caller resumes at the instruction after INT 0x80")

    # INT3 uses the same interrupt gate discipline.
    int3 = m.events[28]
    check(int3["instr"] == "int3" and int3["bytes"] == "cc" and int3["cs_sel"] == "0x18"
          and int3["eflags"] == "0x802" and int(int3["gpr"][4], 16) == 0x7EC,
          "INT3 enters vector 3 with cleared IF/TF/NT and pushes 12 bytes")
    check(m.events[29]["eip"] == "0xf0c6" and m.events[29]["cs_sel"] == "0x18",
          "INT3 handler executes in selector 0x18")
    check(m.events[30]["cs_sel"] == "0x8" and m.events[30]["eflags"] == "0x4b02",
          "IRETD from INT3 restores original EFLAGS")

    # INTO with OF=1 uses trap gate vector 4: IF remains, TF/NT clear.
    into = m.events[32]
    check(into["instr"] == "into" and into["eip"] == "0xf091" and
          into["cs_sel"] == "0x18" and into["eflags"] == "0xa02" and
          int(into["gpr"][4], 16) == 0x7EC,
          "taken INTO enters trap gate with IF preserved and TF/NT cleared")
    check(m.events[33]["eip"] == "0xf0d1" and m.events[33]["cs_sel"] == "0x18",
          "INTO vector 4 handler executes at trap-gate target")
    check(m.events[34]["eflags"] == "0x4b02" and m.events[34]["cs_sel"] == "0x8",
          "IRETD from INTO handler restores pre-interrupt flags")

    # Second software INT uses trap gate vector 0x81.
    int81 = m.events[36]
    check(int81["instr"] == "int 0x81" and int81["bytes"] == "cd81" and
          int81["eflags"] == "0xa02" and int81["cs_sel"] == "0x18",
          "INT 0x81 uses trap gate: IF retained, TF/NT cleared")
    check(m.events[37]["eip"] == "0xf0dc" and m.events[37]["cs_sel"] == "0x18",
          "INT 0x81 handler executes at its gate target")
    check(m.events[38]["eflags"] == "0x4b02" and m.events[38]["cs_sel"] == "0x8",
          "IRETD from INT 0x81 restores caller context")

    # ADD 0+1 clears OF and changes arithmetic flags but preserves NT/IF/TF.
    add = m.events[41]
    check(add["instr"] == "add r32,imm8" and add["eflags"] == "0x4302" and
          int(add["gpr"][0], 16) == 1,
          "ADD 0+1 sets EAX=1 and EFLAGS=0x4302 with OF=0")
    fall = m.events[42]
    check(fall["instr"] == "into" and fall["cs_sel"] == "0x8" and
          fall["eip"] == "0xf0af" and fall["eflags"] == "0x4302" and
          int(fall["gpr"][4], 16) == 0x7F8,
          "INTO with OF=0 commits as ordinary instruction without frame or gate")
    check(m.events[43]["eip"] == "0xf0b0" and m.events[43]["cs_sel"] == "0x8",
          "execution falls through to instruction after INTO")
    check(sum(1 for e in m.events if e["cs_sel"] == "0x18") == 8,
          "exactly four handler bodies and four taken entries run in selector 0x18")

    records = [m.read_phys(0x1200 + 4 * i, 4) for i in range(5)]
    check(records == [0x11110001, 0x22220002, 0x33330003, 0x44440004, 0x55550005],
          "all four returns and the OF=0 fall-through store hit ordered markers")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(4)] ==
          [0x80808080, 0x33333333, 0x44444444, 0x81818181],
          "four handler markers prove each vector reached its distinct target")
    check([m.read_phys(0x7EC + 4 * i, 4) for i in range(3)] ==
          [0xF09D, 0x00000008, 0x00004B02],
          "last delivered frame holds return EIP after INT 0x81, caller CS and EFLAGS")
    check(m.regs == [1, 0, 0, 0, 0x7F8, 0, 0, 0] and m.eflags == 0x4302 and
          m.eip == 0xF0BB and m.events[-1]["instr"] == "hlt",
          "final state is EAX=1, ESP=0x7F8, EFLAGS=0x4302 at HLT")


def test_gate_failures() -> None:
    # 4A contract derivation from the bytes actually present in the image:
    # vector 0x20 has type 13 (not a 32-bit interrupt/trap gate) -> #GP(13,
    # (0x20<<3)|2 = 0x102).  Vector 0x21's present 0x8E gate is itself valid,
    # but target selector 0x1B has RPL=3 while DPL/newCPL=0 -> #GP(0x18).
    # Vector 0x22 targets selector 0x1C with TI=1 -> #GP(0x1C).  Vector 0x23
    # targets a present=0 GDT descriptor -> #NP(0x20).  That derived #NP uses
    # IDT[11], which this image does not populate, so delivery fails and the
    # one #DF(0) escalation through missing IDT[8] is terminal.  Later vectors
    # are deliberately not executed.  These values follow the contract, not
    # a comparison against DUT output.
    m = PMMachine()
    m.load_image(ROOT / "build" / "pm" / "T-PM-007_gate_failures.bin")
    m.terminal_df_expected = True
    err = None
    try:
        m.run()
    except RuntimeError as exc:
        err = str(exc)
    check(err is not None and "terminal fault in reference" in err and
          m.last_reason == "#DF delivery failed after #NP: #NP" and m.halted,
          "gate-failure program ends at terminal delivery failure of the derived #NP")
    check(len(m.events) == 50 and len(exceptions(m)) == 5 and
          [e["seq"] for e in m.events if e["kind"] == "commit"] ==
          [i for i in range(50) if i not in (21, 30, 39, 48, 49)],
          "50 events = 45 commits + #GP@21 + #GP@30 + #GP@39 + #NP@48 + terminal #DF@49")
    excs = exceptions(m)
    first3 = excs[:3]
    codes = [0x102, 0x18, 0x1C]
    faults = [0xF05B + 0xC * k for k in range(9)]
    check(all(e["name"] == "#GP" and e["vector"] == 13 for e in first3),
          "first three faults are recoverable #GP vector 13")
    check([int(e["error_code"], 16) for e in first3] == codes and
          all(e.get("delivery_fault") is None for e in first3),
          "first three errors are unified gatecode 0x102 and target&~3 codes 0x18/0x1c")
    check([int(e["fault_eip"], 16) for e in first3] == faults[:3],
          "each saved EIP points at its two-byte INT, never a partially committed target")
    check(all(e["gpr"][6] == "0x22222222" for e in m.events[21:]),
          "handler preserves ESI sentinel through every delivered exception")

    for k, code in enumerate(codes):
        base = 21 + 9 * k
        exc = m.events[base]
        fault = faults[k]
        check(exc["cs_sel"] == "0x18" and exc["cs_base"] == "0xf0000",
              f"case {k}: #GP reaches handler selector 0x18")
        check(exc["eflags"] == "0x6" and int(exc["gpr"][4], 16) == 0x7F0,
              f"case {k}: error frame is 16 bytes and interrupt gate clears IF")
        check(int(exc["gpr"][0], 16) == (0x10 if k == 0 else codes[k - 1]) and
              int(exc["gpr"][7], 16) == 0x1200 + 4 * k,
              f"case {k}: entry state retains prior recorded code and EDI pointer")
        body = [m.events[base + j]["instr"] for j in range(1, 9)]
        check(body == ["pop r32", "pop r32", "add r32,imm8", "mov r/m32,r",
                       "add r32,imm8", "push r32", "iretd", "mov r/m32,imm"],
              f"case {k}: handler consumes error, repairs EIP, returns, marker runs")
        popped = m.events[base + 1]
        eip_pop = m.events[base + 2]
        iretd = m.events[base + 7]
        check(int(popped["gpr"][0], 16) == code and int(popped["gpr"][4], 16) == 0x7F4,
              f"case {k}: handler reads the exact 32-bit error code")
        check(int(eip_pop["gpr"][3], 16) == fault and int(eip_pop["gpr"][4], 16) == 0x7F8,
              f"case {k}: saved frame EIP is the faulting INT address")
        check(int(iretd["gpr"][3], 16) == fault + 2 and int(iretd["gpr"][7], 16) == 0x1200 + 4 * (k + 1),
              f"case {k}: handler repairs saved EIP to sequential instruction and advances recorder")
        check(iretd["cs_sel"] == "0x8" and iretd["eflags"] == "0x206" and
              int(iretd["gpr"][4], 16) == 0x800,
              f"case {k}: IRETD restores caller CS, IF=1 EFLAGS and 16-byte stack")
        resumed = m.events[base + 8]
        check(int(resumed["eip"], 16) == fault + 2 and resumed["cs_sel"] == "0x8" and
              int(resumed["gpr"][4], 16) == 0x800 and resumed["eflags"] == "0x206",
              f"case {k}: caller resumes at next instruction with original stack and flags")

    check([m.read_phys(0x1200 + 4 * i, 4) for i in range(4)] == [0x102, 0x18, 0x1C, 0],
          "only the three recovered #GP errors were recorded before the fourth INT")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(4)] ==
          [0x20200001, 0x21200002, 0x22200003, 0],
          "three handler markers; the fourth INT never returns and writes no marker")
    fourth, terminal = excs[3], excs[4]
    check(fourth["name"] == "#NP" and fourth["vector"] == 11 and
          fourth["error_code"] == "0x20" and fourth["fault_eip"] == "0xf07f" and
          fourth["eip"] == "0xf07f" and fourth["cs_sel"] == "0x8" and
          fourth["eflags"] == "0x206" and fourth["delivery_fault"] == "#NP" and
          [int(x, 16) for x in fourth["gpr"]] ==
          [0x1C, 0, 0, 0xF075, 0x800, 0, 0x22222222, 0x120C],
          "fourth event is derived #NP(11,0x20), saved at INT start in caller context; IDT[11] is absent")
    check(terminal["name"] == "#DF" and terminal["vector"] == 8 and
          terminal["error_code"] == "0x0" and terminal["fault_eip"] == "0xf07f" and
          terminal["eip"] == "0xf07f" and terminal["cs_sel"] == "0x8" and
          terminal["eflags"] == "0x206" and terminal["cause"] == "#NP" and
          terminal["delivery_fault"] == "#NP" and terminal["terminal"] is True,
          "terminal event is #DF(0) caused by #NP; its delivery through missing IDT[8] also fails")
    check(m.regs == [0x1C, 0, 0, 0xF075, 0x800, 0, 0x22222222, 0x120C] and
          m.eflags == 0x206 and m.eip == 0xF07F,
          "terminal path preserves GPRs, caller CS/EFLAGS/EIP and stack pointer")


def test_far_call_ret() -> None:
    m = machine("T-PM-008_far_call_ret")
    check(m.halted and m.last_reason is None, "far CALL/RETF program halts cleanly")
    check(len(m.events) == 72 and all(e["kind"] == "commit" for e in m.events[9:]),
          "72 events: 9 setup + 62 protected-mode commits + final HLT, no fault")
    check(sum(e["instr"] == "call far" for e in m.events) == 5 and
          sum(e["instr"] == "retf" for e in m.events) == 3 and
          sum(e["instr"] == "retf imm16" for e in m.events) == 2,
          "trace records five far CALLs, three plain RETFs and two RETF imm16")

    # A: 32-bit 9A ptr16:32.  Caller ESP=0x1000; two 32-bit slots -> 0xFF8.
    a = m.events[20]
    check(a["instr"] == "call far" and a["eip"] == "0xf05a" and
          a["cs_sel"] == "0x18" and int(a["gpr"][4], 16) == 0xFF8,
          "A: 9A enters selector 0x18 and leaves ESP=0xFF8 after two dword pushes")
    entry = m.events[21]
    check(entry["eip"] == "0xf10f" and entry["cs_sel"] == "0x18" and
          entry["cs_base"] == "0xf0000",
          "A: trace target is callee32_plain, not the sequential next instruction")
    a_ret = m.events[28]
    check(a_ret["instr"] == "retf" and a_ret["eip"] == "0xf12f" and
          a_ret["cs_sel"] == "0x8" and int(a_ret["gpr"][0], 16) == 0xAAAA0032 and
          int(a_ret["gpr"][4], 16) == 0x1000 and m.events[29]["eip"] == "0xf061",
          "A: plain RETF pops EIP+CS, restores caller CS/ESP, callee EAX survives")

    # B: 66 9A ptr16:16 to DB=0 selector 0x20.  Two 16-bit slots -> ESP-=4.
    b = m.events[35]
    check(b["instr"] == "call far" and b["eip"] == "0xf07f" and
          b["cs_sel"] == "0x20" and int(b["gpr"][4], 16) == 0x1FFC,
          "B: 66 9A enters 16-bit code selector 0x20 and pushes two words only")
    b_body = m.events[36]
    check(b_body["eip"] == "0xf154" and b_body["cs_sel"] == "0x20" and
          b_body["instr"] == "mov r16,imm" and int(b_body["gpr"][0], 16) == 0x11225A5A,
          "B: target is zero-extended code16 offset; MOV AX,imm merges low 16 bits")
    b_ret = m.events[37]
    check(b_ret["instr"] == "retf" and b_ret["cs_sel"] == "0x8" and
          b_ret["eip"] == "0xf157" and int(b_ret["gpr"][4], 16) == 0x2000 and
          m.events[38]["eip"] == "0xf085" and m.events[38]["cs_sel"] == "0x8",
          "B: native RETF in DB=0 pops 16-bit IP/CS, returns to code32 with ESP restored")

    # C: 32-bit CALL with two arguments; RETF 8 releases the far frame and args.
    c = m.events[45]
    check(c["instr"] == "call far" and c["eip"] == "0xf0b1" and
          c["cs_sel"] == "0x18" and int(c["gpr"][4], 16) == 0x7F0 and
          m.events[46]["eip"] == "0xf130",
          "C: CALL pushes frame below two arguments and reaches callee32_retf_imm")
    c_ret = m.events[47]
    check(c_ret["instr"] == "retf imm16" and c_ret["eip"] == "0xf135" and
          c_ret["cs_sel"] == "0x8" and int(c_ret["gpr"][4], 16) == 0x800 and
          int(c_ret["gpr"][0], 16) == 0xCAFE0008 and m.events[48]["eip"] == "0xf0b8",
          "C: RETF 8 restores context, releases frame+8 bytes and returns to 0xF0B8")

    # D: 66 9A to a DB=1 code32 target still uses two 16-bit stack slots.
    d = m.events[53]
    check(d["instr"] == "call far" and d["eip"] == "0xf0d0" and
          d["cs_sel"] == "0x18" and int(d["gpr"][4], 16) == 0x2FFC and
          m.events[54]["eip"] == "0xf138" and m.events[54]["cs_sel"] == "0x18",
          "D: 66 9A target EIP is zero-extended 16-bit offset, frame costs 4 bytes")
    d_ret = m.events[56]
    check(d_ret["instr"] == "retf" and d_ret["eip"] == "0xf143" and
          d_ret["cs_sel"] == "0x8" and int(d_ret["gpr"][0], 16) == 0x666600C8 and
          int(d_ret["gpr"][4], 16) == 0x3000 and m.events[57]["eip"] == "0xf0d6",
          "D: 66 CB returns to code32 selector 0x08 with zero-extended pop and ESP=0x3000")

    # E: 66 CA imm16 pops two words and adds the zero-extended immediate.
    e = m.events[63]
    check(e["instr"] == "call far" and e["eip"] == "0xf0f4" and
          e["cs_sel"] == "0x18" and int(e["gpr"][4], 16) == 0x3FFC and
          m.events[64]["eip"] == "0xf145",
          "E: 66 9A reaches callee32_retf66imm in selector 0x18 with ESP=0x3FFC")
    e_ret = m.events[66]
    check(e_ret["instr"] == "retf imm16" and e_ret["eip"] == "0xf150" and
          e_ret["cs_sel"] == "0x8" and int(e_ret["gpr"][4], 16) == 0x4004 and
          int(e_ret["gpr"][0], 16) == 0xCAFE00CA and m.events[67]["eip"] == "0xf0fa",
          "E: 66 CA 04 00 pops 4 bytes then adds imm16=4, returning with ESP=0x4004")

    check([m.read_phys(0x1200 + 4 * i, 4) for i in range(10)] ==
          [0x0000F061, 0x00000008, 0x00000FF8, 0xAAAA0032, 0x00000008,
           0x00001000, 0x11225A5A, 0x00002000, 0xCAFE0008, 0x00000800],
          "A/B/C evidence stores prove return EIP, saved CS, stack slots and markers; "
          "A's callee reused EBX to read old CS, so EBX after return is 8, not 0x22222222")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(9)] ==
          [0x00003000, 0x666600C8, 0x99999999, 0x00002FFC, 0,
           0x00004004, 0xCAFE00CA, 0x13572468, 0x00003FFC],
          "D/E evidence proves zero-extended 16-bit frames, ESP cleanup and EBX sentinels")
    check([m.read_phys(0x7E0 + 4 * i, 4) for i in range(8)] ==
          [0, 0, 0, 0, 0x0000F0B8, 0x00000008, 0x11111111, 0x22222222],
          "C final stack bytes: frame at 0x7F0/0x7F4, untouched args at 0x7F8/0x7FC")
    check(m.regs == [0xCAFE00CA, 0, 0xCAFE00CA, 0x13572468, 0x4004, 0, 0, 0] and
          m.eflags == 0x6 and m.eip == 0xF10F and m.events[-1]["instr"] == "hlt",
          "final state: EAX/EDX marker, EBX sentinel, ESP=0x4004, EFLAGS=0x6 at HLT")


def test_far_call_faults() -> None:
    m = machine("T-PM-009_far_call_faults")
    codes = [0x0, 0xC, 0x48, 0x50, 0x8, 0x38, 0x20, 0x28, 0x30, 0x38]
    vectors = [13, 13, 13, 13, 13, 11, 13, 13, 13, 11]
    faults = [0xF060, 0xF071, 0xF082, 0xF093, 0xF0A4, 0xF0B5, 0xF0C6,
              0xF0D7, 0xF0E8, 0xF0FE]
    lengths = [7] * 9 + [6]
    markers = [0xCA110000 + i for i in range(10)]
    check(m.halted and m.last_reason is None, "far-CALL fault program halts cleanly through handlers")
    excs = exceptions(m)
    check(len(excs) == 10 and len(m.events) == 114 and
          all(e["kind"] in ("commit", "exception") for e in m.events),
          "114 events = 104 commits + 10 recoverable exceptions, no terminal fault")
    check(len([e for e in m.events if e["kind"] == "commit"]) == 104,
          "exactly 104 committed instructions across setup, handlers and markers")
    check([int(e["error_code"], 16) for e in excs] == codes,
          "hardware error codes: selector & 0xFFFC for TI/bounds/RPL/type/#NP, null->0 (hotfix-1 contract)")
    check([e["vector"] for e in excs] == vectors,
          "#NP is vector 11 for both present=0 CALLs; all other target faults are vector 13 #GP")
    check([int(e["fault_eip"], 16) for e in excs] == faults,
          "saved EIP is the start of each CALL, including the 0x66-prefixed instruction at 0xF0FE")
    handler_insns = ["pop r32", "pop r32", "add r/m32,r", "mov r/m32,r",
                     "add r32,imm8", "push r32", "iretd"]
    for k, exc in enumerate(excs):
        base = exc["seq"] + 1
        fault = faults[k]
        length = lengths[k]
        check(exc["cs_sel"] == "0x18" and exc["eflags"] == "0x6" and
              int(exc["gpr"][4], 16) == 0x7F0,
              f"CALL fault {k}: valid IDT gate enters selector 0x18, IF cleared, 16-byte hardware frame")
        check(exc["gpr"][6] == "0x22222222" and int(exc["gpr"][7], 16) == 0x1200 + 4 * k,
              f"CALL fault {k}: handler entry preserves ESI sentinel and prior EDI pointer")
        check([m.events[base + j]["instr"] for j in range(7)] == handler_insns,
              f"CALL fault {k}: handler pops error/saved EIP, repairs and IRETDs")
        check(int(m.events[base]["gpr"][0], 16) == codes[k] and
              int(m.events[base]["gpr"][4], 16) == 0x7F4 and
              int(m.events[base + 1]["gpr"][3], 16) == fault,
              f"CALL fault {k}: handler reads exact error code and saved fault EIP from hardware frame")
        check(int(m.events[base + 2]["gpr"][3], 16) == fault + length and
              int(m.events[base + 3]["gpr"][7], 16) == 0x1200 + 4 * k and
              int(m.events[base + 4]["gpr"][7], 16) == 0x1204 + 4 * k,
              f"CALL fault {k}: EBP adds {length}-byte instruction length; EDI advances after recording")
        check(m.events[base + 6]["instr"] == "iretd" and
              m.events[base + 6]["cs_sel"] == "0x8" and
              int(m.events[base + 6]["gpr"][4], 16) == 0x800 and
              m.events[base + 6]["eflags"] == "0x206",
              f"CALL fault {k}: IRETD restores caller CS, ESP=0x800 and pre-fault EFLAGS=0x206")
        marker = m.events[base + 7]
        check(marker["eip"] == hex(fault + length) and marker["cs_sel"] == "0x8" and
              int(marker["gpr"][4], 16) == 0x800,
              f"CALL fault {k}: execution resumes at sequential marker after fault+{length}, never callee")
    check([m.read_phys(0x1200 + 4 * i, 4) for i in range(10)] == codes,
          "ten recorded RAM error codes match independent expectations exactly")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(9)] == markers[:9] and
          m.read_phys(0x2010, 4) == markers[9],
          "ten ordered markers prove no fault skipped or repeated an instruction")
    check(m.regs == [0x38, 0, 0, 0xF104, 0x800, 6, 0x22222222, 0x1228] and
          m.eflags == 0x206 and m.eip == 0xF10F and m.events[-1]["instr"] == "hlt",
          "final state: last error 0x38 in EAX, last repaired EIP in EBX, ESP/ESI/EDI/EBP intact")


def test_retf_target_faults() -> None:
    m = machine("T-PM-010_retf_target_faults")
    codes = [0x0, 0xC, 0x48, 0x38, 0x20, 0x28, 0x30, 0x40, 0x8, 0x50,
             0x0, 0x38, 0x40, 0x20, 0x38]
    vectors = [13, 13, 13, 11, 13, 13, 13, 13, 13, 13, 13, 11, 13, 13, 11]
    faults = [0xF074, 0xF098, 0xF0BC, 0xF0E0, 0xF104, 0xF128, 0xF14C, 0xF170,
              0xF194, 0xF1B8, 0xF1D2, 0xF1ED, 0xF208, 0xF22D, 0xF249]
    lengths = [1] * 10 + [2, 2, 2, 3, 4]
    markers = [0xCA110000 + i for i in range(10)] + [0xCA110010 + i for i in range(5)]
    check(m.halted and m.last_reason is None, "all 15 faulting RETF forms recover through valid IDT gates")
    excs = exceptions(m)
    check(len(excs) == 15 and len(m.events) == 198 and
          len([e for e in m.events if e["kind"] == "commit"]) == 183,
          "198 events = 183 commits + 15 exceptions; no terminal fault")
    check([int(e["error_code"], 16) for e in excs] == codes,
          "error codes: selector & 0xFFFC for TI/bounds/RPL/type/#NP, null->0 (hotfix-1 contract)")
    check([e["vector"] for e in excs] == vectors,
          "#NP for present=0 targets only; null/TI/bounds/RPL/data/DPL/conforming/DB0 are #GP")
    check([int(e["fault_eip"], 16) for e in excs] == faults,
          "saved EIP names each RETF start, including 66-prefix positions for o16 forms")
    handler_insns = ["pop r32", "pop r32", "add r/m32,r", "mov r/m32,r",
                     "add r32,imm8", "push r32", "iretd"]
    for k, exc in enumerate(excs):
        base = exc["seq"] + 1
        fault = faults[k]
        length = lengths[k]
        want_eax = 0x10 if k == 0 else codes[k - 1]
        want_ebx = 0 if k == 0 else faults[k - 1] + lengths[k - 1]
        check(exc["cs_sel"] == "0x18" and exc["eflags"] == "0x6" and
              int(exc["gpr"][4], 16) == 0x7E8,
              f"RETF fault {k}: gate enters CS=0x18 with IF clear and 16-byte frame below ESP=0x7F8")
        check([int(x, 16) for x in exc["gpr"][:4]] == [want_eax, 0, 0, want_ebx] and
              exc["gpr"][6] == "0x22222222" and int(exc["gpr"][7], 16) == 0x1200 + 4 * k and
              int(exc["gpr"][5], 16) == length,
              f"RETF fault {k}: failure commits no GPR change; ESI/EDI/EBP intact")
        check([m.events[base + j]["instr"] for j in range(7)] == handler_insns,
              f"RETF fault {k}: handler runs seven expected commits")
        check(int(m.events[base]["gpr"][0], 16) == codes[k] and
              int(m.events[base]["gpr"][4], 16) == 0x7EC and
              int(m.events[base + 1]["gpr"][3], 16) == fault and
              int(m.events[base + 1]["gpr"][4], 16) == 0x7F0,
              f"RETF fault {k}: handler pops exact error code and saved EIP (no RIP-relative eip)")
        check(int(m.events[base + 2]["gpr"][3], 16) == fault + length and
              int(m.events[base + 4]["gpr"][7], 16) == 0x1204 + 4 * k,
              f"RETF fault {k}: EBP skips {length} bytes; recorded error advances EDI")
        check(m.events[base + 6]["instr"] == "iretd" and
              m.events[base + 6]["cs_sel"] == "0x8" and
              int(m.events[base + 6]["gpr"][4], 16) == 0x7F8 and
              m.events[base + 6]["eflags"] == "0x206",
              f"RETF fault {k}: IRETD restores caller CS, ESP=0x7F8, EFLAGS=0x206")
        marker = m.events[base + 7]
        check(marker["eip"] == hex(fault + length) and marker["instr"] == "mov r/m32,imm" and
              marker["cs_sel"] == "0x8" and int(marker["gpr"][4], 16) == 0x7F8,
              f"RETF fault {k}: sequential marker at fault+{length}, including prefix and imm16 forms")
    check([m.read_phys(0x1200 + 4 * i, 4) for i in range(15)] == codes,
          "fifteen final RAM error codes match hand expectations")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(15)] == markers,
          "fifteen ordered markers prove fault skips whole RETF, never imm16 cleanup side effect")
    check([m.read_phys(0x7E0 + 4 * i, 4) for i in range(8)] ==
          [0, 0, 0x38, 0xF24D, 8, 0x206, 0x0038CA14, 0x20],
          "final stack: stale error/IRETD frame below ESP; last bad 16-bit target and old high slot unchanged")
    check(m.regs == [0x38, 0, 0, 0xF24D, 0x7F8, 4, 0x22222222, 0x123C] and
          m.eflags == 0x206 and m.eip == 0xF258 and m.events[-1]["instr"] == "hlt",
          "final GPRs/EFLAGS/EIP: last error in EAX, repaired EIP in EBX, faulting RETF never committed")


def test_df_delivered_idt8() -> None:
    # Hand derivation from the contract: DIV ECX with ECX=0 raises #DE (no error
    # code) at 0xF074. IDT[0] is non-present, so delivery of that hardware
    # exception derives #NP(11, (0<<3)|2 = 2). IDT[11] is also absent, so
    # the model records that derived #NP and escalates to #DF(8,0); IDT[8] is
    # a valid interrupt gate
    # to 0x0018:0x0000F08B. The #DF frame is pushed below 0x800 as
    # [0 error][0xF074 saved EIP][0x00000008 saved CS][0x00000206 old EFLAGS],
    # leaving ESP=0x7F0. Entry clears IF/TF/NT; thus PUSHFD later reads 0x006.
    m = machine("T-PM-011_df_delivered_idt8")
    check(m.halted and m.last_reason is None, "#DF is delivered through valid IDT[8], not terminal")
    excs = exceptions(m)
    check(len(excs) == 3 and len(m.events) == 44 and
          [e["kind"] for e in m.events[26:29]] == ["exception", "exception", "exception"] and
          [e["seq"] for e in m.events if e["kind"] == "commit"] ==
          list(range(26)) + list(range(29, 44)),
          "44 events = 41 commits + 3 exceptions; DIV never commits and handler runs 15 commits")
    first, derived, second = excs
    check(first["name"] == "#DE" and first["vector"] == 0 and
          first["error_code"] is None and first["fault_eip"] == "0xf074" and
          first["eip"] == "0xf074" and first["cs_sel"] == "0x8" and
          first["eflags"] == "0x206" and first["delivery_fault"] == "#NP" and
          [int(x, 16) for x in first["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200],
          "first event is #DE without error code at DIV start; its absent gate derives #NP")
    check(derived["name"] == "#NP" and derived["vector"] == 11 and
          derived["error_code"] == "0x2" and derived["fault_eip"] == "0xf074" and
          derived["eip"] == "0xf074" and derived["cs_sel"] == "0x8" and
          derived["eflags"] == "0x206" and derived["delivery_fault"] == "#NP" and
          [int(x, 16) for x in derived["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200],
          "second event is derived #NP(11,2), preserving interrupted context; absent IDT[11] also fails")
    check(second["name"] == "#DF" and second["vector"] == 8 and
          second["error_code"] == "0x0" and second["fault_eip"] == "0xf074" and
          second["eip"] == "0xf074" and second["cs_sel"] == "0x18" and
          second["eflags"] == "0x6" and int(second["gpr"][4], 16) == 0x7F0,
          "second event is #DF with zero error code, original saved EIP, CS=0x18, ESP=0x7F0, IF/TF/NT clear")
    check([m.events[29 + j]["instr"] for j in range(15)] ==
          ["mov r/m32,r", "pushfd", "pop r32", "pop r32", "pop r32", "pop r32",
           "pop r32", "mov r32,imm", "mov r/m32,r", "mov r/m32,r", "mov r/m32,r",
           "mov r/m32,r", "mov r/m32,r", "mov r32,imm", "hlt"],
          "handler commits the expected save, frame pop, five stores, EDI restore and HLT")
    check([m.read_phys(0x7E0 + 4 * i, 4) for i in range(8)] ==
          [0, 0, 0, 6, 0, 0xF074, 8, 0x206],
          "final stack: handler PUSHFD value 6 at 0x7EC; #DF frame error/EIP/CS/EFLAGS at 0x7F0..0x7FC")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(8)] ==
          [0, 0xF074, 8, 0x206, 0x7F0, 6, 0, 0],
          "handler-saved slots: error=0, saved EIP=0xF074, CS=8, old EFLAGS=0x206, entry ESP=0x7F0, handler EFLAGS=6")
    check(m.regs == [0, 8, 0x206, 0xF074, 0x800, 0x55555555, 6, 0x1200] and
          m.eflags == 6 and m.eip == 0xF0B0 and m.events[-1]["instr"] == "hlt",
          "final GPR order EAX,ECX,EDX,EBX,ESP,EBP,ESI,EDI: error->EAX, CS->ECX, old EFLAGS->EDX, saved EIP->EBX, handler EFLAGS->ESI; halted at 0xF0B0")


def test_df_second_gate_invalid() -> None:
    # Hand derivation: the same DIV fault sees absent IDT[0], derives
    # #NP(11,2), then absent IDT[11] causes #DF(8,0). Here IDT[8] is also
    # non-present, so delivery of #DF fails while already handling #DF.
    # The trace records all three raise events; no frame is written.
    m = PMMachine()
    m.load_image(ROOT / "build" / "pm" / "T-PM-012_df_second_gate_invalid.bin")
    m.terminal_df_expected = True
    err = None
    try:
        m.run()
    except RuntimeError as exc:
        err = str(exc)
    check(err is not None and "terminal fault in reference" in err and
          m.last_reason == "#DF delivery failed after #DE: #NP" and m.halted,
          "model reports terminal double-fault delivery failure, not a runaway loop")
    check(len(m.events) == 29 and len(exceptions(m)) == 3 and
          [e["seq"] for e in m.events if e["kind"] == "commit"] == list(range(26)) and
          [e["kind"] for e in m.events[-3:]] == ["exception", "exception", "exception"],
          "29 events = 26 commits + exactly three exceptions; STI is the last commit")
    first, derived, second = m.events[-3], m.events[-2], m.events[-1]
    check(first["name"] == "#DE" and first["vector"] == 0 and
          first["error_code"] is None and first["fault_eip"] == "0xf074" and
          first["cs_sel"] == "0x8" and first["eflags"] == "0x206" and
          first["delivery_fault"] == "#NP",
          "first event records original #DE at DIV start and its derived #NP")
    check(derived["name"] == "#NP" and derived["vector"] == 11 and
          derived["error_code"] == "0x2" and derived["fault_eip"] == "0xf074" and
          derived["eip"] == "0xf074" and derived["cs_sel"] == "0x8" and
          derived["eflags"] == "0x206" and derived["delivery_fault"] == "#NP" and
          [int(x, 16) for x in derived["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200],
          "second event is derived #NP(11,2) at DIV start; delivery through absent IDT[11] fails")
    check(second["name"] == "#DF" and second["vector"] == 8 and
          second["error_code"] == "0x0" and second["fault_eip"] == "0xf074" and
          second["eip"] == "0xf074" and second["cause"] == "#DE" and
          second["delivery_fault"] == "#NP" and second["terminal"] is True,
          "third event is terminal #DF, error code 0, cause #DE, failed delivery #NP, same saved EIP")
    check(second["cs_sel"] == "0x8" and second["eflags"] == "0x206" and
          [int(x, 16) for x in second["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200] and
          m.eip == 0xF074 and m.eflags == 0x206 and m.regs[4] == 0x800,
          "terminal #DF leaves original CS/EFLAGS/GPRs/ESP unchanged; no handler or partial stack frame")
    check(all(m.read_phys(0x07E0 + 4 * i, 4) == 0 for i in range(8)) and
          all(m.read_phys(0x1240 + 4 * i, 4) == 0 for i in range(8)),
          "terminal failure writes no stack frame below original ESP=0x800 and never reaches the handler store region")


def test_soft_gate_to_gp_to_df() -> None:
    # Hand derivation from the actual bytes of this regression image:
    # INT 0x80 reads IDT descriptor slot 0x80, which contains the architectural
    # NOP-fill pattern 0x9090....  It is present but its type is not a 32-bit
    # interrupt/trap gate, so the unified rule gives #GP(13, (0x80<<3)|2 =
    # 0x402), not present-related #NP. (The assembly's GATE macro landed at
    # vector 14/0x21 due to its padding arithmetic, so vector 0x80 is not an
    # absent zero entry; the comment in the .asm is not the executed encoding.)
    # The original-vector #GP is recorded with derived=True. IDT[13] also
    # lacks a valid gate, deriving #NP(11, err2); delivery then escalates to
    # #DF(0,saved EIP still INT start). IDT[8] is valid, so the #DF frame is delivered on the original
    # stack and clears IF/TF/NT. EFLAGS before INT was 0x206 (IF set); at the
    # handler PUSHFD it is 0x006. Original GPRs are unchanged until handler
    # instructions pop them, and there is no commit for INT.
    m = machine("T-PM-013_soft_gate_to_gp_to_df")
    check(m.halted and m.last_reason is None, "#GP from bad software gate escalates to delivered #DF via IDT[8]")
    excs = exceptions(m)
    check(len(excs) == 2 and len(m.events) == 43 and
          [e["kind"] for e in m.events[26:28]] == ["exception", "exception"] and
          [e["seq"] for e in m.events if e["kind"] == "commit"] ==
          list(range(26)) + list(range(28, 43)),
          "43 events = 41 commits + 2 exceptions; INT never commits and handler runs 15 commits")
    first, second = excs
    check(first["name"] == "#GP" and first["vector"] == 13 and
          first["error_code"] == "0x402" and first["fault_eip"] == "0xf074" and
          first["eip"] == "0xf074" and first["cs_sel"] == "0x8" and
          first["eflags"] == "0x206" and first["delivery_fault"] == "#NP" and
          [int(x, 16) for x in first["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200],
          "first event: derived #GP(13,0x402) from invalid gate type at vector 0x80, saved at INT start; failed IDT[13] delivery is #NP")
    check(second["name"] == "#DF" and second["vector"] == 8 and
          second["error_code"] == "0x0" and second["fault_eip"] == "0xf074" and
          second["eip"] == "0xf074" and second["cs_sel"] == "0x18" and
          second["eflags"] == "0x6" and int(second["gpr"][4], 16) == 0x7F0,
          "second event: #DF(0) delivered with saved INT EIP, CS=0x18, ESP=0x7F0, IF/TF/NT clear")
    check([m.events[28 + j]["instr"] for j in range(15)] ==
          ["mov r/m32,r", "pushfd", "pop r32", "pop r32", "pop r32", "pop r32",
           "pop r32", "mov r32,imm", "mov r/m32,r", "mov r/m32,r", "mov r/m32,r",
           "mov r/m32,r", "mov r/m32,r", "mov r32,imm", "hlt"],
          "handler commits the expected save, frame pop, five stores, EDI restore and HLT")
    check([m.read_phys(0x7E0 + 4 * i, 4) for i in range(8)] ==
          [0, 0, 0, 6, 0, 0xF074, 8, 0x206],
          "final stack: PUSHFD value 6 at 0x7EC; #DF frame error/EIP/CS/EFLAGS at 0x7F0..0x7FC")
    check([m.read_phys(0x1240 + 4 * i, 4) for i in range(8)] ==
          [0, 0xF074, 8, 0x206, 0x7F0, 6, 0, 0],
          "handler slots show error 0 rather than 0x402, saved INT start, CS 8, old EFLAGS 0x206, ESP 0x7F0, handler EFLAGS 6")
    check(m.regs == [0, 8, 0x206, 0xF074, 0x800, 0x55555555, 6, 0x1200] and
          m.eflags == 6 and m.eip == 0xF0B0 and m.events[-1]["instr"] == "hlt",
          "final state after delivered #DF: handler-GPR results and halt at 0xF0B0")


def test_soft_gate_terminal() -> None:
    # Hand derivation as for T-PM-013: the image actually presents NOP pattern
    # 0x9090... at vector 0x80, so invalid gate type -> derived #GP(13,0x402).
    # IDT[13] is invalid, deriving #NP(11,err2). The original #GP was already
    # derived, so failure to deliver it escalates directly to #DF(8,0). IDT[8]
    # is invalid too, making this terminal. Record two raise events; no frame.
    m = PMMachine()
    m.load_image(ROOT / "build" / "pm" / "T-PM-014_soft_gate_to_gp_to_df_terminal.bin")
    m.terminal_df_expected = True
    err = None
    try:
        m.run()
    except RuntimeError as exc:
        err = str(exc)
    check(err is not None and "terminal fault in reference" in err and
          m.last_reason == "#DF delivery failed after #GP: #NP" and m.halted,
          "model reports terminal software-gate double-fault delivery failure")
    check(len(m.events) == 28 and len(exceptions(m)) == 2 and
          [e["seq"] for e in m.events if e["kind"] == "commit"] == list(range(26)) and
          [e["kind"] for e in m.events[-2:]] == ["exception", "exception"],
          "28 events = 26 commits + exactly two exceptions; STI is the last commit")
    first, second = m.events[-2], m.events[-1]
    check(first["name"] == "#GP" and first["vector"] == 13 and
          first["error_code"] == "0x402" and first["fault_eip"] == "0xf074" and
          first["cs_sel"] == "0x8" and first["eflags"] == "0x206" and
          first["delivery_fault"] == "#NP",
          "first event: derived #GP(13,0x402) from invalid gate type at vector 0x80, saved EIP at INT start, IDT[13] delivery derives #NP")
    check(second["name"] == "#DF" and second["vector"] == 8 and
          second["error_code"] == "0x0" and second["fault_eip"] == "0xf074" and
          second["eip"] == "0xf074" and second["cause"] == "#GP" and
          second["delivery_fault"] == "#NP" and second["terminal"] is True,
          "second event: terminal #DF(0), cause #GP, IDT[11] derived #NP and IDT[8] delivery failed, saved EIP still INT start")
    check(second["cs_sel"] == "0x8" and second["eflags"] == "0x206" and
          [int(x, 16) for x in second["gpr"]] ==
          [0x11111111, 0, 0x22222222, 0x33333333, 0x800, 0x55555555, 0x44444444, 0x1200] and
          m.eip == 0xF074 and m.eflags == 0x206 and m.regs[4] == 0x800,
          "terminal #DF leaves original CS/EFLAGS/GPRs/ESP unchanged; no INT commit or partial frame")
    check(all(m.read_phys(0x07E0 + 4 * i, 4) == 0 for i in range(8)) and
          all(m.read_phys(0x1240 + 4 * i, 4) == 0 for i in range(6)),
          "terminal software path writes no stack frame below original ESP and never reaches a handler")


def main() -> int:
    for fn in (test_descriptors, test_flat_boot, test_segment_caches,
               test_divide_retry, test_invalid_opcode, test_flags_stack,
               test_software_int, test_gate_failures, test_far_call_ret,
               test_far_call_faults, test_retf_target_faults,
               test_df_delivered_idt8, test_df_second_gate_invalid,
               test_soft_gate_to_gp_to_df, test_soft_gate_terminal):
        fn()
        print(f"PASS {fn.__name__}")
    print(f"selftest_pm_ref: PASS {checks} hand-calculated assertions")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
