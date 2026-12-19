# 星璃核 Xianli-32 里程碑与验收

> **当前发布基线索引 (D2a 文档统一已完成, 等待 root 整体裁定; 主树 RTL 未提升, 未正式发布; 2026-12-19)**: 唯一 canonical 已验收 RTL 为只读 S4a5 快照的 16 个文件 (聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`); 最新已接受软件切片为同 RTL 上 D1 真实 C 裸机烟测功能切片. 本页后续条目是各阶段历史验收记录, 完整范围/未完成项/主树与 D2b 状态见 [release_baseline.md](release_baseline.md); D2b 仅为隔离只读候选, 已提交独立复核, 尚未验收/未提升. 任何阶段接受均不等于整项 M2-M6 退出或 Linux/FPGA 完成.

> **D1 真实 C 裸机烟测已获官方独立验证与 root 正式阶段验收(2026-12-19): 仅限预载豁免的真实编译 C 功能切片, 不签完整 M5/v0.1 boot gate/UART 严格恒定周期/i386/Linux/FPGA.** 基线为只读 `snapshots/xianli32_s4a5_callret_4a977ced3acb` 的隔离副本, 16 个 RTL 与已签 S4a5 逐字节一致、无新增 RTL; 真实 Zig 0.17.1/Clang 22.1.8 编译的 freestanding 32 位整数 `demo.c` + 最小启动/平台桩形成 3140 B 扁平镜像(sha256 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`), 经仿真预载在平坦 ring0、IF=0 运行, 不是 ROM/冷启动证明. 官方验证侧独立重编、独立手写内存/寄存器模型、自写只认顶层引脚的探针: 123 PASS / 0 FAIL(`SUMMARY d1_independent pass=123 fail=0 total=123`); 两次 RTL 运行均从顶层 16550 TX 引脚解回完整 413 字节/23 行, 末行 `XIANLI32 C DEMO PASS`, `CHECKSUM=095C788E`, 与宿主机 C/Python 参考一致; 独立变量一字节 mutant 得 `FF364494` 且仅预期行变, 两次 trace 确定一致, 覆盖 14/14 C 函数入口及实际编译器循环/分支/调用. 设计报告 `build/c190_demo_c_smoke_cloud/D1_C_DEMO_REPORT.md`; 官方记录见 [verification.md](verification.md) v3.16 第 0.13o 节及 [verification/README.md](../verification/README.md). **边界**: 仅一个固定 C 小程序, 不签通用 C/完整 ABI/libc/64 位除法等 helper、无完整 CRT/用户态/RTOS/内核/Linux; 仅 RTL 仿真非 FPGA. **UART 独立时序审查 v3.16(第 0.13p 节, 证据 `verification/results/uart_timing_d1_independent_manifest.json`, SHA256 `e79494c1...4870452`)**: 实测 6760 条 0 异常(限 8N1、本组配置、FIFO 预填两字节, 仅观察两帧); 令 `T=16D`, 第一帧 start 低宽 `T-r`, 相位实测覆盖 `r=0..D-1`, 最坏缩短 `D-1` clocks(小于 1/16 位宽); div=12 首帧 start 为 181..192, 最坏短 11 clocks, 不是“至多 12 clocks”; 两帧内全部 16 个数据位宽精确 `T`, 第一帧 stop 高间隙 `T+1`, 第二帧 start 在 `D>=2` 为 `T-1`、`D=1` 为 `T`, 首 start 到第二 start 为 `10T-r+1`. 理想同频中心参考模型逐位全 PASS, 第一帧最坏裕量 `7D+1`(D=12 为 85/192=44.27%), 第二帧 `8D-1`; 故是真实位格偏差与接收裕量风险, 非本测量误码, 也不是严格满 `16D` 起始位. D1 固定流量观察保留: div=12 时 baseline 两遍各 412 个间隔均 1920 clocks, mutant 两遍首间隔 1912(短 8)、其后各 411 个为 1920, 数据/framing 无错且确定; 仅该流量/相位切片, 不外推所有连续字节恒 1920. root 已接受不做严格恒定 bit/byte 周期保证, 记为已知低优先技术债, 不为此改冻结 RTL. 详见 [d1_c_smoke_contract.md](d1_c_smoke_contract.md) 第 0 节与 [独立审查报告](../verification/prep/d1_c_smoke/official_candidate/independent_probe/uart_timing_audit/REPORT.md).

> **S4a5 已获官方独立验证与 root 正式阶段验收(2026-12-19 13:28): 仅限 o32 保护模式 CALL/RET 族的真实 PIT->8259 中断交付增量, 非完整 S4a5/i386/Linux; 主树 RTL 未并入, 冻结包保持只读。** 只读快照 `snapshots/xianli32_s4a5_callret_4a977ced3acb` (254 文件) 的 16 个 RTL 文件与 S4a4 逐字节相同, 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`; 候选权威清单 SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`。官方验证侧自写探针/guest/checker 实跑 605 PASS / 0 FAIL, 只读审计 17/17, RTL 零差分; 12 正例覆盖 E8、FF /2 reg、FF /2 mem32(内部与一例边界)、9A(内部与一例边界)、C3、C2 imm16(小立即数及边界)、CB、CA imm16(小立即数及边界), 全部由真实 PIT ch0 -> 主 8259 IRQ0 -> CPU, handler 写 EOI 后 IRETD 返回; 另有两负控无中断负控。结论只针对第 1 节所列 o32 平坦形态, 不含 FF /3、16位变体、调用门/任务门、一致段、越环 ring3 远调用、坏栈页故障、REP/PF、嵌套或 FPGA/Linux; 详见 [s4a5_callret_contract.md](s4a5_callret_contract.md) 与验证侧正式记录。下方 S4a4 及更早记录均为各阶段历史, 不代表完整 S4a/M4/Linux 已通过。

> **已获独立验证和 root 阶段小片验收(2026-12-19 11:35): S4a4 IF=0 挂起后由 STI 开 IF 交付 + IF 已 1 的 STI 不另起影子, 仅接受本增量, 非完整 S4a/S4b/M4/Linux; 主树 RTL 未并入, 冻结包保持只读。** 官方验证 checker 254/0、完整性 15/0; 用同一 guest/TB 独立差分: 新核 G3 `MOVSS` 后 IF 已为 1 的 `STI` 不再新建影子, 挂起中断在 `IRETD` 前交付, 新核 saved EIP=`0x217` 即 `g3_next`, 返回后恰执行一次; 旧核负控 saved EIP=`0x21d` 即 `g3_resume`, `g3_next` 在交付前已先执行; G1 旧 0->1 影子与 G4 叠加保留, 越权 #GP、NO_IF、NO_PIT 负控成立。root 接受只读 `snapshots/xianli32_s4a4_sti_4a977ced3acb` 为 S4a4 本增量阶段验收, 仅此范围。只读包 235 文件全只读, `S4A4_MANIFEST.json` SHA256 `ca0b8a492d78444f29b72c871e7d7d796be39845287b1d81e830c52a51bf9ce0`; 仅 `rtl/xianli32_core.sv` 变 (`f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`), 新 16 文件 RTL 聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`; 其余 15 RTL 同已验收 S4a3/S4a2 `c5b2be1466fe...f2bcae`。设计侧与主代理复跑记录: 定向 352 检查 0 失败, 9 次真实 PIT0->8259 IRQ0 向量0x20 交付/EOI/ACK, UART 引脚 421 字节 0 帧错, 25929 提交, sleep_cycles=0; 保留 0->1 STI 标准影子、MOVSS/POPSS 后 CLI 保护、G4 叠加、CPL3/IOPL0 STI #GP; 旧 RTL 负控同测试红(saved EIP=0x338, g3_next 先跑); POPF/POPFD 与 IRET/IRETD legacy 近似原样保留, 不计标准黄金。隔离 38 脚本 36 PASS + 2 已知基线旧红(`run_batch4b_s2_selftest`, `run_s2v2_cpu_directed`), unexpected0; lint PASS 沿用 warning。仅覆盖主片 PIT0/IRQ0, 未做分页/其他IRQ/嵌套NMI/FPGA/真实C或Linux。以下为候选原始自测与边界记录, 冻结包未改。详见 `snapshots/xianli32_s4a4_sti_4a977ced3acb/S4A4_STI_FIX_REPORT.md` 与 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第11节。

