# Batch 1 hotfix 1 contract note

This note is part of the read-only validation snapshot. It corrects the
wording of the batch 1 audit and states the exact behavior of the hotfixed RTL.
The main development tree is not modified by this hotfix build.

## D1: MOV r/m16, Sreg (8C)

- Register destination with 32-bit operand size: the low 16 bits receive the
  visible segment selector and bits [31:16] are cleared to zero. A 16-bit
  operand-size form writes only the low 16 bits of the destination GPR.
- Memory destination: always a 16-bit store. REX.W is outside the IA-32 scope.
- Every legal segment index (ES, CS, SS, DS, FS, GS) and both operand sizes
  are directed-tested, including non-zero high halves in the destination GPR.

## D2: SMSW (0F 01 /4)

- This core chooses to zero-extend the 16-bit machine-status word when the
  destination is a 32-bit GPR: bits [15:0] = CR0[15:0], bits [31:16] = 0.
  This is a self-chosen contract. The upper half is architecturally
  undefined/implementation-dependent; this is not a generic IA-32 violation.
- With 32-bit operand size and a 16-bit register destination, only bits
  [15:0] of that register change. Memory destination writes 16 bits.
- The earlier audit wording that implied the upper half must be cleared by
  architectural mandate, or that the pre-hotfix RTL already cleared it, was
  inaccurate. The hotfixed RTL implements the zero-extend choice explicitly.

## O1: MOV SS, r/m16 selector checks

- Present, writable data segment (including present writable expand-down):
  load succeeds; selector readback returns the loaded selector and SS.attr
  reflects the descriptor type.
- Present but non-writable data, including read-only data and code segments:
  #GP(selector & ~3), SS unchanged.
- Not present with acceptable RPL/DPL/type preconditions: #SS(selector & ~3),
  SS unchanged.
- Descriptor DPL != CPL or selector RPL != CPL: #GP(selector & ~3).

## O2: LMSW (0F 01 /6)

- MP, EM, TS come from source bits 1, 2, 3 on a 16-bit read. Bit 4 (ET) is
  read-only 1. PE is sticky: source bit 0 can set it, but LMSW cannot clear it.
- CR0[31:16] is preserved. All other reserved/upper source bits are ignored
  by this core; they are not written anywhere.
- Directed values with initial CR0=0x60000010:
  0x000D -> 0x6000001D, 0x0002 -> 0x60000013, 0x0004 -> 0x60000015,
  0x000F -> 0x6000001F, 0x0000 -> 0x60000011.

## D3: selector error-code low bits

- Segment-load faults from descriptor-table validation and access checks push
  an error code whose low two bits are zero: selector[15:2] are preserved,
  RPL bits [1:0] become 00. TI (bit 2) is preserved. EXT=IDT=0 for these
  software segment checks.
- Examples verified: MOV DS,AX with 0x0013 -> #GP(0x0010);
  MOV SS,AX with 0x0023 at CPL0 -> #GP(0x0020) (RPL != CPL selector check);
  MOV FS,AX with 0x001B at CPL0 -> #GP(0x0018), FS cache unchanged.
- Note: #SS vs #GP choice for MOV SS is covered in O1. The 0x0023 case above is
  a general-protection path because RPL 3 is not the supervisor CPL, not a
  not-present #SS case. A true RPL0 not-present #SS(0x20) case is tested by
  both the protected-mode slice and the hotfix directed test.
- Software INT still pushes the core's documented 0x802 convention on gate
  validation failure; that separate path was not changed by D3.

## Evidence in this snapshot

- build/c190_batch1_hotfix/logs/red_before_fix.log
- build/c190_batch1_hotfix/logs/red_d3_before_mask.log
- build/c190_batch1_hotfix/logs/green_hotfix1_r4.log
- build/c190_batch1_hotfix/logs/batch1_regression_hotfix1_r4.log

The regression covers lint, smoke, core smoke, M2 slice, batch 1 directed,
illegal moffs, far flags/exceptions, multiplier/divider exhaustive vectors,
protected-mode slice, 16550 UART, and external interrupt delivery.
This is still a protected-mode functional slice, not full IA-32 and not Linux.
