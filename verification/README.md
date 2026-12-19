# 星璃核 Xianli-32 (`xianli32`) 验证目录入口

本目录只放独立验证资产。完整策略、95 条架构级计划和门禁阈值见 [`../docs/verification.md`](../docs/verification.md)；本文件是 v3.18 的实测速查：怎么跑、测了什么、哪些通过、哪些仍未覆盖。

## v3.18 (2026-12-19)：D2c 整改候选 `d2c_clean` 增量只读独立复核——静态/文档 `PASS_WITH_DISCLOSED_RESIDUALS`

> **验证侧结论（非 root 裁定）**：D2c 只做静态与文档复核，**没有重新编译/仿真，也不执行候选脚本**。树干净只读、清单独立可复现、旧归档对账零漂移、只改2文档、UART 口径基本收紧均实测通过。两处非 RTL 残余须 root 决定接受/豁免：冻结 D1 校验脚本有一句旧的宽口径注释；冻结示例 ELF 非分配 DWARF 有旧绝对路径。建议视为已满足整改核心条件并交 root 裁定发布，不签无条件零残余证明。

- **对象与存证**：只读 `release_candidates/d2c_clean`；新 `build/d2c_remediation/D2C_CLEAN_MANIFEST.json` SHA256 `5a11505033585127150ab611675dfda1634d6259c9ec7024aa4d7da4593d2da2`，设计报告实际 SHA256 `a27df9613ed0562e42ad79c01aefbce4182123ab39f9d06276365084af69c0fc`。自写审计在 `prep/d2c_review/`；正式输出 `results/d2c_clean_5a115050_independent_summary.json`（SHA256 `82520c06f9807ac9e08ff226060312002aa6795fc57da79431577764ff39438c`）、`_independent_check.log`（`2d81ccf4…e3807961`）、`_independent_evidence_manifest.json`（`0ec36b00…a5d`），不改候选/旧证据/主树 RTL。
- **独立重算**：151普通文件、14目录、2,072,225 B、0特殊项；151件实际属性 `0x21` 只读，目录 `0x10`。新清单151行全唯一、0坏行、逐件大小/SHA256 全匹配，无额外交付/缺件；无候选内 `D2B_VALIDATION/`、日志或缓存。独立 JSON 重序列化与排序 `sha256sum` 列表均逐字节复现。旧 `release_payload.json` 实测 SHA256 `f6457e8ec63d1dc491c61873cc04ab678092552533566c8f91b4ed9aee25e421` 等于新清单声明来源；旧归档151件重算全部等于验证侧 D2b 独立基准，漂移0。
- **真实 delta**：恰2份 Markdown 改动，其余 **149件/2,033,718 B 逐字节不变**，净增8,081 B；RTL/TB/脚本可执行/期望数据/汇总清单无变。新 `D2B_CANDIDATE_REPORT.md` SHA256 `95cae72d6a0caf310e955aca34b4095fc6892bad7fe865238d44cb8646f63fb4`；新 `examples/d1_c_demo/README.md` SHA256 `987b0b25ef355bb9ac70ce68ecfb6d948268e8bfd48d7105bea20f856836f61f`；自写 `actual_docs_changes.diff` 322行。
- **UART 口径与残余1**：两新文档不外推第三帧/任意流量/长期稳定/板级；README178 “All 16 data bits across the two frames…” 受 “In that slice only” 限定，报告明确固定流 D1 1920/1912 为观测；TB `tb_xianli32_uart16550.sv:189` 是 RX 激励不是 DUT 保证。**但冻结 `examples/d1_c_demo/scripts/verify_uart.py:101`** 仍有 `all subsequent frames are 1920` 的无条件注释；执行代码97–105只核对固定D1记录，文档已限窄，未改冻结件。非 RTL 红，是否接受旧注释由 root 定。
- **脱敏范围与残余2**：151件全payload无 `linbufan`/`Users`/`AppData` 个人目录标记；两新文档只有占位符、无实际盘符，明确历史归档标签在包外。107次盘符命中/39文件全属本机 canonical MSYS2/Strawberry/Program Files 工具默认，故不是零绝对路径或跨机便携验证；D1示例脚本无盘符。**冻结 `examples/d1_c_demo/bin/demo.elf`** SHA256 `f4c76179…dc887173` 的非分配 `.debug_info/.debug_line/.debug_str` 含旧工作区/cache 路径；无个人名，加载 `SHF_ALLOC` 字节和 `demo.bin`（SHA256 `ac405a9c…ff5f9439c5`）不含、行为无关。报告已披露冻结 ELF/重建差异，说明文档脱敏声明成立，但整包并非零历史路径，属披露的非运行时残余。
- **复用口径**：D2c 未重跑 RTL。沿用此前独立 **D1 30 PASS/0 FAIL**（原候选同字节 D1 14文件，隔离 Zig 新编+Verilator 独立 TB 两次顶层引脚实跑；本轮只核对字节一致）和 **S4a5 605 PASS/0 FAIL**（本轮 RTL16件及清单与旧候选逐字节同，聚合 `4a977ced…fca9c`）；不把设计自报697/0、38 PASS+2历史红或旧独立结果写成 D2c 新跑。详见 `docs/verification.md` 0.13r。

## v3.17 (2026-12-19)：D2b 隔离候选 `d2_release_candidate_4a977ced` 独立只读复核（功能完整性通过；文档口径/路径卫生有条件；不是 root 验收或提升）

> **root 裁定备注（2026-12-19 15:11 +08:00）**：root 认定原候选功能/静态载荷完整性成立，但发布文档超范围与路径卫生未清，**不算最终可发布**；原候选保持只读。设计负责人获准从原载荷白名单另制全新干净候选，仅修新增说明文档的 UART 保证口径并脱敏个人路径，可执行/RTL/TB 字节不动；验证侧待新候选到达后增量独立复核，再由 root 裁定提升。此备注不改原冻结证据或 D1/S4a5 已证范围。

> **验证侧结论**：仅接受为独立验证通过——**载荷静态完整性 + 本轮全新重编 D1 与顶层引脚双跑 + 旧 S4a5 独立证据对同一 RTL 的复用**。未签发布、不预写 root 裁定、不改候选/快照/主树 RTL。候选新增说明有两处 UART 稳态措辞超出 v3.16 证据，且载荷内文档/脚本含本机绝对路径，建议作为发布前整改项由 root 裁定，不记作 RTL 红。

- **只读与载荷**：验证侧自写 `prep/d2b_review/audit_d2b.py` 只读扫描，不执行任何候选脚本/工具。整候选332文件/32目录/0符号链接；NTFS 权限位并非物理只读，验证侧零写入。`release_payload.sha256` SHA256 `368ccf4069f270d7197c76ea075ac5892202a0f2f7d3784df4e9008354e49966`，151行严格、0坏/0重名、151件2,064,144 B逐件SHA256/大小全匹配。另181件全在证据区 `D2B_VALIDATION/`（authoring/日志/runs obj/exe/gch等），不在载荷，载荷外溢0；**整目录不能当干净发布物**。`prep/d2b_review/candidate_tree_sha256.txt` 留档全树332件；运行日志 `results/d2b_candidate_static_audit.log`，退出0。
- **canonical 差异**：载荷151=新报告1+examples新14+canonical136；canonical133逐字节等S4a5，0缺失。RTL16+清单全等，聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`、core `f26d18f7…2976501`。仅3脚本不同：`run_s4a3_ring3_preempt.ps1`、`run_s4a4_if0_enable.ps1` 将 `$outroot` 改回候选根；`run_s4a5_callret.ps1` 改 `$root` 为脚本相对并令 `$outroot=$root`，两行注释同步。仅输出根/注释，无测试期望、断言、阈值或RTL改动；完整差异在 `prep/d2b_review/static_audit.json`。
- **路径/生成物审计**：载荷149文本+2二进制（demo.bin/elf），无临时日志/对象/缓存混入载荷。执行代码未命中旧工作区根；但 canonical 脚本仍大量使用本机已装 Verilator/MSYS、Strawberry NASM/g++、Python 等绝对默认工具路径，载荷内 `D2B_CANDIDATE_REPORT.md`、示例README含作者/用户目录绝对路径（报告自述为示例位置）。故只能判“载荷清单内无旧生成物/旧日志；可执行代码旧根命中0”，**不能判全树无绝对路径或跨机器已验证可移植**；整目录证据日志更不应发布。
- **D1 本轮独立重建**：`prep/d2b_review/run_d2b_d1.py` 只复制候选16 RTL+3源至验证隔离区，自写独立TB、Zig全新编guest、Verilator全新binary/timing构建；固定 Strawberry GCC13.2避免验证侧混链，正式成功实跑。重建平铺 `demo.bin` 3140 B SHA256 `ac405a9c…ff5f9439c5` 与载荷冻结件逐字节同；我方重建ELF 21,056 B SHA `ffd7b5d0…1379eb2` 与候选原ELF整文件不同，但独立ELF32解析全部 `SHF_ALLOC`节type/flags/addr/size/bytes相同、仅 `.debug_info/.debug_line/.debug_str` 非分配调试节不同。整ELF哈希不作跨路径指纹；bin+全分配节+行为才是身份。
- **D1 独立结果**：`prep/d2b_review/check_d2b_d1.py` 实跑 **30 PASS / 0 FAIL**，结果 `results/d2b_independent_d1.{json,log}`。两次仿真均从顶层TXD解出413 B/23行，SHA256 `80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178` 与冻结expected同，含 `XIANLI32 C DEMO PASS`、`CHECKSUM=095C788E`；两次412个RX间隔均1920（仅固定D1流量），frame_err=0，终态complete1 cyc1541708 halted1 sleeping0 wakeable1 exc0 hlt1 iret0，退休87,710行。原始日志 `prep/d2b_review/d1_probe/runs/uart_run{1,2}.log`，各19,764,274 B；自建529 MB编译缓存已清。
- **S4a5 复用与自报区分**：既有 `results/s4a5_4a977ced_independent_check.log` SHA256 `bb086638…b43a6388f` 仍为 **605 PASS / 0 FAIL**；其 manifest 18/18证据日志哈希大小、6/6独立源哈希经 `prep/d2b_review/finalize_d2b.py` 重核全匹配。候选RTL与已验快照全等，且D1本轮实跑绑定候选RTL；**本轮未重跑S4a5 605条，也未独立复跑旧40脚本**。设计原始日志自报S4a5 697/0（rdx字节845）、全回归40脚本38 PASS+2已知历史红（`run_batch4b_s2_selftest.ps1`、`run_s2v2_cpu_directed.ps1`，outer exit1）；验证侧仅核设计raw stdout SHA与摘要一致并阅读日志，均为设计侧证据，不能写成独立697或全绿。
- **两处待整改文档口径**：候选 `examples/d1_c_demo/README.md:157-164` “Every later frame is steady 1920 clocks…steady-state span exactly411x1920”及 `D2B_CANDIDATE_REPORT.md:189-194` “后续每帧严格1920”把固定D1 baseline流量/两帧有界独立证据推广到一般后续帧。D1 412 gap确全1920，但严格时序结论仍限 v3.16：8N1、本组DLL/DLM、FIFO两帧6760条及D1固定流，不外推第三帧/任意流量/板级稳态。建议改成所测D1固定流/片段内为1920，并让报告示例本机路径脱敏为占位参数。主树D2a各文档已按v3.16收口且保留未发布/未提升边界；候选新增README/report须单独限词。
- **正式索引**：`results/d2b_independent_summary.json`、`results/d2b_independent_evidence_manifest.json`及详细 `docs/verification.md` 0.13q。自写审计/重建/检查/封装脚本均在 `verification/prep/d2b_review/`，不调用本地 Qwen、不执行候选代码、未提交 git。D2b 仅隔离候选；root 阶段验收、提升、正式发布仍未发生。

## v3.16 (2026-12-19)：D1 UART TX 自由运行 tick 有界独立时序审查（解析6760条/0 anomalies；实测位格偏差与裕量风险，未改RTL、未签严格实时；D1 root功能阶段接受不变）

- **结论**：自写隔离 UART TB 仅通过公共寄存器总线驱动已签基线 `xianli32_uart16550.sv`（SHA256 `09f3fe24324c59b2102e0d49307ab81e1e4458733e587244a8faa706595761f1`），采集顶层 `txd_o` 两帧20边沿；未 force/层次注值、未改 RTL/冻结包、未跑本地模型。验证侧结论：**TX 起始位对自由运行 baud tick 存在可重复相位偏差；首帧 start 可短 0..D-1 个基础时钟，最坏 `<1/16` 位宽；这是真实时序偏差/接收裕量风险，但不是本组波形的数据误码，也不是严格16D位格。** D1 冒烟功能阶段接受与不签严格 UART 周期保持；是否单独修复由 root/设计按口径决定。
- **实测量化**：有效位宽 `T=16D`（D=0时有效65536，T=1,048,576）。D=1..96 全扫每个相位，首帧 start 低宽 `T-r` 对每个 D 实测到 r=0..D-1 各值；D=65,68,96,127,128,255,256,1000,4095,4096,65535及D=0 的大分频端点模式另测 r=0与D-1。D>=2首帧 start 范围 `[15D+1,16D]`；D=12为181..192、D=65535为983026..1048560、D=0有效65536为983041..1048576。所有16个数据位宽精确T。第一帧 stop 高 gap=`T+1`；D>=2排队第二帧 start=`T-1`，D=1为T；两帧可观测范围之外不推广。首 start→第二 start=`10T-r+1`（D>=2范围159D+2..160D+1），非每字节恒1920；D1原始1920/1912观测保留，但仅其流量/相位切片。
- **采样判断**：名义 `(16k+8)D` 中心参考模型逐位检查全部6760条，20位均正确0x55，无零裕量/越界。第一帧最坏最近边沿裕量 `8D-r>=7D+1` clocks（D=12:85/192=44.27%；D=65535约43.75%，趋近7/16位宽），第二帧最坏 `8D-1`（D>=2；D=1为8）。理想同频中心采样因此不误码；但后沿裕量从约50%缩小最高近6.25个百分点位宽，压紧接收时钟容差，未做真实接收机/频偏/噪声/板级测试，不能宣称任意对端无误码。要求严格16550位格或更宽容差应另开修复切片使 start 满16D；本次不动已签 RTL。
- **证据/成本**：`small`（D1..64，2080条重跑一致性）+`dense96`（D1..96，4656条穷尽相位）+`large`（12分频/取值×两相位，24条）=6760条，`ANALYSIS_RESULT PASS rows=6760`。Verilator 5.054 单线程，既有工具链，无大安装/长跑；本轮早期误用 `--MODE`、重复相位、日志标签及残留自建子进程均已纠正/清理，冻结时只保留复现脚本/TB与正式结果副本。详见 `prep/d1_c_smoke/official_candidate/independent_probe/uart_timing_audit/REPORT.md`。正式 `results/uart_timing_d1_independent_{analysis.log,analysis.json,raw_small.log,raw_dense96.log,raw_large.log,manifest.json}`：manifest SHA256 `e79494c115bc2afeb5274732d70b00c3619e6efcb7e49b9ecae20fcac4870452`、analysis.log `da2659a5a6fff17f5dbc3496c9ce4e34e0d0e64de74ac9cb2bbaf97345369d16`、raw_dense96 `b387830f6364f8b1256dd661a17272a9aebcd63a2b862e5de902d77f0dca8e81`。未覆盖 RXD、不同帧格式/除数运行中改写、第三帧及以后稳态、FIFO关闭流量、IRQ软件可见时延、FPGA/时序签核。

## v3.15 (2026-12-19)：D1 freestanding C smoke `xianli32_d1_c_smoke_ac405a9c` 独立终检 123 PASS / 0 FAIL（验证侧通过；root 于 2026-12-19 14:30:16 已阶段接受该功能切片，仅限该切片，不签严格 UART 周期；D2a 仅同步状态措辞，不改证据）

> **root 阶段裁定备注（2026-12-19 14:30:16 +08:00）**：root 依据独立重编、自写 TB、独立模型、123 项断言、顶层真实 413 字节与协议负控，正式**接受 D1 为功能阶段通过，仅限该冒烟功能切片**；不签严格恒定字节周期/实时保证。验证侧对 mutant 首间隔 1912 cycles 的透明报告保留，root 另要求有边界的独立 UART 时序审查，不预先改已签 RTL；阶段裁定不等于完整 ISA、UART 实时期限或 Linux/FPGA 验收。

- **结论**：验证侧不执行候选脚本，只读清点、隔离 16 RTL/三项源码输入，自行用 Zig 0.17.1 `x86-freestanding-none -march=i386 -O2 -nostdlib -static` 重编 baseline/mutant，自写独立模型、顶层 SoC TB/runner/checker。最终 `python -B verification/prep/d1_c_smoke/official_candidate/independent_probe/check_d1_independent.py` 实跑 **`SUMMARY d1_independent pass=123 fail=0 total=123`**。基线/mutant 的正确 413 B ASCII、正常 HLT 终止与独立模型一致；未发现本次实跑可复现的 RTL 功能红。D1 对 S4a5 16 RTL 零改动，只证真实 C 冒烟，不证通用 C、完整 ISA、异常/中断/分页、严格实时 UART 或 Linux/FPGA；root 已于 2026-12-19 14:30:16 阶段接受为功能阶段通过，仅限该 D1 冒烟切片且不签严格 UART 周期（见上方裁定备注）。
- **审计/隔离**：原件 `build/c190_demo_c_smoke_cloud` 只读清点 3866 文件、12857530059 B；`src/demo.c ee008b37…38241`、`src/boot.S b8abd4b4…0501c`、`src/link.ld 2a4139f0…a7d73`，冻结 `demo.bin ac405a9c…f9439c5`、`demo.elf f4c76179…87173`，设计报告 `d60b1121…16ec3` 仅作待验陈述。重算已签 S4a5 `SHA256SUMS.txt 4a977ced…fca9c`；候选 `proj/rtl` 与基线 16 文件逐字节相等、core `f26d18f7…76501`，仅将基线权威 RTL/源码复制到验证侧 `isolated/`，未导入候选脚本或预编输出。重编 baseline 平铺 bin 与冻结件逐字节同（3140 B），ELF 只 debug 三节不同；独立 mutant 仅 `g_seed 0x12345678→0x12345679`，与候选 mutant bin 恰同（`5a0ebbb4…9adc9`，仅第 `0xbc8` 字节差）。详见 `prep/d1_c_smoke/official_candidate/independent_probe/README.md`。
- **探针矩阵**：`tb_d1_independent.sv` 顶层 pin-only、无 force/层次注值，解真实 TXD 8N1、退休 trace、IRQ/异常和终态；Verilator `--binary --timing --build-jobs 2` 只编隔离 RTL+自写 TB；未启动本地 Qwen/QEMU/Linux。实跑独立 baseline 两遍、独立 mutant 两遍（一次自编 exe 原跑，一次同 exe 与自编 hex 直接复跑），各 413 B、`complete=1/frame_err=0/halted=1/sleeping=0/wakeable=1/exceptions=0/iret=0`，唯一 HLT 是 final；同型两次 canonical 完全一致，排除随机墙钟页脚。另有错误期望长度 412 的协议负控必须不报 complete（只证 checker 门，不是 RTL 负控）。
- **独立结果**：baseline checksum `0x095C788E`/UART SHA256 `80e2afbc…d4d178`，mutant `0xFF364494`/`5e453f82…6cecbf9`；与手算模型相符。真实总退休 baseline 87710=内核87693+复位stub16+实→保护过渡1，mutant 87910=87893+16+1；过渡记录报新CS而旧EIP，复位/REP内部迭代已按真实语义单独核对。静态内核 965 条/2481 B，命中 954 条(98.86%)/2461 B(99.194%)，11 条未命中为 padding/未走路径；14/14 函数入口、12/12 直接 CALL 边、59/59 静态条件分支被观察到，其中50个双向，含 `0x947` 间接分派；这是 guest 指令/字节覆盖，不是 RTL 代码或翻转覆盖。
- **UART 顶层观察**：baseline 两遍全部 412 个字节间隔一致 1920 cycles；mutant 两遍均首个间隔 1912、之后 411 个为 1920，字节/帧全部正确且重复确定。读隔离 RTL 的归因假设为起始位不等自由跑 baud tick 造成首 bit 相位偏短，未改 RTL、未穷尽 PIT 相位或 UART 配置，不能宣称严格每字节恒 1920；数据完整性通过，此 8 cycle 首间隔相位差如实交设计/root 裁定，不放大成数据错也不隐藏。设计负责人只读复核确认同一机制（`xianli32_uart16550.sv` 自由运行 tick、`TX_IDLE` 启动不锁相、`TX_ACTIVE` 第 16 tick 送首数据位），工程上判为已知 TX 时序近似、非此处数据错误；root 已另要求验证侧有边界独立时序审查。
- **证据/自纠**：早期独立模型/checker 过约束（objdump续行致965误计970、PIC初始化占位、过渡EIP、REP末次EIP前进、store可见差、长指令截断、UART间距）均据原始 trace/源码核实为验证侧问题并改之；最终无未解功能红。正式证据 `verification/results/d1_c_smoke_ac405a9c_independent_check.log`（SHA256 `c9e406b4…cd67dc`）、`.json`（`26447446…4978`）、`..._evidence_manifest.json`（21条，`3887d661…62450a`）；原始模拟日志 `results/d1_c_smoke_ac405a9c_independent_*.log`。探针 README 列复现、完整哈希、自纠及限制；文档为叙述性记录，不在自指证据清单内。未验证其它编译器/优化、异常/中断/用户态/分页/缓存/等待状态、任意 UART/PIT 配置、完整 x86、Linux/FPGA。

## v3.14 (2026-12-19)：S4a5 只读候选 `xianli32_s4a5_callret_4a977ced3acb` 独立实跑 605 PASS / 0 FAIL，root 已阶段验收

> **root 阶段验收备注（2026-12-19 13:28:34 +08:00，据 root 在主树 `docs/verification.md` 的正式记录同步；冻结包、RTL、独立探针、原始日志和证据清单不改）**：root 已亲读独立 checker 与 evidence manifest，并现场重算核验 `check.log` SHA256 `bb086638b3567a1962f600bfd876de6d3d1cbfa465c4d87998ba334b43a6388f`、evidence manifest SHA256 `f55aabe3980e8bd496084e2140359f5f2bf495d54cc04a3ae82f224283d47135`、候选 `S4A5_MANIFEST.json` SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4` 与验证侧报告一致，末行 `SUMMARY s4a5_independent pass=605 fail=0`。root 正式裁定：**接受只读候选 `xianli32_s4a5_callret_4a977ced3acb` 为 S4a5 阶段增量「o32 保护模式平坦形态下所列 CALL/RET 族的真实外部 PIT→8259→CPU 中断交付、内部命中与两例边界、两项负控」阶段验收。** 相对 S4a4 零 RTL 改动，独立证据支持既有 RTL 在所列向量中的行为，不表示新增 RTL 功能，也不代表完整 S4a5、完整 CALL/RET、所有特权级/边界、REP/缺页、嵌套/异常/spurious IRQ、Linux 或 FPGA 已验证；legacy 返回契约仅沿既有范围。主树验收记录见 `docs/verification.md` 0.13n、`docs/milestones.md`、`docs/isa_gap_audit.md`、`docs/s4a5_callret_contract.md`。