> **已获独立验证与 root 阶段小片验收(2026-12-19): S4a3 CPL3 ring3 多拍 PIT/PIC 时钟抢占, 仅限此增量, 非完整 S4a/S4b/M4/Linux; 主树 RTL 未并入。** 独立验证: 验证侧自写顶层 TB/guest/checker 372 项检查全过 0 失败, MAIN 周期 32768 四轮真实 IRQ 用户实际退休 store 进度 `[0,85,174,262]`, MAIN5 五轮 `[29,150,270,391,512]`, 真实 `OUT 0x20` 退休顺序在 IRETD 前; POSTEOI 证明 EOI 后 IRETD 前新到 tick 挂起不丢、返回后 192 拍接管; PENDING 短周期每帧 EOI 后 IRR=1 保留、用户四窗无进展属实时性边界非红; NO_IF/NO_PIT 负控 0 entry/0 EOI 正常结束。root 已接受为本阶段小片增量阶段验收。以下为设计侧原始自测记录, 冻结包保持只读。`snapshots/xianli32_s4a3_ring3_c5b2be1466fe` 共215文件全只读, `S4A3_MANIFEST.json` SHA256 `5d1cd528137797a653b2c3b1e1b09b993afd93846107c0bd18dcb8af6627e791`; RTL与已验收S4a2逐字节一致(16文件聚合仍 `c5b2be1466fe...f2bcae`), 只新增 `sim/tb_xianli32_s4a3_ring3_preempt.sv`、`sim/tests/s4a3_ring3_preempt.asm`、`scripts/run_s4a3_ring3_preempt.ps1`(新文件清单 `S4A3_NEW_FILES_SHA256.txt` 哈希 `59c1eef78b18ea1579ec6f8094bcf6dfd66ddb937014598db74d41e5d97e3894`), 主树RTL和旧快照未改。真实SoC顶层 PIT ch0 mode2 count0x1800(24576拍)->主8259 IRQ0向量0x20 在CPL3 IF=1 用户循环抢占5次, 292检查全PASS, 5 ACK/5 EOI/5次IRETD回用户, 保存EIP `0x240/0x239/0x240/0x233/0x233`、EAX `226/285/348/407/471`严格递增, 每次窗口提交299/313/298/321/18条IF1用户trace, 帧CS=0x1B/SS=0x23/EFLAGS=0xA96/用户ESP=0x30000/内核ESP=0x3EFEC与七GPR正确, EOI前后校验和相同、ISR 01->00; UART引脚独立采样169字节0帧错, 收齐T1..T5进度及 `S4A3 RING3 PREEMPT PASS`, 用户最终主动INT80签名0x53344133, 总153563拍。lint PASS; 隔离全量38脚本36 PASS+2已知基线红(原生rc1未掩盖), 新脚本PASS。只覆盖CPL3 IF1普通用户循环5指令边界, 未做IF0后STI/POPF非HLT交付、CALL/REP/页故障边界、嵌套/其他IRQ/NMI/from-other-rings/ring3分页/FPGA/真实C或Linux。详见 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第10节与 `build/c190_s4a3/S4A3_RING3_REPORT.md`。下方为已验收的S4a1/S4a2记录。

> **S4a2 历史验收记录(2026-12-19 09:47; 已被后续 S4a3/S4a4/S4a5/D1 覆盖, 非当前最新): S4a2 第一增量已获官方独立验收与 root 阶段验收, 仅限该增量, 非完整 S4a/S4b/M4/Linux; 主树 RTL 与所有冻结快照未改。** 验证侧对只读 `snapshots/xianli32_s4a2_soc_c5b2be1466fe` 独立 `verify_bundle` 17/17 PASS(202文件), 16 RTL 与已签 S4a1 逐字节同(聚合 `c5b2be1466fe...f2bcae`), 新测试清单哈希 `b76d88ff...3ce28d6`; 验证侧自写台仅用顶层引脚实跑 A/B1/B2, checker 83/83 PASS, 未发现新 RTL 功能缺陷; 独立结果 manifest SHA256 `120f519c600179cbfd4f368a31c86f81c676893c29b72e0f6aa2cdd9a60c3b39`(验证目录 `s4a2_c5b2be1466fe_independent_*`, README v3.11)。独立观测: A UART 依次收到 1/2/3/4, 四段睡眠互不相交总 5512 拍, 稳态 tick 间隔 2560 拍, 合法 HLT 提交 5(循环 4 次加最终内核 CLI); B1 唯一精确 #GP、帧/GPR 完整、用户恢复 B1A5、零 HLT 提交/零 sleep ack; B2 唯一 DF handler 一次、帧/GPR 正确、用户 HLT 零提交。root 裁定 ack 顶层无独立口不为此临时改 RTL(官方以顶层可见 tick/UART/进度为准), legacy halted_o 的 S_EXC 中间拍不算 HLT 提交且不改旧语义, B2 按本核既有 Batch4A 三级契约不要求两级化/改 #DF 错误码槽。下一增量优先: ring3 多拍 PIT 时钟抢占, 其次非 HLT IF=0 挂起后 STI/POPF 开 IF 交付恰一次(标准影子与已知近似分列), 以及 CALL/压栈/REP/缺页附近节拍边界。下方原 S4a2 候选记录标题中的"待独立验证"已被本段覆盖, 其余为历史记录。

> **S4a2 第一增量候选(2026-12-19, 设计侧自测通过并冻结只读 bundle, 待独立验证; 非阶段验收, 非完整 S4a)**: 只读 `snapshots/xianli32_s4a2_soc_c5b2be1466fe` (202文件), RTL 16文件与已验收 `c5b2be1466fe` 逐字节相同、聚合哈希仍 `c5b2be1466fe...f2bcae`; 只新增4个测试源文件(新测试清单 `S4A2_NEW_FILES_SHA256.txt` 哈希 `b76d88fffc3654d6156e28af76513066ad6f41baa02658ef723bbd07c3ce28d6`)、报告与原始日志, 主树 `rtl/` 未并入, 旧快照未动。A 真实 SoC `#WAKEABLE_HLT(1)` PIT ch0 模式2->主8259 IRQ0 向量0x20->S_SLEEP->交付/EOI/IRETD->再次HLT: 4真实tick/交付/独立睡眠, 86检查PASS, ack间隔3072拍, UART `S4A-WAKE PASS`; 主代理复跑 rc=0。B1 CPL3 HLT `#GP(13,0)` saved EIP=HLT起始、TSS切栈、七GPR/CS/SS/ESP/EFLAGS正确, handler改saved EIP到下一用户指令并IRETD恢复, 无sleep/ack/HLT提交, 51检查PASS。B2 IDT[13] not-present 在本核既有契约下产生 `#GP`->派生`#NP(11,0x6a)`->`#DF(8,0)` 三条接受trace(非两级), saved EIP均HLT起始, 有效IDT[8]交付#DF handler一次、无用户后续/无sleep/ack/HLT提交、最终handler自行CLI;HLT进入唯一S_HALT, 55检查PASS。限制: SoC顶层无int_ack_o, 应答/状态观察含既有只读内部线网层次引用(无force,不直连core); legacy halted_o在S_EXC接受拍也为高(B1 1拍/B2 3拍), 非HLT停机/非终态; 如验收要求恒0或两级需root裁定基线语义, 本候选不改RTL。lint PASS; 旧回归35/37, 两红为已知过期原始台, 适配替代台PASS。未做: 用户态多拍时钟抢占、非HLT关中断挂起后开中断交付一次、CALL/压栈/REP/页故障边界、模式3/从片/其他IRQ/NMI、实模式可唤醒HLT、生产顶层默认1、FPGA或真实Linux。详见 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第9节与候选内 `S4A2_SELFTEST_REPORT.md`。下方上一条为已验收第一阶段小片, 之后为历史记录。

