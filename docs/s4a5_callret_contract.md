# S4a5 短契约: CALL / RET 边界原子提交

日期: 2026-12-19. 最新状态: **只读候选 `xianli32_s4a5_callret_4a977ced3acb` 已通过官方独立验证, 并经 root 正式阶段验收(仅本片已证范围), 非完整 S4a5/i386/Linux; 主树 RTL 未并入, 冻结包未改.**

## 0. 独立验证与阶段验收结论(优先于下文候选自测记录)

- 官方验证方 `cpu-verify-planner` 使用自写探针/guest/checker, 在独立隔离目录对只读快照重新编译实跑: 605 项检查通过, 0 项失败; 只读完整性审计 17/17; 与 S4a4 的 RTL 零差分. 报告在 `verification/results/` 的 `s4a5_4a977ced_independent_*`, `docs/verification.md` 已记录正式阶段验收备注.
- 独立已证范围: 12 个正例覆盖 E8、FF /2 reg、FF /2 mem32(内部及一例边界)、9A(内部及一例边界)、C3、C2 imm16(小立即数及边界)、CB、CA imm16(小立即数及边界); 全部由真实 PIT ch0 -> 主 8259 IRQ0 -> CPU, handler 写 EOI 后 IRETD 返回. 另有两项无中断负控. 只承诺第 1 节所列 o32 保护模式平坦形态, 不外推其他编码/坏栈/页故障/嵌套/FPGA/Linux.
- 候选证据: 只读包 254 文件, 候选权威清单 `S4A5_MANIFEST.json` SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`; RTL 16 文件与 S4a4 逐字节相同, 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`. 设计方自测 697 检查 0 失败、旧回归 38 PASS + 2 已知历史基线红, 仍是设计侧证据, 由独立 605/0 结论取代其候选状态.
- 后续仍需单项独立验证与新的候选; 本文件第 1 节起保留原契约与自测记录, 供审计时对照. 阶段验收不等于完成整个 S4a5 里程碑, 也不代表已启动真实 Linux.

历史状态(已由上面结论覆盖): 隔离候选 `xianli32_s4a5_callret_4a977ced3acb` 落盘并完成设计方自测与旧回归, 待官方独立验证. 基线为已获 S4a4 阶段验收的只读快照 `snapshots/xianli32_s4a4_sti_4a977ced3acb` (`core=f26d18f7...2976501`, RTL 聚合 `4a977ced...fca9c`); 候选在全新的隔离目录开发, 旧冻结包和主树 RTL 不动, 16 个 RTL 文件与 S4a4 基线逐字节相同 (零改动证据候选). 执行模型继续为用户拍板的串行多周期状态机, 不引入重叠、流水线或性能改造.

## 1. 第一片只承诺当前译码器已有的指令形态

| 组 | 包含的合法 o32 保护模式平坦场景 | 第一片不承诺 |
|---|---|---|
| C1 近调用 | `E8 rel32` (`CALL rel32`) 与 `FF /2` (`CALL r/m32`, 含寄存器与 `[mem32]`) 从真实 CPL3/IOPL3 用户代码调用同环 CPL3 32 位目标; 压入返回地址 `EIP_after_call`, 用户 ESP 减 4, 跳转 callee | 16 位操作数变体, 越环近调用 (不存在), 跨页/坏栈故障 |
| C1 远调用 | `9A ptr16:32` 立即数 `CALL far` 在保护模式 CPL0 同环调用 present 的 DPL0 非一致 32 位代码段 (第一片明确只验 base=0 且 D=1); 先压 32 位零扩展 CS 再压 EIP, ESP 减 8, 更新 CS 选择子/cache 并跳到 offset | `FF /3` 间接远调用 (未实现), 16 位变体, 调用门/任务门, 特权级切换, 一致段 DPL/RPL 完整矩阵; ring3 远调用不作黄金; 非零基址和 D-bit=0 的代码段第一片不承诺 |
| R1 近返回 | `C3` (`RET`, 即 RETN) 与 `C2 iw` (`RET imm16`, o32) 从真实 CPL3/IOPL3 用户代码弹回同环 CPL3 调用者; 弹出 EIP, ESP 加 4, RET imm16 再额外加 imm16 | 16 位操作数变体, 坏栈/页故障 |
| R1 远返回 | `CB` (`RETF`) 与 `CA iw` (`RETF imm16`, o32) 在保护模式 CPL0 同环返回 present 的 DPL0 非一致 32 位代码段; 弹 EIP 与 CS, 按本核既有 `S_DESC` 验证后一起提交 CS/EIP/ESP, ESP 加 8 (+ imm16) | ring3 远返回、特权级切换、16 位变体、验证失败时栈回滚细节完整矩阵 |

