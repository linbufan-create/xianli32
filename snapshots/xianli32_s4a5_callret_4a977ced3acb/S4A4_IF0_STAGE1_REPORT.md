# S4a4 IF=0 pending -> IF-enable delivery (real SoC, non-HLT) report

Date: 2026-12-19. Isolated work root: `C:\Tools\x86_cpu_from_scratch\build\c190_s4a4`.
Base snapshot: `snapshots\xianli32_s4a2_soc_c5b2be1466fe` (copied to `proj`; original snapshot and main tree not modified).
RTL: **unchanged**, 16 files identical to snapshot; aggregate `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae`.

## 1. Verdict first

- New real-SoC directed test: **PASS**, `255` checks passed, `0` failed, `7` real PIT0->master 8259 IRQ0 vector `0x20` deliveries, `312` UART bytes sampled bit-by-bit from `uart_txd_o` (`frame_err=0`, `overrun=0`), `23576` committed instructions, `0` exceptions, `sleep_cycles=0`, only one HLT commit (the intentional final park after completion).
- **Standard-covered positives (implemented core behavior matches standard contract here):** ring0 and ring3 `STI` that raises IF 0->1 gives exactly one-instruction shadow; `MOV SS` / `POP SS` give one-instruction interrupt inhibition that lets the following `CLI` execute; IF=0 never delivers.
- **Legacy / approximation, NOT standard golden:** this core also puts a one-instruction shadow after `POPF/POPFD` and `IRETD` when they raise IF 0->1 (RTL comment lines 3415-3427 explicitly calls these "documented implementation approximations"). D and B below are **observation of this core's legacy behavior**, not a claim that standard x86 requires that extra delay.
- **Standard-deviation item (red if claimed as standard):** baseline RTL arms `shadow_q` after **every committed STI even when IF was already 1**. The standard control asks that STI with IF already 1 adds no new 0->1 shadow. Our G3 control only proves the legacy arming via a read-only internal probe; it did **not** time an externally pending tick aligned to that boundary. So G3 is a **documented legacy approximation / missing standard-control external delivery**, not a golden PASS. RTL was not changed (scope decision; see section 8).
- Old full regression is running in `baseline_reg\proj` (separate clean copy); status in section 9 is from its raw console log.

## 2. Standard vs implementation table

| Case | Architectural rule (Intel SDM Vol.3 interrupt inhibition / POPF/STI descriptions) | Baseline RTL behavior (xianli32_core.sv) | This test classification |
|---|---|---|---|
| A: STI, IF 0->1 | STI sets IF; when it changes IF 0->1, one instruction after STI executes before pending maskable interrupt is recognized | S_TRACE sets shadow_q on OP_STI; S_FETCH suppresses acceptance at exactly next boundary, then clears shadow_q | **STANDARD-CONFORMANT observation** (ring0 E/F, ring3 G1/G2) |
| B: POPFD, IF 0->1 | POPFD/POPF writes IF; test does not assume an extra instruction is architecturally guaranteed; immediate vs delayed recognition is to be judged by SDM/hardware | shadow_q <= 1 when OP_POPF && popf_if_rise_q (legacy comment) | **LEGACY APPROXIMATION observed**: one extra instruction executes before delivery; not golden |
| C1/C2: MOV SS / POP SS | MOV SS / POP SS inhibit maskable interrupts (and debug/NMI-related events) until after the following instruction | shadow_q set for MOV Sreg or POP Sreg selecting SS; next boundary suppressed | **STANDARD-CONFORMANT observation**: following CLI executes, no delivery in between |
| D: IRETD, IF 0->1 | IRETD restores EFLAGS.IF; test does not assume extra shadow is architecturally mandatory | shadow_q <= 1 when OP_IRET && popf_if_rise_q (legacy comment) | **LEGACY APPROXIMATION observed**: one extra instruction executes; not golden |
| E: negative control IF=0 pending | IF=0 masks INTR; pending held in PIC IRR, no ACK/EOI/handler | acceptance requires eflags IF && !shadow_q && irq_i && vec valid | **STANDARD-CONFORMANT observation**: >1 full PIT period pending with no delivery |
| G3: STI while IF already 1 | No 0->1 transition, so no new STI shadow from IF change; pending would be recognized at the next boundary | `if (dec.op == OP_STI || ...) shadow_q <= 1'b1;` unconditional on IF | **LEGACY APPROXIMATION / standard deviation**, internal probe only; external pending-aligned control NOT completed |