> **S4a 第一小片已独立验证并获阶段验收(2026-12-19 09:12, 优先于下方历史状态; 仅保护模式CPL0核心可唤醒HLT的6/6标准正例范围, 非完整S4a)**: 在阶段签核只读基线 `snapshots/xianli32_s3a1_draft_dc5aeadb` 的隔离副本上完成切片并冻结只读候选 `snapshots/xianli32_s4a_core_c5b2be1466fe` (聚合哈希 `c5b2be1466fe...f2bcae`; 仅 core/soc 相对基线变更, 主树 `rtl/` 未并入, 冻结快照永不动)。`WAKEABLE_HLT=1` (默认仍 0 兼容) 时保护模式 CPL0 IF=1 的 HLT 提交普通 trace 后进 `S_SLEEP`, 仅由可交付 IRQ 唤醒, saved EIP 指向 HLT 下一条; IF=0 parked; CPL3 仍走旧精确 `#GP(0)`。设计自测 `run_s4a_selftest.ps1`: 5367 周期/6 单拍 ack/212 trace, `ack_bad=0`, `S4A SELFTEST PASS`; 覆盖真睡眠唤醒、STI(0->1)/MOV SS/POP SS 阴影后 HLT 先退休、普通边界 pending 先交付且返回后重做 HLT 再睡再醒、IF=0 parked 负控。`lint` PASS; 补回基线 hotfix 夹具后有效旧回归 35/37, 两项红为基线同存的过期原始台, 适配替代台 PASS。独立验证侧对只读快照隔离重编并自写测试台, **标准正例 6/6 通过**, 旧参数关闭对照通过, 未发现新真 RTL 缺陷; 三条旧影子仅实现特定观察不计标准通过; root 据此正式接受为 S4a 第一阶段小片阶段验收。证据见 `verification/README.md` v3.10 与 `docs/verification.md` v3.10。**M4 仍未退出**: 真实 SoC 的 PIT0->8259 IRQ0->可唤醒 HLT->EOI->多 tick 完整链路、ring3 多 tick 抢占、CPL3 HLT 定向/重定向、非 HLT IF=0 后 STI 交付、CALL/REP/页故障边界未做; real-mode `WAKEABLE_HLT=1` 仍 parked, 明确不属于本小片、不计通过; 未做 FPGA 综合、真实 C/RTOS 或 Linux 启动。详见 [s4a_hlt_plan.md](s4a_hlt_plan.md) 第 7/8 节与候选内 `S4A_SELFTEST_REPORT.md`。下方 v0.8 起的段落为当时历史状态, 其中"可唤醒 HLT 未实现"等描述以本段更新为准。

> **v0.8 当前状态(2026-12-19 01:20,最终合并快照 `251c67c5`;优先于下方 v0.7/v0.6/v0.5/v0.4 历史快照)**:执行模型仍是用户拍板的串行多周期 FSM,一次只执行/提交一条指令,不重叠执行、不做流水线,先功能正确可综合、后优化。hotfix1 + 批次2 + 批次3已三方合并并实跑验收:只读完整快照 [xianli32_final_251c67c5](../snapshots/xianli32_final_251c67c5/SNAPSHOT_INFO.txt),聚合SHA256 `251c67c52f5c9aa715da43dc4e82397f772af92247d53b9482d73a69bf809e6b`,`core=cfb82008edc647626466af700cdd06bc5a39908f8de5af377ce71b32d19c7ef5`,`decoder=847135719043c6594959b7bc2c3e9c180641b44d4899494804d9498f044e5f2c`,`dec_pkg=bd0dd4b4424a85463bf82e0ebf70cf746520a84e82e410489fb4f5c93c5ab2ac`,主树rtl已同步并逐文件核对。批次2新增CPUID(仅宣称CMOV+CX8)、保守F0 LOCK白名单、XADD/CMPXCHG/CMPXCHG8B、FS/GS push/pop、LSS/LFS/LGS、INS/OUTS;批次3新增SLDT/STR/LLDT/LTR/VERR/VERW、SGDT/SIDT/INVLPG(无TLB的检查后no-op)、LAR/LSL、CR2/3/4、MOV DR、CLTS、真实自由运行RDTSC及仅MSR 0x10的RDMSR/WRMSR。合并后隔离实跑 `run_regression.ps1`:23/23脚本PASS([full_regression.log](../build/final_251c67c5/full_regression.log)),含lint、M1 169/EAX600d600d、M2切片300/EAX5a5a1234、batch1 708、hotfix1定向394提交6异常、batch2正向805/EAX600d0002、负向5554/EAX600db002/66异常、batch3 73个保护模式异常/9个实模式阶段/6456提交/签名600d3b03、protected1135提交17异常、far_flags2045提交29异常、ext_irq、moffs、muldiv438336向量、UART、PIC/PIT、SoC smoke/UART/BOOT_ROM/IRQ。均为自测/有向覆盖,最终快照独立复跑待验证侧返回。**明确未完成**:ring3/CPL、TSS任务切换、完整跨特权门、分页/TLB/页表遍历/#PF/真实CR3与INVLPG效果、可唤醒HLT、CMPXCHG8B部分写精确回滚、C/RTOS、真实Linux、FPGA综合上板;M2整里程碑仍未退出,M3-M6未完成,残余缺口与简化契约见`docs/isa_gap_audit.md`第9节。
>
> **v0.7 历史记录(2026-12-19 00:10,已被上段v0.8取代)**:执行模型仍为串行多周期 FSM,先功能正确、可综合、有实测证据,再谈优化。批次1进入历史 RTL 快照:`rtl/xianli32_core.sv` SHA256 `8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499`,decoder `1c218ba697f7...`,完整清单 `build/c190_batch1/SNAPSHOT.sha256`、合并摘要 `fa69af97709640351191ac4d4208a9bb2b17991aabba4eb58b68e63873a47444`。当时新增并实跑:CMOVcc 全16条件、FF /2 /4 间接 CALL/JMP、LEAVE、ENTER(层级/分配)、PUSHA/POPA、LOOPcc/JECXZ(16/32地址宽度)、0F1F /0 多字节NOP、XLAT。`scripts/run_batch1_selftest.ps1` 708提交 PASS、EAX=600d0001、0异常(`build/c190_batch1/run9_lahf.log`);隔离副本回归11/11 PASS(`build/c190_batch1/regress_core1.log`)。该历史阶段批次2/3尚未并入;最终状态以v0.8为准。
>
> v0.6 历史记录(2026-12-18 23:52,已被上段取代):旧核心 e102 哈希、旧译码器 d87900b3 修复 A0-A3 缺陷;16项负责人回归 PASS,独立验证旧快照59/59、SoC B三场景35/35、51/51、40/40通过并保留A3预期失败证据。PIT 初始化时 IF=0 下首个输出边沿会被 PIC 锁存为挂起 IRQ0,固件需在开中断前纳入或丢弃该首拍,单靠 IMR 屏蔽不会清除已锁存边沿。
>
> v0.5 历史记录(已被上段取代):e102 上核内 15 项全 PASS;独立验证 M1 12/12、M2 23/23、PM 14/14、外部 IRQ 10/10 共 59/59 PASS,日志由验证侧归档。
>
> - **M0 完成**:真实核心与 SoC 顶层可 lint/编译/仿真,脚本可重复。
> - **M1 功能基线通过**:169 条核内提交、SoC 20 条提交、独立 golden 12/12。
> - **M2 未整体退出**,但纵切片实跑通过:整数/位/乘除/字符串/IO(300 提交,独立 23/23);保护模式 flat 段、GDT/IDT、段缓存、LGDT/LIDT/LMSW/SMSW、MOV CR0、MOV/PUSH/POP 段寄存器、远 JMP/far CALL/RETF、软件 INT/INT3/INTO/IRETD、实/保护标志写掩码与 16 位 POPF 高半保留、#GP/#NP/#SS/#UD/#DE 等及两阶段 #DF(核内 protected 1135 提交/17 异常、far_flags 定向通过,独立 PM 14/14)。仍缺 ring3/TSS/完整特权检查、分页、完整 M2 ISA、可唤醒 HLT 等。
> - **M4 仅完成中断外设纵切片,未整体退出**:外部 IRQ 入口、单拍 ack、IF/一指令阴影(STI/MOV SS/POP SS/POPF/POPFD 0->1)、中断/陷阱门入口帧、REP 延后、外部坏门升级 #DF 有核内定向与独立 IRQ 10/10 证据;SoC 已接入真实 16550、级联 8259A 兼容 PIC、8254 兼容 PIT、初始化 ROM,`run_soc_irq_test.ps1` 实跑通过 31 项检查,23 次定时器 IRQ、10 次 UART THRE IRQ、TXD 解回 13 字节 `SOC-IRQ PASS`(12643 周期)。仍缺 ring3 被定时抢占、可唤醒 HLT、从片真实外部输入/级联、UART RDA/LSR 经 PIC、real-mode IVT、NMI、完整异常覆盖等,M4 不宣称通过。
> - **M3/M5/M6 未完成**:无分页/TLB/PTW/#PF、无 ring3 系统调用、无真实 C/RTOS 验收、无真实 Linux 启动;未做 FPGA 综合/上板。下一步详见文末追加节。