以上助记符和编码确实在基线译码器有显式分支 (`E8`, `FF /2`, `9A`, `C3`, `C2`, `CB`, `CA`; 另有 `OP_CALL_FAR`, `OP_RETF` 状态). 第一片只对表中列出的 o32 保护模式平坦场景写标准黄金; 未列形态继续走旧回归或留待后续, 不把旧回归绿当成表中全部通过.

### 1.1 固定栈布局、编码与特权帧

- **近调用 o32**: `E8 rel32` 编码为 `E8 + rel32` (5 字节, 返回地址=下一指令); `FF /2` 编码为 `FF` + ModRM `/2`, o32 下寄存器或 `[mem32]` 均读 32 位目标, 返回地址=指令结束后 EIP. 设调用前用户 `SS:ESP = old_ss:old_esp`, `[old_esp]` 预置旧栈顶哨兵 `OLD_TOP`. 完整退休后用户 `[ESP]=EIP_after_call`, `[ESP+4]=OLD_TOP` (未改写), `ESP=old_esp-4`. `FF /2` 的内存读取不跨页 (第一片不做坏页故障).
- **远调用 o32**: 立即数编码为 `9A + offset32(小端) + selector16(小端)`, 共 7 字节; 返回地址同样是指令结束后 EIP. 目标选择子须是 GDT 中 present、DPL0、非一致、可读可执行且 D=1 的 32 位代码段; 第一片只验 base=0, 不把非零基址或 D=0 默认宽度切换写成已覆盖, 仅验选择子/cache 更新和 offset 跳转. 调用前 `SS:ESP = old_ss:old_esp`, `[old_esp]=OLD_TOP`; 完整退休后 `[ESP]=EIP_after_call`, `[ESP+4]=零扩展到 32 位的 CS 选择子` (高 16 位为 0), `[ESP+8]=OLD_TOP` (原样保留), `ESP=old_esp-8`, `CS=calee_CS` 且 `EIP=callee_offset`. 目标与源 CPL0 同环.
- **近返回 o32**: `C3` 为 1 字节; `C2 iw` 为 3 字节, `iw` 是无符号 16 位立即数 (小端) 并始终按零扩展加到 o32 ESP: 例 `C2 10 00` 加 `0x10`, `C2 00 01` 加 `0x0100`, 不是有符号扩展. `C3` 完整退休后 `EIP=[old_esp]`, `ESP=old_esp+4`; `C2 iw` 后 `ESP=old_esp+4+iw`, 返回目标之后栈槽不被改写, 栈地址/目标不可用第一片不作故障黄金.
- **远返回 o32**: `CB` 为 1 字节, `CA iw` 为 3 字节且 iw 零扩展到 o32. 依次从 `[old_esp]` 取 32 位 EIP, `[old_esp+4]` 取 32 位槽中的低 16 位作 CS 选择子; 目标须为 present DPL0 非一致且 D=1 (第一片 base=0), 经本核既有 `S_DESC` 验证后一起体现为 `CS=返回 CS`, `EIP=返回目标`, `ESP=old_esp+8 (+iw)`. 之前压入的槽 `[old_esp+8]=旧 EIP_after_call` 与 `[old_esp+0x0C]=旧 CS` 原样留在调用者栈顶下方 (仅用于对照, 实际硬件从栈顶顺序弹出). 无效远返回的完整栈回滚/故障细节第一片不写成标准黄金.
- **IRQ 帧分特权**: CPL3 近 CALL/RET 被 IRQ 命中并经 TSS 切到内核栈时, 保存帧包含用户 `SS/ESP`, handler 在 TSS 内核栈; CPL0 远 CALL/RETF 的 IRQ 不发生特权切换, 硬件帧直接压在当时 ring0 栈上, 保存 CS/SS 都是 CPL0 (远 CALL 已退休后保存 CS 是 callee 新 CS), 不压用户 SS/ESP, 也不使用 TSS 切栈. 因此测试对同特权 (CPL0) 与跨特权 (CPL3->0) 分开写 handler 和帧期望; 同特权 handler 必须保留/恢复原 DS/ES, 不能照搬跨特权测试写死 0x23 后直接 iret 回 CPL0.

