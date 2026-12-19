# 批次 4B S1 结果与验收附录(2026-12-19 04:30)

## 1. 状态与边界

- **状态**:S1 分页最小纵切片已在隔离目录实现并冻结为只读候选 `snapshots/xianli32_s1_c4120401`;设计负责人自测、设计侧独立同行验证(独立参考模型与测试台)、只读静态复审均已完成。尚待验证负责人/root 正式独立复跑与裁决。**主树 `rtl/` 未并入 S1**,仍为封版基线 `251c67c5`;旧快照与 `snapshots/xianli32_b4a_cmp8_19e7b351` 只读未动。
- **范围**:仅 Ring0 分页(flat 段、CPL0)、non-PAE 4KB 两级页表、walker-only(每次访问重走 PDE/PTE,无 TLB/翻译缓存)、CR0.PG/WP、CR3、CR2、CR0 精确保留位规则、取指/数据/探针统一翻译、写暂存与精确回滚、首次 `#PF` 与 `#PG` 错误码/CR2/saved EIP、数据读转发、INS/OUTS 页预检。
- **明确不在 S1**:不启用也不宣称 Ring3 U/S、R/W 用户页保护(MMU 内 `S1_RING0_ONLY=1`,错误码 U 恒 0);不实现 TLB/PGE、不置位或回写页表 A/D、不实现 PSE/PAE/NX/PAT/PCID/COW/按需调页、硬件任务切换、可唤醒 HLT、ring3 时钟抢占;INVLPG 保持原检查后 no-op;`PDE.PS=1`、`PTE.bit7=1`(及保留位位置)按本核设备选择报 RSVD `#PF`,不称完整 i386 所有配置。S1 候选**不是** M3 全部完成,更不是 Linux 启动证据。

## 2. 候选与证据位置

- 只读冻结归档:`C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s1_c4120401`
  - `rtl/xianli32_core.sv` SHA256 `41a44fc931e66ab71e392bda792fe20c338e401c2d4bc18d20218061178202f1`
  - `rtl/xianli32_mmu.sv`(新增) SHA256 `c41204010360199d0929254d135e4f1c79620142341f3cc2f9560f9ebbf50bc0`
  - `rtl/xianli32_mem.sv` SHA256 `406bfd6b0f2c07c5551f56f626598c8bd9edb006e76aab286a38180551b8e135`
  - `rtl/xianli32_pkg.sv` 未改 SHA256 `1d0a3a1d09f2c28d634328a293dfdfd3adbce3bf0f76f89d6163844cb174779c`
  - `SHA256SUMS.txt` 145 条,其 SHA256 `2071dd30e87a0000347f86d1008ddcd4c47c3d568a026cc7af53bc7bf7cd2879`
  - `S1_REPORT.md` SHA256 `4d251162aa4d261dd49c83b8814f008f4a5e20a5b2558b92048d51fee632da36`
- 实现报告:快照 `S1_REPORT.md`(逐项自测、逐文件大小、已知风险)。
- 负责人自测证据(归档 `logs_s1/`):`basic.log`、`faults.log`、`enter.log`、`s1_selftest_final_d1.log`、`lint_d1.log`、`regression_final_d1.log`。旧 `41a44fc9` 的 stale 日志不放入新归档。
- 独立同行验证(设计侧子代理,非官方验证侧):`build/c190_batch4b_s1/peer_verify/FORMAL_RESULT.md`、`peer_verify/logs/formal_c4120401_*`、`freeze_c4120401_manifest_verify.log`、`postrun_verify.log`、`oracle_selftest.log`、ENTER 负控 `negctl_enter_41a44fc9_*`。
- 只读静态复审:`build/c190_batch4b_s1/inventory_work/candidate_review.md`(旧版问题清单)、`candidate_review_rev1.md`(修订版通过)。
- 历史废弃候选:`snapshots/xianli32_s1_41a44fc9` 已写 `DEPRECATED_SUPERSEDED.txt`,只保留作历史记录与 ENTER 负控,不得作为最终验收对象。

## 3. 实跑结果摘要(分层陈述)