> 版本 0.4 (2026-12-18 晚:保护模式首版、ROM 引导桩与串口 SoC 自检实跑通过后更新)。原则:每个里程碑都要有**可重复运行的自检 + 可观察证据**,没有通过上一关不进入下一关做功能堆叠。性能不设硬指标,精确性、确定性、接口协议是硬门槛。验证负责人维护的 `verification/testplan.json` 与 `docs/verification.md` 给出用例编号与细节,本文给阶段目标、交付物和退出条件。

## v0.4 历史状态快照(2026-12-18 22:56,已被顶部 v0.5 取代)

- 正式定名:星璃核 Xianli-32,RTL/包/文件统一 `xianli32_` 前缀。**执行模型已拍板:串行多周期 FSM**,一次只执行一条指令,做完并提交后再取下一条;不引入多条指令重叠执行,不为吞吐做流水线。用户 2026-12-18 22:20 定调:"处理器执行模型选串行,先让串行版功能做完、能跑起来,之后再优化。" 子代理并行只是开发分工;优化后置,不提前为面积/时序改现有组合乘除实现。
- **M0 完成(工具链 + 仿真骨架)**:核心 RTL 文件均已落盘并由 `scripts/lint.ps1` 经 Verilator 5.054 lint 输出 `LINT PASS`(顶层:alu/regfile/core/uart16550/bringup_ram/soc;uart 为独立模块)。真实顶层 `xianli32_core` 实例化在最小 SoC 骨架 `xianli32_soc` 中,接 256KiB 参数化仿真 bring-up RAM(仅核心+RAM,不含外设/中断)。smoke 与 golden 见下。
- **M1 功能基线通过实跑验证(实模式整数子集)**:`scripts/run_core_smoke.ps1` 输出 `RESULT PASS: xianli32_core M1 smoke, 169 committed instructions, final EAX=600d600d`;验证侧独立 golden `python verification/tools/run_m1_golden.py --build` 在 2026-12-18 22:03:19 实跑输出 `SUMMARY passed=12 failed=0 total=12`(001 reset_nop_hlt4、002 mov_imm_gprs18、003 mov_rm_mem28、004 alu_flags31、005 logic_test26、006 inc_dec_cf37、007 jcc_all16、008 stack_call_ret22、009 prefix_addr32、011 reserved_ud5、012 neg_not21、013 misaligned18,全部 halted;日志 `verification/results/m1_rtl_vs_golden.log`)。`scripts/run_soc_smoke.ps1` 通过 SoC 预载口从 `0xFFFFFFF0` 复位向量启动小程序,输出 `RESULT PASS: xianli32_soc M0/M1 smoke, 20 committed instructions, EAX=11223344 ECX=00002345 EDX=11221144 EBP=00001122`。SoC smoke 只验证基本接线与子集执行,不替代 golden,更不代表保护模式或 Linux。
- **实现现状对照蓝图**:唯一执行模型是串行多周期 FSM + 字节串行变长译码 + 16B 行取指/数据引擎,不是 in-order 流水线或微码引擎,也不打算在 M2 为吞吐改成多指令重叠。M1 范围是实模式整数子集;M2 整数纵切片已扩到移位/循环/双精度移位、MUL/IMUL/DIV/IDIV、MOVZX/MOVSX、BSWAP、SETcc、BT 系列、BSF/BSR、字符串与 REP、IN/OUT;保护模式首版补齐 GDT/IDT、段缓存与 limit/权限检查、CR0.PE、LGDT/LIDT/LMSW/SMSW、MOV/POP/PUSH 段寄存器、CLI/STI/CLD/STD、far JMP、INT/INT3/INTO、IRETD 与 #GP/#NP/#SS/#UD/#DE 交付。SoC 已接 16550 COM1 和初始化 ROM,两者都有实跑自检。
- **已验证通过的只是纵切片,不等于整里程碑**:M2 还缺 far CALL/RETF、完整 flags 写掩码与权限边界、ring3/TSS、分页/TLB/PTW、外部硬件 IRQ/NMI 与 8259/8254、C/RTOS、真实 Linux、最终 DRAM 硬控主存、FPGA 综合/上板。板卡初选定为 Arty A7-100T,尚未综合。

## 里程碑总览

| 里程碑 | 目标 | 主要交付 | 退出标志 |
|---|---|---|---|
| M0 | 工具链/仿真骨架 | 目录、pkg、smoke、子模块 lint、验证台约定、脚本 | lint + smoke + 复位/时钟自检可一键重复;文档定稿 |
| M1 | 最小取指执行 | 取指缓冲、译码(最小子集)、regfile+ALU、基本流水与 dmem 接入口 | 手写实模式小程序(算术/循环/子程序/内存访问)在 Verilator 跑出正确寄存器/内存/EFLAGS 并由 trace 核对 |
| M2 | 实模式到保护模式自检 | 在串行多周期 FSM 上补移位/乘除/字符串/系统指令、异常基础、LGDT/LIDT/MOV CR/段加载、far JMP | ROM 引导桩从复位向量进入 32 位 flat 保护模式,自检通过并经 16550 输出固定字符串;非法指令/除零进最小异常处理 |
| M3 | 分页与 ring3 系统调用 | TLB+PTW、#PF/#GP/#SS、ring3 入口、INT 0x80、IRET、INVLPG、TSS ESP0 切栈、基本 LOCK 指令 | ring3 代码经 INT 0x80 发系统调用,内核在 ring0 服务并返回 ring3;用户态缺页被内核修复后重试成功;回归全绿 |
| M4 | 中断/异常与定时器 | 8259A、8254、UART 中断路径、完整异常优先级、#DF、STI 阴影、HLT 唤醒、8259 重映射 | 定时器中断周期性进入 ring0 handler 并 EOI 返回被中断的 ring3/ring0 代码;异常优先级/错误码/精确性定向测试通过 |
| M5 | 简单 C 程序/RTOS | 更完整整数指令与 ABI 支持(CMOV/SETcc/BSWAP/多字节 NOP/UD2 等按实测补)、C 交叉编译 hello/bare-metal 小程序、小型抢占式 RTOS 或等价多任务自检 | 真实 C 编译产物(无 SSE/x87)在核心/SoC 上运行并输出正确结果;RTOS 任务切换 + 定时器抢占稳定运行 |
| M6 | 真实 32 位 Linux | 启动 ROM/镜像打包、boot_params、Linux 内核配置与构建、内嵌 initramfs、BusyBox、验收脚本 | 串口依次看到 earlyprintk、正文内核日志、initramfs 展开、BusyBox 启动并执行验收脚本打印 PASS;回归可重复,记录版本与耗时 |

