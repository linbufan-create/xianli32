# S4A5 CALL/RET 短契约隔离实现报告（星璃核 Xianli-32）

状态：**隔离设计自测 PASS，697/697 检查通过；等待总负责人/官方独立验证，不自行宣称阶段验收通过。**
本片只验证 CALL/RET 的 32 位保护模式基线切片，不等于完整 IA-32、S4a/S4b/M4 或 Linux 启动签收。

## 1. 交付与隔离

- 工作副本：`C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\proj`
- 外层证据：`C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\logs`
- 基线：只读已验收快照 `snapshots\xianli32_s4a4_sti_4a977ced3acb`。由本目录 `prep_proj.ps1` 复制并清只读属性后工作。
- **RTL 未改**：`proj\rtl` 16 个 `.sv` 与基线逐文件相同；聚合哈希 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`，等于基线 manifest。没有新 RTL，也没有 RTL diff。
- 仅在隔离副本新增/修改测试脚本；`snapshots`、主树 `rtl/sim/scripts/docs/verification/README` 与旧证据目录未写入。
- 一处继承脚本路径便携化（非 RTL、非语义改动）：`proj\scripts\run_s4a3_ring3_preempt.ps1` 原先硬编码旧 `build\c190_s4a3`，会让旧回归写旧证据；在隔离副本中把 `root` 改为 `Split-Path -Parent $PSScriptRoot`、`outroot` 改为 `Split-Path -Parent $root`。这样旧回归只在本隔离目录构建/写日志。该改动在场外不计作 RTL 变更。
- 降低宿主机占用（仅隔离副本测试脚本，无 RTL/TB/guest 语义改动）：`proj\scripts\run_*.ps1` 中全部 35 处 Verilator `--build-jobs` 统一为 `2`（原先 30 处为 `0`，其中 29 个为继承脚本、另 1 个是新 `run_s4a5_callret.ps1`；另有 5 个继承脚本原为 `8`）。连同路径便携化，共 34 个继承 `run_*.ps1` 在隔离副本内有改动；快照内基线脚本保持原样。`run_regression.ps1` 仍逐个脚本串行执行。
- 新增：`sim\tests\s4a5_callret.asm`、`tools_s4a5\build_image.py`、`sim\tb_xianli32_s4a5_callret.sv`（生成 `sim\s4a5_symbols.svh`）、`scripts\run_s4a5_callret.ps1`、外层 `make_hashes.ps1` 与 `run_s4a5_callret.ps1`。

## 2. 验证方法

- TB **只实例化真实顶层 `xianli32_soc #(.WAKEABLE_HLT(1))`**。时钟、复位、RAM 预装、UART RX、只读层次观测均在 TB；没有 force，没有内部驱动。
- 真实外设路径：PIT ch0 -> 8259 主片 IRQ0 -> 向量 `0x20` -> 核心中断接受。所有中断均来自真实 PIT OUT 上升沿；PIT/PIC 的寄存器读取用于观察 `IRR/ISR`。
- 主证是外部 **UART TX 引脚逐位采样解码**：`rx_bytes=845`、`frame_err=0`、`overrun=0`，全部期望成功行存在；原始日志内含 `UART_DECODED_BEGIN` 到 `UART_DECODED_END` 的逐行输出。
- 内部只读层用于周期佐证与帧检查：14 次 ACK 全部 `vec=0x20`，无其他向量、无 IF0 时 ACK、无错误脉冲；handler 进入时 IF 已被清（`live` 位无 0x200），保存的 EFLAGS 有 IF=1，EOI 后 IRETD 返回。
- 及时性：每个命中用同一采样定义检查 `watch_start < PIT上升沿 < IRR0上升沿 < ACK`，且目标指令退休与 ACK 关系符合场景。`ACK_SUM` 的 `last_tr` 是 ACK 前最近一条退休指令。

### 2.1 最终聚合观测

