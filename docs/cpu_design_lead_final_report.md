# 星璃核 RTL负责人阶段交付报告(截至2026-12-19 08:25 +08:00)

本报告是设计侧的阶段交接与证据索引, 不替代官方独立验证报告。**当前没有完成真实Linux启动, 没有FPGA综合/上板, 主树 `rtl/` 未并入后续4A/4B候选。S3a-1草案 `snapshots/xianli32_s3a1_draft_dc5aeadb` 已由 root 裁定 draft 阶段验收(阶段签核), 范围严格限于冻结包已列假设与向量, 无未解释 RTL 功能红; 不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片。S2-v2的受限签核仅首请求stale翻译P0修复(walk-only), 不是完整S2/S1或4B/Linux签核。后续RTL阶段须经root另行批准后才能开工, 当前仅更新文档, 不动冻结包/主树/RTL。**

## 1. 任务边界与进展总览

- 工作仅在 `C:\Tools\x86_cpu_from_scratch`, 未触碰 `C:\Tools\z86_pc_minimal`。用户已定调处理器采用串行执行模型: 多周期状态机完成当前指令的取指/执行/提交后再取下一条; 不引入多条指令重叠、不提前为吞吐/面积大改; 乘除虽改为迭代时序器仍属于串行多周期基线的内部实现, 串行约束与例外说明见 `README.md`/架构文档。
- v1边界默认: 32位IA-32、无FPU/SIMD、无PAE/NX、单核、initramfs、串口headless; Linux材料优先复用z86_pc_minimal现有开源32位非PAE内核/BusyBox/工具链, 不足再下载, M6尚未进入真实内核启动。
- 已从架构蓝图推进到可编译/实跑的多版RTL候选: 基础整数/实模式/保护模式/批处理指令/软件中断/最小保护异常/串口与SoC自检, 再到32位分页最小模型。每步均有lint、定向自测或回归证据; 但定向绿不能写成完整i386或M2/M3整项独立通过。

## 2. 主要冻结产物与证据入口

| 快照/工作目录(只读证据不修改) | 设计侧状态与证据入口 |
|---|---|
| `snapshots/xianli32_final_251c67c5` | 基础最终合并版(主树 `rtl/` 同源); 旧核心与SoC/外设回归、hotfix及新增真实模式指令定向由官方/验证侧独立核验, 见lead归档与官方记录。 |
| `build/c190_batch1_hotfix` | 设计侧隔离热修: 8C/SMSW高位宽、MOV SS错误码、LMSW拼接、门错误码低两位; 负责人回归通过后归档热修证据, 后续并入候选由验证侧核验。 |
| `snapshots/xianli32_b4a_cmp8_19e7b351` | 4A(CPL0/3、TSS ss0/esp0、软件门、IRETD内外层、CLI/STI/POPF/IF) + CMPXCHG8B对齐原子修复合并候选; lead通报验证独立284/284通过, 可合并, 后续经S1继续验收。 |
| `snapshots/xianli32_s1_gapfix_c4120401` | S1修复版(文档/例外修订), lead通报官方独立验收通过。曾误加的目录内DEPRECATED标记已移出, 原只读快照清单恢复, 废弃说明只在同级sidecar。 |
| `snapshots/xianli32_s2_candidate_6ea72c32` | 分页S2首版, 自测725项绿但有真实首请求P0; **暂停签核, 不合入, 不修改**。 |
| `snapshots/xianli32_s2_v2_930ea9af` | 新S2-v2最小修复, 顶层清单SHA256 `930ea9af6a42a3bcec1b5800ebaaf4c3f122a394162978444c668e68455769bd3`; root已审接受官方独立复验的**受限签核**(仅walk-only首请求stale翻译P0修复; 官方哈希67/67仅mmu差异, 独立新写非恒等探针新RTL33/33、旧RTL26/33失败, 官方旧独立矩阵在新隔离候选副本重跑73/73全绿[M1 12, M2 37, PM 14, IRQ 10], 冻结包设计侧223/223与52/52被记录; 设计侧31脚本全量与725全套只设计自报未官方全量, 不等于完整4B/Linux)。证据见 [s2v2_result.md](s2v2_result.md)。 |
| `snapshots/xianli32_s3a1_draft_dc5aeadb` | S3a-1基础TLB重建草案(16项全相联TLB、提交边界装项、CR3/CR0/PG刷新、INVLPG选择性失效与取指行清空)。root亲核后 **裁定 draft 阶段验收/阶段签核**; 范围严格限于冻结包已列假设与向量, 无未解释 RTL 功能红; 顶层 `SHA256SUMS.txt` SHA256 `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`(275文件/274清单项)。官方独立实跑冻结原包36脚本=34 PASS+2预期旧架构红(旧无TLB假设下 `OBS_SIG bad0f00d`、`PTE读次数>=3`失败; 均非无法解释RTL缺陷且不计绿), 适配版725/725与兼容版56/56通过、漏刷负控仍红、适配仅新增20行刷新/只读观测/计数关系且原断言未删; 官方自有旧矩阵73、MMU/TLB探针75、core集成32、替换/优先级96、SoC131全过, 官方重编实跑设计冻结入口1647+1141+46+725+56零失败(自测真值仍设计方)。未覆盖非形式化、替换/同拍/异常路径穷举、ASID/PCID/PAE/4MiB/A-D/ring3页保护/可唤醒HLT/DMA一致性/真实Linux/FPGA综合; CR2跨页与多写栈回滚仍为契约限制。详见 [batch4b_s3a_plan.md](batch4b_s3a_plan.md) 第11节、[verification.md](verification.md)与 [verification/README.md](../verification/README.md)。 |