| 项目 | 结果 | 证据性质 |
|---|---|---|
| lint(core + SoC,含 MMU) | `LINT PASS`,Verilator 5.054 | 负责人自测 |
| S1 定向 `basic` | PASS,`sig=5a5a1234`,`cycles=132154`,`exc_events=8`;恒等/非恒等取指数据栈、双根 CR3、CR0/WP、CR2、A/D 哨兵 | 负责人自测 + 独立同行复跑 |
| S1 定向 `faults` | PASS,`sig=5a5a1234`,`cycles=238771`,`exc_events=22`;22 条故障日志、零提交、REP、CMPXCHG8B、INS/OUTS 预检、跨 16B 取指行、handler 修复重试 | 同上 |
| S1 定向 `enter` | PASS,`cycles=72783`,`exc_events=0`;PG=0/1、L=31/16、ESP 非 4 字节对齐、0 端口握手、全帧字节/EBP 链/LEAVE 恢复/页表哨兵 | 负责人自测 + 独立同行 ENTER 向量 |
| 旧回归 `scripts/run_regression.ps1` | 28 个顶层脚本全部 PASS,rc=0,末行 `REGRESSION PASS`;嵌套 batch1 `failed=0 total=11` | 负责人自测 |
| 独立同行套件(修订版) | `PEER CHECK PASS 770/770 fail0`;`halted=1 timeout=0 cycles=229082 tr=13392 last_eip=00400e71 sig=5a5a4b5b exc_events=29 wr_total=7817 rd_total=16344 poison_reads=0`;独立 oracle 85/85;清单源/副本/跑后 145/145 匹配 | 设计侧独立同行验证(独立内存/写日志/参考模型) |
| 静态复审(修订版) | 无残留 P0/P1/P2 真实缺陷;D1 修复与 D2-D6 报告更正核对通过;残留仅 P3 文字/流程建议 | 只读静态审查,不代替动态验证 |

- 独立同行套件在原 694 项基础上为修订版增加 ENTER 高嵌套非对齐向量共 770 项;29 条异常事件字段全部匹配(含跨 16B 第二取指行 `#PF err=0x10 saved_eip=0x0080effe CR2=0x0080f000` 且首行未执行)。
- 旧回归最小适配两处过期负例:`protected_smoke.asm` 与 `batch3_selftest.asm` 原先写 CR0 bit31 期望 `#GP`;按 v2 契约 bit31 为合法 PG 位,现改为保留位 bit28,仍期望 `#GP(0)` 且 CR0 不变。未删除负例、未放松检查。
- 以上均只证明列出的测试范围;没有运行 Linux,没有 FPGA 综合/时序结果。

## 4. 冻结过程中发现并修复的真实回归(D1)

- 修订前 `41a44fc9` 已通过负责人 basic/faults 与独立同行 694/694,但只读静态复审推导出真实缺陷,随后独立同行用 `ENTER 0,31`, ESP 非 4 字节对齐(PG=1)向量在旧副本上复现负控:出现 `EXC#29 vec=18(#MC) err=0 saved_eip=0x00400e26`(即 `ENTER` 指令),随后 handler 级联 vec11/8,负控 82/770 项失败。
- 根因:旧 64 项字节通道写缓冲在非对齐 32 位栈上执行高嵌套 `ENTER` 时,每次压栈被拆成 4 个字节写;L=31 共 32 次压栈 = 128 条写,超过 64 项;旧 `push_write_f` 满时仍写入并回绕 6 位计数并置错误,最终误报 `#MC(0)`。PG=0 同样可触发,是相对 4A 的回归。
- 修复:MMU 写缓冲改为 128 项,头指针/偏移 7 位、计数 8 位;`push_write_f` 在写入前检查 `buf_count_q >= 128`,满时返回数据通路错误且不写任何缓冲项/不改变计数;读转发、提交、回绕索引同步适配。新增负责人 `enter` 定向(4 组:PG=0 的 L=31/16,PG=1 的 L=31/16,非对齐栈顶)并重跑 lint、S1 全部定向、旧全量回归;独立同行正式复跑 770/770 PASS,旧副本负控仍为 82/770 FAIL,证明修复与向量有效。
- 静态复审独立核算:实现 ISA 中单指令/单事件暂存写上界为 128 条(仅非对齐栈 `ENTER L=31` 达上限),其余 PUSHA 32、CALL far 8、系统表写 <=6、`S_INTR` 帧 <=24 等;128 项足够且无其它溢出来源。

