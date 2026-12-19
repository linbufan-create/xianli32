# 星璃核32位x86指令基线静态缺口清单

> **当前发布基线 (D2a 文档统一已完成, 等待 root 整体裁定; 主树 RTL 未提升, 未正式发布; 2026-12-19; 优先于下方全部历史“当前/最新”状态)**: 唯一 canonical 已验收 RTL 是只读 `snapshots/xianli32_s4a5_callret_4a977ced3acb/rtl` 的 16 个文件, 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`, core `f26d18f7...2976501`. 最新已接受软件切片是同一 RTL 上的 D1 真实 C 裸机烟测 (官方 123 PASS / 0 FAIL, root 2026-12-19 14:30 阶段接受, 仅预载/平坦 ring0/固定 C 整数程序; 其 UART 时序边界以 [verification.md](verification.md) v3.16 第 0.13p 节为准, 不签严格恒定 bit/byte 周期). 主树 rtl 仍是旧 final_251c67c5 14 模块基线, D2a 只统一文档, 不改 RTL/冻结快照/官方证据; D2b 只读候选已提交独立复核, 未验收未提升. 权威索引/边界见 [release_baseline.md](release_baseline.md). 下方所有旧快照实测、S1-S4a 增量、批次缺口与早期静态盘点均为历史记录或局部观察; 本清单从来不是完整 i386 证明, S4a4/S4a5/D1 等局部通过也不等于整项退出或新指令已补齐. 任何尚未独立验证/尚未实现的扩展仍按缺口处理.

> **S4a3 历史阶段验收记录(已由更新切片与 D1 覆盖, 只读)**: S4a3 已获独立验证与 root 阶段小片验收(2026-12-19): 仅限此增量, 非完整 S4a/S4b/M4/Linux; 主树 RTL 未并入, 冻结包保持只读。** 验证侧自写顶层 TB/guest/checker 372 项检查全过 0 失败: MAIN 周期 32768 四轮真实 IRQ 用户实际退休 store 进度 `[0,85,174,262]`, MAIN5 五轮 `[29,150,270,391,512]`; 真实 `OUT 0x20` 退休顺序在 IRETD 前; POSTEOI 证明 EOI 后 IRETD 前新到 tick 挂起不丢、返回后 192 拍接管; PENDING 短周期 EOI 后 IRR=1 保留/用户四窗无进展属实时性边界非红; NO_IF/NO_PIT 负控 0 entry/0 EOI 正常结束。root 已正式接受此小片为阶段增量验收。以下为设计侧原始实测与缺口: `snapshots/xianli32_s4a3_ring3_c5b2be1466fe` 共215文件只读, `S4A3_MANIFEST.json` SHA256 `5d1cd528137797a653b2c3b1e1b09b993afd93846107c0bd18dcb8af6627e791`; 16 RTL与已验收S4a2零差异(聚合 `c5b2be1466fe...f2bcae`), 只新增 `sim/tb_xianli32_s4a3_ring3_preempt.sv`、`sim/tests/s4a3_ring3_preempt.asm`、`scripts/run_s4a3_ring3_preempt.ps1`, 新文件清单哈希 `59c1eef78b18ea1579ec6f8094bcf6dfd66ddb937014598db74d41e5d97e3894`; 主树RTL、旧快照未改。设计侧原始实测: 真实SoC PIT ch0 mode2 24576拍->主8259 IRQ0向量0x20在CPL3 IF=1 用户循环真实抢占5次, 292检查全PASS, 5 ACK/EOI/IRETD回用户; 保存EIP 0x240/0x239/0x240/0x233/0x233, EAX 226/285/348/407/471严格递增, 每次窗口299/313/298/321/18条IF1用户trace; 帧CS=0x1B/SS=0x23/EFLAGS=0xA96/用户ESP=0x30000/内核ESP=0x3EFEC/七GPR核对, EOI前后校验和一致、ISR01->00; UART引脚169字节0帧错收齐T1..T5进度及S4A3 RING3 PREEMPT PASS, 最终用户主动INT80签名0x53344133, 总153563拍。lint PASS; 隔离全量38脚本36 PASS+2已知旧基线红(原生rc1未改), 新脚本PASS。边界: 仅CPL3 IF1普通用户循环5条指令边界, 不含非HLT IF0后STI/POPF交付、CALL/RET/REP/页故障/异常节拍、嵌套handler或其他IRQ/NMI、from-other-rings、ring3分页、FPGA/Linux。详见 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第10节。

> **S4a2 历史验收记录(2026-12-19 09:47; 已被后续 S4a3/S4a4/S4a5/D1 覆盖, 非当前最新)**: S4a2 第一增量已获独立验证与 root 阶段验收, 仅限该增量, 非完整 S4a/S4b/M4/Linux; 主树 RTL 与所有冻结快照未改。验证侧 `verify_bundle` 17/17 PASS(202文件), 16 RTL 与已签 S4a1 逐字节同(聚合 `c5b2be1466fe...f2bcae`), 新测试清单哈希 `b76d88ff...3ce28d6`, 自写台仅顶层引脚 A/B1/B2 checker 83/83 PASS, 无新 RTL 功能缺陷; 独立结果 manifest SHA256 `120f519c600179cbfd4f368a31c86f81c676893c29b72e0f6aa2cdd9a60c3b39`。独立观测: A UART 依次收到 1/2/3/4、四段睡眠互不相交总 5512 拍、稳态 tick 间隔 2560 拍、合法 HLT 提交 5(循环 4+最终内核 CLI); B1 唯一精确 #GP、帧/GPR 完整、用户恢复 B1A5、零 HLT 提交/零 sleep ack; B2 唯一 DF handler 交付一次、帧/GPR 正确、用户 HLT 零提交。root 裁定: SoC 顶层无独立 ack 口不临时改 RTL(只读层次仅佐证, 官方以顶层可见 tick/UART/进度为准); legacy halted_o 在 S_EXC 周期拉高不按 HLT 提交且不改旧语义; B2 沿用既有 Batch4A 三级 GP->派生 NP->DF 契约, 不要求两级化或改 #DF 错误码槽, 属本核契约非 x86 精确黄金。下一增量优先 ring3 多拍时钟抢占, 其次非 HLT IF=0 挂起后开 IF 交付恰一次, 再查 CALL/压栈/REP/缺页节拍边界。下方原 S4a2 候选记录中"待独立验证"字样已被本段覆盖, 保留作历史。

> **已获独立验证和 root 阶段小片验收(2026-12-19 11:35): S4a4 IF=0 挂起后由 STI 开 IF 交付 + IF 已1 的 STI 不另起影子; 仅接受本增量, 非完整 S4a/S4b/M4/Linux, 主树 RTL 未并入, 冻结包保持只读。** 官方验证 checker 254/0、完整性 15/0; 用同一 guest/TB 独立差分: 新核 G3 `MOVSS` 后 IF 已为 1 的 `STI` 不再新建影子, 挂起中断在 `IRETD` 前交付, 新核 saved EIP=`0x217` 即 `g3_next`, 返回后恰执行一次; 旧核负控 saved EIP=`0x21d` 即 `g3_resume`, `g3_next` 在交付前已先执行; G1 旧 0->1 影子与 G4 叠加保留, 越权 #GP、NO_IF、NO_PIT 负控成立。root 正式接受只读 `xianli32_s4a4_sti_4a977ced3acb` 为 S4a4 本增量阶段验收, 只限独立已证范围。以下为设计侧原始实测与边界记录, 冻结包未改。 只读 `snapshots/xianli32_s4a4_sti_4a977ced3acb` (235文件全只读0可写), `S4A4_MANIFEST.json` SHA256 `ca0b8a492d78444f29b72c871e7d7d796be39845287b1d81e830c52a51bf9ce0`; 仅 `rtl/xianli32_core.sv` 变, 新 SHA256 `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`, 其它15 RTL同已验收S4a3 `c5b2be1466fe...f2bcae`; 新16文件聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`; 新测试/日志清单 `S4A4_NEW_FILES_SHA256.txt` 18项聚合 `d7974530283bc85ae9e784f12f1ef148bc7894f25eb96e7ae8a9272d2f6c6ba1`; 权威报告 `S4A4_STI_FIX_REPORT.md`。补丁新增 `sti_if_rise_q` 仅记录合法 STI 原已提交 IF=0, 提交边界仅此时授予一指令影子; IF已1的STI不再续影子, 越权STI走异常不置影子。真SoC定向主代理原始日志 `logs/lead_rerun_directed.log`: 352检查0失败, 9真实 PIT0->8259 IRQ0 vector0x20 交付/EOI/ACK, UART 421字节0帧错, 25929提交, ring3 IF0提交6530, sleep_cycles0; G3外部pending对齐真CPL3/IOPL3: PIT mode4沿@474932/IRR0@474933落在MOVSS@474925与IF已1 STI@474940间, STI后无shadow上升, ACK9@474942 saved EIP=0x332且g3_next未执行, IRETD后恰一次, UART I9/EIF_STI_IF1_GOLDEN_OK/PASS; 旧RTL负控红(saved EIP=0x338,g3_next先跑)。保留0->1 STI标准影子、MOVSS/POPSS后CLI保护、G4叠加及CPL3/IOPL0 STI #GP负控; POPF/POPFD与IRET/IRETD legacy近似原样披露不计黄金。旧回归38脚本36 PASS+2已知旧基线红(`run_batch4b_s2_selftest`, `run_s2v2_cpu_directed`), unexpected0; lint沿用基线warning。边界: 仅主片PIT0/IRQ0, G3仅真CPL3/IOPL3外沿, ring0 IF已1未单列, 未做分页/其他IRQ/NMI/FPGA/真实C或Linux。以上候选记录现已被独立验证和 root 阶段接受覆盖, 仅限 S4a4 本增量已证范围, 不外推完整 i386/Linux。下方为已验收S4a3等历史记录。

