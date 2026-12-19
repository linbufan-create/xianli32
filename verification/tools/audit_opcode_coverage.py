#!/usr/bin/env python3
"""Independent opcode inventory audit for xianli32, standard library only.

Two views are deliberately kept separate:
  1. IMPLEMENTED: opcode slots manually transcribed from rtl/xianli32_decoder.sv
     at SHA256 d87900b3... This is a source-review allowlist, not a correctness
     claim and not a coverage measurement.
  2. EXERCISED: first opcode byte (or 0F second byte) of committed instructions
     in the verification-side frozen independent goldens. This is test stimulus
     coverage, not proof that every ModRM/group/prefix/operand form is correct.
Nothing here reads DUT output to construct expectations.
"""
from __future__ import annotations
import glob
import json
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PREFIXES = {0x66, 0x67, 0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0xF0, 0xF2, 0xF3}

def build_implemented():
    p = set()
    # Eight ALU rows: x0..x5 = rm,r8/16/32; r,r/m; AL/rAX,imm. x4/x5 are accumulator imm.
    for hi in range(0, 0x40, 8):
        p.update(hi + j for j in range(6))
    p.update([0x06, 0x07, 0x0E, 0x16, 0x17, 0x1E, 0x1F])
    p.update(range(0x40, 0x60))
    p.update([0x68, 0x69, 0x6A, 0x6B])
    p.update(range(0x70, 0xA0))  # includes 9B WAIT? Corrected below.
    p.discard(0x9B)
    p.update(range(0xA0, 0xC4))  # A0..C3; C4/C5 LES/LDS absent
    p.update([0xC6, 0xC7])
    p.update(range(0xCA, 0xD0))
    p.update(range(0xD0, 0xD4))
    p.update(range(0xE4, 0xF0))
    p.update([0xF4, 0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0xFF])
    q = set(range(0x80, 0xA0))  # 0F 80..9F: Jcc near, SETcc
    q.update([0x01, 0x20, 0x22])
    q.update([0xA3, 0xAB, 0xAF, 0xB3, 0xBB, 0xBC, 0xBD, 0xBE, 0xBF])
    q.update([0xA4, 0xA5, 0xAC, 0xAD, 0xBA])
    q.update([0xB6, 0xB7])
    q.update(range(0xC8, 0xD0))
    return p, q

PRIMARY_IMPL, ZERO_F_IMPL = build_implemented()

