# 4A oracle reconciliation: pre-change golden backup

This directory preserves the 14 `golden/pm` and 10 `golden/irq` JSON files as
they stood before synchronizing the independent contract models to the 4A gate
and derived-exception rules (`docs/batch4_plan.md`
3.3/3.5 and the frozen candidate addendum). It was copied before any golden was
regenerated. The pre-change old-red RTL logs remain unmodified in
`verification/results/b4a_cmp8_19e7b351_pm.log` and
`verification/results/b4a_cmp8_19e7b351_irq.log`.

Only six of 24 golden files changed. All other 18 are byte-identical.

## Changed PM goldens

| file | old SHA256 | new SHA256 |
|---|---|---|
| T-PM-007_gate_failures.json | ec82ef2eb7e735f4e5751f6e2442523c84f1f34d6298ccb0b2f85f3ce23f38f9 | 7b1c5825d5200874ecff9402a520922c363b234eec7e973814c69269783aeec3 |
| T-PM-011_df_delivered_idt8.json | 1621d16414e5bbc95b70bc1f2b4106fdc90a1846231725dbe6fe342be7294fd9 | d51adc49a7a4eead70a4b82d142870b91b4854d77568043240f0eb38927db400 |
| T-PM-012_df_second_gate_invalid.json | 0eb1bf10cfc237cc692e8f31c9d8ab6afbf4d85a27c79b4cca67d909518ba8d4 | d09a8a4ac9d14c5f6a733bf94b49a98241964f215bb44254f4be53080c1875de |
| T-PM-013_soft_gate_to_gp_to_df.json | ba78b97e6a958b941d27f7c8223c42df38ad42f9d8aa4568f9a524598c01c9ae | d2953e30293d5906d3e4a8df34ed6096038a3cd98dbd947aed059f7681ba0d63 |
| T-PM-014_soft_gate_to_gp_to_df_terminal.json | 2ef1e3b77a69649ae7d6f196725c2e4050df6a13d579d7651c02b1fb048fafa4 | f3d8702c8252b75b9298076618b230ac8bf0b84caa3ab18f2dc86a7f565f9a50 |

## Changed IRQ golden

| file | old SHA256 | new SHA256 |
|---|---|---|
| T-IRQ-009_bad_gate_to_df.json | e8f85a211682934dabe5690f2af2079539546eb98a0e675a56eb00d19a9b78d9 | edaa1f2dc6204ab1ebd2247d547bd9154646ae86a9e88ec8a0be7f701b5f97e6 |

## Contract basis for each change

These are independent-model corrections based on the published contract and
the bytes actually in the test images. The DUT trace was used only to compare
against those derived expectations; no golden was copied from DUT output.

- **T-PM-007**: vector 0x20 has type 13, not a 32-bit interrupt/trap gate:
  `#GP(13, (0x20<<3)|2 = 0x102)`. Vector 0x21's 0x8E gate is valid, but its
  target selector 0x1B has RPL=3 while DPL/newCPL=0:
  `#GP(13, 0x1B&~3 = 0x18)`. Vector 0x22 targets selector with TI=1:
  `#GP(13, 0x1C&~3 = 0x1C)`. Vector 0x23 targets a present=0 GDT descriptor:
  `#NP(11, 0x20&~3 = 0x20)`. That derived #NP cannot be delivered through
  absent IDT[11]; the already-derived fault escalates to `#DF(8,0)`, recorded
  as a terminal delivery failure (`#DF delivery failed after #NP: #NP`) with
  saved EIP 0xF07F. Expected event count changes 103 -> 50.
- **T-PM-011**: original hardware `#DE(0)` sees absent IDT[0]; unified gate
  error yields derived `#NP(11, (0<<3)|2 = 2)`, saved at the original DIV
  boundary. IDT[11] is also absent; because the #NP is already a derived
  exception, attempt to deliver it escalates to `#DF(8,0)`. IDT[8] is valid,
  so the #DF is delivered. Expected events change from 43 (41 commits + 2
  exceptions) to 44 (41 commits + 3 exceptions): #DE, derived #NP, delivered
  #DF. Handler-entry commits merely shift by one sequence slot; stack/RAM
  contract is unchanged.
