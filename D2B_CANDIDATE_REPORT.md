# D2b 发布候选整理与候选内验收报告（历史报告，D2c 脱敏修订）

> **D2c 干净重发说明（2026-12-19）**：本文是 D2b 阶段的历史整理与验收报告，随 D2c 干净候选保留作工程审计，**不是可移植运行手册，也不是跨机可移植或 UART 长期稳态保证**。干净候选位于 `<WORK_ROOT>/release_candidates/d2c_clean`，由原 D2b 发布载荷白名单逐字节复制 151 件，仅修订本报告与 `examples/d1_c_demo/README.md` 两份说明文档；其余 149 件与原载荷逐字节一致。文中 `D2B_VALIDATION/...`、原候选、canonical 快照与历史日志均指 `<WORK_ROOT>/build/d2_release_candidate_4a977ced` 的只读原归档（canonical 快照为 `<WORK_ROOT>/snapshots/xianli32_s4a5_callret_4a977ced3acb`），**不在本干净载荷内**。下文命令已脱敏为占位符和说明性示例，不表示本干净归档包含历史证据或由 D2c 重新执行；D2c 仅做发布整理和文档修订，未重跑 RTL/回归。干净载荷自身的清单、扫描与整改记录在候选目录之外，由 D2c 整改报告列明。

原 D2b 候选根（历史归档）: `<WORK_ROOT>/build/d2_release_candidate_4a977ced`  
原 D2b 唯一 canonical 基线（历史归档）: `<WORK_ROOT>/snapshots/xianli32_s4a5_callret_4a977ced3acb`  
原 D2b 结论: **当时候选整理完成，原候选隔离环境内验收通过；未 commit、未 push、未创建 tag、未改主树、未启动本地 Qwen。**

以下第 1 至 5 节记录 D2b 原候选的整理与隔离验收，属于历史事实，不是对 D2c 干净载荷重新测试的声明。它不是正式发布 tag，也不是完整 boot/Linux 验收。D2b 当轮没有发现新的 RTL bug。

## 1. 最终发布候选布局

以下为加入本报告前的发布载荷（排除 `D2B_VALIDATION/` 证据区和一切生成物）：

| 候选根内路径 | 文件数 | 字节数 | 内容 |
|---|---:|---:|---|
| `rtl/` | 17 | 411482 | 16 个 canonical RTL 源 + `SHA256SUMS.txt`，逐字节来自 S4a5 快照 |
| `sim/` | 73 | 1395916 | canonical 顶层 testbench/symbol 文件 + `sim/tests/`；不含嵌套的 stale `sim/sim/` |
| `scripts/` | 42 | 119401 | 实际运行所需的 `_env_tools.ps1`、`lint.ps1`、`run_*.ps1`（含 `run_regression.ps1`） |
| `tools_s4a4/` | 1 | 3174 | `build_image.py`；`run_s4a4_if0_enable.ps1` 直接调用 |
| `tools_s4a5/` | 1 | 3518 | `build_image.py`；`run_s4a5_callret.ps1` 直接调用 |
| `hotfix1_snapshot/` | 2 | 16954 | 仅 `hotfix_width_selftest.asm` 与 `tb_xianli32_hotfix.sv` 两个源 fixture |
| `examples/d1_c_demo/` | 14 | 93865 | 7 个冻结 D1 文件 + 1 个 README + 6 个便携脚本 |
| 合计 | 150 | 2044310 | 本报告 `D2B_CANDIDATE_REPORT.md` 另计入最终哈希清单 |

生成物、旧日志、旧的 `tools/`、S3a1 一次性整理脚本均在候选根之外或已清除。原 D2b 证据与临时执行文件只放原归档的
`D2B_VALIDATION/`，不属于发布载荷；D2c 干净载荷目录中不包含该证据区。以下均为原 D2b 归档标签，列出只为溯源，不表示随 D2c 发布：