```text
S4A5_STATE cycles=396999 traces=19966 user_traces=2745 hlt_commits=1 hlt_before_done=0 exc=0 ack=14 vec20=14 other=0 noint=0 badpulse=0 maxrun=1 ack_if0=0
S4A5_POWER sleep_cycles=0 halt_cycles=39 exc_state_cycles=0 intr_state_cycles=1080 pending_if0_cycles=2049 pending_if0_commits=82 pit_rises=14 irr_rises=14
S4A5_RAM irq_count=14 eoi_count=14 got_gp=0 done=1 phase=40 if1_iters=300 if1_irq=0 if1_post=0
UART_DECODED_BEGIN count=845 frame_err=0 overrun=0
PHASE1_BASE_CHECKS_DONE pass=697 fail=0
S4A5_CHECKS_DONE pass=697 fail=0 rx_bytes=845
RESULT PASS
```

`traces=19966` 为真实退休 trace 数，其中 CPL3 用户 trace 2745。全程 39 个 HLT 停机周期来自最终测试停机；`hlt_before_done=0`，所有中断都在最终停机前完成，`sleep_cycles=0`。IF0+pending 累计观测 `2049` 周期、`82` 条退休指令而无 ACK/EOI。

### 2.2 外部 UART TX 解码输出（原始 845 字节）

```text
S4A5_IF1_NOPIT_OK
I0 EIP=000009E8 CS=00000040 EFL=00000246
S4A5_R0_9A_OK
I1 EIP=00000A20 CS=00000040 EFL=00000246
S4A5_R0_CB_OK
I2 EIP=00000A57 CS=00000040 EFL=00000206
S4A5_R0_CA10_OK
I3 EIP=00000A91 CS=00000040 EFL=00000202
S4A5_R0_CA100_OK
I4 EIP=0000042A CS=00000008 EFL=00000202
S4A5_NEG0_OK
I5 EIP=00000952 CS=0000001B EFL=00003202
S4A5_R3_E8_OK
I6 EIP=00000970 CS=0000001B EFL=00003246
S4A5_R3_FFREG_OK
I7 EIP=0000098E CS=0000001B EFL=00003246
S4A5_R3_FFMEM_OK
I8 EIP=000005C6 CS=0000001B EFL=00003246
S4A5_R3_C3_OK
I9 EIP=00000665 CS=0000001B EFL=00003246
S4A5_R3_C210_OK
I10 EIP=0000070E CS=0000001B EFL=00003246
S4A5_R3_C2100_OK
I11 EIP=000007A6 CS=0000001B EFL=00003246
S4A5_PRE_E8_OK
I12 EIP=00000820 CS=0000001B EFL=00003246
S4A5_PRE_C3_OK
I13 EIP=0000092B CS=0000001B EFL=00003202
S4A5_NEG3_OK
S4A5_FINAL_IRQ_EOI 0000000E 0000000E
```

`I<n>` 行由 guest 的中断 handler 从保存帧读取打印；最后一行是 guest 读到的累计 IRQ/EOI 计数（14/14），不是 TB 自报的替代物。

## 3. 14 个中断帧与周期证据

下表取最终定向原始日志的 `REC_SUM`/`ACK_SUM`。`savedEIP`、`efl` 是 handler 保存帧；`live` 是 handler 内实测 EFLAGS。Ring0 的 `ESP/SS/entry/kind=0` 是当前 ring0 栈帧字段；Ring3 的 `ESP/SS` 是保存的用户上下文，`entry=0x3efec, kind=1` 表示经 TSS 内核栈入口，不是用户栈。