## M0:工具链与仿真骨架

**目标**:让"改一行 RTL 到看见 PASS"这件事在 Windows 本机一键、确定、几秒内完成;把接口契约钉死到能写测试台。

**工作项**
1. 目录:`rtl/ sim/ scripts/ docs/ verification/ build/`;RTL 命名 `xianli32_*`;脚本 ASCII、非交互、失败返回非零。
2. 工具链:MSYS2 UCRT64 Verilator 5.054(`VERILATOR_ROOT` 指向 `C:\msys64\ucrt64\share\verilator`);g++ 需 `-D_GLIBCXX_USE_CXX11_ABI=0`;可选 iverilog(仅语法交叉检查,不是主仿真器)。不在本阶段装大工具链/内核源码。
3. 公共包 `xianli32_pkg`:宽度、复位状态、异常向量/错误码函数、ALU 操作/宽度/flags、uop 格式/操作/特殊寄存器、总线接口结构、trace/debug 结构。字段名与验证共享。
4. 最小可综合模块:`xianli32_alu`(8/16/32 位基本运算与六个标志)与 `xianli32_regfile`(16x32,3R1W,复位清零),配 Verilator lint 与系统级 smoke testbench。
5. 计划中的顶层端口契约(trace/异常互斥、imem/dmem/io 握手、中断与 halted 端口)写入文档并与验证负责人同步;`rsp.err` 定案。
6. 资源/上板路线文档初稿,待用户拍板 FPGA 目标。

**验收与退出条件**
- `scripts\lint.ps1` 对现有各 RTL 模块(含顶层核心若已建)零错误完成;`scripts\run_smoke.ps1` 全部检查 PASS,输出可复制。
- 复位/时钟/测试台确定性:同镜像两次运行输出与逐拍行为一致;无未初始化 X 传播到检查点。
- 验证侧最小测试台可编译 `xianli32_pkg` 并引用公开结构;文档/契约无与 pkg 冲突。
- 交付物齐:architecture/microarchitecture/milestones/fpga 选型/README;当前边界与"未实现 Linux"写清楚。
- 当前判定:**M0 已完成(2026-12-18)**。工具链、pkg、各模块、真实 `xianli32_core` 顶层、`xianli32_soc` 最小骨架与四套 smoke/golden 证据见上;验证侧 trace 采集与 golden 回归已跑通。SoC 级别只到 bring-up RAM 接线,不代表最终内存/外设完成。

## M1:最小取指执行

**目标**:核心第一次"真的执行指令",建立正确的取指/译码/执行/trace 基础。

**范围(最小整数集)**:MOV 基本型、ADD/ADC/SUB/SBB/AND/OR/XOR/CMP/TEST、INC/DEC/NEG/NOT、JMP short/near、Jcc rel8/rel32、CALL/RET near、PUSH/POP r32/imm32、NOP、HLT。M1 仅产生 #UD(非法/超长/未支持编码)与 #DE(若 DIV 已提前纳入则含,否则 M2),异常入口最小(可跳固定向量/停机)。

**工作项**:取指队列 + 简单内存取指(可先无 I-cache,行为正确优先)、长度解码与最小译码表、三读口 RF + ALU 的 EX 数据通路、基本 4/5 级流水或等价的"取指-执行"受控步进(以能稳定加级为原则)、数据访问 imem/dmem 握手、提交 trace 最小字段。

