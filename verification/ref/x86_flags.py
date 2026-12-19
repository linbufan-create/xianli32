"""Independent IA-32 integer ALU / EFLAGS reference for Xianli-32 verification.

Scope: 8/16/32-bit integer add, adc, sub, sbb, cmp, and, or, xor, test,
inc, dec, neg, not.  This module is deliberately small, dependency-free and
written from the Intel SDM definition, NOT from the RTL or from QEMU.

Defined flags: CF PF AF ZF SF OF.  AF after logical operations is
architecturally undefined; the model uses 0 and reports that via
`defined_mask()` so differential checkers can ignore it when required.

Bit positions in EFLAGS: CF=0 PF=2 AF=4 ZF=6 SF=7 OF=11.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Final

WIDTHS: Final = (8, 16, 32)
CF: Final = 1 << 0
PF: Final = 1 << 2
AF: Final = 1 << 4
ZF: Final = 1 << 6
SF: Final = 1 << 7
OF: Final = 1 << 11
# Non-status EFLAGS bits used by later tests / merge checks.
TF: Final = 1 << 8
IF: Final = 1 << 9
DF: Final = 1 << 10
IOPL_MASK: Final = 3 << 12
NT: Final = 1 << 14
RF: Final = 1 << 16
VM: Final = 1 << 17
AC: Final = 1 << 18
ID: Final = 1 << 21
ALL_FLAGS: Final = CF | PF | AF | ZF | SF | OF
# Arithmetic instructions define all six status flags.
ARITH_DEFINED: Final = ALL_FLAGS
# Logical instructions leave AF undefined (model writes 0).
LOGICAL_DEFINED: Final = ALL_FLAGS & ~AF
# INC/DEC leave CF unchanged; NOT leaves every flag unchanged.
INC_DEC_DEFINED: Final = ALL_FLAGS & ~CF


@dataclass(frozen=True)
class Flags:
    cf: int
    pf: int
    af: int
    zf: int
    sf: int
    of: int

    def bits(self) -> int:
        return (
            ((self.cf & 1) << 0)
            | ((self.pf & 1) << 2)
            | ((self.af & 1) << 4)
            | ((self.zf & 1) << 6)
            | ((self.sf & 1) << 7)
            | ((self.of & 1) << 11)
        )

    @classmethod
    def from_bits(cls, bits: int) -> "Flags":
        return cls(
            cf=(bits >> 0) & 1,
            pf=(bits >> 2) & 1,
            af=(bits >> 4) & 1,
            zf=(bits >> 6) & 1,
            sf=(bits >> 7) & 1,
            of=(bits >> 11) & 1,
        )

    def as_dict(self) -> dict[str, int]:
        return {k: getattr(self, k) for k in ("cf", "pf", "af", "zf", "sf", "of")}


def eflags_from_flags(eflags: int, flags: Flags, write_mask: int = ALL_FLAGS) -> int:
    """Merge a flag group into an EFLAGS image.

    Only bits selected by write_mask are replaced; all other EFLAGS bits are
    preserved.  Bits inside write_mask but not in ALL_FLAGS are zeroed, as the
    RTL flag write mask only covers CF/PF/AF/ZF/SF/OF.
    """
    keep = ~(write_mask & ALL_FLAGS) & 0xFFFFFFFF
    return (eflags & keep) | (flags.bits() & write_mask & ALL_FLAGS)


def _check_width(width: int) -> None:
    if width not in WIDTHS:
        raise ValueError(f"width must be one of {WIDTHS}, got {width}")


def _mask(width: int) -> int:
    return (1 << width) - 1


def _parity_even(v: int) -> int:
    return 1 if (v & 0xFF).bit_count() % 2 == 0 else 0


def _add_core(a: int, b: int, carry_in: int, width: int) -> tuple[int, Flags]:
    _check_width(width)
    if carry_in not in (0, 1):
        raise ValueError("carry_in must be 0 or 1")
    mask = _mask(width)
    sign = 1 << (width - 1)
    a &= mask
    b &= mask
    full = a + b + carry_in
    r = full & mask
    cf = 1 if full > mask else 0
    of = 1 if ((a ^ r) & (b ^ r) & sign) != 0 else 0
    af = 1 if ((a ^ b ^ r) & 0x10) != 0 else 0
    flags = Flags(
        cf=cf,
        pf=_parity_even(r),
        af=af,
        zf=1 if r == 0 else 0,
        sf=1 if (r & sign) != 0 else 0,
        of=of,
    )
    return r, flags


def _sub_core(a: int, b: int, borrow_in: int, width: int) -> tuple[int, Flags]:
    _check_width(width)
    if borrow_in not in (0, 1):
        raise ValueError("borrow_in must be 0 or 1")
    mask = _mask(width)
    sign = 1 << (width - 1)
    a &= mask
    b &= mask
    full = a - b - borrow_in
    r = full & mask
    cf = 1 if full < 0 else 0
    of = 1 if (((a ^ b) & (a ^ r)) & sign) != 0 else 0
    af = 1 if ((a ^ b ^ r) & 0x10) != 0 else 0
    flags = Flags(
        cf=cf,
        pf=_parity_even(r),
        af=af,
        zf=1 if r == 0 else 0,
        sf=1 if (r & sign) != 0 else 0,
        of=of,
    )
    return r, flags


def add(a: int, b: int, width: int = 32) -> tuple[int, Flags]:
    return _add_core(a, b, 0, width)


def adc(a: int, b: int, carry_in: int, width: int = 32) -> tuple[int, Flags]:
    return _add_core(a, b, carry_in, width)


def sub(a: int, b: int, width: int = 32) -> tuple[int, Flags]:
    return _sub_core(a, b, 0, width)


def sbb(a: int, b: int, borrow_in: int, width: int = 32) -> tuple[int, Flags]:
    return _sub_core(a, b, borrow_in, width)


def cmp(a: int, b: int, width: int = 32) -> Flags:
    """CMP is SUB without writeback; return the flags only."""
    return sub(a, b, width)[1]


def _logical(a: int, b: int, width: int, op: str) -> tuple[int, Flags]:
    _check_width(width)
    mask = _mask(width)
    sign = 1 << (width - 1)
    a &= mask
    b &= mask
    if op == "and":
        r = a & b
    elif op == "or":
        r = a | b
    elif op == "xor":
        r = a ^ b
    else:
        raise ValueError(op)
    flags = Flags(
        cf=0,
        pf=_parity_even(r),
        af=0,  # undefined on hardware; deterministic model convention
        zf=1 if r == 0 else 0,
        sf=1 if (r & sign) != 0 else 0,
        of=0,
    )
    return r, flags


def and_(a: int, b: int, width: int = 32) -> tuple[int, Flags]:
    return _logical(a, b, width, "and")


def or_(a: int, b: int, width: int = 32) -> tuple[int, Flags]:
    return _logical(a, b, width, "or")


def xor(a: int, b: int, width: int = 32) -> tuple[int, Flags]:
    return _logical(a, b, width, "xor")


def test(a: int, b: int, width: int = 32) -> Flags:
    """TEST is AND without writeback; return the flags only."""
    return and_(a, b, width)[1]


def inc(a: int, prev_cf: int, width: int = 32) -> tuple[int, Flags]:
    _check_width(width)
    r, f = _add_core(a, 0, 1, width)
    # INC/DEC preserve CF from before the instruction.
    return r, Flags(cf=prev_cf & 1, pf=f.pf, af=f.af, zf=f.zf, sf=f.sf, of=f.of)


def dec(a: int, prev_cf: int, width: int = 32) -> tuple[int, Flags]:
    _check_width(width)
    r, f = _sub_core(a, 0, 1, width)
    return r, Flags(cf=prev_cf & 1, pf=f.pf, af=f.af, zf=f.zf, sf=f.sf, of=f.of)


def neg(a: int, width: int = 32) -> tuple[int, Flags]:
    # NEG is 0 - operand.  CF is 0 only for operand 0; OF is set for min_int.
    return _sub_core(0, a, 0, width)


def not_(a: int, width: int = 32) -> tuple[int, Flags | None]:
    """NOT: return (~a) masked; flags are untouched (None)."""
    _check_width(width)
    return (~a) & _mask(width), None


# Mnemonic-style helper used by m1_ref and by random test generators.
def alu(op: str, a: int, b: int = 0, width: int = 32, flags: Flags | None = None) -> tuple[int | None, Flags | None]:
    """Execute an integer ALU operation.

    Returns (result, flags).  result is None for flag-only ops (CMP/TEST).
    flags is None for NOT (no flag update).  INC/DEC require `flags` for CF.
    """
    op = op.lower()
    if op == "add":
        return add(a, b, width)
    if op == "adc":
        return adc(a, b, 0 if flags is None else flags.cf, width)
    if op == "sub":
        return sub(a, b, width)
    if op == "sbb":
        return sbb(a, b, 0 if flags is None else flags.cf, width)
    if op == "cmp":
        return None, cmp(a, b, width)
    if op == "and":
        return and_(a, b, width)
    if op == "or":
        return or_(a, b, width)
    if op == "xor":
        return xor(a, b, width)
    if op == "test":
        return None, test(a, b, width)
    if op == "inc":
        if flags is None:
            raise ValueError("INC requires previous flags for CF preservation")
        return inc(a, flags.cf, width)
    if op == "dec":
        if flags is None:
            raise ValueError("DEC requires previous flags for CF preservation")
        return dec(a, flags.cf, width)
    if op == "neg":
        return neg(a, width)
    if op == "not":
        return not_(a, width)
    raise ValueError(f"unsupported ALU op {op!r}")
