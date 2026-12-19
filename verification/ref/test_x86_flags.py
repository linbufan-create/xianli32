"""Self-tests for the independent Xianli-32 EFLAGS/ALU model.

Run: python verification/ref/test_x86_flags.py
Uses only the Python standard library.  The exhaustive 8-bit oracle below
uses a second, deliberately different formulation (signed ranges, nibble
comparisons, parity table) from x86_flags.py.
"""

from __future__ import annotations

import random
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import x86_flags as xf  # noqa: E402

PARITY = [1 if bin(i).count("1") % 2 == 0 else 0 for i in range(256)]


def signed(v: int, width: int) -> int:
    sign = 1 << (width - 1)
    v &= (1 << width) - 1
    return v - (1 << width) if v & sign else v


def oracle_flags(width: int, r: int, cf: int, af: int, of: int) -> xf.Flags:
    return xf.Flags(
        cf=cf,
        pf=PARITY[r & 0xFF],
        af=af,
        zf=int(r == 0),
        sf=int(bool(r & (1 << (width - 1)))),
        of=of,
    )


def oracle_add(a: int, b: int, cin: int, width: int) -> tuple[int, xf.Flags]:
    mask = (1 << width) - 1
    sign = 1 << (width - 1)
    r = (a + b + cin) & mask
    cf = int(a + b + cin > mask)
    af = int((a & 15) + (b & 15) + cin > 15)
    sv = signed(a, width) + signed(b, width) + cin
    of = int(sv < -sign or sv > sign - 1)
    return r, oracle_flags(width, r, cf, af, of)


def oracle_sub(a: int, b: int, borrow: int, width: int) -> tuple[int, xf.Flags]:
    mask = (1 << width) - 1
    sign = 1 << (width - 1)
    r = (a - b - borrow) & mask
    cf = int(a < b + borrow)
    af = int((a & 15) < (b & 15) + borrow)
    sv = signed(a, width) - signed(b, width) - borrow
    of = int(sv < -sign or sv > sign - 1)
    return r, oracle_flags(width, r, cf, af, of)


