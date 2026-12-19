# S4a4 STI-fix（第二阶段）：IF 已为 1 时 STI 不再续建影子

日期：2026-12-19。隔离工作根：`C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix`。
基线：只读快照 `snapshots\xianli32_s4a2_soc_c5b2be1466fe`；旧证据目录 `build\c190_s4a4`（冻结候选副本、原始日志、报告）全程只读保留，未改写。
状态声明：**这是隔离副本内的候选 RTL 修复与自测报告，不是阶段验收，也不是新冻结包**。冻结由总负责人/root 执行；主树 `rtl/sim/scripts/docs/verification/README` 与任何 `snapshots/` 均未改动。

## 1. 结论摘要

- **RTL 只改一个文件** `rtl\xianli32_core.sv`，最小修复：合法 STI 在 `S_EXEC` 记录执行前架构 IF 是否 0；仅当 `STI` 使已提交 IF 由 0 变 1 时，`S_TRACE` 才授予一指令影子。IF 已为 1 的 STI 不再置 `shadow_q`。POPF/POPFD、IRET/IRETD 的 legacy 近似分支原样保留，未借机改动。
- 修复版真实 SoC 定向回归：**PASS，352 checks passed / 0 failed**，9 次真实 PIT0→8259 IRQ0→向量 `0x20` 交付，`ack=9, irq=9, eoi=9`；UART TX 引脚逐位采样 **421 字节，帧错误 0，overrun 0**，全部进度/签名行匹配，外部串口文本含 `I9 EIP=00000332 EFL=00003246`、`EIF_STI_IF1_GOLDEN_OK`、`S4A4 STI FIX PASS`。
- **G3 由内部探针升级为外部 pending 对齐的标准黄金对照**：真实 CPL3（IOPL3）下 IF 已为 1，`MOV SS` 自带一指令影子覆盖紧邻的 `STI`；真实 PIT ch0 的 mode-4 一次性上升沿与 PIC IRR0 在 `MOV SS` 退休后、`STI` 退休前到达并保持 pending。修复版在 `STI` 退休后 **2 clock** 即接受中断，saved EIP=`0x332`（紧邻 `g3_next`，该条尚未执行）；旧 RTL 作负控在同一场景多延一条，`g3_next` 在交付前已被执行，ACK 时 saved EIP=`0x338`，外部断言红。
- **0→1 STI 标准影子仍成立**：ring0（E：`STI;NOP`；MOVSS/POPSS 后 CLI 不抢）、真实 CPL3/IOPL3（G1 `STI;INC`、G2 `STI;NOP`、G4 `MOV SS` 后 `STI` 0→1 再保护紧邻一条）全部保留并通过；ring3/IOPL0 的 `STI` 仍 #GP，IF 不置 1、不建影子、无 ACK。
- **仍未作为黄金、仍为 legacy 近似**：B `POPFD` 与 D `IRETD` 在 IF 0→1 时多保护一条，是本核既有实现行为，未改，不宣称标准强制。

## 2. 标准语义、旧行为、修复版行为

依据：Intel SDM Vol.3 中断抑制规则（STI 使 IF 0→1 时，STI 后一条指令执行完才识别可屏蔽中断；MOV SS/POP SS 使紧随的一条指令期间抑制可屏蔽中断等）与本核 RTL 注释；第一阶段报告已注明未独立做硅片对照。下表不把实现近似写成黄金。