- **结论**：验证侧自写顶层 SoC guest/TB/runner/checker 隔离编译实跑 `SUMMARY s4a5_independent pass=605 fail=0`。独立验证通过后 root 已于 2026-12-19 13:28:34 阶段验收，范围见上方备注。设计自报 697/0、旧全量 38 通过+2 历史红及其日志均未计作独立证据，未执行候选包脚本。独立结论只限本包实跑向量，不外推完整 S4a5、完整 CALL/RET、所有特权级/边界、通用流水线原子性或 Linux/FPGA。
- **只读与隔离**：实测候选 **254 文件全只读**；相对 S4a4 新增 19、删除 0、公共变更 37（非 RTL 日志/runner 等），**16 RTL 逐字节零改动**、RTL core `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`。重算外层 manifest SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`、新文件清单 SHA256 `4ac73aaae57c7d650aaf2fde98e038b05e9091f57d2bb4185369ef13879d52c2`、聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`；`audit_bundle.py` **17 PASS / 0 FAIL**。仅复制 RTL 到验证侧 `isolated_rtl/` 后编译，GCC13、`--build-jobs 2`，全程未调用本地 Qwen；自有 obj/trials 已清理。
- **自写资产**：`prep/batch4b/s4a5/official_candidate/independent_probe/{README.md,s4a5_guest.asm,tb_s4a5_independent.sv,run_s4a5.py,check_s4a5_independent.py,audit_bundle.py}`。无 force、无层次激励；顶层 UART 8N1 RX 与真实退休 TRK/TR3/IACK/PIT/PIC 端口观测交叉。复现见探针 README；`run_s4a5.py all` 会重写结果，只复查应直接对已冻结 raw 跑 checker。
- **真实 CALL/RET 正例十二个**：E8、FF2_REG、FF2_MEM32、9A（CPL0 远）、C3、C2 小/大立即数、CB、CA 小/大立即数；其中内部命中 10 例，边界仅 FF2_MEM32 与 9A 各 1 例。均真实 PIT→8259 IRQ0，147B UART/`complete=1/halted=1`，handler 提交端口20序列 `[0b,0a,20,0b,0a]`，pre ISR/IRR=01/00、post=00/00；十二例逐一 `IACK < 真实 PUSHAD 入口 <= 真实 EOI < IRETD`，终签与 F 帧、顶层 RX/TRK 核验一致。E8 count `0x84`：边沿9、PICINT18610、IACK18623、入口18797、EOI19187、IRETD51031、target 18621 已早于 IACK。FF2_MEM32 边界：IRETD52067 < target首退休52102；9A 边界：IRETD50436 < target首退休50486、saved CS=8；两目标均此前未执行、以后恰一次。CPL3 saved CS=1b/SS=23/EFLAGS=3202；CPL0 saved CS=08或30/EFLAGS=0246；同特权 CPL0 的 raw SS/ESP `FFFFFFFF` 是 guest 的 N/A 标记非硬件值。正例返回用户沿用本核既有 legacy `HLT;HLT` 契约，非公开 x86 通用黄金。
- **负控两例**：`NEG_PENDING_IF0_CPL0` count=0x1e，到期/PICINT=18273/18274，PIC ISR0/IRR1/INT1 真挂起；IF全程0，无IACK/EOI/F/异常/IRETD，到期后真实用户 INC退休18376，仅58B Z，`magic=53343501/irq0/eoi0/callee0/progress1/ESP3f000`。`NEG_NO_PIT_CPL3` 未编程 PIT、仅复位边沿9、无PICINT，IF1，真实 INC退休18597，无IACK/EOI/F/异常，仅58B Z，`magic=53343501/irq0/eoi0/callee1/progress1/EDIca11ca11/ESP30000`；TB `iret=1` 为外圈返用户，不是 IRQ handler。仅证观测窗内无凭空中断，未测之后 STI/POPF 解除延迟。
- **证据与局限**：`results/s4a5_4a977ced_independent_{check.log,build.log,bundle_audit.log,cases.json,evidence_manifest.json}` 与 14 份 `..._<CASE>.log`；check SHA256 `bb086638b3567a1962f600bfd876de6d3d1cbfa465c4d87998ba334b43a6388f`；evidence manifest SHA256 `f55aabe3980e8bd496084e2140359f5f2bf495d54cc04a3ae82f224283d47135`（18日志/元数据+6探针文件，含本说明）。初版 checker 误红均为验证侧过约束/笔误，经日志与 guest 核实修正，最终无真实 RTL 红，早期诊断保留在探针 README。未测：其它 CALL/RET 边界或另一特权级、REP/缺页/页保护边界、stale EOI/TLB shootdown、异常/DF/嵌套/spurious IRQ、通用时延或完整 Linux/FPGA。冻结包、设计测试/日志未改。

## v3.13 (2026-12-19)：S4a4 候选 `xianli32_s4a4_sti_4a977ced3acb` 独立通过，root 已阶段验收

> **root 阶段验收备注（2026-12-19 11:35:41 +08:00）**：root 已亲读独立 checker 与 run_manifest 摘要，确认 G3 新旧核同一 guest/TB 差分清楚：新核 saved EIP `0x217=g3_next` 在返回后才提交，旧核 saved `0x21d` 且 `g3_next` 已在交付前执行；G1/G4 标准影子保持，NO_IF/NO_PIT 负控成立。正式裁定：**接受只读候选 `xianli32_s4a4_sti_4a977ced3acb` 为 S4a4 阶段增量「合法 STI 的 IF 0→1 一指令影子与 IF 已 1 不新建影子（真实 CPL3/IOPL3 + 真实 PIT）」阶段验收。** 本次仅 `xianli32_core.sv` 条件修正有独立差分支持，证据限本包所列向量；legacy POPFD/IRETD 与混合场景只作观测，不判红、不作公开 x86 通用黄金；NO_IF/NO_PIT 等未直接读 PIC 内部，按顶层观测范围成立；不外推完整 S4a/S4b、4B、Linux、FPGA。冻结包、RTL、设计测试、原始日志和 manifest 均不改。

- **结论**：验证侧独立顶层 SoC 自写探针 checker **254 PASS / 0 FAIL**。未发现本组向量可复现的新 RTL 功能失败；仅证候选主修复与有限边界，不冒充完整 S4a/S4b、4B、Linux 或 FPGA。root 已阶段验收，范围见上方备注。
- **实算纠正来信**：冻结包实测 **235 文件全部只读**、隔离副本逐字节相同，`audit_bundle.py` **15/0**。manifest SHA256 实测 `ca0b8a492d78444f29b72c871e7d7d796be39845287b1d81e830c52a51bf9ce0`；新文件清单实测 `d7974530283bc85ae9e784f12f1ef148bc7894f25eb96e7ae8a9272d2f6c6ba1`（来信 `5d1cd528…`/`59c1eef7…` 实际是旧 S4a3 文档值）。聚合 `4a977ced…fca9c` 匹配 `rtl/SHA256SUMS.txt`，16 RTL 与18新/替换文件全部哈希匹配。**非零 RTL 改动**：仅 `xianli32_core.sv` 相对 accepted S4a3 改变（新 `f26d18f7…172976501`，旧 `20ae960e…639c4c`），余15 RTL逐字节同。证据 `results/s4a4_4a977ced3acb_independent_bundle_integrity.log`。
- **独立探针**：`prep/batch4b/s4a4/official_candidate/independent_probe/{tb_s4a4_independent.sv,s4a4_guest.asm,run_s4a4.py,check_s4a4.py,audit_bundle.py,README.md}`。无设计 TB/asm/runner 派生、无 force/层次激励；顶层 UART TX 8N1 解码 + 真实提交 trace 交叉，隔离副本编译。
- **主差分**：G3 真实 CPL3 `MOV SS; STI(IF已1)`、真实 PIT0→8259 IRQ0 自算周期1424。新 RTL entry2377/EOI7240/E7657/IRET7815，saved EIP `0x217=g3_next`、EFLAGS `0x3202`，紧邻条在 IRT 后才提交，progress=1。同镜像同TB旧核 entry2412/EOI7275/E7692/IRET7850，saved `0x21d=g3_resume`，`g3_next` 已先执行，晚一指令窗/35 clocks；两核最终14679cyc/712traces同。修复目标外部差分成立。
- **正向/负控/legacy**：G1 ring3 `STI(0→1);INC` saved `0x217=g1_resume`、INC先提交后抢占；G4 `MOVSS;STI(0→1);INC` saved `0x21d=g4_resume`、INC恰一次，二层不叠不漏。每个真实IRQ恰一次entry、一次已提交 EOI `OUT 0x20,AL=0x20` @handler EIP `0x138`，EOI严格早于E及IRETD 575clocks；未直接读PIC内部ISR/IRR。NO_IF：timer true pending、IF0全程，2000次真实进度、152784cyc，仅终签18B，irq/eoi=0；NO_PIT：IF1、未启PIT，1024进度、82275cyc，仅终签18B，irq/eoi=0。LEG_POPFD/IRETD仅记录本核保留额外一条近似非黄金。GP CPL3/IOPL0 STI：一次真 `#GP(0, saved_eip=0x210)`、入口EFLAGS=0x0002、无faulting STI提交、正常回user progress1；随后晚一拍交付与保留 IRETD legacy 混淆，只作观测不判红/不作隔离黄金。
- **最终证据/命令**：`results/s4a4_4a977ced3acb_independent_{check.log,G3,G3OLD,G1,G4,GP,LEG_POPFD,LEG_IRETD,NO_IF,NO_PIT}.log`、`_run_manifest.json`、`_run_console.log`、`_evidence_manifest.json`。check SHA256 `d2235bc394ebacca33ec3113d1f0e4b422ce60bcd454db6be7c2d6f30f19c7c6`；run manifest `b11e60236bbc173e39b537468f014d204ff5291ec024cbfa07c3b012e709a66b`；evidence manifest `ad84a150e7c3c0d0f3f022c62f87763bbca8cc5250bb8c07a69aaa0f55235bb4`。正式重跑命令、九例表、自纠与未覆盖项见独立探针 README；初版 checker 误红均为验证侧自纠，不计 RTL 红。未外推到 CALL/REP/缺页边界、ring0 IF已1外部沿、16位 POPF/IRET、NMI/其它IRQ/嵌套/spurious、分页抢占、真实Linux或FPGA。冻结包/设计测试/原始设计日志未改。

## v3.12 (2026-12-19)：S4a3 候选 `xianli32_s4a3_ring3_c5b2be1466fe` 独立通过，root 已阶段验收

> **root 阶段验收备注（2026-12-19 11:02:29 +08:00）**：root 已亲读独立 `check.log`（372 PASS / 0 FAIL）、六例真实结果和手算边界，正式裁定：**接受只读 bundle `xianli32_s4a3_ring3_c5b2be1466fe` 为 S4a3 第一增量「CPL3 IF1 普通指令边界多拍 PIT/PIC 真实抢占」阶段验收；RTL 零改动证据包，仅限独立已证范围。** 独立最终日志 SHA256 `d993be44d462f603740a33d5efeb09a781c0194ff0264584f777cb7f88b45837`，manifest SHA256 `904d3e90c3e67cf43ddcb5260068f938cdde14b281ac197746b4b5d0ba14ff0b`。PENDING 揭示真实短周期实时性边界：不判 RTL 红，不宣称通用有界延迟。POSTEOI 证明 EOI 后、`IRETD` 前新挂起保留并交付；NO_IF/NO_PIT 负控成立。验证侧自写采样/本核行为不是公开 x86 通用黄金或完整架构达标证明；不外推任意指令/REP/缺页边界、完整 S4a/S4b、4B、Ring3 页保护、通用实时性、Linux 或 FPGA。冻结包、设计测试、独立原始日志与 manifest 不改；当前待命：设计侧在隔离候选修复 IF 已 1 时 STI 误建影子，新候选冻结后再独立验收。