- 早期M1最小取指执行: `docs/milestones.md`、`README.md`收录lint/smoke/golden实跑命令与原始日志位置; 后续实装及回归命令以各冻结候选报告/README为准。
- 蓝图三份: [architecture.md](architecture.md)、[microarchitecture.md](microarchitecture.md)、[milestones.md](milestones.md); 另有 [batch4b_plan.md](batch4b_plan.md)、[batch4b_s3a_plan.md](batch4b_s3a_plan.md)、[batch4a_target_checks_matrix.md](batch4a_target_checks_matrix.md)、[exception_semantics_deviations.md](exception_semantics_deviations.md)与[isa_gap_audit.md](isa_gap_audit.md)。计划不是实装证明; 已实装范围以RTL与实跑证据为准。

## 3. S2-v2交付说明与首次5红根因/修复对照

**根因(单一功能缺陷)**: 旧 `rtl/xianli32_mmu.sv` 的 `M_IDLE` 对 fetch/prb/ld 先用非阻塞赋值更新 `pg_q/byp_q`, 同拍调用 `start_walk_f(wla)` 却读到旧寄存器值, 使分页开关刚置位后的首个请求或bypass前后切换用了上一请求的分页/旁路状态。725项旧自测未命中该真实首请求/非恒等组合, 说明覆盖不足而非无缺陷。

**修复**: 负责人要求全文件审计所有 `pg_q/byp_q` 同拍读写。实现者逐调用点核对后确认同类仅3处(fetch/prb/ld), 将 `start_walk_f` 改为显式入参 `(wla, pg_en, bypass)`, 三调用点传当拍 `cr0_pg_i` 与 `ld_bypass_i`, 删除无读者的 `byp_q` 声明/复位/赋值, `pg_q`仅在确需锁存上下文的路径保留。只改一份RTL(mmu), 其余14份哈希不变, 未夹带TLB或其他功能。