class KnownVectors(unittest.TestCase):
    """Hand-computed edge cases from the Intel SDM flag definitions."""

    def test_add_overflow_max_plus_one(self) -> None:
        r, f = xf.add(0x7FFFFFFF, 1, 32)
        self.assertEqual(r, 0x80000000)
        self.assertEqual(f.as_dict(), dict(cf=0, pf=1, af=1, zf=0, sf=1, of=1))

    def test_add_wrap_all_ones_plus_one(self) -> None:
        r, f = xf.add(0xFFFFFFFF, 1, 32)
        self.assertEqual(r, 0)
        self.assertEqual(f.as_dict(), dict(cf=1, pf=1, af=1, zf=1, sf=0, of=0))

    def test_adc_with_carry_in(self) -> None:
        r, f = xf.adc(0xFFFFFFFF, 0, 1, 32)
        self.assertEqual(r, 0)
        self.assertEqual(f.cf, 1)
        self.assertEqual(f.af, 1)
        r2, f2 = xf.adc(0x7FFFFFFF, 0, 1, 32)
        self.assertEqual(r2, 0x80000000)
        self.assertEqual((f2.of, f2.sf, f2.cf), (1, 1, 0))

    def test_sub_borrow_and_overflow(self) -> None:
        r, f = xf.sub(0, 1, 32)
        self.assertEqual(r, 0xFFFFFFFF)
        self.assertEqual(f.as_dict(), dict(cf=1, pf=1, af=1, zf=0, sf=1, of=0))
        r, f = xf.sub(0x80000000, 1, 32)
        self.assertEqual(r, 0x7FFFFFFF)
        self.assertEqual((f.cf, f.of, f.sf, f.af), (0, 1, 0, 1))

    def test_sbb_with_borrow_in(self) -> None:
        r, f = xf.sbb(0, 0, 1, 32)
        self.assertEqual((r, f.cf, f.af, f.zf, f.sf, f.of), (0xFFFFFFFF, 1, 1, 0, 1, 0))
        r, f = xf.sbb(0x80000000, 0, 1, 32)
        self.assertEqual(r, 0x7FFFFFFF)
        self.assertEqual((f.cf, f.of), (0, 1))

    def test_logical_and_test_flags(self) -> None:
        r, f = xf.and_(0xF0F0F0F0, 0x0FF0, 32)
        self.assertEqual(r, 0x0F0)
        self.assertEqual((f.cf, f.of, f.af, f.sf, f.zf, f.pf), (0, 0, 0, 0, 0, 1))
        r, f = xf.or_(0x80000000, 0, 32)
        self.assertEqual((r, f.sf, f.cf, f.of), (0x80000000, 1, 0, 0))
        r, f = xf.xor(0xAAAAAAAA, 0xAAAAAAAA, 32)
        self.assertEqual((r, f.zf, f.pf), (0, 1, 1))
        f = xf.test(0x80000000, 0x80000000, 32)
        self.assertEqual((f.zf, f.sf, f.cf, f.of), (0, 1, 0, 0))

    def test_cmp_is_sub_flags_without_result(self) -> None:
        self.assertEqual(xf.cmp(5, 7, 32), xf.sub(5, 7, 32)[1])
        self.assertEqual(xf.cmp(7, 5, 32), xf.sub(7, 5, 32)[1])
        self.assertEqual(xf.test(5, 5, 32), xf.and_(5, 5, 32)[1])

    def test_inc_dec_preserve_cf(self) -> None:
        r, f = xf.inc(0x7FFFFFFF, 1, 32)
        self.assertEqual((r, f.of, f.sf, f.af, f.cf), (0x80000000, 1, 1, 1, 1))
        r, f = xf.inc(0xFFFFFFFF, 0, 32)
        self.assertEqual((r, f.zf, f.cf, f.af, f.pf), (0, 1, 0, 1, 1))
        r, f = xf.dec(0x80000000, 1, 32)
        self.assertEqual((r, f.of, f.sf, f.af, f.cf), (0x7FFFFFFF, 1, 0, 1, 1))
        r, f = xf.dec(0, 0, 32)
        self.assertEqual((r, f.zf, f.sf, f.cf, f.af), (0xFFFFFFFF, 0, 1, 0, 1))

    def test_neg_and_not(self) -> None:
        r, f = xf.neg(0, 32)
        self.assertEqual((r, f.cf, f.of, f.zf, f.sf, f.af), (0, 0, 0, 1, 0, 0))
        r, f = xf.neg(0x80000000, 32)
        self.assertEqual((r, f.cf, f.of, f.zf, f.sf), (0x80000000, 1, 1, 0, 1))
        r, f = xf.neg(0xFFFFFFFF, 32)
        self.assertEqual((r, f.cf, f.of, f.sf, f.pf), (1, 1, 0, 0, 0))  # 1 has odd parity
        r, f = xf.not_(0x80000000, 32)
        self.assertEqual(r, 0x7FFFFFFF)
        self.assertIsNone(f)
        self.assertEqual(xf.not_(0x0F, 8), (0xF0, None))

    def test_8bit_wraparound_and_sign(self) -> None:
        r, f = xf.add(0x7F, 1, 8)
        self.assertEqual((r, f.of, f.sf, f.af, f.cf), (0x80, 1, 1, 1, 0))
        r, f = xf.add(0xFF, 1, 8)
        self.assertEqual((r, f.cf, f.zf, f.af, f.pf), (0, 1, 1, 1, 1))
        r, f = xf.sub(0x80, 1, 8)
        self.assertEqual((r, f.of, f.sf, f.cf), (0x7F, 1, 0, 0))
        r, f = xf.inc(0x7F, 1, 8)
        self.assertEqual((r, f.of, f.sf, f.af, f.cf), (0x80, 1, 1, 1, 1))
        r, f = xf.dec(0x80, 0, 8)
        self.assertEqual((r, f.of, f.cf), (0x7F, 1, 0))

    def test_eflags_merge_preserves_unrelated_bits(self) -> None:
        unrelated = xf.TF | xf.IF | xf.DF | xf.IOPL_MASK | xf.ID
        eflags = 0x00000002 | unrelated
        merged = xf.eflags_from_flags(eflags, xf.Flags(1, 1, 1, 1, 1, 1))
        for flag in (xf.TF, xf.IF, xf.DF, xf.ID, 1 << 12, 1 << 13):
            self.assertTrue(merged & flag, hex(flag))
        self.assertEqual(merged & unrelated, unrelated)
        self.assertEqual(merged & xf.ALL_FLAGS, xf.ALL_FLAGS)
        # Only the selected flag bits change; pre-existing flags survive otherwise.
        cleared = xf.eflags_from_flags(0xFFFFFFFF, xf.Flags(0, 0, 0, 0, 0, 0), xf.LOGICAL_DEFINED)
        self.assertEqual(cleared & xf.ALL_FLAGS, xf.AF)  # undefined AF not written
        self.assertEqual(cleared & (xf.TF | xf.IF | (3 << 12)), xf.TF | xf.IF | (3 << 12))


