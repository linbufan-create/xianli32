#!/usr/bin/env python3
"""Regression tests for the independent M1 reference interpreter.

Run from the repository root or any directory:
    python verification/ref/test_m1_ref.py -v

The tests cover decoder negative cases, tricky EFLAGS semantics, and compare
all 12 M1 images against frozen golden records in tests/m1/expected.
"""
from __future__ import annotations

import json
import subprocess
import sys
import unittest
from pathlib import Path

REF_DIR = Path(__file__).resolve().parent
ROOT = REF_DIR.parent
sys.path.insert(0, str(REF_DIR))
import m1_ref  # noqa: E402

IMAGES = ROOT / "build" / "m1"
EXPECTED = ROOT / "tests" / "m1" / "expected"
M1_NAMES = [
    "T-M1-001_reset_nop_hlt",
    "T-M1-002_mov_imm_gprs",
    "T-M1-003_mov_rm_mem",
    "T-M1-004_alu_flags",
    "T-M1-005_logic_test",
    "T-M1-006_inc_dec_cf",
    "T-M1-007_jcc_all16",
    "T-M1-008_stack_call_ret",
    "T-M1-009_prefix_addr32",
    "T-M1-011_reserved_ud",
    "T-M1-012_neg_not",
    "T-M1-013_misaligned",
]
GPRS = ("EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI")


def run_image(name: str, max_steps: int = 20000) -> tuple[m1_ref.Machine, list[dict]]:
    m = m1_ref.Machine()
    m.load_rom(IMAGES / (name + ".bin"))
    events = m.run(max_steps=max_steps)
    return m, events


def run_code(code: bytes, max_steps: int = 16) -> tuple[m1_ref.Machine, list[dict]]:
    """Load raw bytes at reset-ROM offset 0xF000 and run without the reset stub."""
    assert len(code) <= 0x1000
    image = bytearray(0x10000)
    image[0xF000:0xF000 + len(code)] = code
    m = m1_ref.Machine()
    m.load_rom(bytes(image))
    m.eip = 0xF000
    events = []
    while not m.halted and len(events) < max_steps:
        events.append(m.step())
    if not m.halted:
        raise AssertionError("microprogram did not halt")
    return m, events


class GoldenTests(unittest.TestCase):
    """Frozen expected records: final state, RAM regions, canonical trace."""

    def test_goldens_match_reference(self) -> None:
        for name in M1_NAMES:
            with self.subTest(name=name):
                image = IMAGES / (name + ".bin")
                golden_path = EXPECTED / (name + ".expected.json")
                self.assertTrue(image.exists(), f"missing image {image}; run tools/build_m1_images.py")
                self.assertTrue(golden_path.exists(), f"missing golden {golden_path}; run tools/gen_m1_expected.py")
                golden = json.loads(golden_path.read_text(encoding="utf-8"))
                actual = m1_ref.expected_record(image, max_steps=20000)
                self.assertEqual(golden["schema"], "xianli32-m1-expected/1")
                self.assertEqual(actual, golden)
                self.assertEqual(actual["signature"]["ud_count"] + actual["signature"]["mc_count"],
                                 1 if name.endswith("reserved_ud") else 0)

    def test_golden_sha_and_traces_are_stable(self) -> None:
        # Regenerating from a fresh Machine must give identical file bytes.
        for name in M1_NAMES:
            with self.subTest(name=name):
                golden_path = EXPECTED / (name + ".expected.json")
                golden_bytes = golden_path.read_bytes()
                again = m1_ref.expected_record(IMAGES / (name + ".bin"), max_steps=20000)
                self.assertEqual((json.dumps(again, indent=2) + "\n").encode("utf-8"), golden_bytes)