**验收与退出条件**
- 手写汇编测试镜像(由脚本生成机器码,可用 Python 小工具;注释与输出 ASCII)覆盖:各 ALU 运算进位/溢出/零/符号/奇偶/辅助进位标志、8/16/32 位宽度、所有 Jcc 条件、循环、near call/ret 嵌套、栈 push/pop、加载/存储 1/2/4B 及非对齐拆分、超越 15 字节 -> #UD。
- Verilator 跑完并打印 `M1 PASS`;每条提交的 trace(eip/len/instr/eflags/GPR)与手算期望表或独立模型一致。
- 总线协议断言:imem 仅 16B 对齐地址;请求 valid 保持到 ready;每口无并发 outstanding;dmem 仅自然对齐 1/2/4B 且 be 合法;复位后首条取指物理地址 `0xFFFFFFF0`。
- 两条独立回归:上电复位运行与中间复位后重跑结果一致;脚本非交互一键执行。
- 当前判定(2026-12-18):**M1 功能基线通过**。核内 smoke 169 条提交与独立 golden 12/12 全过,SoC 20 条提交 smoke 通过。M1 范围仅实模式 16/32 位整数子集(含部分前缀、条件跳转、栈/调用、非对齐访存、保留编码 #UD);随后 M2 整数纵切片又通过了独立自测,详见下节。硬件保持逐条提交的串行 FSM,没有流水线;不能用 M1 通过宣称 M2 整阶段通过。

## M2:实模式到保护模式自检

**目标**:完整整数微码引擎与系统指令基础,自主从复位向量走到 32 位保护模式并输出串口自检。

**范围**:在当前串行多周期 FSM 上补齐 M2 所需指令与系统能力(移位/循环/双精度移位、MUL/IMUL/DIV/IDIV、LEA、MOVZX/MOVSX、CBW/CWDE/CDQ、XCHG、SETcc、BT 系列、BSF/BSR、PUSHA/POPA、PUSHF/POPF、LAHF/SAHF、LOOP 系列、66/67 与段前缀、far JMP/CALL/RET 基本形式、LGDT/LIDT/LLDT/LTR/LMSW/SMSW/SLDT/STR、MOV CR/DR、MOV sreg、CLI/STI/CLD/STD/STC/CLC/CMC、INT/INTO/IRET 最小、字符串 MOVS/STOS/LODS/SCAS/CMPS + REP* );实模式段基址/limit 行为、GDT 加载、CR0.PE 切换、保护模式段缓存;初步完整异常交付(#UD/#DE)与 IDT。微码/微序列器不再是当前前置目标,仅在复杂指令或精确异常确实需要时局部评估;不在本阶段引入流水线或做性能重构。

**工作项**:微码表与汇编/生成流程(手写或小脚本生成,注释清晰)、移位器、迭代乘除单元、AGU 与段检查、LSU/store buffer、异常入口状态机或微码、基本 16550 TX(轮询,用于自检字符串)、ROM 引导桩(实模式 16 位 -> PE=1 -> 32 位)、仿真内存映射与复位向量镜像。

### M2 当前进展(2026-12-18 22:24,仅此纵切片通过)

- **已落地并实测**:`xianli32_core` 在串行 FSM 中扩入 MOVZX/MOVSX、BSWAP、SHL/SHR/SAR/ROL/ROR/RCL/RCR、SHLD/SHRD、MUL/IMUL(一/二/三操作数)/DIV/IDIV、MOVS/STOS/LODS/SCAS/CMPS(8/16/32 位,16/32 位地址与计数形式,REP/REPE/REPNE、DF=0/1)、IN/OUT;乘除由独立可综合迭代单元 `rtl/xianli32_muldiv.sv` 承担,组合移位器在核心内实现,未做数据通路性能重构。`rtl/xianli32_uart16550.sv` 已作为独立外设通过自测(尚未接入核心或 SoC)。
- **实测命令与结果**:`scripts/run_m2_selftest.ps1` 用 NASM 汇编 `sim/tests/m2_selftest.asm` 并在真实核心上跑完,输出 `RESULT PASS: xianli32_core M2 slice selftest, 300 committed instructions, final EAX=5a5a1234`,无异常,两次 OUT 被测试台捕获;`scripts/run_core_smoke.ps1`(169 条,EAX=600d600d)、`scripts/run_soc_smoke.ps1`(20 条)与 `scripts/lint.ps1` 对 6 个顶层输出 `LINT PASS` 均于 22:26 复跑通过;验证侧 M1 golden 12/12 在 `build/` 的临时副本中追加 `rtl/xianli32_muldiv.sv` 到构建列表后复跑通过(原 `verification/tools/run_m1_golden.py` 的列表尚未含该文件,直接 `--build` 会 MODMISSING,需验证负责人更新;详见 README)。
- **独立模块自测**:`scripts/run_muldiv_test.ps1` 实跑输出 `RESULT PASS: xianli32_muldiv 438336 vectors verified, 0 errors`(MUL=126896、IMUL=126896、DIV=92272、IDIV=92272);`scripts/run_uart_test.ps1` 输出 `RESULT PASS: xianli32_uart16550 ... errors=0 mon_err=0`。它们不等于 SoC 级集成测试,LINT/自测证据以 README 为准。
- **M2 尚未完成**:从上电复位经 ROM 引导桩进入保护模式、GDT/IDT/段缓存、far JMP/CALL/RET、LGDT/LIDT/MOV CR/DR 等系统指令、INT/IRET、保护模式异常交付、REP 的可恢复/精确异常边界、UART 轮询串口输出。**M2 整里程碑未通过**;更未到 M3-M6。乘除边界(如 DIV 溢出/除零精确 #DE、无部分写)以及未对齐多字节访问在 M2 自检中未全部覆盖,需后续定向测试补证。

### M2 追加进展(2026-12-18 22:56)

- **保护模式首版纵切片(22:47 最终实跑)**:`scripts/run_protected_smoke.ps1` 用 NASM 汇编 `sim/tests/protected_smoke.asm`,在真实核心上完成实模式到 PE=1 切换、GDT/IDT 装载、段缓存加载与越界/null/RO/PG 检查、远 JMP、INT 0x80/INT3/INTO/IRETD 及 17 个硬件异常交付,输出 `RESULT PASS: xianli32_core protected-mode slice selftest, 1135 committed instructions, 17 hardware exceptions delivered, final EAX=5a5a1234`,日志 `build/protected_smoke.log`。验证侧独立定向 T-PM-001..004 strict 4/4 PASS。
- **SoC 串口自检**:`xianli32_soc` 的 COM1 0x3F8-0x3FF 接真实 16550,单拍 I/O 应答;`scripts/run_soc_uart_test.ps1` 实跑经 TXD 8N1 位流解回 `XIANLI32-SOC-PASS` 共 19 字节、0 framing error、413 条 trace、3805 周期,输出 `RESULT PASS`。UART 中断输出尚未接核心。
- **ROM 引导桩冷启动**:`rtl/xianli32_boot_rom.sv` 为可综合初始化常量 ROM;`scripts/run_soc_uart_bootrom_test.ps1` 以 `BOOT_ROM_ENABLE=1`、零 RAM 预载从 `0xFFFFFFF0` 启动,检查 ROM 程序镜像且 boot_we_i 从未置位,经 TXD 解回同一个 19 字节标记,停在 CS_BASE=ffff0000、EIP=000001c7,输出 `RESULT PASS`。这是自检汇编经 ROM 冷启动,不是 Linux 镜像。
- **标志与软件中断的当前简化契约(下一片先修)**:保护/实模式都暂用写掩码 `0x0FD5|2`;16 位 POPF 会清高 16 位 EFLAGS(偏离 Intel);CLI/STI 无特权检查、无 STI 延迟影子;INT/INT3/INTO 仅在保护模式实现,仅接受 32 位中断门/陷阱门且目标 DPL=0,无门 DPL/CPL 校验;门检查失败(软件中断)升级 #GP(`vector*16+2`),硬件异常交付失败才升级 #DF 并停机;外部 `irq_i/int_vec_valid_i/int_vec_i/nmi_i` 仍未接入核心(`int_ack_o`恒 0)。
- **回归**:`scripts/run_regression.ps1` 在 22:56 串行跑 lint 与 9 个 run_*.ps1 共 10 项全 PASS,各日志 `build/regress_*.log`;`scripts/lint.ps1` 覆盖 9 个顶层。
- **下一步**:先收口实/保护模式 flags 写掩码(含 16 位 POPF 保留高半)与 far CALL/RETF 精确异常;独立交付 8259/8254 RTL 并接入核心外部中断;再做 ring3/TSS、INT 0x80 跨特权级、分页/TLB/PTW,随后向 M4-M6 推进。M2 整阶段仍未退出。

**验收与退出条件**
- 复位后无外部干预:ROM 桩从 `0xFFFFFFF0` 运行,打印阶段标记,进入 32 位保护模式并运行自检(回绕运算、乘除边界、移位计数 0/31/32、字符串 DF=0/1、REP 计数 0、call/ret、栈回绕等)后经串口输出 `M2 PASS`。
- 乘除边界:有符号最小负数、64/32 除法商溢出与除零 -> #DE 且无部分写;MUL 双倍宽结果进 EDX:EAX;移位计数 0 不改标志。
- 微码精确性:构造在中间步骤取数缺页/总线错误的宏指令(可先用手工注入故障),验证无架构寄存器/内存半写、异常 trace 正确;REP 迭代边界可提交/可恢复。
- 115200 8N1 串口输出在 Verilator 日志中可读;自检脚本一键运行、超时可控;非法指令进入 #UD handler 而非跑飞。
- 此处不要求 paging/ring3。

## M3:分页与 ring3 系统调用

**目标**:跑通现代 OS 需要的地址空间隔离与用户态/内核态往返。

**范围**:TLB(32 项)+ 硬件页表遍历器 + A/D 回写;CR0.PG/WP、CR2、CR3、CR4、INVLPG;非对齐访问跨页与权限精确检查;#PF/#GP/#SS/#NP 完整错误码与精确交付;ring3 进入(GDT 用户代码/数据段、TSS 极简 ESP0 切换);INT n/INT3/IRET 跨特权级;LOCK/XADD/CMPXCHG/CMPXCHG8B/BSWAP;MOV CR/DR 全量;小指令 cache(若 M2 未开,此阶段打开并验证 SMC)。

**工作项**:PTW 状态机、TLB 阵列与失效、store buffer 与页表遍历仲裁、异常/中断门查找与切栈、TSS/TR 隐藏缓存、I-cache 物理嗅探失效与前端冲刷、ring3 定向测试环境(自写 mini kernel 自检,不是 Linux)。

**验收与退出条件**
- ring3 自检程序:用户代码执行算术与访存,通过 `INT 0x80` 进入 ring0 服务(如输出字符/改写用户内存/返回结果),`IRET` 正确回到 ring3 并恢复用户 ESP/EFLAGS;用户态直接访问内核页或执行特权指令触发 #GP 且不破坏内核。
- 缺页:ring3 访问未映射页 -> #PF 错误码 P=1、U=1、W 正确;内核 handler 填页/改权限后 IRET 重试,原指令恰好完成一次(写类指令不重复写);写只读页在 WP=1 时出错;页表 A/D 位被硬件正确回写。
- 自修改代码:写当前取指页后的新指令/修改下一条指令/跨页边界/同物理页不同虚拟别名写入,均在预期位置生效应有行为(由 INVLPG/CR3 与 I-cache 嗅探配合);不存在旧字节执行。
- MSR 不涉及;COW 场景(写时复制:父进程页只读 -> 写 fault -> 内核复制并改 PTE -> 重试成功)由自写测试模拟通过。
- 回归包含 M1/M2 全部用例;trace 与期望一致;确定性保持。

## M4:中断/异常与定时器

**目标**:异步事件、定时器节拍、完整异常语义,让内核能抢占和调度。

**范围**:8259A 双片(ICW/OCW、IRR/ISR/IMR、EOI、优先级、spurious 处理)、8254 通道 0 接 IRQ0、16550 中断(TX/RX)、CPU 接受中断协议(irq_i/vector/ack);IF/IOPL/STI 阴影/MOV SS 阻塞;完整异常优先级、#DF、shutdown;#BP/#OF/INTO;中断门/陷阱门区别;HLT 唤醒;IRET 到被中断代码;异常/中断 trace。

**验收与退出条件**
- 自检环境(或自写 mini RTOS 内核)重映射 8259,开启 8254 周期中断,ring3 忙循环时被周期性抢占进 handler,计数到 N 后 EOI 正确返回,用户代码结果无丢失;中断嵌套按 IF/优先级规则正确(优先级通过 8259 与 IF 清位验证)。
- STI 后下一条指令执行完之前不响应中断;CLI 后不响应;HLT 被定时器中断唤醒后从下一条继续。
- 异常矩阵:各向量错误码有无与值;多故障优先级;缺页处理中再次出错 -> #DF;交付失败 -> halted(仅复位恢复)。定向用例与验证计划对齐。
- 8259 实测:屏蔽/解除屏蔽、EOI、读 IRR/ISR、主从级联(spurious 用例按实现说明并通过 Linux 驱动实测);UART 回环中断收发无丢字符。
- 回归扩展到全 M0-M4;仿真超时/退出机制稳定。

## M5:简单 C 程序与 RTOS

**目标**:证明核心能运行编译器生成的真实 32 位代码,并具备任务切换/中断驱动的基础环境;把 ISA 缺口在 Linux 之前暴露。

> **D1 只是 M5 的窄化前置子片, 不退出 M5**: 已阶段验收的真实 C 裸机烟测证明一个 freestanding 固定程序能在预载的 S4a5 RTL 上运行并经 16550 输出正确校验值, 但没有自包含冷启动、通用 ABI/字符串/结构体/长整型覆盖、RTOS 多任务或定时抢占演示; 下方 M5 验收条件保持未满足, 不得因 D1 引用为 M5 已通过.

**范围**:按实际编译产物补 CMOVcc、SETcc 全条件、UD2、多字节 NOP(0F 1F /x)、PAUSE、LEAVE、BSF/BSR 边界、CMPXCHG8B、可选 RDTSC/CPUID 最小叶;小型 C 运行环境(crt0、栈、简易串口输出、必要时简单 printf 的整数子集);一个自写抢占式 mini RTOS 或等价多任务测试。

**验收与退出条件**
- 用目标编译器(`-m32 -march=i386/i586 -mno-sse -mno-mmx -msoft-float`,具体工具链版本记录)编译的 C 自检:整数/字符串/结构体/函数指针/递归/大数组/`switch` 跳转表/乘除与长整型运算等输出正确校验值;镜像由 SoC 启动并在 UART 打印 `M5 C PASS`。
- 至少 2 个用户/内核任务由定时器 tick 抢占轮转,各自维护独立栈与上下文,共享内存按预期同步(单核、关中断临界区即可);连续运行 10 秒(仿真时间或真实时间须写明)无异常与 hang,任务输出计数符合预期。
- 此时对完整 ISA 缺口有清单(编译失败/非法指令捕获统计);仍未运行 Linux,不宣称 Linux 可用。

## M6:真实 32 位 Linux

**目标**:星璃核 Xianli-32 在自研 SoC(仿真,后续 FPGA)上启动真实 Linux 内核,进入 BusyBox,执行验收脚本并输出 PASS。

**子阶段(每步可单独验收,不跳步)**
1. **内核早期串口可见(earlyprintk)**:选定内核版本与配置(32 位、非 PAE、非 SMP、无 ACPI/APIC/PCI、8250 串口、EARLY_PRINTK、内嵌 initramfs),构建出 `bzImage`/`vmlinux` 或等价 32 位可引导镜像;引导桩按 32 位启动协议进入内核,串口出现早期打印。若卡住:用 `earlyprintk=serial,ttyS0,115200`、`debug`、`ignore_loglevel`、精简配置二分定位第一条未支持指令/寄存器。
2. **内存与中断子系统**:内核识别物理内存(由 boot_params/e820 提供)、建立分页、GDT/IDT、8259/8254/8250 驱动探测成功;串口输出正常内核日志;时钟节拍运行(若需要可加 `lpj=` 作为诊断但不作为最终依赖)。解决真实内核暴露的指令/特权缺口。
3. **initramfs 展开**:内嵌 initramfs(含 `/init`、BusyBox)被解压;若使用外部 initrd 则由引导桩/boot_params 正确传递地址与大小;内核打印解包和挂载 rootfs 日志。无块设备。
4. **进入用户态 init/BusyBox**:内核执行 `/init`,BusyBox ash 运行并输出提示或脚本结果;处理 BusyBox 所需 syscall 路径(不需要实现新特权指令以外的内核功能;若因 CPU 行为如 #GP 错误码、TF、IOPL、sysenter 失败,逐项修正)。优先 `int 0x80` 系统调用;若内核/用户态选择 SYSENTER,记录并决定实现或通过内核配置/`vdso=0`/`nosegneg` 等规避。
5. **验收脚本输出 PASS**:`/init` 或其调用的脚本完成自写 shell 自检(打印内核版本、`uname`、`ls /`、`cat /proc/version` 或 `/proc/cpuinfo` 摘要、运行 BusyBox 工具、执行自写计算/文件/管道/shell 脚本测试),最后打印固定标记如 `XIANLI32 LINUX TEST PASS`。仿真测试台监测串口输出并在 PASS 或超时后结束,保存完整串口日志与 RTL/内核/initramfs 版本哈希以及内核源码未被修改的证据(构建来源/校验和/diff)。

**验收与退出条件**
- 同一脚本、同一镜像、干净构建后重复运行(至少 3 次)均在限定时间(由仿真速度实测后设定上限并写入脚本)到达 BusyBox 验收 PASS,日志可归档;不依赖手工注入指令/trace 修改内存。
- 引导过程无未处理异常、无非法指令/三重故障;内核日志中关键里程碑(earlyprintk、内存、SMP 关闭、initramfs、Run /init as init process、BusyBox shell/脚本输出)齐全。
- 验证负责人维护的 Linux 验收映射用例关闭;串口日志与最终 PASS 原文归档到构建输出目录(不提交大二进制入库)。
- 验收基线是**未修改源码的上游 32 位非 PAE 内核**直接启动;只允许内核配置/编译选项与自写 initramfs/验收脚本,若需任何源码补丁即视为未达本里程碑,回到 RTL/配置定位。
- 之后才讨论:FPGA 上板跑同一镜像、SDRAM 控制器时序、视频/键盘/USB 与自制主板。以上均不是 M6 之前承诺。

## 风险与缓解(贯穿各里程碑)

| 风险 | 说明 | 缓解 |
|---|---|---|
| 指令集完整性 | 真实内核/编译器生成的编码比手写自检广,尤其前缀、16 位操作数、CMOV、BSWAP、CMPXCHG8B、多字节 NOP、UD2 | 以编译器实测为准补表;非法指令 #UD 可定位;维护 ISA 覆盖清单;不在早期实现全部 300+ 变体 |
| 精确异常/微码写错 | 多步指令中途 fault 留下部分寄存器/内存写;REP/IRET 返回地址错 | store buffer 延后写、临时寄存器、faultable 步骤前置、提交边界唯一;逐指令定向故障注入 + trace 对照;异常优先级表冻结 |
| 分页/SMC/自修改代码 | TLB 过期、A/D 位漏写、I-cache 残留旧指令、别名写 | 写 CR3/INVLPG 冲刷语义明确;无 D-cache;物理 tag 嗅探;非对齐跨页拆分;定向 SMC/COW 用例 |
| 验证成本 | 自研核心无现成参考模型,容易"自己核对自己" | 独立参考模型(汇编期望表/C 模型/必要时 QEMU 仅作外部对照,不把 QEMU 当唯一真值);提交级 trace;随机差分;每里程碑回归;验证负责人独立维护测试计划 |
| Linux 配置/启动协议 | 内核默认选项依赖 PAE/SMP/ACPI/APIC 或启动字段错位 | 早冻结最小内核配置;按选定版本 boot.rst 核对;earlyprintk 与精简配置二分;记录版本哈希 |
| 工具链/环境 | MSYS2 Verilator ABI、路径、illegal instruction 工具链选项 | 脚本固定环境;README 记坑;工具链版本入日志 |
| FPGA 资源/时序/选板/主存 | 未指定板卡;50k LE 可能偏紧;最终主存选现成内存条/带 DRAM 硬控的方案,控制器具体接口与容量待选板后定 | 先通用可综合 RTL;出综合报告再定板;功能仿真与 FPGA 解耦;资源估算是量级而非承诺;保留清晰可替换的核外存储器总线边界,不把 256KiB bring-up RAM 当最终主存 |
| 复用 M6 材料不满足 v1 | 现有开源内核/工具链可能含 PAE/SMP/SSE 假设、非上游补丁或 BusyBox 动态链接依赖 | 先只读核验源码/配置/ABI/依赖;不足再按用户授权补齐材料或驱动 RTL 修复;核验与补丁差异写入验收日志,不默默改内核 |
| 时间/范围蔓延 | 自研 CPU 到 Linux 工程量大,容易在性能/外设上分心 | v1 无 cache 数据侧/无 FPU/SIMD/无块设备;每步验收;并行线 z86 作为对冲,不互相阻塞 |

## 阶段交付记录(v0.5,2026-12-18 23:40)

### 新增与变更文件

- 核心:`rtl/xianli32_core.sv` 冻结 SHA256 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`。新增 far CALL/RETF、实/保护标志写掩码修正、两阶段 #DF 完善(POPF16 高半保留;保护模式 POPF/POPFD 的 IF 0->1 阴影在 S_EXEC 暂存 `popf_if_rise_q`,S_TRACE 提交时消费,故障路径不置阴影);外部 IRQ 一条龙入口/单拍 ack/阴影/中断与陷阱门/坏门升级 #DF。
- 外设与 SoC:`rtl/xianli32_pic8259.sv`、`rtl/xianli32_pit8254.sv`、`rtl/xianli32_soc.sv`;PIC/PIT 各自独立自测 240 检查 0 错误,SoC 把 PIT ch0 接主 PIC IRQ0、UART IRQ 接主 PIC IRQ4,主 PIC 与核心中断握手;从片寄存器可访问,外部中断源暂绑 0。
- 测试与脚本:`sim/tb_xianli32_far_flags.sv`、`sim/tb_xianli32_ext_irq.sv`、`sim/tb_xianli32_muldiv.sv`、`sim/tb_xianli32_pic8259.sv`、`sim/tb_xianli32_pit8254.sv`、`sim/tb_xianli32_soc_irq.sv`、`sim/tb_xianli32_uart16550.sv` 及对应 `scripts/run_*.ps1`;`scripts/lint.ps1`、既有 SoC 三个脚本的构建/lint 文件列表同步加入新外设。新增汇编 `sim/tests/ext_irq_smoke.asm`、`sim/tests/soc_irq_selftest.asm`;其它汇编源与验证侧定向清单以目录为准。
- 文档:`README.md`、`docs/architecture.md`、`docs/microarchitecture.md`、`docs/milestones.md` 同步;新增 `docs/hand_solder_shopping_list.md` 由板卡线维护;`verification/` 与 `docs/verification.md` 只读不改。

### 核内实跑证据(e102,2026-12-18 23:39-23:40)

命令 `pwsh -NoProfile -File scripts/run_regression.ps1` 输出 `REGRESSION PASS`,退出码 0。15 项:

- `lint.ps1`:LINT PASS。
- `run_smoke.ps1`:SMOKE PASS;`run_core_smoke.ps1`:169 提交,final EAX=600d600d;`run_m2_selftest.ps1`:300 提交,final EAX=5a5a1234。
- `run_protected_smoke.ps1`:1135 提交、17 硬件异常、final EAX=5a5a1234;`run_far_flags_test.ps1`:PASS(保护模式 POPF16 高半保留、离开保护模式标志清扩展位、far CALL/RETF、软件坏门、phase2 #DF delivered=3、terminal df_halt_q=1)。
- `run_ext_irq_test.ps1`:PASS,最终 EAX=5a5a1234,917 traces,10749 cycles,exc_events=1;ack accepts=11、high_cycles=11、bad=0;hold_cycles_after_ack_vec20=716;rep 200 次迭代期间延后到末次提交;POPF/POPFD 0->1 阴影与旧 IF=1 不重置均有定向;外部 IRQ 坏门仅发 #DF(0) 并由有效 IDT[8] 处理,返回后主流程继续。
- `run_muldiv_test.ps1`:438336 向量,0 错误;`run_uart_test.ps1`:UART 自测 PASS,errors=0。
- `run_pic8259_test.ps1`:240 checks,0 errors;`run_pit8254_test.ps1`:240 checks,0 errors。
- `run_soc_smoke.ps1`:20 提交 smoke PASS;`run_soc_uart_test.ps1`:19 字节标记,413 traces,3805 cycles;`run_soc_uart_bootrom_test.ps1`:ROM 冷启动、零预载、19 字节,413 traces,3686 cycles。
- `run_soc_irq_test.ps1`:`RESULT PASS: xianli32_soc IRQ self-test, PASS_COUNT=31, timer_irqs=23, uart_irqs=10, uart_bytes=13, EAX=534f4351, cycles=12643`;详细日志 `build/soc_irq_run.log` 与 `build/regress_run_soc_irq_test.log`。主循环 34 次、定时器初相 22、PIT 周期 128*TICK_DIV(默认4)=512 周期;PIC ack 共 33 次(IRQ0 23、IRQ4 10、无其他/伪中断);TX 前 4 字节轮询,后 9 字节 THRE 中断驱动,顶层 TXD 8N1 解回 `SOC-IRQ PASS\n`。

### 独立验证证据(验证侧维护,本侧只转述其回报)

- 冻结核心 e102 上 IRQ 定向 T-IRQ-001..010 10/10 PASS,含 POPFD 0->1 阴影(T-IRQ-008)、外部 IRQ 坏门升级有效 #DF 栈帧校验(T-IRQ-009)、旧 IF=1 的 POPFD 不重复置阴影负向对照(T-IRQ-010);叠加 M1 12/12、M2 23/23、PM 14/14 共 59/59 PASS。日志在 `verification/results/irq_ext_e102_rtl_vs_golden.log` 等,最终以验证侧归档为准。
- 独立侧列出的未覆盖项:坏 #DF 门/栈交付再失败终止、S_INTR 中途部分写不回滚。后者已有设计契约(已成功的内存写保留、架构 ESP 不变、用原 ESP 交付 #DF,DF 帧可覆盖部分槽),但不等同独立定向覆盖。

### 已知边界与下一纵向切片

- 当前仍无 ring3,所以 CLI/STI/IN/OUT 的 CPL/IOPL 检查、门 DPL/RPL、跨特权级 RETF/IRET、TSS ESP0 切栈等完整规则未落地;不可把当前核内 IRQ 定向称作 M4 通过或 ring3 可抢占。
- HLT 只等复位,定时器中断不能唤醒;实模式 IVT 外部中断与 NMI 未做;从片真实外部输入级联、UART 接收与线路中断到 PIC 路径未实测。
- 建议下一片顺序:先做最小 ring3/TSS/INT 0x80/IRETD 回用户态并同步补特权检查,让现有外部 IRQ 可从用户态抢占并返回;随后做分页/TLB/PTW/CR3/INVLPG/#PF 与缺页重试;再做可唤醒 HLT、从片与 UART RX 中断、按编译产物补齐 ISA。每片须独立验证并保持全量回归绿色;不引入多条指令重叠执行。