> **S4a5 已获官方独立验证与 root 正式阶段验收(2026-12-19 13:28): 仅限 o32 保护模式 CALL/RET 族的真实 PIT->8259 中断交付增量, 非完整 S4a5/i386/Linux; 主树 RTL 未并入, 冻结包保持只读。** 只读快照 `snapshots/xianli32_s4a5_callret_4a977ced3acb` (254 文件) 的 RTL 16 文件与 S4a4 逐字节相同, 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`, `core=f26d18f7...2976501`; 候选权威清单 SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`。独立验证侧自写探针/guest/checker 实跑 605 项通过、0 项失败; 只读完整性审计 17/17; 12 个正例覆盖 E8、FF /2 reg、FF /2 mem32(内部及一例边界)、9A(内部及一例边界)、C3、C2 imm16(小立即数及边界)、CB、CA imm16(小立即数及边界), 均由真实 PIT ch0 -> 主 8259 IRQ0 -> CPU, handler 写 EOI 后 IRETD 返回; 另有两项无中断负控. 证据在 `verification/results/s4a5_4a977ced_independent_*`, `docs/verification.md` 已追加正式阶段验收备注。本增量不含 FF /3、16位变体、调用门/任务门、一致段、越环 ring3 远调用、坏栈页故障、REP/PF、嵌套或 FPGA/Linux; 详见 `docs/s4a5_callret_contract.md`。上方 S4a3/S4a2/S4a4 记录均为历史阶段状态, 不代表整个 S4a 或 M4 已退出。

日期: 2026-12-18, 更新 2026-12-19 00:10
核对对象: 旧快照 rtl/xianli32_decoder.sv (SHA256 前缀 d87900b3) 与 rtl/xianli32_dec_pkg.sv; 批次1快照见第8节
性质: 按译码器显式分支和主操作码表逐项静态核对, 不是形式化证明, 也不能替代验证负责人的独立审计与实跑 golden. 本清单不宣称"指令已齐".

> **S4a2 第一增量候选记录(2026-12-19, 设计侧自测通过并冻结只读 bundle, 待独立验证; 非完整 S4a)**: 只读 `snapshots/xianli32_s4a2_soc_c5b2be1466fe` (202文件, `S4A2_MANIFEST.json`)。RTL 16个文件与已获第一阶段验收的 `c5b2be1466fe` 逐字节一致(聚合哈希仍 `c5b2be1466fe...f2bcae`), 本次仅新增4个测试源(`sim/tb_xianli32_s4a2_wake.sv`, `sim/tests/s4a2_wake_soc.asm`, `sim/tb_xianli32_s4a2_priv.sv`, `sim/tests/s4a2_priv.asm`; 新测试源清单 SHA256 `b76d88fffc3654d6156e28af76513066ad6f41baa02658ef723bbd07c3ce28d6`)与报告/原始日志; 主树 rtl 未并入, 旧只读快照未动。设计自测: (A) 真实SoC顶层 `#WAKEABLE_HLT(1)` PIT ch0 mode2->主8259 IRQ0向量0x20->真睡眠->单拍应答/处理/EOI/IRETD->再次HLT共4次真实tick/交付/独立睡眠, 86检查PASS, UART `S4A-WAKE PASS`, ack间隔3072拍; (B1) CPL3 HLT精确`#GP(13,0)` saved EIP=HLT起始、TSS切栈、七GPR/CS/SS/ESP/EFLAGS正确、handler改saved EIP到HLT后并IRETD恢复、无sleep/ack/HLT提交, 51检查PASS; (B2) IDT[13] not-present按本核既有Batch4A契约呈`#GP`->派生`#NP(11,0x6a)`->`#DF(8,0)`三条异常接受, saved EIP均HLT起始, 有效IDT[8]交付DF handler一次, 无用户后续/无sleep/ack/HLT提交, 最终handler自行CLI;HLT进唯一S_HALT, 55检查PASS。重要口径: SoC顶层无int_ack_o, ack/状态证据用已有只读内部线网层次观察(无force/不直连core/不绕开PIC/PIT); legacy `halted_o`在S_EXC接受拍也为高(B1 1拍, B2 3拍), 不是HLT提交或终态停机; B2为三级而非两级, 若验收强制两级或halted恒0需root裁定, 本候选未改RTL。旧回归35/37, 两红为已知过期原始台, 适配台PASS。未完成: 用户态多拍时钟抢占、非HLT关中断挂起后开中断交付一次、CALL/压栈/REP/页故障节拍边界、PIT模式3/从片/其他IRQ/NMI、实模式可唤醒HLT、SoC顶层新增ack口、生产顶层默认1、FPGA综合/真实Linux。详见 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第9节; 待官方独立验证与root裁定。

> **S4a 第一小片记录(2026-12-19 09:12 更新: 已独立验证并通过 root 阶段验收, 仅保护模式CPL0核心可唤醒HLT标准正例6/6范围, 非完整 S4a)**: 只读候选 `snapshots/xianli32_s4a_core_c5b2be1466fe` (聚合哈希 `c5b2be1466fe...f2bcae`, `core=20ae960e624146f2...639c4c`, `soc=6241383d227444f8...b0511ec`) 永久只读不改。新增 `WAKEABLE_HLT` 默认 0 兼容参数; 显式 1 时保护模式 CPL0 IF=1 的 HLT 真睡眠可被外部 IRQ 唤醒, IF=0 仍 parked, CPL3 仍走旧精确 `#GP(0)`; 设计自测 6 ack/5367 周期 PASS, 有效旧回归 35/37, 两项红为基线同存的过期原始台。独立验证侧隔离重编并自写探针, 标准正例 6/6 PASS, 旧参数关闭对照 PASS, 未发现新真 RTL 缺陷; 三条旧影子仅实现特定观察, 不计标准通过; 详见 `verification/README.md` v3.10 与 `docs/verification.md` v3.10。**未并入主树**; 真实 SoC PIT0/PIC/EOI 多 tick 完整链路、用户态 CPL3 HLT 异常与重定向定向、多 tick 用户态抢占、非 HLT IF=0 后开中断交付、CALL/REP/页故障边界均未完成, 生产顶层默认仍 0, real-mode 可唤醒 HLT 未实现(仍 parked), 明确不属于本小片、不计通过。下一步在新隔离目录逐片推进并分别冻结、独立验收。本页下文为各阶段历史状态, 涉及 ring3/MMU/TLB 的当时结论以各自阶段文档与官方验证为准; 不代表完整 IA-32 或 Linux 可启动。

## 1. 目标边界

- v1目标: 32位IA-32, 实模式启动 -> 保护模式ring0/ring3 -> 分页, 单核串行多周期.
- 外部运行前提: 无x87/MMX/SSE/SSE2/SSE3+, 无PAE/NX, 无64位模式, 无APIC依赖, 中断经8259A兼容路径; 内核与用户态须用不依赖浮点/SIMD的配置构建, CPUID不得宣称缺失特性.
- 外设与启动镜像按 docs/architecture.md 和 docs/milestones.md.

## 2. 已有显式实现(仍需独立核验语义)