- `D2B_VALIDATION/release_payload.sha256`
- `D2B_VALIDATION/release_payload.json`
- `D2B_VALIDATION/static_audit_summary.json`
- `D2B_VALIDATION/rtl_integrity.json`
- `D2B_VALIDATION/path_portability_audit.json`
- `D2B_VALIDATION/inventory/canonical_copy_manifest.json`（每个 canonical 文件的快照哈希）
- `D2B_VALIDATION/inventory/d1_frozen_copy_manifest.json`（每个冻结 D1 文件的原证据路径/哈希）

### 1.1 canonical 文件身份

从只读快照逐字节复制 **136** 个文件：**133 个与快照逐字节相同**，只有下列 **3 个候选副本**
为目录可搬移性做了非语义修改（完整 unified diff 在 `D2B_VALIDATION/inventory/portability_patches.json`）：

| 候选文件 | 唯一改动 | 原因 |
|---|---|---|
| `scripts/run_s4a5_callret.ps1` | 顶部绝对 `$root/$outroot` 改为 `Split-Path -Parent $PSScriptRoot` / `$root`；头部注释同步为候选内日志 | 原脚本把 root 写死为旧工作区，移入新候选不能依赖它 |
| `scripts/run_s4a3_ring3_preempt.ps1` | `$outroot = Split-Path -Parent $root` 改为 `$outroot = $root` | 否则新候选会把 `logs/` 写到候选父目录，越出隔离写范围 |
| `scripts/run_s4a4_if0_enable.ps1` | 同上 | 同上 |

未改任何 RTL、testbench、断言、期望值、种子、通过阈值或检查逻辑。三个脚本的改动仅影响输出根路径。

### 1.2 RTL 完整性与来源

- 候选 `rtl/` 17 个文件逐一等于 S4a5 快照 `rtl/` 同名文件。
- 其中 16 个源文件全部匹配候选与快照 `rtl/SHA256SUMS.txt` 的 16 条哈希。
- canonical 聚合标识 `SHA256SUMS.txt` 的 SHA-256：
  `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`。
- 关键文件：`xianli32_core.sv f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`；
  `xianli32_uart16550.sv 09f3fe24324c59b2102e0d49307ab81e1e4458733e587244a8faa706595761f1`；
  `xianli32_soc.sv 6241383d227444f89e0f02a0d1c5f09141d5efc323d142d8e7588b520b0511ec`。
- 全部 17 条见 `D2B_VALIDATION/rtl_integrity.json`；完整载荷哈希见 `release_payload.sha256`。

### 1.3 刻意未提升或剔除的内容

- 快照 `logs/`、旧工作日志、大报告日志不进入候选载荷；S4a5 报告仍保留在只读快照供溯源。
- 未复制旧 `tools/` 整理工具；只提升实跑的 `tools_s4a4/build_image.py`、`tools_s4a5/build_image.py`。
- `sim/sim/` 是嵌套的旧局部副本且与顶层 canonical TB 有差异，没有任何运行脚本依赖；仅 `sim/` 顶层文件和 `sim/tests/` 进入候选。
- `scripts/` 仅保留运行脚本和 `_env_tools.ps1`、`lint.ps1`；未提升 `s3a1_*` 一次性分析/整理脚本、`setup_baseline.ps1`、`s2_extract_lines.ps1`。
- `hotfix1_snapshot/` 是唯一保留的旧命名 fixture，原因不是历史报告：`run_hotfix1_test.ps1`
  第 18 行直接 `nasm` 汇编 `hotfix1_snapshot\hotfix_width_selftest.asm`（12320 B，sha256
  `a00c55c0cfe690b5aa1db93b594d7c39517bc9ee1e6894087c11467dfc425e03`），第 44 行直接编译
  `hotfix1_snapshot\tb_xianli32_hotfix.sv`（4634 B，sha256
  `11969f251f75154650b8d48440974b423ad1d592ccf9987070667298860b1605`）。仅保留这两个源 fixture，
  旧日志、二进制和其他文件一律不收；fixture 的 `CONTRACT.md` 非脚本依赖，最终已剔除。