**验证**:
- 直接MMU新定向: 新RTL 223 PASS/0 FAIL; 旧RTL同台对照103 PASS/120 FAIL。覆盖reset首请求四类、24路前态->后态非恒等交替、normal/bypass、权限/故障、prb非恒等/跨页。
- CPU级新定向: 新RTL 52 PASS/0 FAIL; 旧RTL对照20 PASS/32 FAIL。实测PG开启首三条总线为PDE物理读->PTE物理读->VA 0x11e0到PA 0x401e0取指, 非恒等stage2、诱饵区未写、RO页INSD `#PF err=03 cr2=81000`可恢复。
- S2完整旧自测725 CHECK PASS保持。全量回归最终31/31 PASS, lint通过。负责人独立复制快照到 `build/c190_s2v2_lead_check`亲跑直接定向223/0通过。
- 首次隔离全量sweep为26 PASS/5 FAIL, 五红原始日志在候选 `evidence/logs/red_first_sweep/`: `lint.ps1`与`run_batch2_lint.ps1`因删读后残留`byp_q`触发未用告警; 删除残留后PASS。`run_batch1_regression.ps1`的11例中仅嵌套lint同告警失败, 删除残留后11/11 PASS。`run_batch2_selftest.ps1`与`run_batch2_neg.ps1`硬编码旧相对产物路径, 仅改隔离副本脚本为包内自包含, 未改断言/程序, 复跑PASS。详见 [s2v2_result.md](s2v2_result.md) 与快照evidence原始日志。

## 4. 隔离开发进程事故与防再发规则

- 事实: 已作废的旧S3a-1草案 `build/c190_batch4b_s3a_work` 开发者在自述清理挂死构建时, 使用`Stop-Process -Force -ErrorAction SilentlyContinue`一次性按名称结束5个进程, 其中包含官方验证侧的`p0_probe` verilator构建进程(PID5204)。负责人从官方核对到其原始/归档证据哈希未变、内容完整; 负责人也发现官方残留构建进程并通知官方自行按确切PID清理, s3a1无残留。该草案已隔离作废不合入, 其代码和中间绿日志不可信。
- 原始记录、逐PID时间线和处置见 [incident_2026-12-19_process_cleanup.md](incident_2026-12-19_process_cleanup.md) 与 `build/c190_batch4b_s3a_work/incident_scan*.cjs`、日志。
- 重建规则(后续任何实现者必须遵守): 只在全新隔离目录、只用唯一命名的构建输出目录; 仅可终止自己明确记录的确切PID或自有工具任务, 结束前核对实际命令行/父进程与归属; 禁止按名称/模糊匹配/静默忽略错误批量清理(尤其禁止`Stop-Process -Force -ErrorAction SilentlyContinue`及杀全部verilator/python/verilator_includer等); 禁止碰`verification/`、官方结果、只读快照、主树或其他子代理目录; Windows PowerShell 5.1与pwsh 7区分, Python使用显式可用解释器, 不杀所谓“残留”. 冻结只读快照创建后不在目录内增改任何文件, 废弃说明放同级sidecar。
- 新S3a-1重建实现者`s3a1-rebuild-implementer`一度按指示暂停待命并确认未写入、未编译、未启动进程; 后于06:42获重新放行, 在全新 `build/c190_s3a1_rebuild_work` 从经审S2-v2只读基线重建并完成上述 `dc5aeadb` 草案(后经root裁定draft阶段验收)。该实现任务已结束; 后续任何新RTL须经root另行批准, 且仍须遵守隔离目录/精确进程归属规则。

## 5. 残留风险与下一步