| 项 | 标准契约 | 旧 c5b2 RTL 行为 | 修复候选行为 | 本轮证据 |
|---|---|---|---|---|
| A/E ring0 `STI(IF 0→1); NOP` | STI 后一条先执行，再交付 | 标准影子 | 不变，标准符合 | 修后定向 PASS；saved EIP `0x10F`，EFLAGS `0x246` |
| B `POPFD(IF 0→1)` | 本测试不假定额外一条为架构强制；立即或延迟按具体实现 | legacy：`popf_if_rise_q` 置一条影子 | **原样保留，未改** | 修后仍 saved EIP `0x13E`；仅记录，不算黄金 |
| C1 `MOV SS; CLI` | MOV SS 后紧邻一条期间不交付 | 标准影子 | 不变，标准符合 | 修后 `CLI` 及标记 `0xC0DE0003` 在交付前已执行；saved EIP `0x17E` |
| C2 `POP SS; CLI` | 同上 | 标准影子 | 不变，标准符合 | 修后 `CLI` 及标记 `0xC0DE0004` 已执行；saved EIP `0x1BD` |
| D `IRETD(IF 0→1)` | 本测试不假定额外一条为架构强制 | legacy：`popf_if_rise_q` 置一条影子 | **原样保留，未改** | 修后仍 saved EIP `0x1F4`、`V_M4=1`；仅记录，不算黄金 |
| G1/G2 CPL3/IOPL3 `STI(0→1); INC/NOP` | STI 影子标准适用；特权允许 | 标准影子 | 不变，标准符合 | UART `I6 EIP=0x285 EFL=0x3202`、`I7 EIP=0x2B4 EFL=0x3246`；ring3 IF0 现场有大量提交 |
| G4 `MOV SS; STI(old IF=0→new IF=1); INC` | MOV SS 影子只覆盖紧邻 STI；STI 0→1 另立一条影子保护紧邻 INC，合并为紧接 STI 后的一条，不提前、不漏、不叠两条 | 标准叠加 | 不变，标准符合 | `STI@451929 < INC@451964 < ACK8@451966`；saved EIP `0x2EF=g4_resume`，INC 恰一次，saved EFLAGS `0x3202` |
| G3 CPL3/IOPL3 IF 已 1，`MOV SS` 窗内 pending，紧邻 `STI` | IF 已 1 的 STI 不产生新的 0→1 影子；既有 MOV SS 影子只保护 STI 本身；pending 在 STI 之后立即交付，saved EIP=STI 紧邻下一条 | **标准偏差**：任意已提交 STI 无条件再置 `shadow_q`，多保护一条 | **标准黄金 PASS**：STI oldIF=1 不置新影子，立即交付 | §4；修后 ACK9@474942 saved EIP `0x332`，旧版 ACK9@474977 saved EIP `0x338` |
| NEG CPL3/IOPL0 `STI` | 特权检查失败 #GP，不执行 STI、不置 IF、不建影子、不交付 | 符合（异常不达 S_TRACE） | 不变 | #GP saved EIP `0x230`，frame EFLAGS `0x0002`（live IOPL0/IF0），错误码 0；影子窗从未高、窗口内零 ACK；处理程序改写返回 flags 后用户态恢复为 `0x3002` |
| E negative IF=0 pending | IF=0 屏蔽 INTR，不 ACK/不交付 | 符合 | 不变 | IRR0 pending 跨 >1 个 PIT 周期；>3000 条指令在首个 pending 到交付之间提交；全程非 HLT |

## 3. RTL 根因与最小修复

旧代码在 `S_TRACE` 提交边界写的是 `if (dec.op == OP_STI || (MOV/POP SS) || (POPF && popf_if_rise_q) || ...) shadow_q <= 1'b1;`，只看操作码 `OP_STI`，没有判断 STI 是否真的造成 IF 0→1。于是 IF 已 1 时执行 STI 也会多保护下一条。

修复内容（新文件 `proj\rtl\xianli32_core.sv`，行号为新文件）：

1. L201 声明 `logic sti_if_rise_q;`，L337 声明 `sti_if_rise_s;`；沿用本核 `_s/_q` 影子寄存器搬移方式，L1538/L1609 加入成对搬移，L1738 复位清 0。
2. L1922，合法 `OP_STI` 的 else 分支在写 `eflags_q[FLAG_IF_BIT] <= 1'b1` 之前记录 `sti_if_rise_q <= !eflags_q[FLAG_IF_BIT];`，即使用执行前的已提交架构 IF，而不是目标值或旁路值。特权失败走 `raise_exc_f`，不经过该赋值且不达 `S_TRACE`，不建影子。
3. L3412，`S_TRACE` 每当退休边界先清 `sti_if_rise_q <= 1'b0;`（与既有 `popf_if_rise_q` 生命周期一致）。
4. L3432，授予条件由 `dec.op == OP_STI ||` 改为 `(dec.op == OP_STI && sti_if_rise_q) ||`；MOV SS/POP SS、POPF/POPFD、IRET/IRETD 条件未改。