- **T-PM-012**: same #DE -> derived #NP(11,2) prefix. Here IDT[8] is also
  invalid, so #DF delivery fails terminally. Expected events change from 28
  (26 commits + 2 exceptions) to 29 (26 commits + 3 exceptions); terminal
  reason is `#DF delivery failed after #DE: #NP`.
- **T-PM-013**: the assembled image used for this regression places NOP fill
  `90 90 ...` at vector 0x80 rather than an absent zero descriptor (the GATE
  macro in that .asm lands at vectors 14 and 0x21 because of padding
  arithmetic). A present descriptor with type 16 is an invalid gate type:
  unified rule yields `#GP(13, (0x80<<3)|2 = 0x402)`, not the old wrapper's
  double-index `0x802`. IDT[13] is invalid, deriving #NP(11,2); the original
  #GP was already derived, so failure of its delivery escalates to #DF(8,0),
  delivered by valid IDT[8]. Expected events stay 43, but error code, derived
  marker, and internal failure classification change.
- **T-PM-014**: same actual image bytes as T-PM-013 give derived
  `#GP(13,0x402)`; IDT[13] invalid derives #NP(11,2), then #DF(8,0) fails
  through invalid IDT[8] terminally. Expected events remain 28 but terminal
  reason becomes `#DF delivery failed after #GP: #NP`, and error code/failed
  delivery labels change.
- **T-IRQ-009**: external IRQ vector 0x82 finds an absent gate descriptor.
  Unified external error code is `(0x82<<3)|2|1 = 0x413`; absent gate maps to #NP. The trace
  records original-vector exception #NP(11,0x413), then delivery through
  IDT[11] also fails; already derived, so it escalates to #DF(8,0) delivered
  through valid IDT[8] with saved EIP 0xF05C. Expected events change 38 ->
  39 (37 commits + #NP + #DF); final frame/handler behavior unchanged.
  `irq_ref.acks` records `gate_fail="#NP", error_code="0x413",
  return_eip="0xf05c", vector=130, seq=21`; `irq_trace` contains
  `irq_gate_fail` with those fields. No original-vector exception event was
  fabricated from DUT; it follows from the unified gate-error rule.

## Model and evidence hashes after reconciliation

| artifact | SHA256 |
|---|---|
| verification/ref/pm_ref.py | edaf8f5757d001df18652af311de10404fd6b30ae726d8c5340e9fcddd666361 |
| verification/ref/irq_ref.py | 3817ba3c614f6237518b0275a50944aaf5fad8b840371e60ce91b82a896d11eb |
| verification/tools/selftest_pm_ref.py | 6e93719ecb3fbfc28b688caf87c770c6755fcbcd0eef28eca3c5a376082d701d |
| verification/tools/selftest_irq.py | fb0a921668ec6eee81765b73047e4803161d3a0b1645f47eda0cdf8dfe399de3 |
| results/b4a_cmp8_19e7b351_pm_reconciled.log | 4b88ca1cc514e4516022325a9edcc2252f766e7fb889f91b7d63bcf8c740a3c3 |
| results/b4a_cmp8_19e7b351_irq_reconciled.log | 7206989bf60f113b0831f7a4ca9c9b53e43e0c831669039855fe0e2434a024b2 |
| results/b4a_cmp8_19e7b351_selftest_pm_ref.log | c0f4bfc30289aa4ba41545cc8914320d343319ba755f7f8594e2e697d915089e |
| results/b4a_cmp8_19e7b351_selftest_irq.log | 6125645e44d120361e00eeaf28e3fbf320d4cac5d91fe9ca7d15da00253791be |

Old-red logs preserved:

| artifact | SHA256 |
|---|---|
| results/b4a_cmp8_19e7b351_pm.log | 5c5e2925f4e6f927332dc3eae3b715091fdb60dda4e2a8612e71da71a2c22f45 |
| results/b4a_cmp8_19e7b351_irq.log | 9116eb719ce560a50f78554710a78467a61b535415ea50c646a3731415734392 |

Final rerun on frozen read-only `snapshots/xianli32_b4a_cmp8_19e7b351/rtl`
(core SHA256 `ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`):
PM 14/14 PASS, IRQ 10/10 PASS; model self-tests 408 assertions PASS and 10 IRQ
scripts PASS.