- 回归脚本运行过的 `build/`、`logs/` 及根下 `logs_s1/`、`logs_s2/`、`logs_s3a1/` 均已从候选根删除；
  原始回归日志先保存到 `D2B_VALIDATION/logs/regression/`。清理记录 `D2B_VALIDATION/logs/cleanup_record.json`。

## 2. D1 真实 C 示例

位于 `examples/d1_c_demo/`，只含：

```text
README.md
bin/demo.bin
bin/demo.elf
expected/demo_uart.expected.txt
scripts/_common.py
scripts/build_guest.py
scripts/build_sim.py
scripts/run_sim.py
scripts/run_demo.py
scripts/verify_uart.py
sim/tb_xianli32_d1_c_demo.sv
src/boot.S
src/demo.c
src/link.ld
```

### 2.1 冻结文件（与已验 D1 证据源逐字节一致）

| 文件 | 字节 | SHA-256 |
|---|---:|---|
| `src/demo.c` | 9637 | `ee008b378282437dc5ac35e7d3c748cc4ca42d2ffba1b84c98cc4554fed38241` |
| `src/boot.S` | 1407 | `b8abd4b4a1e2ec819e7e027eea3dfc98f74b595e97d82195407e20269ab0501c` |
| `src/link.ld` | 650 | `2a4139f062b1b08d319af1cdfe4ce322503d97240a7a0d7f5a1a11e0e84a7d73` |
| `bin/demo.bin` | 3140 | `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5` |
| `bin/demo.elf` | 20968 | `f4c76179e2bad2362a1ef35875fc0767a6a89c5f6e6ad54807eb5c25dc887173` |
| `sim/tb_xianli32_d1_c_demo.sv` | 23761 | `25f5e22e95fd119337ceb8dcabd5005dec8e0945826a80d80805ddf942fe0ba1` |
| `expected/demo_uart.expected.txt` | 413 | `80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178` |

期望为 413 字节、23 行、21 个命名 32 位 word 的固定输出，FNV-1a `CHECKSUM=095C788E`，末行
`XIANLI32 C DEMO PASS`。期望来自此前独立 host 语义模型/原生主机执行，不是 DUT 自报；本候选
`verify_uart.py` 又从顶层引脚收到字节独立重算 FNV-1a 与全部输出行。

### 2.2 新增便携脚本与说明

- 仅新增 `examples/d1_c_demo/README.md` 和 6 个脚本，没有修改 7 个冻结源/镜像/期望/TB 文件。
- 这 6 个示例脚本通过 `__file__` 定位示例和候选根 `rtl/`；默认输出 `<example>/build`，支持 `--work DIR` 放临时/证据目录。
- 这 6 个示例脚本的 Zig 用 `--zig PATH` 或 `ZIG`/`D1_ZIG`/PATH；Verilator 用 `--verilator`/`VERILATOR_BIN`，安装根用 `--verilator-root`/`VERILATOR_ROOT`；不写死个人目录或旧缓存路径。候选根 `scripts/` 下的 canonical 历史回归脚本不是这些参数化示例脚本：它们保留宿主工具安装默认位置或环境覆盖，实际依赖见第 3.5 节。
- `--jobs` 仅接受 1/2，缺省 2。`build_guest.py` 固定 Zig `0.17.1`、相同 flags/链接脚本并比较重建 flat bin 哈希；允许重建 ELF 的整体哈希因 DWARF 路径不同而变。
- README 写明仿真预载豁免、D1 窄化、平坦 ring0/IF=0、无 boot/Linux 声明；UART 边界按官方 v3.16 修订为仅限已测两帧、配置与固定流量切片，明确不外推第三帧、任意流量、长期稳态或板级保证。
- 工具链版本：Zig `0.17.1`，zig cc Clang `22.1.8`；GNU binutils `2.47.20260726`；Verilator `5.054`；Python `3.15.2`。
- Flags：`-target x86-freestanding-none -march=i386 -O2 -ffreestanding -fno-builtin -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables -fno-unwind-tables -mno-red-zone -mno-sse -mno-mmx -mno-80387 -msoft-float -Wall -Wextra`；
  链接外加 `-nostdlib -static -Wl,-T,<link.ld> -Wl,--build-id=none`。