PRIMARY_NAMES = {
    0x06:'PUSH ES',0x07:'POP ES',0x0E:'PUSH CS',0x16:'PUSH SS',0x17:'POP SS',
    0x1E:'PUSH DS',0x1F:'POP DS',0x27:'DAA',0x2F:'DAS',0x37:'AAA',0x3F:'AAS',
    0x60:'PUSHA/PUSHAD',0x61:'POPA/POPAD',0x62:'BOUND',0x63:'ARPL',
    0x68:'PUSH imm',0x69:'IMUL r,r/m,imm',0x6A:'PUSH imm8',0x6B:'IMUL r,r/m,imm8',
    0x6C:'INSB',0x6D:'INSW/D',0x6E:'OUTSB',0x6F:'OUTSW/D',
    0x90:'NOP',0x98:'CBW/CWDE',0x99:'CWD/CDQ',0x9A:'CALL far ptr',0x9B:'WAIT/FWAIT',
    0x9C:'PUSHF/D',0x9D:'POPF/D',0x9E:'SAHF',0x9F:'LAHF',
    0xA4:'MOVS',0xA5:'MOVS',0xA6:'CMPS',0xA7:'CMPS',0xA8:'TEST AL,imm',0xA9:'TEST AX/EAX,imm',
    0xAA:'STOS',0xAB:'STOS',0xAC:'LODS',0xAD:'LODS',0xAE:'SCAS',0xAF:'SCAS',
    0xC0:'shift imm8',0xC1:'shift imm8',0xC2:'RET imm16',0xC3:'RET',0xC4:'LES',0xC5:'LDS',
    0xC6:'MOV r/m8,imm8',0xC7:'MOV r/m,imm',0xC8:'ENTER',0xC9:'LEAVE',0xCA:'RETF imm16',0xCB:'RETF',
    0xCC:'INT3',0xCD:'INT imm8',0xCE:'INTO',0xCF:'IRET/IRETD',0xD4:'AAM',0xD5:'AAD',0xD6:'SALC (undocumented)',0xD7:'XLAT',
    0xE0:'LOOPNE/JNZ',0xE1:'LOOPE/JZ',0xE2:'LOOP',0xE3:'JCXZ/JECXZ',0xE4:'IN AL,imm8',0xE5:'IN AX/EAX,imm8',
    0xE6:'OUT imm8,AL',0xE7:'OUT imm8,AX/EAX',0xE8:'CALL rel',0xE9:'JMP rel',0xEA:'JMP far ptr',0xEB:'JMP rel8',
    0xEC:'IN AL,DX',0xED:'IN AX/EAX,DX',0xEE:'OUT DX,AL',0xEF:'OUT DX,AX/EAX',
    0xF1:'INT1/ICEBP',0xF4:'HLT',0xF5:'CMC',0xF6:'group3 byte',0xF7:'group3 word/dword',
    0xF8:'CLC',0xF9:'STC',0xFA:'CLI',0xFB:'STI',0xFC:'CLD',0xFD:'STD',0xFE:'group4 byte',0xFF:'group5 word/dword',
}

ZERO_F_NAMES = {
    0x01:'group7: LGDT/LIDT/SMSW/LMSW only (/2,/3,/4,/6)',
    0x20:'MOV r32,CR0 only (mod=3,/reg=0)',0x22:'MOV CR0,r32 only (mod=3,/reg=0)',
    0x80:'Jcc rel16/32',0x90:'SETcc r/m8',0xA3:'BT r/m,r',0xAB:'BTS r/m,r',0xB3:'BTR r/m,r',0xBB:'BTC r/m,r',
    0xBA:'BT/BTS/BTR/BTC r/m,imm8 (/4../7)',0xBC:'BSF',0xBD:'BSR',0xA4:'SHLD imm8',0xA5:'SHLD CL',
    0xAC:'SHRD imm8',0xAD:'SHRD CL',0xAF:'IMUL r,r/m',0xB6:'MOVZX r16/32,r/m8',0xB7:'MOVZX r32,r/m16',
    0xBE:'MOVSX r16/32,r/m8',0xBF:'MOVSX r32,r/m16',0xC8:'BSWAP EAX',0xC9:'BSWAP ECX',0xCA:'BSWAP EDX',
    0xCB:'BSWAP EBX',0xCC:'BSWAP ESP',0xCD:'BSWAP EBP',0xCE:'BSWAP ESI',0xCF:'BSWAP EDI',
}

