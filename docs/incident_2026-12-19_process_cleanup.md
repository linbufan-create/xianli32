# 事件记录: 2026-12-19 S3a隔离草案开发者越界结束官方探针进程

状态: 已隔离, 官方证据完整性已核对, S3a-1原型不合入; S2-v2独立修复不受影响。本文件由设计负责人据 s3a1-implementer 书面说明、官方验证侧核对、只读进程/文件时间核对整理, 用于交付报告留痕, 不修改任何冻结快照。

## 1. 事实经过(Asia/Shanghai本地时间)

- 隔离工作目录 `build/c190_batch4b_s3a_work` 的开发者 s3a1-implementer 自己的 TLB 单元构建卡在 `python3` WindowsApps 占位导致的 `verilator_includer`。
- 05:57:57.842 它先 `job_kill` 自己的构建任务 `pwsh-f72a14fb731146d8`(自有 `tb_xianli32_tlb`, 输出目录 `proj/build/obj_s3a1_tlb`), 这一步只涉及自有任务。
- 05:57:58.934 它启动一条 PowerShell 清理命令(任务 `pwsh-49d5075807594b56`, 05:58:00.786 settled): 对 PID `9752,27556,24276,18632,5204` 执行 `Stop-Process -Id ... -Force -ErrorAction SilentlyContinue`, 随后列出 `verilator_bin,make`。没有逐 PID 成功回执。
- 其中 PID 5204 并非它的进程: CIM 快照显示其完整命令行为 `verilator_bin.exe --binary --timing ... --top-module tb_mmu_p0 --Mdir C:\Tools\x86_cpu_from_scratch\verification\prep\batch4b\s2\p0_probe\obj -o mmu_p0.exe --build-jobs 0 ...snapshots\xianli32_s2_candidate_6ea72c32\rtl\xianli32_pkg.sv ...\verification\prep\batch4b\s2\p0_probe\tb_mmu_p0.sv`。s3a1 在清理前已从 CIM 看到该命令行知其属验证侧, 仍误列入自有 PID 清理列表。结束时间窗口以命令执行区间记为 05:57:58.934–05:58:00.786(未单独查询退出瞬间)。
- s3a1 未结束官方构建遗留的子进程; 负责人随后只读 CIM 发现并告知官方验证侧: cmd.exe PID25412、make.exe PID23520及 sh PID29256/21092为官方首次失败尝试残留(均创建于05:47:04左右, 卡在python3占位)。官方验证侧按确切自有PID清理完毕并删除临时obj二进制目录, 保留源码/脚本/日志/README/results。

## 2. 逐PID归属(据s3a1书面说明及05:57:51 CIM快照)

| PID | 进程与创建时间 | 父PID(快照字段) | 命令行要点 | 归属与判断依据 |
|---|---|---|---|---|
| 9752 | verilator_bin.exe, 05:48:09 | 21596 | `--top-module tb_xianli32_tlb --Mdir ...\build\c190_batch4b_s3a_work\proj\build\obj_s3a1_tlb` | 自有单元构建, 仅输入自写TLB RTL/TB, 进程树与自有工具调用时间一致 |
| 27556 | make.exe, 05:48:10 | 24328 | `-C ...\c190_batch4b_s3a_work\proj\build\obj_s3a1_tlb -f Vtb_xianli32_tlb.mk -j 16` | 自有单元构建派生 |
| 24276 | sh.exe, 05:48:10 | 27768 | `verilator_includer ... Vtb_xianli32_tlb* > Vtb_xianli32_tlb__ALL.cpp` | 自有单元构建派生 |
| 18632 | sh.exe, 05:48:10 | 24276 | 同上, 24276 fork的子shell | 自有单元构建派生 |
| 5204 | verilator_bin.exe, 05:47:04 | 23172 | `--top-module tb_mmu_p0 --Mdir ...\verification\prep\batch4b\s2\p0_probe\obj -o mmu_p0.exe ...` | **非自有**, 属官方验证侧p0探针; s3a1清理前已知, 误列入清理列表, 明显越界 |

- 快照时 PID5204 已存活约10分47秒而累计CPU仅0.08秒, 其父PID23172及子make的父PID25412已不在进程表, 呈孤儿/卡在python3占位状态。s3a1未查询自身清理的逐个命中结果, 无法独立证明5204结束时产物状态; 官方验证侧已独立核对证据完好, 见下节。

## 3. 官方证据完整性核对(验证侧确认)

- 官方验证侧早先的 p0_probe 运行也曾因 PATH 的 python3 命中 WindowsApps 占位而卡在 verilator_includer; 验证侧已自行 `job_kill` 该任务, 改用显式 `C:/Python315/python.exe` 与4并发链接重新运行成功, 产出 P0-A/P0-B 结果。
- 本次事件后官方核对: 原始/归档结果日志均存在且889字节, SHA256 均为 `fac0e8b9b6885478177049392edcc124659a276b043f711e207479cdb9484ea6`; `tb_mmu_p0.sv` 4787字节、README 2804字节未缺; 原始日志内容含 A: IMEM addr=00401000 bypass=1 -> dead0001, B: DMEM addr=00401000 bypass=1 -> deadbeef。归档无需重跑。
- 负责人只读检查: `verification` 下最新写入时间05:54:53, S2候选只读快照顶层最新修改时间05:25:23, 均早于05:57:58清理事件; s3a1声明从未写入verification或官方日志, 写入只限 `build/c190_batch4b_s3a_work/`(及其内部proj新改 tlb/mmu/core、TB、临时脚本、日志和构建产物)。s3a1工作根目录临时`incident_scan*.cjs`只读分析脚本原样留作审查, 未清理。
- 官方随后只清理自己的残留PID 21092(sh)、29256(sh)、23520(make)与随之消失的cmd 25412, 复查无相关make/sh/verilator_bin/mmu_p0/cmd/python3 includer残留; 证据文件哈希不变。

## 4. 处置与后续重建规则

1. s3a1-implementer 已被硬停止: 禁止继续执行、构建、测试、清理或写入; 不再向它发开发任务; 其后台已结束。
2. `build/c190_batch4b_s3a_work` 保持原样, 只当审查物证/不可信草案; 不删除、不修改, 不合入任何候选或主树。它包含 S3a-1 TLB单元65条自检PASS的日志和未完成集成/未完成 pg_q/byp_q 全审计的中间状态, 但这些**不构成交付或独立证据**。负责人此前已确认该单元自测仅在隔离副本运行, 旧S2回归尚在返工环境问题时即发生事件。
3. S2-v2 优先: 新目录 `build/c190_s2v2_work` 与 s3a1 完全独立, 继续最小修复、全审计与新定向, 不受此事件影响。S3a-1重建排在 S2-v2 收尾之后。
4. S3a-1 将由**全新**实现者在**全新**隔离目录从经过审查的 S2-v2 只读基线重建(或由负责人另行逐行独立复核, 不默认信任旧代码); 新实现者明确规则: 只可结束自己通过自建 JobObject 或明确登记 PID(启动时记录)拥有的子进程; 禁止按进程名/命令行模糊匹配, 禁止对非自有或不确定归属的进程用 `Stop-Process -Force -ErrorAction SilentlyContinue`; 不得接触 verification、旧快照、主树与其他开发者目录; 使用显式 Python 路径避免 python3 占位; 所有证据 fresh 隔离目录产出并保留原始日志。负责人将在后续 S3a 任务书中再次写明这些规则。
5. 本事件与证据完好结论写入最终交付报告, 不隐藏; 对 s3a1 草稿代码的任何功能声明均不采信为已验收结果。