- **结论与证据级**：只读冻结包 `snapshots/xianli32_s4a3_ring3_c5b2be1466fe`；验证侧独立顶层 TB/guest/runner/checker 实跑 **372 PASS / 0 FAIL**，未发现本组向量可复现的新 RTL 功能缺陷。验证侧独立通过后，root 已阶段验收接受，范围见上方备注；仅限真实 Ring3 timer IRQ 抢占/PIC-PIT/短周期边界小片，不冒称完整 S4a/S4b、4B、Linux 或 FPGA。
- **只读/隔离/零 RTL 改动**：`verify_bundle.py` **23/0**；清单 SHA `5d1cd528…6627e791`，215 文件只读，16 RTL 与 S4a2 逐字节相同，聚合 SHA `c5b2be1466fe…336f2bcae`；3 新设计文件清单 SHA `59c1eef7…97e3894`，199 共同文件同旧包。仅在验证侧隔离副本编译，冻结包与设计日志未改。证据 `results/s4a3_c5b2be1466fe_independent_bundle_integrity.log`、`_build.log`。
- **独立自写资产**：`prep/batch4b/s4a3_ring3/official_candidate/independent_probe/{tb_s4a3_independent.sv,s4a3_user.asm,run_probe.py,check.py,README.md}`。真实 SoC 顶层引脚观测 UART/状态；无 force、无层次激励、不派生设计 TB/程序；只为观察实际提交的 OUT/IN，把新 TB 的提交追踪扩大到全部 CPL0。RTL 零修改。
- **正向主证据**：自算周期、真实 PIT0→8259 IRQ0、Ring3 IF1 长循环。`MAIN` period32768，实际 IRQ entry `33773/66460/99228/132007`（4 次 EOI，trace 共 5 条 IRETD 含末次软件中断返回），真实退休用户进度 store 末值 `[0,85,174,262]`、总263、末次 IRQ 返回后余1次初始化；`MAIN5` period36864，5次 entry `37805/74654/111514/148390/185250`（5 次 EOI，6 条 IRETD），进度末值 `[29,150,270,391,512]`、总513。所有窗口非空且返回后 EAX 仍推进，最终 `INT 0x80` 交付有效用户签名。用户返回仅在 handler 后恢复，不把设计的计数器/标记直接当提交。
- **入口/EOI 真实退休核对**：每帧 handler 入口 CS8/SS0x10/EFLAGS0x93/EIP0x110、内核栈，保存用户 CS0x1b/SS0x23/EFLAGS0x293/ESP0x30000 与正确 GPR/TSS。按真实提交 trace 验证 PIC 初始化、入口 ISR/IRR 采样、每帧恰一次 `OUT 0x20,0x20` 且先于 `IRETD`/UART出口报告；`MAIN/MAIN5/PENDING/POSTEOI` 实际 EOI 各 `4/5/4/2` 次，负控均0次。原始引脚 A1/A2/UART 串行与提交 OUT/IN 相互核对，非固件自报。
- **边界**：`PENDING` period10000，handler约21417–21468拍长于周期，每帧 pre/post-IRR=1，EOI后保留新 tick；返回后仅 `192/204/193` 拍再次抢占，用户 EAX 在四个窗口均为54（总末初始化后55），5 IRETD/4 entry/4 EOI。是短周期下真实进度停滞的**实时性边界观察**，不判 RTL 红，不保证广义实时性。`POSTEOI` period20000、2次：首帧真实新 tick `60751` 在 post-IRR 读 `60474` 与 EOI `60184` 之后、IRETD `62353` 之前到达；返回 `62353` 后192拍再 entry `62545`，第二帧 tick `80751` 早于实际 EOI `81844` 置位并在 EOI 后保留，末屏蔽后 IRR1/ISR0、无第三交付。分别覆盖 EOI 后新挂起不丢、EOI 前挂起不丢不重。
- **负控**：`NO_IF` 全程 IF0，用户窗口真实 timer 终端190次，pending IRR1/ISR0，却无 IRQ entry/handler I/O/EOI，用户正常推进并 INT80；`NO_PIT` IF1 但无 PIT使能且 PIC mask，无 entry/EOI，用户3000步后正常 INT80。无 IF 或无周期时钟不凭空进中断。
- **证据/最终哈希**：`results/s4a3_c5b2be1466fe_independent_check.log` SHA `d993be44d462f603740a33d5efeb09a781c0194ff0264584f777cb7f88b45837`（372/0）；`_independent_run_manifest.json` SHA `904d3e90c3e67cf43ddcb5260068f938cdde14b281ac197746b4b5d0ba14ff0b`（六例 MAIN/MAIN5/PENDING/POSTEOI/NO_IF/NO_PIT）；各 `_<CASE>.log` 与 `_events.log` 同目录。首版检查器6个误红均验证侧过约束/笔误自纠，不计 RTL 红。命令/矩阵/未覆盖见 `prep/batch4b/s4a3_ring3/official_candidate/independent_probe/README.md`。
- **未覆盖不冒称**：未测 CLI/IF0 挂起后经 STI/POPF 交付、CALL/REP/缺页边界抢占、页保护异常/Ring3缺页、NMI、其它 IRQ 线/从片/spurious/优先级嵌套、完整 PIT极限。S4a2 Ring0 的有限观察不等于这些均已测。冻结包、设计测试和旧日志不改。

## v3.11 (2026-12-19)：S4a2 增量 `c5b2be1466fe` 独立验收通过（RTL 零改动；仅真实 SoC 唤醒与 CPL3 HLT 小片）

> **root 阶段验收备注（2026-12-19 09:47 +08:00）**：root 亲读独立 `check.log`（83 PASS/0 FAIL）、manifest 与 A_soc 顶层原始日志，确认四轮真实 RX `1/2/3/4`、睡眠区间和 5 次合法 HLT 提交。正式裁定：**接受 `xianli32_s4a2_soc_c5b2be1466fe` 为 S4a 第二阶段增量「真实 SoC 时钟唤醒 + CPL3 HLT 异常」阶段验收，仅限本次已证小片。** 顶层无独立 ack 口只写已知观测限制，不把内部计数冒充顶层；legacy `halted_o` 中间拍语义与 B2 三级 `#NP(0x6A)→#DF` 沿用本核既有 Batch4A 契约，仅限本核而非公开 x86 两级黄金。冻结包、设计测试、独立原始日志和已归档 manifest 均不改；验收不外推完整 S4a/S4b、4B、Ring3 页保护抢占、Linux 或 FPGA。

- **对象与完整性**：只读 `snapshots/xianli32_s4a2_soc_c5b2be1466fe`，验证侧隔离副本编译。`prep/batch4b/s4a2/official_candidate/verify_bundle.py` 实跑 **17/17 PASS**：202 文件、只读、16 RTL 与已签 S4a1 `xianli32_s4a_core_c5b2be1466fe` 逐字节相同、聚合 SHA256 `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae`；core `20ae960e…0639c4c`、soc `6241383d…b0511ec` 与清单一致；4 新测试源清单原始 SHA256 `b76d88ff…c3ce28d6`，副本字节全等。只新增验证证据，RTL 未改动。
- **自写独立探针**：`prep/batch4b/s4a2/official_candidate/independent_probe/{tb_s4a2_soc_independent.sv,s4a2_soc.asm,tb_s4a2_priv_independent.sv,b1_priv_hlt.asm,b2_priv_hlt_df.asm,run_probe.py,check_independent.py,README.md}`；不是设计测试副本，期望由自有清单/手算/本核契约给出。实跑 checker **83 PASS、0 FAIL**，未发现本组向量的新 RTL 功能缺陷；设计自测仅作输入证据，不代替独立探针。
- **A 真实 SoC（纯顶层观测）**：`WAKEABLE_HLT=1`，顶层 UART 收 `'1''2''3''4'`，RX 完成周期1922/4077/6637/9197、间隔2155/2560/2560（稳态2560=640*4与自写PIT手算一致，首间隔短因初始化期PIT已跑）。四段睡眠 `[1427,1428]`长1、`[2016,3583]`长1567、`[4171,6143]`长1972、`[6731,8703]`长1972，共5512互斥、无重叠；trace 5次HLT提交=循环4次@0xAD+最终内核CLI HLT@0xB8，末态 `halted=1 sleeping=0 wakeable=1`。无 force、无层次引用。**边界**：SoC 顶层无独立 ack 输出口，不以内部计数器冒充顶层引脚证据；顶层四次UART进展、精确稳态间隔、四段睡眠与HLT trace共同证明四轮独立唤醒，该接口限制不判功能失败，不声称直接观测了单拍 ack。
- **B1 CPL3 HLT**：唯一条 `#GP(13,0) saved_eip=0x10B7`；TSS 切栈入口 ESP=`0x8EFE8`，24字节帧 `[0,0x10B7,CS0x1B,EFL0x3202,oldESP0x7000,oldSS0x23]`，七 GPR 原值；无 HLT 提交 trace、`hlt_commits=0 sleeping=0 sleep_cycles=0 ack=0`，handler 计数增一后 IRETD 返用户写 `sig=0xB1A5`。legacy `halted_o` 中间拍1次高不算提交。
- **B2 交付升级**：恰三条异常接受 `#GP(13,0)`→派生`#NP(11,0x6A)`→`#DF(8,0)`，saved EIP 均 `0x10B7`；唯一 HLT 提交为合法 ring0 DF handler 最终 HLT@`0x113E`，用户 HLT 零提交、sleep/ack 均0、handler 未重复、帧/GPR正确并写 `sig=0xB2A5`。该三级序列及派生错误码0x6A沿用本核既有 Batch4A 契约，不等同公开x86通用两级模型；legacy halted 瞬态亦不当提交。验证侧未发现多提交/误ack/真功能失败。
- **证据**：`results/s4a2_c5b2be1466fe_bundle_integrity.log`、`_independent_A_soc.log`/`_B1_priv.log`/`_B2_priv.log`、`_independent_check.log`（SHA `2e155806…7e3af27d`）、`_independent_manifest.txt`（SHA `120f519c…a60c3b39`，含源码/构建/结果哈希）。自纠：验证侧宏展开、B1 handler清err栈平衡、B2 DF错误槽假设，均自有探针问题已修，不记RTL红。详细命令/矩阵/未覆见独立探针 README。**不外推**完整 S4a/S4b、完整4B、Ring3页保护抢占、FPGA或Linux；本包供root阶段裁定。

## v3.10 历史：S4a 可唤醒 HLT 小片 `c5b2be1466fe` 独立验收获证

- **对象与结论**：只读 `snapshots/xianli32_s4a_core_c5b2be1466fe`，16 RTL 哈希全匹配，core `20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`。验证侧自写保护模式 CPL0 门铃程序、独立总线/休眠/中断台实跑；结论只限此小片：标准正例6/6，3条基线实现特定近似实际观察但不计标准通过，旧参数关闭控制通过；未发现新真RTL缺陷。全套设计自测复现只归设计真值复核，不可替代独立期望。
- **标准正例6条**：S1普通IF1 HLT休眠后被外部中断精确8拍唤醒(savedEIP0x1107)；STI(IF0→1)、MOV SS、POP SS各自文档化影子，挂起在HLT边界交付且一次ack(savedEIP next 0x111f/0x113c/0x1156)；普通非影子HLT有挂起时先pending-first(savedEIP=HLT地址0x116c、休眠0拍、无HLT提交trace)，返回后原HLT再睡且精确8拍后自动唤醒(saved0x116d)。整体 `cfg=1 acks=9 auto_wake=2 sleep_cycles=22 hlt_traces=9 ack_bad=0 overlap=0 cfg_bad=0 halted=1 sleeping=0 parked=32 handler_count=9 progress=11111119`；checker `standard_positive=6 implementation_specific_observed=3 checker_pass=24 fail=0`。
- **实现特定旧近似不当标准通过**：POPFD IF0→1后HLT实得返回next0x118a，严格pending-first应为HLT地址0x1189；IRETD返回到IF1紧邻HLT实得next0x11b1，标准地址0x11b0；STI时IF已1(注入于该STI退休后)紧邻HLT实得next0x11c8，标准地址0x11c7。三条符合设计声明保留的基线S_TRACE近似，仅单列观察。IF0终态停驻时TB挂起未ack；`cfg=0` 第一条IF1 HLT即终结停机，acks0/sleep0/halted1。实模式明确为设计偏差且未实跑，不计覆盖。
- **自纠与证据**：调试期验证侧引用不存在dut.regs_q、手工IRETD压帧顺序错且汇编器把push dword 8符号扩展成0xFFFFFFF8，均自有程序问题已修，不记RTL红。源码/矩阵/哈希/缺口 `prep/batch4b/s4a/official_candidate/independent_probe/README.md`；结果 `results/s4a_core_c5b2be1466fe_independent_{wakeable,legacy_cfg0,check}.log`。不外推完整S4a、M4、Ring3/Linux。

## v3.9 历史：S3a-1 草案 `dc5aeadb` 独立验收报告；root 裁定 draft 阶段验收(不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片)

> **root 正式裁定补记(2026-12-19 08:25 +08:00, 08:30 稳定化措辞)**: root 亲核官方最终汇总、适配审计、manifest 与锚点哈希后, **接受只读草案 `snapshots/xianli32_s3a1_draft_dc5aeadb` 的 draft 阶段验收/阶段签核**, 范围严格限于冻结包已列假设与向量, 无未解释 RTL 功能红; 原冻结快照、`DRAFT_NOTICE.md` 与原测试一字节不改。以下 v3.9 是验证侧原始收口报告, “非签核”是验证侧谨慎口径, 现由 root 作上述 draft 阶段裁定。必须并列: (1) 官方独立实跑冻结原包 36 脚本 = **34 PASS + 2 预期旧架构红**: `run_batch4b_s2_selftest.ps1` 旧 guest 无刷新 `OBS_SIG bad0f00d`; `run_s2v2_cpu_directed.ps1` **51/52**, 唯一失败旧无缓存假设 `PTE读次数>=3`。两条均不是无法解释的 RTL 缺陷, **不计入绿**, 原始红日志保留。 (2) 官方实跑**适配版 725/725 PASS、兼容版 56/56 PASS**; 故意漏刷负控仍红(`bad0f00d`); 适配 diff 仅刷 20 行、加只读 TLB 观测与计数关系, 原功能断言未删。 (3) 官方自有旧矩阵 **73/73**、MMU/TLB 探针 **75/75**、core 集成 **32/32**、替换/优先级 **96/96**、SoC/外设 **131/131** 全过; 官方重编实跑设计冻结入口 TLB 单元 1647 + MMU 定向 1141 + CPU 级 46 + S2 适配 725 + S2v2 兼容 56 零失败, 其中自测真值仍属设计方。 (4) **明确未覆盖**: 非形式化证明; 替换/同拍/异常路径非穷举; ASID/PCID/PAE/4MiB/A-D/ring3 页保护/可唤醒 HLT/DMA 一致性/真实 Linux/FPGA 综合未完成; CR2 跨页与多写回滚仍披露为契约限制。锚点: 顶层 `SHA256SUMS.txt` `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`; `results/s3a1_draft_dc5aeadb_frozen_regression_sweep_summary.txt` `826dd5c4ad814a953e1bdd3260755dc0a42fd2de2ccbe3ed2d9ce627b2000883`; `results/s3a1_draft_dc5aeadb_adaptation_diff_audit.txt` `6f4a189b152d5fd30a9cfd1a1c77f5a6bfeea72acd59ce5bfc630786ea6ded40`; `results/s3a1_draft_dc5aeadb_independent_manifest.txt` 清单含80条SHA256文件项(不是216条); 头部说明行随刷新变化, 最终行数与清单自身SHA以当前文件现算/验证侧发布为准。

- **冻结对象与证据入口**：只读 `snapshots/xianli32_s3a1_draft_dc5aeadb` 及验证侧隔离副本，未改 RTL/设计测试/旧日志，未接触 S3a 进程。最终列表 `prep/batch4b/s3a1/independent_probe/{README.md,make_manifest.py}`，哈希总清单 `results/s3a1_draft_dc5aeadb_independent_manifest.txt`，本文与 `../docs/verification.md` 同步为最终口径。证据类别是独立实跑，不把设计断言当验证侧独立真值。
- **冻结包脚本全量独立重跑**：对隔离副本执行包内 `scripts/run_regression.ps1`，实际列出 **36 个脚本：34 PASS、2 FAIL**。全部逐脚本日志在 `results/s3a1_draft_dc5aeadb_frozen_regression_logs/`；完整汇总 `results/s3a1_draft_dc5aeadb_frozen_regression_sweep_summary.txt`。两条红灯均为旧无缓存假设在真实 TLB 上的预期旧红，不是未解释的 RTL 功能失败。
- **预期旧红1**：`run_batch4b_s2_selftest.ps1` 用未适配旧 guest，改页表后不刷新，尾部 `CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`。适配版 `run_s3a1_s2_tlb_adapt.ps1 -Rebuild` 在本轮重编实跑 **725 CHECK PASS/0 FAIL**。`results/s3a1_draft_dc5aeadb_adaptation_diff_audit.txt` 记实 diff：原汇编到适配版只新增20行刷新指令（同值CR3重载、多处INVLPG），TB只改名、加只读TLB观测与输出，不改功能期望。故意漏刷的适配 guest 负控仍输 `bad0f00d`（`results/s3a1_draft_dc5aeadb_noinvalidate_raw_red.log`），证明检查仍能抓陈旧翻译，不是删断言求绿。
- **预期旧红2**：`run_s2v2_cpu_directed.ps1` 汇总 `checks_passed=51 checks_failed=1`，唯一红 `CHECK FAIL: PT0[0x80] read count >= 3`；映射写、故障回滚、#PF err/CR2/EIP等51条功能断言全过。TLB兼容版 `run_s3a1_s2v2_cpu_compat.ps1` **56/0 PASS**，观测 `MONITOR_TLB vpn=00080 pte_reads=1 tlb_fills=1 tlb_lookups=7 tlb_hits=6 tlb_misses=1`；只把旧每访问重走表计数换成 fill/hit 计数关系，其余功能断言不改。两条适配结果单列，不冒充未改原脚本通过。
- **其余独立实测全绿**：自有旧矩阵 M1 12/12、M2 37/37、PM 14/14、IRQ 10/10=73/73；自有独立探针 MMU/TLB 75项、core集成32项、替换/优先级96项均0失败；独立SoC/外设 t1 35/35、t2 51/51、t3 40/40、moffs 5/5=131/131；冻结包入口本轮由本侧重编实跑 TLB unit1647/0、MMU directed1141/0、CPU directed46/0、S2适配725/0、S2v2兼容56/0。不同层/单位/断言数不可加总成统一覆盖率；设计断言即使独立重跑仍只是复核实现符合设计自测，不是独立真值重写。
- **评审Q1-Q4与强不变量边界**：Q1 16项全相联/满项/第17 VPN轮转，Q2 INVLPG选择性失效+保留无关项/CR3/PG刷新+命中重查，Q3失败walk/abort/flush/最后写总线错等零新项且保旧暖项，均有上述自写台与core级探针针对列出向量的动态证据，含列出的同拍fill/invlpg/flush优先级；未形式化证明，未穷举全部异常入口或所有并发竞态。Q4跨页写CR2/多写回滚只按调研档案披露范围限制，不写成已证实缺陷或普遍SDM等价。详见 `prep/batch4b/s3a1/independent_probe/README.md`。
- **最终结论与建议**：可按 **S3a-1 draft 阶段性独立验收** 收口，未发现新的未解释 RTL 功能失败；root 随后已正式裁定 **draft 阶段验收/阶段签核**, 并要求按本节开头补记并列原包两条预期旧红、适配版与兼容版通过与负控仍红、官方自有套件及冻结入口重编结果; 原测试/原日志不改。**该裁定不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片**, 不代表完整 S3a、4B、Ring3 页保护全矩阵、TLB 性能、FPGA 综合或真实 Linux 通过。下方 v3.8 及更早为历史，不再作为现状。

## v3.8 历史(2026-12-19 08:10，已被 v3.9 取代)：S3a-1 草案 `dc5aeadb` 追加阶段验证，当时未全量重跑包脚本

