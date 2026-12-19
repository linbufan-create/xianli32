# 星璃核 32 位 x86 操作码覆盖与缺口审计（独立验证侧）

审计时间：2026-12-18 23:56 左右（Asia/Shanghai）。
只读审计的 RTL 快照：`rtl/xianli32_decoder.sv` SHA256 `d87900b3555cf746171ce808c6da85bd1c2eebc4c8e948241dd71de6cb01719a`；`rtl/xianli32_core.sv` 仍为 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`。本审计没有改 RTL，没有重跑长仿真；结果来自源码静态核对、已冻结的独立期望和独立汇编器/反汇编器。

## 1. 先分清三种“覆盖”

1. **源码声明实现**：按 `xianli32_decoder.sv` 显式分支人工抄录的允许表。它只说明该操作码有解码路径，不代表语义正确。
2. **独立测试出现过**：从 `verification/tests/m1/expected`、`tests/m2/expected`、`verification/golden/pm`、`golden/irq` 共 61 份独立 expected/golden 的 `commit` 事件里读取原始指令字节，按第一个主操作码/第二个 `0F` 字节计数。期望来自独立模型或手算，不用 RTL 输出回填。
3. **指令形态覆盖**：ModRM.reg 子功能、ModRM.mod（寄存器/内存）、SIB/位移、66/67 等前缀组合、16/32 位宽度、合法/非法编码。**本次没有做到逐形态穷举**；下面第三类风险正是顶层计数会掩盖的东西。

可重复命令（在仓库根执行）：

```powershell
python verification\tools\audit_opcode_coverage.py
```

机器可读原始结果：`verification/isa/opcode_coverage_d879.json`。脚本是标准库 Python；静态允许表也在脚本里，便于评审差异。

## 2. 实测数字（只对以上快照和 61 份已存独立期望负责）

| 项目 | 数字 | 口径 |
|---|---:|---|
| 主操作码允许位置 | 210 | 去掉 0F 转义、单字节前缀 66/67/26/2E/36/3E/64/65 和 F2/F3 后的可执行位置；包含部分组指令的顶层编码 |
| `0F` 次字节允许位置 | 59 | 同样不等于 59 个完整指令族；含部分组/仅 CR0 |
| 扫描的独立 `commit` 事件 | 2612 | 四套共 61 文件；不含异常事件或未提交取指 |
| 实际出现过的主操作码 | 142 / 210（67.6%） | 去前缀后的顶层字节去重 |
| 实际出现过的 `0F` 次字节 | 41 / 59（69.5%） | 去前缀后第二字节去重 |
| 出现但不在允许表的编码 | 0 | 正常；说明独立期望没有要求不存在的顶层路径 |
| 无法解析的指令字节 | 0 | 全部为非空偶数长度十六进制 |
| 已实现但未被独立期望执行的主操作码位置 | 68 | 见下节，不是“未实现” |
| 已实现但未被独立期望执行的 `0F` 次字节 | 18 | 见下节 |

已观测前缀：`26 3E 64 65 66 67 F2 F3`。未观测：`2E`（CS 覆盖）、`36`（SS 覆盖）、`F0`（LOCK，且源码固定拒绝）。重复前缀、前缀顺序、前缀加部分组指令的形态没有穷举。

**重要提醒：百分比是“至少执行过该顶层字节”，不是指令形态覆盖率。** 例如 `FF` 已出现，只证明 `/0 /1 /6` 中某些形态成功；不证明缺失的 `/2 /4` 存在。`0F 01`、`F6/F7` 等同理。

## 3. 已实现但现有独立期望没碰到的位置（补测清单）

主操作码 68 个：

```text
02 03 04 05 06 07 08 0A 0B 0E 12 13 14 15 16 1A 1B 1C 1D 1E 1F
20 22 23 25 2A 2B 2C 2D 30 32 33 35 38 3A 3B 3D
40 43 44 45 4B 4C 4D 51 55 56 57 5D 5F
82 84 86 87 8C 8F 91 92 93 94 95 96 97 9E 9F AF C0 F5
```

按语义分组：
- ALU 的“寄存器←r/m”反向形式和部分立即数形式：ADD 02-05、OR 08/0A/0B、ADC 12-15、SBB 1A-1D、AND 20/22/23/25、SUB 2A-2D、XOR 30/32/33/35、CMP 38/3A/3B/3D。不要因为 ADD 00/01 过了就认为其余方向/宽度过。
- INC/DEC 个别寄存器：40/43/44/45、4B/4C/4D；PUSH/POP 个别寄存器：51/55/56/57、5D/5F。
- 段寄存器压栈出栈：06 PUSH ES、07 POP ES、0E PUSH CS、16 PUSH SS、17 POP SS、1E PUSH DS、1F POP DS。它们解码表里有，但从没经过独立端到端验证；在实模式和保护模式下的压栈宽度/顺序要分别写期望。
- 其他顶层：82（80 的字节别名）、84 TEST r/m8,r8、86/87 XCHG、8C MOV r/m16,sreg、8F /0 POP r/m、91-97 XCHG AX/EAX,r、9E SAHF、9F LAHF、AF SCASD/SCASW（对应字节形式 AE 已出现）、C0 移位 imm8、F5 CMC。

`0F` 次字节 18 个：

```text
80 81 82 83 86 87 88 89 8A 8B 8C 8D 8E 8F CC CD CE CF
```

- `0F 80-8F` 的后 15-32 位近条件跳转缺少 JO/JNO/JB/JNB（80-83）和 JS/JNS/JP/JNP/JL/JGE/JLE/JG（86-8F）；只证明了部分已有条件（如 84/85 等）走过。保护模式和 16/32 位相对偏移都要定向。
- `0F C8-CF` BSWAP 仅未验证 ECX/EDX/EBP/EDI（CC/CD/CE/CF）。EAX/EBX/ESP/ESI 已出现。
- 组内形态未独立证明：`F6/F7` 多个 `/n`、`FE /0 /1`、`FF /0 /1 /6`、`0F 01 /2 /3 /4 /6`（LGDT/LIDT/SMSW/LMSW 中的部分）、SETcc 的内存目的形态、8/16/32 位和 66/67 前缀组合等。已有顶层计数不能给这些形态背书。

建议下一批先写小而独立的“编码方向/宽度矩阵”和“组指令 /reg 子功能矩阵”，不要只补单条黄金程序。

## 4. 主操作码穷举缺口（245 个非前缀主操作码位置中 35 个无解码路径）

口径：256 个主字节减去 `0F` 转义、8 个单字节前缀（66/67/26/2E/36/3E/64/65）、F2/F3 重复前缀，余 245 个位置；其中 210 个有解码路径，35 个没有。F0 放在缺口里，因为它不是被忽略，而是当前无条件 #UD。x87 范围按 8 个顶层转义字节计，不代表其中每条具体指令。

| 优先级建议 | 编码 | 指令 | 现状与影响 |
|---|---|---|---|
| P0 启动/编译器常见 | `FF /2`、`FF /4` | CALL r/m32、JMP r/m32 | 只有 `/0 /1 /6`；函数指针、跳转表、间接调用不可用。有直接 E8/E9 不能替代。 |
| P0 启动/编译器常见 | `60`、`61` | PUSHA/PUSHAD、POPA/POPAD | 32 位遗留常用批量保存，尤其引导/固件/汇编代码。 |
| P0 启动/编译器常见 | `C9` | LEAVE | 函数序言尾声常见；C8 ENTER 可较低优先级但同族。 |
| P0 启动/编译器常见 | `C8` | ENTER imm16,imm8 | 编译器可不用但属于 i386 基线。 |
| P0 兼容性 | `C4`、`C5` | LES、LDS | 32 位远指针读取。现代平坦代码少用，但属 386 指令；与 LSS/LFS/LGS 一起定。 |
| P0 编译器可能输出 | `E0`-`E3` | LOOPNE/LOOPE/LOOP/J(C/E)CXZ | 循环/计数跳转族整组缺失。 |
| P1 通用整数 | `6C`-`6F` | INSB/INSW/INSD、OUTSB/OUTSW/OUTSD | 与已实现 IN/OUT 相比少了串端口指令。 |
| P1 通用整数 | `D7` | XLAT/XLATB | 查表惯用法，简单但当前不存在。 |
| P1 通用整数 | `D4`、`D5` | AAM、AAD | 十进制/除10辅助，旧编译器少见；AAD 的立即数扩展要单独核对。 |
| P2 旧特性 | `27 2F 37 3F` | DAA、DAS、AAA、AAS | 8086 十进制调整；现代操作系统通常不使用，可不急着做，但不要误称完整 i386。 |
| P2 旧特性 | `62`、`63` | BOUND、ARPL | BOUND 是边界检查；ARPL 用于旧保护模式提升 RPL，现代 Linux 不依赖但属 32 位保护模式指令。 |
| P2 特殊 | `9B` | WAIT/FWAIT | x87 同步等待；整数核若明确不支持 x87 可保持 #UD，需写进基线约定。 |
| P2 特殊 | `F1` | INT1/ICEBP | 调试异常/ICE；一般不用于普通启动，但合法编码。 |
| P0（多处理器/原子，已规划） | `F0` | LOCK 前缀 | 第 614 行无条件 `bad_pfx_q<=1`，第 154 行转 `OP_UD`；合法 `lock add [mem],reg` 被误拒。单核非 SMP 裁剪内核可能不触发，真正 SMP/Linux 原子操作必需。 |
| P1 硬件基线 | `D8`-`DF` | x87 转义族 | 设计约定 v1 不支持实数/MMX/SSE/PAE；不是意外漏项，但必须在目标 Linux 用户态/编译器 ABI 中确认可不用，不能把当前切片称为完整可运行 Linux 用户态。 |
| 非架构 | `D6` | SALC | 未公开的 8086 遗留，不计入必需基线。 |

## 5. `0F` 扩展的主要缺口（同类抽查，不宣称逐条穷举）

| 优先级建议 | 编码/组 | 说明 |
|---|---|---|
| P0 | `0F A2` | CPUID 整条缺失。Linux 引导/特性探测、编译器运行时常见；缺它不仅是性能问题。 |
| P0 | `0F B0/B1`、`0F C0/C1` | CMPXCHG r/m8、r/m；XADD r/m8、r/m。源码 `need_modrm_0f` 收了 B0/B1/C0/C1 但 post 落到 OP_UD（不是静默成功）。本应至少先干净地 #UD，再按 M3 原子目标实现并配 LOCK 定向。 |
| P0 | `0F C7 /1` | CMPXCHG8B m64，8 字节原子比较交换，32 位多处理器 Linux 常用。 |
| P0 | `0F 40`-`0F 4F` | CMOVcc 全族缺失（P6 引入）。若目标是现代 gcc -m32/-march=i686 或常见发行版内核，必须明确支持等级；NASM 已用 `0F44C3 cmovz eax,ebx` 抽查。 |
| P0 | `0F 1F /0` | 多字节 NOP（现代汇编器对齐/热补丁常用）。源码无此路径，NASM 自动 `nop` 常生成 90，故探针需显式核对 0F1F，不能因为测试里 NOP 过就认为支持。 |
| P0/P1 保护模式 | `0F 00 /0`-`/5` | 整组 0F00 缺失：SLDT、STR、LLDT、LTR、VERR、VERW。LLDT/LTR 与 Ring3/TSS 切换直接相关；设计侧告警也把 STR/LTR 列高优先，验证侧同意。 |
| P0/P1 保护模式 | `0F 01` 仅 `/2 /3 /4 /6` | /2 LGDT、/3 LIDT、/4 SMSW、/6 LMSW 存在；/0 SGDT、/1 SIDT、/7 INVLPG 缺失。SGDT/SIDT 在固件/内核保存描述符表时会用；INVLPG 是分页/TLB 刷新必需（已规划 M3）。/5 未定义，不要求。 |
| P0/P1 保护/调试 | `0F 20`-`0F 23` 只实现 `/20 /22` 的 CR0 寄存器形态 | 需要补 CR2/CR3/CR4（分页、页错误、控制位）与 DR0-DR7（至少 0F21/23 MOV DR）。CR2 读是页错误处理所需；CR3 切页表；CR4 的 PSE/PGE 等要看目标配置。当前 0F20 D0（MOV EAX,CR2）会因 reg=2 被拒。 |
| P0/P1 多任务/系统 | `0F 30`-`0F 35` | WRMSR、RDTSC、RDMSR、RDPMC、SYSENTER、SYSEXIT 缺失。是否必须取决于内核走 int80 还是 SYSENTER、是否用 TSC；至少在基线里显式定级。 |
| P1 段加载/兼容 | `0F A0/A1/A8/A9` | PUSH/POP FS、PUSH/POP GS 缺失。FS/GS 覆盖前缀已实现不代表这些压栈形式可用。 |
| P1 段加载/兼容 | `0F B2/B4/B5` | LSS/LFS/LGS 缺失；与 LES/LDS 同族，32 位保护模式装栈指针/远指针可能用。 |
| P1 保护模式辅助 | `0F 02`、`0F 03` | LAR、LSL 缺失，保护模式权限/段限长查询。 |
| P1 系统 | `0F 06`、`0F 08`、`0F 09`、`0F 0B` | CLTS、INVD、WBINVD、UD2 缺失。UD2 对 BUG/WARN 路径很重要；CLTS 与 x87 初始化/复位相关；INVD/WBINVD 取决于缓存维护策略（当前核是否有缓存需一致声明）。 |
| P1/P2 提示 | `0F 18`、`0F 0D`、`0F 1F` 等 | 预取/提示/多字节 NOP 族。`0F1F` 建议 P0；prefetch 可以当 NOP，但需显式接受和 #UD 边界；与 MMX/SSE 的 `0F 18` 子形态不能一并误开。 |
| 已规划 M3 | `0F B0/B1`、`C0/C1`、`C7/1` | 见上；和 LOCK、CMPXCHG8B 一起补定向，不同时做只能明确标未完成。 |
| 明确后置/不支持 | x87 `D8-DF`、MMX/SSE `0F 60-6F/70-77/28/58` 等 | 设计侧声明按 v1 不支持。独立探针 `fninit DBE3`、`fldz D9EE`、`emms 0F77`、`movaps 0F28C1`、`addps 0F58C1`、`movd mm0,eax 0F6EC0` 给出现实编码证据；是否阻塞真实 Linux 取决于目标用户态和内核配置，不应被“整数切片全绿”掩盖。 |
| 其他/可选 | `0F A6/A7`（未定义/旧），3DNow `0F0F`，后续 PAE/64 位、AVX 等 | 不属于当前 32 位非 PAE 整数基线；不要为了数字把所有未定义码都开成 NOP。 |

补充核对点：`0F B0/B1/C0/C1` 的当前行为是解码阶段最终 #UD，不应描述成“已部分实现原子指令”；`F0` 即使在非锁定合法普通指令上也被拒绝；`PAUSE`（F3 90）现有的前缀+90 路径能否合法提交、标志/提交长度是否符合预期，尚无独立语义证据，未计入已确认成功。

## 6. 独立汇编器编码探针（不是 DUT 期望）

文件：`verification/isa/opcode_gap_probes.asm`（`bits 32`，由 NASM 2.16.01 汇编），反汇编原始记录：`verification/results/opcode_gap_probes_disasm.txt`。命令：

```powershell
nasm -f bin -l verification\build\opcode_gap_probes.lst -o verification\build\opcode_gap_probes.bin verification\isa\opcode_gap_probes.asm
ndisasm -b 32 verification\build\opcode_gap_probes.bin
```

代表性字节（左为源码意图，右为独立工具给出的编码/形态）：

| 形态 | 字节 | 备注 |
|---|---|---|
| DAA/DAS/AAA/AAS | `27 2F 37 3F` | 单字节遗留调整 |
| PUSHA/POPA | `60 61` | 顶层解码无路径 |
| PUSH/POP ES/CS/SS/DS | `06 07 0E 16 17 1E 1F` | 这 7 条实际在允许表中，只是未被独立期望执行；不要混进“未实现” |
| BOUND、ARPL | `62 06`；`66 63 C3` | ARPL 操作数 16 位时汇编器加 66 |
| INS/OUTS | `6C`、`66 6D`、`6D`、`6E`、`66 6F`、`6F` | B/W/D 宽度由 66/默认给 |
| WAIT、LES、LDS | `9B`；`66 C4 06`/`C4 06`；`C5 06` | NDISASM 把 9B 显示成 wait 前缀修饰后续 LES，字节仍逐条对应 |
| ENTER/LEAVE | `C8 10 00 00`；`C9` | ENTER 是 imm16+imm8，LEAVE 无操作数 |
| AAM/AAD/XLAT/SALC | `D4 0A`、`D5 0A`、`D7`、`D6` | D6 仅作未公开遗留记录，不计必需 |
| x87 | `DB E3`、`D9 EE` | FNINIT、FLDZ |
| LOOP/JECXZ | `E2 FE`、`E1 FE`、`E0 FE`、`E3 FE` | 自跳目标，只证编码 |
| LOCK ADD / PAUSE / INT1 | `F0 01 06`、`F3 90`、`F1` | LOCK 被当前解码器无条件拒 |
| FF 间接控制转移 | `FF D0` CALL EAX；`FF E0` JMP EAX；`FF 1E` CALL FAR [ESI]；`FF 2E` JMP FAR [ESI] | 分别 `/2 /4 /3 /5`；现有允许表只覆盖 `/0 /1 /6` |
| 0F00/0F01 缺口 | `66 0F 00 C3` SLDT BX；`66 0F 00 CB` STR BX；`0F 00 D3` LLDT BX；`0F 00 DB` LTR BX；`0F 01 06` SGDT [ESI]；`0F 01 0E` SIDT [ESI]；`0F 01 3E` INVLPG [ESI] | 现有 0F01 只解 /2 /3 /4 /6 |
| 系统/保护 | `0F 02 C2` LAR EAX,EDX；`0F 03 C2` LSL EAX,EDX；`0F 06` CLTS；`0F 08` INVD；`0F 09` WBINVD；`0F 0B` UD2 | NDISASM 把 LAR 源寄存器显示为 dx，ModRM C2 位域不变；以源码意图和原始字节为准 |
| CR/DR | `0F 20 D0`、`0F 22 D0`、`0F 20 D8`、`0F 22 D8`、`0F 21 C0`、`0F 23 C0` | 分别 CR2 读/写、CR3 读/写、DR0 读/写；20/22 的高寄存器位是缺口 |
| 系统扩展 | `0F 30 0F 31 0F 32 0F 33 0F 34 0F 35 0F A2` | WRMSR/RDTSC/RDMSR/RDPMC/SYSENTER/SYSEXIT/CPUID |
| CMOVcc | `0F 44 C3` | CMOVZ EAX,EBX，P6 族代表 |
| FS/GS 压栈 | `0F A0 0F A1 0F A8 0F A9` | push/pop fs、push/pop gs |
| LSS/LFS/LGS | `0F B2 26`、`0F B4 26`、`0F B5 26` | 均为 32 位栈/远指针加载形态 |
| 原子族 | `0F C0 06`、`0F C1 06`、`0F B0 06`、`0F B1 06`、`0F C7 0E` | XADD AL/EAX、CMPXCHG AL/EAX、CMPXCHG8B [ESI]；源码未实现 |
| MMX/SSE 代表 | `0F 77`、`0F 28 C1`、`0F 58 C1`、`0F 6E C0` | EMMS、MOVAPS、ADDPS、MOVD，只证编码，明确当前范围外 |

## 7. 源码抽查的额外风险（区分“确认缺口”和“待验证”）

- **确认误拒合法编码**：`F0` 作为可放置前缀，在 `lock add dword [esi], eax` 等合法 LOCK 内存目标上应被接受并锁定；当前无条件 #UD。这不仅是“尚未实现语义”，而是对合法编码的拒绝。修复时应同时规定哪些目的形态允许 LOCK、非法 LOCK 组合仍 #UD，并加独立测试。
- **待验证的宽度风险（不是本次已证实缺陷）**：`xianli32_decoder.sv:185` 对 SMSW 固定 `post_width=WIDTH_16`，忽略默认 32 位操作数与 66；SDM 中 SMSW 的 32 位寄存器目的形态是否会写入/定义完整 CR0 低位，需要和核心写回规则一起核对，并加 `smsw eax`/`smsw ax`/`smsw word [mem]` 独立探针。类似地 `8C/8E` 固定 WIDTH_16（294-305 行），对 32 位寄存器目的的高半清零/保持和 66 前缀行为要单独验证；`8C` 当前甚至未出现在独立期望中。
- **待验证的 `0F 01 /4 /6`**：SMSW 与 LMSW 接受的 ModRM.mod/宽度组合、66 前缀是否误拒/误收，本次只确认顶层 0F01 出现过，没有逐形态证明。
- **前缀/立即数形态风险**：F2/F3 被无条件记录为 rep/repne；非串指令上重复前缀的合法忽略/保留行为、多前缀顺序（例如 66 多次、段覆盖后接 F2）、以及 0F 后跟 66 的位置等，都不在本次顶层计数内。没有发现新的一定错，但不能据 142/210 宣称这些形态安全。
- 源码 `need_modrm_0f` 收了 B0/B1/C0/C1 但最终 #UD：这是安全拒绝，不应导致错长度/误吃立即数；修复前保持 #UD 比静默当 NOP 好。

## 8. 建议的下一步（给 root/设计负责人/lead 的交付）

1. **先修 P0 编码拒绝/缺失**：F0+LOCK 合法性、FF /2 /4、0F A2 CPUID、0F1F NOP、PUSHA/POPA、C8/C9、E0-E3、FS/GS 压栈；保护模式关键 0F00（STR/LTR/SLDT/LLDT 等）、SGDT/SIDT、INVLPG、CR2/CR3/CR4/DR 与 M3 原子族按路线图排期，不要笼统写“已有 0F 扩展”。
2. **补测已实现未覆盖的 68+18 位置**，优先 ALU 方向/宽度、段压栈出栈、8C、POP r/m、SAHF/LAHF、0F80-8F 条件、BSWAP 其余寄存器和组指令子功能；每个写独立手算或独立模型期望和 RTL 对照。
3. 明确目标二进制契约：编译器目标（i386/i486/i586/i686）、是否 SMP、是否走 SYSENTER、是否必须 x87/MMX/SSE、CPUID 依赖。若不支持这些，应在验证报告标为已知边界，不对外称“整机 Linux 就绪”。本次审计只说明快照的顶层缺口与测试空洞，不证明任何新指令在 RTL 正确。