External standard references were not fetched in full; classification follows Intel SDM Vol.3A interrupt-inhibition rules (STI, MOV SS/POP SS) and SDM POPF/IRET operation, plus the core's own RTL design comment. Do not cite this experiment as an independent silicon comparison of POPF/IRET timing. A search excerpt of Intel instruction reference is at <https://www.intel.co.jp/content/www/jp/ja/content-details/929348/>; an old i386 programmer reference summary is at <https://pdos.csail.mit.edu/6.S081/2018/readings/i386/s09_02.htm>.

## 3. Environment and observability

- DUT: only real top `xianli32_soc #(.WAKEABLE_HLT(1))` instantiated in `sim\tb_xianli32_s4a4_if0_enable.sv`; clock/reset/RAM preload/UART RX/debug are top ports. No second core model, no forced or driven internal signals.
- Firmware: `sim\tests\s4a4_if0_enable.asm`, built by our own `tools_s4a4\build_image.py` (NASM bin -> little-endian hex -> `sim\s4a4_symbols.svh`).
- Devices: real PIT ch0 mode 2 (period 49152 clocks, count 0x3000, shared tick divider 4) -> real master 8259 IRQ0 -> vector 0x20; master ICW base 0x20, only IR0 unmasked; slave initialized all masked; handlers send EOI. PIT initialized before PIC.
- Privilege: ring0 tests first; then GDT/IDT/TSS setup, TSS ring0 stack 0x3F000, TSS ESP0 0x3EFEC, user CS=0x1B, SS=0x23, ESP=0x30000, IOPL=3 so ring3 STI is permitted; CPL3 transitions observed.
- Primary external evidence: UART TX line decoded by TB 8N1 bit sampler; primary delivery evidence: top/core debug state read-only taps plus PIC/PIT internal read-only monitors for ACK/EOI/pending counts. `shadow_q` probe is corroboration only and explicitly labeled internal; no force.
- Build/run: Verilator 5.054 `--binary --timing`, 1.07 s simulation walltime.

## 4. What each group does

- **E / ring0 STI;NOP**: after init wait for master PIC IRR bit0 via OCW3 poll, then 800-iteration spin (`inc dword [V_SPIN_ITERS]`; dec/jnz) with IF=0, then `sti; nop; e_resume: inc [V_E_POST]; cli`.
- **B / POPFD**: wait pending; pushfd/pop eax/or 0x200/push eax/popfd (raises IF 0->1); `inc [V_B1]; mov [V_POST_B1],0x11111111`.
- **C1 / MOV SS**: wait pending; `mov ax,0x10; sti; mov ss,ax; cli; mov [V_MOVSS_DONE],0xC0DE0003`; 800-loop midspin with IF=0; later `sti; nop; c1_resume: mov [V_C1],0x22222222`. The first STI shadow lets MOV SS execute; MOV SS shadow must let immediately following CLI execute. If MOV SS shadow were missing, pending would deliver at the boundary after MOV SS before CLI and marker would still be 0.
- **C2 / POP SS**: save SS value, wait pending; `sti; pop ss; cli; mov [V_POPSS_DONE],0xC0DE0004`; midspin; later `sti; nop; c2_resume: mov [V_C2],0x33333333`.
- **D / IRETD**: push EFLAGS=0x202, CS=8, EIP=d1_resume; wait pending; `iretd; d1_resume: inc [V_M4]; d1_next: mov [V_D1],0x44444444`.
- **G1 / ring3 STI;INC**: enter ring3, wait pending by polling, 800-iteration user loop with IF=0, `mov eax,0xAAAA5555; sti; g1_next: inc dword [V_M1]; g1_resume: inc dword [V_M1_POST]; cli`.
- **G2 / ring3 STI;NOP**: enter ring3, wait pending, 800-iteration user loop IF=0, `mov eax,0xAAAA5555; sti; g2_next: nop; g2_resume: mov eax,0x1234ABCD; mov [V_M2],eax; cli`.
- **G3 / control, IF already 1**: after G2 returns and prints, executes `sti` (IF 0->1, shadow consumed by next NOP), then at `g3_sti_if1` a second `sti` while trace EFLAGS already IF=1; `g3_next: nop`; `g3_after_next: nop`; then finish INT 0x80. Internal only.

