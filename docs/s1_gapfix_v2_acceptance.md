# 批次4B S1 差距包 v2: 官方独立验收备案

记录时间: 2026-12-19 05:39 +08:00。以下只写验证侧独立实跑及负责人亲验的证据，不把定向检查外推为完整 S1/S2/4B 或 Linux 兼容结论。

## 1. 冻结对象与结论

- 只读快照: `snapshots/xianli32_s1_gapfix_v2_562abda6`，50 个文件，自包含，不依赖旧 bundle/外部工程。
- 包内 `SHA256SUMS.txt`: `562abda69d7fa37b59efaa92b4a649dba949abad5c53f69ccf749e877a97ac54`，48 个载荷；`hash_package.ps1 -Check` 通过。
- RTL 与旧 c4120401 快照 15 个文件逐字节相同；core `41a44fc931e66ab71e392bda792fe20c338e401c2d4bc18d20218061178202f1`，mmu `c41204010360199d0929254d135e4f1c79620142341f3cc2f9560f9ebbf50bc0`。汇编、检查器、期望值未改。v2 只修正测试台两个触发门控，并补全 include、独立检查器、自包含复现脚本、原始证据和说明。
- 官方独立验收报告: `verification/prep/batch4b/s1/official_v2/README.md`；结果 `verification/results/s1_gapfix_v2_562abda6_official/`；清单 `verification/results/s1_gapfix_v2_562abda6_independent_manifest.txt`。范围仅限 S1 gapfix 五类定向。

## 2. 旧 v1 不可复现原因(已实锤, 非 RTL 缺陷)

旧 `xianli32_s1_gapfix_c4120401` 归档后测试台曾追加两个只按地址判断的钩子:
1. `cmp8.asm` 启动时用 `rep stosd` 清 `0xB000..0xB9FC` 观测区，包含 `0xB0F0`。旧测试台把任一 `0xB0F0` 写当成停机信号，首次清零就误停。
2. 同一清零写 `0xB040`，旧测试台把它当 guest 外部 IRQ 注入；`GP_CASE` 执行 `sti` 后处理器接收该 IRQ，而 cmp8 的 IDT 只设置了 13/14/18 门，最终走到 `#NP`/`#DF` 停机。

旧包内归档的旧日志只能来自更早测试台/产物，不由旧冻结源生成；旧 v1 仅留作历史证据，不用于验收。原 v1 冻结目录不再增删文件，废弃声明放同级 sidecar。包内 `evidence/` 保存独立三变体实验(A 原 v1 TB 失败；B 仅关 stop 钩子复现官方 #DF；C 关 stop 并门控 IRQ 后 PASS)。

## 3. 官方与负责人独立实跑结果

双方都在全新隔离目录只复制冻结包、只用包内脚本重新构建并运行，未复用旧编译产物。

| 用例 | CHECK PASS | SUMMARY 关键值 |
| --- | ---: | --- |
| cmp8 | 1108 / 1108 | cycles=149567 tr=10124 state=5 sig=600d5a5a marker=ee exc=30 obs=30 io=0 |
| walkerr | 262 / 262 | cycles=81778 tr=5407 state=5 sig=600d5a5a marker=ee exc=8 |
| deliver | 153 / 153 | cycles=86129 tr=6496 state=7 sig=0 marker=77 exc=9 obs=5 |
| iret | 556 / 556 | cycles=120261 tr=8602 state=4 sig=600d0001 marker=600d600d exc=14；IRETCHECK cs=1003 ss=001b esp=98000 efl=202 magic=52533321 stack=0c0ffee1 |
| iostr | 88 / 88 | cycles=55542 tr=3860 state=5 sig=600d1616 marker=10a0b0c0 exc=4 io=10 |

负责人亲验记录在 `build/c190_owner_gapfix_v2_audit_0537/owner_audit_console.log` 与 `fresh_work/logs/`。验证侧确认 v2 中 S_IRET 普通精确 `#PF` 修正案可作为 S1 差距包契约口径；不外推软件 INT 特殊口径，不改变其余批次已知边界。旧 S_IRET 现场 ESP/压栈位置及跨页写 CR2 的外部语义风险仍见 `docs/exception_semantics_deviations.md`。

## 4. 全 50 文件附带清单哈希的精确定义(非验收阻塞项)

设计侧冻结时自拟了覆盖全部 50 个文件(包括 `SHA256SUMS.txt` 和 `PACKAGE_HASH.txt`，不排除任何文件)的第二份清单哈希，作为快照完整性附加记录。官方未复算它，仅记为定义待补，不影响官方已完成的 48 载荷包清单核对；它不是包内 `combined_sha256`，也不是验证签核条件。

定义:
1. 文件集合为冻结当时目录下全部普通文件共 50 个，路径相对于快照根，反斜杠换为 `/`。
2. 每行 `小写sha256 + 两个ASCII空格 + 相对路径 + LF`，对每个文件的原始字节计算 SHA-256。
3. 全部行按 `System.StringComparer.Ordinal` 升序排序(UTF-16 码元序，不受区域设置影响)。
4. 以 UTF-8 无 BOM 编码连接，每行带 LF 且末尾也有 LF；对该字节串求 SHA-256，即 `a09f9f9c87bef23e39e4fb6c7896749b73abe9960791783368e540ab0e02f773`。

主树只读复算脚本: `pwsh -NoProfile -File scripts/verify_snapshot_manifest.ps1 -Snapshot snapshots/xianli32_s1_gapfix_v2_562abda6`。负责人 2026-12-19 05:39 实跑输出 `all_files_count=50`、`all_files_manifest_sha256=a09f9f9c87bef23e39e4fb6c7896749b73abe9960791783368e540ab0e02f773`。冻结后不得往快照加入任何文件，包括说明文件；说明一律放同级 sidecar。