| rec | 场景/边界 | CPL | savedEIP | savedCS | saved EFLAGS | live EFLAGS | ESP / SS / entry / kind | PIT->IRR->ACK cycles |
|---:|---|---:|---|---|---|---|---|---|
| r0 | Ring0 far CALL 9A；CALL 退休后、callee 第一条未执行 | 0 | 0x9e8 | 0x40 | 0x246 | 0x046 | 0x37ff8 / 0x10 / 0x37fec / 0 | 39552 -> 39553 -> 39562 |
| r1 | Ring0 far RETF CB；返回后目标 0xa20 未执行 | 0 | 0xa20 | 0x40 | 0x246 | 0x046 | 0x37ff8 / 0x10 / 0x37fec / 0 | 63584 -> 63585 -> 63618 |
| r2 | Ring0 far RETF CA 0010；返回目标 0xa57 未执行 | 0 | 0xa57 | 0x40 | 0x206 | 0x006 | 0x37ff8 / 0x10 / 0x37fec / 0 | 87556 -> 87557 -> 87590 |
| r3 | Ring0 far RETF CA 0100；返回目标 0xa91 未执行 | 0 | 0xa91 | 0x40 | 0x202 | 0x002 | 0x37ff8 / 0x10 / 0x37fec / 0 | 112236 -> 112237 -> 112264 |
| r4 | Ring0 负控 NEG0：IF0+pending 期间 far CALL/RETF 全完成，延后开 IF 后一次交付 | 0 | 0x42a | 0x08 | 0x202 | 0x002 | 0x38000 / 0x10 / 0x37ff4 / 0 | 137148 -> 137149 -> 138047 |
| r5 | 真 CPL3 near CALL E8 rel32；callee 第一条未执行 | 3 | 0x952 | 0x1b | 0x3202 | 0x3002 | 用户 0x2fffc / 0x23；entry 0x3efec / 1 | 161456 -> 161457 -> 161463 |
| r6 | 真 CPL3 CALL FF /2 reg；callee 第一条未执行 | 3 | 0x970 | 0x1b | 0x3246 | 0x3046 | 用户 0x2fffc / 0x23；entry 0x3efec / 1 | 185328 -> 185329 -> 185337 |
| r7 | 真 CPL3 CALL FF /2 mem；callee 第一条未执行 | 3 | 0x98e | 0x1b | 0x3246 | 0x3046 | 用户 0x2fffc / 0x23；entry 0x3efec / 1 | 210232 -> 210233 -> 210246 |
| r8 | 真 CPL3 RET C3；返回目标 0x5c6 未执行 | 3 | 0x5c6 | 0x1b | 0x3246 | 0x3046 | 用户 0x30004 / 0x23；entry 0x3efec / 1 | 235160 -> 235161 -> 235170 |
| r9 | 真 CPL3 RET imm16=0x0010；返回目标 0x665 未执行 | 3 | 0x665 | 0x1b | 0x3246 | 0x3046 | 用户 0x30014 / 0x23；entry 0x3efec / 1 | 259104 -> 259105 -> 259112 |
| r10 | 真 CPL3 RET imm16=0x0100；返回目标 0x70e 未执行 | 3 | 0x70e | 0x1b | 0x3246 | 0x3046 | 用户 0x30104 / 0x23；entry 0x3efec / 1 | 283796 -> 283797 -> 283803 |
| r11 | 指令前边界对照 PRE_E8：warmup MOV 退休后、目标 CALL 0x7a6 尚未开始 | 3 | 0x7a6 | 0x1b | 0x3246 | 0x3046 | 用户 0x30000 / 0x23；entry 0x3efec / 1 | 309096 -> 309097 -> 309103 |
| r12 | 指令前边界对照 PRE_C3：warmup MOV 退休后、目标 RET 0x820 尚未开始 | 3 | 0x820 | 0x1b | 0x3246 | 0x3046 | 用户 0x30000 / 0x23；entry 0x3efec / 1 | 333724 -> 333725 -> 333730 |
| r13 | 真 CPL3 负控 NEG3：IF0+pending 下 CALL/RET/带立即数 RET 完成，延后开 IF 一次交付 | 3 | 0x92b | 0x1b | 0x3202 | 0x3002 | 用户 0x2f000 / 0x23；entry 0x3efec / 1 | 358304 -> 358305 -> 359494 |

每条记录的 `isrpre=0x01, irrpre=0x00 -> isrpost=0x00, irrpost=0x00`（handler 帧快照），并记录 `ds=0x10, es=0x10`；TB 检查同特权 handler 保留/恢复了原 DS/ES。14 次 handler 全部 EOI 后返回；无第 15 次 ACK（未使用槽为 -1）。所有命中 `maxrun=1`、`badpulse=0`、`ack_if0=0`。