1. S2-v2已获受限签核(范围仅walk-only首请求stale翻译P0修复); 官方补测进展: 官方旧独立矩阵73/73(M1 12, M2 37, PM 14, IRQ 10)在新隔离候选副本重跑全绿, 加冻结包设计侧223/223、52/52、独立新探针33/33; 设计侧31/31与725全套仍仅设计自报, 未获官方全量复核。若后续补测发现真RTL回归, 立即报root并只在全新隔离目录返工, 已冻结快照保持只读不改, 不扩大签核范围。
2. S3a-1基础TLB(16项全相联、验收下限8、提交边界装项、失败尝试/中断入口零污染、CR3/CR0全刷、INVLPG选择性失效)已在全新 `build/c190_s3a1_rebuild_work` 从经审S2-v2基线重建并冻结为 `snapshots/xianli32_s3a1_draft_dc5aeadb`; 官方独立复验后 root 已 **裁定 draft 阶段验收/阶段签核**(范围严格限于冻结包已列假设与向量, 无未解释 RTL 功能红; 旧原包两条预期红、适配版725/725与兼容版56/56通过、漏刷负控仍红、官方自有旧矩阵73/MMU-TLB探针75/core集成32/替换与优先级96/SoC-外设131及官方重编冻结入口1647+1141+46+725+56零失败均已并列记录)。**不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片**; 非形式化证明、替换/同拍/异常路径穷举、ASID/PCID/PAE/4MiB/A-D/ring3页保护完整矩阵/可唤醒HLT/DMA一致性/真实Linux/FPGA综合均未完成, CR2跨页与多写回滚仍为已披露契约限制。冻结包、DRAFT_NOTICE与原测试一字节未改。
3. 下一阶段建议(仅供root批准, 当前未改RTL): 优先开独立小片 **S4a 可唤醒HLT与PIT IRQ0时钟唤醒/用户态抢占定向**(真睡眠可被屏蔽中断唤醒、无中断不误醒/不死锁、IF阴影、PIC/PIT/IDT精确交付与IRETD返回、CPL3->0->IRETD原子性、节拍积累), 稳定后再评估 **S3b 事务式A-D位更新与TLB缓存D一致性**、ring3页保护完整负例矩阵与VME等更广保护组合, 然后才是真实Linux材料启动到BusyBox自检。目前不能宣称完整S3a/S3b/S4/M6完成。
4. 精简保护模型已知偏离: 软件门/外层IRETD选择子窄化、CR2首错页基址与多写栈回滚为自选契约、PG=1跨4KB页CMPXCHG8B报#GP(0)、无任务切换/调用门/一致段/ring1-2等, 详见[exception_semantics_deviations.md](exception_semantics_deviations.md)、[isa_gap_audit.md](isa_gap_audit.md)与各候选合同附页。必须在后续Linux工作前逐项评估真实内核路径, 不将定向绿等同完整i386。
5. 主树与4A/4B候选的最终发版整合由lead/root决定, 负责人未擅自覆盖冻结只读快照或主树; 误加在S1只读快照目录内的废弃标记已移出, 原38文件清单保持, 废弃说明改放同级sidecar。
6. 本次root裁定后的文档同步(2026-12-19 08:25, 08:30稳定化): 已更新 `README.md`、`docs/isa_gap_audit.md` 第13节、`docs/batch4b_s3a_plan.md` 状态与第11节结果、`docs/verification.md` 0.13i、`verification/README.md` v3.9、`docs/cpu_design_lead_final_report.md`; `docs/s2v2_result.md` 的 S2-v2 受限签核记录保持。验证侧原始日志、独立报告正文、冻结快照 (`snapshots/xianli32_s3a1_draft_dc5aeadb` 等)及其 `DRAFT_NOTICE.md`/原测试未改。`verification/results/s3a1_draft_dc5aeadb_independent_manifest.txt` 清单含80条SHA256文件项; 头部说明行随刷新变化, 最终行数与清单自身SHA以当前文件现算/验证侧发布为准(不在被它哈希的文档里固化自引用值); `adaptation_diff_audit.txt` 实测SHA256为 `6f4a189b152d5fd30a9cfd1a1c77f5a6bfeea72acd59ce5bfc630786ea6ded40`(与root所给前缀 `6f4a189b` 一致, 尾部以实测全值为准)。