完整统一 diff：`logs\rtl_diff_core.patch`（`git diff --no-index`，退出码 1 表示有差异，符合预期；numstat `17 insertions, 7 deletions`，含注释更新）。仅 `xianli32_core.sv` 变；其余 15 个 RTL 与快照逐字节相同。

### 3.1 哈希与清单

- 旧候选/快照聚合 `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae`（16 个 RTL，按文件名字典序 `SHA256  filename\n` 清单的 SHA256；`make_hashes.ps1` 复算与快照名一致）。
- 旧 `xianli32_core.sv`：`20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`（快照、旧冻结副本、`legacy_control\proj` 三者一致）。
- 新 `xianli32_core.sv`：`f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`。
- **新 RTL 聚合：`4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`**。逐文件清单见 `logs\rtl_after_sti_fix.sha256` 与 `logs\rtl_hash_evidence.txt`；后者也含修复前后对照及新 harness 文件哈希。

新 RTL 完整清单（16 个，均位于 `proj\rtl\`）：

```text
77320104a34ef2073cde9b6c1a15be8e3f3f51adcc6628045f3401ca2f426611  xianli32_alu.sv
59f443aafd4c0fb7e413cb39d523674d17ca4aa0d0c006249edb15978e0ca31f  xianli32_boot_rom.sv
02d2c8dcbc7a38410ccf4d76238f81ac8663ab4f15b6415024e59c08358d4112  xianli32_bringup_ram.sv
f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501  xianli32_core.sv
bd0dd4b4424a85463bf82e0ebf70cf746520a84e82e410489fb4f5c93c5ab2ac  xianli32_dec_pkg.sv
847135719043c6594959b7bc2c3e9c180641b44d4899494804d9498f044e5f2c  xianli32_decoder.sv
406bfd6b0f2c07c5551f56f626598c8bd9edb006e76aab286a38180551b8e135  xianli32_mem.sv
4fb3704ddb534c0ba95d203e7d77fe3e5428d6aaff7979e8b513662d8d07ef56  xianli32_mmu.sv
99e8ace672b0e82979399614e37c0eccb6998b1dc1d2bd3302b44b7c6043ac63  xianli32_muldiv.sv
408c1a057f99614b30a00e37d9fa80cc074dde4b5b86841b9ae0cf5d67ae0a51  xianli32_pic8259.sv
173d4a85e7775e521443acb9f54ec636a9716b16bc2505b9e87ee5cd759bf886  xianli32_pit8254.sv
1d0a3a1d09f2c28d634328a293dfdfd3adbce3bf0f76f89d6163844cb174779c  xianli32_pkg.sv
22d78c9818321ca52083eeba0b04ffcff927287aee59881dd2af0226518d378d  xianli32_regfile.sv
6241383d227444f89e0f02a0d1c5f09141d5efc323d142d8e7588b520b0511ec  xianli32_soc.sv
31c175769ba27f5cef584d434243533ac1cee27730e22b22d2678c6a09c632c5  xianli32_tlb.sv
09f3fe24324c59b2102e0d49307ab81e1e4458733e587244a8faa706595761f1  xianli32_uart16550.sv
```

候选目录相对旧冻结副本改动的 harness 文件（RTL 之外，仅新目录内）：`sim\tb_xianli32_s4a4_if0_enable.sv`、`sim\tests\s4a4_if0_enable.asm`、`sim\s4a4_symbols.svh`、`scripts\run_s4a4_if0_enable.ps1`、`tools_s4a4\build_image.py`（哈希见 `rtl_hash_evidence.txt` 末尾）。测试镜像由 `tools_s4a4\build_image.py` 现场从汇编重建。

## 4. G3 标准黄金对照：外部 pending 对齐与修复前后

测试只实例化真实 `xianli32_soc #(.WAKEABLE_HLT(1))`；时钟/复位/RAM 预装/UART RX/调试为顶层端口。主证据为顶层 ACK/中断状态只读可见性、处理器写入 RAM 的现场与从 `uart_txd_o` 8N1 逐位解码的串口行；`shadow_q` 上升沿等内部层次探针只作旁证，不 force、不内部驱动。