## 4. 分族证据与契约判定

### 4.1 Ring0 同环远 CALL/RETF

这是标准 32 位保护模式同特权远调用/远返回的基线子集，不涉及特权级切换或 TSS 栈切换。

- `CALL ptr16:32`（opcode 9A，`o32` 7 字节：offset32+selector16）：callee 观察到 `ESP=old-8=0x37ff8`，`[ESP]=zero-extended offset32`（等于 `r0_9a_after_call`），`[ESP+4]=0x00000008`（旧 CS 选择子零扩展；注意是新入口加载了 callee 的 selector `0x40`，但压栈的是旧 CS selector `0x08`），`[ESP+8]=OLD_TOP` 原值。入口 `CS=0x40`。`r0` 的 IRQ savedEIP=`0x9e8` 正是 callee `0x40:0x9e8` 第一条；CALL 在 cycle 39560 退休，ACK 在 39562，尚未执行 callee 首条。CALL 只完成一次，callee 标记=1，caller-after 标记=1。
- `RETF`（CB）：从远栈帧弹出返回 offset/CS 并回到 caller；`r1` 在 RETF 的 `last_tr=0xa2d@63616` 后于 63618 接受，savedEIP=`0xa20`，指向已切换回的新指令指针且该条尚未执行。TB 检查 call/ret 标记各一次、内层 `ESP=0x37ff8`（带参数区时）、外层 `ESP=0x38000`。
- `RETF imm16`（CA iw）：imm16 **无符号零扩展**加到 ESP。`CA 10 00` -> `ESP=old-8+0x10=0x38000`，返回 offset 正确，savedEIP=`0xa57`；`CA 00 01` -> 加 `0x100` 同样回到 `0x38000`，savedEIP=`0xa91`，caller-after 各一次、callee 标记各一次。
- 描述符仅测 flat base=0、D=1、present、DPL0、非一致可执行代码（GDT selector `0x08`/`0x40` 描述符值检查为 `00CF9A00:0000FFFF`）与 flat ring0 data `0x10`（`00CF9200`）。selector `0x40` 成功加载并按其 offset 0x9e8 取指执行；没有非零 base、D=0、非 flat limit 或一致段测试。没有把可见 `mov ax,cs` 说成完整隐藏缓存审计。

### 4.2 真 CPL3 -> CPL0 IRQ：near CALL/RET 与 TSS 栈

记录 r5-r13 在 handler 快照中 `CPL=3`、savedCS=`0x1b`（RPL3）、savedSS=`0x23`（RPL3），live EFLAGS 含 IOPL=3 且 IF 已由硬件清；handler 通过 TSS 的 ring0 栈 `entry=0x3efec` 进入，DS/ES 保持内核数据 `0x10`，返回用 IRETD 恢复用户 CS/SS/ESP/EFLAGS。这些不是 ring0 stub 模拟的 CPL3。