class Exhaustive8(unittest.TestCase):
    def test_add_adc_sub_sbb_all_operands_and_carry_in(self) -> None:
        for a in range(256):
            for b in range(256):
                r1, f1 = oracle_add(a, b, 0, 8)
                got = xf.add(a, b, 8)
                self.assertEqual(got[0], r1, ("add", a, b))
                self.assertEqual(got[1], f1, ("add", a, b))
                for cin in (0, 1):
                    r, f = oracle_add(a, b, cin, 8)
                    gaz = xf.adc(a, b, cin, 8)
                    self.assertEqual(gaz[0], r, ("adc", a, b, cin))
                    self.assertEqual(gaz[1], f, ("adc", a, b, cin))
                    gaz = xf.sbb(a, b, cin, 8)
                    r, f = oracle_sub(a, b, cin, 8)
                    self.assertEqual(gaz[0], r, ("sbb", a, b, cin))
                    self.assertEqual(gaz[1], f, ("sbb", a, b, cin))
                got = xf.sub(a, b, 8)
                r2, f2 = oracle_sub(a, b, 0, 8)
                self.assertEqual(got[0], r2, ("sub", a, b))
                self.assertEqual(got[1], f2, ("sub", a, b))

    def test_logical_all_operands(self) -> None:
        for a in range(256):
            for b in range(256):
                for name, fn, val in (
                    ("and", xf.and_, a & b),
                    ("or", xf.or_, a | b),
                    ("xor", xf.xor, a ^ b),
                ):
                    r, f = fn(a, b, 8)
                    self.assertEqual(r, val, (name, a, b))
                    exp = xf.Flags(0, PARITY[val], 0, int(val == 0), int(bool(val & 0x80)), 0)
                    self.assertEqual(f, exp, (name, a, b))

    def test_inc_dec_neg_not_all_operands(self) -> None:
        for a in range(256):
            for cf in (0, 1):
                r, f = oracle_add(a, 0, 1, 8)
                got_r, got_f = xf.inc(a, cf, 8)
                self.assertEqual(got_r, r)
                self.assertEqual(got_f, xf.Flags(cf, f.pf, f.af, f.zf, f.sf, f.of))
                r, f = oracle_sub(a, 0, 1, 8)
                got_r, got_f = xf.dec(a, cf, 8)
                self.assertEqual(got_r, r)
                self.assertEqual(got_f, xf.Flags(cf, f.pf, f.af, f.zf, f.sf, f.of))
            got_r, got_f = xf.neg(a, 8)
            r, f = oracle_sub(0, a, 0, 8)
            self.assertEqual(got_r, r)
            self.assertEqual(got_f, f)
            self.assertEqual(xf.not_(a, 8), ((~a) & 0xFF, None))

    def test_alu_dispatcher(self) -> None:
        prev = xf.Flags(0, 0, 0, 0, 0, 0)
        self.assertEqual(xf.alu("add", 1, 2, 8)[0], 3)
        self.assertEqual(xf.alu("inc", 0xFF, 0, 8, prev)[0], 0)
        self.assertEqual(xf.alu("not", 0x0F, 0, 8)[0], 0xF0)
        self.assertIsNone(xf.alu("cmp", 1, 1, 8)[0])
        self.assertIsNone(xf.alu("test", 1, 1, 8)[0])
        with self.assertRaises(ValueError):
            xf.alu("inc", 1, 0, 8, None)
        with self.assertRaises(ValueError):
            xf.alu("shl", 1, 1, 8)