## 2. 原子提交与可屏蔽 IRQ 时序

1. 仅在串行指令边界接受外部可屏蔽 IRQ. `CALL`/`RET` 执行内部即使真实 PIT 输出下降/上升使主片 IRR0 置位、请求到达核心端口或 `ack` 已到, 不得在压栈/弹栈/描述符检查中途交出部分执行权或发布未完成的中断帧. "原子退休"指体系结构可见性: 允许内部先写高地址 CS 槽再写低地址 EIP 槽, 最后统一表现 ESP/CS/EIP 已更新; 不要求所有寄存器同一拍翻转, 只要求 IRQ 交付/异常帧出现时完整, 不存在半压栈/半弹栈可见状态.
2. **CALL 内部命中**: 允许在指令开始前边界先交付 (此时 saved EIP=该 CALL 起始, CALL 尚未执行, handler 返回后 CALL 执行一次); 若已越过取指/开始边界并在执行中命中, 则必须让 CALL 的全部体系结构效果先退休: 返回地址与 (远调用) CS 完整写入用户栈, ESP 已减少, EIP=callee (远调用含新 CS 缓存和默认宽度), 然后才在 callee 入口边界交付 IRQ. 保存帧 EIP=callee 入口, ESP=调用后已减小值, GPR/段描述符一致; handler 用 TSS 内核栈, 不污染用户栈; 返回后从 callee 执行一次, 不再压第二次.
3. **RET 内部命中**: 同理, 若在 RET 开始前边界交付, saved EIP=RET 指令地址, 返回后 RET 才执行一次; 若在 RET 执行中命中, 必须完成整个弹出/验证/ESP 更新/跳转, 再在返回目标边界交付. 保存帧 EIP=返回目标, ESP=弹栈后 (并加 imm16) 已恢复值, 用户栈顶内容不被破坏; handler 返回后直接执行返回目标一次, 不再弹或错位.
4. 对每一次内部命中, 必须同时满足: 真实 PIT 边沿/IRR0 置位周期严格早于该 CALL/RET 的退休周期; 该指令退休到交付前无下一条用户指令提交; ACK 周期在该退休周期之后 (或同一边界按其既有仲裁), saved EIP 指向尚未执行的下一条; 仅 1 次 ACK/EOI, handler EOI 后 IRETD 回到正确位置; 不存在半压栈、只压 EIP 未压 CS、只弹一半、ESP 与栈内容不一致、同条指令执行两次.
5. 本片不改变正常指令语义和既有 S4a4 的 `STI`/`MOV SS`/`POP SS` 影子及 EF=0 挂起行为; `POPF/POPFD`、`IRET/IRETD` 旧开中断近似仍单列非黄金. 不开中断 (`CLI`) 或屏蔽 PIC 的负控不应有交付, 但 CALL/RET 仍完整退休.
6. **影子与相位隔离**: 进入 ring3 的 outer IRETD 恢复 IF=1 会保护紧邻后一条指令, handler 的 IRETD 恢复 IF=1 也保护返回后一条, 这些是 S4a4 已接受的 legacy 行为. 因此目标 CALL/RET 前先放至少一条预热指令消耗已有开中断影子, 使目标不在别人的影子内; 内部命中交付后 IRETD 返回目标首条可能先于下一次 pending 执行一条, 不能用二次 pending 把它误判成漏交付或重复, 每族用一次性 PIT 或足够长周期隔离单次观测. IF 本来为 1 时 STI 不新开影子 (已由 S4a4 修复).
7. **严格内部命中口径**: 统一要求 `t_instruction_start < t_edge_or_irq_rise < t_retire`, 三个时刻都用同一核心时钟上升沿/采样的明确口径记原始 cycle. 仅"早于退休"不够; 必须排除指令开始前已 pending 或已 ACK、只是没取走的情况. 顶层 SoC 只有时钟/RAM/UART/debug 引脚, 为周期佐证允许测试/验证只读层次采样 PIT OUT、主片 IRR0 或核心请求线 (仅无激励只读), 不 force; 最终验收 PASS 仍由顶层 UART TX 引脚逐位采样 + 退休 trace/状态提交 + EOI 计数与保存帧证明. 若外部不可读, 以只读内部信号佐证并降级措辞, 不谎称来自顶层引脚.