- Near `CALL rel32`（E8）：watch 目标 `0x48e` 在 161461 退休；ACK 161463 的 savedEIP=`0x952` 指向 callee `r3_e8_callee` 第一条。callee 在 handler 返回后才开始，看到 `[ESP]=返回EIP`、`[ESP+4]=OLD_TOP`，`ESP=old-4=0x2fffc`；callee 与 caller-after 标记各一次。
- Near `CALL r/m32`（FF /2）两种寻址：`FF D0` 寄存器间接 `/2`，watch `0x4f3` 退休后 savedEIP=`0x970`；`FF 15 abs32` 内存间接 `/2`，watch `0x55a` 退休后 savedEIP=`0x98e`。两者 ESP=old-4=0x2fffc、栈 `[ESP]/[ESP+4]` 与 E8 相同，callee/caller-after 各一次；无提前执行 callee 首条。
- Near `RET`（C3）：watch `0x5c5` 在 235168 退休，ACK 235170 savedEIP=`0x5c6` 指向返回点尚未执行的第一条；caller-after 一次，用户 ESP 恢复到调用后位置 `0x30004`，callee 标记一次。
- Near `RET imm16`（C2）：`C2 10 00` 在 `0x662` 于 259110 退休，ACK 259112 savedEIP=`0x665`；`C2 00 01` 在 `0x70b` 于 283801 退休，ACK 283803 savedEIP=`0x70e`。两者立即数按无符号零扩展调整：TB 对 guest 观察的 ESP 与跳过槽逐项断言；跳过区哨兵 `0x13572468`、`0x10101010/0x20202020/0x30303030/0x40404040`、`0x11111111/0x84848484/0xCAFEBABE` 按各 RET 立即数偏移保持原值未被弹出覆盖，返回点标记各一次。
- 原子退休口径：这些命中在 CALL/RET 已完整退休后的下一个架构边界取中断，savedEIP 是已提交的新架构上下文下一条。CALL 压栈的返回地址与 RET 读取的栈槽在 handler 帧快照中完整；未把“中断发生在指令执行中途”当作观察。

### 4.3 `r11/r12`：目标指令**尚未开始**的边界对照

lead 第 (2) 条要求目标前预热消耗旧 outer IRETD/开 IF 阴影。两场景在 armed 后先 `mov edx,[V_SCRATCH]`（warmup `0x7a0` 或 `0x81a`），下一条才是目标 CALL/RET。

- r11：PIT 上升 309096、IRR 309097，发生在 warmup 开始 309090 之后、其退休 309101 之前；ACK 309103，savedEIP=`0x7a6`。读 trace：warmup `last_tr=0x7a0@309101`，目标 CALL watch（w10）此时 `w_start=0`，其开始是 **327735**（handler 返回后），因此 savedEIP 指向未执行的 CALL 第一条，不是漏掉已退休 CALL 的中断。
- r12：PIT 333724、IRR 333725，warmup `0x81a` 开始 333717、退休 333728，ACK 333730，savedEIP=`0x820`；目标 RET watch（w11）`w_start=0`，实际开始 **352336**，晚于 ACK，之后正常返回。两场景均证明交付点严格在目标指令前。

### 4.4 负控（IF0+pending、IF1 无 PIT）

- **IF1 无 PIT**：guest `S4A5_IF1_NOPIT_OK` 前跑 300 次普通循环，`if1_iters=300, if1_irq=0, if1_post=0`，无 ACK、无 EOI。
- **Ring0 NEG0（r4）**：CLI 后置现场，arm 真 PIT 并轮询确认主片 IRR0 已 pending；在 IF0 下完成远 CALL 及 RETF。guest 读出 `irq_count=4, eoi_count=4` 前后均不变、`IRR0 仍=1、ISR0=0`；callee 标记=1、`callee_ESP=0x37ff8`、`[ESP]=r0_neg_after_call`、`[ESP+4]=0x00000008`；返回后 `post=1, ESP=0x38000`。全程没有 handler/EOI/ACK。随后 deferred STI 开 IF，r4 仅交付一次，并正常 EOI+IRETD。
- **Ring3 NEG3（r13）**：真 CPL3 CLI 后 arm 真 PIT 等 IRR0 pending；IF0 下先 near CALL E8 进入 callee，再做 near RET C2 0010 并回负控 continuation。期间 `before_irq=before_eoi=13` 不变，guest 读 IRR0=`1`、ISR0=`0`；callee 一次、call-after 一次、C2 后标记一次、`c2_obs_esp=0x30014`、跳过槽 `0x13572468` 保持、resume 一次。依然零 ACK/EOI。之后开 IF 才出现第 14 次中断 r13，handler 正常 EOI+IRETD；无同一 pending 重复交付。
- **周期预算**：所有 PIT 均重编程为 one-shot 且周期选为使首个上升沿落在目标窗内/前后，每个场景在 EOI 后不再有同年tick叠入 handler；`pit_rises=14, irr_rises=14, ACK=14, EOI=14`，没有掩盖 handler 前叠 tick。`pending_if0_cycles=2049` 与 `pending_if0_commits=82` 是 IF0 下真 pending 的累计证据，包含 NEG0/NEG3 的忙等/调用/返回普通指令，不是 HLT 等待。

