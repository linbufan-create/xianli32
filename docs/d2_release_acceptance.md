# D2 发布候选 root 裁定与本地提升记录

日期: 2026-12-19. 本文件由 root 记录对 D2b/D2c 发布候选证据的最终裁定和本地主树提升事实, 不替代官方独立验证报告, 也不把候选自测改称独立验收.

## 1. 接受对象与证据

root 接受 `release_candidates/d2c_clean/` 作为 D2 干净发布候选. 依据是官方验证负责人对原始 D2b 只读候选的独立复核, 以及对 D2c 增量整改的独立复核结论 `PASS_WITH_DISCLOSED_RESIDUALS`, 加上 root 对清单和两处残余的裁定.

- 干净候选共 151 个普通文件, 14 个目录, 2,072,225 字节, 候选内文件全部只读; 不含日志, 编译缓存或 `D2B_VALIDATION/`.
- 干净清单 `build/d2c_remediation/D2C_CLEAN_MANIFEST.json` SHA256: `5a11505033585127150ab611675dfda1634d6259c9ec7024aa4d7da4593d2da2`. 提升前后 root 重算该清单哈希一致, 未改候选任何字节.
- D2c 相对原 D2b 载荷只修订两份 Markdown 说明: 150 件原载荷中 149 件逐字节不动, 加候选根报告共 151 件; RTL, testbench, 可执行文件, 冻结 ELF, 期望数据和检查逻辑均未因 D2c 改动.
- 发布 RTL 与 S4a5 accepted baseline 逐字节一致: 16 个 SystemVerilog 源加 `SHA256SUMS.txt`, 聚合清单 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`.
- 官方独立证据以 `verification/results/d2c_clean_5a115050_independent_summary.json`, `..._independent_check.log`, `..._independent_evidence_manifest.json` 和 `docs/verification.md` v3.18 为准.

## 2. 对披露残余的裁定

两处残余均位于未改的冻结件中. root 接受它们作为已披露的历史例外, 不要求修改冻结件, 也不把修改后文件继续称为原已验证字节.

1. `examples/d1_c_demo/scripts/verify_uart.py:101` 的旧注释 `all subsequent frames are 1920` 表述过宽. 该脚本实际只核对 D1 固定流量记录, root 把它视为冻结测试辅助代码中的失效注释, 不是 RTL 行为保证或规范来源. UART 规范口径以 `docs/d1_c_smoke_contract.md` 第 0 节, 官方时序审查和 D2c 修订后的两份说明为准. 保留该注释只为维持冻结 D1 文件身份; 不据此宣称任意连续流量每帧恒 1920 clocks.
2. `examples/d1_c_demo/bin/demo.elf` 的非分配调试节保留旧构建机器路径, 没有个人目录标记, 不进入加载节, 不影响 `demo.bin`, 内存镜像或运行行为. 历史脚本中保留的宿主工具默认路径同样只属于本机工具链依赖披露. root 接受这些残余, 但不作零绝对路径, 零环境依赖或任意跨机器零配置可移植的承诺.

发布说明不得把 D2c 写成重新实跑 RTL: D2c 只做静态复制, 哈希和文档增量. D1 的 30 PASS / 0 FAIL 与 S4a5 的 605 PASS / 0 FAIL 沿用逐字节相同输入上的既有独立证据. 本裁定只接受 D2 发布候选及其所述运行基线, 不外推为完整 i386, 完整 M4, 完整 boot gate, RTOS, Linux 启动或 FPGA 上板.

## 3. 本地提升结果

root 于 2026-12-19 把干净候选的完整发布载荷 151 件逐字节复制进主树相同相对路径, 覆盖旧 `rtl/`, `sim/`, `scripts/`, 新增 `tools_s4a4/`, `tools_s4a5/`, `hotfix1_snapshot/`, `examples/` 和根报告 `D2B_CANDIDATE_REPORT.md`. 同时从主树移除了 29 个不在发布载荷内的旧文件: 过期的嵌套 `sim/sim/` 28 件, 以及旧整理脚本 `scripts/verify_snapshot_manifest.ps1`. 旧文件仍可从 Git 历史和只读快照追溯.

提升后逐件比较主树与只读候选的 SHA256, 151 件全部相同; 清单哈希保持 `5a115050...3d2da2`. 主仓库 `.gitattributes` 把发布载荷目录和根报告标为 `-text`, 让 Git 原样保存其 CRLF/LF 字节; 暂存后再从 Git 对象库逐件取回核对, 151 件暂存字节与候选逐一相同. 该操作是本地主树同步和提升, 不新增验证结论. 冻结快照, 旧候选, 官方验证存证均未修改. 本地提交为 `94a7622` (`Promote verified D2c release baseline to main tree`). root 提升后重跑了主树 `scripts/lint.ps1` 得 `LINT PASS`, 并重跑 `scripts/run_core_smoke.ps1` 得 M1 smoke `RESULT PASS`, 169 committed instructions, `final EAX=600d600d`; 这两项只复核提升后的主树可运行, 不替代官方独立证据.

本地候选裁定已完成; 公开发布相关的远程推送与标签仍按用户确认单独记录.