场景（`sim\tests\s4a4_if0_enable.asm` 的 G3 段，`G3_PIT_COUNT=0x14`）：进入 G3 前 IF=0；把真实 PIT ch0 重编程为 mode-4 一次性终计数（控制字 `0x38`，先低后高写 `0x14`），使下一真实 PIT 上升沿恰落在随后指令窗内。

```asm
g3_open_if:   sti          ; IF 0->1；标准影子让下一条 MOV AX 先执行
g3_movax:     mov ax, 0x23 ; IF 已为 1
g3_movss:     mov ss, ax   ; 标准影子只覆盖紧邻的一条 STI
g3_after_ss:
g3_sti_if1:   sti          ; 进入时 IF 已为 1，不应再续新影子
g3_next:      inc dword [V_G3_NEXT_INC] ; 标准：交付前不得执行；返回后才执行一次
g3_next2:     nop
g3_resume:    mov dword [V_G3_POST], 0x66666666
```

修复版原始日志 `logs\s4a4_if0_directed.log` 的关键时间线（同一次 run）：

```text
TRACE_STI @474870 eip=0x32a efl_after=0x3246 cpl=3 shadow_q_before=0 prev_commit_if=0   ; g3_open_if 真正 0->1
SHADOW_RISE @474871 after_sti_eip=0x32a pc=0x32b ...                                    ; 标准影子保护 MOV AX
G3_MOVAX_COMMIT @474888 eip=0x32b efl_after=0x3246 cpl=3
G3_MOVSS_COMMIT @474925 eip=0x32f efl_after=0x3246 cpl=3 insn=0x8e
SHADOW_RISE @474926 after_sti_eip=0x32a pc=0x331 ...                                    ; MOV SS 的影子跳过紧邻 STI(0x331)
PIT_RISE #14 @474932 cpl=3 efl=0x3246 pc=0x331 tr=24525 irr0_before=0
PIC_IRR0_RISE #9 @474933 cpl=3 efl=0x3246 pc=0x331 tr=24525                             ; 已挂 pending，仍无 ACK
TRACE_STI @474940 eip=0x331 efl_after=0x3246 cpl=3 shadow_q_before=0 prev_commit_if=1
G3_STI_IF1_COMMIT @474940 eip=0x331 efl_after=0x3246 cpl=3 prev_commit_if=1 shadow_q_before=0
STATE @474942 0->10 pc=0x332 efl=0x3246 cpl=3 shadow=0 irq=1 vec=0x20
PIC_ACK #9 @474942 vec=0x20 pic_int=1 cpl=3 efl=0x3246 pc=0x332 pit_out=1 ... tr=24526 user_tr_since_ack=453
... handler completes, EOI, IRETD ...
CPL3_ENTER #6 @488935 pc=0x332 efl=0x3246
WATCH_COMMIT @488972 idx=13 name=G3_NEXT_INC eip=0x332 efl=0x3202 cpl=3 insn=0xff  ; 返回后仅一次
WATCH_COMMIT @488987 idx=14 name=G3_NEXT2_NOP eip=0x338 ...
WATCH_COMMIT @489024 idx=15 name=G3_RESUME eip=0x339 ...
```

`S4A4_G3_GOLDEN` 旁证/外部事件合并行：`g3_open_seen=1 open_cyc=474870 open_efl=0x3246 movss_seen=1 movss_cyc=474925 movss_efl=0x3246 sti_if1_cyc=474940 sti_prev_if=1 movss_shadow_arm_seen=1 movss_shadow_cycles=1 shadow_rises_after_if1_sti=0 pit_edge_cyc=474932 pic_irr_rise_cyc=474933 ack9_cyc=474942 ack9_latency=2`。

