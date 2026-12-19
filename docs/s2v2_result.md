# S2-v2 分页首请求 P0 修复候选交付说明

状态(2026-12-19 06:46 +08:00更新): **root已审并接受官方独立复验的受限签核**。签核范围仅 `xianli32_s2_v2_930ea9af` 对分页首请求 stale 翻译 P0 的修复(S2 walk-only 范围), 不等于完整4B/Linux签核。官方核验快照哈希67/67一致且仅 `xianli32_mmu.sv` 差异; 官方独立新写非恒等探针新RTL 33/33通过、同探针旧RTL 26/33失败; 冻结包设计侧MMU定向223/223与CPU级定向52/52被官方记录; 官方补测其旧独立矩阵在新隔离候选副本重跑73/73全绿(M1 12, M2 37, PM 14, IRQ 10)。**设计侧31脚本全量回归与旧725项全套仍仅为设计侧自报结果, 官方未全量重跑该两套, 不写成官方复核。** 旧S2候选 `xianli32_s2_candidate_6ea72c32` 不修改、不签核。所有证据以 [只读快照](../snapshots/xianli32_s2_v2_930ea9af/SHA256SUMS.txt) 内原始文件与官方独立报告为准。

## 1. 冻结产物与哈希

- 只读快照: `C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af` (68文件: 15份RTL+evidence目录+顶层SHA256SUMS.txt, 全部只读)。
- 顶层 `SHA256SUMS.txt` SHA256: `930ea9af6a42a3bcec1b5800ebaaf4c3f122a394162978444c668e68455769bd3` (即冻结前缀930ea9af)。
- `rtl/xianli32_mmu.sv` SHA256: `85c4d9fad9badf79625b0be87ad0e99291a1a2caf9491b560f048b5f2213a059`; 旧S2候选为 `7e3b1b93d6b5ef79123df0ca0590e6218b405ca06e0fc91b082226e9ef555189`。其余14份RTL哈希与旧S2候选一致。
- 实现者报告: `build/c190_s2v2_work/S2V2_REPORT.md`, SHA256 `2760f1e60288435a86a92d57ba2c1add4ae152d2bcd29e9c8edc5ef952f796cd`。报告与原始日志留工作目录; 冻结证据副本在快照 `evidence/`。

## 2. 根因与唯一RTL修复(完整diff见 evidence/s2v2_mmu.diff)

旧 `xianli32_mmu.sv` 的 `M_IDLE` 对 fetch/prb/ld 三类请求先非阻塞赋值 `pg_q <= cr0_pg_i`、`byp_q <= ...`, 随后在同一拍调用 `start_walk_f(...)`; task 读取 `pg_q/byp_q` 得到旧值, 因此本拍决定直通还是走页表时用了上一请求的旧分页/旁路状态。结果: reset 后首次置 CR0.PG 的首取指/首数据可能绕过页表直通, bypass 后紧接普通请求可能错误沿用旁路。旧自测725项多依赖恒等映射等场景而未命中首请求/交替组合, 不能证明该路径正确。

实现者被要求全文件审计全部 task/function 调用点, 结论同类旧值读取共3处, 即 `M_IDLE` 的 fetch、prb、ld 三请求分支; 其余 `finish_pf/busfail/pde_result/pte_result/push_write/deliver_ld/wr_result` 调用点只读已锁存稳定寄存器。修复只动 `rtl/xianli32_mmu.sv`:

1. `start_walk_f(input logic [31:0] wla, input logic pg_en, input logic bypass)` 用显式入参判断 `if (pg_en && !bypass)` 决定进入 walker 还是直通, 不再读同拍旧的寄存器值。
2. 三个调用点分别传入当拍输入: fetch `(wla, cr0_pg_i, 1'b0)`; prb `(prb_la_i, cr0_pg_i, 1'b0)`; ld `(ld_addr_i, cr0_pg_i, ld_bypass_i)`。
3. 删除已无读者的 `byp_q` 声明/复位/三处赋值, 不保留误导性端口或兼容注释; `pg_q` 保留给 `M_EVAL` 的 `C_PRB` 跨页第二阶段等需要锁存上下文之处。未引入TLB, 未改状态机/位宽/权限算法/其他模块。

## 3. 新增定向与实跑证据(实现者自测 + 负责人独立重跑)