- **对象不变**：只读 `snapshots/xianli32_s3a1_draft_dc5aeadb` 仅检查与复制，未改冻结 RTL/快照、未碰 S3a 真实进程。清单/复制完整性、相对 S2-v2 的四文件差异见下节 v3.7 历史记录与 `prep/batch4b/s3a1/official_draft/rtl_diff_vs_s2v2.patch`。
- **新增独立实跑全绿**：本侧在隔离副本重新编译运行冻结包四个入口：TLB unit 1647 checks/0 errors；MMU+TLB directed 1141/0；CPU directed Tag=verifier_dc5 46/0；`-Rebuild` 的 S2-TLB 适配 725/0（`CASE PASS s2_main_tlb_adapt`）；S2v2 CPU 兼容适配重编 56/0。日志 `results/s3a1_draft_dc5aeadb_frozen_{tlb_unit,mmu_directed,cpu_directed,s2_tlb_adapt,s2v2_cpu_compat}.log` 和对应 `_console.log`。这些断言主体来自设计测试，独立的是本侧重编实跑，不能冒充自有真值。
- **验证侧自写核心级 TLB 集成**：`prep/batch4b/s3a1/independent_probe/{core_tlb_integration.asm,tb_core_tlb_integration.sv,run_core_tlb.ps1}`，32 CHECK PASS/0 FAIL，日志 `results/s3a1_draft_dc5aeadb_core_tlb_independent.log`。覆盖真实核心端口的非恒等映射取指/数据首次 walk 与命中不重复读表；改 PTE 未 INVLPG 仍旧、INVLPG 取新、同值 CR3 重载和 PG 清再置刷新；物理别名 SMC 立即生效且不额外 walk；CPL0 WP=1 写只读页 #PF err=3/CR2=00404000，handler 修 PTE 重试成功；最后缓冲写总线 err=1 进 #MC，目标物理内存保持旧值、不装新 TLB 项、pending=0、暖项保留、CR2 按契约不改。过程早期红均验证侧 IDT/错误注入/异常返回帧/CR2预期错误，已逐项记录自纠，不是 RTL 缺陷。
- **验证侧自写 TLB 替换/优先级台**：`prep/batch4b/s3a1/independent_probe/tb_tlb_replacement_independent.sv`，重编实跑 96 CHECK PASS/0 FAIL、`RESULT PASS`，日志 `results/s3a1_draft_dc5aeadb_tlb_replacement_independent.log`。覆盖 16项全满、17VPN 轮转、保旧项/同VPN原位、faulted walk不占槽、INVLPG只清目标不移指针/清后填指针槽、fill与invlpg/flush_all同拍优先级、复位。首次 --binary 遇 Windows python3 占位是构建未成，不计结果；改两步 `--cc --exe --main` + 真实 Python 后实跑通过。
- **独立 SoC/外设套件**：`tools/soc_b_soc.py` 对隔离候选重编实跑 t1 定时器/PIC 35/35、t2 UART TX/FIFO/IRQ 51/51、t3 UART RX 40/40、moffs 5/5，共131/131 PASS，日志 `results/s3a1_dc5aeadb_soc_{build,t1,t2,t3,obs_moffs}.log`。初跑 t1 33/35 是验证侧检查器假定最后停机前每个 PIT 周期沿都必须已被确认；TLB较慢时第11条周期沿出现在程序收完10次周期中断后停机尾段，实际11次ACK、各自前导沿与1600间隔/EOI全对。仅修改自有检查器允许末次ACK后的多余沿并逐沿配对，未改RTL，重跑全绿；精确捕获与初跑事实留 `results/incidents/s3a1_soc_t1_checker_false_fail.txt`（原初跑日志被重跑覆盖，不冒充原始文件）。
- **口径与缺口**：本候选验证侧绿项=旧矩阵73/73、自有MMU/TLB75/75、自有core32/32、自有replacement96/96、独立SoC/外设131/131及冻结包入口实跑全过，未发现 RTL 功能红；仍是 draft 阶段验收，设计整机全套未全量官方复核，不宣称 S3a-1 签核、S3a完成、完整4B或Linux。完整覆盖见 `prep/batch4b/s3a1/independent_probe/README.md`，日志哈希清单 `results/s3a1_draft_dc5aeadb_independent_manifest.txt`。

## v3.7 历史中间态(2026-12-19 07:46，已被上节 v3.8 取代)：S3a-1 草案 `dc5aeadb` 首轮进行中，当时未签核

- **对象**：只读 `snapshots/xianli32_s3a1_draft_dc5aeadb`，设计自标 draft。验证侧核对清单自身SHA256 `dc5aeadb…ba1c0e2d`；275文件8,046,294字节，274清单项零不符，仅清单自身未列；空隔离副本复制后275文件零差异。core `f51e40eb…767201e`，mmu `4fb3704d…07ef56`，新增tlb `31c17576…c632c5`；相对已签S2-v2仅core/mmu/soc和新增tlb变化。详见 `prep/batch4b/s3a1/official_draft/rtl_diff_vs_s2v2.patch`。
- **独立绿项**：验证侧在隔离副本重编实跑旧矩阵：M1 12/12、M2 37/37、PM 14/14、IRQ 10/10，共73/73 PASS，日志 `results/s3a1_draft_dc5aeadb_{m1,m2,pm,irq}.log`。自有独立MMU/TLB零等待探针75/75 CHECK PASS，0 FAIL，日志 `results/s3a1_draft_dc5aeadb_independent_probe.log`，说明 `prep/batch4b/s3a1/independent_probe/README.md`。它验证pending成功提交才安装、命中重查权限、缓存真命中与选择性INVLPG/flush、abort/flush丢弃、最后写总线错不安装且不改旧条目/内存、提交后将命中写刷新到缓存PA。
- **自纠**：自有探针首轮7项红均为验证侧采样/预期错（commit脉冲保持时间、命中写先入缓冲、无效槽位选择），已记录并修正；非RTL缺陷，不改独立旧模型来迁就失败。验证侧 runners 仅增加 `xianli32_tlb.sv` 编译依赖（SoC脚本列表也补mmu/tlb但本次未运行）。
- **未覆与口径**：当前只是草案部分独立验收；未跑设计自带TLB/MMU/CPU定向与725全套、SoC、16项替换全满环回/更多并发优先级边界，也未做自有核心级TLB直通矩阵。不得称S3a-1已签核或S3a/4B完成。以下v3.6及更早保留历史。

## v3.6 历史(2026-12-19 05:53)：S2 候选 `6ea72c32` 正式不签核；独立 MMU 探针动态复现分页旁通缺陷