- 单字节主表: 00-3D算术逻辑全形态; 40-5F inc/dec/push/pop reg; 68-6B push imm/imul; 70-7F Jcc; 80-83 ALU r/m,imm; 84-87 test/xchg; 88-8F mov/lea/pop r/m; 90-99 nop/xchg/cbw/cdq; 9A far call; 9C-9F pushf/popf/sahf/lahf; A0-A3 moffs mov; A4-AF string movs/cmps/stos/lods/scas(含常见REP); B0-BF mov imm; C0-C1 shift imm; C2-C3 ret; C6-C7 mov r/m,imm; CA-CF retf/int3/int/into/iret; D0-D3 shift; E4-E7/EC-EF in/out imm/dx; E8-EB call/jmp rel; F4 hlt; F5 cmc; F6-F7 grp3(test/not/neg/mul/imul/div/idiv); F8-FD flags; FE grp4 inc/dec; FF /0,/1 inc/dec, /6 push r/m.
- 两字节0F表: 01 /2 LGDT,/3 LIDT,/4 SMSW,/6 LMSW; 20/22 MOV CR(仅CR0, 缺CR2/CR3/CR4, 字段与宽度语义待核); 80-8F Jcc; 90-9F SETcc; A3/AB/B3/BB/BA BT/BTS/BTR/BTC及BTx imm; A4/A5/AC/AD SHLD/SHRD; AF IMUL; B6/B7/BE/BF MOVZX/MOVSX; BC/BD BSF/BSR; C8-CF BSWAP.
- 前缀: 66/67/段前缀/REP/REPNE; F0当前任何位置均拒绝.
- 说明: 只有显式分支列表不等于所有保留位/长度/前缀组合/权限检查已正确, 需golden定向覆盖.

## 3. 缺口表

优先级含义: P0直接阻断现代编译器产物或最小Linux/用户态启动; P1保护模式或i386基线完整性; P2后置兼容/非常见; P3拟明确不支持或仅调试用.

| 优先级 | 操作码/族 | 当前 | 用途与判断 |
|---|---|---|---|
| P0 | 0F A2 CPUID | 缺失, 默认#UD | Linux很早执行CPUID探测特性; 必须实现并返回一致功能位(不宣称FPU/SSE/PAE) |
| P0 | F0 LOCK前缀 | 全部#UD | 内核原子/spinlock/位指令用; 单核也须接受合法内存目的如lock add/or/and/xor/inc/dec/not/neg/xchg/bts/btr/btc/xadd/cmpxchg; 同时拒绝非法组合 |
| P0 | FF /2 CALL r/m, FF /4 JMP r/m | 批次1已实现(见第8节) | 函数指针, 间接调用, switch跳转表 |
| P0 | 0F B0/B1 CMPXCHG, 0F C0/C1 XADD | 缺失 | 内核原子原语常用(GCC原子内建) |
| P0 | 0F 40-4F CMOVcc | 批次1已实现(见第8节) | i686 GCC常见条件移动, 内核也使用 |
| P0 | 0F 1F /0 多字节NOP | 批次1已实现(见第8节) | 现代汇编器对齐填充, 误报#UD会阻断工具链产物 |
| P0 | C9 LEAVE | 批次1已实现(见第8节) | GCC -O0/-fno-omit-frame-pointer常见尾声 |
| P0 | 0F A0/A1 PUSH/POP FS, 0F A8/A9 PUSH/POP GS | 缺失 | 用户态TLS, 内核percpu与栈保护 |
| P0 | 0F 00 /3 LTR(及/1 STR) | 缺失 | ring3/任务切换前必须成功加载TR, 否则#TS |
| P0 | 0F 01 /7 INVLPG | 缺失 | 分页后TLB失效, Linux flush_tlb路径 |
| P0 | 0F 01 /0 SGDT, /1 SIDT | 缺失 | 内核启动保存/恢复GDT等 |
| P1 | 0F 00 /0 SLDT,/2 LLDT,/4 VERR,/5 VERW; 0F 02 LAR, 0F 03 LSL | 缺失 | 选择子/描述符/LDT检查, i386系统基线 |
| P1 | 0F 06 CLTS | 缺失 | 任务切换状态位清理, 普通启动按路径需要 |
| P0/P1 | 0F 20/22 MOV CR2/CR3/CR4 | 仅支持CR0 | 分页需要写CR3/CR2, 保护模式扩展需CR4; 当前非CR0一律#UD |
| P1 | 0F 21/23 MOV DR | 缺失 | 调试寄存器; 普通启动非必需, ptrace/kgdb需要 |
| P1 | 0F 30 WRMSR, 0F 32 RDMSR | 缺失 | Linux按CPUID特性探测MTRR/APIC/PAT等; 需明确模拟范围, 未支持MSR返#GP |
| P1 | 0F 31 RDTSC | 缺失 | 时间戳/校准; 不宣称TSC时内核应走PIT, 属可选配合特性 |
| P1 | 0F 34/35 SYSENTER/SYSEXIT | 缺失 | 快速系统调用; 不宣称SEP时内核走int80, 可后置 |
| P1 | 0F C7 /1 CMPXCHG8B m64 | 缺失 | i686 64位原子操作, 部分内核路径用, 单核UP可能绕开 |
| P1 | 60 PUSHA / 61 POPA | 批次1已实现(见第8节) | i386基线; 实模式BIOS/旧汇编会用, 现代GCC少用 |
| P1 | C8 ENTER | 批次1已实现(见第8节) | i386基线; GCC常规默认少发, 嵌套语言/alloca等会用 |
| P1 | E0/E1/E2 LOOPcc, E3 JECXZ | 批次1已实现(见第8节) | i386基线; 手写汇编/启动/延时循环 |
| P1 | D7 XLAT | 批次1已实现(见第8节) | i386基线; 查表/固件常用 |
| P1 | 0F B2 LSS, /B4 LFS, /B5 LGS | 缺失 | 系统/远指针装载, 内核上下文切换可能用LSS/LFS |
| P1 | 6C-6F INS/OUTS | 缺失 | 端口字符串I/O; 无块设备最小启动非必需, 驱动可能用 |
| P2 | C4 LES, C5 LDS | 缺失 | 386远指针装载, 现代代码极少 |
| P2 | 0F 08 INVD, 0F 09 WBINVD | 缺失 | 缓存控制; 正常启动非必需, 关机/重启路径可能用 |
| P2 | 0F 33 RDPMC | 缺失 | 性能计数器; 可不宣称PDCM或返#GP |
| P2 | 0F AE内存屏障/CLFLUSH等 | 缺失 | 属SSE/SSE2代周边; v1不宣称SSE, 后续驱动可能需要 |
| P2 | 0F B8 POPCNT | 缺失 | SSE4/新代, 不属i386基线 |
| P2 | 27 DAA, 2F DAS, 37 AAA, 3F AAS | 缺失 | BCD旧指令, 现代编译器不生成 |
| P2 | 62 BOUND, 63 ARPL | 缺失 | 旧式越界检查/选择子调整, Linux不用 |
| P2 | D4 AAM, D5 AAD | 缺失 | 旧十进制调整, 编译器不生成 |
| P3 | D6 SALC | 缺失 | 未文档化, 故意不支持 |
| P3 | F1 INT1/ICEBP | 缺失 | 调试用, 可后置 |
| P3 | 9B WAIT | 缺失/无x87支持 | 无x87可考虑NOP, 最小启动非必需 |
| 故意不支持 | D8-DF x87 FPU | 无 | v1边界无FPU; 内核/用户态须软浮点构建, 不得宣称FPU |
| 故意不支持 | 0F 10-17,28-2F,50-7F,AE等MMX/SSE/SSE2+族 | 无 | v1边界无SIMD; CPUID不宣称; 内核遇#UD可用替代路径 |
| 故意不支持 | PAE/NX/64位模式 | 无 | 用户已定v1边界 |

## 4. 需要独立审计的已实现语义

1) 前缀合法性: F0与哪些opcode/目的形态组合合法; 重复/冲突前缀; 66/67组合的截断和wrap; 段覆盖; 保留位. 
2) 标志位: PUSHF/POPF/PUSHF/POPFD的16/32位压栈宽度, ESP变化, 可写掩码与特权级; CLI/STI; 中断返回后标志恢复.
3) 控制寄存器: MOV CR的合法寄存器集合, CR0/CR4位掩码, CR3分页/非分页语义, CR2只读/写语义.
4) 描述符/表: LGDT/LIDT基址与限长, SMSW/LMSW, 高地址内存压栈顺序, 远调用/远跳/IRET权限拒绝时的故障/陷阱分类.
5) 原子与位操作: LOCK目的存储器次数与串行提交, 位测试只写CF/bits, 位移计数的掩码/零计数保留标志.
6) 边界: 16位与32位地址/操作数宽, 未对齐与跨页访问导致#PF/#GP时的精确EIP与错误码, 异常优先级.