不空过的断言：真实 PIT 上升沿 `474932` 严格位于 MOV SS 退休 `474925` 与 IF 已 1 的 STI 退休 `474940` 之间；PIC IRR0 上升 `474933` 也在该窗内；`ack_total` 在 STI 退休前保持 8，无提前 ACK；handler 现场 UART `I9 EIP=00000332 EFL=00003246`，ACK9 时外部 RAM 中 `V_G3_NEXT_INC=0`、`V_G3_POST=0`；返回后 `G3_NEXT_INC`、`G3_NEXT2_NOP`、`G3_RESUME` 各恰一次，最终 `G3_POST=0x66666666`。

### 4.1 旧 RTL 负控（外部可判别差异，不是只靠探针）

`legacy_control\proj` 的 RTL 哈希与旧冻结 `c5b2` 相同；叠加同一份新 TB/汇编/构建脚本，有意运行同一黄金断言。原始日志 `legacy_control\logs\s4a4_if0_directed.log`（故意失败，rc=1）：

```text
G3_MOVSS_COMMIT @474925 eip=0x32f efl_after=0x3246 cpl=3 insn=0x8e
PIT_RISE #14 @474932 cpl=3 efl=0x3246 pc=0x331 tr=24525 irr0_before=0
PIC_IRR0_RISE #9 @474933 ...
TRACE_STI @474940 eip=0x331 efl_after=0x3246 cpl=3 shadow_q_before=0 prev_commit_if=1
G3_STI_IF1_COMMIT @474940 eip=0x331 efl_after=0x3246 cpl=3 prev_commit_if=1 shadow_q_before=0
SHADOW_RISE @474941 after_sti_eip=0x331 pc=0x332 efl=0x3246 cpl=3 prev_commit_if=1   ; 旧版错误地再立影子
WATCH_COMMIT @474975 idx=13 name=G3_NEXT_INC eip=0x332 efl=0x3202 cpl=3 insn=0xff  ; 交付前已执行下一条
PIC_ACK #9 @474977 vec=0x20 ... cpl=3 efl=0x3202 pc=0x338 ... tr=24527 user_tr_since_ack=454
CHECK PASS [297] G3 golden: read-only probe saw shadow_q high for 1 clocks while STI was the next instruction
CHECK FAIL [1] G3 STANDARD GOLDEN: saved EIP=g3_next (immediate delivery after IF-already-1 STI; no new shadow) got=0x00000338 exp=0x00000332
RESULT FAIL: s4a4 IF0/IF-enable check failed: G3 STANDARD GOLDEN: saved EIP=g3_next ... got=0x00000338 exp=0x00000332
```

旧版 ACK9 比修复版晚 `35 clocks`（474942→474977），窗口及之前现场完全相同，差异只在 STI 退休后的影子行为；旧版 saved EIP 指向 `0x338`（跳过了 `0x332` 的 `inc`），修复版为 `0x332`。旧版日志在首条失败处停止，因此没有最终成功行；不能把旧版计作通过。旧版外层 `legacy_control\logs` 只作负控，旧冻结目录原日志未覆盖。

## 5. 保留的 A–E 全定向回归证据（修复版原始日志）

总体：`S4A4_SUMMARY checks_passed=352 checks_failed=0 ack_total=9 irq_count=9 eoi_count=9 rx_bytes=421 frame_err=0 traces=25929 ring3_if0_commits=6530`；`RESULT PASS: s4a4 sti_if_rise-fix real-SoC (352 checks, 9 deliveries, 421 UART bytes)`。`S4A4_STATE cycles=503368 ... traces=25929 user_traces=6551 user_if1_traces=21 ring3_if0_commits=6530 ring0_sti=5 ring3_sti=5 hlt_commits=1 hlt_before_complete=0 exc=1 EAX=0x53344134`。`S4A4_POWER sleep_cycles=0 halt_cycles=39 halt_before_complete_cycles=0 ... wakeable_bad=0 pending_if0_cycles=155272 pit_rise_if0_pending=1 pit_rise_if1=1 pit_rise_cpl3_if0=3`。