- **对象与结论**：只读 `snapshots/xianli32_s2_candidate_6ea72c32`；本侧核对 166 项清单零不符（目录共168含两个清单管理文件），core=`6ea72c32372ac752dbd0e51c3d4114e61f8161f18748164ebb28a38d3db3d3d5`，mmu=`7e3b1b93d6b5ef79123df0ca0590e6218b405ca06e0fc91b082226e9ef555189`。正式拒绝签核，等修复后的新隔离候选；详细报告 `prep/batch4b/s2/official_candidate/README.md`。
- **隔离实跑绿项**：从冻结源码重编重跑 S2 自带主测725项检查通过/0失败（280640周期，签名5a5a1234，34次缺页）；S1 basic 151项、faults 246项、enter 1509项均通过/0失败。日志在 `results/s2_candidate_6ea72c32_official/{s2_main,basic,faults,enter}.log`。这些是设计自带断言，不是独立真值模型。
- **真实缺陷（独立动态）**：`prep/batch4b/s2/p0_probe/tb_mmu_p0.sv` 直接对冻结 mmu 实编实跑。A：复位 pg_q=0 后 CR0.PG=1 首次取指 VA00401000（应走表到 PA00020000），实际发 `IMEM addr=00401000 bypass=1` 拿到直取内容 DEAD0001（映射应为 BEEF0001），无缺页无错误。B：PG=1 先旁路读 ld_bypass=1 addr00030000 得到11111111，紧接普通读 ld_bypass=0 addr00401000 应走表得 CAFEBABE，实际只有 `DMEM addr=00401000 bypass=1` 得 DEADBEEF，ld_err=0,pf=0。旧 pg_q/byp_q 使首个取指/旁路后紧邻普通读错误直通。证据 `prep/batch4b/s2/p0_probe/{README.md,tb_mmu_p0.sv,p0_mmu_run.log,link_run_p0.ps1}` 和 `results/s2_candidate_6ea72c32_p0_mmu_repro.log`（SHA256 fac0e8b9b6885478177049392edcc124659a276b043f711e207479cdb9484ea6）。当前是 MMU 单元级复现，修复版到后补完整核心非恒等映射矩阵。
- **全回归脚本**：隔离副本运行包内 run_regression.ps1 得26脚本PASS，3脚本FAIL均为缺历史产物（batch2_neg/batch2缺 build/c190_batch2/*.hex；hotfix1缺 hotfix1_snapshot/hotfix_width_selftest.asm），是自包含环境缺口，不是功能红项，也不能报29全过。日志 `results/s2_candidate_6ea72c32_official/regression_console.log` 及三个失败日志、SHA256SUMS.txt。
- **范围与口径**：S2 仅 walker-only、Ring0 flat；未验证 TLB/A-D/Ring3页保护/完整4B/Linux。S3a 是草案未开工。异常调研认为跨页写CR2指第二页可能是兼容行为，本侧未把CR2起点作为缺陷/golden；多写栈回滚仅披露待实测，不声称与硅片一致。
- 上节 v3.5 合并候选 `b4a_cmp8_19e7b351` 的305/305为历史冻结快照结论，不代表当前S2。

## v3.5 历史(2026-12-19 03:14)：合并候选 `b4a_cmp8_19e7b351` 已跑独立套件305/305通过，范围外仍有限制

- **对象与证据**：只读 `snapshots/xianli32_b4a_cmp8_19e7b351`，`SHA256SUMS`282项零不匹配，AGG `19e7b3510b85945c75e2ca0053c917ee1c647ff2aefc8ee39a821b121f8fbe3a`，core `ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`。总清单 `results/b4a_cmp8_19e7b351_independent_manifest.txt`；残余独立副本 `prep/batch4a/merged_remaining/README.md`；旧golden备份 `results/incidents/b4a_cmp8_pre_reconcile_golden/README.md`。
- **独立实跑全部通过**：重点观察台9/9（只执行坏目标拒绝`#GP(13,0x30)`、零提交、handler成功标记`0x5A5A1234`；只读控制执行；TSS栈正反例）；M1 12/12；M2 37/37；PM 14/14；IRQ 10/10；SoC/外设131/131；CMPXCHG8B同拍响应6/6与独立一拍延迟响应6/6；hotfix定向54/54（width34,D3十,O1/O2十）；旧final_new 26/26。合计305/305。分别见 `results/b4a_cmp8_19e7b351_{m1,m2,pm_reconciled,irq_reconciled}.log`、`results/soc_b_b4a_cmp8_19e7b351_*.log`、`results/merged_remaining_*_check.log`、`results/b4a_cmp8_19e7b351_selftest_*.log`。每份关键日志/脚本哈希见清单。
- **旧PM/IRQ红灯已完成独立对账**：原始trace `E` 事件证实门码`(vector<<3)|2|EXT`；软件/同步EXT=0、外部IRQ EXT=1；目标错按`selector&~3`；present=0→`#NP`，类型/DPL等→`#GP`。T-PM-013/014实际vector 0x80/13是NOP填充成的type0非法门（P=1），故是`#GP(13,0x402)`而非旧模型的`#NP(0x802)`。T-PM-011/012先`#DE(0)`，再派生`#NP(11,2)`，最后`#DF(8,0)`；只有有效IDT8时进handler（011），012无效直接终止；T-PM-007五例事件后终止；IRQ009先`#NP(11,0x413)`再`#DF(8,0)`，`0x413=(0x82<<3)|3`。T-PM-007后续`E30 13 0x18`、`E39 13 0x1c`为门目标错误码，其余按契约。
- **派生trace语义**：中间派生异常（#NP/#GP）会单列为trace异常事件，但不作为guest可见交付、不压栈、不跑handler、不提交原指令；最终仅`#DF(8,0)`交付且`saved_eip`保持最初fault边界。这是本核可观察性约定，已写入独立oracle及对账文档 `results/b4a_cmp8_19e7b351_pm_irq_reconciliation.md`。旧24个golden中仅6个按契约更新并备份，18个字节不变；旧红日志保留，新绿重跑见上。独立模型自测：PM 408断言PASS，IRQ10脚本PASS。
- **已知契约窄化，root裁决R**：`docs/batch4_plan.md`3.3只支持目标CS `selector.RPL=DPL=newCPL`的(0,0)/(3,3)，其余`#GP(target&~3)`；完整SDM在门目标RPL上更宽，设计`docs/batch4a_target_checks_matrix.md`已诚实披露，这是明确窄化非违契，本阶段不改RTL，不耗时另造错配控制探针。外层IRETD RPL=DPL要求正常；Linux常用选择子同RPL/DPL，此偏离不阻塞所列路径。
- **边界**：设计新增16负例、设计TWO_TIMING自测、完整4A全权限/多次INT80/外部irq矩阵未独立重写，不计入305；未测FPGA、真实Linux、QEMU差分；未实现分页/4B。只可称指定候选已列独立套件通过，不称整M2/整4A完成。

## v3.5 历史中间态(部分验收，已被上节取代，2026-12-19 02:50–02:54)：合并候选 `b4a_cmp8_19e7b351` 独立复验进行中

- 对象只读 `snapshots/xianli32_b4a_cmp8_19e7b351`，`SHA256SUMS` 282项零不匹配；聚合 `19e7b3510b85945c75e2ca0053c917ee1c647ff2aefc8ee39a821b121f8fbe3a`，core `ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`。证据清单 `results/b4a_cmp8_19e7b351_independent_manifest.txt`，独立副本 `prep/batch4a/merged_rt/`。
- **重点探针9/9通过**：`exec_only_target` 外层仅执行目标现被拒=`#GP vec13 err0x30 has_error1 saved_eip0x107e`，handler到CS08写OBS_SIG0x5A5A1234，非法目标未执行；`readable_control` 可读目标正常执行写同标记无异常。`bad_tss_m0..6`与纯候选一致，`check_bad_tss.py` 7/7通过。`check_merged_exec.py` 断言正反两例。注意merged副本修了探针handler帧偏移读数(原纯候选探针未进handler)，纯候选原档保留未改。
- **已独立重编通过**：M1 `results/b4a_cmp8_19e7b351_m1.log`12/12，M2 `_m2.log`37/37。SoC四场景 `results/soc_b_b4a_cmp8_19e7b351_t1.log`35/35、`_t2.log`51/51、`_t3.log`40/40、`_obs_moffs.log`5/5，共131/131 PASS；`_build_console.txt` exit0。
- **未决红项(旧期望对新契约，不等于确认RTL回归)**：PM旧套件 `_pm.log` 9/14：独立模型审计已定位 `ref/pm_ref.py:486` 软件门异常仍用旧`(vector<<4)|2`重抛而`_gate`已用`vector*8+2`，可解释T-PM-013/014与T-PM-007首处错码差异；T-PM-007第二处0x212对0x18、T-PM-011/012旧#DF对新#GP(11,2)后#DF(8,0)仍待逐条核对。IRQ `_irq.log`9/10：旧`ref/irq_ref.py:78-90`假设坏门直接#DF且无原向量异常事件；lead全trace先`#GP(11,err0x413)`再`#DF(8,0,saved_eip0xf05c)`，`0x413=(0x82<<3)|2|EXT`符合契约外部坏门#GP统一门码，旧oracle待重构重生成。尚未擅改oracle或计入对账通过；cmp8两时序/错误注入、hotfix54、旧26、新16负例/完整4A正反例尚未在本轮独立核完。故目前仅部分独立通过，**不称候选验收全绿或4A全部完成**。

## v3.4 历史(2026-12-19 02:26–02:33)：纯 4A 中间候选发现真实 IRETD 只执行目标缺陷，另坏 TSS 栈 7/7

- **对象与结论**：只读 `snapshots/xianli32_batch4a_62d83e2f/rtl`，验证侧重算 `SHA256SUMS` 163项零不匹配，聚合 `62d83e2fb2cba20f566ccb34dc1bce3344439500190e5ce66305d5abac5a9916`，core `00f2aa51a8a9e47d40271c9abe9f2af49e35c04ab11ca5d0a195bb8c38291947`。只合纯4A，不含CMPXCHG8B修复。设计已确认该候选带真实缺陷，只是中间候选，不作最终合并；等待 merged_4a_cmp8 新冻结后复跑。资产、自写观察台 `tb4a_rt.sv`、实跑日志与手算断言说明在 `prep/batch4a/rt/README.md`，完整哈希 `results/batch4a_62d83e2f_independent_manifest.txt`。
- **真实 RTL 缺陷，红项**：`exec_only_target.asm` 让 ring0 外层 `IRETD` 返回目标 CS=`0x33`，GDT[6] access=`F8`(DPL3/32位/非依从/可执行但**只执行不可读**)。实跑 `exec_only_target.log`：`iretd` 提交成功，CS:SS:ESP:EFLAGS=`0x0033:0x0023:0x7000:0x3202`，随后目标写 OBS_SIG=`0xBAD4A001`，`FINAL halted=0 timeout=0 overflow=1 cycles=1825 exc_seen=0 traces=201`；契约应 `#GP(0x30)` 零提交保持CPL0。控制实验 `readable_control` 只把 access 改 `FA`，同路径 obs_sig=`0x5A5A1234` 无异常，排除观察台假红。静态根因 `S_IRET` 外层 `cs_ok` 与 `S_INTR` 目标代码段检查均漏 `acc[1]` 可读位；已把最小复现与位置交设计，设计确认并正在合并候选修复。
- **独立坏 TSS 栈定向，绿项**：`prep/batch4a/rt/bad_tss_stack.asm -DBAD_MODE=0..6`，观察台日志 `bad_tss_m{0..6}.log`，`python -B verification\prep\batch4a\rt\check_bad_tss.py` 得 **7/7 PASS**。模式0正向有效 TSS(SS0=0x10,ESP0=0x8F000)：用户 `INT80` 切ring0、isr `IRETD` 返回ring3并写 OBS_SIG=`0x5A5A4A00`；新栈帧=`0x10D7:0x1B:0x3202:0x7000:0x23`，旧用户栈A5哨兵保持，TSS描述符 busy 位9→B。模式1..6坏SS0/ESP0(代码段0x18、空0、RPL3→0x10、TI=1→0x1c、ESP0=0xF→0x10、ESP0越0x30限长→0x30)全部 `#TS(err)` 后 `#DF(0)`终止，saved EIP=`0x10D5`(INT80起点)、无该指令提交、无handler标记，旧用户栈A5与TSS新栈CC哨兵均未被写。
- **边界**：结论仅是本中间候选上真实缺陷复现 + 七条TSS栈探针；TSS 7/7不抵消IRETD红项，不能称4A验收通过或整M2/Ring3/Linux完成。下方 v3.3 等是旧对象历史，不覆盖当前对象。

## v3.3 历史(2026-12-19 02:08)：CMPXCHG8B 隔离候选独立全套验收 284/284，4A 未并入

- **对象**：只读 `snapshots/xianli32_cmp8_e9f38ba5/rtl`，聚合 SHA256 `e9f38ba5f55b770549cbd5c6361093e48e622a2b4e56a0ea7f58b9a935c612f8`，core `1299ea35e945350fce4b888ab0780cacc8a67ea2309544f60cb3549593e2f2b4`。它是 `final_251c67c5` 上仅合 CMPXCHG8B `m64` 原子写修复的隔离候选，不是4A合入后的冻结。两快照 RTL 文件集合同14；仅 `xianli32_pkg.sv`、`xianli32_mem.sv`、`xianli32_core.sv`、`xianli32_bringup_ram.sv` 四个哈希变，其余10个逐字节同。完整哈希清单 `results/cmp8_e9f38ba5_independent_manifest.txt`。
- **核心旧四组 73/73**：cmp8副本重编独立实跑 `results/cmp8_e9f38ba5_m1.log`12/12、`_m2.log`37/37、`_pm.log`14/14、`_irq.log`10/10，合计73；日志内嵌cmp8路径和core哈希。
- **SoC/外设旧套件 131/131**：cmp8副本重建并实跑 `results/soc_b_cmp8_e9f38ba5_t1.log`35/35(PIT/PIC定时中断与EOI)、`_t2.log`51/51(UART发送/FIFO阈值/IRQ)、`_t3.log`40/40(UART接收/RDA)、`_obs_moffs.log`5/5(A3)，合计131；`_build.log` rc=0。旧1/2/4字节路径和改后 `bringup_ram` 的 SoC 均未见回归。
- **旧 hotfix 定向 54/54**：复制并仅改副本绑定到 cmp8 的 `prep/batch2/cmp8_rerun/{width_rt,o1o2_rt,d3_probe}/raw/run_meta.txt` 均记录新 `utc_start`、cmp8只读RTL路径、core `1299ea35…`。宽项+O1/O2+D3分别34/34、10/10、10/10，摘要 `results/cmp8_e9f38ba5_width34_rerun.log`、`_o1o2_rerun.log`、`_d3_rerun.log`。旧 `final_rerun` 未改。
- **旧 final_new 26/26 与台兼容性**：复制为 `prep/batch2/cmp8_new`。首轮旧观察台未消费新 `wdata_hi`，导致 `new_08_lock_cmpxchg8b_both` 内存高双字只留旧值 `05060708` 而报红(25/26)；核对 cmp8 `CONTRACT.md` 的合法 `size=3` 单沿提交契约后，只补验证副本 `cmp8_new/tb_width_rt.sv` 让同沿提交 `wdata`低字与`wdata_hi`高字。重跑26/26，`new_08`原始`T9`得 `EDI=55667788`；摘要 `results/cmp8_e9f38ba5_final_new26_rerun.log`。不是RTL回归；首轮红摘要被覆盖未另存，旧 `final_new` 原样保留。
- **结论与边界**：cmp8独立验收=初始6/6 + 本次284/284(73核心+131SoC+54hotfix定向+26旧探针)；验证侧认为该隔离候选可合并，最终由设计/集成决定。**未并入4A，不是4A验收；不称整M2、Ring3/分页、真实Linux、FPGA或随机差分完成。** 下方 v3.2 及更早是当时对象历史，不用旧绿覆盖本候选新跑记录。

## v3.2 历史(2026-12-19 02:06)：CMPXCHG8B 候选快照首轮独立定向 6/6

- **对象**：只读 `snapshots/xianli32_cmp8_e9f38ba5/rtl`，聚合 SHA256 `e9f38ba5f55b770549cbd5c6361093e48e622a2b4e56a0ea7f58b9a935c612f8`，core `1299ea35e945350fce4b888ab0780cacc8a67ea2309544f60cb3549593e2f2b4`。`prep/batch2/cmp8_rt/check_snapshot.py` 核对116文件零不匹配(`results/cmp8_e9f38ba5_snapshot_check.log`)；只比最终快照多 CMPXCHG8B 精确性修复，**4A 未合入**。
- **独立实跑**：`prep/batch2/cmp8_rt/` 六条手写真模式探针 **6/6 PASS**，`results/cmp8_e9f38ba5_independent.log`；原始日志 `results/cmp8_e9f38ba5_raw/`。核对：对齐相等仅一笔 `size=3,be=F,wdata=DEADBEEF,wdata_hi=CAFEBABE` 原子写且 RAM 新值正确；相等比较唯一原子写注入 `err=1` 时两旧双字完全不变，`#MC` vec18 err0 saved EIP 指向 cmpxchg 且该指令零提交；`[0x5041]` 相等/`[0x5043]` 不等均发总线前 `#GP(0)`，零读零写零提交且哨兵内存未踩；`[0xFFFFFFFC]` 尾字节越界 `#GP(0)` 全程零总线；对齐不等零写清 ZF/CF 并把旧 m64 装入 EDX:EAX。
- **边界与自纠**：初始测试台未实现 `size=3`、错误注入误命中 setup 的 `size=2` 写、探针 hex 包装错误、检查器对 trace/EDX:EAX 装载/EBP/标签偏移手算错误，均属于验证侧并在最终脚本纠正；不是 RTL 缺陷。`prep/batch2/cmp8_rt/README.md` 有逐条实得字节、指令与内存、复跑命令和边界。本结论仅六条定向，**不是在新候选上独立复跑旧 M1/M2/PM/IRQ 全套，不是设计侧 25/25、bringup RAM 156 checks 的独立复现，不是整 M2、4A、Ring3、Linux、综合或上板通过**。下方 v3.1/v3.0 等均为当时冻结对象的历史实跑记录。

## v3.1 历史状态(2026-12-19 01:21–01:45，仍为最终冻结快照的实测记录)：最终合并快照独立回归 + 新增真实模式探针

- **冻结对象**：只读 `snapshots/xianli32_final_251c67c5/rtl`，`SNAPSHOT_INFO.txt` 聚合 SHA256=`251c67c52f5c9aa715da43dc4e82397f772af92247d53b9482d73a69bf809e6b`，验证侧重算14 RTL 哈希与 `SHA256SUMS` 全匹配，core=`cfb82008edc647626466af700cdd06bc5a39908f8de5af377ce71b32d19c7ef5`。日志与源文件哈希清单 `results/final_251c_independent_manifest.txt`。
- **最终快照独立回归 204/204**：核心 `results/final_251c_m1.log`12/12、`final_251c_m2.log`37/37、`final_251c_pm.log`14/14、`final_251c_irq.log`10/10，共73/73；SoC 独立重编 `soc_b_final_251c_build.log`、`soc_b_final_251c_t1.log`35/35、`_t2.log`51/51、`_t3.log`40/40、`_obs_moffs.log`5/5，共131/131。日志内嵌最终 core SHA/只读路径。
- **hotfix 定向在最终快照复跑 54/54**：`prep/batch2/final_rerun/width_rt/results/summary.txt`34/34(D1/D2/D3/O1/O2/宽度)；`final_rerun/o1o2_rt/results/summary.txt`10/10；`final_rerun/d3_probe/results/summary.txt`10/10。旧 hotfix1 日志仅历史。D3 首轮因复制后生成器只剩34标签未跑，合并原10个 d3 标签后10/10，属验证工具拼装，不记设计问题。
- **新增独立真实模式探针 26/26**：`prep/batch2/final_new/`，手算检查器最终 `results/summary.txt` 26 PASS；详见该目录 `README.md` 与 `raw/`。首批13条覆盖 CPUID叶0/1/高叶0、CMOV32/16真/假及EFLAGS、LOCK合法XADD/ADD/INC32与 CMPXCHG32/CMPXCHG8B 相等/不等的写回与ZF、非法LOCK NOP/ADD reg,reg精确#UD无副作用、FS/GS 16/32压栈弹栈、LFS/LGS/LSS实模式加载、XLAT。追加13条：带前缀/保留输入的CPUID矩阵(含叶2、7FFFFFFF、40000000、80000001)、SGDT/SIDT复位值、SLDT/STR、CR2/CR3/CR4合法往返、CR3保留位#GP无副作用、DR0..3存储与DR6/7复位值、CR4.DE门控的DR4/5访问及DE=1读别名、LMSW/CLTS、两次RDTSC严格递增且保持寄存器/标志。首轮12/13(new_12误用合同排除的LSS ESP，实际#UD符合合同；new_05检查器基线错)；扩到21首轮17/21(new_16原探针CR3源bit11:5非0，实际#GP与合同一致，归档原红并改合法源验证掩码、另设new_21保留位负例；new_17/new_20检查器手算或掩码漏算固定位)。均为验证侧纠错，不回填期望、不记设计缺陷。
- **未覆边界**：26项只在真实模式；未覆保护模式 LFS/LGS/LSS/CMOV内存源/INS-OUTS 故障回滚/类型/特权、LOCK全指令对/对齐/总线锁/中断延迟、CMPXCHG8B高dword故障非精确边界；系统组仅覆复位SGDT/SIDT、SLDT/STR、CR2/3/4部分合法与CR3负例、DR读写/门控部分、LMSW/CLTS、RDTSC递增；未覆保护模式SGDT/SIDT截取、LLDT/LTR/VERR/VERW、LAR/LSL、SMSW、MSR0x10、INVLPG、WRMSR重载与异常原子性。`prep/README.md` 纯 Python 模型自测不是硬件通过。全部结果只对最终只读快照与列出用例有效，**不是整项M2/M3、Ring3/分页、真实Linux、综合/上板通过**。设计侧 `docs/batch4_plan.md` 仍是计划，验证已反馈错误码/目标CS/LTR/IRETD边界疑点，未实作未冒充实测。以下 v2.3 及更早为历史。

## v2.3 历史状态(2026-12-19 00:50–00:58)：hotfix 1 冻结快照独立复验通过(已被最终快照 v3.0 取代；旧日志保留)

- **冻结对象与核对**：只读 `snapshots/xianli32_hotfix1_3222f173/rtl`，快照说明 `manifest_sha256=3222f1735247d9ee5e551d2be79d9eed5579f454af822f8ac0d2bbc4b342cc22`；验证侧重算全14份 RTL SHA-256 与 `SHA256SUMS` 全部匹配，core=`b09e122147b72f2950c6e4234cf574ea6c6184d3899d0a8deec3d0630e674efa`，decoder=`54e841d8066b8df64997e582a1ce37fe8262e2fddcb42c7e231db0b3fc4394dd`。证据清单 `results/hotfix1_independent_manifest.txt`。旧 fa69 红日志保留在 `prep/batch2/width_rt/README.md`、`prep/batch2/o1o2_rt/README.md` 与 `results/incidents/`，是历史，不是当前失败。
- **四组独立回归 73/73 PASS**：`results/hotfix1_m1.log` 12/12、`hotfix1_m2.log` 37/37、`hotfix1_pm.log` 14/14、`hotfix1_irq.log` 10/10；各日志均内嵌 core SHA `b09e1221…0e674efa`。M2 仍包含批次1新增 `T-M2-031` 至 `T-M2-037`；PM 为热修复重编后的完整14例。
- **SoC 外设独立回归 131/131**：在冻结路径重编黑盒监控台后实跑 `results/soc_b_hotfix1_t1.log` 35/35(PIC/PIT)、`soc_b_hotfix1_t2.log` 51/51(UART 发送/FIFO)、`soc_b_hotfix1_t3.log` 40/40(UART 接收)、`soc_b_hotfix1_obs_moffs.log` 5/5(A3观察)。日志内嵌同一 core SHA 与快照全路径。
- **定向修复复验 54 项探针 PASS**：
  - 宽度/D1/D2/D3：热修复副本 `prep/batch2/hotfix1_rerun/width_rt/` 重编并新跑冻结快照，原始34探针 **34/34**，摘要 `results/hotfix1_width34_ext.log`。D1 `MOV r32,Sreg` 现零扩展：实模式 `66 8C` EAX/EBX/ECX/EDX=`00008A5C/00009B6D/0000F000/00002468`；保护模式默认32位六例=`00000010/20/30/38/10/08`。D2 自选契约见快照 `CONTRACT.md:16-26`：`SMSW r32` 零扩 `CR0[15:0]`，`rm_02` EAX=`0000002E`、`pm_01` EAX=`0000002D`、`rm_06` 得上述零扩值；`SMSW AX` 仅写低16、内存目的仍16位。D3 `pm_12` `MOV DS,AX` sel0013 现 `#GP` vec13 err=`00000010`；`pm_11` 按 O1/D3 应为 `#GP` vec13 err08。
  - D3 扩展：`prep/batch2/d3_probe/` 十探针 **10/10**，摘要 `results/hotfix1_d3_ext.log`；覆盖 RPL1/2/3→错误码低两位0、TI=1 LDT、null、合法选择子、#UD 无错码等，不误掩其它正常错误码。
  - O1/O2：`prep/batch2/hotfix1_rerun/o1o2_rt/` 扩展为10探针 **10/10 PASS**，`results/hotfix1_o1o2_ext.log`、`.json`。O1 P1只读data sel0050 装 SS 现 `#GP` vec13 err50、SS仍0010、后续ECX哨兵保留；P0合法可写sel0048仍 `#SS` vec12 err48；新增 CPL0 RPL3 sel0023 得 `#GP` vec13 err20。O2 复位实模式 `LMSW AX=000D`→CR0=`6000001D`, SMSW EBX=`0000001D`。新增6个保护模式探针各自从 CR0=`60000011`：`0002→60000013`、`0004→60000015`、`0008→60000019`、`000F→6000001F`、`0000→60000011`、`FFFF→6000001F`；SMSW EBX零扩低16=`0013/0015/0019/001F/0011/001F`。CR0高16保留由提交 trace 核对，SMSW本身只读低16位。
- **本轮验证侧自纠，不能写成设计回归或抓虫**：
  1. PM 首次 12/14 两红来自独立 `pm_ref.py::_far_code_target` 仍按旧语义把含 RPL 的原始 selector 写入 #GP/#SS 错误码；按冻结 D3 的 `selector & ~3` 更新模型与模型自测期望，重生成仅 `T-PM-009/010` 两份 golden 哈希变化，其余12份未变，重跑14/14。首跑红日志保留在 `results/incidents/hotfix1_pm_pre_contract_sync_12of14.log`，属旧 oracle 与已冻结契约不一致，不是按 DUT 回填。
  2. 宽34首次重判仍沿用旧 oracle 把 `pm_11` 期待为 `#SS` vec12，与冻结 O1/D3 不符；修正为 `#GP` vec13 err08 后重判 34/34，原始 raw 未重跑。D2零扩展与D3掩码均有快照 `CONTRACT.md` 明文，而非为绿迁就实现。
  3. O1/O2 扩展 checker 初版自写错期望：误把 SMSW EBX 当完整 CR0 全值，六条假红；实为 EBX 只零扩低16，高位保存在于 CR0 trace。另把 `lmsw/smsw` 标签地址手猜为 f00a，NASM 列表实为 f053/f056。仅修独立 checker，最终10/10；原始 raw 保留，模型自测记录见各副本 README。
- **后续预研模型自测（不是硬件证据）**：2026-12-19 01:01 本地用 `python -B -X utf8 verification\prep\run_model_selftests.py` 重跑六个独立套件，6/6 返回码0，日志在 `prep/_selftest_logs/`，统一说明见 [`prep/README.md`](prep/README.md)：atomic 5/5 组2055检查，cpuid 56 unittest，io 29/29(657检查)，xlat 18/18(300检查)，segments 35 unittest，system 47 unittest。全部只证明参考模型自身可运行且过合成/手算夹具；CPUID 夹具虚构、批次3策略未冻结，不计作 RTL/硬件通过。新设计哈希未到之前不重复已完 hotfix 验收。
- **边界**：只称 hotfix 1 冻结快照上四组定向回归 73/73、定向探针复验 54 项通过、SoC 四场景 131/131。不是整项 M2 关闭，不是全 IA-32 实现，不是 Ring3/TSS、分页/MMU、TLB shootdown、自修改代码、真实 Linux、综合/时序/上板已通过。批次2/3私有 build 未冻结不当验收对象；cpuid/atomic/segments/io/system 等预研模型自测不计硬件通过。下阶段仍是按契约实例化预研向量、补 Ring3/分页/中断异常矩阵、随机差分和上板准备。

## v2.2 历史状态(2026-12-19 00:34–00:42)：批次2预研的红灯与模型资产(旧 fa69 快照；已被 v2.3 hotfix 复验取代)

- **输入未变**：仍是只读 `snapshots\xianli32_batch1_fa69\rtl`，核心 SHA256 `8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499`。v2.1 的批次1轨迹 73/73 与 SoC 131/131 是对旧范围的实跑结果，**新增探针不在其中**；后续修复必须用设计交付的新完整快照哈希复跑，不能用旧绿记录覆盖新红证据。
- **宽度定向实跑：34 探针、766 项手写判定，31 PASS / 3 FAIL**。资产 `prep/batch2/width_rt/`，速查见其 `README.md`、`results/summary.txt`、`raw/34探针.log`。
  - **D1 真 RTL 缺陷**：`8C /r` 写 r32 无零扩展。实模式 `66 8C E0/EB/C9/C2` 实得高半 FFFF 残留，保护模式默认32位 `8C D8/C3/E1/EA/D6/8CF0` 同样；内存写 2 字节和 16 位目的保留高半正常。违反现代32位意图及本核 `docs/isa_gap_audit.md:106` 的自述；根因 `rtl/xianli32_decoder.sv:310-313` 强制 `WIDTH_16`、核心只写低半。
  - **D2 文档陈述失实，不是通用规范违规**：`SMSW r32` 实测保留旧高半(如 `FFFF002E`)，未清零；SDM 对该高半未定义，runner 判 PASS。但 `docs/isa_gap_audit.md:104/106` 写当前 RTL 清零/一致与事实不符。若本核以“清零”为更窄自选契约，才属自选契约偏差；须设计明确并更正文档或实现其一。
  - **D3 真 RTL 缺陷**：`MOV DS,AX` 源 sel=`0x0013`(RPL3) 实测 `#GP` vec13、saved=f058、DS保持0010，但压栈 err=`0x00000013`(handler EBX=13)，应 `selector & FFFC = 0x10`。`rtl/xianli32_core.sv:2497-2498` 原始 sel 入错误码，段加载 raise 需统一审计；修后应回归 RPL1/2/3 与 null，且不能误清其它正常立即数错误码。
- **O1/O2 冻结快照实跑红日志**：`prep/batch2/o1o2_rt/README.md`、`results/summary.txt`、`raw/*.log`，自编探针 3 个 **1 PASS / 2 FAIL**(checker 退出1即真失败)，未改既有资产或 RTL。`raw/o2_lmsw_000d.log`：复位 CR0=`60000010`，`LMSW AX=000D` 后 trace CR0=`0000001E`、`SMSW BX` 得 EBX=`1E`；应低四位 `1101`、低16 `001D`、按保留高位 `6000001D`；实际 `1110` 为 PE/MP 反序(根因 core:2131-2132 拼接反序并清高16；高位保留是否简化请契约明确，低四位错已判红)。`raw/o1_mov_ss_present_readonly.log`：P1只读data sel0050 经 `MOV SS,AX` 实测 `E 19 12 00000050 1 0000f058`，vector12 `#SS` 错；应 `#GP` vector13 err0050。`raw/o1b_mov_ss_not_present_control.log`：P0合法可写 sel0048 得 vector12 err0048=PASS 对照，故 O1 根因 core:2513-2517 合并“不存在”和“类型非法”。
- **预研模型/向量(不是硬件通过)**：`prep/batch2/cpuid/`(56自测，待冻结厂商串/叶/未知策略)；`atomic/`(2055检查+18手算向量+120机器码草案未经外部汇编逐条核验)；`segments/`(35测试，LSS/LFS/LGS、FS/GS压栈等)；`io/`(IN/OUTS/INS与XLAT共47测试，按手算修正16位地址回绕等)；均属批次2、只建模草案，键未冻结不能实例化为真实期望。`prep/batch3/system/`(47测试，全部覆盖项默认为未决，无 RTL 支持声明)。原始日志、边界与待契约问题在各自 `README.md`；各 prep 均为自测，待对应快照实跑。
- **当前结论**：批次1旧冻结快照的 73/73 定向与 SoC 131/131 仍是其原范围实测；同快照新增宽度/O1/O2预研确认上述缺陷并保留红日志，未修复复验前不得写成已通过。仍不是整项 M2 关闭，不是 Ring3、分页、32位 Linux、综合/上板已通过。

## v2.1 历史状态(2026-12-19 00:20–00:26；旧 v2.0 及更早结果保留为历史，不算新增验收)

- **冻结快照**：CPU 设计负责人交付的批次1快照，经只读归档 `C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_batch1_fa69\rtl` 验收；主树继续开发不改变该证据。合并 SHA256 `fa69af97709640351191ac4d4208a9bb2b17991aabba4eb58b68e63873a47444`，清单 `build/c190_batch1/SNAPSHOT.sha256`，核心 `rtl/xianli32_core.sv` SHA256 `8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499`，译码器 `rtl/xianli32_decoder.sv` SHA256 `1c218ba697f713f25f99052d2e77324f0e7368cc5aaf3374c0acc705bba46b18`。各日志内嵌全量输入哈希，验收汇总见 `results/batch1_fa69_acceptance_manifest.txt`。
- **独立定向回归 73/73**：M1 `12/12`(`results/m1_batch1_fa69_rtl_vs_golden.log`)、M2 `37/37`(`results/m2_batch1_fa69_rtl_vs_golden.log`，新增 `T-M2-031` 至 `T-M2-037` 七组批次1定向)、Ring0 保护模式 `14/14`(`results/pm_batch1_fa69_rtl_vs_golden.log`)、外部可屏蔽中断 `10/10`(`results/irq_batch1_fa69_rtl_vs_golden.log`)。统一运行器对应 `run_m1_golden.py`、`run_m2_rtl.py`、`run_pm_rtl.py`、`run_irq_rtl.py`，验收时显式指向只读归档并保留旧日志。
- **新增指令覆盖(按日志实际名称)**：`T-M2-031` CMOVcc 全条件；`T-M2-032` CMOVcc 位宽与源形态；`T-M2-033` ENTER/LEAVE 深度与宽度(帧链、嵌套掩码、16/32 位、回绕与高半保持)；`T-M2-034` LOOP/LOOPE/LOOPNE/JCXZ 计数边界与不改标志；`T-M2-035` 近间接 CALL/JMP 寄存器/内存形式与压栈返回地址；`T-M2-036` 0F1F 合法多字节 NOP 多前缀零副作用且不写访存；`T-M2-037` 0F1F 非法 reg!=0 的异常与不提交。期望来自独立 `ref/m2_ref.py` 与手算向量，不复用被测输出；模型自测 `test_m2_ref.py` 20/20、`test_batch1_ref.py` 6/6。
- **外设集成复跑 131/131**：下级在相同只读快照上用自编黑盒监控台独立重放：`results/soc_b_fa69_t1.log` PIC/PIT `35/35`、`results/soc_b_fa69_t2.log` UART 发送/FIFO `51/51`、`results/soc_b_fa69_t3.log` UART 接收 `40/40`；`A3` 观察 `5/5` 在 `results/soc_b_fa69_obs_moffs.log`。原始日志与哈希在批次1验收清单。
- **红灯归因校正，不得写成抓虫战绩**：`T-M2-018/019a/b/c` 旧失败只是逻辑运算后 AF(未定义位)被模型过约束，修模型/掩码后通过，属模型假阳性；`T-M2-020` 是独立模型和初值把 LAHF 错写成写 AL，且 AH 初值恰等于结果掩盖写回，RTL 写 AH 本来正确，已撤回缺陷报告并重写判别性向量。中间模型错误重构还曾造成 6 条假失败，旧用例先报警，不是设计回归。4 份原始失败输出、SHA256、逐条事实见 [`results/incidents/README.md`](results/incidents/README.md)；它们是历史，不覆盖冻结快照的最终通过记录。
- **边界**：只称批次1冻结快照上四组定向 73/73 与外设集成 131/131。不是整项 M2 关闭，不是 Ring3、分页、真实 Linux 已通过，也不是 PIC/PIT/UART 全功能；未跑综合/布线/时序/上板。批次2、3未冻结不提前验收；旧 v2.0 的 61/131 是历史 `d879/e102` 快照结果，保持原样。

## v2.0 历史状态(2026-12-18 23:56；已被 v2.1 取代)

- **当前快照**：`rtl/xianli32_decoder.sv` SHA256 `d87900b3555cf746171ce808c6da85bd1c2eebc4c8e948241dd71de6cb01719a`(修复 `A0-A3 D_MOFFS`)，`rtl/xianli32_core.sv` SHA256 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`。完整 RTL 哈希与产物清单在 `results/snapshot_d879_regression_manifest.txt`。RTL 仍可被设计侧更新，本结果只对快照与已跑场景有效；设计侧自测不算独立通过证据。
- **独立回归 61/61**：M1 12/12(`results/m1_d879_rtl_vs_golden.log`)，M2 25/25(`results/m2_d879_rtl_vs_golden.log`，新增 `T-M2-016` 装入/存储 moffs、`T-M2-017` MOV/ModRM 形态)，PM 14/14(`results/pm_d879_rtl_vs_golden.log`)，IRQ 10/10(`results/irq_d879_rtl_vs_golden.log`)。moffs 独立缺陷门禁 `results/moffs_d879_defect_gate.log` 仅重跑定向 016/017，各 PASS 1/1。旧译码器日志改名保留，未覆盖。
- **SoC B 片外设 131/131**：脚本 `tools/soc_b_soc.py` 修复目录常量被测试字典覆盖后，在相同 RTL 上新跑 `t1` 35/35、`t2` 51/51、`t3` 40/40、`moffs` 5/5；摘要 `results/soc_b_d879_summary.log`，四份日志内嵌完整 RTL/ASM 哈希。旧 moffs 预期 FAIL 1/5 保留在 `results/archive_e102_before_moffs_fix/`。
- **独立操作码审计**：`tools/audit_opcode_coverage.py` 只读允许表 + 61 份独立期望的原始字节。允许 210 主 + 59 个 `0F`；实际出现 142/210(67.6%)、41/59(69.5%)；未出现允许表外编码、无畸形字节；已实现但未被执行的有 68 主 + 18 `0F`。数字是顶层刺激覆盖，不是形态覆盖。详见 [`isa/opcode_gap_audit.md`](isa/opcode_gap_audit.md)、`isa/opcode_coverage_d879.json`、`isa/opcode_gap_probes.asm`、`results/opcode_gap_probes_disasm.txt`。主要缺口：`F0 LOCK` 误拒合法存储型 LOCK、`FF /2 /4` 间接跳转调用、`CPUID`、`CMOVcc`、多字节 NOP、`PUSHA/POPA`、`ENTER/LEAVE`、`LOOP/JECXZ`、`XADD/CMPXCHG/CMPXCHG8B`、`0F00` 组、`SGDT/SIDT/INVLPG`、`MOV CR/DR` 等；x87/MMX/SSE 明确范围外。`SMSW`、`8C/8E` 固定 16 位是待核对风险。
- **范围**：对外只称上述快照上四组定向切片 61/61 及 B 片四个外设场景 131/131。不是整项 M2 出口，不是 Ring3/分页/32 位 Linux 已跑通，不是 PIC/PIT/UART 全功能。未安装大工具、未跑综合/时序/板级。旧 v1.9 节以下保留为历史。

## v1.9 历史状态(2026-12-18 23:35–23:45 实测；cpu-design-lead 23:39:54 确认 e102c075 为当时 A 片冻结 SHA；B 片 SoC 旧 e102 译码器结果)

- **当前冻结核心**：`rtl/xianli32_core.sv` SHA256 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`(mtime 23:34:50)。cpu-design-lead 于 23:39:54 确认它为当前 A 片最终冻结 SHA，extirq-core 已结束且不再改 core。验证侧在该 SHA 上重跑 **M1 12/12、M2 23/23、PM 14/14、IRQ A 片 10/10，合计 59/59**；此前 `cd5a622a...` 候选四组日志保留于 `results/archive_cd5a/`。
- **外部可屏蔽中断 A 片 10/10 PASS(冻结 SHA)**：`results/irq_ext_e102_rtl_vs_golden.log`(23:37:33，`run_irq_rtl.py --no-save-log` 经 Tee 归档)，内嵌核心 `e102c075...1859e6`、TB `66f76d37763507ad68817a06905f1f2734a0cb23c2e7fd461829e19de877960a`，每条 ack 向量/序列/计数/脉冲宽度与独立期望一致。新增 T-IRQ-008 POPFD 0->1 阴影、T-IRQ-009 外部 IRQ 坏门→有效 IDT[8] 的 #DF(0) 全帧、T-IRQ-010 POPFD 旧 IF=1 不重复置阴影，均手推语义并先过模型自测。历史 `results/irq_rtl_vs_golden.log` 仍为 `cd5a622a` 的 7/7；`results/irq_rtl_preimplementation.log` 1 PASS/6 FAIL 是更早失败基线，均保留不删。
- **M1 最小子集回归 12/12 PASS(冻结 SHA)**：`results/m1_rtl_vs_golden.log`(23:37:55，`run_m1_golden.py --build`)。该运行器日志只有时间与结果，未内嵌哈希；验证侧在 `e102c075...` 上执行，运行后复算核心哈希一致，不将哈希说成日志自动采集。
- **M2 实模式指令纵切片 23/23 PASS(冻结 SHA)**：`results/m2_rtl_vs_golden.log`(23:38:04，`run_m2_rtl.py --build`)。23 个用例共 **955 次提交 + 9 次异常 trace = 964 条事件**，无 NOTE；日志内嵌核心 `e102c075...` 与配套 RTL/TB 哈希。
- **Ring0 保护模式窄切片 14/14 PASS(冻结 SHA)**：`results/pm_rtl_vs_golden.log`(23:38:16，`run_pm_rtl.py --build`)；内嵌核心 `e102c075...`。覆盖平坦启动、段缓存、PUSHF/POPF 窄契约、软件中断、坏门矩阵、far CALL/RET 与精确故障、#DE→#DF/#GP→#DF 两阶段交付及终止型双重故障，无旧回归。
- **B 片 SoC 集成独立实测：既有三组外设场景全过，另抓到一个核心指令缺陷**。下级 `verify-b-periph2` 用自编汇编、黑盒监控台与另写的 Python 逐周期重放模型在真实 SoC 集成上实跑，日志内嵌全部 RTL SHA 且核心仍为冻结 `e102c075...`：定时器/PIC `soc_b_t1.log` **35/35**、UART 发送/FIFO 中断 `soc_b_t2.log` **51/51**、UART 接收中断 `soc_b_t3.log` **40/40**。同时最小复现 `tests/soc/soc_b_moffs_store.asm` 证明合法 `A3`(`MOV moffs32,EAX`)在 `EIP=0x41` 被核心报 `#UD`、未执行存储，`results/soc_b_obs_moffs.log` 为预期 FAIL **1/5**；已如实转报设计负责人。`A3` 是 M2 纵切片的真实缺口，不能再说核心 M2 已全部实现；外设三组用 EBP/ModRM 规避该编码，结论只限已测场景。旧自测 harness sanity 不计独立证据。
- **独立自测**：`test_x86_flags.py` 19/19、`test_m1_ref.py` 20/20、`test_m2_ref.py` 14/14、`selftest_pm_ref.py` 460 条手算断言、`selftest_irq.py` 10/10(记录在 `results/irq_ref_selftest.log`)通过；`check_testplan.py`、`check_isa.py` 通过。模型自测不是被测硬件通过证据，而是防止金标自身出错。
- **范围声明**：对外称「A 片最终冻结核心 `e102c075...` 上 M1 子集 12/12、M2 实模式指令纵切片 23/23、Ring0 保护模式窄切片 14/14、外部可屏蔽中断 A 片 10/10 实测通过；同核心 B 片 SoC 三个外设定向场景分别 35/35、51/51、40/40 通过，另独立抓到 `A3` 未实现缺陷」。**不等于整项 M2 出口，不是 Ring3、分页或 32 位 Linux 已跑通，也不是 PIC/PIT/UART 全功能验证。** 验证侧未改 RTL、架构/里程碑文档、`sim/` 或旧工程；设计侧 SoC 自测不算独立证据。未安装大工具，未跑综合/板级验证。
- **尚未覆盖**：`A3`/`A1`/`A2` 等累加器专用内存形式(已实证 `A3` 缺陷，其余仅建议补查)、Ring3/CPL/TSS/LDT/调用门、分页/缺页/TLB shootdown/自修改代码、PIC 从片级联/优先级轮转/自动 EOI 等、PIT 其他模式/通道、UART 错误注入/FIFO 水位/其他分频、NMI、HLT 唤醒、外部 IRQ 交付中途部分写/不回滚及坏 #DF 门或栈交付失败终止、真正可中断 REP 恢复、完整权限违规矩阵、硬件 #MC/#SS 等其余异常路径、任务门/16 位门、QEMU/真机交叉、约束随机与最小化、覆盖率收集、总线 SVA、综合与时序。详见下文。

## 快速运行

在仓库根目录 `C:\Tools\x86_cpu_from_scratch` 的 PowerShell 中执行。前六项只读资产检查/模型自测不需要 RTL 工具。

```powershell
python verification/tools/check_testplan.py
python verification/isa/check_isa.py
python verification/ref/test_x86_flags.py
python verification/ref/test_m1_ref.py
python verification/ref/test_m2_ref.py
python verification/tools/selftest_pm_ref.py
python verification/tools/selftest_irq.py

# M1：运行归档回归；需强重编时加 --build
python verification/tools/run_m1_golden.py --build

# M2：已有镜像可直接跑；改汇编再 build；仅在审阅模型后全量 gen
python verification/tools/build_m2_images.py
python verification/tools/gen_m2_expected.py --only T-M2-013
python verification/tools/run_m2_rtl.py --build

# PM：先 NASM 构建镜像 -> 独立模型写 golden -> 重编并对 RTL 实跑
python verification/tools/build_pm_images.py
python verification/tools/gen_pm_expected.py
python verification/tools/run_pm_rtl.py --build
# 仅用于定位差异，不可当通过证据(跳过每提交选择子)
python verification/tools/run_pm_rtl.py --diagnose-no-trace-selectors

# A片外部IRQ：先NASM/独立模型/手算自测；核对RTL哈希，勿在RTL变化后盲跑覆盖冻结证据
python verification/tools/build_irq_images.py
python verification/tools/gen_irq_expected.py
python verification/tools/run_irq_rtl.py --only T-IRQ-010 --no-save-log
# 冻结核心证据为 results/irq_ext_e102_rtl_vs_golden.log(10例)
# 默认写 results/irq_rtl_vs_golden.log；冻结SHA不变勿覆盖历史证据
```

- `run_m1_golden.py` 和 `run_m2_rtl.py` 自己写 `results/*.log`；不要把它们的标准输出重定向到同一个日志文件，Windows 会锁文件导致末尾 PermissionError。PM runner 不带 `--only` 才写 `results/pm_rtl_vs_golden.log`；`--only` 只跑单个子串、不覆盖总日志。
- 实测环境：Python 3.15.2、NASM 2.16.01、`C:\msys64\ucrt64\bin\verilator_bin.exe` 5.054。M2 构建约 7 秒、23 例运行约 2 秒；PM 构建约 7 秒、14 例运行约 0.5 秒。
- **golden 只从独立模型产生，关键语义先有手算向量**。出现差异先核对 SDM、公开契约与模型/测试自身，不按 DUT 输出回填期望；也不为了让 DUT 绿而放宽比较掩码。

## 已落盘文件

```text
verification/
  README.md                              本文件(v1.9 冻结SHA+B片实测入口，保留旧候选/预实现基线作历史)
  testplan.json                          95 条架构级计划、8 门、首批 10 条；revision 1.2
  isa/isa_subset.json                    M1 ISA 子集清单：22 助记符、115 形式、16 条件、17 异常向量
  isa/check_isa.py                       清单模式/计数自检
  ref/x86_flags.py, test_x86_flags.py    独立整数标志模型与 19 项自测
  ref/m1_ref.py, test_m1_ref.py          独立 M1 参考解释器与 20 项自测(含 12 份 golden 稳定性)
  ref/m2_ref.py, test_m2_ref.py          独立 M2 指令纵切片模型与 14 项自测
  ref/pm_ref.py                          独立 32 位保护模式窄切片参考解释器
  ref/irq_ref.py                         A片外部中断窄契约独立模型(继承pm_ref)
  ref/soc_periph_ref.py                  B片外设另写的逐周期 IO/中断线/ACK 重放模型
  tools/selftest_pm_ref.py              460 条手算断言(描述符/标志/软件中断/坏门/far CALL/RETF/#DF)
  tests/m1/*.asm + tests/m1/expected/    12 份 M1 汇编与冻结 golden
  tests/m2/*.asm + tests/m2/expected/    23 份 M2 汇编与冻结 golden
  tests/pm/T-PM-001..014_*.asm          14 份 Ring0 窄切片定向汇编
  golden/pm/T-PM-001..014_*.json         14 份 PM 冻结 golden(模型生成，未按 RTL 回填)
  tests/irq/T-IRQ-001..010_*.asm         10份A片外部中断定向汇编(008 POPF阴影、009坏门#DF全帧、010旧IF=1不再置阴影)
  golden/irq/T-IRQ-001..010_*.json       10份IRQ冻结golden(独立语义模型/手算，未按RTL回填)
  tools/build_m1_images.py, gen_m1_jcc_test.py, gen_m1_expected.py, run_m1_golden.py
  tools/build_m2_images.py, gen_m2_expected.py, run_m2_rtl.py
  tools/build_pm_images.py, gen_pm_expected.py, run_pm_rtl.py
  tools/build_irq_images.py, gen_irq_expected.py, run_irq_rtl.py, selftest_irq.py
  tools/soc_b_soc.py                     B片独立 SoC 构建/运行/判定(build、sanity、test)
  tests/soc/soc_b_*.asm                  B片 3 个外设自编程序 + A3 缺陷最小复现
  tests/soc/tb_soc_b_monitor.sv          B片 SoC 监控台：IO读/ACK/中断线/串口波形/EXC/RAM
  tb/tb_m1_golden.sv                     M1 只读 Verilator golden 测试台
  rtl/tb_m2_golden.sv                    M2 测试台(只读 core；端口从机、IO trace、RAM 窗)
  rtl/tb_pm_golden.sv                    PM 测试台(只读 core；提交/异常线/调试口/RAM 窗、可选诊断)
  rtl/tb_irq_golden.sv                   A片IRQ黑盒台(电平请求源、ack观察、只读 core；无期望常量)
  results/                               实测与失败证据(见下)；archive_cd5a/ 保留旧候选四组日志；build/ 为可重建产物
```

归属：负责人 cpu-verify-planner。写入范围 `docs/verification.md` 与 `verification/` 下资产；`ref/` 与 golden 是真值来源，不能迁就 DUT。`gen/` 约束随机、`guest/vmon/`、`linux/`、`waivers/`、`bugs/` 仍是后续目标，目前没有落盘 QEMU 交叉、随机生成器或正式豁免台账。

## M1 回归(冻结核心 `e102c075...` 复测 12/12 PASS，23:37:55；初测 `cd5a622a...` 归档)

| 用例 | 内容 | 归档实测 |
|---|---|---|
| T-M1-001 | 复位取指、NOP、HLT | PASS 4 事件 |
| T-M1-002 | MOV imm32 / imm8 到 GPR | PASS 18 |
| T-M1-003 | MOV reg-reg / load-store / 符号扩展 | PASS 28 |
| T-M1-004 | ADD/ADC/SUB/SBB/CMP 边界与标志 | PASS 31 |
| T-M1-005 | AND/OR/XOR/TEST 标志 | PASS 26 |
| T-M1-006 | INC/DEC 保留 CF | PASS 37 |
| T-M1-007 | Jcc 全 16 条件、rel8/rel32 | PASS 135 |
| T-M1-008 | JMP/CALL/RET/PUSH/POP/嵌套栈 | PASS 22 |
| T-M1-009 | 0x66/0x67、16/32 位寻址与 SIB | PASS 35 |
| T-M1-010 | 全 trace 逐条回放 | 每个镜像强制逐条比较 |
| T-M1-011 | 保留/未支持编码 -> #UD 最小桩 | PASS 5(4 提交 + 1 异常)，仍登记 conditional |
| T-M1-012 | NEG/NOT 进位与零/符号/奇偶标志 | PASS 21 |
| T-M1-013 | 未对齐 1/2/4B 访存与地址边界 | PASS 18 |

v1.2 的跨 16B 取指行停住、`66 0D` 吞下一条 66 等失败已由设计修复；旧现象保留在 `docs/verification.md` 0.1 作为历史。M1 #UD 仍是最小终止桩，不代表完整异常交付。

## M2 实模式指令纵切片：23 例全 PASS(冻结核心 `e102c075...` 复测 23:38:04；初测 `cd5a622a...` 归档)

全部从实模式复位入口运行，期望来自独立 `ref/m2_ref.py`，不是 RTL 输出。

| 用例 | 覆盖内容 | RTL 实测 |
|---|---|---|
| T-M2-001 | SHL/SHR/SAR 8/16/32 位，imm8/CL，计数 0、掩码后计数、寄存器/内存目的与边界 | PASS 57 |
| T-M2-002 | ROL/ROR/RCL/RCR 8/16/32 位寄存器/内存；仅 CF/count=1 的 OF；进位驱动循环 | PASS 85 |
| T-M2-003 | SHLD/SHRD 16/32 位，imm8/CL，计数 0/16/32/33、等于宽度、寄存器/内存 | PASS 61 |
| T-M2-004 | MUL/IMUL 8/16/32 位单操作数、两操作数 0F AF、三操作数 69/6B、溢出边界、内存 | PASS 67 |
| T-M2-005 | DIV/IDIV 8/16/32 位正负商余、32 位大商、上半保留、内存除数 | PASS 62 |
| T-M2-006a..h | 8 个除零/商溢出 #DE 边界：8/16/32 位 DIV 与 IDIV | PASS 共 8 例 43 事件(37 提交 + 6 异常) |
| T-M2-007 | LEA(16/32 寻址、负位移、回绕)、MOVZX/MOVSX、CBW/CWDE/CWD/CDQ、BSWAP；标志不变 | PASS 69 |
| T-M2-008a | SETcc 全 16 条件寄存器/内存、部分寄存器保留；BT/BTS/BTR/BTC 寄存器/内存/超宽偏移 | PASS 136 |
| T-M2-008b | BSF/BSR 16/32 位寄存器/内存源，仅非零输入(ZF=0、目的值已定义、上半保留) | PASS 35 |
| T-M2-009 | MOVSB/W/D 正/反向、32 位地址 STOSD、前缀 MOVSD、CF 保持、地址更新 | PASS 44 |
| T-M2-010 | LODSB/W/D 部分写，REP LODSD/REP STOSW，F2 F3 同为无条件重复，计数 0 单次提交 | PASS 49 |
| T-M2-011 | REPE/REPNE CMPS/SCAS 提前终止/耗尽、66 前缀、非重复形式、CX/ECX、首尾标志 | PASS 65 |
| T-M2-012 | 累加器型 IN/OUT 全部 8 个基础 opcode；DX/imm8、66 忽略、固定/未映射/scratch、EFLAGS 保持 | PASS 43 |
| T-M2-013 | 乘 0、最大积、最小有符号平方溢出、DIV/IDIV 最大可表示商、负数余数、上半哨兵 | PASS 90 |
| T-M2-014 | DF=1 重叠 REP MOVSB 倒序正确、倒序 STOSW/LODSB、CX=1、上半保留、CF 保持 | PASS 45 |
| T-M2-015 | 全 GPR 哨兵 + EFLAGS=0x003 下内存除零：GPR/标志/内存不变、后续不提交、仅 vector0 无错码 | PASS 11(10 提交 + 1 异常) |

### M2 模型约定与独立纠错

- **标志掩码**：SHL/SHR/SAR 计数取 CL/imm8 低 5 位，计数 0 不改标志；OF 仅 count=1 按约定定义，逻辑移位 AF 固定 0。ROL/ROR/RCL/RCR 只改 CF，count=1 才有定义 OF；MUL/IMUL 只保证 CF/OF 溢出语义，其余位按掩码不比；DIV/IDIV、MOVS/STOS/LODS 不改标志。
- **REP 提交**：计数 0 单次 `rep=0,iter_last=0,eip=下一条`；非零每次迭代 `rep=1`，前 n-1 次 `iter_last=0,eip` 回指 REP，末次 `iter_last=1,eip=下一条`。MOVS/STOS/LODS 的 F2/F3 都是重复；CMPS/SCAS 的 F3=REPE、F2=REPNE。默认地址宽 16 用 SI/DI/CX 并回绕，67h 用 ESI/EDI/ECX；操作数宽由 66h 决定。
- **模型自查非回填**：开发中按 SDM 旧位定义和手算向量修正 `m2_ref.py` 的 BT 族 CF 取反错误(旧位为 1 时 CF=1)；I/O 自测初稿把 imm8 IN 误当可寻址端口，按 DX/imm8 手算向量纠正。两处均未按 RTL 输出回填。
- **端口是仿真契约**：从机固定端口只读常量，`0090h/0190h` scratch 8/16/32 位读写并保留高位；不等同真实 16550A/PIC/PIT。
- **M2 的 #DE 边界**：006a..h 与 015 验证精确实模式终止桩，即精确 trace/不半写/停机；经 GDT/IDT 压栈、执行处理程序、IRETD 重试属于下面 PM 切片。

## Ring0 保护模式窄切片：14 例全 PASS(冻结核心 `e102c075...` 复测 23:38:16；初测 `cd5a622a...` 归档)

全部期望由独立 `ref/pm_ref.py` 先按公开 pm-core 契约与手算向量得到，经 `selftest_pm_ref.py` 460 条断言自测，再冻结 golden 对 RTL 严格实跑。测试台只读核心端口/调试口，不读写 RTL。

| 用例 | 独立验证内容 | RTL 实测 |
|---|---|---|
| T-PM-001_flat_boot | 复位实模式装载 GDTR/IDTR -> 置 CR0.PE -> 远跳转装载 CS 缓存 -> 平坦 32 位代码/数据 -> HLT | PASS 23 提交 |
| T-PM-002_segment_caches | GDT 多段缓存：DS/ES/FS/GS/SS 非零基址与限长、堆栈物理落点、选择子保留、LGDT/LIDT | PASS 47 提交 |
| T-PM-003_divide_error_retry | 内存除零 #DE 经 0x8E 中断门清 IF、压栈无错码；handler 修除数、IRETD 恢复 IF 后重试成功 | PASS 32 提交 + 1 异常 |
| T-PM-004_invalid_opcode_skip | 两字节非法 FE F8 -> #UD 经 0x8F 陷阱门保留 IF；修栈上 EIP、IRETD 跳过后继 | PASS 30 提交 + 1 异常 |
| T-PM-005_flags_stack | PUSHFD/PUSHFW/POPFD/POPFW 保留位、32/16 位压栈弹栈、CLI/STI 只改 IF、无特权检查/无延迟阴影 | PASS 64 提交 |
| T-PM-006_software_int | INT imm8 经中断门/陷阱门、INT3、OF=1 的 INTO；软件中断成功交付后提交指令、trace.eip 为下一条；OF=0 INTO 普通提交；不同目标 CS | PASS 45 提交 |
| T-PM-007_gate_failures | 9 种软件坏门：类型非法、RPL、TI、P=0、目标空 selector、非 present、读写数据段、DPL3、16 位代码段；恢复后错误码均 vec*16+2、无部分栈帧 | PASS 94 提交 + 9 异常 |
| T-PM-008_far_call_ret | Ring0 far CALL/RETF 独立定向：16/32 位默认操作数、选择子/栈帧布局、RETF/RETF imm16/RETF16 imm16 栈清理、目标 DB=0 契约 | PASS 72 提交 |
| T-PM-009_far_call_faults | 10 条坏目标 far CALL 精确故障：未提交、无目标副作用、保存旧 CS/ESP/EFLAGS，正确压 #GP/#NP 错误码，handler 修 EIP 后 IRETD 返回 | PASS 104 提交 + 10 异常 |
| T-PM-010_retf_target_faults | o32/o16 RETF 与 RETF imm16 的坏目标：先弹 EIP/CS 也不得部分提交；错误码 #GP/#NP，不改 CS/EIP/ESP，不吞立即数，可修复返回 | PASS 183 提交 + 15 异常 |
| T-PM-011_df_delivered_idt8 | 硬件 #DE 的门 P=0：先记录 #DE(0，无错码)，再升级一次 #DF(8，错码0)交付成功；handler 看到返回 EIP 原 DIV、EFLAGS/CS/EIP/err=0 栈帧，原 GPR/ESP 之外无副作用 | PASS 41 提交 + 2 异常 |
| T-PM-012_df_second_gate_invalid | 硬件 #DE 的门坏且 IDT[8] 也坏：trace 留 #DE 与 #DF 两次 raise，但 #DF 交付失败即终止；无 handler、无部分帧、GPR/ESP/CS 原值、无 DIV 提交 | PASS 26 提交 + 2 异常 |
| T-PM-013_soft_gate_to_gp_to_df | INT 0x80 的软件门 P=0 -> 必须 #GP(13, 错码 vec*16+2=0x802, 返回 INT 起点)；IDT[13] 坏 -> 升级 #DF(8,0) 交付成功；handler 的 IF/TF/NT 清除、ESP 与四字栈帧正确 | PASS 41 提交 + 2 异常 |
| T-PM-014_soft_gate_to_gp_to_df_terminal | 软件坏门 -> #GP(0x802) -> IDT[13] 坏 -> #DF(0) -> IDT[8] 也坏：只留两次 raise 后终止；INT 永不提交、无 handler、无部分栈帧、EFLAGS/GPR/ESP 原值 | PASS 26 提交 + 2 异常 |

- **严格比较**：每提交的 EIP、原始字节、长度、8 GPR、按契约掩码的 EFLAGS、CR0、CS/SS 基址、六段选择子、REP/iter_last；异常线比较 seq、向量、错误码、has_error、saved EIP；并比最终状态、GDTR/IDTR、段缓存数据效果与 RAM 窗口。异常入口后的 EFLAGS/ESP 效果由后续提交及最终栈帧 RAM 证明；trace 的异常事件在交付前快照，成功交付后的新 EFLAGS/ESP 从后续提交/栈帧验证。
- **已抓真实缺陷与修复**：
  1. 早期 trace.seg_sel 按内部槽位顺序打包，实际输出 ES,CS,SS,DS,FS,GS，违反 pkg/调试口契约的 CS,DS,ES,SS,FS,GS。验证侧未迁就 golden；设计修复后 PM 4 例转绿。
  2. 软件 INT 坏门错误码左移位数错：旧核心 `9d505513f3b48ade9c628b5dde03ef1df34e677d93946cb0d2578780086d6c10` 在 `rtl/xianli32_core.sv:1049` 实际生成 `vector<<3 | 2`，INT 0x80 坏门给 0x402；正确契约为 `vector<<4 | 2`=0x802。T-PM-013/014 在旧核心实跑失败，日志保存为 `results/pm_rtl_T-PM-013_soft_gate_fail.log`、`results/pm_rtl_T-PM-014_soft_gate_fail.log`，均显示 `event 26 exception: error_code expected 00000802 got 00000402`。设计侧确认并修复为 32 位 0x802，新核心 736a4c77... 重编后 PM 全量 14/14。失败日志保留为抓虫证据，不代表当前状态。
- **模型/测试自身纠错(未按 DUT 回填)**：初版模型对所有异常入口无条件清 IF，按 SDM 改为仅 0xE 清 IF、0x8F 保留 IF；修正 HLT 提交事件 EIP 为下一条；按公开契约修正 PUSHF/POPF 的保留位/16 位 POPF 清高半；软件 INT 成功事件的 TLS/EFLAGS 以交付后状态刷新；手算断言曾写错 GPR 顺序和栈检查范围(误把原 ESP 之上 GDTR 区域算入)，已修正自测本身。每次修改后重生成/重核对应 golden 并保留失败证据。

### 已发布的本核简化契约(不是完整 SDM)

- 保护模式只验证 Ring0；无 CPL/DPL 执行或 I/O 特权矩阵、无 TSS/调用门/任务门/16 位门；外部中断 `irq_i` 的测试台电平源窄定向单列于下一节，NMI 未验证。
- PUSHF/POPF 在实模式也走同一路径且不查特权；32 位 PUSHFD 压 `(eflags & 0x0FD5)|2`，16 位 PUSHF 压低 16 位的同掩码；POPFD 写 `(mem32 & 0x0FD5)|2`；16 位 POPF 从栈取 2 字节但有意把整个 EFLAGS 写为 `(mem16 & 0x0FD5)|2`(清高 16，已知简化偏差，不能当完整 SDM)。合法位仅 CF/PF/AF/ZF/SF/TF/IF/DF/OF，IOPL/NT/RF/VM 等读 0。
- CLI/STI 只置/清 IF 并提交，无特权检查、无 STI 延迟影子；PUSHF/POPF 也不查特权。上述行为是公开 pm-core 定向契约，不证明标准 x86 权限/时序已实现。
- INT imm8/INT3/INTO 仅在 CR0.PE=1 的本切片实现；INTO 且 OF=0 为普通提交。软件 INT 交付成功提交该指令为一条提交(trace.eip=顺序下一条)，saved EIP=下一条；INT3/INTO 压入 CS=当前 CS。软件中断帧 `[EFLAGS][CS][EIP]` 各 32 位、无错码；中断门清 IF，陷阱门保留 IF；均清 TF/NT。
- 软件门检查失败统一转 #GP(13, error=vec*16+2, 带错码)，保存 EIP=INT 指令起点，不提交原 INT、不写部分栈帧。#DF 固定 vec8、error0、带错码；硬件异常成功交付才改变栈/CS/IF/EFLAGS。任何异常交付中的门检查再失败(硬件非 #DF 或软件转出的 #GP)升级为一次 #DF(0)；交付 #DF 再失败或硬件 #DF 交付失败则终止。取门内存 err→#MC、取 GDT 内存 err→#DF 等总线异常路径未纳入本次 golden。错误码仅覆盖这些定向路径，不等于所有异常/权限错误码矩阵已验收。

## 外部可屏蔽中断 A 片(冻结核心 `e102c075...` 实测 10/10 PASS；旧候选 `cd5a622a...` 7/7 归档)

契约来源为 cpu-design-lead 发布、面向本核的窄实现，不是完整 SDM。资产：`ref/irq_ref.py`、`tools/build_irq_images.py`、`tools/gen_irq_expected.py`、`tools/selftest_irq.py`、`tests/irq/` 10 份自建 GDT/IDT 汇编、`golden/irq/` 10 份冻结期望、`rtl/tb_irq_golden.sv`、`tools/run_irq_rtl.py`。测试台用 store32 到 `0x001F00` 驱动小型电平请求源，请求保持到 `int_ack_o`；打印 `A seq vector` 供逐项比较，无任何架构期望常量。原 `tb_pm_golden.sv`、已冻结 PM/M1/M2 golden 不动。

**窄契约要点**：仅 Ring0、PE=1、IF=1、无阴影且指令边界采样 `irq_i && int_vec_valid_i`；实模式不采样，NMI 忽略。接受本身无 commit/异常事件；返回 EIP 为未执行的下一条，压原始 EFLAGS/CS/EIP、无错码，走既有中断/陷阱门规则(中断门清 IF、陷阱门保留；均清 TF/NT)。接受时恰一个时钟宽 ack 脉冲并锁存向量。`STI`、成功提交的 `MOV SS/POP SS` 置一条指令的阴影；`CLI` 立即屏蔽但不丢挂起源；REP 非末次迭代不采样，挂起 IRQ 延后到整条 REP 最后提交后的边界，这是基线延迟偏差，不是真正可中断 REP。**最新 e102 候选及独立模型**：POPF/POPFD 只有在提交时旧 IF=0 且新 IF=1 才置一条阴影；旧 IF=1 的写入不重复置，清 IF 不置。按 cpu-design-lead 确认，原先 POPF 无阴影是候选缺口，已由设计侧修复并在新 SHA 复验。

**外部坏门升级契约**：外部 IRQ 取门检查失败(如 P=0)记 `#GP` 交付失败，随后升级为一次 `#DF(0, 有错码)`，`saved_eip`/返回边界取原外部中断返回 EIP；中断门接受本身不发异常 trace，被中断指令不重发 commit。若 IDT[8] 是有效中断门，交付成功后才由处理器新增一个 #DF 异常事件，帧为 `[FLAGS][CS][EIP][err=0]`，中断门清 IF；若 #DF 再失败则终止，不再发第三个异常事件。部分写不回滚、原架构 ESP 不变重压等在合同里已说明，但本轮未取得独立实跑证据。

| 用例 | 独立期望(来自契约模型/手算) | 冻结核心 `e102c075...` 实跑 |
|---|---|---|
| T-IRQ-001_level_interrupt_gate | vec 0x82、中断门 0x8E，返回 0xF083，入口 EFLAGS=0x2(IF 清)，标记 A0010001/B0010002，30 提交/1 ack | PASS，30 提交，ack 正确 |
| T-IRQ-002_trap_gate_keeps_if | vec 0x83、陷阱门 0x8F，入口 EFLAGS=0x202(IF 留)，handler PUSHFD 得 0x202 写内存，34 提交/1 ack | PASS，34 提交，入口 0x202 |
| T-IRQ-003_cli_hold_sti_shadow | CLI 屏蔽且请求保持；STI 后一条指令仍先执行，随后才接受；返回 0xF088，35 提交/1 ack | PASS |
| T-IRQ-004_movss_shadow | STI 阴影与成功 MOV SS 新阴影叠加，只放行随后一条；返回 0xF088，34 提交/1 ack | PASS |
| T-IRQ-005_popss_shadow | POP SS 置一条阴影，下一条先执行；返回 0xF08D，36 提交/1 ack | PASS |
| T-IRQ-006_sti_cli_no_ack | CLI;trigger;STI;CLI…挂起源不应答；正常 HLT，标记 010006b0；32 提交/0 ack | PASS，0 ack，挂起源未丢 |
| T-IRQ-007_rep_movsd_delayed | ECX=3 REP MOVSD 三次迭代都先提交，ack 只在末次后；返回 0xF0B4，拷贝与标记正确；41 提交/1 ack | PASS |
| T-IRQ-008_popfd_shadow | IF=0 时挂起 IRQ；POPFD 0→1 后敏感 store(0x1204←1)必须先提交；ack seq23 return=0xF074 entry=0xF07F entry_eflags=0x2；handler 读回1并写标记；IRETD 后 EFLAGS=0x202；31 提交/1 ack | PASS，事件/标志/内存全等 |
| T-IRQ-009_bad_gate_to_df | 仅 IDT[0x08]有效、IDT[0x82]P=0。外部门失败 ack seq21 vec0x82 gate_fail=#GP err0x412 return=0xF05C；仅 seq21 一个 #DF(0) 异常事件；有效 handler 读出帧 [ESP]=err0,[+4]=EIP0xF05C,[+8]=CS8,[+12]=EFLAGS0x206；入口ESP0x1250，PUSHF 观察0x6；标记0xA0090001写[0x1200]，返回点哨兵0xBAD00999未写；38事件=37提交+1异常、1 ack | PASS，事件/帧/暂停/返回点全等 |
| T-IRQ-010_popfd_no_rearm | IF=0 挂起→STI 置IF并置阴影→被阴影的 POPFD 写 IF=1(旧IF已1)不得再置阴影；应 POPFD 后即 ack seq22 entry=0xF071 entry_flags=0x2，返回0xF066，handler 读[0x1214]初值0写[0x1210]=0并标0xA0100001；仅返回后才写哨兵0xDEAD0010；29提交/1 ack，最终EFLAGS0x202 | PASS，事件/顺序全等 |

- **冻结 SHA 实测**：补 T-IRQ-008/009 后运行器检测到 RTL 比可执行文件新，自动重编；日志内核实测核心 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`、TB `66f76d37...960a`。新增 T-IRQ-010 负向对照后全量输出并归档 `results/irq_ext_e102_rtl_vs_golden.log`(23:37:33)，`SUMMARY passed=10 failed=0 total=10`。T-IRQ-008/010 的期望由指令布局与 x86 阴影规则手推、先用独立模型自测；T-IRQ-009 的帧偏移在首版汇编里误把 [ESP] 当 saved EIP，经模型事件发现 [ESP] 是错误码、[ESP+4] 才是 EIP 后纠正程序，未按 DUT 改期望。旧日志 `results/irq_rtl_vs_golden.log` 保留为 `cd5a622a...` 候选 7/7 证据(另存 `archive_cd5a/`)。
- **旧预热基线(历史)**：同一测试台在旧核心 `fe69e236...` 上 `SUMMARY passed=1 failed=6 total=7`，日志 `results/irq_rtl_preimplementation.log`；仅 T-IRQ-006 因本应无 ack 而通过，不证明实现。该失败基线保留，不冒充当前状态。
- **自测**：`python verification/tools/selftest_irq.py` 用手算契约逐条断言向量、门类型、入口 EFLAGS、返回边界、标记字节、帧内容、REP 提交形状；`results/irq_ref_selftest.log` 10/10 全过。初稿曾误猜 T-IRQ-006 的 `pending` 和少数标记/地址，按契约修正测试本身；新增 008/009/010 时同样先纠正汇编偏移与断言里的十六进制字符串格式，未按 RTL 回填，未改 RTL。
- **未覆盖**：交付途中部分写/不回滚的定向故障注入、外部 IRQ 升级后坏 #DF 门/栈再失败终止、实模式/NMI/HLT 唤醒、真正 REP 中途可中断恢复、Ring3/TSS/LDT/调用门/分页、QEMU 交叉、随机与覆盖率/综合时序。B 片独立结果单列下节，不借此扩大 A 片结论。
- **B 片结论分开列**：PIC/PIT/UART 的独立实跑写在下一节，不回头改 A 片 10/10 的冻结日志。

## B 片 SoC 外设独立实测(核心仍 `e102c075...`；3 个场景全过，另抓到核心 A3 缺陷)

这一节由下级 `verify-b-periph2` 完成并回报，负责人复核落盘日志后并入。它与上面单核私有内存测试不同：运行真实 `rtl/xianli32_soc.sv` 集成(CPU + 外设 + 中断连线)，激励、汇编、监控台、判定器另写；`soc_b_build.log` 记录全部 RTL/汇编/二进制 SHA，四份结果均内嵌核心 `e102c075...1859e6` 及 SoC `e9f58b3a...e695`。期望来自协议/指令布局手算与自编程序；读 RTL 后另写的逐周期 `ref/soc_periph_ref.py` 只重放对外 IO 读、ACK 向量、引脚中断线、端口写，不回填 DUT 中间值，仅作周期级佐证，不单独算独立证据。

命令(仓库根)：`python verification/tools/soc_b_soc.py test t1 t2 t3`；A3 缺陷复现：`python verification/tools/soc_b_soc.py test moffs`。

| 场景 | 自编程序实际做的事与独立观察 | 结果 |
|---|---|---|
| T1 定时器/PIC | PIC 基址 0x30，PIT 模式 2 计数 400，解除 IRQ0 屏蔽并开中断；ISR 读 ISR/IRR、特定 EOI 0x60。17,911 周期无异常，11 次 ACK 全为向量 0x30；ISR 读到 ISR=1，RAM 记录 timer_count=11/eoi_count=11/bad=0，最终 IMR=FF | PASS 35/35，逐周期重放差异 0 |
| T2 UART 发送/FIFO 中断 | UART 基址 0x50、分频 3、FIFO 开；轮询发 `U2:`，再开 THRE 中断发 `uart-B-ok`+LF；ISR 读 IIR=0xC2、清 THRE、EOI 0x64；PIT 中断被掩后解除屏蔽。10,096 周期；监控台看见全部 13 帧字节、帧格式正确；11 次 UART ACK 向量 0x54，之后 1 次 PIT ACK 向量 0x50；ISR/IRR 最终清空 | PASS 51/51，逐周期重放差异 0 |
| T3 UART 接收/FIFO RDA 中断 | UART 基址 0x3E8、分频 2；空闲高之后外部 RXD 引脚在周期 5001 拉低送起始位，LSB-first 送 0x96；ISR 读 IIR=0xC4、取 RBR 清 RDA、EOI 0x64。6,390 周期；只交付 1 次 ACK 向量 0x64；读回字节 0x96、LSR=0x60，软件回读 SCR/DLL/DLM/LCR 正确，最终 IER/ISR/IRR=0，无发送帧 | PASS 40/40，逐周期重放差异 0 |

- **PIT 编程边沿观察(设计需确认，不计功能失败)**：T1 的 11 次中断里，首个 ACK(周期 1009)来自写 PIT 控制字/初值时 OUT 引脚出现的边沿；PIC 在 IF=0 时把它锁存，随后开中断合法交付。之后自由运行边沿 10 次，间隔恒 1600 周期，ACK 逐一跟上。这里没有把现象擅自改期望；建议设计方确认初始化边沿是否属于既定契约，固件应先初始化 PIT 再开中断，或预期并丢弃首个锁存 IRQ。
- **真实核心缺陷 `A3`**：`soc_b_moffs_store.asm` 中 `mov [0x0E00], eax` 被 NASM 编码为合法 `A3 00 0E 00 00`(MOV moffs32,EAX，平展 DS)。前一条 ModRM 立即数存储正常写入 RAM[0E04]；到 EIP=0x41 时日志 `EXC cyc=293 vec=0x06 err=0x00000000 saved_eip=0x00000041`，`END halted=0 cycles=293 traces=24 exc=1 eax=0x11223344`，RAM[0E00]=0、后续 RAM[0E08] 未写。`soc_b_obs_moffs.log` 的预期失败 1/5 为真实抓到缺陷的证据，不是验证脚本失败；已转设计负责人。修复后需重跑 `test moffs t1 t2 t3`，新核心哈希另记，不得回改本冻结日志。
- **B 片边界**：只证明上述三场景与逐周期可见 IO/引脚/ACK 形状；未测从片 PIC 经 IR2 级联、多源同挂起仲裁、轮转/特殊屏蔽/自动或非特定 EOI、电平触发重触发细项；未测 PIT 模式 0/3/4 与通道 1/2；未测 UART 奇偶/帧/溢出错与 break、FIFO 水位、多于单字节接收、FIFO 下 THRE 超时、modem 信号和更多分频。A1/A2 等其他累加器编码仅建议补查，不据 A3 一例武断外推。

## 历史失败证据与结果文件

- `results/m1_rtl_vs_golden.log`、`results/m2_rtl_vs_golden.log`、`results/pm_rtl_vs_golden.log`：冻结核心 `e102c075...` 的三组重跑(23:37:55 及其后；M2/PM 内嵌哈希，M1 由运行前后核心哈希确认)；`results/irq_ext_e102_rtl_vs_golden.log` 为该冻结核心 IRQ 10/10。`results/archive_cd5a/` 保留旧候选 `cd5a622a...` 的四组日志(23:31:16/24/34/37)。
- `results/soc_b_build.log`、`soc_b_harness_sanity.log`、`soc_b_t1.log`、`soc_b_t2.log`、`soc_b_t3.log`、`soc_b_obs_moffs.log`：B 片 SoC 独立验证的构建/环境自检/三场景通过/A3 缺陷复现日志；均记录 SHA256 与逐项 CHECK。harness sanity 仅验证设计者 hex 可重放，不算独立通过。
- `results/irq_rtl_preimplementation.log`：旧核心 `fe69e236...` 上 A 片 IRQ 预热基线 1 PASS/6 FAIL(预期)，只证明测试台可编译且不误绿；`results/irq_rtl_build.log` 为旧构建记录。`results/irq_ref_selftest.log` 为模型手算自测。
- `results/pm_ref_selftest.log`：PM 460 条手算断言通过(16 行，含每个自测名)。另有 `m1_ref_tests.log`、`m2_ref_tests.log`、`test_x86_flags.log`。
- `results/pm_rtl_T-PM-013_soft_gate_fail.log`、`results/pm_rtl_T-PM-014_soft_gate_fail.log`：旧版本 9d505... 上的真实失败复现，错误码 0x402 而非 0x802；修复后已转绿。
- `results/pm_rtl_software_int_trace_failure.log`、`results/pm_rtl_diagnostic_no_trace_selectors.log`、`pm_rtl_build.log`：早期软件中断 trace 失败、只读诊断(跳过选择子，不能当通过证据)与构建记录，均为历史/辅助材料，不是当前回归结论。
- `results/m1_rtl_vs_golden.log` 不内嵌哈希；当前版本以三组连续实跑时间和 M2/PM 日志哈希交叉确认。RTL 继续演进后必须重新生成全部日志。

## 边界与缺口(不要外推为整机通过)

1. **模式/内存**：PM 仅 Ring0 32 位受保护基础切片；无 Ring3、CPL/RPL/DPL 违规权限全矩阵(含 #SS/#NP 等完整设备)、TSS、分页/缺页/CR2/CR3、TLB shootdown、自修改代码取指一致性。M2 全部是实模式入口。A 片 IRQ 10/10 只在候选上覆盖窄契约定向，不外推。
2. **异常/中断**：冻结核心已通过外部可屏蔽 IRQ 的测试台电平源 10 条定向，含 POPF 阴影正负对照与外部 IRQ 坏门升级到有效 IDT[8] 的 #DF(0) 全帧；未做交付中途部分写/不回滚故障注入及坏 #DF 门/栈再失败终止，未验证 NMI、HLT 唤醒、真正 REP 中途被中断后恢复、#MC/#SS/#MF 等其余路径、硬件 #UD/#DE/#GP 矩阵的全部门故障组合(仅定向了软件 9 类坏门与硬件 #DE/#UD 代表路径)。未做 paging/TSS 所以无 Ring3 syscall 证据；B 片已有三个独立 SoC 场景全过并抓到 A3 缺陷，范围仅限上节，不代表外设全功能。
3. **指令**：B 片最小复现已证实 `A3`(MOV moffs32,EAX)未实现，提出 `A1/A2` 同族需补查；PM 未实测 PUSHA/POPA、SGDT/SIDT、LLDT/LTR/LMSW/SMSW/SLDT/STR、MOV CR/DR 全矩阵、POP 段寄存器、INS/OUTS、BOUND/ARPL、16 位门/任务门、XADD/CMPXCHG8B/LOCK 等。BSF/BSR 零源置 ZF=1 且目的未定义只按掩码约定；16 位字符串地址 0xFFFF 跨界回绕未有 RTL golden。部分指令也许设计侧自测，但不属于本目录独立已验范围。
4. **真值强度**：当前是手算定向 + 独立 Python 模型，尚未对接固定版本 QEMU/真机交叉；模型和 RTL 可能同错于契约/未定义位。仍需把公开 pm-core 简化与完整 SDM 分开，不能把上述 14/14 当标准 32 位 x86 保护模式认证。
5. **自动化与上板**：无约束随机生成/种子最小化/自动缩减，无逐拍协议 SVA(valid/ready 保持、trace/exc 互斥、X)、无失败波形窗口，无覆盖率采集/形式化证明；未做 Yosys/Vivado 综合、资源/LUT/BRAM/DSP、时序、BRAM 初始化或片上调试追踪开销。寄存器数 460 条是模型自测断言，不是硬件覆盖率。未跑综合/布局布线/上板。

### 架构计划与工程资产编号提醒

`testplan.json` 的 95 条是架构级验收计划；`tests/m1`、`tests/m2` 的编号是实际工程用例，同号不保证同义。M2 资产 23 例只覆盖计划的相关子集；PM 的 14 例是窄切片，不能把计划中的保护模式/权限/系统指令项标记完整完成。映射只表示已落盘资产范围：

| 架构计划范围 | 已实测工程资产(仅该切片转绿) | 仍缺/不等价部分 |
|---|---|---|
| M2 计划移位/双移位/位域 | 资产 001/002/003/008a/b 的已列子集 | 随机、交叉、覆盖率 |
| M2 计划乘除/#DE | 资产 004/005/006a-h/013/015 | 实模式 #DE 仅终止桩；保护模式路径见 PM003/011/012 |
| M2 计划串操作/端口 | 009/010/011/014/012 | INS/OUTS、16 位跨界回绕、真实外设 |
| M2 计划保护模式/标志/系统指令 | PM 001..014 的 Ring0 子集；IRQ 001..010 的外部中断窄切片 | Ring3/TSS/分页、外部中断/异常余项、权限矩阵、其他系统指令 |
| M2 计划累加器专用形式 | B 片独立抓到 A3 未实现；89/C7 已回归 | A3 修复与 A0/A1/A2 独立定向，待设计处理 |
| B 片外设集成 | 定时器/PIC、UART 发送中断、UART 接收中断三场景 35+51+40 检查全过 | PIC 其他模式/级联、PIT 其他模式/通道、UART 错误与更多 FIFO/分频、PIT 边沿契约确认 |

M0/M3/M4/M5/M6/OPT 其余项未完成；M1 12/12 只对应当前 12 个定向 golden。

## 接下来做什么

1. **守住可复现基线，先处理 A3**：cpu-design-lead 已确认 `e102c075...` 为 A 片最终冻结 SHA，不再重复长跑；引用四组 59/59 与 B 片三场景日志及证据边界。设计负责人应修核心 `A3` 并补 `A0/A1/A2` 与 `89/C7` 回归，随后新核心哈希下重跑三组 B 场景和 A3 最小例，另存新日志，不覆盖冻结证据。
2. **继续独立定向，优先边界而非数量**：A 片已实证 POPF 0->1 阴影/旧 IF=1 不重复置/坏门转有效 #DF；后续补交付中途部分写、坏 #DF 门或栈终止、真正 REP 窗口等。B 片已有三场景通过及 PIT 编程边沿待确认；可继续补 UART 错误注入/FIFO 多字节/从片 PIC 级联，再向 Ring3/TSS、分页/缺页/TLB 推进。
3. **补强真值与量化门槛**：固定版本 QEMU i386 TCG 交叉(先签名级再提交级)、约束随机与最小化、协议断言/失败波形、覆盖率与资源时序预算；之后才评估最小自测内核或 Linux 启动，仍须区分「指令切片通过」「保护模式子系统通过」「32 位 Linux 跑通」。
