# xianli32 独立验证与 Bring-up 方案

2026-12-24 [精简版高速串口与 C 程序](tn20_loader.md#高速串口与-c-程序)完成本地设计自测。同一份 64 KiB 映像含读回校验从 18.291 秒降至 1.542 秒，1 MiB 连续上传并执行成功。实板测试覆盖裸机 C 启动、重复运行和四种内存操作。

2026-12-24 [板级精简核 32 位加载与执行](tn20_loader.md#32-位加载与执行)完成设计自测。实板覆盖跨 64 KiB 指令、嵌套调用和高地址栈、256 KiB 串口映像、错误恢复及旧协议兼容。8120 KiB 上限只做长度头测试。项目 lint 与六项板级回归通过，未做全主树回归或独立验收。

2026-12-24 [精简核统一内存和串口加载器](tn20_loader.md#实测记录)完成本地设计自测。实板从 SDRAM 取指，改写并重执行最高地址处的指令，接收 56 KiB 映像并在末字节停机。错误包和程序故障后均可重新加载。结论只覆盖板级精简版。

2026-12-24 补充了 [Tang Nano 20K 的 8 MiB SDRAM 实测](tn20_sdram.md)。板级精简版执行 x86 程序，完成两轮全地址写入与比较、跨存储体非对齐写入、末字节检查及 256 组串口请求。仿真另做了 DQ0 故障注入。本项是本地设计自测，不涉及从 SDRAM 取指或操作系统启动。

2026-12-24 补充了 [Tang Nano 20K 精简版的实板记录](tang_nano_20k.md#实测记录)。独立的板级执行引擎已从复位向量执行 x86 自检，串口实测覆盖全部 256 个单字节输入。主树完整 SoC 仅参与仿真对照。本条为本地设计自测，不改变下文主树基线的独立验收口径。

版本: v3.18 (2026-12-19)。负责人: cpu-verify-planner。对象为自研 32 位 x86 兼容软核「星璃核 Xianli-32」。本文与 `verification/` 下的测试计划、工具脚本配套；不规定微架构实现，也不替代 `docs/architecture.md`、`docs/microarchitecture.md`、`docs/milestones.md`。当前新增记录以 0.13r 节为准；0.13q 及更早保留历史快照与 root 阶段裁定，不是本次新增实测。

## 0. 范围、依据与当前工具现状

目标: 对自研 32 位 x86 兼容 CPU `xianli32` 建立独立的真值来源和可重复的回归体系，覆盖从 M0 仿真骨架到 M6 启动真实 32 位 Linux、运行 BusyBox ash 验收脚本的全过程，并给出上 FPGA 前的综合/资源检查和上板后的排错手段。

已与 cpu-design-lead 对齐并已对照落盘的 `rtl/xianli32_pkg.sv`(2026-12-18，M0 design-start 版本；字段名是核心/验证契约，编码随设计增长)。正式名「星璃核 Xianli-32」，全部标识符用 `xianli32_` 前缀(package `xianli32_pkg`；类型 `xianli32_*`；模块 `xianli32_alu`/`xianli32_regfile`/`tb_xianli32_smoke`，规划顶层 `xianli32_core`/`xianli32_soc`)；本文早期草稿里的 `cx32_*` 已全部更名:

- 顶层 `xianli32_core`，SoC 包装 `xianli32_soc`；时钟 `clk_i`，复位 `rst_ni`(低有效异步置位、同步释放)。
- 复位状态(`xianli32_pkg` 常量): 实模式，`RESET_CS_BASE=32'hFFFF0000`，`RESET_EIP=32'h0000FFF0`，`RESET_VECTOR=32'hFFFFFFF0`，`RESET_CR0=32'h60000010`，`RESET_EFLAGS=32'h00000002`；`MAX_INSN_BYTES=15`，`FETCH_LINE_BYTES=16`，`PREFETCH_BYTES=32`，`UCODE_ENTRIES=512`。
- 物理内存主口两个、互相独立: `xianli32_imem_req_t{valid,addr[31:0],bypass}`，`addr[3:0]==0` 返回 16B 小端行 `xianli32_imem_rsp_t{valid,data[127:0],err}`；`xianli32_dmem_req_t{valid,write,size[1:0],be[3:0],addr[31:0],wdata[31:0],bypass}`，`xianli32_dmem_rsp_t{valid,rdata[31:0],err}`。请求 valid 保持到 `req_ready_i` 高，响应可同拍或延后，每口只允许一个 outstanding；页表遍历/uncached 用 `bypass`。`dmem` 要求 addr 按 size 自然对齐、size 0/1/2=1/2/4B、be 在字内、wdata 右对齐；未对齐访问由核心拆分。**注意与消息稿差异: `dmem` 接口本身只收对齐单元，不是“总线支持任意 1/2/4B 未对齐”。**
- 端口 I/O 独立通道，以 pkg struct 为准: `xianli32_io_req_t{valid,write,addr[15:0],size[1:0],wdata[31:0]}`，valid 保持到 `io_req_ready_i`，从端以 `io_rsp_i.done` 脉冲与 `io_rsp_i.rdata` 应答。`xianli32_io_rsp_t` 只有 `done` 与 `rdata`，**没有 err**；`rsp.err -> #MC(18)` 只适用于 `imem_rsp` 与 `dmem_rsp`。
- 中断 `irq_i` 高有效电平，经 8259A；`int_ack_o` 单周期 INTA，`int_vec_i[7:0]` 与 `int_vec_valid_i` 返回向量；`nmi_i` M4 后支持。SoC 外设: 8259A(从片可选)、8254 PIT、16550A UART。
- 里程碑(cpu-design-lead 2026-12-18 定案，以 `docs/milestones.md` ISA 表为最终依据): M0 工具链与仿真骨架(Verilator 5.054 已由架构侧实测)。M1 最小取指执行(复位后实模式 16 位入口，支持 32 位操作数/地址覆盖): **只放直接单 uop、无微码序列、无动态移位**；MOV 基本型、ADD/ADC/SUB/SBB/CMP/AND/OR/XOR/TEST/INC/DEC/NEG/NOT、NOP、Jcc rel8/rel32、JMP short/near、CALL/RET near、PUSH/POP reg/imm、HLT；8/32 位 GPR 与基本标志；无分页、无保护检查、无 cache/TLB、无中断。M2 微码引擎上线并加入微码整数与保护模式自检: 全部移位/循环/双精度移位(ROL/ROR/RCL/RCR/SHL/SHR/SAR/SHLD/SHRD)、MUL/IMUL/DIV/IDIV(迭代微码)、LEA、MOVZX/MOVSX、CBW/CWDE/CDQ、XCHG、SETcc、BT/BTS/BTR/BTC、BSF/BSR、PUSHA/POPA、PUSHF/POPF、far JMP/CALL/RET、LGDT/LIDT/LLDT/LTR/LMSW/SMSW/SLDT/STR、MOV CR/DR、段寄存器加载(mov/pop)、CLI/STI/CLD/STD/STC/CLC/CMC、INT/INTO/IRET、字符串 MOVS/STOS/LODS/SCAS/CMPS + REP/REPE/REPNE；保护模式自检；M2 只做加载/IRET 时的基本段权限检查。M3 分页与 Ring3 系统调用，加入 BSWAP/XADD/CMPXCHG/CMPXCHG8B/LOCK、INVLPG、CR2/CR3 运行期，以及分页/Ring3 相关完整 #GP/#SS/#NP/#PF 检查。M4 无新增整数指令主体，加入完整外部中断与异常、HLT 唤醒、STI/MOV SS 阴影、#DF，以及 imem/dmem 总线错误到 #MC(18) 的精确语义。M5 简单 C 程序/裸机 RTOS 级测试，以及真实 Linux 暴露的缺口: UD2、多字节 NOP(0F 1F / 66 90 等)、PAUSE(F3 90)、CPUID 最小叶；RDTSC/SYSENTER/CMOV 仅在工具链/内核实测需要时加入(CMOV 可归 M5)。M6 真实 32 位 Linux: earlyprintk -> initramfs -> BusyBox ash -> 验收脚本 PASS。
- Trace 以 pkg 的 `xianli32_trace_t` / `xianli32_exc_trace_t` 为准(`xianli32_core` 顶层端口为 `trace_o` / `exc_trace_o`，本轮已按此实测)；`TRACE_LEVEL`: 0=none 输出恒 0；1=compact 只保留 eip/len/eflags/rep/iter_last 与异常；2=full 增加 256 位 GPR 快照、段选择子/基址、CR。`xianli32_trace_t` 字段: `valid, eip[31:0], instr[119:0], len[3:0], gpr[255:0], eflags[31:0], cr0, cr2, cr3, seg_sel[95:0], cs_base, ss_base, rep, iter_last`；`gpr` 顺序 EAX,ECX,EDX,EBX,ESP,EBP,ESI,EDI 各 32 位；`seg_sel` 顺序 CS,DS,ES,SS,FS,GS；`instr` 第一字节在 `[7:0]`。每次架构提交一拍；普通指令一条事件；REP 字符串每次完成一个迭代一条事件，`rep=1`，`iter_last=1` 仅最后一次；非最后迭代 `eip` 指回 REP 指令，最后一次 `iter_last=1` 的 `eip` 已是 REP 之后的下一条指令。HLT 进入停机状态时发一条事件，`eip` 指向 HLT 之后。异常/外部中断被接受时只发 `xianli32_exc_trace_t{valid,vector[7:0],error_code[31:0],has_error,saved_eip[31:0]}`，与普通 trace `valid` 互斥，产生异常的指令不产生普通提交；`saved_eip` 是压栈的返回 EIP(fault=故障指令；trap=下一条；外部中断=下一条尚未执行指令)，`error_code` 仅 `has_error=1` 时有意义。
- 只读调试口 `dbg_reg_i[5:0] -> dbg_data_o[31:0]` 纯组合、无副作用；选择子 `DBG_*` 已定义: GPR 0-7、EIP 8、EFLAGS 9、CR0/CR2/CR3/CR4 10-13、CS/DS/ES/SS/FS/GS 14-19、CS_BASE/SS_BASE 20-21、GDTR_BASE/LIMIT 22-23、IDTR_BASE/LIMIT 24-25、TR 26、LDTR 27。
- 例外语义: 所有异常精确，faulting 指令不提交；唯一部分完成是 REP 迭代，迭代间可响应中断/缺页，保存 EIP 指回 REP。M1 仅保留编码的 #UD 最小桩(若提供交付；无 DIV/UD2 指令)；#DE 自 M2 有 DIV 后验证；M3 加完整 #PF/#GP/#SS/#NP；M4 完整异常/中断与 #DF。`xianli32_pkg::exc_has_error` 列出有错误码向量: #DF(8)、#TS(10)、#NP(11)、#SS(12)、#GP(13)、#PF(14)、#AC(17)；`EXC_MC=18`(#MC)无错误码；#AC/#MF/#NM 在 v1 的生成策略以架构文档为准。
- 机器检查(已定案并写入 pkg 注释，是相对标准 x86 的文档化偏差): `imem_rsp.err=1` 或 `dmem_rsp.err=1` 表示物理总线错误，最终以机器检查 #MC(向量 18，无错误码，不压错误码)报告，不实现 IA32_MCG_STATUS 等 MSR。**数据侧**: 在访问当拍生效，出错指令不提交任何 GPR/EFLAGS 修改、对失败访问不发有效写、冲刷流水；REP 已完成迭代保留且 `saved_eip` 指回 REP 指令；非 REP 指令 `saved_eip`=该指令起始 EIP；进入异常时总是发一次 `xianli32_exc_trace_t.valid(vector=18, saved_eip=上述 EIP)`。**取指侧**: 出错行只标记 bad，不立刻报错(推测预取)；只有当取指/译码确实需要执行该行内指令时才报 #MC，`saved_eip`=该指令起始 EIP；若该行位于已跳走路径则永不报。若复位早期或当前模式/IDT 尚不可用(如 IDT limit=0)，或 #MC 交付期间再次出错，则进入终止态 `halted=1` 不再取指，但仍保持那一次 `trc_exc_valid`(vector=18)。数据/取指规则详见 `docs/architecture.md`。

本次工作环境实测(未安装或下载任何工具、QEMU、Linux 或测试套件): Python 3.15.2、clang 22.1.8、NASM 2.16.01、GNU binutils(as/ld/objdump/objcopy/readelf)、Strawberry gcc、make、cmake、cargo/rustc、Node 可用。`C:\msys64\ucrt64\bin\verilator_bin.exe`(Verilator 5.054，`VERILATOR_ROOT=C:\msys64\ucrt64\share\verilator`)可用；验证侧用它编译了自己的 M1 golden 测试台(10.6 s)并对当前 RTL 跑了 12 个镜像(约 2 s)。PATH 中没有 `qemu-system-i386`/`qemu-i386`，也没有 32 位 Linux 交叉 gcc；未跑综合/布局布线/上板/长仿真。下文依赖 QEMU、vmon、Linux 镜像与 FPGA 工具的部分仍是接入步骤。

### 0.13r v3.18 D2c 整改候选 `d2c_clean` 增量只读独立复核：151件只读、清单可复现、旧候选重算一致、真实只改2份说明文档且 UART 口径基本收紧；D2c 未重跑 RTL，复用 D1 30/0 与 S4a5 605/0。静态/文档结论 `PASS_WITH_DISCLOSED_RESIDUALS`，两处残余与是否发布交 root 裁定

> **验证侧结论（2026-12-19，非 root 裁定、非发布签核）**：本轮只做静态与文档增量独立复核，没有重新仿真、没有编译 Zig/Verilator、没有执行候选包或旧归档的任何脚本。核心要求实测通过：目录树干净且实际只读、新清单可复现且逐件大小/SHA256 一致、旧归档相对验证侧独立基准零漂移、真实差异恰为两份说明文档、RTL/TB/可执行/期望字节未动、两份改动文档的 DUT UART 保证不再超出 v3.16。**但不是无条件「全树零残余」可发布证明**：冻结的 D1 校验脚本仍有一句未加限定的宽口径注释（不参与执行判定），冻结示例 ELF 的非分配 DWARF 仍有旧构建绝对路径（不进入加载字节）。两处均非 RTL 红、未改冻结件；建议 root 明确是按冻结例外接受，还是要求后续版本清理。验证器建议在作出该政策裁定后视为满足 D2b 整改的静态/文档条件，最终发布/提升仅由 root 裁定。

- **对象、只读性与独立边界**：候选 `release_candidates/d2c_clean`，设计整改材料 `build/d2c_remediation/D2C_CLEAN_MANIFEST.json`、`D2C_REMEDIATION_REPORT.md`、`docs_changes.diff` 只读；验证侧写 `verification/prep/d2c_review/`、`verification/results/` 与本文件。新清单 SHA256 `5a11505033585127150ab611675dfda1634d6259c9ec7024aa4d7da4593d2da2`，25252 B，与交验值一致；设计报告独立量得 SHA256 `a27df9613ed0562e42ad79c01aefbce4182123ab39f9d06276365084af69c0fc`、20064 B。设计自报/自测仍只算设计证据，不写成独立通过计数。
- **树、权限、清单复现**：自写只读扫描实测 **151 普通文件、14 目录、2,072,225 B、0 符号链接/重解析点/特殊项**；151 件均为普通文件且实际属性 `0x21`（READONLY|ARCHIVE），无写权限位，目录 `0x10`；验证侧未改候选。相对清单多文件 0、缺文件 0；清单 151 行全唯一、0 坏行，逐件大小和 SHA256 全匹配。独立解析 JSON 后按缩进2+LF重序列化与新清单逐字节相同；独立按路径排序生成的 `sha256sum` 文本与包内清单逐字节相同。未调用候选的生成器或校验器。全树摘要 `verification/results/d2c_clean_5a115050_clean_tree_sha256.txt`。候选内无 `D2B_VALIDATION/`、日志、缓存或额外交付；证据与整改材料留在候选之外。
- **旧归档锚定**：只读重算旧 `build/d2_release_candidate_4a977ced` 的原载荷151件，逐件等于验证侧 D2b 独立保存的基准，漂移0。旧 `release_payload.sha256` SHA256 `368ccf4069f270d7197c76ea075ac5892202a0f2f7d3784df4e9008354e49966`；旧 `release_payload.json` SHA256 `f6457e8ec63d1dc491c61873cc04ab678092552533566c8f91b4ed9aee25e421`，与新清单声明的来源哈希一致。故下面的 delta 不是拿设计自述或漂移后的归档作基准。
- **真实增量**：151 件中 **149 件逐字节相同**，共 2,033,718 B；实际变化只有2件，净增 8,081 B，未发现第三个改动。`D2B_CANDIDATE_REPORT.md` 25,891 B SHA256 `95cae72d6a0caf310e955aca34b4095fc6892bad7fe865238d44cb8646f63fb4`；`examples/d1_c_demo/README.md` 12,616 B SHA256 `987b0b25ef355bb9ac70ce68ecfb6d948268e8bfd48d7105bea20f856836f61f`。RTL 16、TB、脚本/可执行、期望数据与汇总清单均字节不变。自写 `actual_docs_changes.diff`（322行）与设计 diff 标签略异，结论不受影响。
- **UART 口径逐行审查**：实读两份新文档及真实差异。README 第178行 “All 16 data bits across the two frames were exactly T clocks wide.” 位于 “In that slice only” 限定清单内，非一般保证；报告也只陈述 v3.16 的两帧/配置/固定流切片，D1 1920/1912 标为固定流观测，明确不外推第三帧、任意流量、长期稳定性或板级。`sim/tb_xianli32_uart16550.sv:189` 命中是 TB 自己的 RX bit-bang 激励（每 bit 在协商沿驱动并保持），不是 DUT TX 的时延承诺。未在两份改动文档发现其余过宽肯定句。
- **残余1（旧注释，非 RTL 红）**：字节未变的冻结脚本 `examples/d1_c_demo/scripts/verify_uart.py:101` 仍写 `# 1909+delta in 1910..1921 clocks; all subsequent frames are 1920.`，单看注释无限定。实际执行代码97–105行只检查固定 D1 记录的长度413及后续间隔；新 README191–198行、报告193–200行已把它限在固定流量基线并否认通用保证。因此不构成功能/RTL 失败，也不是新文档重新写过宽保证；但若发布标准是“整棵树任何位置都不容许旧宽口径句”，则字面未完全满足，需 root 裁定是否对冻结可执行件作祖父例外。验证侧未改脚本或 D1 原始证据。
- **残余2与脱敏范围**：全151件原始字节扫描无 `linbufan`/`Users`/`AppData` 等个人目录标记；两份改动文档无实际盘符/个人路径，只有 `<WORK_ROOT>`、`<ZIG>`、`<VERILATOR_ROOT>` 等占位及明确在包外的历史归档标签。147文本识别中盘符命中107次/39文件，均 canonical 脚本/工具的 MSYS2 Verilator/NASM/Python、Strawberry NASM、Windows Program Files NASM fallback 默认路径；无两改动文档或6个 D1 示例脚本命中。因此不是零绝对路径或跨机便携承诺，设计报告已声明本机工具默认依赖。另有 `examples/d1_c_demo/bin/demo.elf`（20,968 B，SHA256 `f4c76179e2bad2362a1ef35875fc0767a6a89c5f6e6ad54807eb5c25dc887173`）在冻结的非分配 DWARF `.debug_info/.debug_line/.debug_str` 中保留旧工作区/cache 路径字符串，`demo.bin` 与加载的 `SHF_ALLOC` 节不含它，`demo.bin` SHA256 仍 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`。报告/README已注明 ELF 调试节及重建差异，其“说明文档零个人标记”的声明与实测一致；但整个载荷并非零历史路径，属于披露的非运行时残余，同样交 root 决定接受/豁免。
- **未重跑及复用依据**：本轮无 RTL 仿真，不把设计自报 S4a5 697/0 或旧全量38 PASS+2历史红当作独立数字。复用（1）**D1 既有独立 30 PASS/0 FAIL**：D2b 轮验证侧在隔离区用候选同字节16 RTL+3源独立重建，Zig新编 guest、Verilator新编独立 TB，两次顶层引脚解码实跑；本轮 D1 14个示例文件逐字节同，故该结论仍对应同一载荷。（2）**S4a5 既有独立 605 PASS/0 FAIL**：对应 RTL 聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`；本轮候选 RTL16件及其清单逐字节同，未重新跑605项也不提升为D2c新跑计数。旧独立日志/摘要之哈希写入本轮 summary 与 evidence manifest，冻结原件不动。
- **本轮存证**：`verification/results/d2c_clean_5a115050_independent_summary.json`（SHA256 `82520c06f9807ac9e08ff226060312002aa6795fc57da79431577764ff39438c`）、`_independent_check.log`（`2d81ccf45cd29489341d398d7cec8181e1340b9c5294ff37f106f33ce3807961`）、`_independent_evidence_manifest.json`（`0ec36b004d146b8a60876d5fde001d534b98a1110622c137b3862a0c7fe58a5d`）；同前缀保存树哈希、增量审计、旧证据盘点、ELF节证据、自写diff及原始日志。方法脚本在 `verification/prep/d2c_review/` 并纳入证据清单。D2c 结论只覆盖静态、文档、路径卫生与旧证据对账，不外推到真实 Linux、FPGA 或未测功能。

### 0.13q v3.17 D2b 隔离发布候选 `d2_release_candidate_4a977ced` 独立只读复核：载荷151件全哈希符合、133/136 canonical逐字节同、3脚本仅改输出根；D1 本轮重编＋两次顶层引脚探针30/30；S4a5沿用同RTL既有605/0独立证据。功能完整性通过，但文档口径/路径卫生有条件，尚待 root 裁定

> **root 裁定备注（2026-12-19 15:11 +08:00，仅追加于验证文档，不改候选/证据）**：root 已收独立复核正式记录，认定 **D2b 原候选功能与静态载荷完整性成立，但发布文档存在超范围保证及路径卫生未清，原候选不算最终可发布**。原 `build/d2_release_candidate_4a977ced` 保持只读；已要求设计负责人仅从原发布载荷白名单复制出全新干净候选（不含 `D2B_VALIDATION`、日志、缓存），只修候选新增说明文档的 UART 保证口径并脱敏个人绝对路径，可执行脚本、RTL、TB 字节不动，并提交新候选相对路径/大小/SHA256 清单与整改报告。验证侧待新候选到达后做增量独立复核，再报建议由 root 裁定提升；本节 D1 30/30 与 S4a5 复用范围不因文档整改而扩写。

> **验证侧结论（2026-12-19，不是 root 阶段验收，也不授权提升或发布）**：独立复核 **PASS，范围仅限隔离候选的发布载荷静态完整性、D1 示例的本轮重编与顶层引脚功能，以及既有已签 S4a5 独立证据对同一 RTL 的复用**。候选的 RTL/SoC/TB 无新增改动；D1 本轮实际独立跑通；未发现候选执行脚本篡改 RTL/测试期望。**但以下两项发布前文档/卫生整改应明确，不计作 RTL 红**：一是候选新增 `examples/d1_c_demo/README.md` 与 `D2B_CANDIDATE_REPORT.md` 将 UART 后续位格/帧间隔写得比 v3.16 证据更宽；二是载荷内说明文档夹带作者本机/用户目录绝对路径，且 canonical 脚本仍依赖本机工具链默认绝对路径。建议 root 将其作为发布说明整改项裁定是否放行阶段验收；本记录不预写 root 接受，不改候选/快照/既有证据。

- **独立对象与只读边界**：候选 `build/d2_release_candidate_4a977ced`，canonical 基线 `snapshots/xianli32_s4a5_callret_4a977ced3acb`。验证侧仅用自写 `verification/prep/d2b_review/audit_d2b.py`、`run_d2b_d1.py`、`check_d2b_d1.py`、`finalize_d2b.py` 读取/重建；不 source、不导入、不执行候选任何脚本、校验器、authoring 工具或预编译可执行文件，不调用本地 Qwen。候选 NTFS 权限位并非物理只读（332 文件中有写位），验证侧按只读策略零写入，并把该事实写为观测项而非“已由 ACL 强制只读”。
- **发布载荷与整目录必须分开**：独立重算 `D2B_VALIDATION/release_payload.sha256` SHA256 `368ccf4069f270d7197c76ea075ac5892202a0f2f7d3784df4e9008354e49966`；严格格式151行、0坏行/0重名/0缺件，151文件共2,064,144 B逐件SHA256与大小全匹配。整候选332文件、32目录、0符号链接；非载荷181件**全部**位于 `D2B_VALIDATION/`，载荷外溢0。该证据区含 design authoring、inventory、回归日志、runs 下 obj/exe/gch/trace 等生成物，**不能把整个候选目录当干净发布物**；载荷清单内未见 `.log/.o/.obj/.gch/.exe/.pyc/__pycache__` 等临时/生成物（冻结的 `demo.bin/demo.elf` 是明示 D1 交付资产）。我方只对全树332件作哈希留档，`candidate_tree_sha256.txt` SHA256 `06e7886adf7678d6bfe48882548bf2dfff9c17d55e56d9a99218ac52ce485986`（清理自建构建缓存后仍可复算）。
- **逐文件比对与差异归因**：载荷151 = 新 `D2B_CANDIDATE_REPORT.md` 1 + `examples/d1_c_demo/` 新文件14 + canonical136。136中133与S4a5快照逐字节相同，0缺失，S4a5快照另118件旧日志/模拟等未纳入发布载荷。RTL 16件+SHA256SUMS逐件全等，RTL聚合仍 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`、core `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`。仅3件不同且已逐行核对：`run_s4a3_ring3_preempt.ps1`、`run_s4a4_if0_enable.ps1` 各把 `$outroot` 从父目录改回候选根；`run_s4a5_callret.ps1` 把旧工作区绝对 `$root/$outroot` 改为 `Split-Path -Parent $PSScriptRoot` 与 `$root`，两行注释同步。三处只动输出根/注释，未改 RTL、TB、断言、期望、阈值或测试选择。原始差异与逐行命中保存在 `verification/prep/d2b_review/static_audit.json`；实跑日志 `verification/results/d2b_candidate_static_audit.log`，退出码0。
- **路径/旧标记扫描的如实口径**：载荷文本149件扫描，另2件为 `demo.bin/demo.elf`。执行代码未命中旧工作区/旧 agent 根；命中分三类：① `D2B_CANDIDATE_REPORT.md` 与示例 README 的本机绝对路径示例/出处（含作者目录、`C:\Tools`、Zig 用户目录等；报告示例明确“按本机实际、示例位置”）；② canonical `scripts/*.ps1`、`_env_tools.ps1`、`tools_s4a4/a5/build_image.py` 的已安装工具链默认绝对位置（Verilator/MSYS、Strawberry NASM/g++、Python 等）；③ 报告/注释中相对 `c190_*` 历史生成目录名或对证据区的说明，不是外部依赖。候选示例6脚本为参数化/相对定位（静态阅读）；候选自报“白名单工具路径之外0命中”只在其白名单口径成立，**不等于发布包全树无本机/用户绝对路径**。本机成功不等同跨机器可移植，验证侧未在第二台干净机执行这些脚本。
- **D1 本轮独立重建（新证据，非复跑设计脚本）**：自写 `run_d2b_d1.py` 只把候选16 RTL+3冻结D1源复制到 `verification/prep/d2b_review/d1_probe/isolated`，复用我方上轮独立写成的 `tb_d1_independent`，Zig 直接编译/链接/objcopy guest，并全新 `Verilator --binary --timing --top-module tb_d1_independent --build-jobs 2`。一轮验证侧环境错误（验证侧给 PATH 加了 MSYS 导致混链 ucrt g++16 与旧 libstdc++，`undefined reference ...std::__cxx11::basic_string`）已归因验证环境，去掉前缀并固定 `CXX` Strawberry GCC 13.2 后全新构建成功；不记 DUT 红。实际耗时 guest四步各约0.06 s、Verilator 18.93 s、仿真两次3.48/3.41 s。重建平铺 `demo.bin` 3140 B SHA256 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5` 与载荷冻结bin逐字节同。我方重建 ELF 21,056 B SHA256 `ffd7b5d02bf13883f02cccaebd1a5142ed0fe20606210f9f4d825ad911379eb2`，与候选原ELF/设计另路径重建整文件哈希不同；独立解析 ELF32全部 `SHF_ALLOC` 节名称/类型/标志/地址/大小/字节相同、无缺节，非分配合照仅 `.debug_info`（3642→3670）、`.debug_line`（2061→2098）、`.debug_str`（669→694）不同，其余符号/字符串表同。因此**整ELF哈希不是跨目录指纹，平铺bin与所有分配节/行为才是可复现身份**；候选 README 对调试节差异解释与实测吻合。
- **D1 探针结果**：自写 checker `check_d2b_d1.py` 本轮 `SUMMARY pass=30 fail=0 total=30`；两次 run 均 rc0，独立从顶层 UART TX引脚解8N1得413字节/23行 ASCII，SHA256 `80e2afbca7a028c63171541aa33e01af1290545683bc7a723791e544aeb4d178`，与载荷冻结expected逐字节同，含 `CHECKSUM=095C788E`、`XIANLI32 C DEMO PASS`；412个RX采样间隔全1920 cycles（这只是该固定D1流量实测，不是所有流量保证），`frame_err=0`、RX索引连续；FINAL `complete=1 cyc=1541708 rx=413 expected=413 frame_err=0 halted=1 sleeping=0 wakeable=1 exc=0 hlt=1 iret=0`，退休trace 87,710行。两次 retires/pin样本/RX时序canonical哈希与冻结expected一致（仅日志footer时间不同，不作canonical）。该结果只验证D1已定义功能切片，不升级为冷启动/Linux/FPGA。
- **S4a5复用范围与设计自报区分**：既有已签独立证据 `verification/results/s4a5_4a977ced_independent_check.log` 仍为 `SUMMARY s4a5_independent pass=605 fail=0`（SHA256 `bb086638b3567a1962f600bfd876de6d3d1cbfa465c4d87998ba334b43a6388f`）；我方 `finalize_d2b.py` 重核其 manifest列出的18/18证据日志SHA256/大小和6/6独立源哈希全匹配。因候选全部16 RTL与已签S4a5逐字节相同且本轮D1实跑绑定候选RTL，旧S4a5 605条独立覆盖可援引；**本轮没有重新独立实跑605条，也没有独立复核设计全部40脚本**。设计 `D2B_VALIDATION/logs/candidate_s4a5_directed.stdout.log` 自报 `PHASE1_BASE_CHECKS_DONE pass=697 fail=0`、`S4A5_CHECKS_DONE pass=697 fail=0 rx_bytes=845`、`RESULT PASS`；697是设计自己的检查器计数，不能与独立605混写或称为验证侧本轮结果。设计 `regression_summary.json` 自报40脚本38 PASS+2已知历史红 `run_batch4b_s2_selftest.ps1`、`run_s2v2_cpu_directed.ps1`，outer exit1且all_results_match_expected=true；验证侧只核其声明raw stdout SHA与摘要一致并阅读原始设计日志，**未重跑40脚本，不把设计日志当独立通过**；任何“候选旧全量全绿”均错误。
- **D2b 文档边界问题（非 RTL 红，不预写放行）**：候选 `examples/d1_c_demo/README.md:157-164` 写“delta=1..12…1910..1921；Every later frame is steady 1920 clocks…its steady-state span exactly411x1920”，`D2B_CANDIDATE_REPORT.md:191-194` 写“后续每帧严格1920”。这与本文件0.13p一致的部分是自由运行tick、两帧/固定baseline流量的实测及校验器对后411个gap的判定；**超出证据的是把该固定流量观察推广为后续每帧稳态规律**。D1 412个gap全1920是真实已测，但严格时序独立证据只在限定的8N1/本组DLL DLM/FIFO两帧相位试验6760条及D1固定流，不能签第三帧、任意流量、任意对端/频偏或板级稳态保证。应把两处改为“已验证的D1固定baseline流/所测片段中后续间隔为1920；一般后续帧不在保证范围，严格位格边界见v3.16”。报告示例还含作者本机绝对 Zig/工作区路径与 user 名：若发布审计要求载荷说明零本机路径，应脱敏成占位/命令参数；此属文档卫生整改，不能写成候选无任何绝对路径。
- **D2a 文档收口意见（仅验证侧阅读结论）**：主树 `docs/release_baseline.md` 第3/31/39/40/55-57行、`docs/d1_c_smoke_contract.md` 第3/9行，以及 `docs/architecture.md`、`docs/microarchitecture.md`、`docs/milestones.md`、`docs/isa_gap_audit.md`、`docs/demo_v0_1_gap_inventory.md` 顶部现状已引用v3.16两帧精确边界，并保留“D2a文档统一完成、等待root整体裁定、主树RTL未提升、未正式发布；D2b隔离候选未验收未提升”。主树D2a精确口径可视为收口；候选新增README/report的两处过宽不属D2a主树正文修订，不应回溯成主树旧错。root整体裁定、D2b提升、commit/push/tag仍由root/user决定，验证侧未改主树RTL。
- **证据索引**：正式结果均在 `verification/results/`：`d2b_candidate_static_audit.log`（静态审计退出0）、`d2b_independent_d1.json`、`d2b_independent_d1.log`、`d2b_independent_summary.json`、`d2b_independent_evidence_manifest.json`（列我方结果/脚本/原始两次D1运行日志的SHA256/字节）；原始仿真日志在 `verification/prep/d2b_review/d1_probe/runs/uart_run1.log`、`uart_run2.log`。我方自建约529 MB的临时编译缓存已清理，不清理冻结/候选/旧签证据，也不以设计自测日志替代独立原始数据。

### 0.13p v3.16 D1 UART TX 自由运行 baud tick 有界独立时序审查：实跑 6760 条相位试验解析 0 anomalies；测得首帧 start 可短 0..D-1 基础时钟，理想名义中心参考接收无越界，但属真实位格偏差/裕量风险，建议按发布口径另开修复切片，未改 RTL

- **范围与结论**：针对 D1 顶层观察到的首间隔 1912/1920 差异，root/设计负责人要求不先改 RTL、做有边界的独立 UART 时序审查。验证侧另写隔离单元 TB/runner/analyzer，位于 `verification/prep/d1_c_smoke/official_candidate/independent_probe/uart_timing_audit/`；详细报告、方法、边界表和哈希见该目录 `REPORT.md`。只从公共寄存器总线写隔离的已签 S4a5 `xianli32_uart16550.sv`（SHA256 `09f3fe24324c59b2102e0d49307ab81e1e4458733e587244a8faa706595761f1`），读顶层 `txd_o` 边沿；无 force/层次注值，未改 RTL/冻结包/候选脚本，未用本地模型。结论仅限 8N1、DLL/DLM 本组配置、FIFO 预填两字节连续发送的测量，不是完整 16550 实时或板级验收；D1 的 root 功能阶段接受及不签严格 UART 周期的边界保持，见 0.13o。
- **直接测量**：令有效位周期 `T=16*D` 个基础时钟（DLL/DLM=0 时有效 D=65536，T=1,048,576，不是零延时）。两帧 `0x55` 的 20 个真实引脚边沿中，所有 16 个数据位宽均精确为 T；但第一帧 start 低宽 `w0=T-r`，`r∈[0,D-1]`，即 `[15D+1,16D]`。`dense96` 对 D=1..96 每个 D 全扫 D 个相位，每个都实测到 r 的完整集合各一次（D=1 仅 r=0）；D=65,68,96 另在大分频端点模式复现。`large` 对 D=65,68,96,127,128,255,256,1000,4095,4096,65535 及 0(有效65536)各测两相位端点，都达到 r=0 与 r=D-1（D=0 时65535）。故相对标称 T，首帧 start 最坏短 `(D-1)/(16D)<1/16=6.25%` 位宽；最大绝对值 D=65535 为65534 clocks，D=12为11 clocks，D=1无缩短。超过两字节的稳态、其余未测大 D 的中间相位及 RXD 不在结论内。
- **排队第二帧边界**：预填两字节使第一帧 stop 高（到第二帧 start 下降）为 `T+1`；第二帧 start 低宽 D>=2 为 `T-1`，D=1 为 T；第二帧数据位仍逐个精确 T。首帧 start 下降到第二帧 start 下降为 `10T-r+1`：D>=2 在 `[159D+2,160D+1]`，D=1为161；相对标称 `160D` 为 `1-r` clocks（最长+1、D>=2最坏-(D-2)）。只观察了两帧，不外推第三帧、每字节稳态周期或所有 FIFO/轮询流量；D1 C smoke 原始固定流量观察1920/1912不被改写，但“每个 FIFO 连续字节位格都严格 16D”或“每字节恒1920”不能作一般保证。
- **采样/误码判断**：验证侧参考模型在每个 start 下降沿锁相，按名义位格中心 `(16k+8)D` clocks 对真实引脚波形取20位。6760条全部取到正确0x55电平，0越界、0零裕量。第一帧最坏采点距最近翻转 `8D-r >= 7D+1` clocks；第二帧最坏 `8D-1`（D>=2；D=1为8）。D=12第一帧最坏裕量85/192=44.27%、第二帧95/192=49.48%；D=65535第一帧约43.75%。因此在同频理想参考接收机下，起始位变短只把首帧后续边沿/采点推晚 r，中心仍有>7/16位宽，不造成该模型的数据误码或整帧越界；但这是引脚波形加名义采样计算，不是接收机 RTL/板级实测，不保证任意容差/过采样/有噪声的对端零误码。真实风险是首帧后沿采样裕量从约50%缩到最低约43.75%，消耗最高近1/16位宽的接收容差预算；若要求严格 16550 位格、低容差链路或“start 完整16D”的契约，应另开修复切片使 start 对齐/保持整位宽，由 root/设计据目标波特率与接收端预算决定，不在冻结件上直接改。
- **证据与回归**：`small` D=1..64 共2080条为一致性重跑；`dense96` D=1..96 共4656条；`large` 24条；总6760条。每条检查20边沿、电平序列、数据位宽、start范围/stop gap/第二 start、参考采样及理论裕量，`ANALYSIS_RESULT PASS rows=6760`。Verilator 5.054 单线程，冻结时已清理自建临时 build/缓存；未安装大工具、未长跑。正式副本 `verification/results/uart_timing_d1_independent_{analysis.log,analysis.json,raw_small.log,raw_dense96.log,raw_large.log,manifest.json}`；manifest SHA256 `e79494c115bc2afeb5274732d70b00c3619e6efcb7e49b9ecae20fcac4870452`，analysis.log SHA256 `da2659a5a6fff17f5dbc3496c9ce4e34e0d0e64de74ac9cb2bbaf97345369d16`，dense96 raw SHA256 `b387830f6364f8b1256dd661a17272a9aebcd63a2b862e5de902d77f0dca8e81`。早期 `--MODE` 误用、重复延迟相位、trial_id 标签和一次残留自建编译进程均已纠正/清理，未以作废初跑作证据；未对冻结 RTL 作回归之外修改。

### 0.13o v3.15 D1 freestanding C smoke `xianli32_d1_c_smoke_ac405a9c`：独立重编、独立模型、自写顶层探针终检 123 PASS / 0 FAIL（验证侧通过；root 已于 2026-12-19 14:30:16 阶段接受该功能切片，见下方备注；D2a 仅同步状态措辞，不改证据）

> **root 阶段裁定备注（2026-12-19 14:30:16 +08:00）**：root 依据验证侧独立重编、自写 TB、独立手算模型、123 项断言、顶层真实 413 字节 UART 与协议负控，正式裁定**接受 D1 为功能阶段通过，仅限该 freestanding C smoke 功能切片**。不签严格恒定字节周期/实时保证。验证侧透明报告的 mutant 首间隔 1912 cycles 保留，root 另要求做有边界的独立 UART 时序审查；是否开修复切片由审查与 root 裁定，不预先改已签 RTL。此备注只写验证文档，不改冻结包、RTL 或证据。

> **结论（验证侧正式记录，2026-12-19；不是 root 阶段验收备注）**：验证侧自主完成 D1 只读盘点、源/RTL 隔离、独立重编、手算参考模型、自写顶层 SoC 探针与 checker，最终 `python -B check_d1_independent.py` 实跑 **`SUMMARY d1_independent pass=123 fail=0 total=123`**。结论：**接受本次独立重编的基线 freestanding C smoke 在真实顶层 TXD 输出 413 字节、正常终止、结果与独立模型一致；未发现该实跑向量可复现的 RTL 功能失败。** 设计自报、设计探针/日志与历史全量均未计作独立证据；D1 相对已签 S4a5 RTL 16 文件逐字节不变，本结论只签这组真实 C 程序冒烟与证据链，不签完整 ISA、C 编译器通用性、用户态/异常/分页、实时 UART 位/帧时延或 Linux/FPGA，root 已于 2026-12-19 14:30:16 接受为功能阶段通过, 仅限该冒烟切片, 不签严格 UART 周期, 见第 0.13o 节开头阶段裁定备注。

- **只读盘点与隔离**：设计原件在 `build/c190_demo_c_smoke_cloud`，验证侧只读清点 3866 文件、12857530059 B，不执行候选包任何脚本，不以设计 `D1_C_DEMO_REPORT.md`（SHA256 `d60b1121…d16ec3`）作 oracle。独立重算源哈希 `src/demo.c ee008b37…fed38241`、`src/boot.S b8abd4b4…ab0501c`、`src/link.ld 2a4139f0…e84a7d73`；冻结 `demo.bin ac405a9c…f9439c5`、`demo.elf f4c76179…c887173`。已签基线 `snapshots/xianli32_s4a5_callret_4a977ced3acb/rtl/SHA256SUMS.txt` 重算 `4a977ced…a9fca9c`，16 个权威 RTL 逐条对账通过且候选 `proj/rtl` 与基线逐字节相等（core `f26d18f7…2976501`）。仅复制 16 个基线 RTL 和三项源码输入到验证侧 `isolated/`；未导入或执行候选脚本、预编产物。
- **独立构建与参考模型**：`audit/independent_guest_build.py` 用本机已有 Zig 0.17.1，自行调用 `cc -target x86-freestanding-none -march=i386 -O2 -ffreestanding -nostdlib -no-pie -static` 重编基线与验证侧自选 mutant；不调用设计 runner。重编基线的平铺加载 bin 与冻结件逐字节相等（3140 B），ELF 仅 `.debug_info/.debug_line/.debug_str` 调试元数据不同；独立 mutant 仅将 `g_seed` 常量 `0x12345678→0x12345679`，重编 bin 恰与候选自带 mutant bin 相同（SHA256 `5a0ebbb4…2789adc9`），仅偏移 `0xbc8` 一字节不同。独立手写内存/寄存器语义模型从同一二进制计算两套预期，不执行 x86 代码冒充硬件。
- **自写探针与重复控制**：复用并仅重编验证侧 `verification/prep/d1_c_smoke/official_candidate/independent_probe/{tb_d1_independent.sv,run_d1_independent.py,check_d1_independent.py}`，顶层 pin 输入无 force/层次激励，独立采顶层 TXD 8N1、退休 TRC/TRK、IRQ/异常事件及终态。真实两遍基线（独立模拟）与两遍 mutant（一次自编 exe 原始运行，一次同 exe/现有自编 hex 直接复跑，无重编）全部 413 B、`complete=1/frame_err=0/halted=1/sleeping=0/wakeable=1/exceptions=0/iret=0`，唯一 HLT 是 final。基线两遍 canonical 相同，mutant 两遍 canonical 相同；协议负控故意把期望长度改为 412 B，真实收到 413 B 时不报 complete。该负控只证 checker 长度门有效，不是 RTL 负控。
- **功能结果与独立预期相符**：基线 checksum `0x095C788E`、ASCII SHA256 `80e2afbc…d4d178`；mutant checksum `0xFF364494`、ASCII SHA256 `5e453f82…6cecbf9`。两者总退休数基线 87710、mutant 87910，分别 = 内核真实退休 87693/87893 + 复位早期 stub 16 + 实模式→保护模式过渡记录 1。过渡记录报告新 CS 而旧 EIP，复位 stub 与 REP 内部迭代均按真实 trace 语义单独归类，未混算成独立 C 指令；独立模型、UART 文本/总校验和与 trace 结果相互印证。
- **覆盖证据**：独立 objdump+清单为 965 条静态 C/内核指令、2481 B；实际退休命中 954 条（98.86%）、2461 B（99.194%），未命中 11 条 EIP 如 JSON 所列，是 padding/未走路径。14/14 函数入口命中（含 `0x947` 经函数表间接到五个 `op_*`），12/12 静态直接 CALL 边命中；观察到全部 59/59 静态条件分支，其中 50 个两方向均执行。REP STOSB 100 次迭代逐条核对，长指令 8 字节截断 trace 与静态真实长度/前缀核对。以上是 guest 静态指令/字节覆盖，不是 RTL 行、分支、翻转或时序覆盖。
- **UART 时序相位观察（透明报告，不掩饰也不夸大）**：基线两遍均为 412 个顶层 RX 间隔恰 1920 cycles；mutant 两遍均首个间隔 1912 cycles、随后 411 个为 1920 cycles，两套均 413 B 正确、无 framing 错且重复确定。独立阅读隔离 RTL 后的**归因假设**：TX 空闲启动起始位不等自由运行波特 tick，后续每 bit 沿 tick 推进，故首 bit 相位可短数拍；未改 RTL、未独立穷尽 PIT 相位/UART 波特率扫描，不能把假设当完整独立证明。checker 以观测历史作 sanity，不宣称每字节间隔恒 1920；此真实相位差交设计负责人/root 判定是否另开修复或时序审查，不等同于数据/帧错误。
- **设计负责人只读复核（2026-12-19 14:29 左右书面回报，非验证侧独立证据）**：设计负责人对照同一隔离 RTL 后确认 `xianli32_uart16550.sv:110-125` 的 tick 来自复位后自由运行分频器，不受 TX 启动影响；`:178-186` 的 `TX_IDLE` 见 `tx_count!=0` 在任意时钟沿拉低 start 并清 `tx_tick_cnt`，未锁相；`:190-203` 的 `TX_ACTIVE` 第 16 个 tick 才送第一数据位。故 start 有效边沿至第一数据位边沿最多可短约一个分频 tick（此处 12 clocks），后续位以整 16*div 推进；baseline 首启动恰对齐而 mutant 相位不同，与双方日志吻合。设计侧工程判断：该相位差小于 1 bit 的 1/16（8 cycles，对比半 bit 960 cycles），不造成此处 framing/内容错误，属已知 RTL TX 时序近似/设计限制，不是 D1 数据错误或新 P0；不建议临时改已签 S4a5 RTL。root 已另要求验证侧做有边界独立时序审查；该工程判断本身不是完整协议安全证明。D2a 状态同步：root 后续已接受该启动相位近似为已知低优先技术债, 不做严格恒定 bit/byte 周期实时保证, 不为此单开 S4a6 阻塞主线; 若用户明确要求严格时序或后续真实 Linux 驱动暴露问题再另立隔离修复候选并全套复验. 见 [release_baseline.md](release_baseline.md) 第 6 节.
- **自纠、证据与限制**：验证侧独立模型和 checker 的早期误红均对账后修正：静态 objdump 续行伪地址曾使 965 误算 970；PIC 初始化占位时刻改用受预测 tick 夹住的观测；过渡/复位/REP 的 EIP 语义、退休与可见 store 的当拍差、长指令截断、UART 观测间距均已按原始证据修正。最终无已知未解的独立功能失败；不存在设计脚本被计作验证证据。正式证据 `verification/results/d1_c_smoke_ac405a9c_independent_check.log`（SHA256 `c9e406b4…cd67dc`）、`.json`（`26447446…4978`）、`…_evidence_manifest.json`（21 条，`3887d661…62450a`）；原始模拟日志 `results/d1_c_smoke_ac405a9c_independent_{build,baseline_run1,baseline_run2,mutant_run1,mutant_run2,baseline_variant_lax_check}.log`，探针复现/自纠/归因详见探针 `README.md`。**未覆盖**：其它编译器/优化级别/源码、其它 bootstrap 或链接布局，异常/中断/Ring3/分页/存储等待/缓存/自修改代码，UART/PIT 任意配置或背靠背、完整 UART 电气/协议标准、RTL 全面验证、Linux/FPGA；本结论不表示新增 RTL 功能。冻结件、设计源码/日志/脚本未改，仅更新验证侧文档与新增验证侧资产/证据。

### 0.13n v3.14 S4a5 只读候选 `xianli32_s4a5_callret_4a977ced3acb`：独立自写顶层探针 605 PASS / 0 FAIL，root 已阶段验收

> **root 阶段验收备注（2026-12-19 13:28:34 +08:00，仅追加于验证侧文档，冻结包、RTL、设计测试、独立原始日志、run manifest 与 evidence manifest 均不改）**：root 已亲读独立 checker 日志与 evidence manifest 摘要，并现场重算校验：独立 `check.log` SHA256 `bb086638b3567a1962f600bfd876de6d3d1cbfa465c4d87998ba334b43a6388f`，evidence manifest SHA256 `f55aabe3980e8bd496084e2140359f5f2bf495d54cc04a3ae82f224283d47135`，候选 `S4A5_MANIFEST.json` SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`，与验证侧报告一致；独立 checker 末行 `SUMMARY s4a5_independent pass=605 fail=0`。root 正式裁定：**接受只读候选 `xianli32_s4a5_callret_4a977ced3acb` 为 S4a5 阶段增量「o32 保护模式平坦形态下所列 CALL/RET 族的真实外部 PIT→8259→CPU 中断交付、内部命中与两例边界、两项负控」阶段验收。** 本次相对已验收 S4a4 为零 RTL 改动；新增独立证据支持既有 RTL 在所列十二正例与两负控中的行为，不表示新增 RTL 功能，也不代表完整 S4a5、完整 CALL/RET、所有特权级或边界、REP/缺页边界、嵌套/异常/spurious IRQ 已验收。设计自报与历史基线红均未计入独立证据；legacy 返回契约沿既有范围，不外推通用 x86 黄金、Linux 或 FPGA。冻结包、RTL 与全部原始证据保持不变。

- **结论与边界**：验证侧对只读候选 `snapshots/xianli32_s4a5_callret_4a977ced3acb` 独立实跑 **605 PASS / 0 FAIL，`SUMMARY s4a5_independent pass=605 fail=0`**。未发现本组自写向量可复现的新 RTL 失败；root 已据此作出上方阶段验收备注。覆盖仅限下表的 CALL/RET 真实中断、内部命中与两例边界、两类负控；不证明完整 S4a5、完整 CALL/RET 语义、所有特权级/边界或通用流水线原子性。
- **只读完整性、零 RTL 差分、隔离编译**：未运行候选包任何脚本，未使用其 TB/ASM/runner 结果；设计自报 697/0、旧全量 38 通过+2 已知历史红均不计独立证据。验证侧只读检查实测 **254 文件及目录均只读**，相对 accepted S4a4 `xianli32_s4a4_sti_4a977ced3acb`（235 文件）新增 19、删除 0、公共文件变更 37（`logs/`、设计 runner 等非 RTL），**RTL 变更 0**。重算 `S4A5_MANIFEST.json` SHA256 `90a6f42a7d72693c110bfdbbf705373592fa62d10a65ce044cfce3299b7306a4`、`S4A5_NEW_FILES_SHA256.txt` SHA256 `4ac73aaae57c7d650aaf2fde98e038b05e9091f57d2bb4185369ef13879d52c2`；RTL 聚合/`rtl/SHA256SUMS.txt` `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`，16 项逐文件与 S4a4 清单一致，core `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`，51 新文件哈希/大小一致。`audit_bundle.py` **17 PASS / 0 FAIL**；仅将 16 RTL 复制至验证侧 `isolated_rtl/` 并核对后，用自写 TB 隔离编译（GCC 13、`--build-jobs 2`），不调用本地 Qwen。证据 `verification/results/s4a5_4a977ced_independent_bundle_audit.log`。
- **独立资产**：`verification/prep/batch4b/s4a5/official_candidate/independent_probe/{s4a5_guest.asm,tb_s4a5_independent.sv,run_s4a5.py,check_s4a5_independent.py,audit_bundle.py,README.md}`。guest/GDT/IDT/TSS/8259/8254/16550/handler 全自写；TB 仅顶层端口，无 force、无层次激励，顶层 8N1 TX 字节与真实退休 `TR3/TRK` 交叉。已验证 obj/trials 临时构建已清理，仅保留源码与隔离 RTL。复现命令：在本目录 `VERILATOR_ROOT=C:\msys64\ucrt64\share\verilator`，`python -B .\run_s4a5.py all`、`python -B .\audit_bundle.py`、`python -B .\check_s4a5_independent.py`（重跑 `all` 会覆盖结果；只复查应直接用现有日志跑 checker）。
- **十二正例**：真实 PIT0→8259 IRQ0，自算 rising=`18081+4*count`、PICINT 下一拍；每例 UART 147B、`complete=1/frame_err=0/halted=1`、一次真实 IRQ 入口与单次 HLT 提交。每例 handler 实际提交端口 20 写序列 `[0x0b,0x0a,0x20,0x0b,0x0a]`：已提交 EOI 前读 ISR/IRR，真实 EOI `OUT 0x20,AL=0x20`（IF=0），之后 post 读；PIC pre `ISR=01/IRR=00`、post `00/00`。首例 E8 count `0x84`：PITOUT0 边沿 9、PICINT 18610、IACK 18623、真实 handler PUSHAD 退休 18797、EOI 提交 19187、IRETD 51031。**十二例逐一满足 `IACK < 真实 handler 入口 <= 已提交 EOI < 已提交 IRETD`**，与 UART F 帧、终签和提交 trace 交叉；未直接观察 PIC 内部锁存器，PIC pre/post 是 handler 经 OCW3 读取的软件快照，IRQ 接受计数是 TB 对顶层信号的采样。
- **真实 CALL/RET 向量**（内部命中=目标在 IACK 前已退休，IACK 时新 CS/ESP 已生效且以后只退休一次）：

| 用例 | PIT count | 关键实测（周期） |
|---|---:|---|
| `E8_INTERNAL_CPL3` | 0x84 | near rel16；target 退休 18621 < IACK 18623；saved CS=1b |
| `FF2_REG_INTERNAL_CPL3` | 0x84 | CALL r/m32 寄存器；18618 < 18620 |
| `FF2_MEM32_INTERNAL_CPL3` | 0x84 | CALL m32 内部；18630 < 18632 |
| `FF2_MEM32_BOUNDARY_CPL3` | 0x7c | CALL m32 边界：IRETD 52067 < target 首次退休 52102，此前无 target 执行；saved ESP=30000，target 返回前后 `[m]` 哨兵核对 |
| `9A_INTERNAL_CPL0` | 0x30 | 远 CALL 内部：18310 < 18312；saved CS=30、ESP=3eff8，saved EIP/栈三 dword 一致 |
| `9A_BOUNDARY_CPL0` | 0x20 | 远 CALL 边界：IRETD 50436 < target 首次退休 50486，saved CS=8、ESP=3f000 |
| `C3_INTERNAL_CPL3` | 0x88 | near ret 内部；18643 < 18645 |
| `C2_SMALL_INTERNAL_CPL3` | 0x88 | ret imm16 小立即数；18645 < 18647，ESP 清栈匹配 |
| `C2_LARGE_INTERNAL_CPL3` | 0x88 | ret imm16 大立即数；18645 < 18647，ESP 清栈匹配 |
| `CB_INTERNAL_CPL0` | 0x40 | far ret 内部；18356 < 18358；saved CS=8、ESP=3f000 |
| `CA_SMALL_INTERNAL_CPL0` | 0x40 | retf imm16 小立即数；18358 < 18360，ESP 清栈匹配 |
| `CA_LARGE_INTERNAL_CPL0` | 0x40 | retf imm16 大立即数；18358 < 18360，ESP 清栈匹配 |

  F 帧/strace 交叉：CPL3 saved SS=0x23、EFLAGS=0x3202；CPL0 saved CS=0x08 或远 CALL 后 0x30、EFLAGS=0x0246。CPL0 为同特权不切栈，guest 把帧中 raw ESP/SS 槽标为 `FFFFFFFF` 表示 N/A，**不是硬件输出值**；GPR/栈快照由 guest `pushad` 后读取，GPR 恢复由 IRETD 提交后的 TRK/TR3 寄存器快照核对。`CA_SMALL_INTERNAL_CPL0` 同一特权 INT80 在栈顶向下压帧，合法覆盖 `3f000` 的逻辑 ESP 哨兵，另核 guard/保留区，不把该哨兵误报为被破坏。正例使用本核既有 legacy `HLT;HLT` 返回路径，不当作公开 x86 通用中断黄金。
- **两类负控（仅观测窗）**：`NEG_PENDING_IF0_CPL0`：count `0x1e`，到期 18273、PICINT 18274、PIC 采样 ISR=00/IRR=01/INT=1，确已挂起；IF 全程 0，无 IACK、无 EOI、无 handler/异常/IRETD，到期后真实用户 `INC [progress]` 于 18376 退休（EAX/EDI/ESP 保持），UART 仅 58B Z，终签 `magic=53343501/irq=0/eoi=0/callee=0/progress=1/logicESP=3f000`。`NEG_NO_PIT_CPL3`：未编程 PIT、无 rising 仅复位边沿 9，无 PICINT，IF=1，用户真实 `INC progress` 于 18597 退休，无 IACK/EOI/异常，仅 58B Z，终签 `magic=53343501/irq=0/eoi=0/callee=1/progress=1/EDI=ca11ca11/ESP=30000`；TB 唯一 `iret` 是外圈返回用户而非 IRQ handler。二者证明已观测窗内无凭空中断，不证明后续 STI/POPF 立即交付或延迟上界。
- **验证侧自纠留痕（均非 RTL 红）**：初版 checker 对 handler 入口 EIP、tag 提交后 CS 归属、PUSHAD/mov ECX 地址、ECX=0x340、ring0 raw N/A、PENDING 的 EDI、9A 边界目标 CS、启动/int80 SS 槽和软件 EOI 序列等假设过强或笔误，逐项以原始日志/guest 源码核实修正。最终 PASS 605 条覆盖完整性、UART 解码、PIC/PIT 时序、提交与 RX 交叉、帧/GPR/返回后状态、CALL/RET 命中或边界；早期误红不销案、也不计成硬件缺陷。独立证据清单记录 18 个日志/元数据和 6 个探针源码，README 亦入清单；`check.log` SHA256 `bb086638b3567a1962f600bfd876de6d3d1cbfa465c4d87998ba334b43a6388f`，evidence manifest SHA256 `f55aabe3980e8bd496084e2140359f5f2bf495d54cc04a3ae82f224283d47135`（含其生成时间，按字节重算）。冻结包、设计测试/日志未改。
- **未覆盖/不外推**：边界仅 `FF2_MEM32` 与 `9A` 各一例，C3/C2/CB/CA 的边界及另一特权级、E8/FF2_REG 边界、不同返回组合多中断等未测；REP 边界、缺页/页保护抢占、TLB shootdown、stale EOI 对照、异常/DF/嵌套与同优先级/spurious IRQ、STI/POPF 解除挂起的延迟、通用中断时延、完整 4B/4A/Linux/FPGA 均未由本候选证明。此节只作独立验证记录并交 root 与设计；签核状态以 root 后续正式裁定为准。

### 0.13m v3.13 S4a4 候选 `xianli32_s4a4_sti_4a977ced3acb`：独立顶层 SoC 探针验证 STI IF 已为1不再续影，254 PASS / 0 FAIL，root 已阶段验收

> **root 阶段验收备注（2026-12-19 11:35:41 +08:00，仅追加于验证侧文档，冻结包、RTL、设计测试、独立原始日志、run manifest 与 evidence manifest 均不改）**：root 已亲读独立 checker 与 run_manifest 摘要，确认 G3 新旧核同一 guest/TB 的真实差分清楚：新核 saved EIP `0x217=g3_next`，该条在中断返回后才提交；旧核 saved EIP `0x21d`，`g3_next` 已在交付前执行；G1/G4 标准影子保持，NO_IF/NO_PIT 负控成立。root 正式裁定：**接受只读候选 `xianli32_s4a4_sti_4a977ced3acb` 为 S4a4 阶段增量「合法 STI 的 IF 0→1 一指令影子与 IF 已 1 不新建影子（真实 CPL3/IOPL3 + 真实 PIT）」阶段验收。** 本次修改仅 `xianli32_core.sv` 的条件修正有独立差分支持；证据仅限本包所列向量，不把旧 RTL 负控或本核 legacy 行为当公开 x86 通用黄金。legacy POPFD/IRETD 与混合场景（含 GP handler 返回）只作观测，不判 RTL 红、不作黄金；NO_IF/NO_PIT 等负控未直接读 PIC 内部，仅按顶层观测范围成立。验收不外推完整 S4a/S4b、4B、Linux 或 FPGA。冻结包、RTL 与所有原始证据保持不变。

- **状态与范围**：验证侧独立通过，root 已正式阶段验收，范围见上方 root 备注。对象只读 `snapshots/xianli32_s4a4_sti_4a977ced3acb`。自写 guest/TB/runner/checker 实跑 **254 PASS / 0 FAIL，VERDICT PASS**，未发现本组向量可复现的新 RTL 功能失败。只覆盖真实 SoC 上 IF 已1时合法 STI 不续建影子，以及 0→1 STI/MOV SS 组合、CPL3/IOPL0 STI 负控、两种保留 legacy 近似、无 IF/无时钟负控；不外推完整 S4a/S4b、4B、Linux、FPGA 或通用中断时延。
- **实算对象与差异（纠正来信两处口径）**：冻结目录实测 **235 文件全部只读**，隔离副本 235 文件逐字节相同。`S4A4_MANIFEST.json` SHA256 实测 `ca0b8a492d78444f29b72c871e7d7d796be39845287b1d81e830c52a51bf9ce0`；`S4A4_NEW_FILES_SHA256.txt` 实测 `d7974530283bc85ae9e784f12f1ef148bc7894f25eb96e7ae8a9272d2f6c6ba1`；与来信所引 `5d1cd528…`/`59c1eef7…` 不同，后两者实际是旧 S4a3 文档值；以现场实算为准，未改冻结包。manifest 名 `xianli32_s4a4_sti_4a977ced3acb`，聚合 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`=`rtl/SHA256SUMS.txt` 字节 SHA256，16 RTL 逐项及 18 新/替换项均匹配。**本候选非零 RTL 改动**：相对 accepted S4a3 仅 `rtl/xianli32_core.sv` 字节变，其他 15 RTL 逐字节相同；旧 core `20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`，新 core `f26d18f734dd4d0bfad99aaee84a8e9a34b96bbd5e5fab003906837172976501`。`audit_bundle.py` **15 PASS / 0 FAIL**，证据 `verification/results/s4a4_4a977ced3acb_independent_bundle_integrity.log`。
- **独立资产与主证据**：`verification/prep/batch4b/s4a4/official_candidate/independent_probe/{tb_s4a4_independent.sv,s4a4_guest.asm,run_s4a4.py,check_s4a4.py,audit_bundle.py,calibrate_s4a4.py,README.md}`。完全自写 Ring3 启动/门槛/TSS/8254 one-shot mode4/8259/16550；只在隔离副本编译，新/旧 RTL 分别独立 obj。TB 只顶层端口，无 force/层次激励；从顶层串口 8N1 取 `Q+count+saved_eip+saved_efl+E`、`G+entry_efl`、`Z+magic+counts+progress+A5`，再与真实退休 TRK/RX/IRET/EXC 交叉。G3 自算 count `0x164` 周期1424，真实 ring3 `MOV SS` 提交2186、`STI`提交2201；**新核** entry2377/EOI7240/E7657/IRET7815，saved EIP `0x217=g3_next`、saved EFLAGS `0x3202`，progress=1，`g3_next` 在 IRET 后退休。**同 guest bin/hex 同 TB 的旧核负控** entry2412/EOI7275/E7692/IRET7850，saved EIP `0x21d=g3_resume`，`g3_next` 已先退休，接受比新核晚一指令窗/35 clocks；两核最终 complete 均14679、traces均712。修复目标获外部差分支持，未按DUT回填期望。
- **保留正向与负控**：G1 `STI IF0→1;INC` 真实 pending 被影子挡住，entry2363/EOI7226/E7643/IRET7801，saved `0x217=g1_resume`、EFLAGS `0x3202`，INC先执行再抢占。G4 `MOV SS;STI(0→1);INC` entry2412/EOI7275/E7692/IRET7850，saved `0x21d=g4_resume`、EFLAGS `0x3202`，INC只增一次，证明两层各保护紧邻一条不叠不漏。每真实 IRQ case 仅一次 entry、一次 handler `OUT 0x20,AL=0x20` 提交（EIP `0x138`，TRK opcode `EE`/len1/EDX低16=0x20/EAX低8=0x20），EOI次数与 guest 报告交叉，EOI严格早于 E 串口字节及 IRETD **575 clocks**；未直接读 PIC 内部 ISR/IRR，只报告真实 EOI 提交与外部交付。NO_IF：真实 PIT 已启动且 unmask、EFLAGS全程IF0，2000次真实进度提交、FINAL cyc152784，UART仅最终Z 18B，irq/eoi=0、无handler/异常。NO_PIT：不写PIT且PIC mask FF、EFLAGS全程IF1，1024次进度、cyc82275、仅Z 18B、irq/eoi=0。两者最终有效签名 magic `0x53343408`/`0x53343409`，无凭空中断。
- **legacy 与 GP 口径**：LEG_POPFD 新核 entry2396/EOI7259/E7676/IRET7834，saved `0x21c=leg_resume`，POPFD后紧邻INC先提交；LEG_IRETD entry2483/EOI7346/E7763/IRET7921，saved `0x223=leg_resume`，用户IRETD提交2266后INC2307先执行。两者仅记录本核保留的 IF0→1 POPFD/IRETD 额外一条近似，不声称SDM强制，不是修复目标。GP：CPL3/IOPL0 `STI` 真 #GP 一次，`vec=0x0d err=0 has_err=1 saved_eip=0x210` @2147，无 faulting STI 提交，handler回读入口EFLAGS `0x0002`（IF0），entry4765/EOI9556/E9973/IRET10131，saved `0x217`/EFLAGS `0x0202`，progress=1、最终签名 `0x53343405`。其晚一拍交付不能单独隔离证明 faulting STI 不建影子：handler返回 `IRETD` 的保留 legacy IF上升延迟与之混淆，故只作观测，不判新RTL红/不作标准黄金。
- **证据、自纠与未覆盖**：`results/s4a4_4a977ced3acb_independent_*` 九例 raw、console、run manifest、check log、bundle integrity log、evidence manifest。check log SHA256 `d2235bc394ebacca33ec3113d1f0e4b422ce60bcd454db6be7c2d6f30f19c7c6`；run manifest SHA256 `b11e60236bbc173e39b537468f014d204ff5291ec024cbfa07c3b012e709a66b`；evidence manifest SHA256 `ad84a150e7c3c0d0f3f022c62f87763bbca8cc5250bb8c07a69aaa0f55235bb4`。checker初版误红（聚合值误作新core hash、E周期/字节混淆、inactive label/setup地址、EXC十六进制字段未转int、meta无tb_sha、GP期望过强）全由验证侧修正并留档，不计RTL红；NO_PIT校准4096步超时缩为1024后完成。未测 CALL/REP/缺页边界抢占、ring0 IF已1独立外部沿、16位POPF/IRET/VM86、NMI/其他IRQ/优先级/spurious/APIC/多核/cache、分页下抢占、真实Linux、FPGA/综合。详见独立探针 README；root 阶段验收备注见本节顶部，冻结包/原始证据不改。

### 0.13l v3.12 S4a3 候选 `xianli32_s4a3_ring3_c5b2be1466fe`：独立 Ring3 真实抢占、PIC/PIT 时序与短周期边界取证通过

> **root 阶段验收备注（2026-12-19 11:02:29 +08:00，仅追加于文档，不改冻结包、独立原始日志或 manifest）**：root 已亲读独立 `check.log`（372 PASS / 0 FAIL）、六例真实结果和手算边界。正式裁定：**接受只读 bundle `xianli32_s4a3_ring3_c5b2be1466fe` 为 S4a3 第一增量「CPL3 IF1 普通指令边界多拍 PIT/PIC 真实抢占」阶段验收；这是 RTL 零改动证据包，仅限独立已证范围。** 独立最终日志 SHA256 `d993be44d462f603740a33d5efeb09a781c0194ff0264584f777cb7f88b45837`；运行 manifest SHA256 `904d3e90c3e67cf43ddcb5260068f938cdde14b281ac197746b4b5d0ba14ff0b`。边界：PENDING 短周期揭示真实实时性边界，不判 RTL 红，也不宣称通用有界延迟；POSTEOI 仅证明 EOI 后、`IRETD` 前的新挂起保留并交付，不等于推广到所有边界；NO_IF / NO_PIT 负控成立。本裁定不把验证侧自写 guest/TB/checker 的采样或本核短周期行为当作公开 x86 通用黄金模型，不外推任意指令/重复串/缺页边界、完整 S4a/S4b、完整 4B、Ring3 页保护、完整实时性或 Linux/FPGA。冻结包、设计测试与独立原始日志不改；等待设计侧新隔离候选修复 IF 已 1 时 STI 误建影子，冻结后再独立验收。

- **裁定状态与范围**：验证侧独立通过；root 已阶段裁定接受为 S4a3 第一增量，范围见上方 root 备注。对象只读 `snapshots/xianli32_s4a3_ring3_c5b2be1466fe`，设计自测和自述仅作待核输入；未发现本次自写向量可复现的新 RTL 功能缺陷。结论仅限本次已证 Ring3 外部中断小片，不外推完整 S4a/S4b、完整 4B、缺页/页保护抢占、完整 Linux、FPGA 或通用硬实时保证。
- **完整性与零 RTL 改动**：`prep/batch4b/s4a3_ring3/official_candidate/verify_bundle.py` 实跑 **23 PASS / 0 FAIL**。冻结清单 `S4A3_MANIFEST.json` SHA256 `5d1cd528137797a653b2c3b1e1b09b993afd93846107c0bd18dcb8af6627e791`，215 文件只读；16 个 RTL 与已签 S4a2 `c5b2be1466fe` 逐字节相同，聚合 SHA256 仍 `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae`；3 个新增设计文件清单 `S4A3_NEW_FILES_SHA256.txt` SHA256 `59c1eef7…97e3894`，199 个共同文件同旧包。验证侧编译 `isolated_snapshot` 副本，冻结包、设计测试和原始设计日志不改。证据 `verification/results/s4a3_c5b2be1466fe_independent_bundle_integrity.log`。
- **独立探针资产**：`prep/batch4b/s4a3_ring3/official_candidate/independent_probe/{tb_s4a3_independent.sv,s4a3_user.asm,run_probe.py,check.py,README.md}`。自写顶层 TB 只实例化 SoC、只读顶层引脚观测 UART 串行线/pin 状态；无 design TB/asm/runner 派生、无 force、无 DUT 层次信号驱动。guest 自写保护模式门、Ring3 trampoline、真实 PIT0/8259A 配置、用户长活进度循环、软件 `INT 0x80` 退出。验证侧只在新 TB 将提交追踪扩展到全部 CPL0（用于观察 handler 内已退休 I/O），不改 RTL。最终 checker **372 PASS / 0 FAIL**；`results/s4a3_c5b2be1466fe_independent_check.log` SHA256 `d993be44d462f603740a33d5efeb09a781c0194ff0264584f777cb7f88b45837`。
- **真实进度与中断归因**：中断不仅看 UART 标记或固件自报计数器。独立 TB 对物理提交 trace 过滤 `CPL3`、`MOV [user_progress],reg` 实际退休写并记 EAX，须从 0 连续增到目标；每个 IRQ 窗口非空，相邻窗口用户进度停滞仅发生在真实 handler，返回后继续。`MAIN` PIT count `0x2000`（自算周期 `32768`）4 次抢占：entry `33773/66460/99228/132007`，四段真实用户进度末值 `[0,85,174,262]`，总退休 store 263，末次返回后余 1 次初始化 store，EAX 窗口增量 `[0,85,89,88,1]`。`MAIN5` count `0x2400`（周期 `36864`）5 次：entry `37805/74654/111514/148390/185250`，进度末值 `[29,150,270,391,512]`，总退休 513，增量 `[29,121,120,121,121,1]`。两者各帧 `EFLAGS=0x293`（CPL3、IF1）并最终 `INT 0x80` 交付有效用户签名、正常退出。归因按独立物理 timer 终端与前一用户返回判定：handler 之后的新鲜 tick 或 handler 内已挂起 tick 才可对应下一次 entry；两者均实测覆盖，不能把同一 tick 重算为多次。
- **每帧状态与 handler 入口**：自写顶层 TB 在进入 handler 时从核可见调试/提交信息独立采样 A1，返回前出口写 A2；checker 再与真实退休 I/O 交叉。MAIN/MAIN5 各帧 `entry CS=0x8/SS=0x10/EFLAGS=0x93/EIP=0x110/ESP` 内核栈、TSS 切换后的用户 saved `CS=0x1b/SS=0x23/EFLAGS=0x293/ESP=0x30000`；保存 GPR 为用户真实值，handler 压栈前 original EAX 与当前真实用户进度相符，其余 GPR 保持哨兵。中断帧非空、handler 确实执行，`IRETD` 回用户后原循环继续。PENDING/POSTEOI 帧数值见原始事件日志，使用同一契约。
- **PIC/PIT 独立交叉**：checker 从真实提交的 `IN/OUT` trace 取 `opcode/length/port/value`，并与 A1/A2 的入口读及 UART 侧报告对比。MAIN 实际退休 EOI（`OUT 0x20,0x20`，EIP `0x1dc`）周期 `52960/85647/118415/151194`；MAIN5 为 `56992/93841/130701/167577/204437`；PENDING 为 `60184/81793/103414/125075`；POSTEOI 为 `60184/81844`；均恰好每帧一次，EIP 属自写 handler 的 OUT 指令，EOI 前已完成 ISR/IRR 读且 EOI 严格先于对应 A2 报告采样与 `IRETD`。NO_IF、NO_PIT 实际退休 EOI 均为空。硬件 FIFO/时序的 `FF` 配置写不是在用值，必需的内核 EOI 只有实际提交的 `OUT` 才算。
- **EOI 前挂起与短周期实时性边界**：`PENDING` count `0x09C4`（PIT 周期 `10000`）4 次 entry `40936/62545/84166/105776`、用户返回 `62353/83962/105583/127244`。handler 约 `21417–21468` 拍，长于 timer 周期，故每个 handler 内确有后续新 tick；一帧可同时包含 EOI 前新 tick 置 IRR 与 EOI 后、`IRETD` 前新 tick 置 IRR。实测每帧 `pre-IRR=1 → EOI 后 post-IRR=1`、post-ISR 清 0，返回后 **192/204/193** 拍即被下一次真实抢占（小于 256 拍上限），用户 EAX 进度四次都为 54、仅末次初始化后到 55；IRETD 5 次、entry 4 次、EOI 4 次，末次 handler 屏蔽 IRQ0 后仍保留 pending IRR1、无第五次交付。**这是实测实时性边界，不判 RTL 红**：短于服务时间的 timer 周期会饿死用户窗口，不能宣称任意短周期下用户有有界进展或通用低延迟。
- **EOI 后独立验证（POSTEOI）**：为避免第一帧本身已有 IRR1 掩盖“EOI 后新挂起”，专设 `POSTEOI`：其余门铃相同，PIT count `0x1388`（周期 `20000`）、GOAL=2、MAGIC=`0x53343323`。首帧：真实 tick 在 `60751` 产生，实测已在 post-IRR `IN 0x0A` 完成（`60474`）之后、EOI `60184` 之后、`IRETD` `62353` 之前；此时 UART A2 报告的 post-IRR 0 是更早采样值，真实 IRR 随后被新 tick 置 1，不矛盾也不丢。第一次返回 `62353` 后仅 **192 拍**即 entry `62545`，第二次在 `84013` 返回。第二帧 handler 内下一真实 tick `80751` 早于实际 EOI `81844`，post-IRR=1 保留至确认采样，随后 guest 屏蔽并 EOI，最终 progress 54、irq/eoi=2、pending IRR1、ISR0、无第三次交付。EOI 后新挂起确实排队并交付，非同一次重放；证据 `_POSTEOI.log`/`_events.log`。
- **负控**：`NO_IF` 全程 IF0，真实 timer 终端继续翻转（用户窗口实测 190 次终端），最终 pending IRR1/ISR0，但无 IRQ entry、无 handler I/O、无 EOI，用户始终推进并 INT80 正常退出；证明不是虚构抢占。`NO_PIT` IF1 但 PIT 不使能/PIC mask，故无 IRQ entry、无 EOI、无 handler，用户完成 3000 步并正常退出。后者只验证屏蔽/无周期源不交付，不把 mask 下 IRR 位当成时钟边沿证据。
- **验证侧自纠（不计 RTL 红）**：首版 checker 6 条误红分别来自：PENDING trace 非空门槛误写 >1000（实际 360 条为用户关键提交）、PIC 配置断言未按预测 tick 取前后夹逼、MAIN5 末窗口少算一次初始化 store、计数窗口沿用旧采集长度、PENDING 误套“handler 必须短于周期”假设、NO_PIT 预期进度漏初始化步数。已按独立清单/真实提交审计修正，最终 372/0；未修改或放宽 DUT 假设以迎合失败。原始日志保留最终六例；中间 264/0 只作过程记忆，不是最终结论。
- **明确未覆盖**：未测 CLI/IF0 下挂起后经 STI/POPF/IRET 开中断交付的 Ring3 场景（S4a2 Ring0 的有限观察不等于本项已测）；未测 CALL/REP 重复串中间、缺页或页保护异常边界被 Ring3 IRQ 抢占的精确语义；未测 ring 切换其它向量、NMI、IRQ1/其它线、从片 8259、spurious IRQ7/15、优先级嵌套、PIC 初始化竞态与更短/任意周期；未测真实 PIT 门控极限。不得把本结果称为完整 M3/M4、全 Ring3、真实 Linux 或 FPGA 验收。
- **证据位置**：`verification/prep/batch4b/s4a3_ring3/official_candidate/independent_probe/README.md` 给矩阵、命令、字段边界；`verification/results/s4a3_c5b2be1466fe_independent_{MAIN,MAIN5,PENDING,POSTEOI,NO_IF,NO_PIT}.log` 与 `_events.log` 为原始/事件证据，`_independent_build.log`、`_bundle_integrity.log`、`_independent_check.log`、`_independent_run_manifest.json` SHA256 `904d3e90c3e67cf43ddcb5260068f938cdde14b281ac197746b4b5d0ba14ff0b` 记录源码/RTL/结果哈希，最终六例全 `frame_err=0 halted=0 sleeping=0 wakeable=1`。

### 0.13k v3.11 S4a2 真实 SoC 时钟唤醒与 CPL3 HLT 异常增量 `c5b2be1466fe` 独立验收：RTL零改动，自写顶层 SoC 探针、CPL3 #GP 与三级 #DF 探针全过

> **root 阶段验收备注（2026-12-19 09:47 +08:00，仅记于文档，不改冻结包、设计测试或独立原始日志）**：root 已亲读独立 checker 日志（`SUMMARY s4a2_independent_check pass=83 fail=0`）、独立 manifest 和 A_soc 顶层原始日志，确认四轮真实 RX `1/2/3/4`、睡眠区间与 5 次合法 HLT 提交清楚。root 正式裁定：**接受 `xianli32_s4a2_soc_c5b2be1466fe` 为 S4a 第二阶段增量「真实 SoC 时钟唤醒 + CPL3 HLT 异常」阶段验收，仅限本次已证小片。** 以下三条并列边界：SoC 顶层没有独立 `int_ack_o`，只写为已知观测限制，不把 TB 内部 ack 计数冒充顶层引脚证据；legacy `halted_o` 在异常处理中间拍为高是既有基线语义；B2 的派生 `#NP(0x6A)` → `#DF` 三级事件流沿用本核 Batch4A 既有契约，仅限本核，非公开 x86 两级黄金模型。验收不覆盖完整 S4a/S4b、完整 4B、Ring3 页保护抢占、完整 Linux、FPGA 综合/上板，也不修改已冻结快照、独立探针、原始日志和已归档 manifest。

- **对象与完整性（验证侧重算）**：只读 `snapshots/xianli32_s4a2_soc_c5b2be1466fe` 及验证侧隔离副本 `verification/prep/batch4b/s4a2/official_candidate/isolated_snapshot`。`verify_bundle.py` 17/17 PASS：202 文件、16 个 RTL 逐字节等于已签 S4a1 `snapshots/xianli32_s4a_core_c5b2be1466fe`，RTL 聚合 SHA256 仍 `c5b2be1466fea0b6ce1b58a2bcf69152bd0f5f588e9ff3b995320bb336f2bcae`；core `20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`，soc `6241383d227444f89e0f02a0d1c5f09141d5efc323d142d8e7588b520b0511ec`。4 个新增设计测试源哈希与清单一致，`S4A2_NEW_FILES_SHA256.txt` 原始 SHA256 `b76d88fffc3654d6156e28af76513066ad6f41baa02658ef723bbd07c3ce28d6`；隔离副本 202 文件逐字节一致。证据 `verification/results/s4a2_c5b2be1466fe_bundle_integrity.log`。本包只新增设计自测及证据，RTL 相对已签 S4a1 零改动；主树 RTL 未改、冻结包未改。
- **独立结论与证据级别**：验证侧自写 `verification/prep/batch4b/s4a2/official_candidate/independent_probe/{tb_s4a2_soc_independent.sv,s4a2_soc.asm,tb_s4a2_priv_independent.sv,b1_priv_hlt.asm,b2_priv_hlt_df.asm,run_probe.py,check_independent.py,README.md}`，不派生设计自测台或程序，期望来自自有汇编清单、手算周期/帧和既定契约。三探针独立实跑，checker **83 PASS / 0 FAIL**；未发现这组向量可复现的新 RTL 功能缺陷。该结果仅验收本增量小片，不能外推为完整 S4a/S4b、完整 4B、Ring3 页保护、FPGA 或 Linux。
- **A. 真实 SoC 顶层时钟唤醒**：验证侧只连 SoC 顶层引脚，无 force、无层次引用，不以内部只读线补顶层证据。guest 自写 PIT0 模式2/主8259 IRQ0/EOI/IRETD 四次唤醒循环及最终 `CLI;HLT`。顶层 UART 收到 `'1''2''3''4'`，RX 周期 1922/4077/6637/9197，间隔 **2155、2560、2560**；稳态 `640*4=2560` 与自写 PIT count 手算一致（首间隔短是初始化期间 PIT 已运行）。真实睡眠区 `[1427,1428]` 长1、`[2016,3583]` 长1567、`[4171,6143]` 长1972、`[6731,8703]` 长1972，共 `sleep_cycles=5512`、互不重叠 `sleep_overlap=0`、`output_enabled_bad=0`。trace 有 5 次 HLT 提交：四次循环 HLT@EIP `0xAD` 各进入真实睡眠后被 PIC/PIT 中断唤醒，最终内核 HLT@`0xB8` 终结，`FINAL halted=1 sleeping=0 wakeable=1 hlt_commits=5`。**接口边界**：设计包 SoC 顶层无独立 `int_ack_o`；验证侧不把 TB 内部 ack 计数冒充顶层引脚证据，而以顶层 UART 四次进展、稳态精确间隔、四段互斥睡眠与 HLT trace 判通过；该接口限制不等同功能失败，也不称已直接观测单拍 ack。
- **B1. CPL3 HLT 的精确 #GP(0)**：`WAKEABLE_HLT=1`，自有 guest ring3 HLT@`0x10B7`。唯一异常 trace `vec=13 err=0 has_err=1 saved_eip=0x10B7`；handler 入口 ESP=`0x8EFE8`（TSS.ESP0 0x8F000-24），24字节帧 `[err=0,EIP=0x10B7,CS=0x1B,EFLAGS=0x3202,oldESP=0x7000,oldSS=0x23]`，七 GPR 哨兵保持；`hlt_commits=0`、无 HLT trace、`sleep_cycles=0 ack_count=0 sleeping=0`；handler 计数增一后 IRETD 返回用户写 `sig=0xB1A5 done=1`。`halted_o` 在异常接受中间拍为1一次是基线 legacy 语义，不当作 HLT 提交或终态。
- **B2. 交付失败派生 #NP 再交付 #DF**：同 ring3 HLT，仅 IDT[13] 指向 not-present 目标段。实得恰三条异常接受 `#GP(13,err0)` → 派生 `#NP(11,err0x6A)` → `#DF(8,err0)`，保存 EIP 全为 `0x10B7`；最终仅一次 #DF 软件可见交付，DF 24字节帧/入口 ESP 同前，七 GPR 另一组哨兵保持，#GP handler 未执行。唯一 HLT 提交为合法 ring0 DF handler 最终 HLT@`0x113E`，`hlt_commits=1`；用户 HLT 零提交、`sleep_cycles=0 ack_count=0 sleeping=0`，handler 写 `sig=0xB2A5 done=1` 后 `halted=1`。`halted_o` 中间周期计数35（含异常接受/处理拍）仅 legacy 可观测性。**口径边界**：派生错误码 `0x6A` 与 `#GP→派生#NP→交付#DF` 三级事件流沿用本核既有 Batch4A 内部契约，不是公开 x86 通用两级模型；按本核约定判一致，不外推精确 x86 全语义等价。验证侧未发现多提交、重复 handler 副作用、误 ack 或误休眠。
- **验证侧自纠（非 RTL 红）**：A 台宏展开写错改自写 `gate32`；B1 handler 漏 `add esp,4` 清错误码导致递归 #GP，修栈平衡；B2 初版误判 DF 无错误码，按本核三异常均带 error slot 修断言。中间失败日志被通过重跑覆盖的不冒充保留原像，最终结果由独立 checker 在最终日志重算。
- **证据入口与未覆**：汇总 `verification/results/s4a2_c5b2be1466fe_independent_manifest.txt`（SHA256 `120f519c600179cbfd4f368a31c86f81c676893c29b72e0f6aa2cdd9a60c3b39`）；三条原始日志 `..._independent_A_soc.log` `8c12ad9d…73838372`、`..._B1_priv.log` `0304223b…ec1e6721`、`..._B2_priv.log` `980526e7…c857980`（全哈希见 manifest）；独立 checker `..._independent_check.log` SHA256 `2e1558068153a0112164dc1d37d8d854e0c48fe7cd96fedd0857b18c7e3af27d`，输出 `SUMMARY s4a2_independent_check pass=83 fail=0`。未覆：完整 Ring3 抢占/用户页映射、S4a POPF/IRET/IF已1 STI 实现特定阴影组合、S4b、模式3/从片/其它 IRQ/NMI、SMP、真实 FPGA 时序/上板、完整 Linux；未改 RTL/冻结包，未签核完整 4B。详细矩阵/命令/边界见独立探针 `README.md`。

### 0.13j v3.10 历史：S4a 可唤醒 HLT 小片 `c5b2be1466fe` 独立自有探针：标准正例6/6，3条实现特定近似只单列，legacy参数控制通过

> **root 阶段验收备注(2026-12-19 +08:00)**：root 已亲读 `verification/results/s4a_core_c5b2be1466fe_independent_manifest.txt`、`_wakeable.log` 与 `_check.log`，认可该独立证据链。正式裁定：接受为 **S4a 第一阶段“保护模式 CPL0 核心可唤醒 HLT”小片阶段验收**，仅限此范围。POPF/IRET/IF已1的STI三条仅登记为实现特定偏差，不计标准通过；real-mode、真实SoC PIT+PIC多tick、Ring3抢占等仍未覆盖、不计入。本备注只追加于文档，不改已冻结快照、原验收日志或已归档清单快照。

- **对象与范围**：只读 `snapshots/xianli32_s4a_core_c5b2be1466fe`，16 项 RTL 清单全匹配，core `20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`。验证侧只对自己隔离副本编译运行，不改冻结 RTL。本片仅保护模式 CPL0 可唤醒 HLT；实模式即使参数为1仍终结停机，属设计披露偏差、未实跑且不计验收。完整 S4a/M4/Ring3/综合/Linux 不在结论内。
- **独立程序与台**：`verification/prep/batch4b/s4a/official_candidate/independent_probe/{s4a_independent.asm,tb_s4a_independent.sv,run_probe.py,check_s4a.py,README.md}`，验证侧自写门铃/中断注入与观察台；不派生设计程序或期望。设计自带自测在隔离副本重编复现仅记设计真值复核，不计本表独立通过。
- **标准正例6条实过**：S1 普通 IF1 HLT 休眠后外部中断精确8拍自动唤醒一次(savedEIP=0x1107)；STI(IF0→1)紧邻HLT(retired next=0x111f)、MOV SS(next=0x113c)、POP SS(next=0x1156) 三条文档化影子每次仅一次ack；S5普通非影子HLT已有挂起时先交付pending-first(saved=HLT地址0x116c，休眠0拍、HLT未提交无trace)，返回后原HLT再真正睡眠并由中断精确8拍唤醒(saved=0x116d)。`cfg=1` 总 `acks=9 auto_wake=2 sleep_cycles=22 hlt_traces=9 ack_bad=0 overlap=0 cfg_bad=0 halted=1 sleeping=0 parked=32 handler_count=9 progress=11111119`；checker `standard_positive=6 implementation_specific_observed=3 checker_pass=24 fail=0`。
- **实现特定旧近似仅观察、不计标准通过**：POPFD使IF0→1后HLT实得 saved=0x118a(next)，严格 standard pending-first应为0x1189(HLT地址)；IRETD返回到IF1后HLT实得0x11b1(next)，标准应为0x11b0；STI时IF已为1且TB在该STI退休后注入挂起，紧邻HLT实得0x11c8(next)，标准应为0x11c7。三条均是基线S_TRACE保留的已知近似，与设计声明一致；不声称满足标准、不据此单独判新RTL缺陷，也不把它们算入6条标准正例。IF0下终态停驻时TB挂起未ack；该终态HLT轨迹单列。
- **旧非唤醒参数控制**：`cfg=0` (WAKEABLE_HLT=0) 第一条IF1 HLT即终结停机，`acks=0 auto_wake=0 sleep_cycles=0 halted=1 sleeping=0 wakeable=0 parked=16 handler_count=0`，确认参数有效。实模式未测。
- **验证侧自纠**：调试期引用不存在的 `dut.regs_q` 编译错误，删引用；手工IRETD帧曾把EIP/CS/EFLAGS压栈顺序写反且 `push dword SEL_CODE` 被符号扩展为imm8(0x8→0xFFFFFFF8)跳到0x3202空区，属自有程序错误非RTL红。改为 `push EFLAGS; push strict dword CS; push strict dword EIP; iretd` 后完成9次ack；初跑失败raw被覆盖不冒充保留证据。
- **证据入口**：`verification/results/s4a_core_c5b2be1466fe_independent_wakeable.log` SHA256 `EF842DD38BAFB2098750880436B872C738B09C1CA7E373960E6E151E77DB452A`；`_legacy_cfg0.log` `738754411C6BF6543EE54BB2D9B5BF7FC3BD587DA8733E0779A8AA2FD2629E93`；`_check.log` `D951E065555F41C021401B0F6F9AAD30B6989DDA1F3A828003AA27252D36F10C`。详细矩阵/哈希/缺口见独立探针 README。结论仅小片标准正例独实通过，不等同完整 S4a、M4、可唤醒实模式或真实 Linux。

### 0.13i v3.9 历史：S3a-1 草案 `dc5aeadb` 独立验收收口：36脚本实跑34绿2预期旧红，全部旧矩阵与自写台绿，未发现未解释RTL功能失败；root裁定draft阶段验收(不等同完整S3a/4B/Linux, 不转正为无缺陷最终硅片)

> **root 正式裁定补记(2026-12-19 08:25 +08:00, 08:30 稳定化措辞)**: root 亲核官方最终汇总、适配审计、manifest 与锚点哈希后, **接受 `snapshots/xianli32_s3a1_draft_dc5aeadb` 的 draft 阶段验收/阶段签核**, 范围严格限于冻结包已列假设与向量, 无未解释 RTL 功能红。**该裁定不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片**; 原冻结快照、`DRAFT_NOTICE.md` 与原测试一字节不改。下文 v3.9 是验证侧收口报告, “非签核”是验证侧谨慎口径, 现由 root 作阶段裁定。必须并列的事实: (1) 官方独立重跑冻结原包 36 脚本 = **34 PASS + 2 预期旧架构红**(`run_batch4b_s2_selftest.ps1` 旧 guest 无刷新 `OBS_SIG bad0f00d`; `run_s2v2_cpu_directed.ps1` 51/52, 唯一失败 `PTE读次数>=3`), 两条均非无法解释的 RTL 功能缺陷, **不计入绿**, 原始红日志保留; (2) 官方实跑**适配版 725/725、兼容版 56/56**, 故意漏刷负控仍红, 适配 diff 仅新增 20 行刷新/只读观测/计数关系, 原功能断言未删; (3) 官方自有旧矩阵 73、MMU/TLB 探针 75、core 集成 32、替换/优先级 96、SoC/外设 131 全过, 官方重编实跑设计冻结入口 1647+1141+46+725+56 零失败(自测真值仍属设计方); (4) **未覆盖**: 非形式化证明, 替换/同拍/异常路径非穷举, ASID/PCID/PAE/4MiB/A-D/ring3 页保护/可唤醒 HLT/DMA 一致性/真实 Linux/FPGA 综合未完成, CR2 跨页与多写回滚仍是已披露契约限制。锚点: 顶层 `SHA256SUMS.txt` `dc5aeadb…1c0e2d`; `s3a1_draft_dc5aeadb_frozen_regression_sweep_summary.txt` `826dd5c4…b2000883`; `s3a1_draft_dc5aeadb_adaptation_diff_audit.txt` SHA256 `6f4a189b152d5fd30a9cfd1a1c77f5a6bfeea72acd59ce5bfc630786ea6ded40`(前缀与 root 所核 `6f4a189b` 一致); `s3a1_draft_dc5aeadb_independent_manifest.txt` 清单含80条SHA256文件项(不是216条); 头部说明行随刷新变化, 最终行数与清单自身SHA以当前文件现算/验证侧发布为准。

- **对象与完整性不变**：只读 `snapshots/xianli32_s3a1_draft_dc5aeadb` 与其隔离副本；验证侧独立重编实跑，不改冻结 RTL/设计测试，不接触真实 S3a 进程。根因和最终清单见 `verification/results/s3a1_draft_dc5aeadb_independent_manifest.txt`、`verification/prep/batch4b/s3a1/independent_probe/README.md`。
- **冻结包脚本全量重跑（独立实测）**：在隔离副本执行 `scripts/run_regression.ps1`，实际列出36个脚本，结果 **34 PASS、2 FAIL**。全部逐脚本日志存档 `verification/results/s3a1_draft_dc5aeadb_frozen_regression_logs/`，汇总 `verification/results/s3a1_draft_dc5aeadb_frozen_regression_sweep_summary.txt`。其中核心/内存入口 TLB unit 1647/0、MMU directed 1141/0、CPU directed 46/0、S2适配725/0、S2v2兼容56/0均在本轮重跑通过；设计新增断言仍归设计真值，只证明独立复跑结果一致。
- **失败1及定性（预期旧红）**：`run_batch4b_s2_selftest.ps1` 在真实 TLB 上跑未适配旧 guest，旧程序改页表后不刷新，日志尾部 `CHECK FAIL: OBS_SIG success expected=5a5a1234 actual=bad0f00d`。适配版 `run_s3a1_s2_tlb_adapt.ps1 -Rebuild` 725/0 PASS；diff 原汇编到 `batch4b_s2_main_tlb.asm` 仅新增20行刷新指令（同值CR3重载、页表修改后INVLPG，未删改旧期望），TB仅加只读观测和输出。故意漏刷的适配 guest 负控仍得 `bad0f00d`（`verification/results/s3a1_draft_dc5aeadb_noinvalidate_raw_red.log`），说明缓存陈旧检测有效，不是把失败断言删掉。
- **失败2及定性（预期旧红）**：`run_s2v2_cpu_directed.ps1` 汇总 `checks_passed=51 checks_failed=1`，唯一失败是旧无缓存假设 `CHECK FAIL: PT0[0x80] read count >= 3 (normal ld read, write, readback)`；其余51条功能检查（包括非恒等映射写、故障回滚、#PF err/CR2/EIP、端口计数）全部过。适配版 `run_s3a1_s2v2_cpu_compat.ps1` 56/0 PASS，`MONITOR_TLB vpn=00080 pte_reads=1 tlb_fills=1 tlb_lookups=7 tlb_hits=6 tlb_misses=1`；仅将旧计数常量改为读表次数与TLB filled/hit关系，其他功能断言不改。原旧红日志保留在归档目录和冻结包原日志，不改写成原测全绿。
- **总体验收证据分类**：验证侧自写旧矩阵 M1 12/12、M2 37/37、PM 14/14、IRQ 10/10，共73/73；自写独立探针 MMU/TLB 75项、core集成32项、替换/优先级96项均0失败；独立SoC/外设 t1 35/35、t2 51/51、t3 40/40、moffs 5/5，共131/131；冻结包入口 TLB1647项、MMU1141项、CPU46项、S2适配725项、S2v2兼容56项均由本侧隔离重编实跑通过。以上类别/断言数不可简单相加当统一覆盖率。`verification/results/s3a1_draft_dc5aeadb_adaptation_diff_audit.txt` 记录适配差异。
- **S3a评审Q1-Q4核对**：Q1 16项全相联/全满替换/第17VPN轮转由自写替换96项、MMU/TLB75项、core32项所列向量动态覆盖；Q2 INVLPG选择性失效与旧无关项保留、CR3同值/PG切刷新、列出的同拍fill/invlpg/flush优先级和命中权限重查已由自写台覆盖；Q3 abort/flush/faulted walk/最后写总线错等列出路径零新项且保旧暖项已动态验证，未穷举全部异常入口和所有并发竞争；Q4 跨页写CR2保留/多写回滚按调研档案披露为契约边界，不作普遍SDM等价断言也不是已证实缺陷。以上为动态覆盖结论，不是形式化证明。
- **最终建议与口径**：可按 **S3a-1 draft 阶段性独立验收** 收口；未发现新的未解释 RTL 功能失败，2条脚本红均定位为适配前的旧无缓存断言，root 随后已正式裁定 **draft 阶段验收/阶段签核**, 并要求将原包两条预期旧红、适配版 725/725 与兼容版 56/56 通过、漏刷负控仍红、官方自有套件与冻结入口重编结果并列记录(见本节开头补记); 原冻结包与旧日志不改。**该裁定不等同完整 S3a/4B/Linux, 不转正为无缺陷最终硅片**, 不代表 ring3 页保护、TLB 性能、FPGA 综合或真实 Linux 已通过。README `verification/README.md` v3.9 与独立探针 README 同步；本轮仅改说明/清单/验证辅助输出，未改 RTL/旧日志。

### 0.13h v3.8 历史：S3a-1 草案 `dc5aeadb` 追加独立验证：冻结包四套自测与自有核心级/替换台实跑通过（已被0.13i取代）

- **对象与完整性（未变）**：只读快照 `snapshots/xianli32_s3a1_draft_dc5aeadb` 与上文隔离副本。清单自身 SHA256 `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`，275 文件/8,046,294 字节，274 项清单全匹配，隔离复制 275 文件零差异。本轮未改冻结 RTL/快照、未启动、未接触 S3a 真实进程。
- **冻结包自带入口由本侧重新编译运行**：`logs_s3a1` 对应产物由本轮隔离副本重建，非只读现有日志。TLB unit 1647 checks/0 errors PASS；MMU+TLB directed 1141 checks/0 errors PASS；CPU directed Tag=verifier_dc5 46 checks/0 fail PASS（测例自身 5 个 #PF）；`run_s3a1_s2_tlb_adapt.ps1 -Rebuild` 得 `CASE PASS s2_main_tlb_adapt`、725 CHECK PASS/0 FAIL；`run_s3a1_s2v2_cpu_compat.ps1` 重编得 56 checks/0 fail PASS（IO=1,#PF=1）。证据在 `verification/results/s3a1_draft_dc5aeadb_frozen_{tlb_unit,mmu_directed,cpu_directed,s2_tlb_adapt,s2v2_cpu_compat}.log` 及各自 `_console.log`。这些输出的断言仍源自设计测试，只证明独立复跑一致，不算独立真值重写。适配差异（旧无缓存 PTE 重复读改 TLB 计数关系、若干 INVLPG/CR3 刷新）已读脚本/说明，未发现删除功能断言；细节以脚本和 diff 为准，未声称完整审计。
- **验证侧自写 core 级 TLB 集成**：`verification/prep/batch4b/s3a1/independent_probe/{core_tlb_integration.asm,tb_core_tlb_integration.sv,run_core_tlb.ps1}` 从验证侧独立搭建两级表、段、IDT、真实核心端口总线模型。32 CHECK PASS/0 FAIL，日志 `verification/results/s3a1_draft_dc5aeadb_core_tlb_independent.log`。覆盖非恒等映射首取指/首数据 walk 后命中不增 walk；改 PTE 未 INVLPG 仍执行旧代码/读旧数据；INVLPG 后取新；同值 CR3 重载和 PG 清再置刷新；物理别名 SMC 后未 INVLPG 仍见新值且无多余 walk；WP=1 CPL0 写 RO supervisor 页得 #PF err=3 CR2=00404000，handler 修 PTE 后重试写读成功且仅再 walk 一次；最后缓冲写接受总线 err 后进 #MC，目标 PA 保持旧值、无新 VPN 装项、pending=0、暖项保留，#MC 不改 CR2 仍为前一次 #PF 值。详细覆盖/原始值见独立探针 README 与日志。
- **验证侧自写替换/优先级台**：`tb_tlb_replacement_independent.sv` + `run_tlb_replacement.ps1` 经两步编译实跑 96 CHECK PASS/0 FAIL、`TLB_REPLACEMENT_INDEPENDENT_RESULT PASS`，日志 `verification/results/s3a1_draft_dc5aeadb_tlb_replacement_independent.log`。覆盖 16 项全满、指针回绕、第17 VPN 替换、无关项保留、同VPN原位更新、faulted walk 不占槽、INVLPG 不改指针/清后填指针槽、fill与invlpg/flush_all同拍优先级、复位清态。它只测 TLB 单元模块契约，不代表整机全部并发。
- **独立 SoC/外设套件**：`verification/tools/soc_b_soc.py` 对隔离候选RTL重新编译并运行软件级外设套件，t1(PIT IRQ0/PIC) 35/35 PASS、t2(UART TX/FIFO/IRQ) 51/51 PASS、t3(UART RX) 40/40 PASS、moffs 5/5 PASS，共131/131；日志 `verification/results/s3a1_dc5aeadb_soc_build.log`、`verification/results/s3a1_dc5aeadb_soc_t1.log`、`verification/results/s3a1_dc5aeadb_soc_t2.log`、`verification/results/s3a1_dc5aeadb_soc_t3.log`、`verification/results/s3a1_dc5aeadb_soc_obs_moffs.log`，每份嵌RTL哈希与自有参考校验。初跑t1曾报33/35：检查器错误要求“最后halt前观测到的每条PIT上升沿都必须被确认”，TLB核心较慢时第11条周期沿在程序已收完10次周期中断并停机前的尾段出现而无需ACK；原始计数显示11次ACK序号与各自前导沿、间隔1600、EOI全部正确，属验证侧检查器脆弱假设，不是RTL丢中断。只改验证侧 `soc_b_soc.py` 允许最后ACK后的多余上升沿并保持前10个逐沿配对，RTL未动，重跑131/131；初跑失败原日志被通过重跑覆盖，已保留精确捕获值说明 `verification/results/incidents/s3a1_soc_t1_checker_false_fail.txt`。
- **验证侧自纠（非 RTL 缺陷）**：core 台早期红依次为 IDT 门字段拼装错、总线错注入拦到 setup、#PF handler 漏跳过错误码导致 iretd 自身 #GP、#MC 后 CR2 预期误用故障 VA；每项均属验证侧代码/预期错误并依据独立文档条款修正，保留 README 过程，不改 RTL。替换台首次 `--binary` 被 Windows `python3` 占位卡住，未把构建失败计成结果；改用 `--cc --exe --main` + MinGW make 真实 Python 正斜杠路径后重新编译运行通过。首轮 MMU/TLB 7 项红仍仅验证侧采样/预期错。
- **汇总与边界**：本草案本侧独立实跑证据合计旧矩阵 73/73 + 冻结包自带入口（1647项单元检查、1141项定向、46/725/56适配） + 自写 MMU/TLB 75/75 + core 32/32 + replacement 96/96 + SoC/外设 131/131，未发现 RTL 功能红项。但候选仍是 draft，验收为阶段性；设计完整31脚本/整机回归等自报未全量独立复核；同拍竞争只覆盖自写探针列出的组合，不等同穷举。不得称 S3a-1 已签核、S3a 完成、完整 4B 或 Linux。
- **证据入口**：独立探针源码/覆盖/自纠见 `verification/prep/batch4b/s3a1/independent_probe/README.md`；新增日志哈希等汇总见 `verification/results/s3a1_draft_dc5aeadb_independent_manifest.txt`；精简入口见本目录上一级 `verification/README.md` v3.8。

### 0.13g v3.7 历史中间态（已被 0.13h 取代）：S3a-1 草案 `dc5aeadb` 首轮，自有矩阵73/73、自有MMU/TLB探针75/75，当时未签核

- **对象与完整性**：只读 `snapshots/xianli32_s3a1_draft_dc5aeadb`，是草案不是已签核成品。验证侧 `verification/prep/batch4b/s3a1/official_draft/verify_snapshot.py` 实核：清单自身 SHA256 `dc5aeadbb9a714209cd87a21fb7952b01bf5337481ea4aeb68d74f9bba1c0e2d`；275 文件、8,046,294 字节；274 条清单全部匹配；唯一未列是 SHA256SUMS.txt 自身；隔离副本 275 文件 COPY_MISMATCH 0。相对已签 S2-v2，仅 core/mmu/soc 改动并新增 `xianli32_tlb.sv`，其余12 RTL 相同；变化及 diff 在 `verification/prep/batch4b/s3a1/official_draft/rtl_diff_vs_s2v2.patch`。核心哈希 `f51e40eb3413bf81bb7400c21a1da0c50b3e407d7bfa0228e5a6dbd21767201e`，mmu `4fb3704ddb534c0ba95d203e7d77fe3e5428d6aaff7979e8b513662d8d07ef56`，新增 tlb `31c175769ba27f5cef584d434243533ac1cee27730e22b22d2678c6a09c632c5`。未改冻结 RTL 或设计测试。
- **独立实跑**：本侧旧矩阵在新隔离副本重编实跑 M1 12/12、M2 37/37、PM 14/14、IRQ 10/10，共73/73 PASS，日志 `verification/results/s3a1_draft_dc5aeadb_{m1,m2,pm,irq}.log`。验证侧 runner 仅增加编译依赖 `xianli32_tlb.sv`（SoC runner 清单补 mmu/tlb，但本次未跑 SoC）。自有无等待 MMU/TLB 探针 `verification/prep/batch4b/s3a1/independent_probe/tb_mmu_s3a1_independent.sv` 经 `run_probe.py` 实编实跑75/75 CHECK PASS、0 FAIL，证据 `verification/results/s3a1_draft_dc5aeadb_independent_probe.log`，说明 `independent_probe/README.md`。覆盖首取指/普通读/probe先查TLB、bypass 与普通交替、CPL3/US 与 CR0.WP 命中权限重查、miss 仅 pending 且成功提交才安装、随后命中不再 walk、abort 与 flush 丢弃 pending、最后缓冲写总线错不安装且不改内存/旧条目、真缓存与修改 PTE 后未刷仍旧命中、选择性 INVLPG 只清一项以及 flush_all。
- **验证侧自纠，不是 RTL 缺陷**：自有探针首轮7项红全属预期/采样错：commit_done/mc 只脉冲需逐周期采；命中写先入内部缓冲、提交成功才发物理写；INVLPG 后新填充使用下一无效槽（valid=0006 而非预期0003），未清项保持。修正后75/75，完整过程与最终可执行哈希在独立探针 README/日志；没有按 RTL 改独立旧模型期望或掩盖失败。
- **结论与未覆边界**：当前仅可说 draft 上验证侧旧73项与自有单元级探针75项全绿，未发现 RTL 新失败；但自有探针是 MMU/TLB 单元台，不等于核心级 TLB 集成验收。尚未独立重编/实跑设计包自带 TLB/MMU/CPU 自测、旧725全套、SoC/外设、16项替换全满环回、同拍写错误与INVLPG/flush优先级等边界。S3a-1 仍未签核，不外推完整 S3a、4B、分页用户保护或 Linux。

### 0.13f v3.6 历史：S2 候选 `6ea72c32` 正式不签核：独立动态复现分页首请求/旁路后错误直通

- **对象与完整性**：只读 `snapshots/xianli32_s2_candidate_6ea72c32`。验证侧重算 `SHA256SUMS.txt` 自身为 `2be86f5b...a3cc9bac`，166 项清单文件全存在、重算零不符（目录多两个清单管理文件，共 168 文件）。冻结 core `6ea72c32372ac752dbd0e51c3d4114e61f8161f18748164ebb28a38d3db3d3d5`，mmu `7e3b1b93d6b5ef79123df0ca0590e6218b405ca06e0fc91b082226e9ef555189`。结论全文与复验清单：`verification/prep/batch4b/s2/official_candidate/README.md`；原始证据存 `verification/results/s2_candidate_6ea72c32_official/`。
- **隔离重编实跑**：在隔离副本空生成物状态下重编冻结 RTL、重新汇编并运行。设计自带 S2 主测 725 项通过 / 0 失败（周期 280640，签名 5a5a1234，34 次缺页）；S1 basic 151 项、faults 246 项、enter 1509 项通过（均 0 失败）。包内全回归脚本外层汇总 26 PASS / 3 FAIL，3 个失败分别缺历史生成文件 `build/c190_batch2/batch2_neg.hex`、`build/c190_batch2/batch2.hex`、`hotfix1_snapshot/hotfix_width_selftest.asm`，属脚本自包含环境缺口，不计 RTL 功能红，也不能写成 29 项全过。
- **真实缺陷（独立 MMU 单元动态探针）**：`verification/prep/batch4b/s2/p0_probe/` 直接实例化冻结 `xianli32_mmu.sv`；非恒等映射 VA `0x00401000` 经 PDE[1]/PTE[1] 应到物理 `0x00020000`，并在直访线性地址放不同数据作区分。探针 A：复位 `pg_q=0` 后给 `CR0.PG=1`，首个取指总线实际只有 `IMEM addr=00401000 bypass=1`，直接取得线性位置内容 `0xDEAD0001` 而非映射内容 `0xBEEF0001`，`f_done=1,f_pf=0,f_mc=0`。探针 B：`CR0.PG=1` 下先显式 `ld_bypass=1` 物理读 `0x00030000` 成功（`0x11111111`）；紧接普通读 `ld_bypass=0,ld_addr=0x00401000` 应走表返回 `0xCAFEBABE`，实际总线 `DMEM addr=00401000 bypass=1` 返回 `0xDEADBEEF`，`ld_err=0,pf=0`。即复位/旁路后的旧 `pg_q/byp_q` 使紧邻请求错误直通，可能跳过翻译/权限/缺页。原日志 `p0_mmu_run.log` 及归档 `s2_candidate_6ea72c32_p0_mmu_repro.log`，SHA256 `fac0e8b9b6885478177049392edcc124659a276b043f711e207479cdb9484ea6`。
- **口径与待办**：S2 候选正式拒绝签核，等待设计交付修复后的新隔离只读候选再复验；自带测试绿只证明已覆盖的场景，不矛盾，也不等于 S2 全部功能红。证据目前是直接针对冻结 MMU 的单元级动态复现，完整核心/S2 应用级非恒等映射矩阵待修复版补跑。S3a 仅有设计草案，未批准开工；TLB、A-D、Ring3 页保护、完整 4B、Linux 均未验证。
- **异常调研口径**：设计转来只读调研认为跨页写第二页缺页时 CR2 指向第二页/首个失败对齐单元可能是兼容行为，SDM 未明确要求报操作数起点；验证侧未将 CR2 起点写成已确认缺陷或 golden，保持“行为披露、待权威评审与实测”，不新增要求 CR2 必须起点的断言。多写 ENTER/PUSHA 栈增长及失败回滚影响同按待评审，不声称与硅片完全一致或影响小。

### 0.13e v3.5 历史：合并候选 `b4a_cmp8_19e7b351` 独立已跑套件全过，范围外仍有限制

- **对象与证据索引**：只读 `snapshots/xianli32_b4a_cmp8_19e7b351`，重算 `SHA256SUMS` 282项零不匹配，聚合 `19e7b3510b85945c75e2ca0053c917ee1c647ff2aefc8ee39a821b121f8fbe3a`，core `ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`。新清单 `verification/results/b4a_cmp8_19e7b351_independent_manifest.txt`（追加于原部分验收清单之后）；残余独立副本 `verification/prep/batch4a/merged_remaining/` 及 README，oracle 备份 `verification/results/incidents/b4a_cmp8_pre_reconcile_golden/`。
- **本轮独立重编重跑共305项通过（分类计数，非统一覆盖率）**：重点自写观察台9/9（同层外层 IRETD 只执行目标已拒绝`#GP(13,0x30)`且零提交，handler到写`OBS_SIG=0x5A5A1234`；只读控制`readable_control`正常执行；七条坏 TSS 栈探针同 v3.4，均 `#TS→#DF(0)`且零半帧）；M1核心12/12；M2核心37/37；改齐独立模型及新期望后的 PM 14/14、IRQ 10/10；SoC/外设131/131（PIT/PIC、UART发送/FIFO/IRQ、UART接收、A3 moffs）。同候选独立 CMPXCHG8B 定向：同拍响应6/6、独立一拍寄存响应扩展台6/6（`merged_remaining_cmp8_check.log`、`_cmp8_delay_check.log`）；hotfix定向54/54（宽度34、D3十、O1/O2十）；旧 final_new 26/26。合计9+12+37+14+10+131+6+6+54+26=305。
- **PM/IRQ 红项对账完成，未发现新的 RTL 违约**：逐条读取冻结快照原始 `E` 记录并核对 `docs/batch4_plan.md` 3.3。T-PM-007 `E21 13 0x102 @f05b`、`E30 13 0x18 @f067`、`E39 13 0x1c @f073`、`E48 11 0x20 @f07f`、`E49 8 0 @f07f` 后终止；T-PM-011 `E26 0 0 @f074`→`E27 11 2 @f074`→`E28 8 0 @f074`，由有效IDT8交付；T-PM-012同前三异常但IDT8无效而终止；T-PM-013/014 `E26 13 0x402 @f074`→`E27 8 0 @f074`；T-IRQ-009 `E21 11 0x413 @f05c`→`E22 8 0 @f05c`。实际vector 0x80/13是NOP填充进入的非法门type0（0x90909090，P=1），故是门类型非法`#GP(gatecode)`，不是缺门`#NP(0x802)`；旧汇编宏布局和旧模型公式都需纠正。统一门码为`(vector<<3)|2|EXT`，外部IRQ的EXT=1；软件门/同步异常EXT=0。目标错误码按`selector&~3`；目标present=0为`#NP`，其余目标违规为`#GP`。
- **trace派生事件约定（独立接受并落盘）**：门失败先生成原向量异常；若该异常自身交付失败，trace单独记录派生异常事件（如`#NP(11,2)`或`#GP(13,0x402)`），再记录最终`#DF(8,0)`；软件可见最终只交付`#DF`，派生事件不压栈、不提交原指令/不执行handler，`saved_eip`保持最初故障边界。这是本核trace可观察性约定，不声称所有x86实现都提供中间事件，也不要求RTL隐藏。独立模型已按此重构：`pm_ref.Fault`标派生，`_gate`统一门码与目标码，派送失败只升级一次而`#DF`再失败才终止；`irq_ref`记录原向量失败并升级；自测408条断言与IRQ十脚本全过。旧24 golden仅6个变（007/011/012/013/014及IRQ009），其余18字节不变，完整哈希见备份README；旧红日志 `b4a_cmp8_19e7b351_pm.log`、`_irq.log`保留，新绿为 `_pm_reconciled.log`、`_irq_reconciled.log`及 `_selftest_pm_ref.log`、`_selftest_irq.log`。对账全文 `results/b4a_cmp8_19e7b351_pm_irq_reconciliation.md`。
- **契约窄化与已知偏离（root裁决R，本阶段不改RTL）**：`docs/batch4_plan.md` 3.3早已明确4A只接受目标CS的`selector.RPL=目标DPL=newCPL`为(0,0)/(3,3)的可读非一致32位GDT代码段，其他组合一律`#GP(target&~3)`。完整SDM对门目标selector RPL的检查更宽；设计矩阵`docs/batch4a_target_checks_matrix.md`披露的过严点属于本设备契约明确窄化，不是本冻结候选违契。外层IRETD的RPL=DPL约束属手册正常要求。`rpl/dpl`错配控制探针按root指示未继续耗时，不把该窄化算作已完成完整SDM兼容。Linux常用0x08/0x10、0x1B/0x23与TSS SS0均同RPL/DPL，此偏离不阻塞所列4A路径。
- **边界，不得扩大口径**：本轮没有独立重写设计新增16负例、设计`TWO_TIMING`自测或完整4A所有权限/多次INT80/所有外设边缘矩阵，也未计为独立通过；未跑FPGA综合/布局布线/上板、真实Linux、QEMU随机差分；分页、ring3外部中断全矩阵、后续4B等未实现。结论仅为指定冻结候选在已列独立套件305项通过且已知偏离被接受；不等于整M2、整4A、完整x86兼容或Linux完成。

### 0.13d v3.5 历史(中间部分验收，已被0.13e取代)：合并候选 `b4a_cmp8_19e7b351` 独立复验进行中(2026-12-19 02:50–02:54)

- **对象与哈希**：只读 `snapshots/xianli32_b4a_cmp8_19e7b351`；验证侧重算 `SHA256SUMS` 282项零不匹配，AGG=`19e7b3510b85945c75e2ca0053c917ee1c647ff2aefc8ee39a821b121f8fbe3a`，core=`ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`。含4A+CMPXCHG8B+两处acc[1]修复。证据和哈希 `results/b4a_cmp8_19e7b351_independent_manifest.txt`，探针副本 `prep/batch4a/merged_rt/`。
- **重点独立探针9/9 PASS**：`exec_only_target` 得 `E 29 13 00000030 1 0000107e`，handler到达写 `OBS_SIG=0x5A5A1234/OBS_VEC=13/OBS_ERR=0x30/OBS_CS=8/OBS_EIP=0x107e`，非法目标未执行；`FINAL halted=1 timeout=0 overflow=0 exc_seen=1`。`readable_control` 只改可读位后正常执行写同标记、无异常，确认acc[1]修复生效且合法可读目标未误伤。TSS七探针同纯候选：正向切栈/iretd回ring3成功、新帧`[10D7,1B,3202,7000,23]`；六个坏SS0/ESP0均`#TS(18/0/10/1c/10/30)→#DF(0)`、saved_eip=`0x10d5`、无半帧/无INT80提交，`check_bad_tss.py` 7/7 PASS。说明：merged副本修正了纯候选探针 handler异常帧偏移读数错误(旧探针未走到handler)，仅验证侧探针修正，保留原rt历史档案；修复后merged结果通过。
- **核心旧套件与SoC重编**：M1 `results/b4a_cmp8_19e7b351_m1.log` 12/12 PASS；M2 `_m2.log` 37/37 PASS。SoC/外设独立重编 `soc_b_b4a_cmp8_19e7b351_build_console.txt` exit0；四场景日志 `results/soc_b_b4a_cmp8_19e7b351_t1.log` 35/35、`_t2.log` 51/51、`_t3.log` 40/40、`_obs_moffs.log` 5/5，共131/131 PASS。**尚未全绿**：PM旧套件 `_pm.log` 9/14(5红)，IRQ旧套件 `_irq.log` 9/10(1红)。旧独立模型审计：`ref/pm_ref.py:486` `_software_interrupt` 捕获门检查异常后用旧公式 `(vector << 4) | 2` 重抛，而 `_gate` 自身已按新式 `vector*8+2` 检查；因此软件门错码 T-PM-013期望`0x802/0x402`实得`0x402/0x202`、T-PM-007首处旧期望`0x202`实得`0x102`，与契约3.3 `(vector<<3)|2` 一致，初步判为旧独立oracle未同步。其余红项尚待逐条定罪：T-PM-007第二处期望`0x212`实得`0x18`；T-PM-011/012旧期望#DF，实得#GP(11,err2)后#DF(8,err0)(旧套件摘要只记后段)；T-IRQ-009旧oracle注释仍“无原向量异常事件直接#DF”，但lead全trace实际先 `#GP vec11 err0x413` 再 `#DF(8,0,saved_eip=0xf05c)`。`0x413=(0x82<<3)|2|EXT(1)`，低三位二进制`011`=IDT位1+EXT位1，符合3.3统一门码与外部IRQ违规#GP的规则；旧`ref/irq_ref.py:78-90`捕获_gate只记irq_gate_fail后直接DF，需按新契约重构并核对外部向量来源/IDT项。未确认RTL回归，但未完成旧oracle修订与重新生成，不能把红项算作已对账通过。cmp8两响应时序/错误注入、hotfix54/旧26、设计新增16负例/完整4A正反例复核尚未在本轮独立完成；当前只能报告重点探针9/9+M1/M2+SoC131独立通过并保留PM/IRQ旧oracle红项，不称候选独立验收通过、不扩展为分页/Linux。

### 0.13c v3.4 历史：纯 4A 中间候选 `62d83e2f` 独立定向发现真实 IRETD 目标权限缺陷(2026-12-19 02:26–02:33)

- **对象与状态**：只读 `snapshots/xianli32_batch4a_62d83e2f/rtl`，`SNAPSHOT_INFO.txt` 自报聚合 `62d83e2fb2cba20f566ccb34dc1bce3344439500190e5ce66305d5abac5a9916`；验证侧重算 `SHA256SUMS` **163 项零不匹配**(含14份RTL)，core `00f2aa51a8a9e47d40271c9abe9f2af49e35c04ab11ca5d0a195bb8c38291947`。它是在 `final_251c67c5` 上只合纯4A的隔离候选，不含CMPXCHG8B修复。设计负责人已书面确认它是**带真实缺陷的中间候选，不作最终合并快照**；修复正并入 `merged_4a_cmp8`，待新冻结哈希后复跑。
- **独立观察台**：`verification/prep/batch4a/rt/` 新建 `tb4a_rt.sv`、`compile_probe.py`、`run_probe.py`。观察台按纯4A端口构造，显式核对只读core哈希，输出提交/异常trace和选定内存dump；工具只存档观测不生成期望，全部断言在独立 `check_bad_tss.py` 或README手算依据。细节、命令与原始日志见该目录 `README.md` 及 `results/batch4a_62d83e2f_independent_manifest.txt`。
- **真实缺陷：外层 IRETD 漏检目标代码段可读位**。`exec_only_target.asm` 建立 GDT[6] access=`F8`(present,DPL3,S1,32位非依从可执行,可读位0)，外层返回目标 CS=`0x33`(RPL3)。契约 `docs/batch4_plan.md` 3.4 与设计确认要求仅执行目标必须 `#GP(0)`，零提交保持CPL0。实跑 `exec_only_target.log`：`iretd` 正常提交(eip=`0x107e`,len1)，CS:SS:ESP:EFLAGS=`0x0033:0x0023:0x7000:0x3202`，`FINAL halted=0 timeout=0 overflow=1 cycles=1825 exc_seen=0 traces=201`；随后该目标成功执行并写 OBS_SIG=`0xBAD4A001`，无任何异常。控制实验 `-DCONTROL_READABLE` 仅把 GDT[6] access 改 `FA`，同台同路径 `readable_control.log` 得 OBS_SIG=`0x5A5A1234`，证明取指/观察台正常。静态根因：`xianli32_core.sv` 的 `S_IRET` 外层 `cs_ok` 与 `S_INTR` 目标校验均只查 `acc[4] && acc[3] && !acc[2]`(S/可执行/非依从)，漏 `acc[1]`(可读)；两处均需修。最小复现与静态位置已交设计，设计确认并纳入修复候选。
- **同步独立负向：坏 TSS 栈七探针 7/7 PASS**。`bad_tss_stack.asm -DBAD_MODE=0..6`，`run_probe.py bad_tss_m{0..6}` 后 `python -B verification/prep/batch4a/rt/check_bad_tss.py` 得 `SUMMARY 7/7 PASS on pure 4A snapshot`。正向模式0：有效 TSS(SS0=0x10,ESP0=0x8F000)下 ring3 `INT80` 经 TSS 切到 ring0，isr `IRETD` 返回 ring3并写 OBS_SIG=`0x5A5A4A00`；新栈帧实测 EIP=`0x10D7`(下一条)、CS=`0x1B`、EFLAGS=`0x3202`、oldESP=`0x7000`、oldSS=`0x23`，旧用户栈A5哨兵与新栈前12字节CC哨兵保持，GDT[5]高字`8900→8B00`证LTR置busy位。六个负向分别是 SS0=代码段`0x18`、空`0`、RPL3`0x13`、TI=1`0x1C`、ESP0=`0xF`不足20字节帧、SS0=`0x30`限长15字节而ESP0=`0x100`；全部 `halted=1 timeout=0 overflow=0 exc_seen=2`，两条异常精确为 `#TS(0x18/0x00/0x10/0x1C/0x10/0x30)` 后 `#DF(0)`，均带错码、`saved_eip=0x10D5` 即 `INT80` 起点；无 handler 运行标记，所有提交trace无该INT80，旧用户栈与TSS新栈全部CC/A5哨兵不动，即无半写帧。旧ring0栈上`0x8FFEC..0x8FFFF`是汇编进入ring3前自己`push`的外层IRETD帧，不作为中断写哨兵；初版误放哨兵被setup覆盖已修正测试设计重跑，不是RTL问题。
- **口径**：本轮只是纯4A中间候选上的真实缺陷最小复现与TSS栈七条独立定向；TSS7/7不能抵消已知IRETD红项，**该候选不通过最终验收，不称4A完成、不称整M2/Ring3分页/Linux完成**。不引用设计自测绿，不用其它候选的284/284覆盖本对象结论。待设计合并修复并冻结新快照后按新哈希独立复跑并重判。下方 v3.3 及更早均为各自对象历史。

### 0.13b v3.3 历史：CMPXCHG8B 候选快照独立全套验收 284/284(2026-12-19 02:04–02:08)

- **对象与边界**：只读隔离候选 `snapshots/xianli32_cmp8_e9f38ba5/rtl`，聚合 SHA256 `e9f38ba5f55b770549cbd5c6361093e48e622a2b4e56a0ea7f58b9a935c612f8`，core `1299ea35e945350fce4b888ab0780cacc8a67ea2309544f60cb3549593e2f2b4`。它只带 CMPXCHG8B `m64` 单笔 `size=3` 修复，**尚未合入批次4A，也不是新的总冻结**。与 `final_251c67c5` 比较：两边同为14个 RTL 文件，10个逐字节相同；只变4个：`xianli32_pkg.sv` `6b03773c…→1d0a3a1d…`、`xianli32_mem.sv` `e056f0a8…→e5f50996…`、`xianli32_core.sv` `cfb82008…→1299ea35…`、`xianli32_bringup_ram.sv` `46241e7f…→02d2c8dc…`。全部证据路径与哈希在 `results/cmp8_e9f38ba5_independent_manifest.txt`。
- **核心旧四组独立实跑 73/73**：对 cmp8 只读 RTL 重新编译并运行，`results/cmp8_e9f38ba5_m1.log` 12/12、`_m2.log` 37/37、`_pm.log` 14/14、`_irq.log` 10/10；日志内嵌 cmp8 路径与 core 哈希。没有引用设计侧自测数据。
- **SoC 与外设旧套件独立实跑 131/131**：在 cmp8 快照上重新编译 SoC 黑盒监控台，`results/soc_b_cmp8_e9f38ba5_build.log` exit 0；`_t1.log` 35/35覆盖8254定时/PIC IRQ0/EOI与周期边沿，`_t2.log` 51/51覆盖16550发送/FIFO阈值中断，`_t3.log` 40/40覆盖接收与RDA中断，`_obs_moffs.log` 5/5；合计131/131，均用独立外设/指令期望与逐周期重放核对。新增 `size=3` 请求与旧1/2/4字节路径并存，含修改后 `xianli32_bringup_ram.sv` 的 SoC 未见回归。
- **hotfix 定向 54/54 在新候选复跑**：复制旧工具到 `verification/prep/batch2/cmp8_rerun/{width_rt,o1o2_rt,d3_probe}`，只改副本的 `SNAP`/`EXPECTED_CORE_SHA` 并修正 d3 副本层级；原 `final_rerun` 不动。三套分别新编译、实跑并过检查器：宽项34 `results/cmp8_e9f38ba5_width34_rerun.log`、O1/O2十项 `_o1o2_rerun.log`、D3十项 `_d3_rerun.log`；各自 `raw/run_meta.txt` 记录 `utc_start=2026-12-18T18:05:xx+00:00`(北京时间2026-12-19 02:05)、cmp8 RTL 路径、core `1299ea35…`、`build_returncode=0`。
- **旧 final_new 26项在新候选复跑 26/26，并发现验证台兼容缺口**：首轮复制台只按旧逻辑用 `wdata` 写低4字节、完全不消费 `wdata_hi`，导致 `new_08_lock_cmpxchg8b_both` 实测25/26：`ZF=1`、低双字查回`11223344`正确，高双字仍为旧`05060708`而期望新`55667788`。对照 cmp8 `CONTRACT.md`/报告的单笔 `size=3` 契约为合法8字节写，且在 `verification/prep/batch2/cmp8_new/tb_width_rt.sv` 副本中改为同一时钟沿提交 `wdata` 低字与 `wdata_hi` 高字后重跑；`new_08` 原始 `T 9` 实得 `EDI=55667788`，全套 `results/cmp8_e9f38ba5_final_new26_rerun.log` **26/26**。这是验证观察台旧契约漏写高字，不是RTL新回归；旧 `final_new/tb_width_rt.sv` 未改；首轮失败摘要被同副本复跑覆盖，未单独保存红日志，现象以本次会话记录和旧台源码为据。另54项原观察台不含成功的 `size=3` 数据写，故无需改台即全过。
- **结论口径**：验证侧对只读隔离候选 cmp8 的独立结论为：首轮定向6/6、核心旧套件73/73、SoC/外设131/131、定向54/54、旧探针26/26，本次分层合计 **284/284**，足以支持把它作为可合并的 CMPXCHG8B 修复候选；是否合入由设计/集成决定。**它不是批次4A的验收，没有声称4A已合并；也不是整M2、Ring3/分页、真实Linux、随机差分或FPGA完成。** 此前 final_251c67c5 的204/204与v3.2的6/6仍是各自历史对象记录。

### 0.13a v3.2 历史：CMPXCHG8B 候选快照首轮独立定向 6/6，旧冻结快照结论保留(2026-12-19 02:06)

- 对象仅为只读候选 `snapshots/xianli32_cmp8_e9f38ba5/rtl`，验证侧重算116文件零不匹配，聚合摘要 `e9f38ba5…3c612f8`、core `1299ea35…2f2b4`；见 `results/cmp8_e9f38ba5_snapshot_check.log`。它只比最终快照多 CMPXCHG8B 精确性修复，4A 未并入。
- `prep/batch2/cmp8_rt/` 独立六探针 **6/6 PASS**：对齐相等成功单笔 `size=3,be=F,write=1,wdata=DEADBEEF,wdata_hi=CAFEBABE` 并回读新值；唯一原子写响应 `err=1` 时该笔高字也零提交，RAM 两旧双字保持，`#MC` vec18 err0 保存EIP指向 `cmpxchg8b`，无该指令提交、无栈/寄存器副作用；未对齐 `[0x5041]`/`[0x5043]` 相等与不等均发总线前 `#GP(0)` 零读零写零提交；`[0xFFFFFFFC]` 越界 `#GP(0)` 全程零总线；对齐不等零写、清 ZF/CF、EDX:EAX 装旧值且不再保留旧 EDX:EAX。完整断言 `results/cmp8_e9f38ba5_independent.log`，原始 stdout `results/cmp8_e9f38ba5_raw/`，细节与自纠在子目录 README。
- 口径：这轮是**只读候选的六条定向复核**，不是在该候选上重跑了 M1/M2/PM/IRQ 全套，不把设计侧25项/156 checks当作独立证据，不宣称综合、上板、4A、Ring3或Linux。此前 v3.1 最终快照 204/204 与54/54定向仍是对当时对象的历史结论，不被本轮覆盖也不外推到本候选。首轮台的`size=3`未同步、错误注入误中setup、探针hex格式和检查器手算误判均属验证侧并已纠正，无本轮RTL缺陷主张。

### 0.13 v3.1 历史详情：最终合并快照独立验收与新增真实模式探针(2026-12-19 01:21–01:45)

**冻结对象。** 只读 `snapshots/xianli32_final_251c67c5/rtl`，`SNAPSHOT_INFO.txt` 声明的聚合 SHA256 `251c67c52f5c9aa715da43dc4e82397f772af92247d53b9482d73a69bf809e6b` 即 `SHA256SUMS` 字节的哈希；验证侧重算14份 RTL 全部匹配，core=`cfb82008edc647626466af700cdd06bc5a39908f8de5af377ce71b32d19c7ef5`。所有新证据的路径与 SHA256 见 [`final_251c_independent_manifest.txt`](../verification/results/final_251c_independent_manifest.txt)。不改 RTL，不读批次2/3私有工程，不把设计侧自测当独立结果。

**旧回归及外设在最终快照独立重编实跑。**

- 核心四组共 **73/73 PASS**：`final_251c_m1.log` 12/12、`final_251c_m2.log` 37/37、`final_251c_pm.log` 14/14、`final_251c_irq.log` 10/10，日志内嵌 core 哈希。
- SoC 独立重编后 **131/131 检查通过**：`soc_b_final_251c_t1.log` 35/35(PIC/PIT)、`_t2.log` 51/51(UART 发送/FIFO)、`_t3.log` 40/40(UART 接收)、`_obs_moffs.log` 5/5(A3观察)，均内嵌最终只读路径与哈希。
- hotfix 定向测试在新副本复跑：`prep/batch2/final_rerun/width_rt` 宽/D1/D2/D3 **34/34**；`o1o2_rt` 保护模式标志与装段 **10/10**；`d3_probe` **10/10**；共 **54 项通过**。D3 复跑初版生成器只产34标签，恢复原10个 d3 标签合并44项后实跑10/10；这是验证脚本拼装错误。wid/O1O2 原始结果及脚本见各目录，旧 hotfix1 日志仍作为历史，不计作最终快照。

**新增独立真实模式探针 26/26。** 取证资产 `verification/prep/batch2/final_new/`，最终 `results/summary.txt` 及逐探针 `raw/*.log`，说明与未覆边界见该目录 `README.md`。生成器用 NASM 产生实际镜像，检查器全为手算/冻结契约，不取 DUT 输出为期望。首批13条覆盖：CPUID 叶0/1/高叶0（保留/改写与 EFLAGS 不变）；CMOV32 真/假与 CMOV16 高低半保留、CMP 后全链 EFLAGS 不改；LOCK XADD/ADD/INC32 结果与六标志；LOCK CMPXCHG32 相等/不等、ZF、EAX/内存/源寄存器关系；LOCK CMPXCHG8B 相等写64位并由读回寄存器见证、不等 EDX:EAX←旧64位且内存不改；非法 `LOCK NOP`、`LOCK ADD EAX,ECX` 精确 #UD、无提交和寄存器/标志无副作用；FS/GS 16/32 位压栈、pop及选择子零扩；LFS EBX/LGS ECX/LSS EBP 成功装载偏移与 FS/GS/SS；XLAT 查表得 EAX=112233A5、高24位保留。按 lead 后续要求扩到26条：new_14 带 F2/66F3 前缀的 CPUID 叶 FFFFFFFF/80000000 仍固定返回且保留 CF、不破坏内存/哨兵；new_15 SGDT/SIDT 得复位 GDTR 0:FFFF、IDTR 0:03FF，SLDT/STR 写选择子零并保留高16；new_16 CR2 往返、合法 CR3 源 0x1234501F 读回 0x12345018、CR4=0x48 往返；new_17 LMSW AX=8 后 CR0=60000018、CLTS 后 60000010；new_18 DR0..3 写读回及 DR6=FFFF0FF0/DR7=00000400；new_19 CR4.DE=0 时读 DR4 精确 #UD(6,0)；new_20 两次 RDTSC 严格递增且非零、不改 GPR 哨兵/EFLAGS(0x46)；new_21 写 CR3 源含 bit11:5=1 精确 #GP(13,0)且无提交/无副作用；new_22 CR4.DE=1 读 DR4/DR5 分别得 DR6/DR7 默认值；new_23..26 CPUID 叶2/7FFFFFFF/40000000/80000001 按非0叶固定返回并保留 CF/哨兵。自纠留证：首轮13中 new_05/new_12 为检查器/编码错误；扩到21条首轮17/21，new_16 原探针写入非法 CR3 值，实际 #GP 与合同一致，原日志归档为 `incidents/final_new_new16_bad_probe_cr3_reserved.log`，改合法源验证掩码并单列 new_21；new_17/new_20 为手算期望/掩码漏算固定位，修检查器后全绿。未按 RTL 输出回填期望，未改 RTL。

**已覆 / 未覆与边界。** 在最终快照上真实实跑的是上述旧四组、四场景外设、54 项 hotfix 定向及26项新增真实模式探针；不把这些数字相加冒充全指令集。新增26项全部是真实模式定向；系统指令只覆盖 SGDT/SIDT复位值、SLDT/STR、CR2/3/4合法往返与CR3保留位#GP、DR初值/存储/DR4门控及DE=1读别名、LMSW/CLTS、RDTSC递增与状态保持。仍未覆保护模式 LFS/LGS/LSS 故障/类型/特权回滚、INS/OUTS 权限/计数/回滚、CMOV 内存源故障、LOCK 全指令集/对齐/总线锁/中断延迟、CMPXCHG8B 高 dword 故障非精确边界、完整 CPUID 2^32 输入、SGDT/SIDT保护模式装载与截取、LLDT/LTR/VERR/VERW、LAR/LSL、SMSW、CR0/CR1/5-7写入异常、DR写入别名与保留位、MSR0x10、INVLPG、保护模式异常提交原子性。批次2/3预研模型自测(见 `prep/README.md`)只证明独立模型自身运行，不是硬件通过。**对外只称最终合并快照的指定独立定向回归通过，不是整项 M2/M3 完成、不是 Ring3/分页/Linux/综合/上板。**

### 0.12 v2.3 历史：热修复快照独立全量复验(2026-12-19 00:50–00:58；修复旧红结论)

**输入与证据隔离。** 设计交付并经 root 只读归档的正式冻结对象为 `C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_hotfix1_3222f173\rtl`，快照说明的 `manifest_sha256=3222f1735247d9ee5e551d2be79d9eed5579f454af822f8ac0d2bbc4b342cc22`。验证侧实际重算 14 份 RTL 文件 SHA-256，与快照 `SHA256SUMS` 逐项相等；核心 `xianli32_core.sv`=`b09e122147b72f2950c6e4234cf574ea6c6184d3899d0a8deec3d0630e674efa`，译码器 `xianli32_decoder.sv`=`54e841d8066b8df64997e582a1ce37fe8262e2fddcb42c7e231db0b3fc4394dd`。全部复验只读冻结归档，不读后续主树或批次2/3私有工程；工具链未装新软件。逐文件与日志哈希清单见 [`hotfix1_independent_manifest.txt`](../verification/results/hotfix1_independent_manifest.txt)。0.11 描述的 D1/D2/D3/O1/O2 失败是 **fa69 旧快照**上的真实历史；本节只在 hotfix 1 上给出修复后的复验结果，两者不混算。

**独立全量回归实测（新日志，旧 fa69 证据保留）。**

| 组别 | 冻结 hotfix 1 实跑结果 | 证据 |
|---|---|---|
| M1 最小取指执行 | **12/12 PASS** | `verification/results/hotfix1_m1.log` |
| M2 实模式/保护模式指令纵切片（含批次1新增七组） | **37/37 PASS** | `verification/results/hotfix1_m2.log` |
| Ring0 保护模式窄切片 | **14/14 PASS** | `verification/results/hotfix1_pm.log` |
| 外部可屏蔽中断 A 片 | **10/10 PASS** | `verification/results/hotfix1_irq.log` |
| SoC 外设集成（PIC/PIT、UART 发送/FIFO、UART 接收、A3 观察） | **35/35 + 51/51 + 40/40 + 5/5 = 131/131** | `verification/results/soc_b_hotfix1_t1.log`、`_t2.log`、`_t3.log`、`_obs_moffs.log` |
| 宽度/D1/D2/D3 定向复验 | **34/34 探针 PASS** | `verification/results/hotfix1_width34_ext.log`；原始日志在 `verification/prep/batch2/hotfix1_rerun/width_rt/raw/` |
| D3 选择子错误码扩展（RPL1/2/3、TI/LDT、null、合法与 #UD 对照） | **10/10 PASS** | `verification/results/hotfix1_d3_ext.log`；`verification/prep/batch2/d3_probe/results/` |
| O1/O2 扩展矩阵（见下） | **10/10 探针 PASS** | `verification/results/hotfix1_o1o2_ext.log`、`.json`；原始日志在 `verification/prep/batch2/hotfix1_rerun/o1o2_rt/raw/` |

四组旧核心回归合计 **73/73**；独立定向探针新增部分共 34+10+10=**54 项通过**，SoC 四场景 **131/131 项检查通过**。M1/M2/PM/IRQ 日志均内嵌核心 SHA `b09e1221…0e674efa`；四份 SoC hotfix 日志内嵌快照全路径和同一核心哈希。SoC 由 `verification/tools/soc_b_soc.py` 指定 `--rtl-dir snapshots/xianli32_hotfix1_3222f173/rtl --log-prefix soc_b_hotfix1` 在隔离构建目录重编观察台后实跑，未改旧日志。模型/探针自测只防金标自身错，不计作硬件通过。

**等待下一份设计冻结哈希期间的独立模型自测。** 2026-12-19 01:01 本地以 `python -B -X utf8 verification\prep\run_model_selftests.py` 重跑六个套件，全部返回码0；详细表与边界见 `verification/prep/README.md`，输出在 `verification/prep/_selftest_logs/`。atomic `5/5 test groups, 2055 checks`（120条编码草案65合法55UD，未经外部汇编逐条核验）；cpuid `56 unittest`（虚构夹具与检查器，不是设计应答金标）；io `29/29,657 checks`、xlat `18/18,300 checks`；segments `35 unittest`；system `47 unittest`（默认策略全部 unresolved，不是分页/TLB或支持声明）。这些是纯 Python 模型自测，不是 RTL 实跑，也不改变 hotfix 1 的验收范围；设计新批次冻结哈希到后再按独立快照验收。

**旧红项修复复验结论（逐项对冻结条款）。**

- **D1 已修复。** 实模式 `66 8C` 四例实测 EAX/EBX/ECX/EDX=`00008A5C/00009B6D/0000F000/00002468`，保护模式六例 `00000010/00000020/00000030/00000038/00000010/00000008`，均按契约零扩展 32 位目的；`MOV AX,Sreg` 16 位目的仍保留原高半，内存目的仍只写 2 字节。
- **D2 已由自选契约明确并修复。** 快照 `CONTRACT.md` D2 明文：该核选择 32 位 GPR 目的 `SMSW` 时零扩展 `CR0[15:0]`，高半是自选契约而非通用 IA-32 强制。实测 `rm_02` 的 `SMSW EAX` 在 CR0 混合值低16=`002E` 时 EAX=`0000002E`（不再残留 `FFFF`）；`pm_01` 得 `0000002D`；16 位 `SMSW AX` 只改低16；实模式带 `66` 的32位 GPR 目的 `rm_06` EAX/EBX/ECX/EDX 得 `00008A5C/00009B6D/0000F000/00002468`。
- **D3 已修复。** 保护模式 `MOV DS,AX` 的 RPL3 选择子 `0013` 实际交付 `#GP` vector13、错误码 `00000010`（旧为 `13`）；扩展 `d3_*` 十探针检查 RPL1(`0015`)、RPL2(`0016`)、RPL3(`0017`) 的错误码低两位清零，LDT/TI=1 `000C/001F`、null selector、合法 `0018` 及 #UD 无错码对照；不靠将任意立即数全部掩码通过。`pm_11`（代码段装栈）按 O1/D3 实测 `#GP` vector13 err=`00000008`。
- **O1 已修复。** P1 只读数据 `MOV SS,AX` 现为 `#GP` vector13 err=`00000050`，handler EBX=0x50，SS 保持0010，后续 ECX 哨兵保留，ESP=7F0，saved_eip=f058；P0 合法可写数据的对照仍为 `#SS` vector12 err=`00000048`，saved_eip=f058。扩展 `o1c` 以选择子`0023`在 CPL0测试 RPL≠CPL，实测 `#GP` vector13 err=`00000020`、EAX=0x23、SS仍0010，验证 O1/D3 与不提交。
- **O2 已修复，并补保护模式 LMSW 矩阵。** 复位源 `000D`：实模式 `LMSW AX` 后提交 CR0=`6000001D`、SMSW EBX=`0000001D`。独立新增六个保护模式探针分别从 CR0=`60000011` 起：源 `0002→60000013`、`0004→60000015`、`0008→60000019`、`000F→6000001F`、`0000→60000011`、`FFFF→6000001F`；各例提交 CR0 与手算全等，SMSW EBX 零扩低16=`0013/0015/0019/001F/0011/001F`。验证 MP/EM/TS 对应源 bit1/2/3、ET只读1、PE置位后粘滞不可清、源保留/高位被忽略且 CR0[31:16] 保留 `6000`。注意 `SMSW` 只能读低16位，CR0 高16保留由提交 trace 的 cr0 字段验证，不能拿 SMSW 回读高半。

**本轮纠正的三处验证侧错误（均未回填 RTL 或放宽正确掩码）。**

1. PM 首次在 hotfix 实跑为 12/14，两条红是独立 `pm_ref.py` 的 `_far_code_target` 仍按旧行为把原始 selector(含 RPL) 放入 #GP/#SS 错误码，而冻结 D3 已明确 `selector & ~3`。先保留失败输出到 `verification/results/incidents/hotfix1_pm_pre_contract_sync_12of14.log`，再按契约修正模型与模型自测中的 `0x000B/0x0009` 等错误码期望为 `0x0008`，重生成后仅 `T-PM-009/010` 两份 golden 哈希变化，其余12份不变，最终14/14。这是模型随明确契约同步，不是按 DUT 改答案；旧 oracle 证据在事故记录中。
2. 热修复副本 `width_rt` 首次仍沿用旧 oracle 把 `pm_11`(代码段装入 SS)期望成 `#SS` vec12 err08，已过期；按快照 O1/D3 改为 `#GP` vec13 err=`00000008` 后才判34/34。原始宽34 `raw` 已保留且未重跑，属按新契约修正模型，不是把 RTL 红改绿。
3. O1/O2 扩展检查器初版曾把 `SMSW EBX` 期望误写为全 CR0(如 `60000013`)，导致六条假红；实际硬件 CR0=`60000013…`、EBX=`00000013…`，RTL 正确。根因是 `SMSW` 为机器状态字的低16位，寄存器目的零扩展只把该16位扩成32位，不泄露 CR0 高半。还曾把生成标签地址猜成 `f00a`，NASM 列表证实 `lmsw ax` 在 `f053`、`smsw ebx` 在 `f056` 后修正。两处均改独立检查器，最终10/10，未改RTL、未回填期望；详见 `prep/batch2/hotfix1_rerun/o1o2_rt/README.md`。

**范围与仍未做。** 本节只证明该 frozen hotfix 1 快照在所列定向场景的回归与修复复验通过；**不是整项 M2 关闭，不是全指令集/权限矩阵验证完成，不是 Ring3、分页、TLB、自修改代码、真实 Linux 已通过，也不是综合/时序/上板通过。** 下一步仍是把独立预研模型(cpuid/atomic/segments/io/system)在各自契约冻结后生成可执行向量；推进 Ring3/TSS、CR0/CR3/分页与缺页、TLB shootdown 与自修改代码、外部中断/异常全矩阵、可复现随机差分，以及综合资源预算/FPGA bring-up。旧 v2.2 以下为历史。

### 0.11 v2.2 历史快照：批次2预研红日志与待冻结模型(已被 v2.3 hotfix 复验取代，2026-12-19 00:34–00:42)

**这一节不改写批次1的验收结果，只记录同一份只读冻结快照上的新增独立实跑和预研资产。** 输入仍是 `snapshots\xianli32_batch1_fa69\rtl`，核心 SHA256 `8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499`，不是主树后续开发中的批次2/3代码。新增探针和期望全部在 `verification/prep/` 下自编；不读取 DUT 输出作期望、不回填。探针用 Verilator 重编独立观察台，实际发出机器码并比对逐提交事件、寄存器和异常帧。下列 FAIL 都是在这份快照上实跑得到，尚未在修复快照复验；对外只能说批次1旧回归 73/73、SoC 场景 131/131 通过，同时新增定向暴露了下列问题，不能再说核心宽度行为全绿。

**宽度与段选择子定向：34 个探针，手写判定 766 项，31 PASS / 3 FAIL。** 资产 `verification/prep/batch2/width_rt/`，复跑与逐项说明见其 `README.md`，原始记录 `raw/34探针.log` 与 `raw/run_meta.txt`，汇总 `results/summary.txt`。其中只有 Verilator 构建和模拟约 10 秒，未跑综合/上板。

| 编号 | 实跑观测 | 归因与依据 |
|---|---|---|
| D1 真 RTL 缺陷：`8C /r` 写 32 位通用寄存器未零扩展 | 实模式 `66 8C E0/EB/C9/C2` 依次得 EAX/EBX/ECX/EDX=`FFFF8A5C/FFFF9B6D/FFFFF000/FFFF2468`，手算应 `00008A5C/00009B6D/0000F000/00002468`。保护模式默认 32 位 `8C D8/C3/E1/EA/D6/8C F0` 得 `FFFF0010/FFFF0020/FFFF0030/FFFF0038/FFFF0010/FFFF0008`，应 `00000010/00000020/00000030/00000038/00000010/00000008`。 | 现代 32 位 x86 写 r32 应把 16 位段选择子零扩展；本核 `docs/isa_gap_audit.md:106` 也声明采用这一“寄存器目的零扩展至 32 位”的现代明确契约，并误称 RTL 已一致。实际译码器 `rtl/xianli32_decoder.sv:310-313` 强制 `WIDTH_16`，核心 `rtl/xianli32_core.sv:1384,257` 只写低半，旧高半残留。16 位目的 `rm_05/pm_05` 正确保留高半；内存目的恒写 2 字节、奇数地址哨兵等正确。 |
| D2 文档失实；不是已证实的通用 x86 违规 | `SMSW AX`、`SMSW mem16` 与 66 形态长度/字节数正确；`SMSW EAX` 等 r32 形态实测保留旧高半(如 `FFFF002E/FFFF002D`)，未清零。 | Intel 对 r32 目的高 16 位记为未定义，故 runner 按只断言低 16 位与其余寄存器不受影响判 PASS，不把某一种实现当通用规范去否掉另一种。但 `docs/isa_gap_audit.md:104` 写“当前 RTL……效果为清零高 16”，`106` 又把 SMSW 与 8C 一并描述为一致，与本快照实跑不符。若本核确实选择高位清零作为更窄的自定契约，当前实现属自选契约偏差；若允许保留，则应更正文档陈述。二者不能混为普遍违规。 |
| D3 真 RTL 缺陷：通用保护错误码未掩掉选择子低两位 | 保护模式 `MOV DS,AX` 源选择子 `0x0013`(RPL3) 实测 `#GP`(vector13)、has_error=1、saved_eip=f058、DS 仍0010、EAX=13、后续指令未执行，但错误码=`0x00000013`(handler EBX=0x13)；应 `selector & 0xFFFC = 0x10`。 | x86 #GP 选择子错误码低两位必须为 0。`rtl/xianli32_core.sv:2497-2498` 用 `{16'd0,sel}` 未清 RPL 位；段加载多处 raise 需统一核对是否同类。`verification/ref/pm_ref.py:374-407` 的独立模型也曾用 `& FFFC`，本次先按 ISA 手算定位，不按 DUT 改期望；修复后须回归 RPL1/2/3、null 选择子等，不得粗暴把所有错误码立即数都掩掉。 |

其余宽度探针全部 PASS：SMSW 到 AX、16 位目的内容；SMSW/8C 到内存恒 2 字节且不破坏相邻哨兵；8E 源只读低 16 位且不改源；FS/GS 实模式基址真实寻址；保护模式五段含非零基址的合法装载与真实寻址；非法保留/寄存器/`/5` 等编码的 `#UD` 无提交无副作用；present=0、类型合法/非法与栈段的常规失败路径。边界是实模式与 ring0、平坦代码段、DPL0 描述符，未覆盖 ring3 全部检查。

**O1/O2 独立红日志。** 为满足“缺陷须有冻结快照实跑证据”，在 `verification/prep/batch2/o1o2_rt/` 重写最小定向探针并实跑；两份下级 runner 因认证失败未产出，改由验证负责人直接完成。目录内 `README.md` 有逐位推导、命令、原始日志 SHA256；`results/summary.txt` 与 `observed.json` 为检查器实测判定，三探针 **1 PASS / 2 FAIL**，检查器退出码 1 即真失败。只读核心哈希每次 runner 核对仍为 `8be022b7…feb499`。

| 探针 | 实测(原始日志) | 应然与结论 |
|---|---|---|
| `o2_lmsw_000d` | `raw/o2_lmsw_000d.log` 复位 CR0=`60000010`；实模式 `B8 0D00; BB FFFF; B9 FFFF; 0F01F0(lmsw ax); 0F01E3(smsw bx); F4`。第5行提交 trace CR0=`0000001E`；第6行 EBX=`0000001E`；调试口 D10/D3 同值。 | **FAIL，真 RTL 位错位。** Intel LMSW 把源低四位写入 CR0[3:0]，ET(bit4)固定1，不清高位。AX=000D 低四位 `1101`=PE1/MP0/EM1/TS1，期望低16=`001D`、按保留复位高位全值=`6000001D`。实测 `1110`=PE0/MP1/EM1/TS1：PE/MP反序，EM/TS只是偶然同位。根因 `rtl/xianli32_core.sv:2131-2132` 拼接为 `{16'd0, cr0[15:4], oldPE|src[0], src[3:1]}`：`src[3:1]` 落低3位、`oldPE|src[0]` 落bit3，且高16被常量清零。低四位错已足以判红；高16被清是另一种可能被文档化的简化，须由设计明确契约，不能拿高位争议掩盖低位反序。 |
| `o1_mov_ss_present_readonly` | `raw/o1_mov_ss_present_readonly.log` 第20行 `E 19 12 00000050 1 0000f058`：vector12、err=0x50、has_error=1、saved_eip=f058；SS前后仍0010，后续 ECX=24681357未执行，EBX=0x50，ESP=7f0。 | **FAIL，真 RTL 异常分类错误。** ring0、GDT index10 sel0050 = P1、S1、type0000(只读数据)、DPL0。Intel MOV Sreg 装载 SS：present但类型不是可写数据段应 `#GP(selector)` vector13 err=0x50，只有合格描述符 present=0 才 `#SS(selector)`。根因 `rtl/xianli32_core.sv:2513-2517` 把 present=0 与类型非法合并进 `EXC_SS`。 |
| `o1b_mov_ss_not_present_control` | `raw/o1b_mov_ss_not_present_control.log` 第20行 `E 19 12 00000048 1 0000f058`，SS仍0010，后续未执行。 | **PASS 对照。** present=0、可写 data sel0048 确实应为 `#SS(0)` vector12 err=0x48；证明 #SS 路径本身没坏，O1 错在把“present但不可写”也送进 #SS。 |

证据哈希(SHA256)：`raw/34探针.log` 及其余宽度原始日志见 `width_rt/README.md`；`raw/o1_mov_ss_present_readonly.log`=`a76a8bc34363894ef553820ffe4c382420d0e9357c0b2780145be62d1ffa92a1`，`raw/o1b_mov_ss_not_present_control.log`=`231d387e329e6e102c7a574f72aac780b4545171c0917c35924420b2afef715f`，`raw/o2_lmsw_000d.log`=`3d98a36e0a59d73da7d9fef04ce56008ed5c885f8d81378f487068fcdf637a75`。以上实跑结果与静态根因已同步设计负责人；旧批次1日志、旧黄金和失败事故档案均未覆盖。等待设计修复的**新完整快照哈希**再全量复跑；不能把旧快照上 73/73 当作已包含这些新探针，也不能在未实跑前写修复通过。

**预研资产(只完成独立模型/向量/手算自测，不是硬件通过)。** 以下均未对主树新 RTL 实跑，只供冻结契约后生成黄金与定向验收；全部位于 `verification/prep/`：

- `batch2/width_rt/`：上述 34 实跑探针，已对冻结快照执行。
- `batch2/o1o2_rt/`：上述 O1/O2 实跑红日志及 PASS 对照。
- `batch2/cpuid/`：`cpuid_contract_ref.py`、`test_cpuid_ref.py` 56 测试、`README.md` 与 `golden_test_blueprint.md`。待冻结的键包括厂商串、leaf0/1 精确位、未知叶策略、LOCK 前缀对 CPUID 的非法性、序列化边界；测试值不是金标。仅草拟叶0/1及可选扩展叶，扩展叶支持由契约决定。
- `batch2/atomic/`：`atomic_ref.py`、`test_atomic_ref.py` 5组2055检查、18份手算 `hand_vectors.json`、120条手写机器码草案与 `README.md`/蓝图。覆盖 XADD、CMPXCHG、CMPXCHG8B、LOCK 白名单与失败写回等；CMPXCHG 默认全比较待确认，锁定总线周期是否可观察与非法前缀行为仍待契约。手写机器码尚未经外部汇编器逐一核验，不能当硬件通过。
- `batch2/segments/`：`segments_ref.py`、`test_segments_ref.py` 35测试与 `README.md`/蓝图。覆盖 LSS/LFS/LGS 的16/32位及失败零提交问题、FS/GS 压栈弹出等；操作数/栈地址宽度组合与失败时保留旧 SS:ESP 等策略未冻结。
- `batch2/io/`：`io_ref.py`、`test_io_ref.py` 29测试/657检查与 `xlat_ref.py`、`test_xlat_ref.py` 18测试/300检查。包含 IN/OUTS/INS、REP计数0、方向位、16位地址回绕、段覆盖、部分完成故障续跑、XLAT 仅写 AL 等；端口故障如何续跑、前缀宽容策略尚未核 RTL。
- `batch3/system/`：`system_policy_ref.py`、`test_system_policy_ref.py` 47测试、`README.md` 与 `SELF_TEST_REPORT.md`。全部覆盖项默认为未决，仅建模草案；0F00/0F01组、LAR/LSL、CR/DR访问、MSR、RDTSC/TSC 等须先冻结权限/位宽/保留位/时序与复位契约。合成页表只是夹具，不是真实 MMU；LGDT/LIDT 的66前缀 base 宽度仍列待确认；不能声称批次3已支持任何指令。

**下一步。** 设计修复并交付新的完整快照后，先核对归档与全文件哈希，再重跑 M1/M2/PM/IRQ 旧全套与 width/O1/O2 及 D3 扩展定向，更新验收清单；别在移动主树或未冻结私有工程上提前宣布通过。预研模型随后按冻结契约实例化，重点仍是批次2真实保护模式/分页/中断精确性、Ring3、自修改代码与真实系统启动，范围没有因本轮模型自测而扩大。

### 0.10 v2.1 历史快照：批次1冻结核心独立验收与失败归因校正(2026-12-19 00:20–00:26)

**冻结对象与证据隔离。** 本节只对 cpu-design-lead 交付、root 另行归档到 `C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_batch1_fa69\rtl` 的只读批次1快照负责；验收实跑使用只读归档，主树后来继续开发不算本节输入。快照清单 `build/c190_batch1/SNAPSHOT.sha256`，合并 SHA256 `fa69af97709640351191ac4d4208a9bb2b17991aabba4eb58b68e63873a47444`；核心 `rtl/xianli32_core.sv` SHA256 `8be022b7ce3e187c0512787f6a4a11ba9f4ef3766d6a6b4331e7fd2ff3feb499`，译码器 `rtl/xianli32_decoder.sv` SHA256 `1c218ba697f713f25f99052d2e77324f0e7368cc5aaf3374c0acc705bba46b18`(全路径与时间见日志)。此前 `d879/e102` 的 61/61 与 `7c` 候选的中间结果保留为历史，不与本快照混算。批次2、3仍在设计侧私有工程，未冻结、未验收。

**独立全量回归实测。** 四组运行器都带哈希核对并写新日志，不覆盖旧证据：

| 组别 | 独立结果 | 归档日志 |
|---|---|---|
| M1 最小取指执行回归 | **12/12 PASS** | `verification/results/m1_batch1_fa69_rtl_vs_golden.log` |
| M2 实模式与保护模式指令纵切片扩展回归 | **37/37 PASS** | `verification/results/m2_batch1_fa69_rtl_vs_golden.log` |
| Ring0 保护模式窄切片 | **14/14 PASS** | `verification/results/pm_batch1_fa69_rtl_vs_golden.log` |
| 外部可屏蔽中断 A 片 | **10/10 PASS** | `verification/results/irq_batch1_fa69_rtl_vs_golden.log` |

合计 **73/73 定向用例通过**；每个用例的事件数、寄存器和访存差异以日志为准。M2 在旧 30 条基础上新增独立编写的 `T-M2-031` 至 `T-M2-037`，日志中的实际用例为：`031` 全部条件的 CMOVcc、`032` CMOVcc 的位宽与源形态、`033` ENTER/LEAVE 深度与宽度(含帧链、16/32 位、嵌套字节掩码与回绕)、`034` LOOP/LOOPE/LOOPNE/JCXZ 计数边界与不改标志、`035` 近间接 CALL/JMP 的寄存器/内存形式与压栈返回地址、`036` 合法多字节 NOP 零副作用、`037` 非法多字节 NOP 异常。`verification/ref/m2_ref.py` 的 20 条自测与 `test_batch1_ref.py` 的 6 组手算向量通过，仅用作模型自查，不计入硬件通过数；所有批次1新金标由独立模型生成，未用被测提交回填。SoC 侧下级在相同只读快照用自编黑盒监控台重跑，三组外设场景 **131/131**：`verification/results/soc_b_fa69_t1.log` 为 `t1 35/35`(PIC/PIT)，`soc_b_fa69_t2.log` 为 `t2 51/51`(UART 发送/FIFO)，`soc_b_fa69_t3.log` 为 `t3 40/40`(UART 接收)；`soc_b_fa69_obs_moffs.log` 为 `A3` 复现观察 5/5，无缺陷 FAIL。四份原始日志与哈希见批次1验收清单。范围仍只称**批次1冻结快照上的定向验证通过**，不是整项 M2 关闭，更不是 Ring3、分页、真实 Linux 或全功能外设已通过；未跑综合/时序/上板。

**必须保留的失败归因校正。** 验证中途确有红色输出，但性质不同，原始工具输出已从会话记录原样取证到 `verification/results/incidents/`，逐条说明见其 `README.md`。第一，`T-M2-018/019a/b/c` 的旧差异只在逻辑 AND 后的 AF 位：这是 x86 未定义位，我们的模型曾按旧 AF 保留并强制比较，属独立模型过度约束的假阳性，修模型及掩码后转绿，不能写成已确认 RTL 缺陷。第二，`T-M2-020` 的 LAHF(9F) 曾被错报 RTL 缺陷：LAHF 写 AH 而非 AL，模型与测试初值(令 AH 已等于结果)写错，RTL 语义本来就对；已向设计负责人和上级明确撤回，未要求改 RTL，并重写为 AH 初值不同于结果、固定 bit1 与各标志均可观察的手算向量。第三，中间模型一次错误重构曾令 24/30，经过旧用例报警后纠正，不是设计回归。上述失败日志是历史证据，冻结快照最终结果以本节 73/73 为准；之前口头汇总若把前两项归为真实硬件缺陷，应据归档原文更正。真缺陷仍以有修复对照与精确向量者为准(如旧核心保护模式测试记录的软件门错误码)。

**下一步。** M2 验证继续覆盖已实现未执行的操作码形态与宽度风险(含 SMSW、8C/8E)、更宽的保护模式/中断/异常矩阵；后续 QEMU i386 解释器差分只在固定版本镜像上交叉，不替代独立模型。Ring3、分页、真实线请求的自修改代码与 TLB 刷新、PIC/PIT/UART 边界、NMI、可中断 REP、综合资源/时序与板级调试仍按下文计划推进，不得用 73/131 外推完成。

### 0.9 v2.0 历史快照：A3 修复回归、SoC B 片与操作码覆盖审计(2026-12-18 23:56)

**快照与边界。** 设计侧修复 `A0-A3` 直接偏移搬移(`D_MOFFS`)后，独立回归针对新译码器 `rtl/xianli32_decoder.sv` SHA256 `d87900b3555cf746171ce808c6da85bd1c2eebc4c8e948241dd71de6cb01719a`、核心 `rtl/xianli32_core.sv` SHA256 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`。完整哈希、配套 RTL 与产物见 `verification/results/snapshot_d879_regression_manifest.txt` 和各新日志内嵌记录。旧 `e102` 译码器日志保留为历史，不覆盖。本节结果只对这份快照和列出的定向用例负责；设计侧宣布暂停改动 RTL 不等于功能冻结或整项里程碑通过。

**独立回归实测。** M1 最小子集 12/12、M2 实模式指令纵切片 25/25(含新增 `T-M2-016` moffs 装入/存储与 `T-M2-017` MOV/ModRM 形态审计)、Ring0 保护模式窄切片 14/14、外部可屏蔽中断 A 片 10/10，合计 **61/61**。证据：`verification/results/m1_d879_rtl_vs_golden.log`、`m2_d879_rtl_vs_golden.log`、`pm_d879_rtl_vs_golden.log`、`irq_d879_rtl_vs_golden.log`；三组缺陷门禁见 `moffs_d879_defect_gate.log`。日志 25 份模型自测/自查另算，不作硬件通过证据。

**SoC B 片外设独立实测。** `verification/tools/soc_b_soc.py` 修复脚本目录常量被测试字典覆盖的问题后，在相同新快照上重跑：定时器与 PIC `t1` **35/35**、UART 发送/FIFO 中断 `t2` **51/51**、UART 接收中断 `t3` **40/40**、moffs 存储复现 `obs_moffs` **5/5**，合计 **131/131** 检查通过；原始摘要 `verification/results/soc_b_d879_summary.log`，四份日志内嵌全量 RTL/ASM 哈希。此前 `e102` 译码器 `/archive_e102_before_moffs_fix/` 与 moffs 预期 FAIL 1/5 保留，不能用新结果抹掉缺陷历史。验证侧未修改 `sim/`、RTL 或 `C:\Tools\z86_pc_minimal`。

**操作码覆盖审计(独立验证资产)。** `verification/tools/audit_opcode_coverage.py` 从源码显式分支人工抄录允许表，并只统计 61 份独立 expected/golden 的原始提交字节，不读取 RTL 输出作期望。快照 `d87900b3` 下：允许表 210 个主操作码位置、59 个 `0F` 次字节位置；2612 条提交事件出现 142 个主操作码(67.6%)、41 个 `0F` 次字节(69.5%)；未出现允许表外编码，无畸形指令字节；已实现但未被独立期望执行的有 68 个主操作码位置与 18 个 `0F` 次字节位置。**这是顶层字节刺激覆盖，不是指令形态覆盖率**：`FF` 出现过不代表缺失的 `/2 /4` 存在，也不证明 ModRM、位宽、前缀和组子功能齐全。

**审计确认的缺口。** 主表 245 个非前缀位置中 35 个无解码路径：`FF /2 /4`(以及 `/3 /5`)间接控制转移、`60/61`、`C8/C9`、`E0-E3`、`C9` 等基线指令，`C4/C5`、`6C-6F`、`F1`、`9B` 等；另有 x87 八字节、非架构 `SALC` 与 `F0 LOCK`。`F0` 无条件 `#UD`，连合法 `lock add [mem],reg` 也拒绝，是确认的合法编码误拒。`0F` 缺 `A2 CPUID`、`40-4F CMOVcc`、`1F` 多字节 NOP、`00` 组(`SLDT/STR/LLDT/LTR/VERR/VERW`)、`01 /0 /1 /7`(`SGDT/SIDT/INVLPG`)、`B0/B1/C0/C1` 原子与 `C7/1 CMPXCHG8B`、`MOV CR2/3/4` 与 `MOV DR`、`30-35` 系统/计数器、`FS/GS` 压栈、`LSS/LFS/LGS`、`LAR/LSL` 等；x87/MMX/SSE 按当前约定范围外，不能据此称完整 Linux 用户态可运行。另有两项待核对的宽度风险(非已确认缺陷)：`SMSW` 与 `8C/8E` 固定 `WIDTH_16`，需独立验证 32 位寄存器目的高半及 `66` 形态。完整表、优先级、口径限制见 `verification/isa/opcode_gap_audit.md` 与 `opcode_coverage_d879.json`；NASM 2.16.01/NDISASM 汇编探针见 `verification/isa/opcode_gap_probes.asm`、`results/opcode_gap_probes_disasm.txt`。设计侧已将相关更正同步到其 `docs/isa_gap_audit.md`。

**仍待做。** 为 68+18 已实现未覆盖位置补独立定向期望；按设计后续新哈希复跑 LOCK 合法/非法、FF 间接、CPUID、CMOVcc、PUSHA/POPA、ENTER/LEAVE、LOOP/JECXZ、多字节 NOP、XADD/CMPXCHG、FS/GS 压栈等；这些新指令的期望尚未写成 RTL 已支持。Ring3、分页、TLB shootdown、自修改代码、QEMU/真机长期交叉、覆盖率工具、总线断言、综合/时序/上板仍未完成。回归门槛与验证策略见下文 0.1–0.8 及后续章节，不能把本节的 61+131 场景通过外推为整机验证完成。

### 0.1 v1.2 历史快照(2026-12-18 22:01，已被 0.2 取代)

截至 2026-12-18 22:01，验证侧落盘内容(均在 `verification/` 下，RTL/架构文档未改):

- `testplan.json` + `tools/check_testplan.py`: 95 条、8 门、首批 10 条清单与自检，末行 `OK`。
- `isa/isa_subset.json` + `isa/check_isa.py`: M1 机器可读 ISA 子集(22 条助记符、115 条形式、16 种条件、17 个异常向量)，自检 `OK`。
- `ref/x86_flags.py` + `ref/test_x86_flags.py`: 独立整数标志模型(仅标准库)。19 项测试通过(2.6 s)：8 位 ADD/ADC/SUB/SBB/逻辑/INC/DEC/NEG/NOT 全操作数对照第二套算法，16 位 INC/DEC 全域，32 位边界笛卡尔积+固定种子随机。逻辑运算 AF 在模型/架构约定中写 0，而非 SDM 的 undefined。
- `ref/m1_ref.py` + `ref/test_m1_ref.py`: 独立 M1 参考解释器(不读 RTL、不调 QEMU/模拟库)，含内存模型、提交/异常 trace、RAM 区域签名与 #UD 最小桩。20 项测试通过(0.03 s)：12 份冻结 golden 逐字段全等与重生成字节稳定，另有手算定向断言(T001-T009/T011-T013)和保留/越界编码 #UD、短长 INC/DEC 等价、符号扩展等边界。
- `tests/m1/*.asm` (12 个带编号程序: T-M1-001..009、011、012、013；T-M1-010 不是独立 guest 程序，而由 golden 测试台对每个镜像强制逐条 trace 回放检查) + `tools/build_m1_images.py`、`tools/gen_m1_jcc_test.py`、`tools/gen_m1_expected.py`；`tests/m1/expected/*.expected.json` 12 份、`build/m1/*.bin` 12 份。T-M1-011 是 conditional 的 M1 #UD 最小桩，期望 vector=6、has_error=0、saved_eip=0xF00F、4 条提交后停机。
- `tb/tb_m1_golden.sv` + `tools/run_m1_golden.py`: 独立 Verilator 测试台与自动比较器。ROM 镜像按线性 `FFFF0000..FFFFFFFF` 装载，1 MiB 数据 RAM；打印 `TRACE/EXC/RAM/STOP` 并与冻结 golden 比 trace、RAM 两段(0x1000/256B、0x7E00/768B)及最终 GPR/EFLAGS/EIP/CR0/CR2/CR3/CS_BASE/SS_BASE。仅只读 `rtl/`，构建产物在 `verification/build/obj_m1_golden`、`verification/build/m1_rtl`。

当前 RTL 快照实测(以 `verification/results/m1_rtl_vs_golden.log` 为准，日志起止 2026-12-18 21:59:56–21:59:58；被测 `xianli32_core.sv` mtime 21:59:47、SHA256 前 16 位 `BDCD7FD94BBE36F1`，`xianli32_decoder.sv` mtime 21:57:56、`DD425470336794E7`；其余 `pkg=2B554A85D1625D82`、`dec_pkg=2550BB924CB61A6E`、`alu=77320104A34EF207`、`mem=E056F0A89A66453E`；RTL 仍在演进，重跑请刷新日志与哈希而非引用旧结论): **12 个 golden 中 4 PASS / 8 FAIL**。PASS 为 T-M1-001 复位/NOP/HLT、T-M1-008 栈/CALL/RET、T-M1-011 #UD 最小桩、T-M1-012 NEG/NOT(trace、最终寄存器/标志与 RAM 全等)。FAIL 现象分两类:

1. 取指/行边界附近停住(200k 周期无后续 commit、未 halted)，此前 trace 与 golden 全等。7 个首缺事件均为 16B 取指行的最后一条/跨行指令: T-M1-002 seq6 `f01e..f023: 66 BD BE BA FE CA`(跨 f020 行，len6)；T-M1-003 seq10 `f02e..f02f: 88 C3`(止于 f030 行前，len2)；T-M1-004 seq28 `f05e..f060: 80 EA FF`(跨 f060，len3)；T-M1-006 seq21 `f04f..f050: B0 7F`(跨 f050，len2)；T-M1-007 seq18 `f05d..f060: 66 83 C0 01`(跨 f060，len4)；T-M1-009 seq8 `f02a..f02f: 66 67 8B 6C 88 20`(止于 f030 行前，len6)；T-M1-013 seq16 `f04b..f04f: 66 8B 2E 0110`(止于 f050 行前，len5)。注意并非所有触行边界的指令都失败: 例如 T-M1-004 seq20 `f04e..f04f: B3 01` 与前序多次跨行指令已正确提交，所以不能简单断言“跨行必死”；这是取指行切换/供应握手的强线索(核对 line_valid/line_hit/imem 请求-响应时序及 PC 已在下一行时的字节供给)，根因需设计侧看内部信号确认。
2. T-M1-005 第一条真差异在 seq5 `f015: 66 0D 0F 00 00 80`(OR EAX,imm32)：期望 len=6、EAX=0x80F000FF、EFLAGS=0x86；DUT 报 len=7 且 `instr=66 0D 0F 00 00 80 66`(吞掉下一条 f01b 的 66 前缀)，EAX=0x66F000F0、EFLAGS=0x06，随后 PCs 错位(f01c 而非 f01b)并在 f03c 附近停住。需同时查 66 0D 的译码长度/指令字节组装。

上述 FAIL 是当前 RTL 的待修项(已同步 lead 转设计侧，22:00 已补发“触行边界但并非所有跨行都失败”的精确说明)，不是 golden 失败；验证资产本身的独立自测为 39 项全绿(19 + 20)，`check_testplan.py`/`check_isa.py` 自检均 `OK`。`T-M1-011` 在当前 RTL 实测通过；清单中仍标 conditional，待架构确认正式承诺后转必过。README 与本节不同处，以本节和日志为准。

已交付 M1 子集的边界: 仅覆盖上述 12 镜像实际用到的直接 uop 形式、8/32 位寄存器/标志、实模式默认 16 位控制流及 0x66/0x67 覆盖；未覆盖 16 位通用寄存器操作数、非零段选择子/段基址<<4 折算、全 16 条指令形式笛卡尔积、真实现保护模式/分页/中断/异常恢复/时序(均为后续门)。golden 的真值目前来自独立 Python 模型加手算定向断言，尚未经 QEMU 或真实 x86 交叉验证；QEMU i386 TCG 适配器、约束随机生成器、vmon、RTOS/Linux 套件、FPGA 综合报告仍未落盘。

### 0.2 v1.3 实测增量: M2 指令纵切片与 M1 回归

本节是 2026-12-18 22:42 的验证侧实测记录。RTL、`docs/architecture.md`、`docs/microarchitecture.md`、`docs/milestones.md`、`sim/` 与旧工程均未由验证侧修改；验证侧只新增/维护 `docs/verification.md` 与 `verification/` 下资产。

**0.2 当时结论(保留作历史)**: M1 的 12 个冻结 golden 回归与 M2 的 23 个定向整数/串/端口用例均已通过，RTL 相比 v1.2 的取指跨行、`66 0D` 长度、`SETcc`/BT 族/`BSF/BSR` 标志、HLT 元数据与 #DE 终止 `DBG_EIP` 等问题由设计侧修复后实测转绿。当时这是「M1 最小子集 + M2 实模式指令纵切片」全绿；保护模式实跑增量见 0.3。

- **M1 证据**: `verification/results/m1_rtl_vs_golden.log`(2026-12-18 22:42:49–50，`run_m1_golden.py --build`)为 `passed=12 failed=0 total=12`。T-M1-010 仍由每个镜像逐条 full trace 回放承担；T-M1-011 最小 #UD 桩现于该快照通过，但仍按 conditional 登记。M1 日志只记录时间与结果，未附 RTL 哈希；它和下面的 M2 实测是在同一份当前 RTL 上重编运行的。
- **M2 证据**: `verification/results/m2_rtl_vs_golden.log`(2026-12-18 22:42:37–38，`run_m2_rtl.py --build`)为 `passed=23 failed=0 total=23`，无 NOTE；23 个用例共 955 次架构提交 + 9 次异常 trace = 964 条事件，同时逐一比较冻结 golden 的每条提交/异常、`io_trace`、两段 RAM 与最终签名。设计侧在 22:42:17 更新核心后，验证侧重编并重跑得到该日志；它内嵌的 RTL 哈希为：`xianli32_core.sv`=`2c9aab2d463d56185ec4e535008321f3b8efa4dae0007be2e4af817c9db08909`、`xianli32_decoder.sv`=`0facd4c073e119f153987ed11969a5991bd5608e6ba110355522ee61a85418d0`、`xianli32_dec_pkg.sv`=`e2719f7436e90bba6ed13ed707d178438545fd78147487de5afa6d3e7f570011`、`xianli32_muldiv.sv`=`99e8ace672b0e82979399614e37c0eccb6998b1dc1d2bd3302b44b7c6043ac63`、`xianli32_alu.sv`=`77320104a34ef2073cde9b6c1a15be8e3f3f51adcc6628045f3401ca2f426611`、`xianli32_mem.sv`=`e056f0a89a66453e1db8768847e74fa122c5e612423465fe72f32a773dbe266b`、`xianli32_pkg.sv`=`2b554a85d1625d826508e15a0a456c0b56a02810b893197eb21faf350edef377`；测试台 `verification/rtl/tb_m2_golden.sv`=`bc94393390ef41b463d7cdfa129d84b2bba44614d880cb37f5b6b7577dfcab11`。构建日志 `results/m2_rtl_build.log`。RTL 仍在演进，后续以新日志和新哈希为准；此前 22:40 那次 23/23 对应旧的 `xianli32_core.sv`=`9ea308044116b9622b3d332f2e842292c2f839a2d4a7dae5d0fd0dcf61a60754`，已被本次当前快照记录取代。
- **新增独立模型**: `ref/m2_ref.py` 是验证侧自写的实模式 16 位入口整数/字符串/端口解释器，只读 ROM 字节流，不读 RTL、不调用 QEMU/模拟库、不根据 DUT 输出生成期望。它实现 8/16/32 位移位/循环/双移位、MUL/IMUL/DIV/IDIV、LEA/MOVZX/MOVSX/CBW/CWD/CDQ/BSWAP、SETcc、BT 族、BSF/BSR、MOVS/STOS/LODS/CMPS/SCAS + REP/REPE/REPNE、XCHG/Jcc 等已落地切片、IN/OUT、标志写掩码与终止型异常桩。`ref/test_m2_ref.py` 14 项全绿(保存于 `results/m2_ref_tests.log`)，含手工向量的 BT 族标志、部分寄存器、LEA/SIB、端口协议等断言；加上 `test_x86_flags.py` 19/19、`test_m1_ref.py` 20/20，三套独立模型自测共 53 项通过。`check_testplan.py`/`check_isa.py` 仍 OK。
- **期望独立性的实证**: 编写过程中发现并修正了独立模型自身的 BT/BTS/BTR/BTC 进位输出取反错误；修正依据是 SDM 对旧位值的定义与新增手算机器测试，不是被测 RTL 的通过结果。I/O 自测初稿也曾把 `imm8` 的 IN 误当可寻址任意端口，按 `DX` 形式的手算向量纠正。模型不是天然正确，金标必须保留手算向量与审阅记录。
- **工具与端口模型**: 新增 `tools/build_m2_images.py`(NASM 汇编到 64 KiB 镜像)、`tools/gen_m2_expected.py`(独立模型冻结 golden，支持 `--only`)、`tools/run_m2_rtl.py`(编译缓存/单例筛选/日志归档)、`rtl/tb_m2_golden.sv`(只读核心的独立 Verilator 台)。M2 测试台保留 ROM/RAM 映射与两个 RAM 观测窗(0x1000 起 256B、0x7E00 起 768B，共 1 KiB)，另加一个 1 等待周期应答的端口从机：固定端口只读常量、`0090h/0190h` scratch 支持 8/16/32 位小端读写并保留未写高位；地址仍按 16 位端口号。此从机是**验证侧定义的仿真 I/O 契约**，不是芯片上的真实串口/PIC/PIT 模型。
- **标志/未定义域契约**: 与 cpu-design-lead 对齐并写入模型及生成期望：SHL/SHR/SAR 以 count=1 规则计算 OF，逻辑移位 AF 固定清 0，计数 0 标志全不变，计数取 CL/imm8 低 5 位；ROL/ROR/RCL/RCR 仅改 CF，count=1 才定义 OF；MUL/IMUL 只有 CF/OF 定义，其余算术位按指令掩码不比较；DIV/IDIV 不改标志；MOVS/STOS/LODS 不改标志；REP 计数为 0 是单次非迭代提交(`rep=0,iter_last=0,eip=下一条`)，非零每次迭代 `rep=1`，前 n-1 次 `iter_last=0,eip=REP起点`，末次 `iter_last=1,eip=下一条`；字符串默认地址宽 16 用 SI/DI/CX 并 16 位回绕，67h 用 ESI/EDI/ECX，操作数宽由 66h 决定；F3 对 MOVS/STOS/LODS 与 F2 同样是无条件重复，对 CMPS/SCAS 才区分 REPE/REPNE。未定义位的具体差异不伪装成已证明，后续仍应落 `waivers/`。
- **新增定向边界**: 13–15 号补的是独立手算边界。T-M2-013 验证乘 0 清 CF/OF、32/16/8 位最大无符号积、最小有符号数平方溢出、`INT_MIN/2`、最大可表示商与负数余数符号；T-M2-014 验证 DF=1 时重叠 `REP MOVSB` 必须倒序复制才正确、倒序 `REP STOSW/LODSB`、`ECX=1` 恰好一次、上下半寄存器保留、moves 后 CF 不变且末态 DF=0；T-M2-015 用全寄存器哨兵、`EFLAGS=0x003`、内存除零，验证 #DE 不半写 EAX/EDX/其它 GPR/EFLAGS/内存，故障后 NOP/HLT 不提交。三个新 golden 在实跑前均由独立模型生成并逐字段核过手算值；首次编写 014/015 时发现所用地址在观测窗外，已把地址调整到 `[0x1000,0x10FF]` 并重新检查 golden 中确实出现期望字节后才跑 RTL，避免“看似内存测试其实只比了零区”。实跑结果 013/014/015 分别 90/45/11 事件一致，故全量升至 23/23。
- **边界与尚未覆盖(不冒充完成)**: 当前 M2 用例从复位实模式入口运行，数据段零基址、未开启保护模式；#DE/#UD 只验证终止型最小桩的向量/保存 EIP 与精确不提交，未通过 IDT 交付、未执行处理程序并 IRET 恢复。尚未有资产实测 GDTR/IDTR、置 CR0.PE、远跳转装载 CS、保护模式限长/权限、PIC/PIT/UART 16550 中断、INTO/INT/IRET、段寄存器加载、系统/特权指令、PUSHA/POPA/PUSHF/POPF 完整回归；BSF/BSR 零源操作数目的寄存器未定义的情形只按比较约定保留，未单独做硬件 flags-only 用例；MOVS 的 16 位地址回绕虽在模型/设计契约中，RTL 尚未有专门跨界 golden；现有 I/O 仅验证端口数据通路不是外设时序。无 QEMU/真机交叉、无约束随机生成器、无自动最小化、无覆盖率采集、无总线 SVA/完整 X 检测、无综合/布局布线/上板报告。下一步优先级见下面更新后的「最先做的三件事」。

### 0.3 v1.4 实测增量: 保护模式窄切片 4 例与调试口抓虫

**当前结论**: 截至 2026-12-18 22:56:00，当前核心 `xianli32_core.sv` 的 SHA256 为 `7a8b2f23377bb43eecbc68b3b7fa65c8b8e3c09930d8d019fe478ab10a8ebf23`。在该快照上，M1 回归 12/12、M2 实模式纵切片 23/23、保护模式窄切片 4/4 通过。这是「已落地的 Ring0 保护模式基础切片 + 原有整数/串/端口切片」全绿，**不是整项 M2 出口，不是 Ring3、分页、完整中断异常已跑通，更不是 32 位 Linux 已跑通**。

- **资产**: `ref/pm_ref.py` 是验证侧独立手写的 32 位保护模式窄切片解释器；`tools/build_pm_images.py`、`tools/gen_pm_expected.py`、`tools/selftest_pm_ref.py`、`tools/run_pm_rtl.py`、`rtl/tb_pm_golden.sv`。`tests/pm/T-PM-001..004` 共 4 份汇编，`golden/pm/` 4 份冻结 golden。模型自测 82 条手算断言全绿，实跑前生成 golden，不用 RTL 回填。
- **4 例实测**: `results/pm_rtl_vs_golden.log`(22:55:19，`run_pm_rtl.py --build`)为 `passed=4 failed=0 total=4`。001 平坦启动/OR CR0.PE/远跳转/HLT，23 事件；002 GDT 段缓存与堆栈/数据基址+限长，47 事件；003 `DIV dword [0x1210]` 除零经向量 0 的中断门 0x8E 交付，处理程序修补除数后 IRETD 重试成功，共 33 事件(32 提交+1 异常)；004 两字节非法 `FE F8` 经向量 6 的陷阱门 0x8F 交付，处理程序修正返回 EIP 后 IRETD 跳过，共 31 事件(30 提交+1 异常)。严格比较每条提交的 EIP/原始字节/长度/GPR/按掩码 EFLAGS/CR0/CS+SS 基址/六个段选择子/REP，异常口的向量、错误码、有无错误码、保存 EIP，以及最终状态和多个 RAM 窗口。
- **调试口真实缺陷**: 首轮严格实跑 0/4，复位提交选择子全部低位错位。定位为 RTL 调试跟踪打包错误：`xianli32_pkg.sv` 注释及调试口映射规定 `trace.seg_sel` 低到高为 CS,DS,ES,SS,FS,GS，而 `xianli32_core.sv:797` 按内部槽位原序拼接，实际变成 ES,CS,SS,DS,FS,GS。验证侧未改 RTL、未迁就 golden；报告设计侧后其于 22:53:53 修复核心，重编严格实跑 4/4 转绿。该缺陷属于调试可观测性契约，修复前不能据此声称架构执行错，但会让任何依赖 trace 的下游误判。
- **模型自纠(非 DUT 回填)**: 差分诊断又抓出验证侧模型两处语义错。其一，模型原把所有异常入口都清 IF；按 SDM，0xE 中断门清 IF(003 的 #DE)，0xF 陷阱门必须保留 IF(004 的 #UD)。真实 RTL 在 004 入口保留 IF 是对的，模型已按 SDM 修正并把手算期望改为 0x206，加入 handler POP/ADD/IRET 断言。其二，模型 HLT 提交事件 EIP 原记录 HLT 起点，与 SDM/仓库 trace 合同“指向下一条”不符，已改。修后 `selftest_pm_ref.py` 82 断言 PASS，重生成 4 份 golden，再跑严格 RTL 4/4。
- **回归**: 同一核心哈希下 `results/m1_rtl_vs_golden.log` 为 12/12(完成 22:56:00，`--build`)，`results/m2_rtl_vs_golden.log` 为 23/23 无 NOTE(22:55:54，`--build`)；M2 日志内嵌核心/TB 哈希可供复核。此前 M2 23/23 日志哈希不同，已被新快照取代。
- **边界与风险**: PM 资产仅验证 Ring0、32 位平坦/小数据段、GDT/IDT 装载、CR0.PE 远跳转、段缓存基址与限长、经门交付 #DE/#UD 并 IRETD 返回。**未覆盖** Ring3/CPL 切换、TSS、分页/缺页、特权违规 #GP/#NP/#SS 的完整错误码与权限矩阵、软件 INT/INT3/INTO、NMI/外部 IRQ/IRET 嵌套、可屏蔽中断/hlt 唤醒、INVLPG、真实外设寄存器。模型 `pm_ref.py` 尚未实现 PUSHF/POPF(也没有对应 golden)，因此设计侧刚修的 32/16 位 PUSHF/POPFD/POPF IF 位不在本次 4/4 证据内；设计给的写掩码 `0x0FD5|2` 是简化契约，不能当作完整 SDM 的 IOPL/NT/RF/VM 与 16 位写高半语义已经验证。设计当前简化的 STI shadow、异常向量/门权限检查与某些未定义位不得外推为标准完善实现。所有异常/门/权限边界需继续补定向与差分，固定版本 QEMU 交叉和自动随机仍未接通。

### 0.4 v1.5 实测增量: Ring0 保护模式窄切片扩至 14 例，软件坏门错误码实抓实修

**当前结论(2026-12-18 23:22:38–23:23:00)**: 当前核心 `xianli32_core.sv` SHA256 `736a4c779b9165cb024d001df969872faeeb0f1765a2a03c0f1b6dd8a652158a`(mtime 23:22:26)。验证侧同一快照重新编译并运行三组回归: M1 为 `12/12 PASS`、M2 实模式指令纵切片为 `23/23 PASS`(无 NOTE，955 提交 + 9 异常)、Ring0 保护模式窄切片为 `14/14 PASS`。对外只宣称「M1 子集 + M2 指令纵切片 + Ring0 保护模式窄切片」实测全绿，**不等于整项 M2 出口，不是完整保护模式，不是 Ring3/分页/外部中断/真实外设已通过，更不是 32 位 Linux 跑通**。

- **实测证据与哈希**:
  - `verification/results/m1_rtl_vs_golden.log`: `--build` 后完成于 23:22:51，`SUMMARY passed=12 failed=0 total=12`。M1 runner 的日志不内嵌 RTL 哈希，它与 M2/PM 为同一快照连续重编实跑；不要再把旧 22:42/22:56 日志当现状。
  - `verification/results/m2_rtl_vs_golden.log`: `--build` 23:23:00，`SUMMARY passed=23 failed=0 total=23`，无 NOTE；日志内嵌当前核心 `736a4c77...158a` 及全部关键 RTL/TB 哈希，其中 `xianli32_decoder.sv=0facd4c0...`、`xianli32_muldiv.sv=99e8ace6...`、`xianli32_alu.sv=77320104...`、`xianli32_mem.sv=e056f0a8...`、`xianli32_dec_pkg.sv=e2719f74...`、`xianli32_pkg.sv=6b03773c...`，测试台 `verification/rtl/tb_m2_golden.sv=bc94393390ef41b463d7cdfa129d84b2bba44614d880cb37f5b6b7577dfcab11`。23 个用例的逐条结果与上轮相同，不因重跑降低比较字段。
  - `verification/results/pm_rtl_vs_golden.log`: `--build` 23:22:38，`SUMMARY passed=14 failed=0 total=14`；日志内嵌核心 `736a4c77...158a` 和 PM 测试台 `verification/rtl/tb_pm_golden.sv=950f0aab96900fee25c451f880c49c187572b29c83a9d2f62ad8cfb5cc6afc32`。14 例逐条通过结果见 `verification/README.md` 表。
  - 模型自测: `selftest_pm_ref.py` **15 个测试函数、460 条手算断言通过**，保存于 `verification/results/pm_ref_selftest.log`；另 flags 19/19、m1_ref 20/20、m2_ref 14/14，`check_isa.py`/`check_testplan.py` 通过。验证侧未修改任何 RTL、`sim/`、旧工程、架构或里程碑文档；写入限于 `verification/` 与本文。
- **v1.5 新增资产**: `tests/pm/T-PM-005..014` 共 10 份新汇编及 `golden/pm/` 对应 10 份冻结 golden(共 14 份)；`pm_ref.py` 扩展 PUSHF/PUSHFW/POPFD/POPFW、CLI/STI、软件 INT imm8/INT3/INTO、中断/陷阱门及坏门矩阵、far JMP/CALL/RETF/RETF imm16 及其目标段检查、精确故障和 #DE/#GP→#DF 两阶段升级/终止模型。`selftest_pm_ref.py` 由 82 条扩至 460 条手算断言，新增描述符/门/错误码/精确栈帧/far CALL/RET 故障/#DF 尝试等独立期望；`gen_pm_expected.py` 增加对应 RAM 观测窗；`tb_pm_golden.sv` 因应诊断需要补只读观测；`run_pm_rtl.py` 保持严格模式并追加失败归档文件。
- **定向内容**:
  - `T-PM-005_flags_stack`: PUSHFD/PUSHFW/POPFD/POPFW 的栈宽与保留位、CLI/STI 只改 IF，按公开简化契约核对手算值；64 提交。
  - `T-PM-006_software_int`: INT imm8 经中断门、INT imm8 经陷阱门、INT3、OF=1 的 INTO 经陷阱门；另含 OF=0 的 INTO 普通提交。成功软件中断提交一条(trace.eip 为顺序后继)，观察目标 CS 与调用者 CS、保存 EIP/EFLAGS、错误码无；45 提交。
  - `T-PM-007_gate_failures`: 9 类软件 INT 坏门(类型非法、RPL、TI、P=0、目标空 selector、目标非 present、目标为读写数据段、DPL3 代码段、16 位代码段)。每个均应为 #GP(13，错码 vec*16+2)并由合法 IDT[13] handler 恢复；共 103 事件=94 提交 + 9 异常。
  - `T-PM-008_far_call_ret`: far CALL/RETF 正向：选择子/栈帧、16/32 位操作数宽、普通 RETF/RETF imm16/66 RETF imm16 的清理、公开契约规定的目标 DB；72 提交。
  - `T-PM-009_far_call_faults`: 10 条坏目标 far CALL(目标限长、空、非 present、非可执行/代码类型、DPL、DB 等代表边界)在提交前精确 #GP/#NP；handler 读硬件错码、按 CALL 长度修 EIP 后返回，原 CS/ESP/EFLAGS 保持；114 事件=104 提交+10 异常。
  - `T-PM-010_retf_target_faults`: o32/o16 RETF 与 RETF imm16 的坏目标故障；即使内部已弹出 EIP/CS 也必须不提交、不改 CS/EIP/ESP、不吞 RETF imm16 立即数，记录对应 #GP/#NP 错码并经 handler 恢复；198 事件=183 提交+15 异常。
  - `T-PM-011_df_delivered_idt8`: 硬件 #DE 的中断门 P=0，升级一次为 #DF(0) 且有合法 IDT[8]；先记录 #DE raise，再 #DF 交付成功并在 handler 中可观察。[EFLAGS][CS][EIP][err=0] 四字帧，原 DIV 起点保存；43 事件=41 提交+2 异常。
  - `T-PM-012_df_second_gate_invalid`: 硬件 #DE 门坏且 IDT[8] 也坏，第二次交付失败终止；trace 保留 #DE/#DF 两次 raise，无 handler、无部分帧、无原 DIV 提交、GPR/ESP/CS 原值；28 事件=26 提交+2 异常。
  - `T-PM-013_soft_gate_to_gp_to_df`: INT 0x80 软件门 P=0 应为 #GP(13，错码 0x80*16+2=0x802，保存 INT 起点)；IDT[13] 也坏时升级 #DF(8,0) 且由合法 IDT[8] 成功交付，证明新错误码、二次尝试仍保存原 INT EIP、原 INT 未提交、handler 帧/IF 清/返回正确；43 事件=41 提交+2 异常。
  - `T-PM-014_soft_gate_to_gp_to_df_terminal`: INT 0x80 软件门坏 → #GP(0x802) → IDT[13] 坏 → #DF(0) → IDT[8] 也坏，终止于第二次 #DF；只留两次异常 trace，无 INT 提交、无 handler、无部分栈帧、EFLAGS/GPR/ESP 原值、RAM 观测窗全零；28 事件=26 提交+2 异常。
- **真实 RTL bug 与修复证据**: 在旧核心 `xianli32_core.sv`=`9d505513f3b48ade9c628b5dde03ef1df34e677d93946cb0d2578780086d6c10` 上，先定向验证 PM011/012 两阶段 #DF 行为通过；随后运行 PM013 失败，报 `event 26 exception: error_code expected 00000802 got 00000402`。定位到 `rtl/xianli32_core.sv:1049` 的软件门失败路径把 `intr_vec_q[7:0]` 放在 bit[3:1](即 `vector<<3`)，只右移了一格。验证侧未改 RTL/未按 0x402 改 golden，报告 cpu-design-lead；设计确认错误码应为 `vector*16+2`，通知 RTL 负责人修为 `{20'd0,intr_vec_q[7:0],4'b0000}|2` 并加断言。PM014 在旧核心同样失败。旧核心的失败日志保留于 `results/pm_rtl_T-PM-013_soft_gate_fail.log`、`results/pm_rtl_T-PM-014_soft_gate_fail.log`(各 `passed=0 failed=1 total=1`，含旧 SHA)，是独立验证抓真缺陷的证据；新核心 736a4c77... 重编后 14/14 转绿。
- **模型/测试自身纠错(未按 RTL 回填)**: 软件门错误码由手算 `0x80<<4|2` 和 SDM 公式独立确定，模型本来实现 `(vector << 4) | 2`，未迁就失败 DUT。按设计公开的简化契约实现并核对 PUSHF/POPF 的合法位/固定位、16 位 POPF 写回高半、CLI/STI 与软件 INT 的成功交付语义，不把这些简化写成完整 SDM 已验证。软件 INT 成功交付后，事件里的新 EFLAGS/ESP/CS/EIP 从交付后状态取得，但保存 EIP 仍为后继；无 handler 的终端 #DF 则保留 raise 时原状态。除上文记录的 IF/HLT 纠错外，新增自测初稿曾把 GPR 显示顺序和栈观测范围写错(把原 ESP 之上 GDTR 区域算入“未写栈”)；按模型寄存器命名/实际压栈地址修正自测，golden 未因此重写。每次契约核对后由独立模型生成对应 golden，再运行 RTL。
- **本核简化边界(不能外推完整 SDM)**: 本切片只 Ring0，无 CPL/DPL 执行与 I/O 特权矩阵、无 TSS/任务门/调用门/16 位门。PUSHF/PUSHF16 与 POPFD/POPF 不查特权且实模式同路径；合法位 CF/PF/AF/ZF/SF/TF/IF/DF/OF，固定 bit1；IOPL/NT/RF/VM 等读 0；16 位 POPF 清高 16 是公开记录的简化偏差。CLI/STI 只改 IF，无特权检查、无 STI 延迟影子。软件 INT imm8/INT3/INTO 仅在保护模式该子集实现，INTO(OF=0)为普通提交；成功交付的中断门清 IF、陷阱门保留，均清 TF/NT；错误码只覆盖本轮定向路径。门坏经软件转 #GP、硬件异常交付失败升级一次 #DF(0)，交付 #DF 再失败/硬件 #DF 失败则终止；取门或取 GDT 的内存 err→#MC/#DF 等路径未纳入 golden。外部可屏蔽 IRQ/NMI/STI/MOV SS 阴影/REP 中断窗口、Ring3 syscall、分页/缺页/TLB、真实串口/PIC/PIT、QEMU 交叉、随机差分、覆盖率/协议 SVA/综合上板仍未覆盖。模型 `pm_ref.py` 只实现这组发布的本核窄契约，不代表完整 x86 保护模式。

### 0.5 v1.6 预实现验证增量: 外部可屏蔽中断(A 片)独立契约与测例已备，待新 RTL 实跑

**结论**: 当前磁盘核心 `xianli32_core.sv` SHA256 `fe69e2360e3755fd7e569e5d9b8c9900533da0641de36f41fe217e85323696ee` 仍是设计侧声明的冻结基线，外部 IRQ 端口 `irq_i/int_vec_valid_i/int_vec_i/nmi_i/int_ack_o` 内部未接、`int_ack_o` 恒 0。验证侧已完成 A 片独立参考模型、7 条定向汇编与冻结 golden、带小型电平中断源的 Verilator 测试台与自动比较器；在该旧基线上预热编译实跑是 **1 PASS / 6 FAIL**，与「IRQ 未实现」一致，不能算新增通过，也不能拿它当已实现后的回归结果。须待 cpu-design-lead 通知新 SHA 并用新快照 `--build` 重跑，才更新「当前实测」。

- **独立契约**(由 cpu-design-lead 发布，属于本核窄实现契约，不是完整 SDM): 仅 Ring0 保护模式、指令边界采样；`PE=1 && IF=1 && shadow==0 && irq_i && int_vec_valid_i` 才接受；实模式忽略、NMI 忽略。IRQ 接受本身不产生 commit/exception trace，返回 EIP 为下一条未执行指令，压原始 EFLAGS(当前 `&0x7FD5|2`, 见既有 `IRET_MASK`/`0x7FD5`)、CS、EIP，无错误码；经现有中断/陷阱门交付并清 IF(陷阱门保留)、TF/NT；门/栈故障沿用首次失败升级 #DF(0)。每次接受恰一个时钟宽 `int_ack_o` 高脉冲并同时锁存向量；测试台源保持请求直到应答。`STI`、成功提交的 `MOV SS/POP SS` 置一指令阴影；实模式下目前不采样 IRQ。REP 非末次迭代不采样，外部 IRQ 延迟到整条 REP 最后提交后的边界；这是基线延迟偏差，不是真正可中断/恢复。POPF/POPFD 写 IF 不加阴影，明确未覆盖。
- **新增独立资产**: `verification/ref/irq_ref.py`(继承手写 `PMMachine`，新增电平源保持/应答元数据、边界资格与阴影、`_accept_irq`、STI/MOV SS/POP SS 提交钩子、窄范围 `REP MOVSD/STOSD` 迭代精确提交)；`verification/tools/build_irq_images.py`、`gen_irq_expected.py`、`selftest_irq.py`；`verification/tests/irq/T-IRQ-001..007*.asm` 与 `golden/irq/*.json`；`verification/rtl/tb_irq_golden.sv`(黑盒，无期望常量；源由 store32 到 `0x001F00` 低 8 位向量建模，ack 观察打印 `A seq vector`)；`verification/tools/run_irq_rtl.py`(复用 `run_pm_rtl.py` 的轨迹解析/比较，逐事件比提交/异常，再比 ack 序列、脉冲宽度、最终 ack 计数与 RAM 窗口)。
- **7 条定向用例(期望先于 RTL，全部只来自契约模型)**:
  - T-IRQ-001 电平中断门: 向量 `0x82`，返回 `0xF083`，入口 CS `0x18`、EFLAGS `0x2`(IF 清)，handler 写 `0x1200` 标记再由主程序写 `0x1204`；30 提交，1 次 ack。
  - T-IRQ-002 陷阱门: 向量 `0x83`，入口 EFLAGS `0x202`(IF 保留)，handler `PUSHFD/POP EAX` 得 `0x202` 存到 `0x1208`；34 提交，1 次 ack。
  - T-IRQ-003 `CLI; trigger; ...; STI; nop_shadowed; nop_resume` 与 T-IRQ-004 `STI; MOV SS,AX; nop_shadowed; nop_resume`、T-IRQ-005 `POP SS` 阴影: 验证 IF=0 屏蔽且请求保持、STI/MOV SS/POP SS 后只放行一条指令再接受，返回点分别为主程序显式标注的指令边界(0xF088/0xF088/0xF08D)；分别 35/34/36 提交、各 1 ack。
  - T-IRQ-006 `STI; CLI` 取消窗口及挂起请求不丢: 全程无 ack、正常 HLT，标记 `0x1200="010006b0"`；32 提交、0 ack。
  - T-IRQ-007 `CLI; trigger; STI; REP MOVSD(ECX=3); nop_resume` : REP 每次迭代各一条提交，前两次 `rep=1,iter_last=0,eip` 指回指令起点，末次 `rep=1,iter_last=1,eip`=后继；ack 仅在末次提交之后，返回 `0xF0B4`(REP 后)，拷贝与标记完整；41 提交、1 ack。
- **预实现基线证据**: `verification/results/irq_rtl_preimplementation.log` 是旧核心 `fe69e236...` 与 TB `66f76d37...` 的实跑：`SUMMARY passed=1 failed=6 total=7`。T-IRQ-006 在没有应答也算通过(它本应无 ack)，其余 6 条在 handler 首条提交处开始缺失并报 `ack count/vectors expected [..] got []`，无编译或测试台报错。构建日志 `verification/results/irq_rtl_build.log`。该日志只证明测试台可编译并能区分「未实现不误绿」，绝不证明 A 片通过。
- **模型自测**: `python verification/tools/selftest_irq.py` 按手写契约核 7 条镜像的向量/门类型/入口 EFLAGS/返回边界/标记字节/REP 迭代形状，另测 T-IRQ-006 的 `pending=True、acks=[]`(挂起未丢)；说明验证侧自身正确区分「请求保持」与「已接受」。结果保存 `verification/results/irq_ref_selftest.log`，全过。注意最初自测误写「T-IRQ-006 应 pending=False」和数处猜测的符号地址/标记长度，已按手算契约更正测试；没有修改独立模型以迁就 RTL，也没有改 RTL。
- **明确未覆盖**: 外部 IRQ 交付时坏门/坏栈/坏 TSS 的故障升级、POPF/POPFD 写 IF 的阴影、实模式中断、NMI、HLT 唤醒、真正 REP 中途可中断恢复、Ring3/TSS/LDT/调用门/分页/缺页、PIC/PIT 接入与串口中断自检、真实外设。B 片 SoC 映射待设计侧给稳定契约后另建 golden；不抢写系统文件。QEMU 仍未安装/未取得固定版本，无外部差分真值；随机差分、覆盖率、FPGA 综合/时序/资源门槛仍属后续。

### 0.6 v1.7 候选核心实测增量: 外部 IRQ 7/7，同一快照四组回归全绿(尚未宣布冻结)

**结论**: 2026-12-18 23:30 左右验证侧发现磁盘 `rtl/xianli32_core.sv` 已更新为候选 SHA256 `cd5a622aac482acf58769e5ace669397f64243c4a23e4b003e26aed8893b9f04`(mtime 23:29:30)，按 cpu-design-lead 通知以该候选重编实跑。候选上 **M1 子集 12/12、M2 实模式指令纵切片 23/23、Ring0 保护模式窄切片 14/14、外部可屏蔽中断 A 片 7/7** 全绿。cpu-design-lead 同时说明 `cd5a622a` 是 extirq-core 候选、仍在跑自己的定向/回归，尚未正式宣布冻结；因此本节是**候选快照实测**，不冒充最终冻结结论，不重复长跑，待其交接最终 SHA 后按需最终复跑。对外只说「候选 `cd5a622a...` 上四组定向回归全绿」，**不等于整项 M2 出口，不是 Ring3、分页、PIC/PIT/UART 接入或 32 位 Linux 已跑通**。

- **同候选证据与日志**(均位于 `verification/results/`，均为验证侧重编后实跑):
  - `irq_rtl_vs_golden.log`: 核心 `cd5a622a...`，TB `66f76d37763507ad68817a06905f1f2734a0cb23c2e7fd461829e19de877960a`，`SUMMARY passed=7 failed=0 total=7`。T-IRQ-001..007 全部通过；每条 ack 序列/向量/计数与脉冲宽度一致，生成于 2026-12-18 23:31:37。旧的 `irq_rtl_preimplementation.log` 是历史失败基线，保留不删。
  - `m1_rtl_vs_golden.log`: `--build` 12/12，完成于 23:31:16；该运行器日志本身不内嵌哈希，由验证侧在候选 `cd5a622a...` 上连续执行记录，不把哈希说成该日志自动采集。
  - `m2_rtl_vs_golden.log`: `--build` 23/23，23:31:24；内嵌核心 `cd5a622a...`、decoder/dec_pkg/alu/mem/muldiv/pkg 全量与 TB `bc943933...cab11`。仍为 955 提交 + 9 异常，无 NOTE。
  - `pm_rtl_vs_golden.log`: `--build` 14/14，23:31:34；内嵌同一核心 `cd5a622a...` 与 TB `950f0aab...c32`，覆盖既有窄保护模式/异常/far/RET 定向，没有旧回归。
- **证据边界**: IRQ 7/7 只覆盖 `irq_ref.py` 与测试台定义的电平请求源/单周期 ack、STI/MOV SS/POP SS 阴影、陷阱门保 IF、以及 REP 末次后延迟基线；没有覆盖坏门/坏栈外部 IRQ、POPF IF 阴影、实模式/NMI/HLT 唤醒、真正中途可中断 REP、PIC/PIT/UART 实际接线。PUSHF/POPF、软件 INT、far CALL/RETF 的通过仍是本核公开简化契约，不等于完整 SDM。无 QEMU/真机交叉、约束随机、覆盖率、总线 SVA、综合/时序/资源或上板数据。旧的 0.1–0.5 失败与更早快照只作历史。
- **下一步**: 等 cpu-design-lead 通知最终冻结 SHA；若同 `cd5a622a...`，沿用本轮实测证据，不重复长跑；若小修，重新编译并归档四组。随后 B 片 SoC 稳定映射后用定时器/PIC 与串口中断写独立期望/定向，再向 Ring3/TSS、分页/缺页/TLB、自修改代码/取指一致性推进；真实 Linux 前仍优先小内核与 32 位兼容测试。

### 0.7 v1.8 A 片最终冻结 SHA 实测增量: IRQ 扩至 10 例(含 POPF 阴影正负对照与外部坏门→#DF 全帧)，四组 59/59

**结论**: 2026-12-18 23:34:50 左右磁盘核心变为 SHA256 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`。验证侧为补 POPF 阴影与坏门定向先扩展独立模型/汇编/golden，运行器自动重编时发现核心更新并实测。该 SHA 上 **M1 子集 12/12、M2 实模式指令纵切片 23/23、Ring0 保护模式窄切片 14/14、外部可屏蔽中断 A 片 10/10，合计 59/59**。cpu-design-lead 曾说明 POPF/POPFD 旧 IF=0→新 IF=1 应加一条阴影，属原候选缺口已让 extirq-core 修，并要求保留 T-IRQ-008、增加 T-IRQ-009；随后于 2026-12-18 23:39:54 明确确认 **`e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6` 为当前 A 片最终冻结 SHA，extirq-core 已结束且不再改 core**，要求据 e102 归档 IRQ 10/10 及 M1/M2/PM 全绿；部分写/坏 #DF 二次失败由设计负责人向 lead 按未覆盖如实列边界。本节冻结声明仅指 A 片核心范围，**不等于整项 M2 出口、不是 Ring3/分页/真实外设已验、不是 32 位 Linux 跑通**。

- **独立新增证据**(日志 `verification/results/irq_ext_e102_rtl_vs_golden.log`，23:37:33，内嵌核心 `e102c075...1859e6`、TB `66f76d37...960a`，10/10):
  - T-IRQ-008_popfd_shadow: IF=0 时挂起 IRQ，POPFD 提交使 IF 0→1 置一条阴影；紧随的 store `[0x1204]←1` 必须先提交，ack seq23、返回 0xF074、入口 0xF07F、入口 EFLAGS=0x2，handler 从内存读到1记到[0x1210]，IRETD 恢复 EFLAGS=0x202 后才写后续标记；31 提交/1 ack。独立模型条件仅旧 IF=0 且新 IF=1 才置阴影。
  - T-IRQ-009_bad_gate_to_df: IDT[0x82] P=0 的坏外部门应记 ack seq21、vector0x82、gate_fail #GP、错误码0x412、返回0xF05C；只新增一个 #DF(0) 事件 seq21，经有效 IDT[8] 交付后由 handler 读帧：原 ESP0x1260 压到0x1250，[+0]错误码0、[+4] saved EIP=0xF05C、[+8] CS=8、[+12] EFLAGS=0x206(含 PF 自 CR0|1)、handler PUSHF=0x6(中断门清 IF)，最终 hlt ESP0x1250/EFLAGS0x6；返回点哨兵0xBAD00999未执行；38事件=37提交+1异常、1 ack。期望由 SDM 顺序压栈语义与合同手推，模型初版不支持 accumulator 形式的 A1/A3 已在汇编中换成普通 modrm/edi 指针；首稿读错帧偏移([ESP]不是EIP)由独立模型事件发现并纠正程序，未按 RTL 填期望。
  - T-IRQ-010_popfd_no_rearm(负向对照): IF=0 挂起→STI 置 IF 并置通常阴影→被阴影的 POPFD 写 IF=1 但旧 IF 已为1，不得重新置阴影；正确应 POPFD 后立即 ack seq22、返回0xF066、entry0xF071、entry_eflags=0x2；handler 应读[0x1214]初值0写[0x1210]=0并标[0x1218]=0xA0100001，IRETD 后主流程才写哨兵[0x1214]=0xDEAD0010；29提交/1 ack，最终 halted EIP0xF071、EFLAGS0x202、ESP0x1284。若错误重复置阴影，哨兵会先写且 handler 会读到0xDEAD0010。实跑与模型预测全等。
- **模型自测**: `verification/tools/selftest_irq.py` 增手算断言至 10 脚本全过，日志 `results/irq_ref_selftest.log`(23:38:27)；`irq_ref.py` 增 POPF 阴影状态与外部坏门升级到 `_hardware_fault(#DF,0)` 路径，坏门模型与 RTL 分开先用定向验证；校正断言中十六进制字符串格式与汇编帧偏移属程序/自测调试，不是放宽期望。独立模型不读 RTL，不按 DUT 输出回填。
- **新 SHA 回归日志**: `m1_rtl_vs_golden.log` 23:37:55 12/12(M1 runner 日志仍不内嵌哈希，验证侧运行前后复算核心哈希)；`m2_rtl_vs_golden.log` 23:38:04 23/23(955提交+9异常，内嵌核心 `e102c075...` 与配套源)；`pm_rtl_vs_golden.log` 23:38:16 14/14(内嵌同核心)。旧 `cd5a622a...` 四组候选日志另存 `verification/results/archive_cd5a/`，历史失败基线保留。验证侧未改 RTL，未安装大工具。
- **仍未独立实证(本节时点)**: 外部 IRQ 交付中途部分写/不回滚(合同：已成功内存写不回滚、架构 ESP/CS/EIP/EFLAGS 不变，随后用原架构 ESP 重压 #DF)；外部 IRQ 升级后若 IDT[8]/栈再次失败则终止且不发第三异常事件的定向；坏栈/#SS 注入；真正 REP 中途可中断与恢复；Ring3/CPL/TSS/分页/TLB/自修改代码；NMI、HLT 唤醒。B 片 SoC 集成当时由下级独立实测进行中，结果见 0.8 节。真值仍为手算定向+独立 Python 模型，无 QEMU/真机交叉、约束随机、覆盖率或综合时序。
- **下一步(当时)**: 保留 `e102c075...` 冻结证据不再重复长跑；B 片结果回来后按新文件哈希记录，不覆盖 A 片冻结日志。后续失败路径与 B 片结果见 0.8。

### 0.8 v1.9 B 片 SoC 独立实测: 三场景全过(35/35、51/51、40/40)，另抓到核心 `A3` 未实现缺陷

**结论**: 下级 `verify-b-periph2` 完成并交接、负责人核对原始日志与 SHA 后写入。核心仍为 A 片冻结 `e102c0755efcfe6cc70365596869d5e03fef02a485b9b7fa7704e9902a1859e6`，真实 `rtl/xianli32_soc.sv`(`e9f58b3a...e695`) 集成 CPU、8259 风格 PIC、8254 风格 PIT、16550 风格 UART 及其中断连线的独立场景测试全过；但另一最小例证明核心尚不支持合法 `A3`(`MOV moffs32,EAX`)。故 B 片已有正向实测证据，同时核心 M2 ISA 完整性的对外表述必须收回“全覆盖”口吻。

- **方法与真值边界**: 测试资产在下级范围 `verification/tests/soc/`、`verification/ref/soc_periph_ref.py`、`verification/tools/soc_b_soc.py` 与 `verification/results/soc_b_*.log`。激励是另写汇编；监控台 `tb_soc_b_monitor.sv` 仅看 SoC 对外 IO_REQ、IO read、ACK、PIT/UART/PIC 引脚线与 RXD/TX 波形、异常和末尾 RAM，无架构期望常量。向量、EOI、端口、字节流、周期位置和内存哨兵由自编程序与协议手推；Python 逐周期重放器在读过 RTL 后另写，只重放可见 IO/ACK/引脚/写，不回填 DUT 内部值，仅作周期级佐证，不单独算独立证据。早期暴露的是测试程序/检查器错误(误用 moffs、漏掩 IIR 高 FIFO 位、RXD 采样漏起始等)，已按规范纠正，无按设计者自测回填。
- **T1 定时器/PIC**: PASS 35/35，17911 周期，无异常；PIC 基址 0x30，PIT 模式2/计数400，11 次 ACK 全为向量0x30，EOI 0x60 恰11次，RAM timer_count=11/eoi_count=11/bad=0，最终 IMR=FF；逐周期重放差异0。重要观察：首个 ACK(周期1009)源于编程 PIT 时 OUT 边沿被 PIC 在 IF=0 锁存，之后自由运行边沿10次，间隔恒1600周期；属于需设计确认的合法现象，不计功能缺陷，固件应先初始化 PIT 再开中断或预期并丢弃首个 IRQ。
- **T2 UART 发送/THRE 中断**: PASS 51/51，10096 周期，无异常；轮询发 `U2:` 后开 THRE 中断发 `uart-B-ok\n`，监控台全13字节帧格式正确；11 次 UART ACK 向量0x54、1 次解除屏蔽后的 PIT ACK 向量0x50，IIR 清 THRE、最终 ISR/IRR 清空，IE 写流 0→使能→清0；逐周期重放差异0。
- **T3 UART 接收/RDA 中断**: PASS 40/40，6390 周期，无异常；外部 RXD 引脚在周期5001起始位拉低，LSB-first送0x96，单次 ACK 向量0x64，ISR 读回 RBR=0x96、LSR=0x60，软件回读 SCR/DLL/DLM/LCR 正确，最终 IER/ISR/IRR=0、无发送帧；逐周期重放差异0。
- **真实缺陷 `A3`**: `tests/soc/soc_b_moffs_store.asm` 中 `mov [0x0E00], eax` 是合法传统编码 `A3 00 0E 00 00`。前一条 `C7 05` 正常写 RAM[0E04]=0x55667788；执行到 EIP=0x41 时核心输出 `EXC cyc=293 vec=0x06 err=0x00000000 saved_eip=0x00000041`，随后停机，RAM[0E00]=0、后续[0E08]未写。`results/soc_b_obs_moffs.log` 为预期失败证据：`VERDICT FAIL passed=1 total=5`。已转报 cpu-design-lead，建议修取指/译码/执行并补 A0/A1/A2 与 89/C7 回归；A1/A2 尚无独立证据，不据 A3 一例断言全部失效。B 三场景程序用 EBP/ModRM 规避此编码，外设结论仍有效。验证侧未改 RTL/golden。
- **未覆盖与后续**: 从片 PIC IR2 级联、多源优先仲裁、轮转/特殊屏蔽/自动或非特定 EOI、电平触发重触发；PIT 模式0/3/4及通道1/2、读回锁存；UART 奇偶/帧/溢出/break、FIFO 多字节/水位、THRE 超时中断、modem 信号、更多分频和复位默认深挖。A 片冻结 59/59 日志保持；设计修复 `A3` 后需新核心哈希重跑 moffs+t1+t2+t3 另归档，不追改冻结证据。

## 1. 验证策略: 一个真值、两条主路、四道闸

核心原则:

1. 真值独立于 RTL。期望值来自 Intel SDM 语义、独立参考模型/QEMU TCG、手算或穷举的边界向量；禁止拿被测 RTL 的输出反填期望。
2. 先有可观测性，再有测试。提交快照、异常事件、内存镜像、总线监视器和确定性随机种子是全部调试的地基。
3. 定向测规格，随机测组合，系统测交互。定向覆盖每条语义与负例；随机冲指令形式交叉和标志边界；小 OS/Linux 冲特权、缺页、中断、外设的真实交互。
4. 每个 bug 都留下永久回归。随机用例失败先自动最小化，再把最小序列固化为带编号的定向测试。
5. 允许未定义，不允许意外。x86 有大量未定义结果/标志和实现相关行为，必须在 `waivers/` 显式列为 don't-care；除此之外任何差异都按缺陷处理。

测试分层与放行:

| 层 | 内容 | 什么时候跑 | 通过标准 |
|---|---|---|---|
| T0 冒烟 | 复位取指、MOV/ADD/JMP/CALL/HLT，约 10 个 P0 用例 | 每次 RTL 改动、每次提交 | 100% PASS，assertion 0 失败 |
| T1 定向 | `testplan.json` 中已启用能力的全部条目 | 合入前必跑；里程碑出口全量 | 100% PASS；每条都有已复核期望 |
| T2 随机差分 | QEMU TCG 对照 + 独立标志模型边界向量 | 每日夜间与里程碑前 | 已启用 profile 零未解释差异；种子可复现 |
| T3 系统 guest | vmon 最小内核、Ring3 负载、定时器抢占、RTOS | M3 起每次合入；M5 出口 | 串口 PASS 标记齐全，无未处理异常 |
| T4 Linux | M6 内核镜像 + initramfs + BusyBox 验收脚本 | M6 每日/每次合入 | 到达用户态，验收脚本输出 PASS 且退出码 0 |
| T5 上板 | 同一批 ROM 镜像在 FPGA 跑 T0/T3/T4 | 首个 bitstream 后 | 串口结果与仿真一致 |

仿真观测分两种粒度，不能互相替代:

- 签名级: 程序结束(专用调试端口写或 HLT/测试台超时)后比较 GPR、EIP、EFLAGS、CR0/2/3、段选择子与基址、整段内存镜像的哈希或逐字节差异。所有测试至少做签名比较。
- 提交级: 测试台逐拍采集 `xianli32_trace_t.valid` 与 `xianli32_exc_trace_t.valid`，按提交序号与参考轨迹对齐。用于随机差分和首次分歧定位，不要求每个内部 uop 与 QEMU 对齐，因为 trace 定义在架构边界。

## 2. ISA 形式化与未定义行为治理

### 2.1 机器可读的 ISA 子集表

`verification/isa/isa_subset.json`(v1.2 已落盘 M1 子集，由验证侧维护；`isa/check_isa.py` 做模式/计数自检)逐条登记设计承诺实现的每条指令形式，字段:

- `mnemonic`, `form`(如 `ADD r/m32, r32`), `opcode`(含必需前缀与 /digit、+rd、ModRM 规则)、允许的 operand-size/address-size、合法寻址方式；
- `rd`/`wr` 的操作数、每条标志位(CF/PF/AF/ZF/SF/OF/其他)的取值规则或 `undefined`、内存访问宽度、是否可触发异常及优先级、所需特权级；
- `status`: planned/implemented/enabled/verified/waived；`milestone`；`coverage_tags`；`sdm_ref`(卷号与指令页)。

流程要求: 架构的 ISA 支持表与验证的表互相对照；差异视为待澄清条目，不静默接受。随机生成器、功能覆盖率、冒烟用例清单都从这张表派生。表不是装饰: 没有登记为 implemented 的形式，生成器不得发射；登记了但定向/随机从未命中的形式，覆盖率报告必须报缺口。

### 2.2 指令语义的可执行规格

- ALU 标志与结果: `verification/ref/x86_flags.py`(v1.2 已落盘)用整数算术独立实现 ADD/ADC/SUB/SBB/CMP/INC/DEC/NEG/NOT/AND/OR/XOR/TEST 等已启用形式的结果和 CF/PF/AF/ZF/SF/OF。已跑: 8 位 ADD/ADC/SUB/SBB/逻辑/INC/DEC/NEG/NOT 全操作数对照第二套算法，16 位 INC/DEC 全域，32 位边界笛卡尔积(17×17)加 3000 条固定种子随机；后续目标: 16/32 位规模继续加厚并与 QEMU 或手算表交叉。它只信数学定义，不看 RTL 一行代码。注意模型对逻辑运算 AF 采用架构确定性约定写 0，SDM 上 AF 仍属未定义位，差异比对以 ISA manifest 的约定为准。
- 译码合法性: 由 ISA 表推导编码域是否互斥完整；已实现空间内每个字节序列必须唯一落到某形式或规定异常。15 字节长度上限与不完整前缀/重复前缀/LOCK 非法位置等负例单独成组。
- 形式化边界: 不追求对整个 x86 做形式证明。可在 RTL 稳定后对纯组合 ALU、译码字段提取用 SymbiYosys/SMT 做有界等价或性质检查(如“同操作数下 CF 与 Python 模型一致”“已定义标志之外不约束”)。目前本机无 yosys/sby，属可选增强，不进入 M0-M6 关键路径，也不能替代动态验证。

### 2.3 未定义行为的显式掩码

比较器按指令形式与操作数动态加掩码；`verification/waivers/undefined_behavior.md`(待建)逐条记录依据(SDM 原文位置)与掩码字段。已知必须处理的类别:

- 保留位/固定位: EFLAGS 保留位、未实现 CR0/CR4 位、CPUID 返回的实现相关值。比较时只比双方都定义的位；CPU ID 厂商串、家族型号、特性位由架构定案后写成定向期望，不拿 QEMU 的 CPUID 当标准。
- 逻辑运算 AND/OR/XOR/TEST: AF 未定义，CF=OF=0，SF/ZF/PF 按结果。
- INC/DEC: 保留 CF；OF/SF/ZF/AF/PF 按结果。
- 移位/循环移位: 32 位操作数计数低 5 位，计数为 0 时所有标志不变；SHL/SHR/SAR 计数大于 1 时 OF 未定义，按掩码处理；8/16 位形式在掩码后计数大于等于操作数宽度时目的操作数与标志未定义(不能要求与 QEMU 一致)。ROL/ROR/RCL/RCR 计数 0 不改标志，OF 只在计数为 1 时有定义。SHLD/SHRD 计数大于操作数宽度时结果未定义。
- MUL/IMUL: 只保证 CF/OF；SF/ZF/AF/PF 未定义。双操作数 IMUL 与三操作数形式同理。DIV/IDIV: 商溢出或除零触发 #DE；正常完成时所有算术标志未定义；溢出时商/余数不可观测。
- BSF/BSR 源为 0: ZF=1，目的寄存器内容未定义，其余标志未定义。BCD 类(DAA/DAS/AAA/AAS/AAM/AAD 若实现)的未定义标志按 SDM 掩码。
- 多周期加载/存储触发器未定义位、实现相关的 A/D 位更新时机策略(若架构允许硬件或软件风格，测试按架构选定的一种写期望)。
- 任何“不保证”的定时: 中断被接受的精确指令位置(只在允许的指令边界窗口内判)、外设时序(以事件顺序与计数容差判)。

不属于未定义、必须精确比较的: 所有 GPR 最终值、已定义标志、EIP(普通指令为下一条；REP 迭代指回 REP)、段选择子/基址、CR0/2/3 已定义位、异常向量/错误码/保存的 CS:EIP、内存写入结果、异常精确性(故障指令无寄存器提交)。QEMU 在未定义位上的选择仅作参考，一旦与 SDM 不符以 SDM/架构定义为准并记入差异台账。

## 3. 对照 QEMU TCG 的差分测试

### 3.1 参考模型配置

- 主 oracle: QEMU system 模式 i386 TCG(软件模拟，不用 KVM/宿主硬件；宿主是 x86 也不等于能精确模拟实模式/特权级)。等团队后续把固定版本的可移植 QEMU 放到安全工具目录后，记录 `qemu-system-i386 --version` 完整输出与二进制 SHA256，升级须重跑基线并检查差异台账。当前本机 PATH 未装 QEMU。
- CPU 模型选与 DUT 已实现子集最接近的保守型号，并在生成器侧禁止发射未实现特性；不因 QEMU 支持 SSE/MMX/PAE 就要求 DUT 支持。用单线程 TCG、固定机器参数；纯指令差分程序全程 IF=0、不依赖外设；需要固定计数时再评估 `-icount`，避免把 QEMU 的时序当标准。
- 宿主原生 32 位用户态程序最多可做 ALU 结果的第三份旁证，但 Windows 宿主不能提供 Ring0、真实保护模式与页表行为，不纳入门禁。

### 3.2 两种取数方式

1. 签名级(最先接通，最简单): 同一扁平镜像或 ELF 由 DUT 测试台与 QEMU 分别执行到结束标记，导出寄存器与内存签名比较。QEMU 侧可用 `-bios`/`-kernel` 加载自建引导镜像、`-nographic -serial` 输出签名、`-device isa-debug-exit` 或自定义调试端口退出；复位向量与初始 CS:EIP 若与 QEMU pc 机器不同，由适配层把双方置于同一已定义初态再比较。适合 M1 冒烟、M2 自检和 vmon。
2. 提交级(随机差分与定位): DUT 测试台把 `trc_*` 采样写成 JSONL；QEMU 侧由固定版本适配器导出同格式轨迹，候选途径是 TCG 插件按指令回调读寄存器、`-singlestep -d cpu,exec,int` 日志解析，或 gdbstub 单步。QEMU 对 REP、异常进入和中断的日志粒度与 DUT 提交边界未必一致，适配器负责归一: 普通指令逐条比；REP 只在 `iter_last=1` 时与 QEMU 的整条指令后状态比(最后迭代 eip 已是下一条)，非最后迭代(rep=1, iter_last=0, eip 指回 REP)由定向测试断言；异常/中断主要通过 guest 处理程序记录的向量、错误码、保存的 EIP/CS、CR2 签名比，不依赖 QEMU 内部日志恰好暴露同一事件。适配器自身必须有单元测试(已知轨迹夹具)，防止解析错位伪装成 CPU bug。

### 3.3 提交轨迹规范(验证侧采样格式)

每条记录一行 JSON，字段: `seq`(从 0 递增)、`kind`("commit" 或 "exc")、`eip`、`len`、`instr`(小端字节十六进制，最多 15 字节)、`rep`、`iter_last`、`gpr`(8 项)、`eflags`、`cr0`、`cr2`、`cr3`、`seg_sel`(6 项)、`cs_base`、`ss_base`；异常记录额外 `vector`、`error_code`、`has_error`、`exc_eip`。内存写不塞进提交口: 测试台在总线层挂 `dmem` 写监视器记录(地址、宽度、数据、周期)，内存最终状态用检查点整段导出/哈希比较。`dbg_reg_i` 读取用于复位值、停止态抽查与定向断言；它纯组合无副作用，不能用来在运行中偷拍不一致的内部状态。

### 3.4 约束随机生成器

位置 `verification/gen/`(待建)，输入 `--seed --profile --count --isa isa_subset.json`，输出自包含镜像、元数据与期望轨迹的 SHA256。要求:

- 种子与版本化生成器代码决定一切；同一命令在 DUT 与 QEMU 产生同一程序。生成器变更视为基线变更。
- 每个 profile 声明可用指令形式、宽度、寻址方式、是否允许异常、特权级、是否开分页/中断。M1 profile 只发射 M1 已启用形式；之后随 ISA 表放行增长。未启用指令生成到就是测试无效，不是 DUT bug。
- 程序骨架: 由测试台/QEMU 共同启动的引导桩建立 GDT/IDT/TSS/栈/页表(按 profile)，初始化 GPR 与 EFLAGS 到测试值，主体执行随机指令，结束写结束标记并 HLT。未实现保护模式的 M1 用实模式可用的最小桩。
- 随机但讲道理: 偏向边界立即数(0、1、-1、0x7f、0x80、0xff、0x7fff、0x8000、0xffff、0x7fffffff、0x80000000、0xffffffff、0x55555555、0xaaaaaaaa)、CF 进位链、计数 0/1/2/7/8/9/15/16/17/31/32/33 等；内存操作数限制在已映射 scratch 区并混入跨 4B 边界、未对齐与跨页访问；控制流先做前向短跳转避免死循环，再引入有界循环；陷阱类(除零、非法指令、缺页)单独 profile，并配好可恢复处理程序。
- 每轮结束后比较: 提交轨迹逐条、异常事件、最终 GPR/EFLAGS/控制寄存器、内存写监视器、scratch 与页表内存镜像。REP 迭代在指令完成时归一后比。
- 失败处理自动化: 保存 seed/镜像/轨迹，按提交序号报首次差异；对随机指令序列做增量删减最小化(保持同样的首个差异类别)，输出最小复现；归档到 `verification/bugs/`(待建)并转成定向用例。
- 置信度目标(建议门槛，运行时长实测后由负责人确认): 进入 M6 前 i386 整数/控制流 profile 累计不少于 10^7 条无未解释差异的提交指令；分页+特权 profile 与异常/中断 profile 各累计不少于 10^6；每晚固定跑新种子，旧种子作为回归永久保留。

## 4. 分里程碑定向测试矩阵

编号与 `verification/testplan.json` 对应(当前 95 条、8 个门；任务里的 MX 组已按 2026-12-18 定案并入 M2/M3/M1/OPT，不再单列)。指令归属按 cpu-design-lead 的最终分工: M1 只测直接单 uop；微码整数(移位、乘除、LEA、MOVZX/MOVSX、串操作、位操作等)归 M2；BSWAP/XADD/CMPXCHG/CMPXCHG8B/LOCK 与完整保护/分页检查归 M3；M4 补 #MC 与完整中断异常；M5 补 Linux 实测缺口指令(UD2、多字节 NOP、PAUSE、CPUID 最小叶，RDTSC/SYSENTER/CMOV 仅按实测需要)。`docs/milestones.md` 落盘后以其中 ISA 表为准，若个别指令归属有出入只改 manifest 的 `gate`/`conditional` 并记录变更，不改测试检查内容。`conditional=true` 的条目只在架构承诺实现该特性时计入出口；未承诺项验证其按未实现规定行为(#UD 或架构规定)处理。

### M0 工具链与仿真骨架

重点: 证明测试台本身可信，而不是测指令。Verilator 能编译 `xianli32_core` 空壳/最小壳，时钟复位无 X；`rst_ni` 异步置位同步释放行为；复位后 `RESET_EIP=0xFFF0`、`RESET_CS_BASE=0xFFFF0000`、`RESET_CR0=0x60000010`、`RESET_EFLAGS=0x2` 等复位值与 `xianli32_pkg` 常量一致(只比架构定义位)；调试口读回确定值；普通与异常 trace 的 valid 复位为 0 且互斥；bus valid/ready 握手协议断言可用；编译脚本可被回归脚本非交互调用。测试: `T-M0-001` 构建与复位释放、`T-M0-002` 调试口复位值与无副作用读、`T-M0-003` 轨迹采集器/JSONL 写出自检(用合成激励)。出口: 上述通过，测试台能在改动后稳定复现同一拍波形，日志带 RTL 版本与种子。

### M1 最小取指执行(实模式 16 位入口，首批 P0)

只测已承诺范围: MOV 基本型(各已实现形式)、ADD/ADC/SUB/SBB/CMP、AND/OR/XOR/TEST、INC/DEC/NEG/NOT、NOP、Jcc rel8/rel32、JMP short/near、CALL/RET near、PUSH/POP reg/imm、HLT；8/32 位寄存器与已定义标志；0x66 操作数覆盖、0x67 地址覆盖；实模式默认 16 位寻址下段基址<<4+偏移的换算。M1 **不含** 微码序列、动态移位、MUL/DIV、UD2、DAA 等；DIV 除零归 M2，UD2 归 M5。首批 10 条 P0:

| 编号 | 目的 | 关键检查 |
|---|---|---|
| T-M1-001 | 复位首次取指、NOP、HLT | 首条提交 EIP/长度正确；HLT 后不再提交；无异常 |
| T-M1-002 | MOV imm 到全部 8 个 GPR(8/32 位已实现形式) | AL/AH/CL/CH/BL/BH 与 32 位写入互不污染；ESP/EBP 可作普通寄存器 |
| T-M1-003 | MOV reg-reg、load/store、C6/C7 等已实现内存形式 | dmem 宽度 1/2/4B、byte enable 与数据小端正确；读回值与内存镜像一致 |
| T-M1-004 | ADD/ADC/SUB/SBB/CMP 标志边界 | 8/32 位边界向量，CF 进/出，CF/PF/AF/ZF/SF/OF 全比；CMP 不写目的 |
| T-M1-005 | AND/OR/XOR/TEST | CF=OF=0，SF/ZF/PF 正确，AF 掩码；TEST 不写目的 |
| T-M1-006 | INC/DEC | 保留 CF；溢出边界 OF/SF/ZF/AF/PF；不改其他 GPR |
| T-M1-007 | Jcc 全 16 条件短路与近跳转 | 每条件真/假各一，rel8 与 rel32(已实现形式)，位移符号扩展正确；EFLAGS 不被分支改写 |
| T-M1-008 | JMP rel、CALL/RET near、PUSH/POP reg/imm | 栈小端、ESP 逐步变化、CALL 压入返回地址、RET 恢复 ESP；嵌套调用 |
| T-M1-009 | 0x66/0x67 覆盖与高位字节寄存器 | 实模式默认 16 位指令下正确切到 32 位操作数/地址；段内偏移回绕按架构定义 |
| T-M1-010 | 提交快照与轨迹回放一致性 | 每条已实现指令的 GPR/EFLAGS/EIP 快照与参考模型逐条一致；HLT 终止语义符合约定 |

补充条目: `T-M1-011` 最小 #UD 异常桩(conditional，仅当 M1 已提供异常交付时启用；用保留/未实现编码触发，不发普通提交；M1 无 DIV/UD2)；`T-M1-012` NEG/NOT 8/32 位结果与标志(已定案属 M1 直接 uop，建议首批后立刻补齐)；`T-M1-013` 未对齐与跨边界访存由核心拆成 dmem 对齐请求(1/2/4B 偏移 1/2/3、跨 4B/16B/4KB，不跨页故障时值正确)。出口: 上表全绿且 T-M1-012/013 转绿(T-M1-011 仅在实现时计)；随机 profile `m1_int` 零差异；每条 M1 已实现形式至少命中一次；无未解释 X。

### M2 微码整数扩展与实模式到保护模式自检

重点两条线。其一，微码引擎上线后的整数指令逐项验证: `T-M2-009` SHL/SHR/SAR/ROL/ROR/RCL/RCR 计数边界(含计数 0/1/掩码后超宽度未定义掩码)；`T-M2-010` SHLD/SHRD；`T-M2-011` MUL/IMUL 各形式与 CF/OF；`T-M2-012` DIV/IDIV 正常商余、除零与商溢出 #DE 精确故障；`T-M2-013` LEA 与 ModRM/SIB/位移寻址；`T-M2-014` MOVZX/MOVSX 与 XCHG；`T-M2-015` MOVS/STOS 的 DF/REP 迭代提交；`T-M2-016` CMPS/SCAS 与 REPE/REPNE 提前终止；`T-M2-017` LODS 与 INS/OUTS(后者按实现)；`T-M2-018` BT/BTS/BTR/BTC/BSF/BSR；`T-M2-019` CBW/CWDE/CDQ 符号扩展与 CLC/STC/CLD/STD/CMC、CLI/STI(Ring0 只改标志，阴影归 M4)，CWD/LAHF/SAHF 仅按 ISA 表；`T-M2-020` PUSHA/POPA、PUSHF/POPF 栈布局与标志掩码；`T-M2-021` SETcc 全 16 条件；`T-M2-022` MOV CR/DR、LMSW/SMSW/SLDT/STR/LLDT/LTR 与段寄存器加载(MOV/POP Sreg)。其二，保护模式自检: `T-M2-001` 实模式完整段折算与 32 位地址覆盖边界；`T-M2-002` LGDT/LIDT/SGDT/SIDT 往返与 GDTR/IDTR 值；`T-M2-003` MOV CR0 置 PE+远跳转清流水装载 CS，进入平坦保护模式执行 32 位代码与栈自检并串口打印 PASS；`T-M2-004` DS/ES/SS/FS/GS 选择子、基址、限长与覆盖前缀；`T-M2-006` I/O 指令 IN/OUT 宽度与 UART 轮询回环(自检打印通路)；`T-M2-008` far JMP/CALL/RET 基本形式。M2 仅承诺加载/IRET 时的基本段权限检查；段限长/访问权限违规的完整 #GP/#SS 验证在 M3 `T-M3-018`；LDT/ARPL/LAR/LSL/VERR/VERW 与调用门/硬件任务切换未定案承诺，分别放 `T-OPT-005`/`T-OPT-006`。出口: M2 全部非条件定向全绿；自检镜像仿真串口 PASS；保护模式 32 位代码、栈、数据访问正确；随机实模式/平坦保护模式整数 profile 零差异。

### M3 分页与 Ring3 系统调用

重点: CR0.PG/WP、CR3、两级 4KB 页表、4MB 页(PSE，若架构支持)、CR2、#PF 错误码 P/W/U/RSVD/ID、TLB 填充与失效、INVLPG/CR3 刷新、TLB/cache 一致性、SMC；TSS/TR、Ring3 进入返回、`INT 0x80` 系统调用；M3 起完整段保护检查 #GP/#SS/#NP 与分页/Ring3 相关检查(M2 仅加载/IRET 基本检查)；新增整数指令 BSWAP/XADD/CMPXCHG/CMPXCHG8B/LOCK。测试: `T-M3-001` 开分页平坦映射与恒等映射；`T-M3-002` 缺页 #PF: CR2=故障地址，错误码 P=0 且保存 EIP=故障指令，物理页补上后 IRET 重试成功；`T-M3-003` 只读/用户页写保护(WP=0 与 1 差异)与 U/S 检查、P/W/U 错误码组合；`T-M3-004` 4MB 大页(conditional 若支持)、A/D 位更新策略；`T-M3-005` 换 CR3 与 INVLPG 单条失效，修改 PTE 后正确生效；`T-M3-006` 取指预取不得在未执行页上误报 #PF(执行位于已映射页尾的指令，下一页不存在)；`T-M3-007` 跨页/未对齐 1/2/4B 读写正确拆分，跨页写保护故障时无部分架构写入；`T-M3-008` TLB 残留: 改 PTE 后用 INVLPG/CR3 刷新必须取新映射；`T-M3-009` 自修改代码同核立即可见(覆盖下一条指令、已预取窗口内指令、循环下一轮指令、跨行/跨页、通过虚别名改另一别名执行的代码)；`T-M3-010` 代码页 PTE 改为用户/监督或不存在后刷新，执行权限正确；`T-M3-011` Ring3 进入/返回(IRETD 恢复 CS/SS/ESP/EFLAGS)、CPL=3；`T-M3-012` INT 0x80 门 DPL=3，Ring3 调内核服务，EAX 返回值/EBX..EDI 保持，返回 Ring3；`T-M3-013` Ring3 执行特权指令(CLI/HLT/IN/OUT/MOV CR/LGDT 等)触发 #GP(0) 且错误码为选择子 0；`T-M3-014` 中断门从 Ring3 进 Ring0 使用 TSS SS0:ESP0，IRETD 回 Ring3 栈恢复；`T-M3-015` 用户态访问监督页 #PF 错误码 U=1；`T-M3-016` 用户指针跨页缺页的内核 copy_from_user 恢复路径(可用简化桩)；`T-M3-018` 段限长/访问权限违规 #GP/#SS(原 T-M2-005 归入完整保护检查阶段)；`T-M3-019` BSWAP/XADD/CMPXCHG/CMPXCHG8B/LOCK 前缀 RMW 与非法 LOCK。SYSENTER/SYSEXIT 不再预设为 M3 承诺，改为 conditional `T-M5-009`(仅实测需要时加入)。出口: 分页/Ring3/保护检查/新整数指令定向全绿；`vmon` 能跑 Ring3 系统调用；随机 `m3_paging`、`m3_ring3` 零差异；TLB 与 SMC 专项全绿。

### M4 中断、异常与定时器

重点: 精确异常、错误码、门类型、EFLAGS.IF 与 STI/MOV SS 影子、外部中断经 PIC 注入、PIT 周期节拍、UART 中断、HLT 唤醒、NMI(conditional 若支持)、EOI/优先级；以及 imem/dmem 总线错误到机器检查向量 18(#MC)的精确与延迟报告语义。M4 不新增整数指令主体(UD2/多字节 NOP/PAUSE/CPUID 等 Linux 实测缺口归 M5 `T-M5-008`)。测试: `T-M4-001` 代表性非法/保留编码 -> #UD 向量 6、无错误码、saved_eip=故障指令、无 GPR 提交(M4 不以 UD2 为必测；UD2 在 T-M5-008 单独验证)；`T-M4-002` DIV/IDIV 除零与商溢出 -> #DE 向量 0、无错误码、故障精确、修正操作数后重试成功；`T-M4-003` INT3(trap 保存 EIP=下一条)、INTO(OF=1/0)、INT imm8、IRET/IRETD 恢复 EFLAGS/GPR；`T-M4-004` 错误码格式表: #DF=0、#TS/#NP/#SS/#GP 的选择子索引/TI/EXT/IDT、#PF 的 P/W/U/RSVD/ID；`T-M4-005` 异常优先级与重试: 指令先发生缺页/保护故障时无部分提交，处理程序修复后仅完成一次(含 PUSH/RMW 等有副作用形式)；`T-M4-006` 各向量服务程序、陷阱门与中断门差异(IF 清除行为)、DPL 检查；`T-M4-007` CLI/STI、STI 后下一条指令执行完才接受挂起 IRQ、MOV SS/POP SS 影子；`T-M4-008` 软件 INT 嵌套、双重故障 #DF 与三故障复位行为(若规格定义)；`T-M4-009` `irq_i` 电平注入: 在指令边界被接受，`int_ack_o` 单周期，`int_vec_i/int_vec_valid_i` 握手取向量正确；IF=0 时保持挂起；`T-M4-010` PIC 初始化/重映射 ICW1-4、OCW1 屏蔽、OCW2 EOI、优先级、从片级联与 IRQ2；`T-M4-011` PIT 通道 0 模式 2/3 周期中断、计数与重装、EOI 后可再次触发；`T-M4-012` UART 中断(THR 空、接收数据就绪、IIR/IER/MCR 回环)；`T-M4-013` HLT 后由待处理中断唤醒并正确返回；`T-M4-014` NMI(conditional)不受 IF 屏蔽、嵌套与 IRET；`T-M4-015` TF 单步 #DB 与 DRx 调试(conditional 若实现)；`T-M4-016` 中断恰在 REP 迭代间到达: 保存 EIP 指回 REP，返回后继续剩余计数且总效果只做一遍；`T-M4-017` 中断/异常交付期间取指或压栈缺页导致的双重故障(若规格支持)；`T-M4-018` 数据总线错误 `dmem_rsp.err=1` -> #MC 向量 18，无错误码、不提交出错指令任何 GPR/EFLAGS 修改、失败写不发有效写，非 REP saved_eip=起始 EIP，REP 已完成迭代保留且 saved_eip 指回 REP，总是发一次异常 trace；注意 io_rsp 无 err；`T-M4-019` 取指总线错误 `imem_rsp.err=1`: 行只标 bad 不立即报错，跳走永不报，只有真正执行该行指令才报 #MC 且 saved_eip=该指令起始 EIP；复位早期或 IDT limit=0 或 #MC 交付中再次出错 -> halted=1 停止取指但仍保留一次 vector=18 的 trace；交付成功时入口/压栈正确；不实现 IA32_MCG_STATUS 等 MSR。M5/M6 结束后若实测需要额外 #MC 细化用例，在此追加不改语义。出口: M4 全部非条件及已承诺 conditional 定向全绿；随机 profile `m4_exc_irq`(允许注入中断、异常可恢复)零未解释差异；vmon 周期节拍正常抢占用户态。

### M5 简单 C 程序、裸机 RTOS 级测试与 Linux 实测缺口指令

重点: 把 CPU 放进接近真实软件的使用方式，并补齐真实 Linux 暴露的少量缺口。验证侧自写 `verification/guest/vmon/` 微型内核(无 libc，串口输出，自带通过/失败码)，以及 clang 交叉编译的小型 C 测试(CRC32、整数排序、64 位乘除软件例程、位域、递归、结构体/数组 memcpy/memset、函数指针、setjmp/longjmp 风格栈切换)，在 32 位平坦保护模式+分页用户态运行；RTOS 最小任务切换: PIT tick 抢占两个 Ring3 或内核任务，系统调用让出/睡眠，信号量与消息队列，上下文切换保存恢复全部 GPR/EFLAGS/ESP。测试: `T-M5-001` vmon 内核自检(内存/VGA 无依赖，串口标记)；`T-M5-002` Ring3 用户任务+定时器抢占+系统调用；`T-M5-003` 纯 C 算法套件宿主机(QEMU)与 DUT 结果逐一相同；`T-M5-004` 协作/抢占式任务切换与 tick 计数；`T-M5-005` M2-M3 已实现微码整数扩展全表回归汇总(确保每条 implemented 形式都有定向+边界并全绿，未实现按 #UD)；`T-M5-006` 故障隔离: 用户任务触发 #PF/#GP/#UD 被内核终止，其余任务继续运行；`T-M5-007` 中断风暴下 LIFO/优先级与丢失计数检查(若支持)；`T-M5-008` Linux 实测缺口指令按定案: UD2(0F 0B)精确 #UD、多字节 NOP(0F 1F /0 等、66 90)、PAUSE(F3 90)不改架构状态、CPUID 最小叶返回架构定案值且不 #UD，期望写死而不照抄 QEMU；`T-M5-009`(conditional) SYSENTER/SYSEXIT 仅在工具链/内核实测需要时加入并测 MSR/特权切换/返回；RDTSC/CMOV 同样只在实测需要时按定案加入对应回归，否则确认编码按未实现处理。出口: vmon 与 RTOS 场景在 DUT 稳定 PASS；C 套件零差异；T-M5-008 全绿；conditional 项按实测需要启用并转绿；整机长跑(至少数百万 tick)无泄漏异常/挂死。

### M6 真实 32 位 Linux 与 BusyBox 验收

目标链路: 32 位内核(架构支持的版本/配置，串口控制台 earlyprintk=serial,ttyS0,115200 console=ttyS0) -> 解压/挂载 initramfs -> 执行 `/init` -> shell 脚本启动 BusyBox ash -> 运行验收脚本输出 PASS。测试: `T-M6-001` 串口 earlyprintk 首批字节在仿真时间预算内出现；`T-M6-002` 内核完成内存/页表/IDT/GDT/TSS/定时器/串口初始化并解包 initramfs，到达 init 标记；`T-M6-003` `/init` 与 BusyBox ash 启动，验收脚本执行通过；`T-M6-004` 系统调用覆盖冒烟: getpid/write/read/open/close/brk/mmap/munmap/fork/clone/wait4/execve/pipe/dup2/nanosleep/kill、信号递送与返回、页故障按需分配、COW fork、栈扩展；`T-M6-005` 用户态回归集(自编静态 i686 程序或经筛选的 Linux selftests 子集)；`T-M6-006` 关机/重启/panic 路径与错误隔离(若内核配置启用)；`T-M6-007` Linux 下 SMC/TLB stress(mprotect 代码页改写并执行、fork/exec 高频切换地址空间)按需。出口: M6 镜像在 Verilator 仿真到 ash 验收脚本 PASS 并保存完整串口日志与镜像哈希；同一镜像上 FPGA 复现；随机与定向回归持续全绿。

## 5. 专题验证设计

### 5.1 自修改代码(SMC)与取指一致性

x86 允许写代码后执行；本核心取指按 16B 块且后续会加 cache/TLB，必须专门验证。要求与测试矩阵:

1. 同核写后执行: 存储指令写入的字节对后续取指可见。测立即下一条(顺序落入，不跳转)、已在预取/已缓存块内、循环中改写下一轮指令、改写在边界处的 1..15 字节指令任意长度覆盖、跨 16B 行与跨页边界。期望: 同核写后通过跳转/串行化或直接顺序都不会执行旧字节；是否要求无串行化覆盖所有情况由架构文档明确，验证按该承诺全测。最低承诺应是: 写指令之后的任何执行路径都能看到新值；若承诺弱于此，则把“需要跳转/串行化”的情形列为实现相关并单独记台账，不默默放过。
2. 别名与物理一致性: 两个虚拟地址 A、B 映射同一物理代码页，经 A 写后从 B 执行可见；物理标记的 I-cache 与 VIPT 别名都受此约束。写页表页自身修改 PTE 与 SMC 交叉。
3. 指令修改路径: 只改第二页的字节、用 16 位写覆盖长指令中部、XCHG/LOCK 等读改写形式写代码区也要测(凡已实现)。
4. 失效后执行权限: PTE 改只读/监督/不存在、换 CR3、INVLPG 后，TLB 不得再给旧翻译或旧权限；代码页从可执行改为不可访问后执行必须 #PF 且错误码正确。
5. 失效原语边界: INVLPG 对任意虚拟地址(含未映射、非规范外)只失效该页不破坏其他页；CR3 重装载即使写入相同值也刷新非全局项；若有 PGE 则全局页保持、INVLPG 仍使该页失效；无 PGE 则按基础语义。TLB 不得缓存无效 PTE 或错误权限。
6. 取指预取副作用: 只取已执行路径需要的翻译；跨入不存在页或监督页的预取不得触发 #PF 或错误地填充权限。

TLB shootdown 说明: 已对齐的里程碑是单核 UP(无 APIC/SMP，SoC 仅 8259/PIT/UART)。UP Linux 内核不需要核间 TLB shootdown，因此跨核 IPI 失效协议不在 M0-M6 门禁，也不虚构一个不存在的第二核来测。但若未来加第二核/缓存一致性，预先约定: 修改 PTE 的核发 IPI；目标核在指令边界响应，执行 INVLPG 或重装 CR3 后应答；发起核等待应答后才能释放页表页；用并发访问压力与“先访问填充旧 TLB—远端改 PTE—发 IPI—再访问”的序列验证；Linux SMP 配置才纳入。当前验证侧仅把 INVLPG/CR3 刷新测透，并在架构评审中保留该扩展点。

### 5.2 异常精确性、中断注入与 Ring3 系统调用

- 精确性定义: 产生异常的指令不产生普通提交事件(`xianli32_trace_t.valid=0`)，只产生 `xianli32_exc_trace_t.valid=1`；故障时所有架构可见 GPR、EFLAGS、控制寄存器均保持该指令执行前语义，`saved_eip` 是压栈的返回 EIP: fault=故障指令 EIP，trap(#DB、#BP、#OF、INT n)=下一条 EIP，外部中断=下一条尚未执行指令 EIP；内存除 REP 已完成迭代的部分结果与架构允许的 A/D 位外不得出现半写。异常处理程序入口状态(CS 选择子、EIP、EFLAGS 的 IF/TF/RF/VM 等)与压栈内容逐项比。恢复类故障用“处理程序修正原因后 IRET”验证原指令恰好完成一次: 如缺页填页后重试 PUSH/RMW、除零改除数后重试；检测是否重复写寄存器或内存。
- 覆盖目标: 每个异常向量至少一例；错误码有/无与编码位；故障/陷阱区分；取指异常与数据异常、取指缺页在压入异常帧时触发双重故障；Ring0/Ring3 来源；IF=0/1、TF 单步对异常交付的影响；REP 迭代间异常与恢复；异常期间外部中断的优先级(按 SDM 与架构定案)。未实现指令/保留编码统一 #UD；特权违规 #GP；栈段问题 #SS；设备不存在或无效系统编程按架构规定。
- 中断注入接口: 测试台在指定提交序号后的周期拉高 `irq_i`，模拟 8259 的 INTA 序列: 看到 `int_ack_o` 后返回向量或按电平模型响应。检查中断只在指令边界被接受；IF=0 时挂起不丢；STI 的下一条指令先执行；MOV SS/POP SS 后禁止中断一拍；`int_vec_valid_i` 未就绪时核心等待行为符合接口约定；中断到达与缺页/故障同拍时的优先级按规格；连续中断不重入同一入口造成栈破坏；EOI 后能再次接受。
- Ring3 系统调用: vmon 建立 GDT/TSS/IDT，Ring3 入口通过 IRETD；INT 0x80 走 DPL=3 的中断门；内核用寄存器约定取服务号与参数，返回值放 EAX；核查进入时 CPL=0 且用内核栈、返回时 CS/SS/ESP/EFLAGS 全恢复；Ring3 直接执行 CLI/HLT/IN/OUT/MOV CRx/LGDT/IRET 到低权限等均被拦；系统调用内访问用户指针缺页的 fixup 路径不破坏内核；若架构支持 SYSENTER/SYSEXIT，另行检查 MSR 初始化、CPL 切换、返回寄存器、IF 行为及与 INT 0x80 的兼容；若不支持，Linux 配置与验收脚本必须只用 INT 0x80 路径，并在风险台账标明。

### 5.3 外设模型: 串口 16550A、PIC 8259A、PIT 8254

- 独立模型: 仿真测试台提供用 C++/Python 写的独立行为模型(或仅在 SoC 联调时用期望检查器)，不复用被测 RTL 外设代码。先测 `xianli32_core` 对独立模型的寄存器交互，再测 `xianli32_soc` 集成外设；后者若只是把同一 RTL 接进系统，必须用独立期望表验证，不能让 RTL 自证正确。
- 16550A: DLAB 下 DLL/DLM 波特率寄存器与普通寄存器切换；LCR 字长/停止位/校验配置不要求真波特率仿真，但 THR/RBR 语义要全；LSR 的 DR、THRE、TEMT、错误位；MCR 回环模式(位 4)让发送数据回到接收；IER 四类中断使能，IIR 中断标识与优先级、读 RBR/写 THR 清中断；FIFO 若实现则测触发级别与 FCR 清除。轮询回环在 M2 就可用；中断驱动收发在 M4 经 IRQ4 注入。
- 8259A: 两片或单从片可选；ICW1-4 初始化序列与重映射到 0x20/0x28；OCW1 屏蔽；OCW2 非特定 EOI、特定 EOI、自动 EOI(若实现)；IRR/ISR/优先级解析、低优先级不抢占高优先级、同片同优先级先低 IR 号；从片经 IR2 级联的向量与 EOI 传播；边沿触发 IR 锁存、电平输入在 EOI 前持续拉高不重复触发；读取 IRR/ISR；伪中断 IRQ7/IRQ15 若实现则测。对核心而言主要验证 `irq_i` 与 INTA 握手；8259 寄存器读写通过 I/O 经 SoC 集成验证。
- 8254 PIT: 通道 0 模式 2 分频与模式 3 方波，计数初值 1、2、0xFFFF 等，计数到 0 重装，读写格式与计数器锁存命令；GATE 有效；输出接 8259 IR0；tick 间隔以测试台参考时钟计，允许架构定义的容差，周期数与 EOI 后下一 tick 不丢。通道 1/2 若未接出至少验证寄存器可读写或按支持表裁剪。
- 时序判定: 外设侧以“事件顺序 + 计数容差”断言，不把周期精确值当跨实现的规格；核心侧 I/O 完成握手(`xianli32_io_req_t.valid` 保持到 `io_req_ready_i`、`io_rsp_i.done` 单拍应答)、地址/写数据/宽度稳定等协议断言逐拍检查。

### 5.4 总线与访存边界

除指令语义外，按 `xianli32_pkg.sv` 的接口契约补充: `imem` 请求 `addr[3:0]==0`，返回 16B 小端行，`bypass` 用于 walker/uncached；跨页取指时取到最后有效页尾不得因预取下一不存在页而故障(见 T-M3-006)。`dmem` 请求只允许自然对齐单元(size 0/1/2=1/2/4B，addr 按 size 对齐，be 在字内且高位为零，wdata 右对齐)，未对齐 x86 访问必须由核心拆成多个对齐请求(如 4B 写 0x...FFE 拆成 2B+2B，4B 读 0x...001 拆成 1B+2B+1B 或按实现)，跨 4B/16B/4KB 边界都测；读-改-写(LOCK 若实现)与普通 store、页表遍历 A/D 回写共用 `dmem` 时的顺序与仲裁不能死锁，`bypass` 不得破坏 cache(后续)。每个端口同一时刻只允许一个 outstanding 请求: 断言 `valid` 保持到 `req_ready_i`、响应恰好一次、`rsp.valid` 不早于请求接受、无饥饿/超时看门狗。无 cache 阶段 TLB 是唯一翻译缓存，M3 起覆盖 TLB 失效与 SMC；若以后加 cache，再追加 cache 命中/替换/行填充与取指数据一致性专项。

**总线错误 = 机器检查 #MC(18)，已定案**: 只有 `imem_rsp.err` 与 `dmem_rsp.err` 表示总线错误；`xianli32_io_rsp_t` 只有 `done/rdata`，没有 `err`。测试台在协议断言之外必须能主动注入 err: (1) 数据侧 `dmem_rsp.err=1`(普通 load/store、拆分访问的任一段、页表遍历读/回写均算)在访问当拍生效: 出错宏指令无任何 GPR/EFLAGS 提交、对失败访问不发有效写、冲刷流水；REP 已提交迭代保留且 saved_eip 指回 REP；非 REP saved_eip=该指令起始 EIP；总是发一次 `xianli32_exc_trace_t.valid(vector=18, has_error=0, saved_eip=上述 EIP)`，成功交付则处理程序入口为 #MC 向量、不压错误码；若复位早期/IDT limit=0 或 #MC 交付中再次出错 -> `halted=1` 终止态不再取指，但仍保留那一次异常 trace。不实现 IA32_MCG_STATUS 类 MSR，这是文档化偏差，测试不按标准 x86 机器检查寄存器要求。(2) 取指侧 `imem_rsp.err=1`: 出错 16B 行只标 bad，不立即 fault；顺序预取到坏行但控制流跳走则永不报；只有取指/译码真正需要执行起始于该坏行的指令时才报 #MC，saved_eip=该指令起始 EIP，且仍只发一次 trace；若该指令之前已因其他异常/中断被取代，以实际被接受的异常为准并在定向测试中明确场景。`T-M4-018`/`T-M4-019` 覆盖这些路径，X 传播断言仍适用。若 DUT 在允许的推测取指时读到坏行但未执行，不得提前产生任何架构异常 trace 或改变可见状态。

## 6. 真实 Linux 之前的最小 OS 与现成测试套件选择

顺序: 手写 `vmon` 最小内核(自己的，无外部依赖) -> 裸机 C 算法/RTOS 任务测试 -> 32 位 Linux + initramfs/BusyBox。不要跳过自写微型 guest 直接上 Linux: Linux 启动失败时无法区分是 CPU 语义错还是内核初始化早、日志少；vmon 每条指令可定位。

- `vmon` 组成(建议): `start.S` 自复位入口；串口轮询输出；GDT/IDT/TSS 初始化；异常入口保存现场并打印向量/错误码/EIP/CR2 后定位失败；系统调用分发；用户态负载与测试注册表；退出码写到调试端口或打印 `ALL PASS <n>`。它同时用于仿真与 FPGA 上板(上板无 isa-debug-exit 时以串口末行 PASS 为准)。这是验证侧自有 guest，放在 `verification/guest/`，不碰真实启动工程。
- 裸机 C 测试: 用本机已装 clang 的 `--target=i386-none-elf -m32 -ffreestanding -nostdlib` 路线(需要 lld/合适的链接脚本；本机是否有 lld 未验证，后续实测；或后续安装 i686-elf-gcc)。不直接用 Strawberry 的 Windows gcc 生成 Linux 目标。
- Linux 启动镜像: 需后续准备 32 位内核源码/交叉工具链/initramfs，属较大准备项，本轮不下载不安装。内核配置与版本由架构支持的指令集合决定(倾向 UP、非 PAE、关闭不支持的硬件特性如 APIC/ACPI 高级特性、串口控制台)；验收以实际启动日志串口标记为准，本方案不假设具体内核版本一定支持某配置，需实测记录。BusyBox 可静态链接 i386 或自写极小 init；验收脚本在 ash 内跑基本管道/重定向/子进程/信号并打印 PASS。
- 现成套件结论(只提确知且不引入大文件):
  - Linux 内核树 `tools/testing/selftests/x86` 可在 Linux 启动后作为用户态回归的补充，但其中不少用例面向 x86-64 或依赖较新 CPU 特性/特定内核配置，且需要 32 位 libc/交叉编译环境；只挑选能在本 i386 环境构建运行的子集作为 M6 辅助项，不作为 M1-M5 前置门禁，不因跑不了全部报告为 CPU 失败。
  - XTF(Xen Test Framework)偏向 Xen 环境下的 x86 测试运行框架，需要 Xen 或相应虚拟化/环境支持，不是为裸机 FPGA 软核设计；不纳入门禁，最多参考其用例思想。
  - kvm-unit-tests 面向 KVM/现代 x86 环境，多数用例假设 64 位或 KVM 特性，与 32 位无虚拟化软核不匹配；不整包引入，只按需借鉴指令/异常测试思路并自己编写等价定向用例。
  - LTP、完整 Linux 内核自测全量、glibc 测试套件体量过大且依赖远多于本 CPU 当前范围；不下载、不作为门禁。真实 Linux 启动 + BusyBox 验收 + 自编回归已足够覆盖 M6 目标。

## 7. 覆盖率与回归门槛

### 7.1 度量

- 功能覆盖(主): 由 ISA 表与提交轨迹/异常事件统计。必测维度: 已实现指令形式 × operand-size(8/32，若实现 16 则含) × 寻址方式(寄存器/ModRM 各模式/SIB/位移/立即数) × 方向与寄存器字段代表性取值；每条指令的 CF 进/出、符号溢出边界、计数 0/1/边界；Jcc 16 条件 × 真/假；异常向量 × 来源 CPL × 有/无错误码；分页组合(P/W/U/RSVD/ID × 是否存在 × R/W/X 访问 × CPL)；TLB 状态(空/命中/失效后)；中断边界情形；外设寄存器读写位。未命中 bin 必须列出，不能只看总数。
- 代码覆盖: Verilator 的 line/toggle/user 覆盖(启动参数以实际 5.054 版本帮助为准，如 `--coverage-line --coverage-toggle --coverage-user`)，`verilator_coverage` 合并标注；重点看控制路径、FSM 状态与转移、译码各分支、TLB/cache 控制、异常入口、握手反压；微码 ROM 内容用功能覆盖衡量而非行覆盖。
- 断言覆盖: 总线握手、单周期 trace 脉冲、异常与提交互斥、无未初始化 X、无非法组合锁存经仿真到综合流贯穿。每个断言至少被对应激励触发过前提；从未触发的断言视为未验证。

### 7.2 门禁阈值(初版，允许负责人据实测调整，不可静默放宽)

| 时机 | 必须满足 |
|---|---|
| 每次提交/合入 | T0 冒烟 100%；M0-M4 的 lint/协议断言零失败；新增或修改的 ISA 形式同时带定向用例；不引入未登记的 X 或未掩码差异 |
| 每个里程碑出口 | 该里程碑及之前全部启用定向用例 100% PASS；该里程碑 ISA 形式功能覆盖 100%(每条至少一个定向命中，关键形式另有边界与负例)；随机启用 profile 零未解释差异；核心 RTL line ≥90%、branch ≥85% 或每处缺口有负责人签字的 waiver；FSM 已实现状态与转移 100% 命中；无未关闭 P0/P1 缺陷 |
| M5/M6 前 | 自上次里程碑以来无回归；累计随机提交指令达 3.4 节目标；M1-M3 所有已实现整数形式全覆盖；vmon+RTOS 稳定；Linux 镜像/工具链/日志基线冻结哈希 |
| 上 FPGA 前 | 第 8 节综合、资源、时序、存储器推断、lint 全过；同一提交的仿真基线在案；bitstream 对应 RTL git 版本可追溯 |
| 上板 | 同一 T0/vmon/Linux 镜像串口 PASS；与仿真结果一致；否则先用片上 trace 复现，不以“板子问题”略过 |

稳定性纪律: 夜间随机测试的失败即使只在老 seed 上偶现也不能忽略，记录 seed/镜像/首次差异；已知未定义差异必须进 waiver 并带依据，否则判红。回归结果附提交哈希、工具版本、镜像哈希、通过/失败/豁免数量，历史趋势可视化即可，不追求华而不实的仪表盘。随机失败最小化后固化定向用例，修复即永久回归。

## 8. FPGA 前的综合、资源与时序检查

在每次 milestone tag 与出 bitstream 前执行并归档报告(本机当前未确认 yosys/FPGA 厂商工具，以下为检查清单与建议预算模型，具体器件/板卡/频率由硬件负责人确定后填入):

1. 静态检查: Verilator `-Wall` 对综合配置零非豁免警告；无 latch、无组合环、无多驱动、无未驱动影响功能的信号、无未声明黑盒。仿真专用语句(`initial`、延时、`$display`、断言)不进综合，或由 `SYNTHESIS`/宏隔离并在报告中列明。
2. 通用综合预演: 有 Yosys 时可用 `read_verilog -sv` + `hierarchy -check` + `proc` + `memory_collect` + `check -assert` 做器件无关预检，再跑目标厂商综合；没有时至少完成厂商综合的 lint/elaboration。检查所有时钟/复位、跨时钟域(若有)约束、异步复位同步释放实现正确。
3. 资源预算表(报告自动解析对照基线):

| 资源 | 主要消耗点 | 初始预算与门禁 |
|---|---|---|
| LUT/逻辑 | 译码、GPR 读多写多、ALU、地址翻译、流水控制 | 以首个综合基线为基准；里程碑增长超基线 15% 或超团队设定器件容量 80% 必须说明并评审 |
| FF | 流水寄存器、GPR、控制状态、TLB | 同上；上板目标器件利用率留 20% 以上余量给布线与时序 |
| BRAM | 微码 ROM、后续 cache/TLB、trace ring | 必须推断为 BRAM 而非巨量 LUTRAM；报告每块用途与深度/宽度，不得超出器件资源 |
| DSP | 乘法(若综合成 DSP)、除法不要组合大阵列 | 记录 DSP48 使用；乘除优先迭代可省 DSP/面积 |
| 时钟/时序 | 关键路径: 取指/译码/ALU/地址翻译/trace 快照 | 在选定目标频率下 WNS≥0、TNS=0、无未约束关键路径；达不到则降频或加流水，不能隐瞒 |

初始建议预算(非硬性数字，待器件选型确认): 核心逻辑先按目标器件 ≤70% LUT/FF、BRAM 按实际块数显式列出，整机 SoC(含 UART/PIC/PIT)上板目标频率先求稳(例如数十 MHz 量级)再逐步提高；每次综合自动输出 LUT/FF/BRAM/DSP 与 WNS 表并对比上次基线。若只有 16GB 机器资源与开源工具链，综合时间也要计入迭代成本，大位宽桶形移位器/组合除法器/大 CAM TLB 是重点审查对象。
4. 存储器推断核对: FPGA BRAM 读延迟与读写同址模式(READ_FIRST/WRITE_FIRST)必须与 RTL 行为一致；寄存器阵列与分布式 RAM 的复位行为差异要核对；GPR 若用 LUTRAM/BRAM 不影响单周期功能仿真但可能在综合后出现同址读写差异，需综合后网表仿真冒烟或至少在最小配置上验证。
5. 时钟/IO 约束: UART 波特率分频与采样、PIC/PIT 计数时钟来源、复位释放同步器、外部时钟引脚与 PLL(若有)约束齐全；未用输入/输出处置；FPGA 上没有“仿真内存”后的启动镜像加载方式(ROM 初始化或下载器)明确。
6. 上板前必须通过: 综合无 error 且无新增关键 warning；时序 met；资源在预算内；综合后/门级仿真至少跑通 T0 冒烟与 vmon 串口 PASS(如厂商流程支持)；bitstream 与仿真通过的是同一 RTL commit。上板后第一件事是用同一 vmon 镜像通过串口打印版本与 PASS，确认时钟、复位、UART、基本指令正确，再上 Linux。

## 9. Trace、调试接口与硬件缺陷定位

### 9.1 Trace 契约落地建议

`rtl/xianli32_pkg.sv` 已把关键语义钉死，验证侧采样器直接按它断言并在覆盖率中统计: `xianli32_trace_t.valid` 与 `xianli32_exc_trace_t.valid` 互斥；HLT 进入停机时发一条 trace(此后不再提交，eip 指 HLT 之后)；REP 每次迭代 `rep=1`，非最后迭代 `iter_last=0, eip` 指回 REP，最后迭代 `iter_last=1, eip` 为 REP 之后下一条(因此只有最后迭代与 QEMU 整条指令完成后状态对齐)；异常 `saved_eip` 按 fault/trap/外部中断语义；异常记录与普通提交不能同拍混淆。总线错误 #MC 是唯一可能在 `halted=1` 终止态仍发出异常 trace 的路径，采样器必须在停机后继续监听一拍/整个终止期以捕获那一次 `valid(vector=18)`，不可见到 halted 就提前关闭采集。pkg 已给出 `TRACE_LEVEL`: 0=none 恒零、1=compact(eip/len/eflags/rep/iter_last+异常)、2=full(加 GPR/段/CR 快照)，恰好满足分级需要: 仿真默认 full；若综合后宽快照多路选择器成为关键路径，可改用 compact 或寄存输出延迟一拍/拆多拍，但需同步改采样器；上板片上 ring 只留 compact 字段，不每拍存 256 位 GPR。验证侧不要求 RTL 增加额外写口，内存写序列由测试台总线监视器与最终内存镜像负责。

### 9.2 推荐调试手段(由轻到重)

- 提交级 trace + 内存镜像 + 总线写监视器: 仿真永远开启(失败时落盘)；给出首次分歧的 `seq`、EIP、指令字节、双方 GPR/EFLAGS/CR/段差异字段。REP 只在整条指令完成点与 QEMU 比，迭代中间状态由定向断言或独立模型检查。
- 只读 `dbg_reg_i/dbg_data_o`: 复位值检查、HLT 停止后读全部架构寄存器、定向测试逐条比对；需保证读无副作用，不用于运行中不可综合的偷看逻辑。
- 波形: Verilator `--trace`/FST 或 VCD 按需开启，回归失败自动保存出错提交前后小窗口，避免默认全量波形拖慢长跑。关键信号分组: 流水 valid/ready、PC/取指块、译码微码入口、GPR 写、标志写、dmem/imem 握手、TLB/cache 命中、异常接受、中断采样。
- 断言 binder(仅仿真): `trc_valid` 单拍且与异常互斥；提交时指令长度 1..15；异常不写 GPR/EFLAGS(除架构规定)；GPR 写索引合法；总线请求保持稳定到 ready；无 X 进入控制状态；HALT 后无提交；中断只在边界窗口接受；TLB 不得同时命中冲突翻译。
- 上板片上 trace ring(资源允许后加): 小深度(如 512-2048 项)环形缓冲，每项存精简事件: EIP、长度或槽位、指令低 bits/类别、EFLAGS 压缩、异常向量/标志、可选 PC 哈希；触发条件: 异常/双重故障/非法访问、PC 匹配、看门狗超时、外部按键或串口命令；停止或冻结后经 UART/调试总线读出。UART 115200 下几千项读出需数十秒，可接受；默认深度从 256-512 起步。仿真证明触发后移植到 FPGA。
- 性能/健康计数(可选): retired 指令数、周期数、异常计数、TLB miss/刷新次数、中断计数、总线等待周期；辅助判断活锁、中断风暴、TLB 未失效类问题。

### 9.3 Hardware bug 定位流程

1. 复现: 固定 RTL 版本、测试镜像/seed、测试台版本；确认失败是确定性的，记为 bug 条目。
2. 定位首次分歧: 用提交级 diff 找最小 `seq`；记录上一条已一致状态(寄存器/内存/控制寄存器)，对照参考模型下一条应做什么与 DUT 实际提交/异常。
3. 缩小: 随机用例用指令删除/立即数简化自动最小化；定向用例去除无关前序。目标 ≤10 条指令或单条指令的某个边界操作数。
4. 分类: 译码字段错、ALU 标志错、立即数/位移符号扩展错、寻址/字节使能错、栈顺序/ESP 错、控制流预测或刷新错、自修改/预取陈旧、TLB 未失效或权限错、异常优先级/精确性/错误码错、中断握手/影子错、外设寄存器语义错、X/初始化问题。先对照 SDM/ISA 表确认到底哪边错，QEMU 不是最终裁判。
5. 看波形: 只取失败提交前后窗口，对照上一条一致提交的架构状态检查内部信号；优先验证最接近架构输出的假设(提交值是否已错、ALU 输入是否正确、译码是否错、mem 返回数据是否正确)，逐级往上游回溯到首个错误节点。
6. 固化: 最小复现写成带编号定向测试或生成器固定 seed，加入对应里程碑回归；修复后跑该用例+全套+夜间随机确认。若根因是规格未定义/歧义，更新 waiver 或架构文档并通知设计负责人，而不是默默改期望。

## 10. 仓库目录建议与职责边界

只写验证侧范围，不碰 `docs/architecture.md`、`docs/microarchitecture.md`、`docs/milestones.md`、`rtl/`、`sim/` 与旧工程 `C:\Tools\z86_pc_minimal`。建议最终形态(**加粗为 v1.3 已落盘；未加粗仍是后续目标**):

- **`docs/verification.md`**: 本文档。
- **`verification/README.md`**: 入口、实际状态、文件表、运行命令、已测用例与期望、覆盖边界和下一步。
- **`verification/testplan.json`**: 机器可读门与测试清单(M0-M6 + 微码整数扩展 + 可选)，供回归脚本生成矩阵与统计。
- **`verification/tools/check_testplan.py`**: 清单自检脚本(仅标准库)。
- **`verification/isa/isa_subset.json` + `isa/check_isa.py`**: M1 形式/标志/异常/覆盖登记表与模式自检(22 助记符、115 形式、16 条件、17 异常向量)。
- **`verification/ref/x86_flags.py` + `ref/test_x86_flags.py`**: 独立整数标志模型与 19 项自测。
- **`verification/ref/m1_ref.py` + `ref/test_m1_ref.py`**: 独立 M1 解释器(读 RAM 字节流，输出提交/异常 trace、区域签名与停机状态)与 20 项自测；golden 的真值目前是独立模型+手算断言，尚无 QEMU 交叉。
- **`verification/ref/m2_ref.py` + `ref/test_m2_ref.py`**: v1.3 新增的独立 M2 指令纵切片参考解释器与 14 项自测(标志掩码、串操作迭代、#DE 终止桩、端口 I/O 从机契约、RAM 区域；不读 RTL/QEMU)。
- **`verification/tb/tb_m1_golden.sv` + `tools/run_m1_golden.py`**: M1 专用 Verilator golden 测试台(只读 RTL、1 MiB RAM、ROM 装载、trace/exc/RAM/最终状态采集与比较、全 trace 回放)。它不是完整总线协议断言/外设测试台；尚缺通用 binder、独立 UART/PIC/PIT 模型与--trace 失败窗口。
- **`verification/rtl/tb_m2_golden.sv` + `tools/run_m2_rtl.py`**: v1.3 新增 M2 独立测试台/运行器；逐条比较提交与异常 trace、IO trace、两段 RAM、最终状态，按 RTL/TB 修改时间重建缓存；仅由测试台提供最小端口从机，不是完整外设。
- **`verification/tools/build_m1_images.py`、`gen_m1_jcc_test.py`、`gen_m1_expected.py`、`build_m2_images.py`、`gen_m2_expected.py`、`run_m2_rtl.py`**: 镜像构建、用例/期望生成与运行。
- `verification/gen/`: 约束随机生成器、种子与最小化工具。
- **`verification/tests/m1/`**: 12 个带编号汇编源与 `expected/` 下 12 份冻结 golden；覆盖 T-M1-001..009、011..013，T-M1-010 由测试台全 trace 回放承担。**v1.3 新增 `verification/tests/m2/`**: 23 个汇编源(T-M2-001..015，其中 006 分 a..h、008 分 a/b)与 `expected/` 下 23 份冻结 golden。`tests/m3..m6/` 待建。工程资产编号与 `testplan.json` 的架构验收编号只是各自的局部编号，同号不保证同一含义，状态映射见 `verification/README.md`。
- `verification/guest/vmon/`: 自写微型保护模式内核、Ring3 负载与 RTOS 演示。
- `verification/linux/`: M6 内核配置/构建说明、initramfs 清单、BusyBox 验收脚本、串口日志基线。
- `verification/waivers/`: 未定义行为与覆盖豁免，每条有 SDM/架构依据、负责人、复审时间。
- `verification/bugs/`: 失败归档、最小复现与回归引用。
- **`verification/results/`**: 运行产物，git 忽略，不入库大日志/波形；当前有 `m1_ref_tests.log`、`m2_ref_tests.log`、`test_x86_flags.log`、`m1_rtl_vs_golden.log`、`m2_rtl_vs_golden.log`、`m2_rtl_build.log`。`verification/build/` 全为生成物，可重建、不入库(含 `m1/*.bin`、`m2/*.bin`、各 RTL 日志、`m2_rtl/` 与 `obj_m1_golden/` 等)。

接口协作: 测试台只通过 `xianli32_pkg.sv` 中已公布的 struct/端口连接；`dbg_reg_i` 索引表、trace 字段最终名以 pkg 为准；若实现与本文假设有出入，改验证侧适配器并在本文变更记录登记，不修改架构文档替对方决定。

## 11. 最先做的三件事

> v1.3 状态更新: 下面第 1、2 条的 M1 全绿已在当前 RTL 达成；M2 整数纵切片的第一批已落盘 23 例全绿。后续按以下顺序推进，历史措辞保留以对照 v1.2：

1. **守住已转绿基线并补强断言**: 每次 RTL 变化重跑 M1 与 M2，归档日志与哈希；后续补 trace/exc 单拍互斥、总线稳定、X 检测等 SVA 与失败自动波形窗口，把“碰巧输出一致”升级为“协议也可证”。
2. **等设计交付保护模式/异常/中断后逐片独立验收**: 先做真实 GDT/IDT 装载、CR0.PE+远跳转、平坦 32 位代码/栈/数据与串口自检；再做 #DE/#UD 经 IDT 交付、IRET 重试、PIC/PIT/UART 注入、STI/MOV SS 影子、精确异常与 REP 中途中断。不要用当前终止桩通过冒充这些已完成。
3. **引入外部真值并量化覆盖**: 在用户批准的固定版本模拟器/工具链落盘后做签名级到提交级交叉，随后加约束随机生成与最小化；补覆盖率收集、门禁与 FPGA 综合/资源报告。LDT/任务门/Linux 套件等仍按原计划后置。

以下为 v1.2 的历史优先级原文:

1. **把当前 M1 RTL 点成全绿**: 设计侧复核已交的两类失败证据并修复——跨 16B 取指行的指令停住(优先查取指缓冲跨行拼装/valid/ready 或 16 位取指流对行边界的处理)；T-M1-005 `f015: 66 0D ...` 的译码长度/指令字节拼装(7 字节吞下一条 66)。每次 RTL 改动后刷新 RTL 快照，跑 `python verification/tools/run_m1_golden.py`(默认直接复用已编译测试台，不会重编；仅测试台改动或首次才加 `--build`；单例可加 `--only T-M1-005`)；目标 12/12 PASS，并把日志与 RTL 哈希归档。同步补 M0 断言：单拍 trace、trace/exc 互斥、总线请求稳定、X 检查。
2. **给 golden 接独立真值**: 不把 QEMU 当最终裁判，但要有独立交叉，避免模型与 RTL 同错。接入固定版本 QEMU i386 TCG 的便携分发(用户批准后再下载，本轮未装)，为 M1 子集写适配器，先比冻结镜像的签名/全 trace；通过后补约束随机 M1 生成器(覆盖全部 115 形式、前缀组合、行边界、EFLAGS 边界、短长编码)与种子最小化，把随机差异收敛成带编号回归。同步补模型边界: 16 位 GPR 形式、非零段基址、完整 #UD 条件与更多独立手算断言。
3. **按门向上补验证资产，不跳级**: M2 先用 vmon/自检镜像串口 PASS + 保护模式 GDT/IDT/TSS 定向，M3 补分页/#PF/CR2/TLB shootdown/自修改代码/Ring3 syscall，M4 补可编程中断注入(串口/PIC/PIT 独立模型、精确异常/影子/REP 中断/#MC)，再上简单 C/RTOS 与 32 位 Linux 验收。每个门出口前补齐覆盖门槛(指令形式≥100%、FSM/分支、异常精确性、总线协议、FPGA 前综合资源预算)与失败归档；本轮只完成 M1 子集的第一批资产，不冒充 M1 出口。

## 12. 变更记录

- v1.0 2026-12-18: 初版。依据 cpu-design-lead 对齐消息固定接口/里程碑假设；落盘验证计划、清单与自检脚本。未运行 RTL、未安装工具、未下载 Linux/测试套件。
- v1.1 2026-12-18: 同步正式名「星璃核 Xianli-32」: package `xianli32_pkg`、类型/模块 `xianli32_*` 全部替换 `cx32_*`。按 cpu-design-lead 定案把原 MX 门并入 M1-M5 与 OPT，清单由 87 条/9 门改为 95 条/8 门；新增 NEG/NOT、未对齐访存、M2 微码整数扩展与栈/位/系统指令、M3 BSWAP/CMPXCHG/XADD/LOCK 段保护、M4 #MC 数据/取指总线错误两项、M5 Linux 缺口指令(UD2/多字节 NOP/PAUSE/CPUID)；SYSENTER/SYSEXIT 改为 conditional。明确 `io_rsp` 无 err，只有 imem/dmem 的 rsp.err 触发 #MC(18)。
- v1.2 2026-12-18: 独立验证首批落地。新增 ISA manifest/自检、独立 x86 标志模型(19 测)、独立 M1 参考解释器(20 测)、12 份 M1 汇编/镜像/冻结 golden、M1 Verilator golden 测试台与自动比较器。用自建 harness 对当前 RTL 快照实测得 4 PASS/8 FAIL，已把首次差异、期望/实际值与两类根因假设同步 lead；未改任何 RTL/架构文档。补充当前边界(无 QEMU 交叉、无随机生成器、无完整总线断言、仅 M1 子集)与基于实测的后续三步。
- v1.3 2026-12-18: M2 指令纵切片独立验证落地。新增独立 `m2_ref.py`/14 项自测、23 份 M2 定向汇编与冻结 golden、M2 测试台/端口从机、构建/生成/运行脚本；M1 runner 依赖补齐后归档 M1 12/12。设计侧 22:42:17 更新核心后，验证侧 22:42:37 重编实跑当前 RTL，M2 23/23 PASS(955 commits + 9 exc)，22:42:49 重跑 M1 仍 12/12；明确标志未定义掩码、REP 迭代/计数 0、F2/F3、地址/操作数宽约定。记录模型 BT 族 CF 自查纠错，不按 RTL 回填；新增 013 乘除边界、014 倒序重叠串操作、015 带非零标志的 #DE 不半写。补充“仅纵切片全绿、未完成保护模式/中断/Linux/随机/覆盖/FPGA 门槛”的边界与 `testplan.json` 编号说明。
- v1.4 2026-12-18: 保护模式窄切片首批 4 例落地，独立模型自测 82 条；期间抓出并记录 trace 段选择子打包顺序错误与模型 IF/HLT 语义纠错；结果以 0.3 节历史快照为准。
- v1.5 2026-12-18: Ring0 保护模式窄切片扩至 14 例，新增 PUSHF/POPF/CLI/STI、软件 INT/INT3/INTO、9 类软件坏门、far CALL/RETF 及精确目标故障、硬件 #DE→#DF 两阶段交付与终止、软件坏门 #GP→#DF 交付与终止；PM 自测 82→460 条手算断言。定向 T-PM-013/014 在旧核心 `9d505513...` 抓出软件门错误码 `vector<<3|2` 应为 `vector<<4|2` 的真实 RTL bug，保留旧失败日志；设计修为 0x802 后，验证侧在新核心 `736a4c77...158a` 重编实跑 M1 12/12、M2 23/23、PM 14/14。更新 `verification/README.md` 为 v1.5 实测状态；对外仅宣称指令纵切片与 Ring0 窄切片通过，不外推整项 M2、Ring3/分页、真实外设或 Linux。
- v1.6 2026-12-18: 预实现 A 片外部可屏蔽中断验证。新增 `irq_ref.py` 窄契约模型、7 条 IRQ 汇编/golden、电平源+ack 观察黑盒测试台和运行器、手算自测；旧核心 `fe69e236...` 编译实跑为 1/7(仅无 ack 的 T-IRQ-006 通过，6 条预期失败)，归档 `irq_rtl_preimplementation.log`，不计作通过。明确 STI/MOV SS/POP SS 阴影、电平保持、REP 末次后延迟基线、陷阱门 IF 保持及模型未覆盖边界；等新 RTL 再实跑更新当前结论。
- v1.7 2026-12-18: 新候选核心 `xianli32_core.sv=cd5a622aac482acf58769e5ace669397f64243c4a23e4b003e26aed8893b9f04` 上，验证侧重编实跑外部 IRQ 7/7；同一候选连续回归 M1 12/12、M2 纵切 23/23、PM 窄切片 14/14 全绿，并归档 `irq_rtl_vs_golden.log`、`m1_rtl_vs_golden.log`、`m2_rtl_vs_golden.log`、`pm_rtl_vs_golden.log`。设计侧确认仍属候选、尚未宣布冻结，故只记录候选证据；不声称整项 M2、Ring3/分页、真实外设或 Linux 已通过。更新 README 为 v1.7。
- v1.8 2026-12-18: 扩 A 片 IRQ 至 10 例，新增 POPFD 0→1 阴影、外部坏门升级 #DF 有效交付、旧 IF=1 不重复置阴影负向对照；修独立模型汇编编码/帧偏移并保留手算自测。新核心 `e102c075...1859e6` 上 M1 12/12、M2 23/23、PM 14/14、IRQ 10/10，合计 59/59；旧候选日志移存 `archive_cd5a/`。设计负责人 23:39:54 确认 e102 为 A 片最终冻结 SHA，随后更新范围声明，不外推整项 M2/Ring3/外设/Linux。
- v1.9 2026-12-18: 并入下级 `verify-b-periph2` 的 B 片 SoC 独立实跑：同核心 `e102c075...` 与 SoC `e9f58b3a...e695` 上，定时器/PIC 35/35、UART 发送/FIFO 中断 51/51、UART 接收/RDA 中断 40/40，逐周期重放无差异；记录 PIT 初始化 OUT 边沿首个锁存 IRQ 待设计确认。另归档最小复现，合法 `A3`(MOV moffs32,EAX)在 EIP=0x41 被核心报 #UD 的预期失败 1/5，真实缺陷已转设计负责人；不声称核心 M2 全部实现，不外推外设未测功能。更新 README 为 v1.9，冻结 A 片日志不回改。
- v2.0–v2.3 2026-12-19: 见 README 历史节，依次为 d879 独立61/61+SoC131、fa69 批次1 73/73+SoC131、hotfix1 3222f173 上旧套件73/73+SoC131+定向54。期间按契约/手算持续保留模型自纠与旧红日志，不按 RTL 回填；fa69 的 D1/D2/D3/O1/O2 是真红后于 hotfix 修复，AF 未定义位假阳性与 LAHF 归属等历史事件以 `results/incidents/README.md` 为准。
- v3.0 2026-12-19: 最终合并快照 `final_251c67c5` 上独立重编实跑旧四组73/73、SoC131/131、hotfix 定向54/54；新增独立真实模式 CPUID/CMOV/LOCK XADD/CMPXCHG/CMPXCHG8B/非法LOCK/FS-GS栈/LFS-LGS-LSS/XLAT 探针13/13，并明确未覆保护模式权限/回滚/系统组/IO边界。所有新哈希与原始日志归档，更新 README 为 v3.0；不冒充实测整项 M2/Linux。
- v3.1 2026-12-19: 在只读 final 快照上将独立真实模式探针扩至 26/26，新增 CPUID 前缀/保留叶边界、SGDT/SIDT、SLDT/STR、CR2/3/4 合法往返与 CR3 保留位 #GP、DR0..3 读写/DR6-7 复位/DR4-5 门控与 DE=1 读别名、LMSW/CLTS、RDTSC 递增与状态保持；保留探针/检查器自纠日志，不记成 RTL 缺陷。审阅 `docs/batch4_plan.md` 第3节并将错误码公式、目标CS RPL不变量、LTR busy/写回、IRETD未定项等疑点反馈设计负责人，设计已将其钉死到3.3-3.6；4A RTL尚未冻结，仍是计划。注意v1.5的0x802曾是旧项目契约定值，新批次4A统一改为`(vector<<3)|2|ext`；final快照实测仍属旧契约，切新快照后须按新口径重算软件坏门期望并保留旧日志。另落 `verification/prep/batch4a/` 独立4A决策核与14组手算自测(全OK、非硬件实跑)。更新 README 为 v3.1，仍只声明真实模式定向通过。
- v3.2 2026-12-19: CMPXCHG8B 候选只读快照 `cmp8_e9f38ba5` 手写六定向探针6/6，修复验证侧BFM/错误注入/检查器问题，未改RTL；当时仅定向，未外推旧回归。
- v3.3 2026-12-19: 在只读隔离候选 cmp8 上独立重编译实跑全套：核心73/73、SoC/外设131/131、hotfix定向54/54、旧final_new探针26/26(验证侧观察台补 `size=3` 高字后)，合计284/284；记录4个RTL变化文件与哈希、证据manifest、旧台兼容缺口。结论为该CMPXCHG8B修复候选可供合并，4A未合入，不外推整M2/Linux/综合。