## 5. 标准语义 / 实现口径 / 未覆盖边界

| 项目 | 本片结论 | 标准或范围口径 |
|---|---|---|
| 保护模式 same-privilege far CALL 9A / RETF CB/CA iw | PASS：压/弹栈布局、offset/selector、ESP 零扩展立即数、once-only | 标准 32 位同环行为；不覆盖改变特权级的 far CALL/RETF、TSS 远调用/任务门 |
| near CALL E8 / FF /2 reg/mem | PASS：真 CPL3，savedEIP=callee首条、ESP=old-4、栈返回地址正确 | 标准 near CALL；未覆盖 FF /3、16 位/地址大小前缀、跨段非 flat 目标 |
| near RET C3/C2 iw | PASS：真 CPL3，savedEIP=返回点未执行、ESP零扩展立即数 | 标准 near RET；不覆盖 RETF 跨环、16 位操作数前缀 |
| CPL3 -> IRQ -> CPL0 | PASS：TSS 内核栈、保存用户 SS/ESP/CS、DS/ES 保留、IRETD 返回 | 只验 ring0 interrupt gate 经 TSS；未验多个 TSS/新栈缺页/边界故障 |
| 中断帧完整性/once-only | PASS：14/14 向量20、ACK=EOI、帧寄存器现场与 guest UART 一致 | 基线定向；未做正式形式证明/全指令随机压力 |
| 本核 legacy 近似 | 本片未改也未把 IRETD/POPF 的 legacy shadow 当黄金；`r11/r12` 用前置 warmup MOV 消耗旧 outer IRETD/IF-enable 阴影后再取边界，不据此外推近似为标准 | legacy 项沿用 S4a4 披露；CALL/RET 验收不含其修正 |

**未覆盖/不外推**：32 位 protected mode flat D=1 基线段、同环远调用与真 CPL3 near 调用的上述子集；非零 base/D=0/限长/一致段、16 位 CALL/RET、VM86、任务门、特权级 far CALL/RET、异常边沿/错误码、嵌套多中断、MMU/分页下跨页 TSS 栈、Linux ABI 兼容、全部未测。`R3 NEG3` 的 IRETD 后阴影不是本片重新验收黄金。最终停机 HLT 属收尾协议，非等待机制。

## 6. Lint / 旧回归 / 哈希