非 HLT 核心证明：总提交 25929 条，等待期间 155272 clocks 的 IF=0 pending，跨 49152-clock PIT 周期；首个 pending 到 E 的 STI 交付之间提交 3608 条指令；ring3 在 IF=0 下提交 6530 条；`sleep_cycles=0`，`hlt_before_complete=0`，唯一 HLT 提交是测试末尾完成后主动停机。唯一异常是故意的 CPL3/IOPL0 STI #GP。真实 PIT 共 13 个周期上升沿 + G3 的 mode-4 一次性沿共 14。

| 组 | 修后原始日志证据（saved EIP/EFLAGS 为中断帧） | 结论 |
|---|---|---|
| E ring0 `STI;NOP` | saved EIP `0x10F=e_resume`，EFLAGS `0x246`；handler 内 `V_E_POST=0`，返回后 `E_RESUME` 恰一次、最终 `E_POST=1`；`CLI` 后保留 NOP 影子边界 | 标准 0→1 STI 影子回归 PASS |
| B `POPFD` | saved EIP `0x13E=b1_resume`，EFLAGS `0x202`；handler 内 `V_B1=1`、`V_POST_B1=0`；返回后 `B1_RESUME` 一次、最终 `POST_B1=0x11111111` | 仍为 legacy 一条延迟，未改，非黄金 |
| C1 `MOV SS` | saved EIP `0x17E`，EFLAGS `0x246`；紧邻 CLI 已执行、标记 `V_MOVSS_DONE=0xC0DE0003`，handler 内 `V_C1=0`；返回后 `0x22222222` | 标准阻塞一指令 PASS |
| C2 `POP SS` | saved EIP `0x1BD`，EFLAGS `0x246`；紧邻 CLI 已执行、标记 `V_POPSS_DONE=0xC0DE0004`，handler 内 `V_C2=0`；返回后 `0x33333333` | 标准阻塞一指令 PASS |
| D `IRETD` | saved EIP `0x1F4=d1_next`，EFLAGS `0x202`；handler 内 `V_M4=1`（IRETD 后 INC 已执行）、`V_D1=0`；返回后 `D1_NEXT` 一次、最终 `0x44444444` | 仍为 legacy 一条延迟，未改，非黄金 |
| G1 CPL3 `STI;INC` | saved EIP `0x285=g1_resume`，saved EFLAGS `0x3202`；`G1_NEXT_INC` 在交付前恰一次，handler `V_M1=1,V_M1_POST=0`，返回后 `V_M1_POST=1` | 真实 CPL3/IOPL3 下 0→1 STI 标准影子 PASS |
| G2 CPL3 `STI;NOP` | saved EIP `0x2B4=g2_resume`，saved EFLAGS `0x3246`；受保护 NOP 先执行，返回后 `g2_resume` 写入 `0x1234ABCD` | 同上 PASS |
| G4 叠加 `MOV SS; STI(0→1); INC` | saved EIP `0x2EF`，saved EFLAGS `0x3202`；`STI@451929 < G4_NEXT_INC@451964 < ACK8@451966`；`G4_NEXT_INC` 恰一次、返回后 `V_G4_POST` 标记 `0x55555555` 一次 | MOV SS 影子只覆盖 STI；STI 0→1 再保护紧邻一条，未提前/未叠两条 PASS |
| 权限负控 CPL3/IOPL0 `STI` | #GP vector `0x0D`、error 0、faulting EIP `0x230`、saved CS `0x1B`；frame EFLAGS `0x0002`；handler 改写返回 `0x3002` 后恢复；故障窗 `shadow_q` 从未高、无新上升沿、ACK 总数保持 5；最终仅此 1 次异常 | 权限拒绝、不改 IF、不建影子、不 ACK PASS |
| G3 新黄金 | 见 §4；saved EIP `0x332`、saved CS `0x1B`、saved EFLAGS `0x3246`、old SS `0x23`、old ESP `0x30000`、TSS entry ESP `0x3EFEC`；ACK9 时 `V_G3_NEXT_INC=0`、`V_G3_POST=0`，G4 marker 仍为 1 | IF已1的 STI 无新影子，立即交付 PASS；旧版外部红 |

