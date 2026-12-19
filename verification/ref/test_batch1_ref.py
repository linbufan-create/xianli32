"""Hand-derived checks for batch-1 integer/control instructions.

All constants below are computed on paper from the published instruction
semantics and the frozen batch-1 contract; nothing is imported from DUT traces.
Run: python verification/ref/test_batch1_ref.py
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import m2_ref as m  # noqa: E402

FLAGS = 0x00000CD5  # CF/PF/AF/ZF/SF/OF/DF patterned; untouched by these ops


def machine(code: bytes, regs: dict[int, int] | None = None, mem: dict[int, int] | None = None) -> m.M2Machine:
    mach = m.M2Machine()
    mach.rom[0xF000:0xF000 + len(code)] = code
    mach.eip = 0xF000
    mach.eflags = FLAGS
    for idx, val in (regs or {}).items():
        mach.regs[idx] = val & m.MASK32
    for addr, val in (mem or {}).items():
        mach.ram[addr] = val & 0xFF
    return mach


def put(mach: m.M2Machine, addr: int, width: int, value: int) -> None:
    mach.ram[addr:addr + width // 8] = (value & ((1 << width) - 1)).to_bytes(width // 8, "little")


def test_cmov_hand_vectors() -> None:
    # 66 0F 44 D8 = CMOVE EBX,EAX.  True writes full EBX; false still commits
    # and leaves EBX and every flag bit untouched.
    code = bytes.fromhex("660F44D8")
    mach = machine(code, {0: 0x11223344, 3: 0xAABBCCDD})
    ev = mach.step()
    assert ev["kind"] == "commit" and ev["next_eip"] == 0xF004 and mach.eip == 0xF004
    assert mach.regs[3] == 0x11223344 and mach.eflags == FLAGS
    assert mach.last_eflags_mask == m.MASK32
    mach = machine(code, {0: 0x11223344, 3: 0xAABBCCDD})
    mach.eflags = FLAGS & ~m.ZF_B
    mach.step()
    assert mach.regs[3] == 0xAABBCCDD and mach.eflags == (FLAGS & ~m.ZF_B)
    assert mach.last_eflags_mask == m.MASK32

    # 0F 45 D8 = CMOVNE BX,AX (operand size 16): only BX changes.
    mach = machine(bytes.fromhex("0F45D8"), {0: 0xDEAD1234, 3: 0xBEEF5678})
    mach.eflags = FLAGS & ~m.ZF_B
    mach.step()
    assert mach.regs[3] == 0xBEEF1234 and mach.eflags == (FLAGS & ~m.ZF_B)

    # 66 0F 44 1E 00 12 = CMOVE EBX,[0x1200], source memory value 0x55667788.
    mach = machine(bytes.fromhex("660F441E0012"), {3: 0xAABBCCDD}, {0x1200 + i: (0x55667788 >> (8 * i)) & 0xFF for i in range(4)})
    mach.step()
    assert mach.regs[3] == 0x55667788 and mach.eip == 0xF006 and mach.eflags == FLAGS

    # False memory-source CMOV: destination and flags stay unchanged.  The
    # frozen contract still performs the source read, which is checked on RTL
    # separately with an out-of-range source (faulting read even when false).
    mach = machine(bytes.fromhex("660F441E0012"), {3: 0xAABBCCDD}, {0x1200 + i: (0x55667788 >> (8 * i)) & 0xFF for i in range(4)})
    mach.eflags = 0
    mach.step()
    assert mach.regs[3] == 0xAABBCCDD and mach.eip == 0xF006 and mach.eflags == 0


def test_enter32_hand_vectors() -> None:
    # 66 C8 10 00 20: ENTER 0x0010,0x20 (low five nesting bits = 0).
    mach = machine(bytes.fromhex("66C8100020"), {4: 0x00007FF0, 5: 0x0000AAAA})
    mach.step()
    assert mach.regs[5] == 0x00007FEC and mach.regs[4] == 0x00007FDC
    assert mach.read_mem(0x7FEC, 4) == 0x0000AAAA and mach.eflags == FLAGS
    assert mach.eip == 0xF005

    # 66 C8 08 00 02: ENTER 8,2, ESP=7FF0, EBP=8000; [EBP-4]=12345678.
    mem: dict[int, int] = {}
    for i in range(4):
        mem[0x7FFC + i] = (0x12345678 >> (8 * i)) & 0xFF
    mach = machine(bytes.fromhex("66C8080002"), {4: 0x00007FF0, 5: 0x00008000}, mem)
    mach.step()
    assert mach.regs[5] == 0x00007FEC and mach.regs[4] == 0x00007FDC
    assert mach.read_mem(0x7FEC, 4) == 0x00008000  # original EBP
    assert mach.read_mem(0x7FE8, 4) == 0x12345678  # copied display entry [EBP-4]
    assert mach.read_mem(0x7FE4, 4) == 0x00007FEC  # frame temp (ESP after first push)
    assert mach.read_mem(0x7FFC, 4) == 0x12345678  # source untouched
    assert mach.eflags == FLAGS

    # 66 C8 0C 00 A1: imm8=0xA1 masks to nesting 1; alloc 12.
    mach = machine(bytes.fromhex("66C80C00A1"), {4: 0x00007FF0, 5: 0x00008000})
    mach.step()
    assert mach.regs[5] == 0x00007FEC and mach.regs[4] == 0x00007FDC
    assert mach.read_mem(0x7FEC, 4) == 0x00008000
    assert mach.read_mem(0x7FE8, 4) == 0x00007FEC


def test_enter16_hand_vector() -> None:
    # C8 04 00 02: 16-bit ENTER 4,2.  High halves must survive stack pointer
    # arithmetic; EBP high half survives the 16-bit frame load destination.
    mach = machine(bytes.fromhex("C8040002"), {4: 0xABCD8000, 5: 0x12349000}, {0x8FFE: 0xEF, 0x8FFF: 0xBE})
    mach.step()
    assert mach.regs[4] == 0xABCD7FF6
    assert mach.regs[5] == 0x12347FFE
    assert mach.read_mem(0x7FFE, 2) == 0x9000   # original BP pushed first
    assert mach.read_mem(0x7FFC, 2) == 0xBEEF   # copied word from [BP-2]
    assert mach.read_mem(0x7FFA, 2) == 0x7FFE   # pushed frame temp low word
    assert mach.read_mem(0x8FFE, 2) == 0xBEEF
    assert mach.eflags == FLAGS

    # C8 FE FF 01: 16-bit ENTER 0xFFFE,1 from SP=0004.  Pushes wrap 0004 ->
    # 0002 -> 0000 and allocation wraps 0000 - FFFE -> 0002; high halves stay.
    mach = machine(bytes.fromhex("C8FEFF01"), {4: 0x11110004, 5: 0x2222FFFE})
    mach.step()
    assert mach.regs[4] == 0x11110002 and mach.regs[5] == 0x22220002
    assert mach.read_mem(0x0002, 2) == 0xFFFE and mach.read_mem(0x0000, 2) == 0x0002


def test_leave_hand_vectors() -> None:
    # 66 C9 = LEAVE32.  EBP <- [SS:EBP], ESP <- old EBP + 4.
    mach = machine(bytes.fromhex("66C9"), {4: 0x00007F00, 5: 0x00007FF0}, {0x7FF0 + i: (0x11223344 >> (8 * i)) & 0xFF for i in range(4)})
    mach.step()
    assert mach.regs[5] == 0x11223344 and mach.regs[4] == 0x00007FF4
    assert mach.eip == 0xF002 and mach.eflags == FLAGS
    assert mach.read_mem(0x7FF0, 4) == 0x11223344

    # C9 = LEAVE16.  EBP keeps its old upper half; ESP keeps its own upper
    # half and receives low16(old EBP + 2).
    mach = machine(bytes.fromhex("C9"), {4: 0xABCD7FF8, 5: 0x12347FFE}, {0x7FFE: 0x34, 0x7FFF: 0x90})
    mach.step()
    assert mach.regs[5] == 0x12349034 and mach.regs[4] == 0xABCD8000
    assert mach.eip == 0xF001 and mach.eflags == FLAGS
    assert mach.read_mem(0x7FFE, 2) == 0x9034


def test_near_indirect_hand_vectors() -> None:
    # FF D0 = CALL AX (16-bit).  Push next EIP=F002 as a word.
    mach = machine(bytes.fromhex("FFD0"), {0: 0xDEAD1234, 4: 0xABCD7FF8})
    mach.step()
    assert mach.eip == 0x00001234 and mach.regs[4] == 0xABCD7FF6
    assert mach.read_mem(0x7FF6, 2) == 0xF002 and mach.regs[0] == 0xDEAD1234
    assert mach.eflags == FLAGS

    # 66 FF D0 = CALL EAX; target full 32 bits, push dword next EIP=F003.
    mach = machine(bytes.fromhex("66FFD0"), {0: 0xDEAD1234, 4: 0x00007FF8})
    mach.step()
    assert mach.eip == 0xDEAD1234 and mach.regs[4] == 0x00007FF4
    assert mach.read_mem(0x7FF4, 4) == 0x0000F003 and mach.eflags == FLAGS

    # FF 16 00 12 = CALL WORD [0x1200], len 4, target 2345.
    mach = machine(bytes.fromhex("FF160012"), {4: 0x00008000}, {0x1200: 0x45, 0x1201: 0x23})
    mach.step()
    assert mach.eip == 0x2345 and mach.regs[4] == 0x00007FFE
    assert mach.read_mem(0x7FFE, 2) == 0xF004

    # 66 FF 16 00 12 = CALL DWORD [0x1200], len 5, target 00012345.
    mem = {0x1200: 0x45, 0x1201: 0x23, 0x1202: 0x01, 0x1203: 0x00}
    mach = machine(bytes.fromhex("66FF160012"), {4: 0x00008000}, mem)
    mach.step()
    assert mach.eip == 0x00012345 and mach.regs[4] == 0x00007FFC
    assert mach.read_mem(0x7FFC, 4) == 0x0000F005

    # JMP AX clears the upper half of EIP; no stack/flag effects.
    mach = machine(bytes.fromhex("FFE0"), {0: 0xDEAD1234, 4: 0x00007FF8})
    mach.step()
    assert mach.eip == 0x00001234 and mach.regs[4] == 0x00007FF8 and mach.eflags == FLAGS
    # JMP EAX loads all 32 target bits.
    mach = machine(bytes.fromhex("66FFE0"), {0: 0xDEAD1234, 4: 0x00007FF8})
    mach.step()
    assert mach.eip == 0xDEAD1234 and mach.regs[4] == 0x00007FF8
    # FF 26 00 12 / 66 FF 26 00 12 = JMP WORD/DWORD [0x1200].
    mach = machine(bytes.fromhex("FF260012"), {4: 0x00008000}, {0x1200: 0x45, 0x1201: 0x23})
    mach.step()
    assert mach.eip == 0x2345 and mach.regs[4] == 0x00008000
    mach = machine(bytes.fromhex("66FF260012"), {4: 0x00008000}, mem)
    mach.step()
    assert mach.eip == 0x00012345 and mach.regs[4] == 0x00008000 and mach.eflags == FLAGS


def test_multibyte_nop_hand_vectors() -> None:
    # 67 0F 1F 80 00 00 20 00: dword [eax+0x00200000], reg field 0.  Eight
    # bytes consumed; 0x200000 is outside the 1 MiB RAM, so an actual read
    # would raise #MC.  A pure length-only NOP must not access it.
    mach = machine(bytes.fromhex("670F1F8000002000"), {0: 0})
    mach.step()
    assert mach.eip == 0xF008 and mach.regs[0] == 0 and mach.eflags == FLAGS
    assert all(ev["kind"] == "commit" for ev in mach.events)

    # 0F 1F 40 7F in 16-bit address size: [BX+SI+0x7f], four bytes.
    mach = machine(bytes.fromhex("0F1F407F"), {3: 0x1000, 6: 0x0008})
    mach.step()
    assert mach.eip == 0xF004 and mach.regs[3] == 0x1000 and mach.regs[6] == 0x0008 and mach.eflags == FLAGS
    # 66 0F 1F C0: register form with 32-bit operand size, four bytes.
    mach = machine(bytes.fromhex("660F1FC0"))
    mach.step()
    assert mach.eip == 0xF004 and mach.eflags == FLAGS

    # 0F 1F C8 has modrm.reg=1: invalid, #UD at instruction start, no commit.
    mach = machine(bytes.fromhex("0F1FC8"), {0: 0x12345678})
    ev = mach.step()
    assert ev["kind"] == "exc" and ev["vector"] == 6 and ev["saved_eip"] == 0xF000
    assert mach.eip == 0xF000 and mach.halted and mach.regs[0] == 0x12345678 and mach.eflags == FLAGS
    assert all(e["kind"] != "commit" for e in mach.events)


if __name__ == "__main__":
    for name, fn in sorted(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            print("PASS", name)
    print("SUMMARY hand-derived batch-1 checks passed")
