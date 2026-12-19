# 星璃核 Xianli-32 发布基线索引 (D2 root 接受)

状态: 2026-12-19. **D2 干净发布候选已获 root 裁定接受并完成本地主树提升, 本地提交 `94a7622`; 代码提升提交尚未推送, 未创建发布 tag.** 本页是当前发布状态、只读快照与独立验证证据的唯一索引入口, 优先于各技术文档中保留的历史“当前状态”段落. root 裁定与两处残余例外见 [d2_release_acceptance.md](d2_release_acceptance.md). D2a 只统一文档与证据索引; D2b 是原只读候选; D2c 是在原载荷基础上只改两份说明文档并脱敏后的干净候选, 经官方增量独立复核后由 root 最终裁定. 详见[第 7 节](#7-d2b-独立只读复核结果与只读候选文档勘误).

## 1. 唯一 canonical accepted baseline

当前唯一 canonical 发布基线是只读快照 `snapshots/xianli32_s4a5_callret_4a977ced3acb/rtl/` 中的 16 个 SystemVerilog 文件:

| 项目 | 固定值 |
|---|---|
| 权威 RTL 路径 | `snapshots/xianli32_s4a5_callret_4a977ced3acb/rtl/` |
| RTL 文件数 | 16 |
| RTL 逐文件清单聚合 SHA256 | `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c` |
| `xianli32_core.sv` SHA256 | `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501` |
| 候选权威清单 `S4A5_MANIFEST.json` SHA256 | `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4` |
| 发布范围 | 到 S4a5 增量为准的已独立验收保护模式/integer/分页原型/TLB草案/ring3与可唤醒HLT/PIT中断增量, 加 D1 真实 C 冒烟; 不等任何完整里程碑 |

这 16 个文件同时是 S4a5 阶段增量的 RTL 与 D1 实跑所用 RTL, 两者逐字节一致. 取新能力只用这份基线, 不再把 `final_251c67c5` 当作包含 paging/TLB/ring3 的最新核.

## 2. 当前已接受能力与边界

| 能力切片 | 官方独立结论 | root 阶段裁定 | 严格边界 |
|---|---|---|---|
| S4a5 o32 保护模式 CALL/RET 中断交付增量 | 验证侧自写顶层探针 605 PASS / 0 FAIL, 只读审计 17/17, RTL 相对 S4a4 零差分 | 2026-12-19 13:28 阶段验收本增量 | 仅 12 个 o32 平坦形态 CALL/RET 正例(内部命中及个别边界)与负控, 真实 PIT->8259 IRQ0; 不含 FF /3、16位变体、调用门/任务门、一致段、越环 ring3 远调用、坏栈页故障、REP/PF、嵌套; 非完整 S4a5/M4/Linux/FPGA |
| D1 真实 C 裸机烟测 | `SUMMARY d1_independent pass=123 fail=0 total=123`; 独立重编/独立模型/自写顶层引脚探针; 相对 S4a5 16 RTL 逐字节未改 | 2026-12-19 14:30 接受为功能阶段通过, 仅限该 freestanding C smoke | 仅固定 32 位纯整数 C 小程序, Zig 0.17.1/Clang 22.1.8 预载到仿真 RAM, 平坦 ring0/IF=0; 不签 ROM/片外冷启动、完整 v0.1 boot gate、通用 C/ABI/libc、RTOS、完整 M5、严格恒定 UART bit/byte 周期、Linux/FPGA |

D1 固定证据: 扁平镜像 SHA256 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`; 两次运行均从真实顶层 16550 TX 引脚解回完整 413 字节/23 行, 末行 `XIANLI32 C DEMO PASS`, `CHECKSUM=095C788E`, ASCII SHA256 `80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178`; 独立改输入一字节的 mutant 得 `FF364494` 且只变预期四行. 设计侧报告与源产物在本地隔离目录 `build/c190_demo_c_smoke_cloud/`, 属设计证据, 不计为官方独立验证.

## 3. 验证索引

- [verification.md](verification.md) v3.18 是官方验证正式记录: 第 0.13r 节 D2c 干净候选增量独立复核(结论 `PASS_WITH_DISCLOSED_RESIDUALS`, 最终裁定见 [d2_release_acceptance.md](d2_release_acceptance.md)), 第 0.13q 节 D2b 独立只读复核, 第 0.13p 节独立 UART 时序审查(6760 条实跑), 第 0.13o 节 D1, 第 0.13n 节 S4a5; 历史版本行保留为沿革, 不代表当前基线.
- [verification/README.md](../verification/README.md) 是实测速查与证据路径入口; 官方原始证据在 `verification/results/`, 独立探针与原始运行记录在 `verification/prep/`, 各阶段只追加不改写.
- S4a5 官方证据: `verification/results/s4a5_4a977ced_independent_*`; D1 官方证据: `verification/results/d1_c_smoke_ac405a9c_independent_check.log`, `.json`, `..._evidence_manifest.json`; D2b 独立只读复核证据: `verification/results/d2b_independent_summary.json`, `verification/results/d2b_independent_evidence_manifest.json` 及 `verification/prep/d2b_review/` 下自写 runner/探针, 官方记录见 v3.17 第 0.13q 节.
- 契约与边界见 [s4a5_callret_contract.md](s4a5_callret_contract.md), [d1_c_smoke_contract.md](d1_c_smoke_contract.md) 第 0 节, [demo_v0_1_gap_inventory.md](demo_v0_1_gap_inventory.md); 指令缺口仍以 [isa_gap_audit.md](isa_gap_audit.md) 与各独立验证记录为准, 不把局部通过写成完整 i386.

## 4. 主树与 candidate 的关系

- **当前主树 `rtl/`** 已由 root 从 D2c 干净候选逐字节提升, 17 个文件为 16 个 S4a5 canonical RTL 源加 `SHA256SUMS.txt`, 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`. 它同时是当前发布基线源码和 S4a5/D1 证据对应的逐字节 RTL; 旧 `final_251c67c5` 仅留作历史保守基线.
- **D2a (文档统一, 历史阶段)**: 只把 README、架构/微架构顶部现状、里程碑、指令盘点、演示盘点与验证索引统一到本页; 旧冻结包、历史证据、RTL 与测试逐字节不动. D2a 本身不是发布验收, 不改变 canonical 基线; 后续状态以本次 D2 root 裁定为准.
- **D2b/D2c (候选与裁定)**: 原只读候选在 `build/d2_release_candidate_4a977ced`, 保持只读供审计; D2c 干净候选在 `release_candidates/d2c_clean`, 包含 151 个普通文件, 2,072,225 字节, 清单哈希 `5a11505033585127150ab611675dfda1634d6259c9ec7024aa4d7da4593d2da2`. 官方独立结论见 v3.17 第 0.13q 节与 v3.18 第 0.13r 节. root 已于 2026-12-19 接受官方披露的两处冻结件残余并授权本地提升, 详见 [d2_release_acceptance.md](d2_release_acceptance.md); 提升本身不新增实测, 远程推送, 发布 tag 和对外发布说明仍须用户确认后单独执行.
- **D2b 核验结果性质**: 官方独立只读复核认可的是隔离候选的静态载荷完整性、本轮用验证侧自写 runner 对候选 D1 的全新编译/双跑/引脚验证, 以及对逐字节相同 RTL 上既有已签 S4a5 独立证据的复用; 本轮官方未重跑 S4a5, 也未独立重跑 38 脚本旧全量. 设计侧 S4a5 自测 697 PASS / 0 FAIL 与旧全量 38 PASS + 2 条已知历史红(`run_batch4b_s2_selftest` 的 OBS_SIG 与 `run_s2v2_cpu_directed` 的 PT0)只是设计自报, 不称官方独立复跑; 候选未改 RTL/测试期望或掩盖旧红. 独立复核结论仍不是 root 验收, 不解除 commit/push/tag 须用户另行确认或旧快照只读约束.

## 5. 历史基线与状态用词

| 对象 | 状态 | 说明 |
|---|---|---|
| `snapshots/xianli32_s4a5_callret_4a977ced3acb` | canonical accepted baseline, 只读 | 当前唯一发布 RTL 基线; 内部 RTL 相对 S4a4 零差分, 新增独立证据只支持 S4a5 列举增量 |
| `snapshots/xianli32_s4a4_sti_4a977ced3acb` | 已阶段验收, 只读历史 | IF=0 挂起后开中断交付与 IF=1 STI 条件影子修正; 已被 S4a5 基线的 RTL 继承 |
| `snapshots/xianli32_s4a1/s4a2/s4a3/s4a4` 及更早 S1/S2/S3a1/final_251c 等 | 历史阶段/草稿/旧基线, 只读 | 各自只证明当时范围; draft 与废弃候选不作当前发布基线; 旧红和负控保留, 不删除或改写 |
| 主树 `rtl/` (`xianli32_s4a5_callret_4a977ced3acb` 同字节) | 已由 root 本地提升的发布基线源码 | 151 件与 D2c 干净候选逐字节一致; 旧 `final_251c67c5` 只留历史, 不再称当前主树 |
| `build/d2_release_candidate_4a977ced` | 原 D2b 只读候选, 历史审计归档 | 含 332 项(发布载荷加 `D2B_VALIDATION/`), 整目录不是发布包; 保持只读 |
| `release_candidates/d2c_clean` | root 接受的 D2 干净发布候选, 只读归档 | 151 件全为发布载荷, 清单 `5a115050...3d2da2`; 本地已逐字节提升, 不把复制动作写成新验证; 远程推送和 tag 待用户确认 |

里程碑 M0-M6 的完整退出条件仍见 [milestones.md](milestones.md). 当前已阶段验收的只是上述窄化功能切片与后续规划无关; 未完成项包括但不限于完整整数/边界语义、页保护与可恢复缺页、RTOS、自包含冷启动、真实内核与 BusyBox、FPGA 综合上板. 任何“通过”须带切片名、范围、官方独立证据与阶段裁定, 不外推为完整 i386/Linux.

## 6. 已知低优先技术债: UART TX 起始相位

`xianli32_uart16550` 的 baud tick 分频器复位后自由运行, TX 从 IDLE 启动时不锁相到 tick; 这是真实位格相位偏差, 不是“之后每个位恒为 `16*div`”. 官方独立时序审查 v3.16 实跑 6760 条 0 异常(限 8N1、本组 DLL/DLM 配置、FIFO 预填两字节连续发送, 仅两帧未外推): 令有效位格 `T=16D`(`D=0` 时有效 `D=65536`), 第一帧 start 低宽 `w0=T-r`, 基础 clocks 的相位 `r` 在实测中覆盖 `0..D-1`(D=1..96 每相位穷尽, 大分频端点另测), 故相对 `T` 最坏缩短 `D-1` clocks, 小于 `1/16` 位宽; D=12 时首帧 start 为 `181..192`, 最坏短 11 clocks, D=65535 最坏短 65534 clocks. 两帧内全部 16 个数据位宽均精确为 `T`; 第一帧 stop 高到下一帧 start 为 `T+1`; FIFO 预填第二帧 start 低宽在 `D>=2` 为 `T-1`、`D=1` 为 `T`; 首 start 到第二 start 为 `10T-r+1`(D>=2 范围 `159D+2..160D+1`). 理想同频名义中心参考采样全部 PASS, 第一帧最坏最近翻转裕量 `7D+1` clocks(D=12 为 85/192=44.27%, 大D趋43.75%), 第二帧 `8D-1` clocks(D>=2); 这是接收裕量收窄风险, 不是本测量误码, 也不能宣称严格满 `16D` 起始位或任意对端/频偏/板级无误. D1 固定流量的原始观察保留: div=12 时 baseline 412 个字节起始间隔均 1920 clocks, mutant 首间隔 1912、其余 411 个 1920, 两次重复一致且所有帧/内容正确; 该观察只属其流量与相位切片, 不表示所有连续字节恒 1920. root 已接受不做严格恒定 bit/byte 周期实时保证, 不为此单开 S4a6 阻塞主线; 保留为已知低优先技术债, 只有用户明确要求严格时序或真实 Linux 驱动暴露问题时才另开隔离修复候选并全套复验, 不改冻结 RTL. 详见 [d1_c_smoke_contract.md](d1_c_smoke_contract.md) 第 0 节与官方 [时序审查报告](../verification/prep/d1_c_smoke/official_candidate/independent_probe/uart_timing_audit/REPORT.md).

## 7. D2b 独立只读复核结果与只读候选文档勘误

### 7.1 官方独立结论的范围 (非 root 验收)

官方验证侧已完成 D2b 独立只读复核并写入 `verification/results/d2b_independent_summary.json`, `d2b_independent_evidence_manifest.json`, [verification.md](verification.md) v3.17 第 0.13q 节与 [verification/README.md](../verification/README.md). 其结论仅是“隔离候选静态完整性 + 本轮 D1 全新重建与引脚验证通过 + 复用逐字节相同 RTL 上既有已签 S4a5 证据”; **不是 root 验收, 不是正式发布, 不授权提升主树、commit/push/tag**.

- **载荷与隔离**: 候选目录共 332 项, 其中发布载荷 151 件、2,064,144 B 的 SHA256 全部匹配; canonical 136 件中 133 件逐字节相同, 仅 3 个 runner 脚本有输出根/注释类路径便携改动, 16 个 RTL 逐字节及聚合 SHA256 未变, 载荷外溢 0. 其余 181 项是 `D2B_VALIDATION` 日志/编译缓存等证据与中间物, 不在载荷内且含本机路径/预编产物, **不能把整个候选目录当发布物打包或分发**.
- **D1 独立复跑**: 验证侧用自写 runner 从候选源码全新编译并双跑, 独立 checker 30/30; 平铺 `demo.bin` 重建 3140 B 与冻结件相等, 重建 ELF 仅非分配 debug 节因路径不同而异, 分配节全同; 两次顶层真实引脚均解回 413 B / 23 行, 两次各 412 个字节起始间隔全 1920 clocks, 终态与数据正确. 这里的“两次全 1920”只描述 D1 固定 baseline 流量/这两次复跑, 不是通用稳态保证.
- **S4a5 与本轮复跑边界**: 本轮独立复核**没有重跑 S4a5**; 结论沿用逐字节相同 RTL 上既有已签 S4a5 独立 605 PASS / 0 FAIL 证据, 并重核其 manifest 18/18 与源文件哈希 6/6. 本轮也未独立重跑 38 脚本旧全量; 设计侧 S4a5 697/0 与旧全量 38 PASS + 2 已知历史红只是设计自报, 不得写成独立复跑通过.

### 7.2 只读候选内过宽措辞的权威勘误

只读候选及官方证据均不得修改或增删文件. 下列候选内文字与 v3.16/v3.17 的实测边界不符, 以本节、第 6 节及官方 `verification.md` 第 0.13p 节为准:

- `build/d2_release_candidate_4a977ced/examples/d1_c_demo/README.md:157-164` 的 “Every later frame is steady 1920 clocks start-to-start” 与 “steady-state span is exactly 411 x 1920” 等, 必须限定为 **D1 固定 baseline 流量(divisor 12、该固定 413 字节轮询发送)的两次实测**: 首 gap 1920、其后 411 个 gap 各 1920; `verify_uart.py` 只对该固定 baseline 的后 411 个 gap 施加 1920 检查. 它不证明 RTL 对任意 FIFO 连续发送、任意流量或一般稳态每帧恒 1920. 该段描述的首 gap 1910..1921 也仅是 D1 divisor 12、FIFO 预填两帧的 start-to-start 切片; 一般边界见第 6 节: 两帧内 16 个数据位宽精确 `T`, 但首帧 start 低宽 `T-r`、首帧 stop 高间隙 `T+1`、排队第二帧 start 低宽 `D>=2` 为 `T-1`、`D=1` 为 `T`, 首 start 到第二 start 为 `10T-r+1`, 且只观察两帧不外推.
- `build/d2_release_candidate_4a977ced/D2B_CANDIDATE_REPORT.md:189-194` 的 “后续每帧严格 1920” 等同样只能读作 **D1 固定 baseline 两次已测运行及该示例 checker 的预期**, 不是所有后续帧的 RTL 一般保证; 不得由候选自测措辞覆盖 v3.16 的 6760 条单元实测与两帧边界. 候选报告保留原样作审计记录, 本勘误不落实为对只读候选的修改.

### 7.3 路径与可移植性口径

只读候选报告/日志含作者本机路径与 Zig 用户目录等绝对路径, canonical runner 也依赖宿主默认 MSYS2 / Strawberry / Python 等绝对工具路径. 虽然 3 个脚本做了路径便携补丁且验证侧在其隔离环境完成了本轮 D1 重建, **不得宣称全载荷零绝对路径、零环境依赖或任意跨机零配置可移植**. 本页的独立复核只证明本轮明确列出的隔离环境结果; 主树文档不据此承诺其他机器/工具版本可直接运行全部脚本.