ACK/EOI 核对：自顶向下观察 `cpu_int_ack` 9 次、全部向量 `0x20`、无非法向量、无宽度>1 脉冲、无 IF=0 接受；ACK9 时 EFLAGS `0x3246`（IF1/IOPL3），handler `irq_count=9`、`eoi_count=9`。每次 delivery 都映射到不同真实 PIT 沿且早于下一个周期；handler 现场每次 `ISR_PRE=0x01`、`IRR_PRE=0x00`、EOI 后 `ISR_POST=0/IRR_POST=0`，本轮没有 tick 在 handler 完成前叠加，未掩盖丢拍。`CPL3_ENTER/LEAVE` 序验证每次 ACK6..ACK9 都在一次 CPL3 驻留内并在下次进入前返回。

### 5.1 外部 UART TX 逐位采样（修复版）

`S4A4_UART_RX total_bytes=421 frame_err=0 overrun=0`；所有字节均被期望行解释，逐行检查通过。

```text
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
I6 EIP=00000285 EFL=00003202
EIF_STI_INC_OK
I7 EIP=000002B4 EFL=00003246
EIF_STI_NOP_OK
I8 EIP=000002EF EFL=00003202
EIF_MOVSS_STI_COMPOSE_OK
I9 EIP=00000332 EFL=00003246
EIF_STI_IF1_GOLDEN_OK
S4A4 STI FIX PASS
```

最终 RAM（处理器自写，TB 经顶层只读观察）：`irq_count=9 eoi_count=9 fail=0 phase=11 complete=1 final_sig=0x53344134 wait_iters=748 spin_iters=1200 e_poll_iters=346 final_irq_mask=0xff int80=1 uart_done=1 live_efl=0x3046`；markers `E_POST=1 B1=1 POST_B1=0x11111111 M1=1 M1_POST=1 M2=0x1234abcd MOVSS_DONE=0xc0de0003 C1=0x22222222 POPSS_DONE=0xc0de0004 C2=0x33333333 M4=1 D1=0x44444444`。

## 6. Lint 与全量回归

在修复候选 `proj` 内真实运行全套 `scripts\run_regression.ps1`（`lint.ps1` + 旧脚本 + 新定向，共 **38** 项），后台作业 `pwsh-f428d814392646b0` 完成，控制台末行 `fixed regression exit=1`。外层 `logs\fixed_regression_console.log` 保存原始控制台；`summarize_regression.ps1` 解析生成 `logs\fixed_regression_summary.txt`：**TOTAL=38 PASS=36 FAIL=2 UNEXPECTED_FAIL=0**。两项红均为旧基线原有红，未新增，也未把旧红改写成通过：

- `run_batch4b_s2_selftest.ps1`：`CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`；`BATCH4B S2 SELFTEST FAIL failed=1`。
- `run_s2v2_cpu_directed.ps1`：`CHECK FAIL: PT0[0x80] read count >= 3 (normal ld read, write, readback)`；`CPU_DIRECTED_SUMMARY checks_passed=51 checks_failed=1 io_count=1 exc_seen=1 pf_count=1`；`CPU_DIRECTED_RESULT FAIL`。

除这两项外其余 36 项全部 PASS，包括 `lint.ps1`（`LINT PASS`，基线已有非致命 warning，非零警告）、`run_batch1_regression.ps1`（隔离回归 failed=0 total=11）、全部既有 batch/MMU/TLB/soc/smoke 测试，以及新 `run_s4a4_if0_enable.ps1`（`S4A4 IF0 ENABLE TEST PASS`，rc=0）。旧冻结 `build\c190_s4a4\proj` 未用于本轮编译/运行；旧 RTL 的整套回归基线见第一阶段报告（35 PASS + 2 已知红，旧版为新 RTL 修复前状态）。回归退出码 1 只由这两项已知基线红导致。