def onehot_name(code):
    if code < 0x40 and (code & 7) <= 5:
        hi = code & 0x38
        lo = code & 7
        alu = ['ADD','OR','ADC','SBB','AND','SUB','XOR','CMP'][hi >> 3]
        if lo <= 3:
            return alu + (' r/m8,r8' if lo in (0,1) else ' r/m,r') if lo in (0,1) else alu + (' r8,r/m8' if lo == 2 else ' r,r/m')
        return alu + (' AL,imm8' if lo == 4 else ' AX/EAX,imm')
    if 0x40 <= code <= 0x47: return 'INC r16/32'
    if 0x48 <= code <= 0x4F: return 'DEC r16/32'
    if 0x50 <= code <= 0x57: return 'PUSH r16/32'
    if 0x58 <= code <= 0x5F: return 'POP r16/32'
    if 0x70 <= code <= 0x7F: return 'Jcc rel8'
    if code == 0x82: return 'group1 byte alias of 80'
    if code == 0x80: return 'group1 r/m8,imm8 (/0../7 ALU)'
    if code == 0x81: return 'group1 r/m,imm (/0../7 ALU)'
    if code == 0x83: return 'group1 r/m,imm8 sext (/0../7 ALU)'
    if code in (0x84,0x85): return 'TEST r/m,r'
    if code in (0x86,0x87): return 'XCHG r/m,r'
    if code == 0x88: return 'MOV r/m8,r8'
    if code == 0x89: return 'MOV r/m,r'
    if code == 0x8A: return 'MOV r8,r/m8'
    if code == 0x8B: return 'MOV r,r/m'
    if code == 0x8C: return 'MOV r/m16,sreg (ES/CS/SS/DS/FS/GS)'
    if code == 0x8D: return 'LEA'
    if code == 0x8E: return 'MOV sreg,r/m16 (ES/DS/FS/GS/SS; CS #UD)'
    if code == 0x8F: return 'POP r/m (/0 only)'
    if 0x91 <= code <= 0x97: return 'XCHG AX/EAX,r'
    if 0xA0 <= code <= 0xA3: return ['MOV AL,moffs8','MOV AX/EAX,moffs','MOV moffs8,AL','MOV moffs,AX/EAX'][code-0xA0]
    if 0xB0 <= code <= 0xB7: return 'MOV r8,imm8'
    if 0xB8 <= code <= 0xBF: return 'MOV r16/32,imm'
    if 0xD0 <= code <= 0xD3: return 'group2 shift/rotate by 1/CL'
    return ''

def scan_rtl_dynamic(goldens):
    hits = defaultdict(lambda: defaultdict(set))
    prefixes_seen = set()
    malformed = []
    events = 0
    for suite, files in goldens.items():
        for fn in files:
            d = json.loads(Path(fn).read_text(encoding='utf-8'))
            evs = d.get('trace') or d.get('events') or []
            name = Path(fn).stem
            for ev in evs:
                if ev.get('kind') != 'commit':
                    continue
                hx = ev.get('instr') if 'instr' in ev and isinstance(ev['instr'], str) and 'bytes' not in ev else ev.get('bytes')
                if not hx or not all(c in '0123456789abcdefABCDEF' for c in hx):
                    malformed.append((name, ev.get('seq'), ev.get('instr'))); continue
                b = bytes.fromhex(hx)
                events += 1
                i = 0
                while i < len(b) and b[i] in PREFIXES:
                    prefixes_seen.add(b[i]); i += 1
                if i >= len(b):
                    malformed.append((name, ev.get('seq'), hx+':prefix-only'))
                    continue
                op = b[i]
                if op == 0x0F:
                    if i+1 >= len(b): malformed.append((name, ev.get('seq'), hx+':truncated-0F')); continue
                    op2 = b[i+1]
                    if op2 in ZERO_F_NAMES or (0x80 <= op2 <= 0x9F): hits['0F'][op2].add(name)
                    else: hits['0F_unlisted'][op2].add(name)
                else:
                    hits['1B'][op].add(name)
    return hits, prefixes_seen, malformed, events

def hexlist(s): return ' '.join(f'{x:02X}' for x in sorted(s))