## 3. 候选隔离环境实际验收

全部验证只写候选根的 `D2B_VALIDATION/` 或候选内随后清理的生成目录；没有写主树或只读快照。

### 3.1 RTL 哈希复核 — PASS

`D2B_VALIDATION/authoring/audit_payload.py` 在 S4a5、回归前后多次运行：候选 17 文件全等快照，
16 源全过 `SHA256SUMS.txt`，聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`。
最终审计 `rtl_ok=true`、`path_audit_ok=true`、`canonical_files=136`、`byte_identical=133`、`portability_patched=3`。

### 3.2 候选树定向 lint 与 S4a5 — PASS

- `scripts/lint.ps1`（候选副本，串行低负载）：exit 0，全部 lint 模块执行并结束 `LINT PASS`。
  原始输出 `D2B_VALIDATION/logs/candidate_lint.stdout.log`（3500 B，sha256
  `a6e61160fb4b2ac0028aac04b81a411e8ec50620e74fde06b4343eb0b811c514`）。
- `scripts/run_s4a5_callret.ps1`（候选副本，仅此重定向，`--build-jobs 2`）：exit 0，17.53 s；
  `PHASE1_BASE_CHECKS_DONE pass=697 fail=0`；`S4A5_CHECKS_DONE pass=697 fail=0 rx_bytes=845`；
  `RESULT PASS`；`S4A5 CALL/RET TEST PASS`。原始 stdout
  `D2B_VALIDATION/logs/candidate_s4a5_directed.stdout.log`（82833 B，sha256
  `15cc28fee1075265ddc9f744aa7dcf563eb364cb975b106a3ea8930533caf050`）。
  候选脚本自写的原始定向日志保存在 `D2B_VALIDATION/logs/candidate_script_logs/s4a5_callret_directed.log`。
  同目录还保留回归中各脚本生成的 `s4a3_ring3_run.log`、`s4a4_if0_directed.log`。
- 定向后立即重跑哈希审计：发布载荷未变。

### 3.3 候选树干净重建并跑 D1 — PASS

在候选根外置工作区 `D2B_VALIDATION/runs/d1_c_demo`，使用候选 `examples/d1_c_demo` 脚本、候选
`rtl/`、Zig 0.17.1、Verilator 5.054，`--runs 2 --jobs 2`；一次命令 exit 0（整体实测约 20 s）。
原始日志摘要：`D2B_VALIDATION/runs/d1_c_demo/logs/run_demo_summary.json`、`run_demo.log`、
`build_guest.json`、`build_sim.json`、`verilator_build.log`。

**重建身份**

- 重建 `guest/demo.bin` 3140 B，SHA-256
  `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`，逐字节等于冻结 `bin/demo.bin`；
  `build_guest.py` 哈希检查通过。
- 重建 `guest/demo.elf` 21144 B，整文件 SHA-256
  `b72a3257311fcc878c3934ab3ff5d910d4c05bb5ece8350c5a2cf1eb21300735`，与冻结 ELF 20968 B
  `f4c76179...887173` 不同。`D2B_VALIDATION/logs/elf_compare/elf_compare.json` 与
  `demo.elf.readelf_sections.txt` 证明：4 个 `SHF_ALLOC` 节 `.text`(0x0, 0xa46)、`.rodata`(0xa50, 0x167)、
  `.data`(0xbc0, 0x84)、`.bss`(0xc50 NOBITS, 0x58) 的地址、大小、文件偏移、字节全部相同；
  `.symtab`、`.strtab`、`.debug_abbrev/aranges/loc/ranges/frame` 内容也相同。只有非加载 DWARF
  `.debug_info`(3642→3705 B)、`.debug_line`(2061→2113 B)、`.debug_str`(669→730 B) 因编译目录字符串变长而变化。
  示例 README 的 ELF 路径差异说明与实际一致。

**引脚输出（两次运行）**

权威输出仅来自 `xianli32_soc ... .uart_txd_o(uart_txd)` 顶层引脚按 8-N-1、192 clocks/bit 解码；
`verify_uart.py` 57 项检查、0 失败。两次 pin 字节、SHA-256、首 RX 时刻完全一致。

| 项目 | run1 | run2 |
|---|---|---|
| `verify_run*.json` | 57 checks / 0 failures | 57 checks / 0 failures |
| 引脚字节 / 行数 | 413 / 23 | 413 / 23 |
| ASCII SHA-256 | `80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178` | 同左 |
| 上报校验 / 独立重算 | `CHECKSUM=095C788E` / `095C788E` | 同左 |
| 结束行 | `XIANLI32 C DEMO PASS` | 同左 |
| D1 固定基线实测 start gap（仅该流量与已测相位切片） | 412 个间隔全为 1920 clocks（首 gap 1920 + 后续 411×1920） | 同左 |
| 首 RX start / 最后 RX stop | 748549 / 1541413 | 同左 |
| halt rise cycle / final | 1541707 / 1561708 | 同左 |

原始引脚字节：`D2B_VALIDATION/runs/d1_c_demo/logs/uart_run1.bin`、`uart_run2.bin`（均 413 B）；
文本转录 `uart_run1.txt`、`uart_run2.txt`；完整 trace `trace_run1.log`、`trace_run2.log`（各约 20 MB）；
固件摘要 `summary_run1.txt`、`summary_run2.txt`。两次 `timeout=0`、`halted=1`、`exc_count=0`、
`rx_count=413`、`frame_err=0`、`rx_overflow=0`；trace 各 87710 事件；BSS 由 boot 自清 100 B、
`.data` 初始化正确。该示例基于已验收 D1 基线；本次候选验证跑基线两次，未重跑早期 host mutant 负例。

**UART 起始相位边界（D2c 按官方 v3.16 修订；仅已测两帧、配置与固定流量，严禁外推）**

D2c 撤销 D2b 报告中把 D1 固定观察推广为任意后续帧恒定、把该窗口当作一般首帧保证等超出证据的表述。官方独立时序审查 v3.16 实跑 6760 条 0 异常，范围仅限 8-N-1、本组 DLL/DLM 配置、FIFO 预填两字节连续发送，且只观察两帧；设有效分频为 `D`（`D=0` 时有效值 65536）、标称位格 `T=16D` clocks、`r` 为实测的首帧起始基础相位（`0..D-1`）：

- 首帧 start 低宽为 `T-r` clocks；`r` 实测覆盖 `0..D-1`（`D=1..96` 每相位穷尽，大分频另测端点），相对 `T` 最坏缩短 `D-1` clocks，小于 `1/16` 位宽。`D=12` 时首帧 start 为 `181..192` clocks，最坏短 11 clocks（不是“至多 12 clocks”）；`D=65535` 为 `983026..1048560`。
- 两帧内的 16 个数据位宽均精确为 `T`；首帧 stop 高到第二帧 start 为 `T+1` clocks；排队第二帧 start 低宽在 `D>=2` 时为 `T-1`，`D=1` 时为 `T`；首 start 到第二 start 为 `10T-r+1`（`D>=2` 时为 `159D+2..160D+1`）。
- 理想同频名义中心参考采样逐位通过，首帧最坏最近翻转裕量 `7D+1` clocks（`D=12` 为 `85/192=44.27%`），第二帧 `8D-1` clocks（`D>=2`）。这仅是真实位格偏差与接收裕量评估，不保证任意接收机、频偏、电气层、第三帧、任意流量、长期稳态或板级无误，也不签严格恒定 bit/byte 周期实时保证。
- D1 固定基线流量在 `D=12` 的观察保留：两次运行均为 413 字节，实际记录的 412 个连续字节起始间隔全部为 1920 clocks（首 gap 1920，后续 411 个各 1920）；早期 mutant 首 gap 1912，其后 411 个各 1920。这些数字只属 D1 固定基线/mutant 的流量与已测相位切片，不作为其他连续字节或其他后续帧的恒定间隔规则。

`examples/d1_c_demo/scripts/verify_uart.py` 是冻结的 D1 固定基线窄检查器（57 项，首 gap 区间与后续 411 个 gap 的检查只服务于该固定流量），没有修改；它不是通用 UART 时序合格证。字节数、行数、校验和与静默要求未放宽。

### 3.4 从候选脚本跑全量旧套件 — 38 PASS + 2 known red

原 D2b 执行记录（后台单实例、脚本内部逐个新 pwsh 串行；总耗时 758.26 s）。下例是脱敏后的历史重放示意，占位符须由重放者替换；当前干净归档为只读，重放应在可写副本中准备宿主工具后进行，不是跨机可移植承诺：

```powershell
pwsh -NoProfile -File '<CANDIDATE_ROOT>/scripts/run_regression.ps1'
```

`run_regression.ps1` 先跑 `lint.ps1`，再跑全部 39 个 `run_*.ps1`（不含自身），共 **40** 项。
外层 exit 1 是已知两红的预期结果。机器可读逐项结果：`D2B_VALIDATION/regression_summary.json`；
原始 stdout：`D2B_VALIDATION/logs/full_regression.stdout.log`（24364 B，sha256
`538bc27d3cf549f68186ca8228e1b1b2e12fc67f71e98d772f6d3e20e5f79987`；开头含 wrapper 计时行，之后为脚本原输出）。
40 份原始 `build/regress_<name>.log` 已逐字节保存到 `D2B_VALIDATION/logs/regression/`，清单/哈希见
`D2B_VALIDATION/logs/regression_manifest.json`。`run_batch1_regression.ps1` 另产出的 11 份嵌套日志保存在
`D2B_VALIDATION/logs/regression/nested_batch1_verify_logs/`（其摘要 `REGRESSION_SUMMARY failed=0 total=11`、
`ISOLATED REGRESSION PASS`）。脚本自写旧式根日志 `logs_s1/s2/s3a1` 共 15 文件保存在
`D2B_VALIDATION/logs/regression/root_generated_logs/`。

**38 PASS（rc=0）**：  
`lint.ps1`, `run_batch1_regression.ps1`, `run_batch1_selftest.ps1`, `run_batch2_lint.ps1`,
`run_batch2_neg.ps1`, `run_batch2_selftest.ps1`, `run_batch3_selftest.ps1`,
`run_batch4a_neg_selftest.ps1`, `run_batch4a_selftest.ps1`, `run_batch4b_s1_selftest.ps1`,
`run_bringup_ram_atomic_test.ps1`, `run_cmp8_atomic_test.ps1`, `run_core_smoke.ps1`,
`run_ext_irq_test.ps1`, `run_far_flags_test.ps1`, `run_hotfix1_test.ps1`, `run_m2_selftest.ps1`,
`run_moffs_selftest.ps1`, `run_muldiv_test.ps1`, `run_pic8259_test.ps1`, `run_pit8254_test.ps1`,
`run_protected_smoke.ps1`, `run_s2v2_mmu_directed.ps1`, `run_s3a1_cpu_directed.ps1`,
`run_s3a1_mmu_directed.ps1`, `run_s3a1_s2_tlb_adapt.ps1`, `run_s3a1_s2v2_cpu_compat.ps1`,
`run_s3a1_tlb_unit.ps1`, `run_s4a_selftest.ps1`, `run_s4a3_ring3_preempt.ps1`,
`run_s4a4_if0_enable.ps1`, `run_s4a5_callret.ps1`, `run_smoke.ps1`, `run_soc_irq_test.ps1`,
`run_soc_smoke.ps1`, `run_soc_uart_bootrom_test.ps1`, `run_soc_uart_test.ps1`, `run_uart_test.ps1`。

**2 个预期 known red（rc=1），未修 RTL/测试期望**：

1. `run_batch4b_s2_selftest.ps1`：原始日志
   `D2B_VALIDATION/logs/regression/regress_run_batch4b_s2_selftest.log`  
   `CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`  
   `BATCH4B S2 SELFTEST FAIL failed=1`
2. `run_s2v2_cpu_directed.ps1`：原始日志
   `D2B_VALIDATION/logs/regression/regress_run_s2v2_cpu_directed.log`  
   `CHECK FAIL: PT0[0x80] read count >= 3 (normal ld read, write, readback)`  
   `CPU_DIRECTED_SUMMARY checks_passed=51 checks_failed=1 io_count=1 exc_seen=1 pf_count=1`  
   `CPU_DIRECTED_RESULT FAIL`

两项失败与此前已记录的红一致，未出现额外红项；没有改期望掩盖。回归结束后最终哈希审计通过，
发布脚本/RTL/测试均未被运行改写。本轮生成 scratch 约 10.57 GB 已清理，仅保留证据日志与 D1 输出。

### 3.5 路径与可移植性边界（D2c 脱敏修订；不宣称全树零绝对路径或跨机可移植）

D2c 对干净载荷 151 件重新扫描并修订文档。结论必须按下列口径理解，不能把历史 D2b 的“全树无问题”说法当成现状：

- **说明文档零个人路径标记**：`D2B_CANDIDATE_REPORT.md` 与 `examples/d1_c_demo/README.md` 已删除用户名、个人 Zig 安装路径、旧 D1 缓存目录名、本机绝对根路径与具体验收机盘符；统一改用 `<WORK_ROOT>`、`<CANDIDATE_ROOT>`、`<ZIG>`、`<VERILATOR>`、`<VERILATOR_ROOT>` 等占位符。示例命令必须由调用者替换占位符；未知实际路径时不能直接运行。
- **执行代码不全是参数化脚本**：canonical 历史 `.ps1`/Python 工具中的一部分仍保留宿主工具安装默认路径。实际存在的是 MSYS2 路径（Verilator、NASM、Python 的 `msys64` 安装前缀）、Strawberry Perl 附带 NASM 路径（含 `tools_s4a4/build_image.py`、`tools_s4a5/build_image.py` 等）以及 Windows 的 NASM 默认安装候选。`_env_tools.ps1` 的发现函数支持 `VERILATOR_BIN`、`VERILATOR_ROOT`、`NASM_BIN` 或 PATH；其他历史脚本有的直接写定默认值。它们不是跨机可移植的免配置工具。D2c 保留这些执行代码字节不动，以保持已验证脚本身份。
- **D1 示例六个脚本**由 `__file__` 与命令行参数定位工具和工作目录，不含硬编码盘符路径；它们仍需调用者提供 Zig 0.17.1、Verilator 5.054、可用的宿主 C++ 编译工具链和 Python。具体版本与运行边界见 `examples/d1_c_demo/README.md`。
- **历史验证证据中的绝对路径是存档数据**：原归档日志、清单、命令回显里的本机路径只是当时证据记录，不是本干净载荷的运行依赖，也不随 D2c 发布。原归档的 3 个输出根路径适配脚本是 D2b 为隔离运行做的非语义改法；这不等于全树可搬移。
- **本报告是历史文档**：正文中形如 `D2B_VALIDATION/...`、canonical 快照名、旧日志与校验值的引用是归档标签与历史观察，不是本包附加文件，也不构成对任意流量或平台的承诺。D2c 的机器可读扫描摘要、原始清单与整改清单在候选目录之外的交付证据区。

## 4. 历史重跑命令示意（不是本归档的现成便携运行手册）

下列命令由原 D2b 验收命令脱敏而来，仅作历史重放提示。占位符 `<CANDIDATE_ROOT>`、`<WORK_ROOT>`、`<ZIG>`、`<VERILATOR>`、`<VERILATOR_ROOT>` 必须替换成实际可写副本与宿主工具安装位置。当前 D2c 干净归档按只读交付，不应在归档内生成 `build/` 或日志；如需重放，请复制到可写工作区。canonical 脚本仍依赖宿主 MSYS2/Verilator、Strawberry 或自备 NASM、Python 等（见 3.5），D2c 未重新执行这些命令，也未验证其他主机。

```powershell
$cand = '<CANDIDATE_ROOT>'   # 可写重放副本的根目录
$work = '<WORK_ROOT>'
$zig  = '<ZIG>'
$ver  = '<VERILATOR>'
$vroot = '<VERILATOR_ROOT>'