## 5. 验收契约附录:实现边界与显式偏离(修订版报告已写实)

1. **S1 Ring0 only**:`S1_RING0_ONLY=1` 三个请求捕获点强制 `cpl3_q=0`;不进行用户页 U/S 检查、错误码 U 恒 0、WP=0 时内核写只读页允许;不把 Ring3 页保护算作 S1 已实现。
2. **写暂存与提交/回滚**:所有架构写先进入 128 项缓冲;普通指令在 `S_COMMIT` 成功排空时可见;REP 每完成一次迭代即提交该迭代并回滚到下一迭代快照,失败迭代零写;异常/中断交付帧写完并提交后进入 handler;`abort` 丢弃暂存并清 MMU/u_mem 在途状态;数据读对同指令内已暂存的普通 `C_LD` 8/16/32 位读转发(walker 的 PDE/PTE 读、取指行读、64 位读不转发;u_mem 实际只在写 CMPXCHG8B 时发 size=11)。快照保存寄存器与微架构暂存(GPR/EFLAGS/PC/CPL/段缓存等),**不保存** CR0-4、DR、异常/中断交付状态、MMU 状态/写缓冲、取指行或译码状态;S1 的 `#PF` 都发生在这些副作用之前,后续 S2 新增故障点须扩展快照。
3. **取指行失效点**:reset、每次成功 `MOV CR0`、每次成功 `MOV CR3`(含同值)、每次成功排空的 `S_COMMIT`(含 skip-trace 路径)清取指行;`abort`/回滚本身不保证清取指行,依赖随后提交路径清行;S1 不单独声明完整自修改代码缓存一致性。
4. **`S_IRET` 的 `#PF` 策略(显式扩展/偏离原计划 §5.4 该句)**:`S_IRET` 期间读取栈/GDT/外层描述符发生的任何 `#PF` 均按 `IRET` 指令自身的精确 `#PF` 处理:恢复指令前快照、`CR2=mmu_pf_cr2`、saved EIP=`IRET` 起点、不升级为 `#DF`;该项为经设计负责人认可的 S1 简化选择,S2 处理用户态外层 `IRET` 时须复核或重新设计。该路径尚无独立定向覆盖。
5. **交付期间 `#PF`**:`S_INTR` 读 IDT/TSS/SS0/目标描述符或压栈遇 `#PF` 时写 `CR2` 后调用既有交付失败路径:软件 `INT` 失败转 `#GP(ext)`,硬件异常/IRQ 失败转 `#DF(0)` 并保留原 saved EIP,`#DF` 自身失败进 halt,不递归 `#PF`;交付失败期间再次 `#PF` 会把 `CR2` 覆盖为最新故障线性地址,不保证保留首个 `#PF` 地址。
6. **CR2**:仅 `MOV CR2` 与 `#PF` 入口更新;`#MC`、`#GP`、`#NP`、`#SS` 等不改。取指 `#PF` 的 `CR2` 为失败 16 字节取指行基址 `{line[31:4],4'b0}`,saved EIP 为指令起点;跨页第二行缺失时 `CR2` 为第二行基址/该页起点,saved EIP 仍为第一行中的指令起点。
7. **CR3**:保留位 bits11:5 非零报 `#GP(0)` 且 CR3 不变;否则写 `src & 0xFFFFF018`,成功写含同值清取指行;无 TLB flush 状态。CR0 允许位图、保留位与 `PG=1&&PE=0`/清 PG 同时清 PE 规则按 `batch4b_plan.md` §3.1;LMSW 保持旧契约。
8. **容量与错误**:写缓冲 128 项为硬上限;未来新增指令/机制若可产生更多单指令写,必须扩容或改造。当前满判在写入前拒绝并报数据通路错误(最终表现为既有 `#MC` 类路径,非 `#PF`、不静默回绕)。