class WideRandomAnd16(unittest.TestCase):
    def test_exhaustive_16bit_oracle_arith(self) -> None:
        # All 65536 values against shift/borrow-sensitive partners: bounds for
        # INC/DEC over the whole 16-bit range (CF preservation checked too).
        for a in range(65536):
            for cf in (0, 1):
                r, f = xf.inc(a, cf, 16)
                exp_r, ef = oracle_add(a, 1, 0, 16)
                self.assertEqual(r, exp_r)
                self.assertEqual((f.cf, f.of, f.sf, f.zf, f.pf, f.af), (cf, ef.of, ef.sf, ef.zf, ef.pf, ef.af))
                r, f = xf.dec(a, cf, 16)
                exp_r, ef = oracle_sub(a, 1, 0, 16)
                self.assertEqual(r, exp_r)
                self.assertEqual((f.cf, f.of, f.sf, f.zf, f.pf, f.af), (cf, ef.of, ef.sf, ef.zf, ef.pf, ef.af))

    def test_random_32bit_binary_ops(self) -> None:
        rng = random.Random(0x584C3332)  # "XL32"
        edges = [0, 1, 2, 0x7F, 0x80, 0xFF, 0x7FFF, 0x8000, 0xFFFF, 0x7FFFFFFF,
                 0x80000000, 0xFFFFFFFE, 0xFFFFFFFF, 0x55555555, 0xAAAAAAAA, 0x10000, 0x100]
        pairs = [(a, b) for a in edges for b in edges]
        pairs += [(rng.getrandbits(32), rng.getrandbits(32)) for _ in range(3000)]
        for a, b in pairs:
            for cin in (0, 1):
                r, f = oracle_add(a, b, cin, 32)
                self.assertEqual(xf.adc(a, b, cin, 32), (r, f), ("adc", hex(a), hex(b), cin))
                r, f = oracle_sub(a, b, cin, 32)
                self.assertEqual(xf.sbb(a, b, cin, 32), (r, f), ("sbb", hex(a), hex(b), cin))
            r, f = oracle_add(a, b, 0, 32)
            self.assertEqual(xf.add(a, b, 32), (r, f))
            r, f = oracle_sub(a, b, 0, 32)
            self.assertEqual(xf.sub(a, b, 32), (r, f))
            for fn, val in ((xf.and_, a & b), (xf.or_, a | b), (xf.xor, a ^ b)):
                got_r, got_f = fn(a, b, 32)
                self.assertEqual(got_r, val)
                self.assertEqual(got_f, xf.Flags(0, PARITY[val & 0xFF], 0, int(val == 0), int(bool(val & 0x80000000)), 0))

    def test_random_32bit_unary_ops(self) -> None:
        rng = random.Random(0xC1C1E)
        vals = [0, 1, 0x7F, 0x80, 0xFF, 0x7FFF, 0x8000, 0xFFFF, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF]
        vals += [rng.getrandbits(32) for _ in range(2000)]
        for a in vals:
            for cf in (0, 1):
                r, f = xf.inc(a, cf, 32)
                er, ef = oracle_add(a, 1, 0, 32)
                self.assertEqual(r, er)
                self.assertEqual(f, xf.Flags(cf, ef.pf, ef.af, ef.zf, ef.sf, ef.of))
                r, f = xf.dec(a, cf, 32)
                er, ef = oracle_sub(a, 1, 0, 32)
                self.assertEqual(r, er)
                self.assertEqual(f, xf.Flags(cf, ef.pf, ef.af, ef.zf, ef.sf, ef.of))
            r, f = xf.neg(a, 32)
            er, ef = oracle_sub(0, a, 0, 32)
            self.assertEqual((r, f), (er, ef))
            self.assertEqual(xf.not_(a, 32), ((~a) & 0xFFFFFFFF, None))

    def test_api_guards_and_masks(self) -> None:
        self.assertEqual(xf.add(0x1FF, 0x100, 8)[0], 0xFF)  # inputs are masked to width
        self.assertEqual(xf.and_(0x1FF, 0xFF, 8)[0], 0xFF)
        self.assertEqual(xf.sub(-1, 0, 8)[0], 0xFF)  # Python negatives mask to width
        for bad in ((7,), (24,), (64,)):
            with self.assertRaises(ValueError):
                xf.add(1, 1, bad[0])
        with self.assertRaises(ValueError):
            xf.adc(1, 1, 2, 8)
        with self.assertRaises(ValueError):
            xf.sbb(1, 1, -1, 8)
        self.assertEqual(xf.Flags.from_bits(0xFFFFFFFF), xf.Flags(1, 1, 1, 1, 1, 1))
        self.assertEqual(xf.Flags(1, 1, 1, 1, 1, 1).bits(), xf.ALL_FLAGS)
        self.assertEqual(xf.ALL_FLAGS, 0x8D5)


if __name__ == "__main__":
    unittest.main(verbosity=2)
