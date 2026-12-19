"""Hand-vector and short-program self-tests for the independent M2 model.

These are intentionally separate from generated golden files: each expected
value here was derived by hand from the SDM, so a modelling mistake is caught
before it can be frozen into a DUT contract.
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import m2_ref as m  # noqa: E402

CF, PF, AF, ZF, SF, OF = 0x1, 0x4, 0x10, 0x40, 0x80, 0x800


def raw(code: bytes, mem: dict[int, bytes] | None = None, regs: dict[int, int] | None = None) -> m.M2Machine:
    mach = m.M2Machine()
    mach.rom[0xF000:0xF000 + len(code)] = code
    mach.eip = 0xF000
    for idx, val in (regs or {}).items():
        mach.regs[idx] = val & 0xFFFFFFFF
    for addr, data in (mem or {}).items():
        mach.ram[addr:addr + len(data)] = data
    return mach


def status(flags_bits: int) -> dict[str, int]:
    return {"CF": int(bool(flags_bits & CF)), "PF": int(bool(flags_bits & PF)), "AF": int(bool(flags_bits & AF)),
            "ZF": int(bool(flags_bits & ZF)), "SF": int(bool(flags_bits & SF)), "OF": int(bool(flags_bits & OF))}


def test_shift_helpers() -> None:
    cases = [
        # op, value, raw count, width, old CF -> result, defined status bits, defined mask
        ("SHL", 0x80000001, 1, 32, 0, 0x00000002, CF | OF, CF | PF | SF | ZF | OF),
        ("SHL", 0x80000000, 1, 32, 0, 0x00000000, CF | PF | ZF | OF, CF | PF | SF | ZF | OF),
        ("SHL", 0xC0000000, 1, 32, 0, 0x80000000, CF | PF | SF, CF | PF | SF | ZF | OF),
        ("SHR", 0x80000001, 1, 32, 0, 0x40000000, CF | PF | OF, CF | PF | SF | ZF | OF),
        ("SAR", 0x80000000, 1, 32, 0, 0xC0000000, PF | SF, CF | PF | SF | ZF | OF),
        ("SAR", 0xFFFFFFFF, 31, 32, 0, 0xFFFFFFFF, CF | PF | SF, CF | PF | SF | ZF),
        ("SHR", 0xFFFFFFFF, 32, 32, 0, 0xFFFFFFFF, 0, 0),  # count & 31 == 0: unchanged, no flags
        ("SHL", 0xFFFFFFFF, 33, 32, 0, 0xFFFFFFFE, CF | SF, CF | PF | SF | ZF | OF),
        ("SHL", 0x80000001, 31, 32, 0, 0x80000000, PF | SF, CF | PF | SF | ZF),
        ("ROL", 0x80000001, 1, 32, 0, 0x00000003, CF | OF, CF | OF),
        ("ROR", 0x00000001, 1, 32, 0, 0x80000000, CF | OF, CF | OF),
        ("RCL", 0x80000000, 1, 32, 0, 0x00000000, CF | OF, CF | OF),
        ("RCR", 0x00000001, 1, 32, 0, 0x00000000, CF, CF | OF),
        ("RCL", 0x80000001, 2, 32, 0, 0x00000005, 0, CF),
        ("ROL", 0x80000000, 32, 32, 0, 0x80000000, 0, 0),
        ("ROR", 0x00000001, 1, 8, 0, 0x80, CF | OF, CF | OF),
        ("ROL", 0x8001, 1, 16, 0, 0x0003, CF | OF, CF | OF),
        ("SHR", 0x8000, 16, 16, 0, 0x0000, CF | PF | ZF, CF | PF | SF | ZF),
    ]
    for op, val, rawc, width, oldcf, want_res, want_bits, want_mask in cases:
        res, bits, defined = m.shift_result(op, val, rawc, width, oldcf)
        assert res == want_res, (op, hex(val), rawc, width, "result", hex(res), hex(want_res))
        assert bits & defined == want_bits & defined, (op, hex(val), rawc, "flags", hex(bits), hex(want_bits))
        assert defined == want_mask, (op, hex(val), rawc, width, "mask", hex(defined), hex(want_mask))


def test_double_shift_helpers() -> None:
    res, bits, defined = m.double_shift("SHLD", 0x12345678, 0x9ABCDEF0, 4, 32)
    assert res == 0x23456789 and bits & defined == CF and defined == CF | PF | SF | ZF
    res, bits, defined = m.double_shift("SHRD", 0x12345678, 0x9ABCDEF0, 4, 32)
    assert res == 0x01234567 and bits & defined == CF and defined == CF | PF | SF | ZF
    res, bits, defined = m.double_shift("SHLD", 0x1234, 0xABCD, 16, 16)
    assert res == 0xABCD and bits & defined == SF and defined == CF | PF | SF | ZF
    res, bits, defined = m.double_shift("SHRD", 0x8000, 0x0001, 1, 16)
    assert res == 0xC000 and bits & defined == (SF | PF) and defined == CF | PF | SF | ZF | OF
    assert m.double_shift("SHLD", 0x11223344, 0x55667788, 0x20, 32) == (0x11223344, 0, 0)
    assert m.double_shift("SHRD", 0x11223344, 0x55667788, 0x20, 32)[0] == 0x11223344
    # raw count 0x21 masks to 1
    res, bits, defined = m.double_shift("SHLD", 0x12345678, 0x9ABCDEF0, 0x21, 32)
    assert res == 0x2468ACF1 and defined == CF | PF | SF | ZF | OF


def test_muldiv_helpers() -> None:
    assert m.sdiv_trunc(-7, 2) == (-3, -1)
    assert m.sdiv_trunc(7, -2) == (-3, 1)
    assert m.sdiv_trunc(-0x80000000, 1)[0] == -0x80000000
    assert m.sext(0x8000, 16) == -32768


def test_alu_shift_flags_machine() -> None:
    # mov eax,0x80000001 ; sar eax,1 ; hlt
    mach = raw(bytes.fromhex("66b801000080 66c1f801 f4"))
    # RTL contract: SHL/SHR/SAR deterministically clear AF even when it arrived
    # as 1 from an earlier instruction; a later flag-preserving MOV must carry 0.
    mach.eflags |= AF
    events = mach.run()
    assert len(events) == 3
    assert mach.regs[0] == 0xC0000000
    assert mach.eflags & (CF | SF | PF | ZF | OF) == (CF | SF | PF)
    assert events[-2]["eflags_mask"] == "0xFFFFFFFF" and not (int(events[-2]["eflags"], 16) & AF)
    # MOV must observe the cleared AF, not a stale architecturally-undefined bit.
    mach = raw(bytes.fromhex("66b801000080 66d1f8 66b855555555 f4"))
    mach.eflags |= AF
    events = mach.run()
    assert events[-2]["eflags_mask"] == "0xFFFFFFFF" and not (mach.eflags & AF)
    # 16-bit default: mov ax,0x8000; shl ax,1 -> 0, CF=1, OF=1, ZF=1, PF=1
    mach = raw(bytes.fromhex("b80080 c1e001 f4"))
    mach.run()
    assert mach.regs[0] == 0 and mach.eflags & (CF | PF | ZF | OF) == (CF | PF | ZF | OF)
    # count zero must not touch flags; compare through mask
    mach = raw(bytes.fromhex("66b801000080 b80080 c1e000 f4"))
    events = mach.run()
    assert events[-2]["eflags_mask"] == "0xFFFFFFFF" and mach.eflags == 0x2


def test_double_shift_machine_operand_size() -> None:
    # Regression: 0F A4/AC with 66 prefix are 32-bit SHLD/SHRD with imm8;
    # without the prefix they are 16-bit. Earlier decoder forced width=16
    # for the imm8 opcodes and rejected these legal 32-bit imm counts.
    mach = raw(bytes.fromhex("66b878563412 66bbf0debc9a 660fa4d804 f4"))
    mach.run()
    assert mach.regs[0] == 0x23456789
    assert mach.eflags & (CF | OF) == CF
    mach = raw(bytes.fromhex("66b878563412 66bbf0debc9a 660facd804 f4"))
    mach.run()
    assert mach.regs[0] == 0x01234567
    assert mach.eflags & (CF | OF) == CF
    mach = raw(bytes.fromhex("bbcdab b83412 0fa4d804 0facd804 f4"))
    events = mach.run()
    # SHLD AX: 0x1234<<4 | 0xABCD>>12 = 0x234A; SHRD AX after that:
    # 0x234A>>4 | (0xABCD&0xF)<<12 = 0xD234.
    assert mach.regs[0] & 0xFFFF == 0xD234
    assert mach.regs[3] & 0xFFFF == 0xABCD
    # count 4: OF undefined; AF is never defined for SHLD/SHRD and masked too.
    assert events[-2]["eflags_mask"] == "0xFFFFF7EF"


def test_alu_accumulator_imm_and_setcc_machine() -> None:
    # Regression: 0x3C (CMP AL,imm8) and its sibling accumulator-immediate
    # opcodes were wrongly rejected as #UD by the 0xC4 opcode mask.
    mach = raw(bytes.fromhex("b080 3c7f 0f90c2 f4"))   # mov al,80h; cmp al,7Fh; seto dl; hlt
    events = mach.run()
    assert len(events) == 4 and events[-2]["kind"] == "commit"
    assert mach.regs[2] & 0xFF == 1
    assert mach.eflags & (CF | PF | AF | ZF | SF | OF) == (AF | OF)
    # boundary equality -> ZF=PF=1, CF=OF=SF=0
    mach = raw(bytes.fromhex("b055 3c55 0f94c3 f4"))   # cmp al,55h; sete bl
    mach.run()
    assert mach.regs[3] & 0xFF == 1
    assert mach.eflags & (CF | PF | AF | ZF | SF | OF) == (PF | ZF)
    # 32-bit accumulator immediate add/sub
    mach = raw(bytes.fromhex("66b810000000 660535120000 662d01000000 f4"))
    mach.run()
    assert mach.regs[0] == 0x1244   # 0x10 + 0x1235 - 1


def test_lea_sib_no_base_disp32_machine() -> None:
    # Regression: 32-bit ModRM mod=0 r/m=4 with SIB base=101 is
    # [index*scale + disp32]; the decoder must consume the disp32. The old
    # decoder stopped after the SIB byte and executed its immediate as code.
    # lea eax,[ecx*4+0x12345678] ; hlt   (ECX=0x10)
    mach = raw(bytes.fromhex("66678d048d78563412 f4"), regs={1: 0x10})
    events = mach.run()
    assert len(events) == 2
    assert mach.regs[0] == 0x123456B8
    assert events[-2]["eflags"] == "0x00000002"
    # Also exercise a plain LEA disp32 with no index and negative disp8 SIB.
    # lea ebx,[ecx*2-1] : mod=01 SIB base=101 uses disp8 (-1), not disp32.
    # SIB scale=2(01) index=ecx base=101 -> 0x4D; disp8 -1.
    mach = raw(bytes.fromhex("66678d5c4dff f4"), regs={1: 0x1000})
    mach.run()
    assert mach.regs[3] == 0x2000 - 1


def test_mul_imul_machine() -> None:
    # mov eax,-1 ; mov ecx,2 ; mul ecx -> edx:eax=0x1fffffffe, CF=OF=1
    mach = raw(bytes.fromhex("66b8ffffffff 66b902000000 66f7e1 f4"))
    mach.run()
    assert mach.regs[0] == 0xFFFFFFFE and mach.regs[2] == 1
    assert (mach.eflags & (CF | OF)) == (CF | OF)
    # mov al,0x80 ; mov bl,0x7f ; imul bl -> ax=0xc080 (-16256), CF=OF=1
    mach = raw(bytes.fromhex("b080 b37f f6eb f4"))
    mach.run()
    assert (mach.regs[0] & 0xFFFF) == 0xC080 and (mach.eflags & (CF | OF)) == (CF | OF)
    # mov al,0xff (-1) ; mov bl,0x7f ; imul bl -> ax=0xff81 (-127), CF=OF=0
    mach = raw(bytes.fromhex("b0ff b37f f6eb f4"))
    mach.run()
    assert (mach.regs[0] & 0xFFFF) == 0xFF81 and (mach.eflags & (CF | OF)) == 0
    # mov eax,0x1001 ; mov ecx,0x1001 ; imul eax,ecx -> 0x01002001 CF=OF=0
    mach = raw(bytes.fromhex("66b801100000 66b901100000 660fafc1 f4"))
    mach.run()
    assert mach.regs[0] == 0x01002001 and (mach.eflags & (CF | OF)) == 0
    # mov eax,0x7fffffff ; imul eax,eax -> 1 with CF=OF=1
    mach = raw(bytes.fromhex("66b8ffffff7f 660fafc0 f4"))
    mach.run()
    assert mach.regs[0] == 1 and (mach.eflags & (CF | OF)) == (CF | OF)
    # three operand: imul ecx,eax,-2 with eax=0x7fffffff -> ecx=2, CF=OF=1
    mach = raw(bytes.fromhex("66b8ffffff7f 666bc8fe f4"))
    mach.run()
    assert mach.regs[1] == 2 and (mach.eflags & (CF | OF)) == (CF | OF)


def test_div_machine() -> None:
    # eax=100, edx=0, ecx=7 ; div ecx -> eax=14 edx=2 ; no status flags compared
    mach = raw(bytes.fromhex("66b864000000 6631d2 66b907000000 66f7f1 f4"))
    events = mach.run()
    assert mach.regs[0] == 14 and mach.regs[2] == 2
    assert events[-2]["eflags_mask"] == m.m1_ref._hex(m.MASK32 & ~m.STATUS_BITS)
    # idiv: edx:eax=-100, ecx=7 -> q=-14 rem=-2
    mach = raw(bytes.fromhex("66b89cffffff 66baffffffff 66b907000000 66f7f9 f4"))
    mach.run()
    assert mach.regs[0] == (-14 & 0xFFFFFFFF) and mach.regs[2] == (-2 & 0xFFFFFFFF)
    # divide by zero: eax=5 preserved, EXC vector 0 saved at start, no commit
    mach = raw(bytes.fromhex("66b805000000 6631c9 66f7f1 f4"))
    events = mach.run()
    assert mach.regs[0] == 5 and mach.regs[2] == 0 and mach.halted
    exc = events[-1]
    assert exc["kind"] == "exc" and exc["vector"] == 0 and exc["has_error"] is False
    assert exc["saved_eip"] == 0xF000 + 9
    # INT_MIN / -1 -> #DE, no partial write (edx:eax unchanged)
    mach = raw(bytes.fromhex("66b800000080 66baffffffff 66b9ffffffff 66f7f9 f4"))
    events = mach.run()
    assert mach.regs[0] == 0x80000000 and mach.regs[2] == 0xFFFFFFFF
    assert events[-1]["kind"] == "exc" and events[-1]["vector"] == 0
    # 8-bit unsigned: AX=0x0205 (517) / BL=0x10 -> AL=0x20, AH=0x05 => AX=0x0520
    mach = raw(bytes.fromhex("b80502 b310 f6f3 f4"))
    mach.run()
    assert (mach.regs[0] & 0xFFFF) == 0x0520
    # 8-bit idiv overflow: ax=0x8000 (-32768), bl=0xff (-1) -> q=32768 not fit int8 -> #DE
    mach = raw(bytes.fromhex("b80080 b3ff f6fb f4"))
    events = mach.run()
    assert events[-1]["kind"] == "exc" and events[-1]["vector"] == 0
    assert (mach.regs[0] & 0xFFFF) == 0x8000


def test_lea_movx_bswap_machine() -> None:
    # mov ebx,0x100 ; mov esi,3 ; lea eax,[ebx+esi*4+0x10] -> 0x11c, flags unchanged
    # lea eax,[ebx+esi*4+0x10]: 67 (32-bit addressing in 16-bit code) 66 8d 44 b3 10
    mach = raw(bytes.fromhex("66bb00010000 66be03000000 67668d44b310 f4"))
    mach.run()
    assert mach.regs[0] == 0x11C and mach.eflags == 0x2
    # movzx eax,bl after mov ebx,0x80ff? use mov ebx,0x12340080; movzx eax,bl -> 0x80
    mach = raw(bytes.fromhex("66bb80003412 660fb6c3 f4"))
    mach.run()
    assert mach.regs[0] == 0x80
    # movsx eax,bl -> 0xffffff80
    mach = raw(bytes.fromhex("66bb80003412 660fbec3 f4"))
    mach.run()
    assert mach.regs[0] == 0xFFFFFF80
    # movsx ax, bl -> 0xff80 written only low 16 of eax
    mach = raw(bytes.fromhex("66bb80003412 0fbec3 f4"))
    mach.run()
    assert mach.regs[0] == 0xFF80
    # movzx eax, bx with ebx=0x12340080 -> 0x80
    mach = raw(bytes.fromhex("66bb80003412 660fb7c3 f4"))
    mach.run()
    assert mach.regs[0] == 0x80
    # mov eax,0x11223344; bswap eax -> 0x44332211
    mach = raw(bytes.fromhex("66b844332211 660fc8 f4"))
    mach.run()
    assert mach.regs[0] == 0x44332211
    # bswap without 66 must #UD
    mach = raw(bytes.fromhex("0fc8 f4"))
    ev = mach.run()
    assert ev[0]["kind"] == "exc" and ev[0]["vector"] == 6


def test_cbw_cwd_machine() -> None:
    # cbw: mov ax,0x0080; cbw -> ax=0xff80, upper eax remains whatever; use mov eax,0x12340080? 66 b8 80003412 then cbw => 0x1234ff80
    mach = raw(bytes.fromhex("66b880003412 6698 f4"))
    # 66 98 is CWDE (signextend AX=0x0080 => +128); fix test separately below
    mach.run()
    assert mach.regs[0] == 0x80
    mach = raw(bytes.fromhex("66b880003412 98 f4"))  # CBW
    mach.run()
    assert mach.regs[0] == 0x1234FF80
    mach = raw(bytes.fromhex("66b880ff3412 6698 f4"))  # CWDE signextends AX=0xff80
    mach.run()
    assert mach.regs[0] == 0xFFFFFF80
    mach = raw(bytes.fromhex("66b800000080 6699 f4"))  # CDQ
    mach.run()
    assert mach.regs[2] == 0xFFFFFFFF
    mach = raw(bytes.fromhex("b80080 99 f4"))  # CWD from AX
    mach.run()
    assert (mach.regs[2] & 0xFFFF) == 0xFFFF


def test_strings_machine() -> None:
    # rep movsd with addr16 counter CX and SI/DI, preserving upper halves.
    code = bytes.fromhex("66be00103412 66bf00113412 66b90300cdab f366a5 f4")
    mem = {0x1000: bytes.fromhex("44332211 88776655 f0debc9a")}
    mach = raw(code, mem)
    events = mach.run()
    assert mach.regs[6] == 0x1234100C and mach.regs[7] == 0x1234110C and mach.regs[1] == 0xABCD0000
    assert bytes(mach.ram[0x1100:0x110C]) == bytes.fromhex("44332211 88776655 f0debc9a")
    rep_events = [e for e in events if e.get("rep") == 1]
    assert len(rep_events) == 3
    assert [e["iter_last"] for e in rep_events] == [0, 0, 1]
    assert [e["eip"] for e in rep_events] == [0xF012, 0xF012, 0xF015]
    assert mach.eflags == 0x2
    # rep count 0: one commit rep=0 iter_last=0 eip=next, unchanged regs/flags
    code = bytes.fromhex("66be00100000 66bf00110000 66b900000000 f366a5 f4")
    mach = raw(code, {0x1000: b"ABCD"})
    events = mach.run()
    ev = events[-2]
    assert ev["rep"] == 0 and ev["iter_last"] == 0 and ev["eip"] == 0xF015
    assert mach.regs[6] == 0x1000 and mach.regs[7] == 0x1100 and mach.regs[1] == 0
    # rep stosd with DF=1: dest ES:DI decrements; EDI upper half 0x4444 preserved with addr16
    code = bytes.fromhex("66bf0c114444 66b90300abab 66b809000000 fdf366ab f4")
    mach = raw(code)
    events = mach.run()
    assert mach.regs[7] == 0x44441100
    assert bytes(mach.ram[0x1104:0x1110]) == bytes.fromhex("09000000 09000000 09000000")
    assert mach.eflags & m.DF_B
    # repe cmpsw stops at first mismatch (3 of 5 iterations), ZF=1 after last equal? mismatch => ZF=0
    code = bytes.fromhex("66be00100000 66bf00110000 b90500 f3a7 f4")
    mem = {0x1000: bytes.fromhex("1111 2222 3333 4444 5555"), 0x1100: bytes.fromhex("1111 2222 4444 4444 5555")}
    mach = raw(code, mem)
    events = mach.run()
    assert mach.regs[1] & 0xFFFF == 2 and mach.regs[6] == 0x1006 and mach.regs[7] == 0x1106
    assert not (mach.eflags & ZF)
    reps = [e for e in events if e.get("rep") == 1]
    assert len(reps) == 3 and [e["iter_last"] for e in reps] == [0, 0, 1]
    # repne scasb finds AL at third byte: stop with ZF=1, CX=1, DI=1203
    code = bytes.fromhex("b0aa 66bf00120000 b90500 f2ae f4")
    mem = {0x1200: bytes.fromhex("1122aa3344")}
    mach = raw(code, mem)
    events = mach.run()
    assert mach.regs[1] & 0xFFFF == 2 and mach.regs[7] == 0x1203 and (mach.eflags & ZF)
    reps = [e for e in events if e.get("rep") == 1]
    assert len(reps) == 3
    # addr32 brings ECX and full ESI/EDI and count width 32
    code = bytes.fromhex("66be00100000 66bf00110000 66b903000000 67f366a5 f4")
    mach = raw(code, {0x1000: bytes.fromhex("01020304 05060708 090a0b0c")})
    mach.run()
    assert mach.regs[6] == 0x100C and mach.regs[7] == 0x110C and mach.regs[1] == 0
    assert bytes(mach.ram[0x1100:0x110C]) == bytes.fromhex("01020304 05060708 090a0b0c")


def test_bt_family_flags_machine() -> None:
    # Hand vectors from the SDM BT/BTS/BTR/BTC definitions: CF receives the
    # selected bit BEFORE modification; other status bits stay unchanged.
    # Regression caught by RTL: model had CF inverted for every BT-family op.
    code = bytes.fromhex(
        "66b805000000"        # mov eax,5
        "660fbae000"          # bt eax,0   -> CF=1 (bit0 set), EAX=5
        "660fbae001"          # bt eax,1   -> CF=0, EAX=5
        "660fbae801"          # bts eax,1  -> CF=0, EAX=7
        "660fbaf802"          # btc eax,2  -> CF=1, EAX=3
        "660fbaf000"          # btr eax,0  -> CF=1, EAX=2
        "66b921000000"        # mov ecx,33
        "660fa3c8"            # bt eax,ecx -> offset 33 & 31 = 1 -> CF=1, EAX=2
        "f4"
    )
    mach = raw(code, {0x1010: bytes.fromhex("00000080")})
    mach.eflags = 0x2
    events = mach.run()
    assert mach.halted and len(events) == 9
    commits = [e for e in events if e["kind"] == "commit"]
    # Events 1..7 correspond to the six register BT-family instructions above.
    want_cf = [1, 0, 0, 1, 1, 1]
    for ev, cf in zip(commits[1:7], want_cf):
        assert int(ev["eflags"], 16) == (0x2 | cf), ev
        assert ev["eflags_mask"] == "0xFFFFFFFF", ev
    assert mach.regs[0] == 2 and mach.regs[1] == 33
    # Memory bit string: BT dword [0x1010],31 reads the top bit; BTR clears it.
    mem_code = bytes.fromhex("660fba2610101f 660fba3610101f f4")
    mem = raw(mem_code, {0x1010: bytes.fromhex("00000080")})
    mem.eflags = 0x2
    mev = mem.run()
    assert mem.eflags & CF
    assert bytes(mem.ram[0x1010:0x1014]) == b"\x00\x00\x00\x00"
    assert mev[0]["kind"] == "commit" and mev[1]["kind"] == "commit"


def test_port_io_machine_and_trace() -> None:
    # Hand-derived from the SDM IN/OUT definitions and the deliberately simple
    # verification slave contract (zero-extended imm8 port, DX low 16 bits,
    # right-justified read data, low-byte/word/dword lane writes to scratch).
    code = bytes.fromhex(
        "66ba8101adde"      # mov edx,0xDEAD0181
        "ec"                # in al,dx   : port0181 = 5E6F7788 -> 0x88
        "ed"                # in ax,dx   : low 16 = 0x7788
        "66ed"              # in eax,dx  : full 0x5E6F7788
        "e481"              # in al,81h  : port0081 = A1B2C3D4 -> D4
        "e581"              # in ax,81h  : low 16 = C3D4
        "66e581"            # in eax,81h : full A1B2C3D4
        "66e481"            # 66 ignored on byte IN AL,81h -> D4
        "e4ff"              # in al,FFh  : port00FF = FFEEDDCC -> CC
        "66e5ff"            # in eax,FFh : imm8 zero-extended -> FFEEDDCC
        "66ba3412adde"      # mov edx,0xDEAD1234
        "ed"                # in ax,dx   : DX=1234h, port1234 = 89ABCDEF -> CDEF (imm8 cannot reach it)
        "e4fe"              # in al,FEh  : unmapped read -> EEEEEEEE -> EE
        "66b8bebafeca"      # mov eax,0xCAFEBABE
        "66e790"            # out 90h,eax: scratch0 = CAFEBABE
        "66b878563412"      # mov eax,0x12345678
        "66e590"            # in eax,90h : read back CAFEBABE
        "b0aa"              # mov al,0xAA -> EAX=CAFEBAAA
        "66e690"            # out 90h,al: 66 ignored, low byte -> CAFEBAAA
        "66b811111111"      # mov eax,0x11111111
        "66e590"            # in eax,90h : CAFEBAAA
        "66ba9001aaaa"      # mov edx,0xAAAA0190
        "66b8efbe3412"      # mov eax,0x1234BEEF
        "ef"                # out dx,ax  : scratch1 AABBCCDD -> AABBBEEF
        "66ed"              # in eax,dx  : AABBBEEF
        "b07f"              # mov al,0x7F -> EAX=AABBBE7F
        "ee"                # out dx,al  : low byte 7F -> AABBBE7F
        "66b80df0ad0b"      # mov eax,0x0BADF00D
        "66ef"              # out dx,eax : scratch1 = 0BADF00D
        "66ed"              # in eax,dx  : 0BADF00D
        "f4"                # hlt
    )
    init_flags = CF | PF | AF | ZF | SF | OF
    mach = raw(code, regs={0: 0x11223344})
    mach.regs[2] = 0x11111111
    mach.eflags = init_flags
    events = mach.run()
    assert mach.halted
    assert mach.regs[0] == 0x0BADF00D
    assert mach.regs[2] == 0xAAAA0190
    assert mach.eflags == init_flags, "IN/OUT must preserve every EFLAGS bit"
    io_specs = [
        ("in",  0x0181, 0, "rdata", 0x00000088),
        ("in",  0x0181, 1, "rdata", 0x00007788),
        ("in",  0x0181, 2, "rdata", 0x5E6F7788),
        ("in",  0x0081, 0, "rdata", 0x000000D4),
        ("in",  0x0081, 1, "rdata", 0x0000C3D4),
        ("in",  0x0081, 2, "rdata", 0xA1B2C3D4),
        ("in",  0x0081, 0, "rdata", 0x000000D4),
        ("in",  0x00FF, 0, "rdata", 0x000000CC),
        ("in",  0x00FF, 2, "rdata", 0xFFEEDDCC),
        ("in",  0x1234, 1, "rdata", 0x0000CDEF),
        ("in",  0x00FE, 0, "rdata", 0x000000EE),
        ("out", 0x0090, 2, "wdata", 0xCAFEBABE),
        ("in",  0x0090, 2, "rdata", 0xCAFEBABE),
        ("out", 0x0090, 0, "wdata", 0x000000AA),
        ("in",  0x0090, 2, "rdata", 0xCAFEBAAA),
        ("out", 0x0190, 1, "wdata", 0x0000BEEF),
        ("in",  0x0190, 2, "rdata", 0xAABBBEEF),
        ("out", 0x0190, 0, "wdata", 0x0000007F),
        ("out", 0x0190, 2, "wdata", 0x0BADF00D),
        ("in",  0x0190, 2, "rdata", 0x0BADF00D),
    ]
    want = []
    for i, (op, addr, size, field, val) in enumerate(io_specs):
        want.append({"seq": i, "op": op, "addr": f"0x{addr:08X}", "size": size, field: f"0x{val:08X}"})
    assert mach.io_trace == want
    io_events = [e for e in events if e["mnemonic"] in ("IN", "OUT")]
    assert len(io_events) == 20
    assert all(e["kind"] == "commit" and e["eflags_mask"] == "0xFFFFFFFF" for e in io_events)
    assert all(e["eflags"] == "0x000008D5" for e in io_events), "flags carried unchanged through all I/O"


def test_moffs_accumulator_memory_hand_vectors() -> None:
    """A0-A3 use an address-size literal displacement, not a ModRM byte.

    Expected bytes were derived from the SDM operand encoding:
    A0/A2 AL, A1/A3 AX/EAX; 66 selects operand size, 67 selects the
    16/32-bit displacement size. Partial loads preserve upper accumulator
    bits; partial stores leave the other memory bytes untouched.
    """
    flags = CF | PF | AF | ZF | SF | OF | 0x2

    def run(code: str, regs: dict[int, int], mem: dict[int, bytes]):
        mach = raw(bytes.fromhex(code), mem=mem, regs=regs)
        mach.eflags = flags
        events = mach.run()
        assert len(events) >= 2 and events[-2]["kind"] == "commit"
        assert all(e["kind"] == "commit" and e["eflags_mask"] == "0xFFFFFFFF" for e in events)
        assert mach.eflags == flags
        return mach

    # A2 with ignored 66 still stores AL only; A0 with ignored 66 loads AL only.
    mach = run("66a20011 a00111 f4", {0: 0xA1B2C3D4}, {0x1100: bytes.fromhex("44332211")})
    assert mach.regs[0] == 0xA1B2C333
    assert bytes(mach.ram[0x1100:0x1104]) == bytes.fromhex("d4332211")

    # Default operand 16: A3 stores AX (not EAX); A1 then loads AX (keeps upper 16).
    mach = run("a31011 a11011 f4", {0: 0xA1B2C3D4}, {0x1110: bytes.fromhex("88776655")})
    assert bytes(mach.ram[0x1110:0x1114]) == bytes.fromhex("d4c36655")
    assert mach.regs[0] == 0xA1B2C3D4

    # Separate clean A1 AX load: EAX starts 01020304, memory low word C3D4.
    mach = run("a11011 f4", {0: 0x01020304}, {0x1110: bytes.fromhex("d4c36655")})
    assert mach.regs[0] == 0x0102C3D4

    # 66 A3 stores full EAX; 66 A1 replaces full EAX from memory.
    mach = run("66a31411 f4", {0: 0x11223344}, {0x1114: bytes.fromhex("ddccbbaa55667788")})
    assert bytes(mach.ram[0x1114:0x111C]) == bytes.fromhex("4433221155667788")
    assert mach.regs[0] == 0x11223344
    mach = run("66a11411 f4", {0: 0x55667788}, {0x1114: bytes.fromhex("4433221155667788")})
    assert mach.regs[0] == 0x11223344

    # 67 uses a 32-bit zero-extended offset, default operand still 16 bits.
    mach = run("67a320120000 f4", {0: 0x11223344}, {0x1220: bytes.fromhex("bbaa998877665544")})
    assert bytes(mach.ram[0x1220:0x1228]) == bytes.fromhex("4433998877665544")
    mach = run("67a120120000 f4", {0: 0x01020304}, {0x1220: bytes.fromhex("4433998877665544")})
    assert mach.regs[0] == 0x01023344
    mach = run("6667a324120000 f4", {0: 0xCAFEBABE}, {0x1224: bytes.fromhex("efbeadde01020304")})
    assert bytes(mach.ram[0x1224:0x122C]) == bytes.fromhex("bebafeca01020304")
    mach = run("6766a124120000 f4", {0: 0x01020304}, {0x1224: bytes.fromhex("bebafeca01020304")})
    assert mach.regs[0] == 0xCAFEBABE

    # 67 byte forms: displacement is 32-bit, only AL and one memory byte move.
    mach = run("67a228120000 f4", {0: 0x1122337E}, {0x1228: bytes.fromhex("04030201")})
    assert bytes(mach.ram[0x1228:0x122C]) == bytes.fromhex("7e030201")
    mach = run("67a029120000 f4", {0: 0xAABBCCDD}, {0x1228: bytes.fromhex("7e030201")})
    assert mach.regs[0] == 0xAABBCC03

    # 26 overrides the default DS. Set ES base directly in the machine state;
    # DS-linear 0x1234 contains a sentinel that must remain untouched.
    mach = raw(bytes.fromhex("26a33412 f4"), regs={0: 0xA1B2C3D4}, mem={0x3234: bytes.fromhex("ccddeeff"), 0x1234: bytes.fromhex("11223344")})
    mach.es_base = 0x2000
    mach.eflags = flags
    events = mach.run()
    assert len(events) == 2 and mach.eflags == flags and mach.regs[0] == 0xA1B2C3D4
    assert bytes(mach.ram[0x3234:0x3238]) == bytes.fromhex("d4c3eeff")
    assert bytes(mach.ram[0x1234:0x1238]) == bytes.fromhex("11223344")
    # A1 with ES override reads the byte at ES:offset; 67 selects dword offset.
    mach = raw(bytes.fromhex("2667a134120000 f4"), regs={0: 0x55667788}, mem={0x3234: bytes.fromhex("d4c3b2a1")})
    mach.es_base = 0x2000
    mach.eflags = flags
    mach.run()
    assert mach.regs[0] == 0x5566C3D4 and mach.eflags == flags
    mach = raw(bytes.fromhex("662667a134120000 f4"), regs={0: 0x55667788}, mem={0x3234: bytes.fromhex("d4c3b2a1")})
    mach.es_base = 0x2000
    mach.eflags = flags
    mach.run()
    assert mach.regs[0] == 0xA1B2C3D4 and mach.eflags == flags


def test_mov_88_8a_89_8b_moffs_are_distinct() -> None:
    """88/89/8A/8B use ModRM and must not be swallowed by the A0-A3 fix."""
    def run(code: str, regs: dict[int, int], mem: dict[int, bytes]):
        mach = raw(bytes.fromhex(code), regs=regs, mem=mem)
        events = mach.run()
        assert len(events) >= 2 and all(e["kind"] == "commit" for e in events)
        return mach

    # 88 /r MOV r/m8,r8: C3 => BL=AL; C7 => BH=AL.
    mach = run("88c3 f4", {0: 0x112233AA, 3: 0x44556677}, {})
    assert mach.regs[0] == 0x112233AA and mach.regs[3] == 0x445566AA
    mach = run("88c7 f4", {0: 0x112233AA, 3: 0x44556677}, {})
    assert mach.regs[3] == 0x4455AA77
    # 8A /r MOV r8,r/m8: D8 => BL=AL.
    mach = run("8ad8 f4", {0: 0x112233AA, 3: 0x44556677}, {})
    assert mach.regs[3] == 0x445566AA
    # 89 /r 16-bit D8 => AX=BX, upper EAX preserved.
    mach = run("89d8 f4", {0: 0x11223344, 3: 0xAABBCCDD}, {})
    assert mach.regs[0] == 0x1122CCDD and mach.regs[3] == 0xAABBCCDD
    # 66 89 C3 => EBX=EAX full 32 bits.
    mach = run("6689c3 f4", {0: 0x11223344, 3: 0xAAAAAAAA}, {})
    assert mach.regs[3] == 0x11223344
    # 8B /r 16-bit C3 => AX=BX; 66 8B D8 => EBX=EAX.
    mach = run("8bc3 f4", {0: 0x11223344, 3: 0xAABBCCDD}, {})
    assert mach.regs[0] == 0x1122CCDD
    mach = run("668bd8 f4", {0: 0x89ABCDEF, 3: 0xAAAAAAAA}, {})
    assert mach.regs[3] == 0x89ABCDEF
    # 16-bit absolute [bx]: 89 07 stores AX, 8B 07 loads AX; 66 makes both dword.
    mach = run("8907 f4", {0: 0x11223344, 3: 0x2100}, {0x2100: bytes.fromhex("aabbccdd")})
    assert bytes(mach.ram[0x2100:0x2104]) == bytes.fromhex("4433ccdd")
    mach = run("8b07 f4", {0: 0x01020304, 3: 0x2100}, {0x2100: bytes.fromhex("4433ccdd")})
    assert mach.regs[0] == 0x01023344
    mach = run("668907 f4", {0: 0x12345678, 3: 0x2100}, {0x2100: bytes.fromhex("aabbccdd")})
    assert bytes(mach.ram[0x2100:0x2104]) == bytes.fromhex("78563412")
    mach = run("668b07 f4", {0: 0xAAAAAAAA, 3: 0x2100}, {0x2100: bytes.fromhex("78563412")})
    assert mach.regs[0] == 0x12345678
    # 67 addr32 disp32: 66 67 89 05 stores EAX; 8B 1D loads EBX.
    mach = run("6667890540210000 f4", {0: 0xCAFEBABE}, {0x2140: bytes.fromhex("ddccbbaa")})
    assert bytes(mach.ram[0x2140:0x2144]) == bytes.fromhex("bebafeca")
    mach = run("67668b1d40210000 f4", {3: 0x11111111}, {0x2140: bytes.fromhex("bebafeca")})
    assert mach.regs[3] == 0xCAFEBABE


def test_c6_c7_immediate_hand_vectors() -> None:
    """C6/C7 /0 stores immediate to r/m8/r/m16/32; C7 is not the A3 short form."""
    def run(code: str, regs: dict[int, int], mem: dict[int, bytes]):
        mach = raw(bytes.fromhex(code), regs=regs, mem=mem)
        mach.run()
        return mach

    # C7 07: word [BX]=1234, only two bytes replaced.
    mach = run("c7073412 f4", {3: 0x2100}, {0x2100: bytes.fromhex("78563412")})
    assert bytes(mach.ram[0x2100:0x2104]) == bytes.fromhex("34123412")
    # C6 07: byte [BX]=5A, upper three bytes preserved.
    mach = run("c6075a f4", {3: 0x2100}, {0x2100: bytes.fromhex("34123412")})
    assert bytes(mach.ram[0x2100:0x2104]) == bytes.fromhex("5a123412")
    # 66 C7 07: dword [BX]=DEADBEEF.
    mach = run("66c707efbeadde f4", {3: 0x2100}, {0x2100: bytes.fromhex("5a123412")})
    assert bytes(mach.ram[0x2100:0x2104]) == bytes.fromhex("efbeadde")
    # C7 06 disp16: word [214Ah]=1234 (addr16 rm=6 mod=0 is disp16).
    mach = run("c7064a213412 f4", {}, {0x214A: bytes.fromhex("aabbccdd")})
    assert bytes(mach.ram[0x214A:0x214E]) == bytes.fromhex("3412ccdd")
    # 66 67 C7 05 [disp32]=imm32; 67 C6 05 [disp32]=imm8.
    mach = run("6667c7054421000078563412 f4", {}, {0x2144: bytes.fromhex("0000000000000000")})
    assert bytes(mach.ram[0x2144:0x2148]) == bytes.fromhex("78563412")
    mach = run("67c605482100005a f4", {}, {0x2148: bytes.fromhex("11223344")})
    assert bytes(mach.ram[0x2148:0x214C]) == bytes.fromhex("5a223344")


def test_lahf_sahf_hand_vectors() -> None:
    """LAHF writes AH (SF:ZF:0:AF:0:PF:1:CF), leaving AL unchanged.

    Hand-derived from Intel SDM Vol. 2B LAHF/SAHF.  Start with AH=0x56 so a
    write to AH is visible; the old AH value differs from the result 0xD7.
    """
    # 9F LAHF with flags low byte D7: AH 56 -> D7, AL stays 78.
    mach = raw(bytes.fromhex("9F F4"), regs={0: 0x12345678})
    mach.eflags = 0x000000D7
    mach.run()
    assert mach.regs[0] == 0x1234D778, hex(mach.regs[0])
    # AH=00 then SAHF loads only fixed bit1 (02); LAHF writes AH=02,
    # preserving AL=78: EAX=12340278.  Upper EFLAGS above the low byte stay.
    mach = raw(bytes.fromhex("B4 00 9E 9F F4"), regs={0: 0x12345678})
    mach.eflags = 0x00000A46
    mach.run()
    assert mach.regs[0] == 0x12340278, hex(mach.regs[0])
    assert mach.eflags & 0xF00 == 0xA00 and (mach.eflags & 0xD5) == 0
    # AH=D7 -> SAHF flags D7, LAHF writes D7.  Then deliberately put a
    # different sentinel in AH before each flag toggle, proving CMC/STC/CLC
    # effect reaches LAHF's AH destination (and AL remains 0x78 throughout):
    # after SAHF: AH=D7; mov ah,55 -> AH=55; CMC=>D6; STC=>D7; CLC=>D6;
    # CMC=>D7.  Final EAX=1234D778, flags low byte D7.
    mach = raw(bytes.fromhex(
        "B4 D7 9E 9F B4 55 F5 9F F9 9F F8 9F F5 9F F4"),
        regs={0: 0x12345678})
    mach.eflags = 0x00000A02
    mach.run()
    assert mach.regs[0] == 0x1234D778, hex(mach.regs[0])
    assert (mach.eflags & 0xFF) == 0xD7
    # CMC toggles only CF; STC sets it, CLC clears it.
    mach = raw(bytes.fromhex("F9 F5 F8 F4"))
    mach.eflags = 0x00000202
    mach.run()
    assert (mach.eflags & 0x8D5) == 0 and (mach.eflags & 0x202) == 0x202


def test_pusha_popa16_stack_layout_hand_vector() -> None:
    # PUSHA pushes AX,CX,DX,BX,original SP,BP,SI,DI as eight words.
    regs = {0: 0x1111, 1: 0x3333, 2: 0x4444, 3: 0x2222,
            4: 0x8000, 5: 0x7777, 6: 0x5555, 7: 0x6666}
    mach = raw(bytes.fromhex("60 F4"), regs=regs)
    mach.run()
    assert mach.regs[4] == 0x7FF0
    got = bytes(mach.ram[0x7FF0:0x8000])
    # Bytes are little-endian: original SP=8000h is stored as 00 80.
    want = bytes.fromhex("6666 5555 7777 0080 2222 4444 3333 1111")
    assert got == want, got.hex()
    # POPA ignores the saved SP image, restores seven 16-bit regs into the
    # low halves (uppers preserved) and advances SP by 16.
    regs = {i: (0xA000 + i) << 16 for i in range(8)}
    regs[4] = 0x00057FF0
    mach = raw(bytes.fromhex("61 F4"), regs=regs, mem={0x7FF0: want})
    mach.run()
    assert mach.regs[7] == 0xA0076666 and mach.regs[6] == 0xA0065555
    assert mach.regs[5] == 0xA0057777 and mach.regs[3] == 0xA0032222
    assert mach.regs[2] == 0xA0024444 and mach.regs[1] == 0xA0013333
    assert mach.regs[0] == 0xA0001111 and mach.regs[4] == 0x00058000


def test_loop_family_hand_vectors() -> None:
    # LOOP: three taken iterations and final not-taken; EBX=3, ECX=0.
    mach = raw(bytes.fromhex(
        "66B903000000 66BB00000000 66678D5B01 E2F9 F4"))
    mach.run()
    assert mach.regs[3] == 3 and mach.regs[1] == 0
    # Address-size 16 LOOP decrements only CX; high half of ECX survives.
    mach = raw(bytes.fromhex(
        "66B903000100 66BD00000000 66678D6D01 E2F9 F4"))
    mach.run()
    assert mach.regs[1] == 0x00010000 and mach.regs[5] == 3
    # LOOPNE decrements ECX before testing ZF; ZF becomes 1 on first pass:
    # ECX 4->3 and exits, EBX=1, EAX=0.
    mach = raw(bytes.fromhex(
        "66B801000000 66B904000000 66BB00000000 "
        "66678D5B01 6683E801 E0F5 F4"))
    mach.run()
    assert mach.regs[1] == 3 and mach.regs[0] == 0 and mach.regs[3] == 1
    # LOOPE: first pass ZF=1 takes, second pass ZF=0 stops after decrement:
    # ECX=2, EBP=2, EAX=FFFFFFFF.
    mach = raw(bytes.fromhex(
        "66B801000000 66B904000000 66BD00000000 "
        "66678D6D01 6683E801 E1F5 F4"))
    mach.run()
    assert mach.regs[1] == 2 and mach.regs[5] == 2 and mach.regs[0] == 0xFFFFFFFF


def main() -> int:
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]
    for fn in tests:
        fn()
        print(f"PASS {fn.__name__}")
    print(f"SUMMARY passed={len(tests)} failed=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