- 隔离 lint：`logs\lint_isolated_s4a5.log`，Verilator 5.054 `-Wall -Wno-UNUSEDPARAM`（继承 `lint.ps1`）10 个模块组全部执行，**LINT PASS**，无 `%Warning/%Error`。
- 哈希证明：`logs\rtl_hash_evidence.txt`、`logs\rtl_hashes_before.txt`、`logs\rtl_hashes_after.txt`（最终重跑时间为 2026-12-19 12:51:28）；基线/副本聚合均 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`，差异文件 0，`HASH EVIDENCE PASS`。新测试文件哈希及隔离脚本 `--build-jobs 2` 说明见证据内列。
- **旧全量回归最终真实结果（从头完整重跑）**：在**本隔离修改副本**（RTL 与基线逐字节相同）串行执行 `proj\scripts\run_regression.ps1`，2026-12-19 12:51:05 完成；完整未截断原始控制台日志 `logs\old_regression_console.log`（362 行、23894 字节，含 `== REGRESSION SUMMARY ==`），逐脚本摘要 `logs\old_regression_summary.txt`。覆盖 `lint.ps1` + 全部 39 个 `run_*.ps1`（含新 `run_s4a5_callret.ps1`，不含自递归 `run_regression.ps1`），**总计 40 脚本 = 38 PASS + 2 FAIL，非预期失败 0**。两条红正是历史基线红，无新增红、未掩盖：
  - `run_batch4b_s2_selftest.ps1`（rc=1）：`CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`，随后 `BATCH4B S2 SELFTEST FAIL failed=1`。
  - `run_s2v2_cpu_directed.ps1`（rc=1）：`CPU_DIRECTED_SUMMARY checks_passed=51 checks_failed=1 io_count=1 exc_seen=1 pf_count=1`，`CPU_DIRECTED_RESULT FAIL`。
- **构建并行设置**：重跑前只改隔离副本 `proj\scripts\run_*.ps1`，将全部 35 处 `--build-jobs` 调为 `2`（原来 30 处 `0`、5 处 `8`）；`run_regression.ps1` 本身逐脚本串行。运行期间抽查只见一个 `verilator_bin`/`make` 构建链，`cc1plus` 至多 2 个；回归结束后无残留编译/仿真进程。此改动只影响宿主机并行度，不改 RTL、TB 断言或 guest。
- **最终外层复跑**：2026-12-19 12:51:27–12:51:47 执行 `run_s4a5_callret.ps1`（不带 `-WithOldRegression`，重新生哈希、重跑隔离 lint、重建并运行新定向、重新汇总刚完成的旧回归原始日志），退出码 0，`HASH EVIDENCE PASS` / `LINT PASS` / `S4A5_CHECKS_DONE pass=697 fail=0 rx_bytes=845` / `OLD REGRESSION AS EXPECTED` / `S4A5 OUTER RESULT: PASS`。其完整控制台另存 `logs\hash_console.log`。
- 新定向原始日志：`logs\s4a5_callret_directed.log`（最终复跑版本，由 `proj\build\s4a5_callret_run.log` 复制）；调参历史 `logs\s4a5_callret_tuning.log`：仅内部设计阶段调 PIT 周期用，不承担最终 PASS。最终 PASS 来自默认正式运行日志。
- **冻结准备（实现者未冻结）**：已生成 `S4A5_NEW_FILES_SHA256.txt`（新增/隔离修改的测试脚本、报告与关键日志的逐文件 SHA256）与 `S4A5_MANIFEST.json`（基线、16 个 RTL 哈希、新文件列表/哈希、自测与回归真实计数、限制），生成器为 `make_manifest.ps1`。清单 **51 条**：5 个新增 proj 文件（TB、ASM、符号、定向脚本、镜像工具）+ 34 个仅隔离副本修改的继承 `run_*.ps1` + 1 个报告 + 11 个关键日志；报告定稿后再生成清单，新文件聚合值以 `S4A5_MANIFEST.json` 的 `new_files_aggregate_sha256` 为准（报告自身也在清单内，故不回填循环依赖的摘要值）。生成后逐条核对 51 条的 SHA256 与字节数、行数一致，16 个 RTL 行全部 `changed_vs_s4a4=false`，RTL 聚合与快照相同，JSON 可解析；清单路径沿用快照相对路径（`sim/`、`scripts/`、`tools_s4a5/` 在当前外层的 `proj/` 下，报告与 `logs/` 在外层根）。是否收入快照、复制哪些文件与最终冻结由总负责人复核决定。

## 7. 可重跑命令

```powershell
# 外层：哈希 + 隔离 lint + 新真实 SoC 定向 + 汇总已有旧回归原始日志
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\run_s4a5_callret.ps1
# 需要连旧全量一起重跑（较慢，脚本内隔离路径，不写旧证据）：
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\run_s4a5_callret.ps1 -WithOldRegression
# 只重跑新定向 / 只做哈希 / 只跑旧回归：
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\proj\scripts\run_s4a5_callret.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\make_hashes.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\proj\scripts\run_regression.ps1 *> C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\logs\old_regression_console.log
# 旧回归预期退出码 1 仅因两条历史基线红；完整日志应含 REGRESSION FAIL: 2 script(s) failed。
# 报告/日志/定向最终定稿后，重建冻结准备清单：
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a5_callret\make_manifest.ps1
```

结论：S4A5 隔离定向和继承回归证据见上；**这是实现者自测交付，不自行认定阶段验收通过，冻结/官方验证由总负责人处理。**