## 5. PIT / pending timeline (final run, log logs\s4a4_if0_directed.log)

Period: steady-state PIT rising edges #5..#13 are 49152 clocks apart.
Edges: #1@0, #2@9251, #3@9308, #4@9341 (init), #5@58492, #6@107644, #7@156796, #8@205948, #9@255100, #10@304252, #11@353404, #12@402556, #13@451708.
`PIC_IRR0_RISE #1 @58493`; `FIRST_PENDING @58493 tr=3173 cpl=0 efl=0x00000006 pc=0xf9 isr=0 irr=0x01`.
Pending IF=0 total accumulated: `pending_if0_cycles=155782`; `pit_rise_if0_pending=1` (edge #6 arrived while already pending IF=0); `pit_rise_if1=0`; `pit_rise_cpl3_if0=2` (edges #11/#12 while in ring3 IF=0).
Edge #13 @451708 cpl=0 efl=0x3006 pc=0x466 (inside INT80 handler after CLI) arrived while IF=0, no pending stack, no delivery. Each earlier handler took < one 49152-clock period (see ACK latencies), so no second tick arrived before handler finished; each handler snapshot has `ISR_PRE=0x01 IRR_PRE=0x00 ISR_POST=0 IRR_POST=0`. No tick stacking hidden.

## 6. Delivery evidence (7 real deliveries, final run)

`ACK` is top-observed one-cycle `cpu_int_ack`; vector always 0x20; `pic_int=1`; saved frame from handler snapshot. ACK/EOI/IRQ handler counts: **irq_count=7, eoi_count=7, ack_total=7, ack_vec20=7, ack_other=0, ack_bad_pulse=0, ack_while_if0=0**; handler markers set once each.

| # | Group | ACK cyc | saved EIP | saved CS:EFLAGS (IF/IOPL) | ACK CPL | mapped PIT edge@cyc; latency | pending_if0 at ACK | boundary evidence |
|---|---|---|---|---|---|---|---|---|
| 1 | E ring0 STI;NOP | 137820 | 0x10F `e_resume` | 0x08 : 0x00000246 (IF1,IOPL0) | 0 | #6@107644; 30176 | 79308 | TRACE_STI@137803 eip0x10d IF after=1; NOP at0x10e committed; STATE 0->10 pc0x10f@137820. Handler EAX=1; snap V_E_POST=0, V_B1=0. After IRET: WATCH E_RESUME@151955 eip0x10f efl0x202 once; final V_E_POST=1. |
| 2 | B POPFD | 157107 | 0x13E `b1_resume` | 0x08 : 0x00000202 (IF1,IOPL0) | 0 | #7@156796; 311 | 79579 | TRACE ack2 history: POPFD eip0x137@157070 efl0x202; INC eip0x138 `b1_next`@157105 efl0x202; STATE 0->10 pc0x13e@157107. Handler snapshot V_B1=1, V_POST_B1=0. WATCH B1_RESUME@171238 once; final V_POST_B1=0x11111111. LEGACY one-instruction delay observed. |
| 3 | C1 MOV SS | 218660 | 0x17E `c1_resume` | 0x08 : 0x00000246 (IF1,IOPL0) | 0 | #8@205948; 12712 | 92225 | TRACE_STI@206126 eip0x166 IF0->1 (shadow); MOV SS eip0x167; CLI eip0x169 executes with pending NOT delivered; handler snapshot V_MOVSS_DONE=0xC0DE0003, V_C1=0. Later midspin end STI@218643 eip0x17c? Then NOP eip0x17d committed; STATE 0->10 pc0x17e@218660. WATCH C1_RESUME@232791 once; final V_C1=0x22222222. |
| 4 | C2 POP SS | 267814 | 0x1BD `c2_resume` | 0x08 : 0x00000246 (IF1,IOPL0) | 0 | #9@255100; 12714 | 104867 | TRACE_STI@255274 eip0x1a6 IF0->1; POP SS eip0x1a7; CLI eip0x1a9 executes; handler snapshot V_POPSS_DONE=0xC0DE0004, V_C2=0. Later STI@267797 eip0x1bb, NOP eip0x1bc, STATE 0->10 pc0x1bd@267814. WATCH C2_RESUME@281961 once; final V_C2=0x33333333. |
| 5 | D IRETD | 304433 | 0x1F4 `d1_next` | 0x08 : 0x00000202 (IF1,IOPL0) | 0 | #10@304252; 181 | 105002 | WATCH D1_RESUME_INC @304431 eip0x1ee efl0x202 insn0xff once (INC after IRETD executed before delivery); STATE 0->10 pc0x1f4@304433. Handler snapshot V_M4=1, V_D1=0. WATCH D1_NEXT@318558 once; final V_D1=0x44444444. LEGACY one-instruction delay observed, not golden. |
| 6 | G1 ring3 STI;INC | 378413 | 0x251 `g1_resume` | saved CS=0x1B; saved EFLAGS=0x00003202 (IF1,IOPL3); old SS=0x23 ESP=0x30000 | 3 | #11@353404; 25009 | 129965 | Edge #11 arrived cpl3 IF0 in `wait_pending`; user 800-iteration loop IF0 ran. TRACE_STI@378370 eip0x24a efl_after0x3246 cpl3 prev_commit_if=0; shadow_q rises @378371. WATCH G1_NEXT_INC@378411 eip0x24b efl0x3202 cpl3 insn0xff exactly once. STATE 0->10 pc0x251@378413 CPL3. Handler saved EAX=1, snapshot V_M1=1 V_M1_POST=0; handler live EFLAGS=0x3002 (IF0,IOPL3), HCS=8 HSS=0x10 entry ESP=0x3EFEC (TSS). After handler IRETD returns to CPL3; WATCH G1_RESUME@392599 eip0x251 once; CPL3_ENTER #2@392562; final V_M1_POST=1. |
| 7 | G2 ring3 STI;NOP | 427491 | 0x280 `g2_resume` (=g2_next+1 NOP length) | saved CS=0x1B; saved EFLAGS=0x00003246 (IF1,IOPL3); old SS=0x23 ESP=0x30000 | 3 | #12@402556; 24935 | 154880 | Edge #12 arrived cpl3 IF0. User IF0 loop. TRACE_STI@427474 eip0x27e efl_after0x3246 cpl3 prev_commit_if=0; shadow rises@427475. WATCH G2_NEXT_NOP@427489 eip0x27f efl0x3246 cpl3 insn0x90 exactly once. STATE 0->10 pc0x280@427491. Handler saved EAX=0xAAAA5555, snapshot V_M2=0; live handler EFLAGS=0x3046 (IF0,IOPL3), entry ESP=0x3EFEC. After return WATCH G2_RESUME@441661; CPL3_ENTER #3@441640; final V_M2=0x1234ABCD. |

Further trace/CPL3 facts: `TRACE_HIST ack=2 age=1 @157070 eip=0x137 efl=0x202 insn=0x9d` (POPFD); `age=0 @157105 eip=0x138 efl=0x202 insn=0xff` (INC marker). `TRACE_HIST ack=1 age=1 @137803 eip=0x10d efl=0x246 insn=0xfb STI`, `age=0 @137818 eip=0x10e efl=0x246 insn=0x90 NOP`. For ack6/7 boundary histories contain STI at age=1 / marker at age=0 (see raw log lines near ACK #6/#7). CPL3 transitions: ENTER#1@323429 pc0x21d efl0x3002; LEAVE#1@378498 to handler pc0x2b9; ENTER#2@392562 pc0x251 efl0x3202; LEAVE#2@427576; ENTER#3@441640 pc0x280 efl0x3246; LEAVE#3@447228 to INT80 handler pc0x40f efl0x3046.

## 7. G3 IF-already-1 control (internal read-only probe only)

- `TRACE_STI @447044 eip=0x00000295 efl_after=0x00003246 cpl=3 shadow_q_before=0 prev_commit_if=0`; `SHADOW_RISE @447045 after_sti_eip=0x295 pc=0x296 efl=0x3246 cpl=3 prev_commit_if=1` (this STI legitimately raised IF 0->1).
- `TRACE_STI @447074 eip=0x00000297 efl_after=0x00003246 cpl=3 shadow_q_before=0 prev_commit_if=1`; `G3_STI_IF1_COMMIT @447074 eip=0x297 efl_after=0x3246 cpl=3 prev_commit_if=1`.
- `SHADOW_RISE @447075 after_sti_eip=0x297 pc=0x298 efl=0x3246 cpl=3 prev_commit_if=1` -> baseline arms shadow again even though IF was already 1.
- `S4A4_G3_INTERNAL_PROBE only: g3_sti_seen=1 prev_commit_if=1 legacy_shadow_arms_after_if1_sti=1 total_shadow_rises=23 (NOT an external pending-aligned standard result)`.
- No pending existed at 447074 (next PIT edge #13 at 451708), so no external delivery timing difference was exercised. This group records a **legacy approximation / standard-deviation witness**; do not count it as standard-control PASS. External pending-aligned STI-with-IF=1 delivery test remains uncompleted and is the main standard gap.

## 8. RTL unchanged

- `logs\rtl_hash_evidence.txt`: every one of 16 `rtl\*.sv` files `IDENTICAL` proj vs frozen snapshot; snapshot aggregate = proj aggregate = `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae` = manifest. Diff is empty; **no new RTL hash**, no RTL fix applied.
- `logs\rtl_before_vs_snapshot.sha256`, `logs\rtl_after_proj.sha256`, `logs\s4a4_new_files.sha256` hold before/after per-file hashes and new harness file hashes.
- Why no fix: changing `shadow_q` arming to STI-only-when-IF-0->1 (and removing POPF/IRET legacy arming) would alter core interrupt timing beyond this small directed slice, requiring fresh full regression and lead/root decision. Scope kept to observation + honest gap report. The frozen snapshot remains untouched.
- Test/harness files added only inside isolated `proj`: `sim\tb_xianli32_s4a4_if0_enable.sv`, `sim\tests\s4a4_if0_enable.asm`, `sim\s4a4_symbols.svh` (generated), `scripts\run_s4a4_if0_enable.ps1`, `tools_s4a4\build_image.py`; outer `make_hashes.ps1`, `run_s4a4_if0.ps1`, logs/report.

## 9. Regression

Regression **completed** (raw job `old_regression_rc=1`, expected because two old tests are baseline red) in `build\c190_s4a4\baseline_reg\proj`, a separate clean copy of the frozen snapshot with its own build dir. Raw console log `logs\old_regression_console.log`. Snapshot has 37 `run_*.ps1`; `run_regression.ps1` runs `lint.ps1` + the other 36 `run_*.ps1` (it skips itself), total 37 executions. Final parsed result (`logs\old_regression_summary.txt`): **TOTAL=37 PASS=35 FAIL=2**, unexpected failures 0, exactly the two known baseline reds `run_batch4b_s2_selftest.ps1` and `run_s2v2_cpu_directed.ps1`. The new S4a4 script is separate and not part of that old count; adding it gives 38 test scripts in the bundle, **36 PASS + 2 known old red overall**. No old red hidden or converted to PASS.

Known old reds raw evidence:
- `run_batch4b_s2_selftest.ps1`: rc=1; `CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`; `BATCH4B S2 SELFTEST FAIL failed=1`.
- `run_s2v2_cpu_directed.ps1`: rc=1; `CHECK FAIL: PT0[0x80] read count >= 3 (normal ld read, write, readback)`; `CPU_DIRECTED_SUMMARY checks_passed=51 checks_failed=1 io_count=1 exc_seen=1 pf_count=1`; `CPU_DIRECTED_RESULT FAIL`.
Old lint (`regress_lint.log`) ends `LINT PASS` for RTL (warnings existing, not zero-warning run). Directed build output in `logs\s4a4_if0_directed.log` includes existing baseline warnings only; functional compile/run PASS.

## 10. External UART observation

`S4A4_UART_RX total_bytes=312 frame_err=0 overrun=0`. Decoded TX pin text (expected lines all matched by TB, and all bytes accounted for):
```
I1 EIP=0000010F EFL=00000246
EIF0_HOLD_OK
I2 EIP=0000013E EFL=00000202
EIF_POPFD_OK
I3 EIP=0000017E EFL=00000246
EIF_MOVSS_OK
I4 EIP=000001BD EFL=00000246
EIF_POPSS_OK
I5 EIP=000001F4 EFL=00000202
EIF_IRETD_OK
I6 EIP=00000251 EFL=00003202
EIF_STI_INC_OK
I7 EIP=00000280 EFL=00003246
EIF_STI_NOP_OK
S4A4 IF0 PASS
```
Handler lines I1..I7 are printed inside handler after EOI; values are snapshots taken in handler. Final RAM: irq_count=7 eoi_count=7 fail=0 phase=7 complete=1 final_sig=0x53344134 wait_iters=741 spin_iters=1200 e_poll_iters=346 final_irq_mask=0xff int80=1 uart_done=1 live_efl=0x3046. Markers: E_POST=1 B1=1 POST_B1=0x11111111 M1=1 M1_POST=1 M2=0x1234abcd MOVSS_DONE=0xc0de0003 C1=0x22222222 POPSS_DONE=0xc0de0004 C2=0x33333333 M4=1 D1=0x44444444. State: cycles=452571 (simulation finishes 5 ms), traces=23576, user_traces=5548, user_if1_traces=15, ring3_if0_commits=5533, ring0_sti=5, ring3_sti=4, hlt_commits=1, hlt_before_complete=0, exc=0, EAX=0x53344134. Power: sleep_cycles=0, halt_cycles=39 (only final park), halt_before_complete_cycles=0, exc_state_cycles=0, intr_state_cycles=485, wakeable_bad=0, pending_if0_cycles=155782. TRACE_HLT @452571 eip=0x458 efl=0x3002 cpl=0 complete=1.

## 11. Uncovered / limitations

- Standard-control STI with IF already 1 under pending tick: no external delivery timing test; internal probe shows baseline still arms shadow (legacy deviation). Not fixed.
- POPF/POPF16/PUSHF/POPFD only 32-bit POPFD tested (16-bit POPF not separately); B/D extra shadow classified legacy approximation, not standard-golden.
- Only single IRQ0 from PIT ch0->master 8259 vector 0x20; no slave, other IRQ lines, NMI/SMI, APIC, nested interrupt, or tick arriving within handler. Handlers shorter than period; no stacked tick inside handler, no interrupts enabled in handler before EOI (IF cleared on entry; explicit CLI).
- Ring3 tests use flat no-paging identity environment, IOPL=3 for STI legality; no page faults/VM86/real mode/LM; no LSS, task gate, call gates; no REP string boundary or debug exceptions.
- Ring3 polling uses `wait_pending` (`in/out` on PIC ports) under IOPL=3; edges #11/#12 arrived at CPL3 with IF=0 while pc was inside this shared helper (`0x2ac`/`0x2b3` near polling loop). This is not a privilege-isolation/security boundary test.
- Internal hierarchy probes (PIC IRR/ISR, core state, shadow_q) are read-only corroboration, not top-port-only proof; top ports only clock/reset/RAM/UART/debug. SoC top has no external int_ack_o port.
- RTL lint not zero-warning; existing timescale/unused baseline warnings remain. No synthesis/FPGA/timing.
- Old regression artifacts live under `baseline_reg\proj\build\regress_*.log`; only summary copied to outer logs. Full raw logs remain in baseline copy.

## 12. Reproduce

From any shell (writes only under `build\c190_s4a4`):
```
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4\make_hashes.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4\proj\scripts\run_s4a4_if0_enable.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4\run_s4a4_if0.ps1
```
`run_s4a4_if0.ps1` default: hash evidence + directed rerun + summarize existing `old_regression_console.log`. To rerun old regression too (slow): `pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4\run_s4a4_if0.ps1 -WithOldRegression`.
Directed standalone raw: `proj\build\s4a4_if0_enable_run.log`; copied raw: `logs\s4a4_if0_directed.log`. Summary lines there: `S4A4_SUMMARY checks_passed=255 checks_failed=0 ack_total=7 irq_count=7 eoi_count=7 rx_bytes=312 frame_err=0 traces=23576 ring3_if0_commits=5533`; `RESULT PASS: s4a4 IF0/IF-enable real-SoC (255 checks, 7 deliveries, 312 UART bytes)`.