## 5. 建议实作批次

- 批次A(P0常规整数): FF /2,/4; C9; 0F1F; 0F40-4F; 0F B0/B1; 0F C0/C1. 先不混入LOCK/CPUID语义, 独立定向自测.
- 批次B(P0锁与段寄存器): 合法F0形态处理; 0F A0/A1/A8/A9.
- 批次C(P0系统/启动): CPUID特性契约; 0F00 LTR/STR等; 0F01 SGDT/SIDT/INVLPG; 其余0F02/03等.
- 批次D(P1): RDMSR/WRMSR及CPUID配合; CMPXCHG8B; PUSHA/POPA/ENTER/LOOP/JECXZ/XLAT/LSS/LFS/LGS/INS/OUTS等.
- 每批: 实跑lint+定向自测+已有回归, 向验证侧交付被测RTL哈希与自测清单; 最终仍需root/验证负责人独立复跑, 不自行宣布M2退出或"指令无遗漏".

## 6. 对Linux启动的含义

Linux无需SSE/PAE/NX也能在32位非PAE软浮点配置下运行, 但前提是内核与用户态确实按该配置构建, 且CPUID不宣称缺失扩展. 普通发行版内核或动态glibc可能默认假设i686/PSE等特性, 需用实跑日志确认. 截至本清单编写时, M6尚未实现; 星璃核当前只到M1/M2纵切片和验证侧独立用例阶段.

## 7. 验证侧独立审计补充(2026-12-18)

cpu-verify-planner 对同一快照做了独立静态和独立期望覆盖审计, 报告在 verification/isa/opcode_gap_audit.md, 原始数据在 verification/isa/opcode_coverage_d879.json (由验证侧维护, RTL负责人不改其目录). 独立审计确认了本清单的高优先缺口, 并补充:

- 0F 40-4F CMOVcc 全组缺失(包括独立汇编器探针覆盖的40-47), 不只是部分条件码.
- MOV CR只支持CR0, 不支持CR2/CR3/CR4.
- 已有显式分支并不等于已被独立期望执行覆盖: 审计指出不少主表与0F位置没有顶层独立期望用例证明, 例如段压栈出栈、部分ALU反向/立即形态、XCHG、MOV r/m,sreg、POP r/m、SAHF/LAHF、C0立即移位、CMC、多数近Jcc、部分BSWAP寄存器、以及若干8/16位宽度和ModRM内存形态. 因此不能把已有通过数当完整覆盖率或"无遗漏"证明.
- 待定向核对的宽度疑点(尚未证实为缺陷): SMSW目前固定按16位宽度处理; 8C/8E固定宽度16. 需按SDM和核心写回确认32位寄存器目的的高半如何处理、SMSW的宽度/66形态是否合法, 并增加定向用例.

## 8. 批次1交付与宽度核对(2026-12-19)

- 批次1已落地并有负责人实跑证据, 仍等待验证侧独立期望重跑: 0F 40-4F CMOVcc; FF /2 CALL r/m, FF /4 JMP r/m; C9 LEAVE; C8 ENTER(含嵌套层级与0层分配, 32位寄存器模式); 60/61 PUSHA/POPA; E0-E2 LOOPcc与E3 JECXZ; 0F 1F /0 多字节NOP; D7 XLAT. 定向自测 scripts/run_batch1_selftest.ps1: 708条提交, 最终EAX=600d0001, 0异常, 日志 build/c190_batch1/run9_lahf.log; 自测副本回归11/11 PASS, 日志 build/c190_batch1/regress_core1.log.
- 当前RTL完整清单 build/c190_batch1/SNAPSHOT.sha256, 合并摘要 fa69af97709640351191ac4d4208a9bb2b17991aabba4eb58b68e63873a47444; rtl/xianli32_core.sv SHA256 8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499. 该快照之后未包含批次2, 本清单剩余项不因回归全绿而消失.
- 在批次1/hotfix1时点, LOCK前缀与保护模式系统指令(第3批)尚未实现, 当时按#UD处理; 该状态已被第9节的最终合并快照取代. 即使合并后, 本核仍是32位x86子集, 不是完整i386, 也不能宣称Linux可用.

### 8.1 SMSW 与 MOV Sreg 的宽度结论(供独立定向参考)

- SMSW (0F 01 /4): 16位目的寄存器或内存只承载CR0[15:0]; 32位通用寄存器目的只定义低16位, Intel SDM明确高16位未定义(UNDEFINED). 因此"低16位=CR0[15:0], 高16位清零"或保留高16位都属于允许行为. 独立golden不应把未定义高半当通用规范去否掉另一种实现; 若要测本核自选契约, 见8.2节. 内存目的恒写2字节, 与是否带66前缀无关. 注意: 8.1节初版曾称当时RTL固定WIDTH_16已清零高16, 这与实跑不符(当时只部分赋值低16, 高16保留旧值); hotfix1已改为显式零扩展. 66前缀形态需单独核对长度与不产生#UD.
- MOV Sreg, r/m16 (8E): 源恒按16位读取, 与66无关; 仅加载低16位选择子. 当前RTL固定WIDTH_16, 对现代Intel 32位实现是合理契约, 但实模式/保护模式特权与合法段检查仍需独立用例; 不允许CS加载和无效段寄存器组仍应#UD.
- MOV r/m16, Sreg (8C): 内存目的恒写2字节; 32位通用寄存器目的在Pentium Pro及之后Intel实现清零高16位(早期32位CPU历史上可能保留或未定义). 本核目标采用"寄存器目的零扩展至32位"的现代明确契约. 初版RTL用WIDTH_16只写低16位而保留高16位, 与8.1节初版声称的"一致"不符, 属实现缺陷(独立审计D1); hotfix1已修正为32位GPR目的零扩, 16位r16目的仍只写低16位并保留高半; 66前缀、FS/GS选择子源、高值选择子与相邻内存哨兵应覆盖.
- CMPXCHG8B (0F C7 /1): 目的必须为m64, 通常配LOCK; 寄存器/ModRM.reg非1形态为#UD. 比较失败时写回原值在架构上不可观察; 单核串行核无需模拟总线锁定写周期, 只承诺不可被同核中断打断的串行提交. 成功时仅ZF置1且其余状态标志不变; 失败时ZF清0, EDX:EAX被内存64位替换, ECX:EBX不变. 跨双字访问的异常精确性由本核串行逐步访问模型决定, 验证需单独标注是否覆盖半提交故障边界.

### 8.2 独立宽度审计后的 hotfix1(2026-12-19 00:45)

- 验证侧对批次1冻结归档 8be022b7 的34个独立探针发现31 PASS / 3 FAIL, 连同静态核对定位以下真实缺陷; 主分支RTL暂不覆盖, 修复在只读验证快照 [xianli32_hotfix1_3222f173](C:/Tools/x86_cpu_from_scratch/snapshots/xianli32_hotfix1_3222f173/CONTRACT.md) 中, 清单SHA256 3222f1735247d9ee5e551d2be79d9eed5579f454af822f8ac0d2bbc4b342cc22. 该快照仍属于批次1范围加修复, 不代表批次2/3已合入.
- D1(8C寄存器目的): 32位GPR目的改为零扩展写入全32位, 16位r16目的仍只写低16位; 内存目的仍16位. 16/32位操作数、GPR高半非零、ES/CS/SS/DS/FS/GS、相邻内存哨兵均纳入定向 selftest.
- D2(SMSW 32位GPR目的): 本核现在明确选择零扩展CR0[15:0]到32位; 这是自选契约, 不是SDM对高半的强制规定. 8.1节先前"已清零"的表述已按实情更正.
- O1(MOV SS): 可写数据段(含present可写expand-down)接受; present但不可写、DPL/RPL不匹配等报#GP(selector & ~3); 仅前置条件合法但不present时报#SS(selector & ~3); 失败时SS与隐藏cache不变.
- O2(LMSW): 源bit1/2/3分别写MP/EM/TS, ET固定读1, PE只能置1不能清; CR0[31:16]保持. 例: CR0=0x60000010时LMSW 0x000D得0x6000001D.
- D3(段装载错误码): S_DESC路径错误码清选择子RPL低两位(保留TI, EXT=IDT=0), 如MOV DS,AX源0x0013压0x0010; MOV SS,AX在CPL0下0x0023因RPL!=CPL得#GP(0x0020); 真正RPL0不present的#SS(0x0020)由O1(b)覆盖. 软件INT的0x802约定是独立路径, 未改.
- 证据: hotfix定向 `RESULT PASS: EAX=5a5a1234 traces=394 exceptions=6 last_eip=00001575`; 私有副本全套回归 `REGRESSION_SUMMARY failed=0 total=11`(lint, smoke, core smoke169, M2 slice300, batch1 selftest676, illegal moffs, far flags2045/29异常, muldiv438336向量, protected1135/17异常, UART16550, ext_irq). 日志与冻结清单见快照目录. 回归全绿只说明该范围通过, 未实现项和后续批次仍照第7节处理.