# b) lint 与 S4a5 定向（历史命令；工具默认依赖见 3.5）
pwsh -NoProfile -File "$cand\scripts\lint.ps1"
pwsh -NoProfile -File "$cand\scripts\run_s4a5_callret.ps1"

# c) D1 干净重建 + 两次顶层引脚 RTL 验证（生成物写可写工作目录，不写只读归档）
python -B "$cand\examples\d1_c_demo\scripts\run_demo.py" --work "$work\d1_c_demo_repro" --runs 2 --jobs 2 --zig $zig --verilator $ver --verilator-root $vroot

# d) 全量旧套件（历史预期 exit 1; 38 PASS + 2 known red OBS_SIG/PT0）
pwsh -NoProfile -File "$cand\scripts\run_regression.ps1"
```

这些历史脚本若在可写副本重跑，可能在副本根生成 `build/`、`logs/`、`logs_s1/`、`logs_s2/`、`logs_s3a1/` 等生成物；它们不属于载荷，D2c 干净归档交付时没有这些目录。D1 默认 `--work` 是示例内 `build/`，重放时建议显式指定归档外的可写目录。原 D2b 的证据归档与日志不在本包，D2c 未重新生成它们。

## 5. 未决项与边界（如实披露）

- **历史报告与发布状态**：D2b 候选当时待 root 最终复核/发布，未 commit/push/tag，未宣称已发布，主树没有由 D2b 整理任务改动。D2c 只做发布整理与文档脱敏，未提交、未推送、未打 tag、未修改主树。原 D2b 归档只读保留，D2c 新干净候选须经增量独立复核与 root 裁定后才可能提升。
- **旧套件两红仍存在**：`OBS_SIG` 与 `PT0` 是基线已知未解决项，D2b 按门槛记录，不修、不掩盖；其余 38 项通过。该结果是 D2b 历史实跑，D2c 未重新执行，不把历史通过写成新跑结论。
- **D1 是窄切片**：仿真专用复位期预载镜像 + 16 B 复位 trampoline 豁免完整 boot gate；guest 为平坦 32 位 ring0、IF=0、无 IDT；没有 Linux/用户态/分页保护/中断服务路径/串口 FIFO/电气层证据，不声明完整 x86 覆盖。
- **工具链绑定**：重建 D1 固定 Zig 0.17.1；canonical 历史脚本仍含 Verilator/MSYS2、Strawberry/NASM、Python 等宿主工具安装默认路径或环境覆盖差异，属于工具链可移植性限制，不是所有主机拿来即用。D2b 未进行网络安装；除原归档记录的输出根路径适配外未改历史脚本内部发现逻辑；D2c 对执行代码零改动。
- **UART 证据边界**：官方 v3.16 仅两帧连续发送且限配置/流量/理想同频中心参考采样；D1 固定基线与 mutant 的 1920/1912 观察只属该切片，不外推第三帧、任意流量、长期稳态、电气层或板级。见 `examples/d1_c_demo/README.md` 与第 3.3 节修订。
- **历史日志体量**：原 D2b 完整实跑日志、D1 轨迹留在原归档的 `D2B_VALIDATION/`（约 0.3 GB 量级），不属于本干净载荷，也不随 D2c 复制。
- **哈希清单归属**：D2b 的 `release_payload.sha256` 与报告自哈希属原归档清单，本报告脱敏修改后不能沿用旧哈希。D2c 干净载荷的逐文件相对路径/大小/新 SHA-256 及清单摘要位于候选目录之外的 D2c 交付证据区，本报告正文不自称最终哈希。