- **直接MMU定向** `evidence/sim/tb_xianli32_mmu_s2v2.sv` + 脚本: 新RTL `223 PASS / 0 FAIL`, `DIRECTED_MMU_RESULT PASS`, `mmu_pf_events=14`。细分: reset首请求4/4(fetch/prb/ld读/ld写四类各覆盖), 6x4 prev->next交替矩阵24/24, normal后bypass 9/9, 权限/页故障16/16, prb非恒等/跨页/权限9/9。旧RTL同一TB对照: `103 PASS / 120 FAIL`(reset首请求4失败、矩阵8失败、bypass 9失败、权限16失败、prb 9失败), 日志 `evidence/logs/s2v2_mmu_old.log`。
- **负责人亲跑**: 在全新 `build/c190_s2v2_lead_check` 以快照 `rtl` 与 `evidence` 源文件通过 `scripts/run_s2v2_mmu_directed.ps1 -Tag lead` 重新编译运行, 结果 `checks_passed=223 checks_failed=0`, `DIRECTED_MMU_RESULT PASS`, `sim_rc=0`, 构建与仿真日志 `build/c190_s2v2_lead_check/build/s2v2_mmu_lead.log`。这是负责人复核, 不是官方独立验收。
- **CPU级定向** `evidence/sim/tb_xianli32_s2v2_cpu.sv` + `sim/tests/s2v2_cpu_main.asm`: 设计侧新RTL `CPU_DIRECTED_SUMMARY checks_passed=52 checks_failed=0 io_count=1 exc_seen=1 pf_count=1`, PASS; 旧RTL `checks_passed=20 checks_failed=32`, FAIL, 旧RTL `sig=00000000`, `stage2_tag=0`, `io_count=0`。新RTL记录: 开PG后首三条总线为 `#0 D RD PA20000(PDE) -> #1 D RD PA21004(PTE) -> #2 I RD PA401e0`(VA11e0的非恒等映射别名), 随后进入非恒等 stage2 `PA60000`; 普通ld读PA70000/写PA70004/回读, 诱饵物理区未被写; INSD探测恰好一次端口事务并写回; 对非恒等RO页INSD触发 `#PF err=03 cr2=81000`, pf_count=1, EA/EDI回滚且可恢复。日志 `evidence/logs/s2v2_cpu_new.log` / `s2v2_cpu_old.log`。官方独立另写探针(不是本表设计侧CPU定向)结果见下节。
- **S2完整旧自测**: `evidence/logs/s2_main.log` 末行 `BATCH4B S2 SELFTEST PASS`, 报告统计725 CHECK PASS/0 FAIL, 34页故障/异常事件; 与基线一致。

## 4. 全量回归31/31与首次5红根因/修复对照

最终隔离副本 `scripts/run_regression.ps1`: 31脚本 PASS, 0 FAIL, 退出0; stdout `evidence/logs/final_regression_stdout.log` 末行 `REGRESSION PASS`, 31份原始日志在 `evidence/logs/final_regression/`。其中 lint 与 batch2 lint 均LINT PASS, batch1 11/11 PASS, batch4b s1/s2/s3a脚本目录中现有适配项通过; 新增 `run_s2v2_cpu_directed.ps1`、`run_s2v2_mmu_directed.ps1` 也纳入全量并PASS。

首次隔离全量sweep为 **26 PASS / 5 FAIL**; 5份红原始日志完整保留在 `evidence/logs/red_first_sweep/`, 不是功能回归失败, 也没有删除/改写红灯证据:

| 首次红脚本 | 根因 | 修复(仅隔离副本) | 复跑对照 |
|---|---|---|---|
| `lint.ps1` | 删除读取后残留 `logic byp_q` 及其赋值, 触发未用信号告警 | 删除残留声明/复位/赋值 | LINT PASS |
| `run_batch2_lint.ps1` | 同上 | 同上 | LINT PASS |
| `run_batch1_regression.ps1` | 嵌套11例中仅 `lint.ps1` 因同一byp_q告警失败, 其余10功能例已PASS | 同上, 未改任何断言/程序 | 11/11 PASS, failed=0 |
| `run_batch2_selftest.ps1` | 脚本硬编码旧根相对路径 `build/c190_batch2/batch2*.hex` | 修隔离副本脚本产物/运行路径为包内自包含 | PASS |
| `run_batch2_neg.ps1` | 同上 | 同上 | PASS |

## 5. 官方独立复验与受限签核(2026-12-19 06:42 lead转达, root已审接受)

- 官方核验: 快照哈希67/67一致, 仅 `xianli32_mmu.sv` 有差异。官方**独立新写**非恒等首请求探针: 新RTL **33/33 PASS**, 同一探针旧RTL **26/33 FAIL**(7失败), 直接可复现旧候选P0及修复有效; 这是官方独立证据, 不是引用设计侧223/52。冻结包内设计侧MMU定向223/223、CPU级定向52/52通过由官方记录。官方补测其**旧独立矩阵**在新隔离候选副本重跑 **73/73全绿**(M1 12, M2 37, PM 14, IRQ 10), 与设计侧batch1脚本不是同一套证据。**设计侧31/31脚本全量回归与旧725 CHECK全套仍仅记设计侧自报结果, 官方未全量重跑, 不写成官方已复核该两套。**
- **签核范围**: root审阅后接受受限签核, 仅签核 `xianli32_s2_v2_930ea9af` 对首请求 stale 翻译 P0 的修复(S2 walk-only 范围)。官方独立证据为哈希67/67、独立新探针新33/33旧26/33、设计侧冻结包223/223与52/52、官方旧独立矩阵73/73(M1 12, M2 37, PM 14, IRQ 10); 设计侧31/31与725全套只设计自报未官方全量。它不等于完整4B签核, 更不等于完整i386兼容、TLB/A-D已实装、Linux启动或FPGA时序/综合通过。若后续官方补测发现真RTL回归由lead/验证侧透明记档。
- 快照保持只读不再改; 若官方补测发现真回归, 只在全新隔离目录返工并立即报root, 不覆盖本快照。S3a-1重建现获放行, 由全新实现在 `build/c190_s3a1_rebuild_work` 从经审基线从零开工, 在官方独立验收前只称草案。
- 历史异常语义研究结论(CR2自主契约/多写栈回滚披露)见 [exception_semantics_deviations.md](exception_semantics_deviations.md), 不在本次修复内夹带RTL改动。