## 3. 最小实跑与验收证据

- 在真实 `xianli32_soc #(.WAKEABLE_HLT(1))` 上用真实 PIT 通道0、主 8259 IRQ0 向量 `0x20`、TSS/ring3 环境实跑; 近 CALL/RET 用真实 CPL3/IOPL3, 远 CALL/RETF 用 CPL0 同环独立 handler; 用新自写定向 guest 与顶层 TB/checker, 通过 UART TX 引脚逐位采样判 PASS, 片上/内部线网只读仅作周期佐证, 不 force、不绕总线/中断控制器.
- 家族覆盖至少: 近 CALL (E8 rel 与 FF /2 间接 r/m 各命中执行内部; r/m 至少寄存器与内存各一形态), 远 CALL 9A, 近 RET C3 与 C2 imm16 (至少覆盖小立即数如 0x0010 与高位字节非零如 0x0100 验证零扩展), 远 RET CB 与 CA imm16; 对每个家族用确定性周期/相位扫描得到至少一例真实 PIT 边沿或主片 IRR0 上升严格发生在该指令开始与退休之间且 ACK/交付在其退休之后 (或如实报告该形态无法命中而改更小可证形态, 不得拿仅边界前后命中冒充内部命中). 同时给出指令前边界交付与无中断负控/对照 (至少含 IF=0 且有 pending 时 CALL/RET 完整退休但零 IRQ/EOI, 以及 IF=1 无 PIT 不凭空交付; 不必铺开整个 CLI/POPF 矩阵), 核对用户 ESP、栈槽哨兵/ORDER、目标 EIP/CS、callee/caller 标记各恰一次、saved 帧 (EIP/CS/EFLAGS/ESP/SS 及特权帧是否压 SS/ESP)、handler 栈、IRQ/ACK/EOI 计数及 UART 行.
- 交付物: 新隔离 `build\c190_s4a5_callret` 工程; 新测试源/脚本/原始日志; 针对基线的 RTL diff (无缺陷可为零, 真缺陷则最小修复并重跑); lint 日志; 全部旧回归原始 rc 与两处已知旧基线红 (`run_batch4b_s2_selftest.ps1`, `run_s2v2_cpu_directed.ps1`) 如实保留; 只读冻结快照 `snapshots/xianli32_s4a5_callret_<前缀>` 加清单与新文件哈希; 设计自测与主代理复跑后交官方独立验证. 若 RTL 零改动, 明确称"零改动证据候选", 不称新 RTL 或独立验收.
- 本片不覆盖: REP 中途抢占与可重启, 缺页/页故障/写保护 (P1/P2/S1 留后续), 16 位操作数变体, `FF /3` 间接远调用, 调用门/任务门/一致段/越环远调用, 嵌套开中断 handler、其他 IRQ/NMI、FPGA 综合上板、真实 C/RTOS/Linux. 文档不把定向通过写成完整 i386/Linux.