def main():
    goldens = {
        'M1': sorted(glob.glob(str(ROOT/'verification/tests/m1/expected/*.json'))),
        'M2': sorted(glob.glob(str(ROOT/'verification/tests/m2/expected/*.json'))),
        'PM': sorted(glob.glob(str(ROOT/'verification/golden/pm/*.json'))),
        'IRQ': sorted(glob.glob(str(ROOT/'verification/golden/irq/*.json'))),
    }
    hits, pref, malformed, events = scan_rtl_dynamic(goldens)
    pseen = set(hits['1B'])
    qseen = set(hits['0F'])
    p_untested = sorted(PRIMARY_IMPL - pseen)
    q_untested = sorted(ZERO_F_IMPL - qseen)
    primary_gaps = []
    for code in range(256):
        if code in (0x0F, 0x66, 0x67, 0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0xF2, 0xF3):
            continue
        if code not in PRIMARY_IMPL:
            primary_gaps.append(f'{code:02X} {PRIMARY_NAMES.get(code, "(x87 escape range)" if 0xD8 <= code <= 0xDF else "")}'.rstrip())
    result = {
        'audit_schema': 'xianli32-opcode-coverage-audit/1',
        'decoder_reviewed_sha256': 'd87900b3555cf746171ce808c6da85bd1c2eebc4c8e948241dd71de6cb01719a',
        'golden_files': {k:len(v) for k,v in goldens.items()},
        'commit_events_scanned': events,
        'implemented_primary_count_excluding_prefixes_and_0F_escape': len(PRIMARY_IMPL),
        'implemented_0F_slots_count': len(ZERO_F_IMPL),
        'observed_primary_count': len(pseen & PRIMARY_IMPL),
        'observed_0F_count': len(qseen & ZERO_F_IMPL),
        'observed_unlisted_primary': sorted(pseen - PRIMARY_IMPL),
        'observed_unlisted_0F': sorted(qseen - ZERO_F_IMPL),
        'prefixes_observed': [f'{x:02X}' for x in sorted(pref)],
        'implemented_primary_not_exercised_by_saved_goldens': [f'{x:02X}' for x in p_untested],
        'implemented_0F_not_exercised_by_saved_goldens': [f'0F {x:02X}' for x in q_untested],
        'observed_primary': [f'{x:02X}' for x in sorted(pseen)],
        'observed_0F': [f'0F {x:02X}' for x in sorted(qseen)],
        'malformed_golden_instruction_bytes': malformed,
        'primary_slots_examined_excluding_0F_escape_and_8_prefix_bytes_and_rep_prefixes': 245,
        'primary_unallocated_by_decoder': primary_gaps,
        'zeroF_gaps_representative_not_exhaustive': [
            '0F 00 group6 wholly absent: /0 SLDT, /1 STR, /2 LLDT, /3 LTR, /4 VERR, /5 VERW',
            '0F 01 /0 SGDT, /1 SIDT, /7 INVLPG (only /2 LGDT,/3 LIDT,/4 SMSW,/6 LMSW decoded)',
            '0F 02 LAR, 0F 03 LSL, 0F 06 CLTS, 0F 08 INVD, 0F 09 WBINVD, 0F 0B UD2',
            '0F 20/22 only CR0; CR2/CR3/CR4 and 0F21/0F23 MOV DR absent',
            '0F 30 WRMSR, 0F 31 RDTSC, 0F 32 RDMSR, 0F 33 RDPMC, 0F 34 SYSENTER, 0F 35 SYSEXIT, 0F A2 CPUID',
            '0F 40-4F CMOVcc family absent',
            '0F A0/A1/A8/A9 PUSH/POP FS/GS absent; 0F B2/B4/B5 LSS/LFS/LGS absent',
            '0F B0/B1 CMPXCHG and 0F C0/C1 XADD reach post_UD; 0F C7 CMPXCHG8B absent (M3)',
            '0F 77 EMMS, 0F 28/58 SSE examples, 0F 6E MMX example absent (outside integer profile)',
            '0F 1F multi-byte NOP and 0F 0D/18 hint families absent; PAUSE F3 90 not separately evidenced',
        ],
    }
    out = ROOT/'verification/isa/opcode_coverage_d879.json'
    out.write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    print(json.dumps({k:v for k,v in result.items() if k not in ('observed_primary','observed_0F')}, ensure_ascii=False, indent=2))
    print('PRIMARY untested mnemonics:')
    for x in p_untested: print(f'  {x:02X} {onehot_name(x) or PRIMARY_NAMES.get(x,"(ALU/group)")}')
    print('0F untested:', ', '.join(f'{x:02X}' for x in q_untested))
    if malformed:
        sys.exit(1)
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