class DirectedStateTests(unittest.TestCase):
    """Hand-written expectations independent of the golden generator output."""

    def test_reset_and_t001(self) -> None:
        m = m1_ref.Machine()
        self.assertEqual((m.eip, m.eflags, m.cr0, m.cs_base), (0xFFF0, 0x2, 0x60000010, 0xFFFF0000))
        m, events = run_image("T-M1-001_reset_nop_hlt")
        self.assertEqual([e["mnemonic"] for e in events], ["JMP", "NOP", "NOP", "HLT"])
        self.assertEqual(events[0]["eip"], 0xFFF0)
        self.assertEqual(events[0]["instr"], "e90df0")
        self.assertEqual([e["eip"] for e in events[1:]], [0xF000, 0xF001, 0xF003])
        self.assertTrue(m.halted)
        self.assertEqual((m.eip, m.eflags, m.ud_count, m.mc_count), (0xF003, 0x2, 0, 0))

    def test_t002_mov_imm_and_partial_regs(self) -> None:
        m, events = run_image("T-M1-002_mov_imm_gprs")
        self.assertEqual(len(events), 18)
        self.assertEqual([f"{v:08X}" for v in m.regs],
                         ["11225511", "55666622", "99AA7733", "DDEE8844",
                          "00008000", "CAFEBABE", "0BADF00D", "13579BDF"])
        self.assertEqual([f"0x{v:08X}" for v in m.regs], m.signature()["gpr"])
        self.assertEqual(m.eflags, 0x2)

    def test_t003_mov_rm_and_memory(self) -> None:
        m, events = run_image("T-M1-003_mov_rm_mem")
        self.assertEqual(len(events), 28)
        self.assertEqual(m.regs[0], 0x1122A55A)
        self.assertEqual(m.regs[1], 0x0000A55A)
        self.assertEqual(m.regs[2], 0xA1B2C3D4)
        self.assertEqual(m.regs[3], 0x55667788)
        self.assertEqual(m.regs[5], 0x55667788)
        self.assertEqual(m.regs[6], 0x1122A55A)
        self.assertEqual(m.regs[7], 0x1122A55A)
        self.assertEqual(m.ram_region_hex(0x1000, 0x16),
                         "44332211d4c3b2a15aa57e00efbeadde88776655d4c3")
        self.assertEqual(m.ud_count + m.mc_count, 0)

    def test_t004_alu_flags_key_steps(self) -> None:
        m, events = run_image("T-M1-004_alu_flags")
        self.assertEqual(len(events), 31)
        alu = [(e["mnemonic"], e["eip"], int(e["eflags"], 16),
                int(e["gpr"][0], 16), int(e["gpr"][1], 16), int(e["gpr"][2], 16))
               for e in events if e["mnemonic"] in ("ADD", "ADC", "SUB", "SBB", "CMP")]
        expected = [
            ("ADD", 0xF012, 0x057, 0x00000000, 0x00000000, 0x00000000),
            ("ADC", 0xF015, 0x002, 0x00000002, 0x00000000, 0x00000000),
            ("ADD", 0xF01E, 0x896, 0x00000002, 0x80000000, 0x00000000),
            ("SUB", 0xF021, 0x816, 0x00000002, 0x7FFFFFFF, 0x00000000),
            ("SBB", 0xF024, 0x002, 0x00000002, 0x7FFFFFFE, 0x00000000),
            ("ADD", 0xF033, 0x093, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("ADC", 0xF036, 0x093, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("SUB", 0xF039, 0x097, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFF),
            ("SBB", 0xF042, 0x082, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("CMP", 0xF045, 0x086, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("CMP", 0xF048, 0x046, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("ADD", 0xF050, 0x057, 0x00000000, 0x7FFFFFFE, 0xFFFFFFFE),
            ("ADC", 0xF052, 0x002, 0x00000002, 0x7FFFFFFE, 0xFFFFFFFE),
            ("SUB", 0xF056, 0x812, 0x00000002, 0x7FFFFF7F, 0xFFFFFFFE),
            ("SBB", 0xF058, 0x006, 0x00000002, 0x7FFFFF7E, 0xFFFFFFFE),
            ("ADD", 0xF05C, 0x892, 0x00000002, 0x7FFFFF7E, 0xFFFFFF80),
            ("SUB", 0xF05E, 0x097, 0x00000002, 0x7FFFFF7E, 0xFFFFFF81),
            ("SBB", 0xF061, 0x812, 0x00000002, 0x7FFFFF7E, 0xFFFFFF7F),
        ]
        self.assertEqual(alu, expected)
        self.assertEqual(m.eflags, 0x812)
        self.assertEqual(f"{m.regs[0]:08X}", "00000002")
        self.assertEqual(f"{m.regs[1]:08X}", "7FFFFF7E")
        self.assertEqual(f"{m.regs[2]:08X}", "FFFFFF7F")

    def test_t005_logic_test(self) -> None:
        m, events = run_image("T-M1-005_logic_test")
        self.assertEqual(len(events), 26)
        self.assertEqual([hex(v) for v in m.regs],
                         ["0x7f0fff7f", "0x0", "0x80000000", "0xff00ff0",
                          "0x8000", "0x0", "0x7fff8000", "0x55555555"])
        # AND/OR/XOR/TEST clear CF and OF; parity/sign/zero on low 8 bits.
        self.assertEqual(m.eflags, 0x46)
        mnemonics = [e["mnemonic"] for e in events]
        self.assertEqual(mnemonics.count("TEST"), 6)
        self.assertEqual(mnemonics.count("AND"), 3)
        self.assertEqual(mnemonics.count("OR"), 3)
        self.assertEqual(mnemonics.count("XOR"), 3)
        self.assertEqual(mnemonics.count("MOV"), 9)
        self.assertEqual(m.ud_count + m.mc_count, 0)

    def test_t006_inc_dec_preserve_cf(self) -> None:
        m, events = run_image("T-M1-006_inc_dec_cf")
        self.assertEqual(len(events), 37)
        prev_flags = int(events[0]["eflags"], 16)
        n_inc = n_dec = 0
        for e in events:
            flags = int(e["eflags"], 16)
            if e["mnemonic"] in ("INC", "DEC"):
                self.assertEqual(flags & 1, prev_flags & 1,
                                 f"INC/DEC changed CF at {e['eip']:04x}: {e}")
                n_inc += e["mnemonic"] == "INC"
                n_dec += e["mnemonic"] == "DEC"
            prev_flags = flags
        self.assertGreaterEqual(n_inc, 8)
        self.assertGreaterEqual(n_dec, 8)
        # Explicit CF=1 cases: 7FFFFFFF+1 and 0+(-1) keep CF=1.
        by_eip = {e["eip"]: e for e in events if e["kind"] == "commit"}
        self.assertEqual((int(by_eip[0xF01B]["eflags"], 16), by_eip[0xF01B]["gpr"][1]),
                         (0x897, "0x80000000"))
        self.assertEqual(by_eip[0xF01D]["gpr"][1], "0x7FFFFFFF")
        self.assertEqual(int(by_eip[0xF01D]["eflags"], 16) & 1, 1)
        self.assertEqual((int(by_eip[0xF025]["eflags"], 16), by_eip[0xF025]["gpr"][2]),
                         (0x057, "0x00000000"))
        self.assertEqual(int(by_eip[0xF063]["eflags"], 16) & 1, 1)
        self.assertEqual(int(by_eip[0xF065]["eflags"], 16), 0x097)
        self.assertEqual(m.eflags, 0x097)
        self.assertEqual([f"{v:08X}" for v in m.regs],
                         ["00000000", "7FFFFF7F", "FFFFFFFF", "00000000",
                          "00008000", "00000000", "FFFFFFFF", "7FFFFFFF"])

    def test_t007_jcc_all_16_conditions(self) -> None:
        m, events = run_image("T-M1-007_jcc_all16")
        self.assertEqual(len(events), 135)
        jcc = [e for e in events if e["mnemonic"] == "Jcc"]
        self.assertEqual(len(jcc), 36)
        taken = [e for e in jcc if e["next_eip"] != ((e["eip"] + e["len"]) & 0xFFFF)]
        not_taken = [e for e in jcc if e["next_eip"] == ((e["eip"] + e["len"]) & 0xFFFF)]
        self.assertEqual((len(taken), len(not_taken)), (18, 18))
        self.assertEqual(sum(e["instr"].startswith("660f84") for e in jcc), 2)
        self.assertEqual(sum(e["instr"].startswith("0f85") for e in jcc), 2)
        self.assertEqual([e["eip"] for e in events if e["kind"] != "commit"], [])
        self.assertEqual(m.regs[7], 0xFFFF)
        self.assertEqual(m.regs[4], 0x8000)
        for idx, value in enumerate(m.regs):
            if idx not in (4, 7):
                self.assertEqual(value, 0, GPRS[idx])
        self.assertEqual(m.eflags, 0x46)

    def test_t008_stack_call_ret(self) -> None:
        m, events = run_image("T-M1-008_stack_call_ret")
        self.assertEqual(len(events), 22)
        self.assertEqual([f"{v:08X}" for v in m.regs],
                         ["00008000", "FFFFFFFF", "12345678", "55555555",
                          "00008000", "00007FF4", "ABCDEF01", "89ABCDEF"])
        self.assertEqual(m.eflags, 0x12)
        self.assertEqual(m.ram_region_hex(0x7FE4, 0x14),
                         "01efcdab38f00000ffffffff7856341222f00000")
        mnem = [e["mnemonic"] for e in events]
        self.assertEqual(mnem.count("CALL"), 2)
        self.assertEqual(mnem.count("RET"), 2)
        self.assertEqual(mnem.count("PUSH"), 5)
        self.assertEqual(mnem.count("POP"), 5)

    def test_t009_addr32_and_16bit_ea(self) -> None:
        m, events = run_image("T-M1-009_prefix_addr32")
        self.assertEqual(len(events), 35)
        self.assertEqual([f"{v:08X}" for v in m.regs],
                         ["0F1E2D3C", "31415926", "24681357", "31415926",
                          "00008000", "00001020", "0F1E2D3C", "00000004"])
        self.assertEqual(m.eflags, 0x2)
        self.assertEqual(m.ram_region_hex(0x1000, 8), "bebafeca00000000")
        self.assertEqual(m.ram_region_hex(0x1008, 4), "5a000000")
        self.assertEqual(m.ram_region_hex(0x100C, 4), "57136824")
        self.assertEqual(m.ram_region_hex(0x1014, 4), "57136824")
        self.assertEqual(m.ram_region_hex(0x1018, 0x18), "00" * 0x18)
        self.assertEqual(m.ram_region_hex(0x1030, 4), "3c2d1e0f")
        self.assertEqual(m.ram_region_hex(0x1040, 4), "26594131")
        self.assertEqual(m.ram_region_hex(0x1080, 4), "68245713")
        self.assertEqual(m.ram_region_hex(0x10A0, 4), "ddccbbaa")
        self.assertEqual(m.ud_count + m.mc_count, 0)

    def test_t011_reserved_ud_is_precise(self) -> None:
        m, events = run_image("T-M1-011_reserved_ud")
        self.assertEqual(len(events), 5)
        self.assertEqual([e["mnemonic"] for e in events[:4]], ["JMP", "MOV", "MOV", "XOR"])
        exc = events[4]
        self.assertEqual(exc, {"seq": 4, "kind": "exc", "vector": 6, "error_code": 0,
                               "has_error": False, "saved_eip": 0xF00F,
                               "reason": "FE/FF /digit not in M1 subset"})
        self.assertTrue(m.halted)
        self.assertEqual((m.eip, m.ud_count, m.mc_count), (0xF00F, 1, 0))
        # Faulting MOV ECX,imm must not retire; flags/EIP stay at the faulting insn.
        self.assertEqual(m.regs, [0x11111111, 0, 0, 0, 0x8000, 0, 0, 0])
        self.assertEqual(m.eflags, 0x46)

    def test_t012_neg_not(self) -> None:
        m, events = run_image("T-M1-012_neg_not")
        self.assertEqual(len(events), 21)
        negs = [(e["eip"], int(e["eflags"], 16), int(e["gpr"][0], 16), int(e["gpr"][3], 16))
                for e in events if e["mnemonic"] == "NEG"]
        self.assertEqual(negs, [
            (0xF00C, 0x046, 0x00000000, 0x00000000),
            (0xF015, 0x097, 0xFFFFFFFF, 0x00000000),
            (0xF01E, 0x887, 0x80000000, 0x00000000),
            (0xF02F, 0x883, 0x7FFFFF80, 0x00000000),
            (0xF035, 0x097, 0x7FFFFF7F, 0x000000FF),
            (0xF040, 0x097, 0x7FFFFF7F, 0x000000FF),
        ])
        # NOT (reg/mem, 8/32-bit) never changes EFLAGS.
        for before, after in zip(events, events[1:]):
            if after["mnemonic"] == "NOT":
                self.assertEqual(after["eflags"], before["eflags"], f"NOT changed flags at {after['eip']:04x}")
        self.assertEqual([e["mnemonic"] for e in events].count("NOT"), 4)
        self.assertEqual(m.ram_region_hex(0x1040, 8), "fffffffff0000000")
        self.assertEqual((hex(m.regs[0]), hex(m.regs[3]), m.eflags), ("0x7fffff7f", "0xff", 0x097))

    def test_t013_misaligned_and_wrap(self) -> None:
        m, events = run_image("T-M1-013_misaligned")
        self.assertEqual(len(events), 18)
        self.assertEqual(m.ram_region_hex(0x1000, 4), "020177ef")
        self.assertEqual(m.ram_region_hex(0x1004, 4), "beadde00")
        self.assertEqual(m.ram_region_hex(0x1008, 4), "00000000")
        self.assertEqual(m.ram_region_hex(0x7E0E, 4), "04030201")
        self.assertEqual([f"{v:08X}" for v in m.regs],
                         ["DEADBEEF", "DEADBEEF", "01020304", "11223344",
                          "00008000", "BEEF7701", "01020304", "01020304"])
        self.assertEqual((m.eip, m.eflags), (0xF051, 0x2))
        self.assertEqual(m.ud_count + m.mc_count, 0)


class DecoderBoundaryTests(unittest.TestCase):
    """Negative and boundary decoding, driven by raw bytes."""

    def test_reserved_or_out_of_subset_opcode_raises_ud(self) -> None:
        cases = {
            "duplicate_66": "6666b800000000f4",
            "lock_prefix": "f090f4",
            "rep_prefix": "f3f4",
            "segment_prefix": "2ef4",
            "0f_escape": "0f0bf4",
            "moffs_A3": "a330100000f4",
            "group81_without_66": "81c001000000f4",
            "add_eax_imm32_without_66": "05010000f4",
            "group83_without_66": "83c001f4",
            "mov_rm_imm_without_66": "c70034120000f4",
            "near_call_without_66": "e80000f4",
            "near_ret_without_66": "c3f4",
            "push_imm8_without_66": "6a01f4",
            "FF_group_digit7": "66ff38f4",
            "FE_group_digit7": "fe38f4",
            "stosb_AA": "aaf4",
        }
        for label, hexstr in cases.items():
            with self.subTest(case=label):
                m, events = run_code(bytes.fromhex(hexstr))
                self.assertEqual(len(events), 1, f"{label}: faulting opcode must not retire")
                exc = events[0]
                self.assertEqual((exc["kind"], exc["vector"], exc["error_code"], exc["has_error"],
                                  exc["saved_eip"]), ("exc", 6, 0, False, 0xF000))
                self.assertTrue(m.halted)
                self.assertEqual((m.eip, m.ud_count, m.mc_count), (0xF000, 1, 0))
                self.assertEqual(m.regs, [0] * 8)
                self.assertEqual(m.eflags, 0x2)

    def test_short_and_long_inc_dec_are_equivalent(self) -> None:
        # MOV ECX,-1; INC ECX; MOV EDX,1; DEC EDX; HLT
        short = run_code(bytes.fromhex("66b9ffffffff664166ba01000000664af4"))[0]
        long = run_code(bytes.fromhex("66b9ffffffff66ffc166ba0100000066ffca f4".replace(" ", "")))[0]
        self.assertEqual(short.regs, long.regs)
        self.assertEqual(short.eflags, long.eflags)
        self.assertEqual((short.regs[1], short.regs[2], short.eflags), (0, 0, 0x46))
        self.assertEqual(short.regs[3:], long.regs[3:])

    def test_sign_extended_imm8_and_dec_preserves_cf(self) -> None:
        # MOV EAX,0; ADD EAX,-1; DEC EAX; HLT => EAX=FFFFFFFE, CF stays 0.
        m, events = run_code(bytes.fromhex("66b8000000006683c0ff6648f4"))
        self.assertEqual([e["instr"] for e in events],
                         ["66b800000000", "6683c0ff", "6648", "f4"])
        self.assertEqual(m.regs[0], 0xFFFFFFFE)
        self.assertEqual(int(events[1]["eflags"], 16), 0x86)
        self.assertEqual(m.eflags & 1, 0)
        self.assertEqual(m.eflags, 0x82)

    def test_neg_min_int32_and_size_prefixes(self) -> None:
        # MOV EAX,80000000; NEG EAX; HLT => OF=CF=1, result unchanged.
        m, _ = run_code(bytes.fromhex("66b80000008066f7d8f4"))
        self.assertEqual(m.regs[0], 0x80000000)
        self.assertEqual(m.eflags, 0x887)

    def test_push_imm8_sign_extends(self) -> None:
        # MOV ESP,8000; PUSH imm8 -1 (66 6A FF); POP ECX; HLT
        m, events = run_code(bytes.fromhex("66bc00800000666aff6659f4"))
        self.assertEqual([e["instr"] for e in events],
                         ["66bc00800000", "666aff", "6659", "f4"])
        self.assertEqual(m.regs[1], 0xFFFFFFFF)
        self.assertEqual(m.regs[4], 0x8000)
        self.assertEqual(m.ram_region_hex(0x7FFC, 4), "ffffffff")

    def test_step_after_halt_is_noop(self) -> None:
        m, _ = run_code(b"\xf4")
        before = m.signature()
        self.assertIsNone(m.step())
        self.assertEqual(m.signature(), before)


def ensure_images() -> None:
    if not all((IMAGES / (n + ".bin")).exists() for n in M1_NAMES):
        print("M1 images missing; running tools/build_m1_images.py", file=sys.stderr)
        subprocess.run([sys.executable, str(ROOT / "tools" / "build_m1_images.py")], check=True)


if __name__ == "__main__":
    ensure_images()
    unittest.main(verbosity=2)