## 7. 边界、未覆盖与诚实分类

- **标准已覆盖本轮目标**：IF=1 的合法 STI 不再续影（真实 CPL3/IOPL3，外部 pending 对齐，修复版 PASS / 旧版 FAIL）；STI 0→1 的 ring0 与真实 CPL3/IOPL3 标准影子；MOV SS/POP SS 抑制紧邻 CLI；MOV SS 影子 + STI 0→1 影子的组合只保护各自规定的一条；IF=0 不交付；CPL3/IOPL0 权限负控。
- **仍未改的 legacy 近似**：POPF/POPFD、IRET/IRETD 使 IF 0→1 时额外一条延迟。本轮只保留并复测其既有行为，不宣称 SDM 强制，也未在修 STI 时改动它们。16 位 POPF、IRET 未单独测；无 VM86/VM flag、无 IOPL 变化与 IF 开启组合的专项矩阵。
- G3 外部黄金只在真实 CPL3/IOPL3 做了直接时序；ring0 IF 已为 1 的 STI 未另设独立外部沿对齐用例，但走同一 `S_EXEC/S_TRACE` 路径，本轮 ring0 0→1 影子回归通过。
- 中断源仅真实 PIT ch0→主 8259 IRQ0→向量 `0x20`；未测从片、其他 IRQ/NMI/SMI/调试异常、LSS、任务门、嵌套中断、IF 在 handler 内重开、页故障/分页。本轮 handler 都在下一 PIT tick 前完成 EOI，无 tick 堆叠；未证明 handler 跨 tick 的栈/IRR 行为。
- 测试为裸机保护模式平坦无分页环境，CPL3 轮询用 IOPL3 下 IN/OUT，不是特权隔离安全边界验证。内部层次只读探针作辅证，主证为真实顶层交付/EIP/RAM/UART TX。
- 未做综合、FPGA、时序/面积/功耗；Verilator 5.054 lint PASS 但沿用基线存在的非致命 warning，不是零警告；未修改任何旧验收记录或主树。
- **未验收声明**：新 RTL 仅为本隔离目录候选，尚未冻结；是否合入主树、是否更新 S4a 验收状态由总负责人/root 决定。

## 8. 产物与复现

主要产物（均在 `build\c190_s4a4_sti_fix` 内）：
- 候选工程：`proj\`（唯一改动源码 `rtl\xianli32_core.sv`）；新定向 TB `proj\sim\tb_xianli32_s4a4_if0_enable.sv`、汇编 `proj\sim\tests\s4a4_if0_enable.asm`、构建器 `proj\tools_s4a4\build_image.py`、运行脚本 `proj\scripts\run_s4a4_if0_enable.ps1`、全回归 `proj\scripts\run_regression.ps1`。
- 旧 RTL 负控：`legacy_control\proj\`（只在该副本运行新 TB，预期失败）与 `legacy_control\logs\s4a4_if0_directed.log`。
- 原始日志：`logs\s4a4_if0_directed.log`（修复版完整原始日志）、`logs\fixed_regression_console.log` 与 `logs\fixed_regression_summary.txt`（全回归）、`logs\rtl_diff_core.patch`、`logs\rtl_before_frozen_c5b2.sha256`、`logs\rtl_after_sti_fix.sha256`、`logs\rtl_hash_evidence.txt`。旧冻结 `build\c190_s4a4` 的原始日志/报告仍在原处未改。

复现命令（PowerShell；只写本隔离目录）：
```powershell
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix\make_hashes.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix\proj\scripts\run_s4a4_if0_enable.ps1
# 同一新测试在旧 RTL 上作负控：预期 rc=1，G3 saved EIP got=0x338 exp=0x332
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix\legacy_control\proj\scripts\run_s4a4_if0_enable.ps1
# 全套 lint+回归（较慢）；预期仅两条既有基线红，因此进程 rc=1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix\proj\scripts\run_regression.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a4_sti_fix\summarize_regression.ps1
```