## 9. 最终合并快照: 批次2与批次3已实装(2026-12-19 01:20)

- 合并基准为 hotfix1 `3222f173` + 批次2 `d7c6d418` 功能 + 批次3 `d8bdadd9` 包功能; 冲突只在枚举并集和注释, 合并后隔离回归 23/23 脚本 PASS. **只读完整快照**: [xianli32_final_251c67c5](../snapshots/xianli32_final_251c67c5/SNAPSHOT_INFO.txt) (14 个 `rtl/xianli32_*.sv` + `SHA256SUMS` + sim/scripts/logs). 清单聚合 SHA256 = `251c67c52f5c9aa715da43dc4e82397f772af92247d53b9482d73a69bf809e6b`; `core=cfb82008edc647626466af700cdd06bc5a39908f8de5af377ce71b32d19c7ef5`, `decoder=847135719043c6594959b7bc2c3e9c180641b44d4899494804d9498f044e5f2c`, `dec_pkg=bd0dd4b4424a85463bf82e0ebf70cf746520a84e82e410489fb4f5c93c5ab2ac`. 主树 `rtl/` 已同步并逐文件核对. 以下为负责人合并后自测证据; 最终快照独立复跑结果待验证侧返回, 不把自测当独立结论.

### 9.1 批次2实装契约

- **CPUID (0F A2)**: 固定32位, 实/保护模式可执行, 忽略66/F2/F3; 总是覆盖EAX, EBX, ECX, EDX全部32位, 不改其它寄存器/标志/内存; 非序列化. 叶0: `EAX=1`, EBX/EDX/ECX拼出厂商串 `Xianli32RTL ` (`EBX=0x6E616958`, `EDX=0x3233696C`, `ECX=0x204C5452`). 非0叶统一: `EAX=0x00000611`, EBX=0, ECX=0, `EDX=0x00008100`, 仅宣告 CMOV(bit15)与CX8(bit8), 不宣告FPU/TSC/MSR/SEP/PGE/SSE/PAE/PSE等扩展. 无真实扩展叶枚举.
- **F0 LOCK**: 单核串行只做合法性白名单检查, 无非总线锁效果; 白名单为内存目的形态 `ADD/ADC/SUB/SBB/AND/OR/XOR`(不含CMP), `NOT/NEG/INC/DEC`, `XCHG r/m,r`, `BTS/BTR/BTC r/m,r`(仅寄存器源), `XADD/CMPXCHG/CMPXCHG8B`; 其余F0形态统一 `#UD` 且无副作用(如F0 90、F0 CMP、移位、BT imm、寄存器目的、字符串等).
- **XADD/CMPXCHG**: `0F C0/C1 XADD` 旧目的送源、和送目的, 按加法写算术标志; `0F B0/B1 CMPXCHG` 按AL/AX/EAX比较, 相等则目的=源且ZF=1, 不等则累加器=目的、目的不写且ZF=0, 其余算术标志按比较结果更新; 支持reg/mem目的, LOCK仅内存目的. `0F C7 /1 CMPXCHG8B` 仅接受内存m64: 读小端64位与EDX:EAX比较, 相等写ECX:EBX并ZF=1, 不等加载EDX:EAX并ZF=0; 不改其它标志/GPR. **已知限制**: 无对齐检查; 相等路径先确认/读取再分双字写, 若高双字写故障, 低双字可能已经写且ZF不更新, 不保证精确回滚, 不可声称该边界精确异常.
- **FS/GS与远指针装载**: `0F A0/A1/A8/A9` 为PUSH/POP FS/GS, 按opw压弹(默认32, 66为16); POP走保护模式段装载检查并在失败时保持原段. `0F B2/B4/B5` 为LSS/LFS/LGS, 仅内存形式, mod=11或LSS目的ESP且opw32为#UD; 成功同时提交寄存器与段缓存, 故障时保持目标不变.
- **XLAT与串I/O**: D7 XLAT沿用已有支持; `6C/6D/6E/6F` 为INS/OUTS, 固定DX端口, 仅内存目的/源, 按ES/DS与(E)SI/(E)DI及67/opw定宽; REP/REPNE按(E)CX计数(本核仅CMPS/SCAS做条件重复, INS/OUTS无条件计数), 每次1字节/字/双字I/O握手, 外设仅字节端口有效.
- **批次2实跑**: `run_batch2_selftest`: 805提交, `EAX=600d0002`, io_writes=20 io_reads=18; `run_batch2_neg`: 5554提交, `EAX=600db002`, exceptions=66, io_handshakes=0. 两份均在合并后重新通过.

### 9.2 批次3实装契约