## 6. 已知未直接定向覆盖项(不得当成已通过)

- 修订版候选的独立同行套件包含 29 条定向异常事件与 ENTER 向量;负责人定向含 22 条故障日志,但以下路径仍无专门动态覆盖,主要依据代码审视或旧非分页测试:
  - 交付期间 `#PF` 升级 `#DF(0)` / halt 的故障链,以及链中 `CR2` 被后续故障覆盖的实际值;
  - `S_IRET` 读栈/GDT/外层描述符页故障按普通精确 `#PF` 的完整定向;
  - `PG=1` 下对齐但跨 4KB 页的 `CMPXCHG8B`(`lin[11:0]==0xFF8`)按本核设备契约 `#GP(0)` 零总线,以及 PG=1 非对齐 `#GP(0)` 的负责定向;
  - 真实 RAM 错误注入使 walker PDE/PTE 读总线错走 `#MC`、CR2 不变;
  - 非恒等映射下 IDT/TSS/handler 物理摆放、`SGDT/SIDT/LTR` busy 写、`#PF` 事务外 IN/OUT 成功握手等系统表路径;
  - `#PF` 事务外其它新故障点与 S2 相关的精确性(用户态 U/S、A/D 更新、TLB、自修改、跨页原子锁定等均未在 S1 实现)。
- 这些未覆盖项不得被“770/770 PASS”或“旧回归 28/28 PASS”掩盖;下一步 S2 或相应补测计划由 lead/验证侧按风险排期。

## 7. 建议下一步(待 lead 决策)

- 由验证负责人/root 对只读归档 `snapshots/xianli32_s1_c4120401` 按本附录口径独立复跑并裁决 S1。
- 若通过:S1 可作为后续 S2/Ring3 页保护与 TLB/A-D 的基线(新隔离目录);先补交付升级链、`S_IRET`、`CMPXCHG8B 0xFF8`、walker 总线错等定向缺口,再推进可唤醒 HLT/时钟中断/真实内核启动。在此之前不将 S1 写成整项 M3 完成。

## 8. 官方验证侧独立复跑回报(2026-12-19 04:35,范围有限)

- `cpu-verify-planner` 只认只读归档 `snapshots/xianli32_s1_c4120401`,未使用已废弃 `41a44fc9`;归档逐条 145/145 哈希匹配,只读复制到 `verification/prep/batch4b/s1/accept_c4120401` 后再核 145/145。
- 在该独立副本中自行编译并运行本交付的 `basic`、`faults`、`enter` 三例,全部 PASS;共 1906 条 CHECK PASS / 0 FAIL,stdout exit0。原始日志在 `verification/results/s1_c4120401_{selftest_stdout,basic,faults,enter}.log`,报告在 `verification/prep/batch4b/s1/official_acceptance_c4120401.md`。首次运行仅因副本只读日志写入被拒,清副本只读属性后通过,不是 RTL 缺陷。
- 验证侧明确边界:本次官方实跑只复验本交付三例(设计方断言),**未独立补测**交付期 `#PF` 升级 `#DF`/halt/CR2 覆盖、`S_IRET` 读栈/GDT `#PF`、非恒等映射系统表/交付、walker 总线错、分页 `INS/OUTS` 成功握手、`CMPXCHG8B` 非对齐/`0xFF8`、129 项溢出负控;未复跑旧回归。静态核对确认 `S_IRET` 的 `#PF` 走普通 `restore_snap` 并报 `#PF(saved EIP=IRET 起点)`,与报告一致;验证侧认为该显式偏离只可视为 S1 临时限制,不建议带入最终 Ring3/兼容目标。验证侧已同口径直接报 lead。
- 设计负责人接受并记录上述边界:本文档不将官方三例复跑写成完整签核;下一步若进入 S2/Ring3,应取消 `S_IRET` 临时简化并补测本文件 §6 的缺口,最终是否合入后续基线由 root 裁决。
