# Xianli-32 S4a5 候选快照: CALL / RET 原子边界

快照名: `xianli32_s4a5_callret_4a977ced3acb`

状态: **设计方隔离自测与旧回归完成, 负责人复核后只读冻结, 待官方独立验证**. 本快照是候选交付物, 不是官方已验收结论, 不代表完整 S4a/S4b/M4, 更没有跑起 C 程序、RTOS 或 Linux. 主树 RTL 与本候选无关地保持原状, 官方验收前不改主树 RTL.

## 版本与基线

- 基线: 已获 S4a4 阶段接受的只读快照 `xianli32_s4a4_sti_4a977ced3acb`, 外层 `hotfix1_snapshot` 历史目录随基线复制保留, 其中的旧清单只是历史证据.
- 本候选 16 个 `rtl/*.sv` 与 S4a4 基线逐字节相同, RTL 改动文件数为 0.
- RTL 聚合哈希 (对 `rtl/SHA256SUMS.txt` 原始字节做 SHA256): `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`.
- 核心 `rtl/xianli32_core.sv` SHA256: `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`.
- 权威版本证据: 本目录 `S4A5_MANIFEST.json`, `rtl/SHA256SUMS.txt`, `S4A5_NEW_FILES_SHA256.txt`; 基线内嵌的 `S4A4_MANIFEST.json` 等不再代表候选状态.

## 这一片到底验了什么

范围以快照内 `S4A5_CONTRACT.md` (与主树 `docs/s4a5_callret_contract.md` 同步的契约) 为准, 只覆盖当前 o32 保护模式平坦形态:

- 真 CPL3/IOPL3 近 `CALL E8 rel32`、`CALL FF /2 r/m32`, 近 `RET C3`、`RET C2 iw`; 另外覆盖 CPL0 同环 present DPL0 非一致 32 位 (`D=1`, `base=0`) 的 `CALL 9A ptr16:32` 与远 `RETF CB/CA iw`.
- 近调用先完整压入返回 EIP, 再更新 ESP 与 EIP; 远调用先压零扩展 CS32 再压 EIP. C2/CA 的无符号立即数零扩展后加到 ESP; 返回目标在交付前不执行.
- 中断只在完整指令提交边界交付. 已测真实 PIT ch0 模式 2 -> 主 8259 IRQ0 向量 0x20: 同特权 ring0 handler 用当前栈, 跨特权从 TSS 取 ring3 的 SS/ESP; 交付帧含完整 EIP/CS/EFLAGS 与 32 位 ESP/SS (同特权) 或用户现场, 由 IRETD 返回后 callee/返回目标首次执行恰一次. 没有半压栈、半弹栈或返回地址被覆盖的可见现场.
- 设计自测的 14 次真实 IRQ 为 r0-r10 内部命中及 r11/r12 指令前边界对照; 外部证据来自真实 `xianli32_soc #(.WAKEABLE_HLT(1))` 的 UART TX 引脚逐位解码, 配合顶层退休 trace、保存帧和 PIC EOI. 内部层次只做只读周期佐证, 没有 force 或内部注入.
- 明确不在本片: 16 位/地址大小变体, FF /3, 调用门/任务门/一致段/越环远调用/ring3 远返回, 坏栈缺页的精确重启, 嵌套/多 IRQ, 分页开启下的用户态, C/RTOS/Linux. POPF/POPFD 与 IRET/IRETD 开 IF 的旧近似保持原样, 不当作标准黄金. 不宣称完整 i386, 不宣称综合时序或上板.

## 版本证据

以下数字来自隔离候选日志, 官方验证应自行重跑而不是引用:

- `logs/s4a5_callret_directed.log`: `PHASE1_BASE_CHECKS_DONE pass=697 fail=0`, `S4A5_CHECKS_DONE pass=697 fail=0 rx_bytes=845`, `RESULT PASS`.
- `logs/hash_console.log`: 外层最终复跑退出码 0, `HASH EVIDENCE PASS`, `LINT PASS`, `RESULT PASS`, `S4A5 OUTER RESULT: PASS`.
- `logs/old_regression_console.log` 与 `logs/old_regression_summary.txt`: 隔离副本 RTL 与基线相同时, 从头串行实跑 `lint.ps1` 加全部 39 个 `run_*.ps1`, 总计 40 个脚本 = 38 PASS + 2 FAIL. 两条红是承接的历史基线红: `run_batch4b_s2_selftest.ps1`, `run_s2v2_cpu_directed.ps1`; 非预期失败 0, 未删除或掩盖这两条. 包含 S4a4 与 S4a5 新定向在内的其它脚本 PASS.
- 并发说明: 仅在隔离候选的 34 个继承 `run_*.ps1` 副本内把 `--build-jobs` 统一改为 2 (纯宿主并行度/lint 参数, 不改 RTL/TB/guest 断言), 回归仍逐脚本串行. 这些脚本修改及新增测试脚本/报告/关键日志的 SHA256 列于 `S4A5_NEW_FILES_SHA256.txt` 与权威清单 `new_files`.
- `logs/s4a5_callret_tuning.log` 与 `logs/s4a3_ring3_run.log`, `logs/s4a4_if0_directed.log` 属设计阶段调参/基线运行留档, 不承担最终验收；正式 PASS 以最终默认运行的 `logs/s4a5_callret_directed.log` 与 `logs/hash_console.log` 为准.

## 怎么使用

- 本目录冻结为只读, 不要把测试临时产物写回快照. 重跑时复制一份可写副本, 使用副本的 `scripts/run_s4a5_callret.ps1`; 完整旧回归用副本的 `scripts/run_regression.ps1`, 预期只因上述两条历史基线红返回非零.
- 正式独立证据请由验证侧自行建立只读快照哈希、定向探针与报告, 写进 `verification/` 而不是本目录或主树 RTL.
- 许可: 仓库源码按 CERN-OHL-S-2.0 分发; 详细范围与措辞以仓库许可文件为准.