- **0F 00组** (ModRM必填, 源固定16位; 实模式大多#UD, 保护模式检查): SLDT/STR(/0,/1)寄存器形式只写低16保留高16, 内存写2字节, 实模式可用; LLDT(/2)保护模式有效, null成功清空隐藏LDTR, GDT选择子校验system LDT(2)类型与present, 成功写隐藏LDTR缓存; LTR(/3)保护模式有效, null `#GP(0)`, 校验可用TSS16/32(type1/9)与present, 成功后回写GDT busy位并提交隐藏TR缓存, 不清旧TSS busy, 无硬件任务切换; VERR/VERW(/4,/5)仅改ZF, 读GDT或隐藏LDT缓存查present/特权/可读或可写, 失败只清ZF不异常; /6,/7为#UD. 选择子故障错误码按 `sel & ~3` 规范化(D3).
- **0F 01扩展**: SGDT/SIDT(/0,/1)只接受内存, 写6字节(16位limit+base, o16时base写低24并零扩; 保护模式检查EA与EA+2可写, 错按段给#SS(0)/#GP(0)); LGDT/LIDT/SMSW/LMSW沿用并合并D2/O2; INVLPG(/7)只接受内存, 实模式#UD, 保护模式做当前段1字节读翻译检查后为架构no-op(无TLB/分页, 不产生真实失效).
- **LAR/LSL (0F 02/03)**: 实模式#UD; 源r/m16, 目的r16/r32按opw但结果总是完整32位写回(16位结果高半清零); 失败目的完全不变只清ZF; null/无效选择子/越界同样只清ZF. LAR系统类型白名单{1,2,3,4,5,9,B,C}, LSL系统白名单{1,2,3,9,B}, 非系统描述符类型不限; G=1时限长 `(limit20<<12)|0xFFF`, G=0为limit20; LAR32结果按 `{8'h00, high[23:16], high[15:8], 8'h00}` 组装.
- **MOV CR (0F 20/22)**: 仅mod=11固定32位; CR0按既有规则(源bit31为1则#GP(0), 写掩码 `{1'b0,src[30:29],23'd0,src[5:0]}`); CR2纯32位存储复位0(无页错误); CR3写时bit11:5非0则#GP(0), 否则存 `src & 0xFFFFF018`(仅存值,无分页/TLB); CR4仅bit6 MCE与bit3 DE可写(掩码0x48), 写其它位#GP(0), 复位0; CR1/5-7为#UD.
- **MOV DR (0F 21/23)与CLTS**: 仅mod=11固定32位; DR0-3复位0纯存储, DR6复位0xFFFF0FF0, DR7复位0x00000400, 不做调试事件/地址断点; DR4/5在CR4.DE=0时#UD, DE=1时读写分别别名DR6/DR7; `0F 06 CLTS` 清CR0.TS(bit3), 实模式可执行.
- **时间戳与MSR**: RDTSC(0F 31)为真实可综合64位自由运行计数器, 每非复位时钟沿+1(包括等待/停机), 输出EDX:EAX, 复位0, 实模式可用非特权且不受TSD门控; 非retired、非序列化; CPUID不宣告TSC位. RDMSR/WRMSR(0F30/32)仅在 `CR0.PE=1 && ECX=0x10` 时读写该64位计数器, 其它MSR或实模式一律`#GP(0)`有错误码; WRMSR可重载TSC, 严格单调只在两次写之间成立.
- **当前特权模型边界**: 只建模CPL0, 没有CPL状态寄存器/ring3切换; 新指令的ring0要求是结构性满足, 没有CPL>0的#GP路径测试. LDT隐藏缓存只被新系统指令读取, 常规段装载/远转移仍只查GDT. 无分页/TLB/#PF/真实CR3切换, 无硬件任务切换/SYSENTER/SYSEXIT/CR8/EFER/NX/MTRR/性能计数器/APM. 这些仍是向M3/M4/M6推进的核心缺口, 不是已完成项.

### 9.3 合并后证据与剩余缺口

- 最终合并实跑汇总 [full_regression.log](../build/final_251c67c5/full_regression.log): `REGRESSION PASS`, 23/23脚本通过. 覆盖 lint; M1 smoke 169条/EAX600d600d; M2切片300条/EAX5a5a1234; batch1 708条/EAX600d0001; hotfix1定向394提交6异常; batch2正负向; batch3 73个保护模式异常/9个实模式阶段/6456提交/signature 600d3b03; protected 1135提交/17异常; far_flags 2045提交/29异常; ext_irq 917 traces/10749 cycles; moffs; muldiv 438336向量0错; UART自测0错; PIC/PIT各240检查0错; SoC smoke/UART(bootrom 413 traces/3686 cycles)/IRQ(31项)/UART均PASS. 全部是自检或有向测试, 非形式化穷举, 也非Linux启动或FPGA时序/综合证据.
- 仍缺或仅部分实现(不得因23/23而忽略): ring3/CPL、TSS/任务切换、完整跨特权门与用户栈切换、分页/TLB/CR2页错误/真正INVLPG/CR3切换、#PF精确异常、实模式IVT中断/NMI/可唤醒HLT; CMPXCHG8B部分写故障精确性；部分旧i386指令(DAA/DAS/AAA/AAS/AAM/AAD/SALC/BOUND/ARPL等)和高级扩展; 真实TLB/cache、DRAM控制器、C/RTOS、真实Linux启动、FPGA综合上板.

## 10. 批次4A候选与4B计划(2026-12-19 03:15 时点记录; 最新状态见第11节)

- **4A状态**: 本审计第9节"只建模CPL0/无分页"描述的是主树封版 `251c67c5`。后续负责人自测与CMPXCHG8B原子修复合并候选在只读快照 `snapshots/xianli32_b4a_cmp8_19e7b351` (聚合 `19e7b351...`; core `ffeb6daf...427da6`), 不是主树RTL。该候选增加最小CPL0/3、TSS `ss0/esp0`、软件门、32位IRETD内外层切栈、CLI/STI/POPF特权规则、IF阴影等; 独立验证仍在进行, 对账项(派生故障trace、错误码优先级、门目标窄化)不得当作最终通过。主树旧结论不因此自动失效, 也不得把候选自测写成独立验收。
- **4A已知相对完整IA-32的过严**: 候选软件门只接受目标 `selector.RPL==目标DPL==新CPL` 的 `(0,0)/(3,3)` 非一致可读DB=1的32位GDT代码段; 完整手册INT/INT3/INTO不检查门目标selector的RPL, 所以合法DPL0目标写RPL1/2/3、或CPL3到DPL3目标写RPL0/1/2时本核报 `#GP(target&~3)`, 是真实的窄化拒绝。外层IRETD只支持CPL0到RPL=DPL=3非一致可读目标; 一致段/CPL1-2外层/LDT目标/16位或只执行目标未实现。`IRETD`对非一致目标要求RPL=DPL来自手册, 非过严。逐组合判定矩阵、最小案例与Linux常用选择子(内核0x08/0x10、用户0x1B/0x23/TSS栈RPL=DPL)评估见 [batch4a_target_checks_matrix.md](batch4a_target_checks_matrix.md)。lead已裁决本阶段选方案R: 不改RTL或按完整SDM成功判旧golden, 将窄化正式作为4A设备契约并对验证披露; 不称完整i386。候选内 `README_CANDIDATE.md`/`CONTRACT_ADDENDUM.md` 是只读快照一部分, 以其原文及验证修订为准。
- **4A阶段仍缺(相对主树旧缺口更新)**: 仍无真实分页/MMU/TLB/#PF; INVLPG仍为翻译检查后no-op, CR3仅存值, CR2仅存值; 无硬件任务切换/调用门/一致段/16位门/SYSENTER/I-O位图/ring1-2/ring3外部异步抢占; 外层IRETD不自动重验DS/ES/FS/GS; 独立验证最终结论未返回前不宣称4A整项通过。
- **4B仅为书面计划 v2(尚未实作/尚未冻结4B RTL)**: [batch4b_plan.md](batch4b_plan.md) 定义CR0.PG/WP、CR2/CR3与真实CR3刷新、非PAE两级4KB页表、保留位与权限、#PF错误码(含I/RSVD位)与CR2、TLB/INVLPG、自修改代码、精确回滚、事务式A/D更新、S4可唤醒HLT/ring3时钟抢占及验收矩阵。按评审修订落实: (1) CR0合法位图`0xE001_003F`, 违规位或`new.PG&&!new.PE`或`old.PG&&!new.PE`为#GP(0)状态不变, CD/NW/ET可自由写0/1但仅存位, 不允许同一MOV CR0同时清PG与PE; (2) S3b A/D采用事务式pending: 取指行(含跨16B第二行)与指令/单次REP迭代所有实际访问的A/D意向先收集按物理项去重, 全部预检成功后才统一物理RMW并置缓存D; 任一#PF全部丢弃, 条件不成立不置D; metadata写总线err按#MC允许此前已成功落盘的A/D保留但零后续架构提交; (3) INVLPG失效所有匹配目标VPN的TLB条目/可保守全刷, 不翻译目标页、不因目标未映射#PF/改CR2; (4) S1严格walker-only+A/D不回写, 仅CR0.PG/WP/CR3/CR2真实生效, 禁止预做TLB/半成缓存, 先交全路径清单与S1定向; S2逐条补多写/条件写/串操作/栈/交付路径证据。全路径模板与种子见 [batch4b_translation_inventory.md](batch4b_translation_inventory.md)(当前为v0种子, 不是完成版)。
- **4B设备限制/相对完整手册差异(明示)**: PDE.PS(bit7,本核CR4.PSE=0)与PTE.PAT(bit7,本核无PAT)判RSVD=1优先权限是星璃核的选择, 不是所有x86配置通用; 本核不宣告PSE/PAE/PGE/PAT, 对应CR4位写#GP(0), 验证oracle按本核物理页格式。PG=1时`CMPXCHG8B m64`要求8字节对齐且低12位!=0xFF8; 对齐但跨4KB页(`addr[11:0]==0xFF8`)在本核按设备契约`#GP(0)`且零总线/零提交, 这是对完整i386跨页locked原子能力的显式偏离, 不是i386允许的通用结果; PG=0保持4A对齐#GP与单次size=3原子写。未来Linux/库若执行跨页locked cmpxchg8b会受影响, 需扩展总线事务; 本阶段不声称支持。S4异常/中断交付与IRETD外层切栈的页故障不承诺通用精确恢复(5.4节), 仅常见present内核布局。验证、冻结报告与后续快照README须原样保留这些限制。

## 11. 最新状态: S1修复版官方通过, S2候选因分页首请求缺陷暂停签核, S2-v2与S3a在隔离修复/实现中(2026-12-19 05:56 +08:00)

以下时间点状态取代上文旧结论; 第9/10节保留为历史交付记录, 主树 `rtl/` 仍未并入4A/4B正式版。

- **S1整项状态**: 批次4A候选、CMPXCHG8B原子修复与S1 gapfix(文档/例外修订版)已由官方独立验收通过; S1修复版只读快照及官方日志为准, 其组件状态/哈希见 lead 归档与官方说明(细节以冻结快照INFO/清单及独立报告为准, 不在本文重复会变动的长哈希)。旧只读 final_251c 与更早快照仅作历史证据, 不合入/不覆盖。
- **S2候选 official-candidate 6ea72c32: 暂停签核, 有真实P0**: 候选自测725项通过, 但官方只读动态探针复现mmu首请求缺陷。`xianli32_mmu.sv`的`M_IDLE`先非阻塞赋`pg_q<=cr0_pg_i/byp_q<=ld_bypass_i`, 随即调用`start_walk_f(wla)`; task读到的仍是旧寄存器值, 导致CR0.PG刚置1后的首个取指/数据请求错用bypass=0直通, 或bypass后紧接普通请求错用bypass=1。官方案例: reset(0)后PG置1首取指VA00401000应经页表PA00020000得BEEF0001, 实际取PA00401000得DEAD0001且无#PF; bypass首读后普通首读同VA应返回CAFEBABE, 实际直通取DEADBEEF且ld_err=0。证据在 verification/prep/batch4b/s2/p0_probe/README.md 与 verification/results/s2_candidate_6ea72c32_p0_mmu_repro.log(sha256 fac0e8b9...), 官方归档 verification/prep/batch4b/s2/official_candidate/README.md。旧725自测多靠恒等映射/覆盖不足而漏检, 不能把725绿当S2安全或完整i386/Linux。旧候选只读保留, 不签核, 不得修改其目录清单。
- **S2-v2修复(进行中, 未冻结)**: 负责人已委派云端隔离副本 `build/c190_s2v2_work` 做最小修复: 在进入请求当拍以输入(非旧寄存器)决定直通/走表; 彻底审计所有使用pg_q/byp_q当拍读写次序(不只一处), 新增强制非恒等页表首请求、bypass后普通/普通后bypass交替、首请求权限/缺页/保留位故障定向, 并对照旧RTL应红; 全部S2旧回归重跑、修自包含脚本3环境红、解释725漏检、原始日志归档, 交回后由负责人亲审diff/复跑再冻结新只读快照并交官方独立重验。未看到新只读快照/官方通过前, S2仍是不签核。
- **S3a-1 TLB基础(隔离草案, 未冻结)**: 负责人已委派云端 `build/c190_batch4b_s3a_work` 从S2只读候选复制, 不改主树/冻结候选。目标16项全相联TLB(验收下限8)、同VPN去重更新、轮转替换、命中按当前CPL/CR0.WP重算权限、walker候选在提交边界装项/失败尝试与异常入口零新项、CR3合法写(含同值)全刷、INVLPG选择性失效(含取指行)等; 该副本同样识别并修复了上述mmu旧值根因(以incoming cr0_pg_i/ld_bypass_i决定M_TLB或直通, M_TLB_FILL abort清pending, CR0/CR3 flush下一指令前生效等), 正在做单元/集成/旧回归定向。S3a基于修复版但状态明确为“S2-v2未签核 + S3a草案”, 待官方复验, 不称整项M3通过。
- **精确异常语义调研已归档并修订文档**: 只读调研报告归档 [research/2026-12-19_exception_cr2_multiwrite.md](research/2026-12-19_exception_cr2_multiwrite.md), 修订后的契约边界 [exception_semantics_deviations.md](exception_semantics_deviations.md) 与 [batch4b_s3a_plan.md](batch4b_s3a_plan.md) 第9-10节。要点: (1) 多写栈指令(`ENTER`/`PUSHA`/`PUSHAD`等)故障时本核事务回滚是自选契约; LKML 2006-05 msg1392只强二手转述i386 ENTER大分配路径撤销ESP改动, 嵌套中途未核清; PUSHA/PUSHAD部分提交真实硅片语义未核清, 不称已复刻; Linux明确支持用户态ENTER/PUSHA且uaccess异常表fixup利用REP剩余计数, 不称Linux不用或影响小, 用户态普通PUSH/CALL跨页栈增长/COW是后续实测重点。(2) 跨页写#PF的CR2记首个失败对齐单元/故障页基址得到KVM commit c7e75a3d与Xen-devel 2017-10等强二手机制支持, 更可能兼容Linux按CR2修页; SDM一般定义未逐字节规定, 不称Intel明文逐位保证; 撤回早期B1改报操作数起点提案, 保留现RTL不改CR2, 页内精确到第二页基址为本核自选契约, 不列为确认缺陷/起点golden。(3) 调研只读手册/源码/邮件/提交, 未做真机/Linux/本核实测; 后续跨页store到NP/RO/权限/保留位、栈增长/COW单PUSH/CALL、ENTER中途故障、PUSHA回滚披露、REP/uaccess故障注入列验证清单备后续, 不阻塞S2重验或S3a小片。
- **边界提醒**: 以上所有通过均是有限自测/独立定向, 不代表完整i386兼容、真实Linux启动或FPGA时序/综合通过; A/D硬件更新、S4中断可唤醒/页故障交付限制及未覆盖指令仍待后续批次。
- **S3a-1旧隔离草案已隔离作废(2026-12-19 06:05更新)**: `build/c190_batch4b_s3a_work` 的开发者发生越界清理共享进程事件(详见 [incident_2026-12-19_process_cleanup.md](incident_2026-12-19_process_cleanup.md)), 已被硬停止; 该目录及其中的TLB原型/中间自测日志只作审查物证, **不可信、未完成、不合入**。官方p0原始/归档证据经官方核对完整且哈希未变。S2-v2在独立目录继续优先; S3a-1将在S2-v2收尾后由全新实现者在全新隔离目录从修复基线重建, 并执行书面进程清理规则。

## 12. S2-v2首请求修复获官方受限签核; S3a重建已放行(2026-12-19 06:46 +08:00更新)

本节取代第11节中“S2-v2进行中/未冻结”的旧时点表述; 第11节其余历史记录保留。**主树 `rtl/` 未并入4A/4B, 旧S2候选与旧S3a草案均不签核。**

- **S2-v2获官方独立复验受限签核(root已审接受)**: 只读快照 `snapshots/xianli32_s2_v2_930ea9af` (68文件, 顶层 `SHA256SUMS.txt` SHA256 `930ea9af6a42a3bcec1b5800ebaaf4c3f122a394162978444c668e68455769bd3`)。唯一RTL变更为 `rtl/xianli32_mmu.sv`, 新哈希 `85c4d9fad9badf79625b0be87ad0e99291a1a2caf9491b560f048b5f2213a059`; 其余14份RTL哈希同旧S2候选。官方核验快照哈希67/67一致且仅mmu差异; 官方独立新写非恒等探针新RTL **33/33 PASS**, 同探针旧RTL **26/33 FAIL**; 冻结包设计侧MMU定向223/223、CPU级定向52/52被记录; 官方补测其**旧独立矩阵**在新隔离候选副本重跑 **73/73全绿**(M1 12, M2 37, PM 14, IRQ 10)。**签核范围严格限于本快照对分页首请求stale翻译P0的修复(S2 walk-only范围)**, 不等于完整4B/Linux签核; **设计侧31脚本全量回归与旧725项全套仅设计侧自报, 官方未全量重跑**, 不写成官方复核。根因、修复、设计/官方证据索引详见 [s2v2_result.md](s2v2_result.md)。该只读快照不再改动, 后续若发现真回归须立即报root并仅在全新隔离目录返工。
- **首次26绿5红对照**: 隔离全量首次sweep 26 PASS/5 FAIL。5红中 `lint.ps1`、`run_batch2_lint.ps1` 与嵌套的 `run_batch1_regression.ps1` 均因删除读取后残留 `byp_q` 声明/赋值触发未用信号告警, 删除残留后lint与batch1 11/11通过; `run_batch2_selftest.ps1`、`run_batch2_neg.ps1` 因硬编码旧相对路径 `build/c190_batch2/*.hex`, 仅修隔离副本脚本产物路径为包内自包含后通过, 未改断言/测试程序。原始红日志完整保存在候选 `evidence/logs/red_first_sweep/`; 最终全量回归31脚本PASS/0 FAIL, 原始日志在 `evidence/logs/final_regression/`。新增直接MMU定向新RTL 223 PASS/0 FAIL、旧RTL对照103 PASS/120 FAIL; CPU级定向新RTL 52 PASS/0 FAIL、旧RTL对照20 PASS/32 FAIL; S2旧自测725 CHECK PASS保持。负责人已在全新 `build/c190_s2v2_lead_check` 重跑直接MMU定向并亲读diff, 证据日志在快照 `evidence/` 与 `docs/s2v2_result.md` 记录路径。
- **S3a-1重建已放行(06:42)**: 旧 `build/c190_batch4b_s3a_work` 草案继续隔离作废不合入。新云端实现者 `s3a1-rebuild-implementer` 已收到负责人放行通知, 仅在全新 `build/c190_s3a1_rebuild_work` 从经审S2-v2只读基线重建, 不得读取/复制不可信旧s3a1代码, 不碰verification/旧物证/共享进程, 清理只限自有JobObject或核对后确切PID; 先实现真实基础TLB与评审Q1-Q4、保留旧RTL失败对照, 官方独立验收前只称“基于S2-v2基线的S3a草案”。官方旧独立矩阵补测进展透明记档。
- **边界**: 以上均不表示完整i386兼容、TLB已实装、真实Linux启动或FPGA时序/综合通过; S3a-1 TLB、S3b A/D、S4可唤醒HLT/时钟抢占与真实内核启动仍是后续工作。

## 13. S3a-1基础TLB重建草案 `dc5aeadb`: root裁定draft阶段验收(2026-12-19 08:25 +08:00更新)

- **root正式裁定(现行口径)**: **root裁定draft阶段验收(不等同完整S3a/4B/Linux, 不转正为无缺陷最终硅片)**。root亲核官方最终汇总、适配审计、manifest与锚点哈希后, 接受只读草案 `snapshots/xianli32_s3a1_draft_dc5aeadb` 的 **draft阶段验收/阶段签核**, 范围严格限于冻结包已列假设与向量, 无未解释RTL功能红。原冻结快照、`DRAFT_NOTICE.md`与原测试一字节不改; 本节冻结时点的“待官方验收”记录随后由官方独立复验与本裁定更新, 不预先改写原始证据。
- **锚点与清单口径**: 顶层 `SHA256SUMS.txt` SHA256 `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`(275文件, 274清单项); `verification/results/s3a1_draft_dc5aeadb_frozen_regression_sweep_summary.txt` SHA256 `826dd5c4ad814a953e1bdd3260755dc0a42fd2de2ccbe3ed2d9ce627b2000883`; `verification/results/s3a1_draft_dc5aeadb_adaptation_diff_audit.txt` SHA256 `6f4a189b152d5fd30a9cfd1a1c77f5a6bfeea72acd59ce5bfc630786ea6ded40`; `verification/results/s3a1_draft_dc5aeadb_independent_manifest.txt` 清单含80条SHA256文件项(不是216条); 头部说明行随刷新变化, 最终行数与清单自身SHA以当前文件现算/验证侧发布为准。汇总内自述“非签核”是验证侧谨慎口径, root已亲核并作阶段裁定。
- **必须并列的官方实跑事实(不把旧红混算为绿)**: (1) 官方隔离重编实跑冻结原包全部36脚本 = **34 PASS + 2 预期旧架构红**: `run_batch4b_s2_selftest.ps1` 旧guest无刷新 `OBS_SIG bad0f00d`; `run_s2v2_cpu_directed.ps1` 为51/52, 唯一失败 `PTE读次数>=3`。二者是旧无缓存假设与真实TLB协议不一致, 不是无法解释的RTL缺陷, **不计入绿**, 原始红日志保留。(2) 官方实跑**适配版725/725 PASS、兼容版56/56 PASS**; 故意漏刷负控仍红(`bad0f00d`), 适配diff仅新增20行刷新/只读TLB观测/计数关系, 原功能断言未删。(3) 官方自有旧矩阵73/73、MMU/TLB探针75/75、core级TLB集成32/32、替换/优先级96/96、SoC/外设131/131全过; 设计冻结入口由官方重编实跑 TLB单元1647 + MMU定向1141 + CPU级46 + S2适配725 + S2v2兼容56 零失败, 其中自测真值仍属设计方。(4) **明确未覆盖**: 非形式化证明; 替换/同拍/异常路径非穷举; ASID/PCID/PAE/4MiB大页/A-D/ring3页保护/可唤醒HLT/DMA一致性/真实Linux/FPGA综合未完成; CR2跨页和多写回滚仍为已披露契约限制。
- **性质与路径**: 全新实现者从受限签核的S2-v2基线从零重建, 未使用不可信旧s3a1代码。只读草案快照 `snapshots/xianli32_s3a1_draft_dc5aeadb` (275文件, 8.05MB; 顶层`SHA256SUMS.txt` SHA256 `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`, 清单274项逐文件校验0 mismatch)。冻结时为设计自测草案, 现由root按上述范围裁定draft阶段验收; 名称仍为draft, **不是final/无缺陷硅片, 不是完整S3a/4B/Linux或FPGA签核**。不打包12.7GB可重生obj重产物; `DRAFT_NOTICE.md`保持冻结时原字节, 实现者原报告/清单保持原字节。
- **RTL变更**: 新增`xianli32_tlb.sv`(16项全相联组合查找, 同VPN原地更新否则轮转替换, flush_all>invlpg>fill, 选择性INVLPG); `xianli32_mmu.sv`接入M_TLB查找/命中权限重检/单pending候选/commit_ok_c提交沿装项; `xianli32_core.sv`接入TLB填充、CR3合法写含同值全刷、CR0 PG/PE变化全刷并清取指行、INVLPG选择性失效并清取指行; `xianli32_soc.sv`仅接观测信号。新tlb sha256 `31c175769ba27f5cef584d434243533ac1cee27730e22b22d2678c6a09c632c5`, mmu `4fb3704ddb534c0ba95d203e7d77fe3e5428d6aaff7979e8b513662d8d07ef56`, core `f51e40eb3413bf81bb7400c21a1da0c50b3e407d7bfa0228e5a6dbd21767201e`, soc `cd4d51af9e381fcc0cc9e14f02efcb116428e1c17e96b38b9f80e5f5247fde08`; 其余12份逐字节同S2-v2基线。
- **设计自报证据(均非官方验收)**: TLB单元1647检查PASS; S3a-1 MMU定向1141检查PASS; S3a-1 CPU级46检查PASS(命中不重走、陈旧命中、INVLPG/CR3同值/PG切后重走、WP/CPL权限重检、故障尝试不装项、取指陈旧); 旧S2-v2 MMU原TB223 PASS; 新旧核心lint 0警告。负责人从只读快照复制到全新`build/c190_s3a1_lead_check2`亲跑TLB单元1647、新CPU级46/0、适配S2 725均PASS, 仍记设计侧复核。原始日志在快照`logs_s3a1/`与`build_logs/`。
- **重建中抓到并修的真实缺陷**: 初版在commit脉冲即装TLB项, 若指令末笔缓冲写最终返回总线错误(err=1)仍残留表项。修复为`commit_ok_c && tlb_commit_i && tlb_pend_valid_q`才装项, `commit_ok_c`只在真正成功提交沿成立; MMU定向M4覆盖。已请官方独立构造“末笔写仍err=1”负控复核, 不拿设计自测替代。
- **2条旧红属预期缓存协议差异, 不掩盖**: 最终36脚本=34 PASS+2 FAIL(整体exit 1如实保留)。(1)`run_batch4b_s2_selftest.ps1`原TB/原asm在新RTL红(bad0f00d): 逐地址时间线证实PG=1下handler改VA00412000对应PTE权限0x35005->0x35007而INVLPG=0, TLB继续命中旧rw=0项并按CPL3重检报#PF, 属预期陈旧; 旧基线RTL原TB PASS725; 适配版只加4处INVLPG/CR3刷新共20行, 原725 CHECK全保留并PASS(sig5a5a1234), 故意漏刷负控仍红。(2)`run_s2v2_cpu_directed.ps1`原TB唯一失败`pte80_reads>=3`实际1次walk+6次hit; 适配版仅改该计数断言为TLB计数关系56/0 PASS(`pte_reads=1 fills=1 lookups=7 hits=6 misses=1`), 其余51断言未动。官方已按TLB协议独立复验适配版725/725、兼容版56/56与漏刷负控仍红(见本节裁定条目与docs/verification.md); 旧无TLB断言不要求在新RTL上变绿, 也不计为绿。
- **未实现/边界**: 无ASID/PCID、4MiB PSE TLB项、PAE、硬件A/D更新、global页不随CR3刷; 仅保留最近一次成功walk的单个pending, 跨页probe只装最后一页; 未做综合/时序/FPGA/Linux启动验证。官方已独立验证末笔总线错不装项、命中权限重检与显式失效后重walk等列明向量并有核心级/替换探针证据; 未穷举、非形式化。后续若发现真回归立即报root, 只在全新隔离目录处理, 不改已冻结只读草案快照。本节通过不等于完整S3a或4B; 下一阶段工作须经root另行批准后才能动RTL。
