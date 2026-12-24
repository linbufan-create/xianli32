# Xianli-32

### One CPU. Multiple FPGAs. Infinite Possibilities.

Write Once, Run Across FPGAs.

**星璃核** · An open hardware project building a portable 32-bit CPU and SoC platform for multiple FPGA vendors and boards. The first hardware target is the **Gowin Tang Nano 20K**. The project implements a subset of IA-32 in SystemVerilog.

[Project website](https://linbufan-create.github.io/xianli32/) · [Documentation](#documentation) · [Roadmap](#roadmap) · [Contributing](CONTRIBUTING.md) · [CERN-OHL-S-2.0](LICENSE)

## Choose your starting point

| Goal | Implementation | Evidence |
| --- | --- | --- |
| Run a bare-metal C program | Tang Nano 20K compact core, unified SDRAM and serial loader | [Board tests and setup](docs/tn20_loader.md) |
| Bring up the board | ROM with 8 KiB scratch RAM or a separate 8 MiB SDRAM sweep | [Board guide](docs/tang_nano_20k.md) · [Memory test](docs/tn20_sdram.md) |
| Study interrupts and address translation | Simulation SoC with PIC, PIT, UART, MMU and TLB | [Pipeline](docs/pipeline.md) · [Verification ledger](docs/verification.md) |

## Architecture

```text
                   Shared SystemVerilog
           decoder  /  integer ALU  /  16550 UART
                       |              |
        +--------------+              +---------------+
        |                                             |
  xianli32_soc                               xianli32_tn20_system
  Simulation path                            Tang Nano 20K path
  core + MMU/TLB                             compact + iterative mul/div
  RAM + optional ROM                         boot ROM + scratch or SDRAM
  PIC + PIT + UART                           COM1 + LED + board pins
```

The simulation core can overlap decode with execution. The compact core runs one instruction at a time and can fetch code from the same SDRAM it uses for data. Its flat 32-bit mode uses a board-specific ROM convention. Full i386 compatibility and OS boot remain open goals.

## Build and verify

Run from the repository root with PowerShell 7. The current runners target Windows with MSYS2 UCRT64 Verilator and GNU Make. The board tests also use NASM. The loader test compiles C with Clang, LLD and ELF-capable GNU Binutils.

```powershell
pwsh -NoProfile -File scripts/lint.ps1
pwsh -NoProfile -File scripts/run_smoke.ps1
pwsh -NoProfile -File scripts/run_regression.ps1 -NamePattern 'run_tn20*.ps1' -Jobs 2
```

For the reference board, build the loader with Gowin Education. Configure the generated bitstream using the [SRAM programming instructions](docs/tn20_loader.md) before uploading. Replace COM4 with the board's serial port.

```powershell
pwsh -NoProfile -File scripts/build_tn20.ps1 -Loader
# After SRAM configuration
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/hello.c -WaitForHalt
```

The example sums 7 through 22 and prints `Xianli C sum=0xE8`. The [SDRAM sweep](docs/tn20_sdram.md) is a separate build that overwrites memory on reset.

## Roadmap

| Stage | Scope |
| --- | --- |
| Phase 1 · Implemented | Simulation SoC and the Tang Nano 20K compact reference, including SDRAM, UART loading and freestanding C |
| Phase 2 · In development | Document portability requirements and separate shared logic from board assumptions in the design plan |
| Planned | Review a platform abstraction layer, validate other Gowin targets and investigate AMD/Xilinx and Intel ports |

Only Tang Nano 20K has a documented hardware implementation. See the [development roadmap](https://linbufan-create.github.io/xianli32/roadmap/) and [platform requirements](docs/fpga_board_requirements.md).

## Documentation

| Directory | Contents |
| --- | --- |
| [rtl](rtl/) | Simulation CPU, SoC and shared SystemVerilog modules |
| [fpga/rtl](fpga/rtl/) · [fpga/tang_nano_20k](fpga/tang_nano_20k/) | Compact CPU, SDRAM controller, board tops, constraints and ROM firmware |
| [fpga/tn20_c](fpga/tn20_c/) · [examples/tn20](examples/tn20/) | C startup, linker script, minimal runtime and runnable guests |
| [sim](sim/) · [scripts](scripts/) | Testbenches, regression runners, builds and serial upload |
| [docs](docs/) · [verification](verification/) | [Architecture history](docs/architecture.md), [ISA gaps](docs/isa_gap_audit.md), [exception boundaries](docs/exception_semantics_deviations.md) and evidence |
| [website](website/) | [Site source, local preview and Pages instructions](website/README.md) |

<details>
<summary>中文技术说明 · 仿真核心、板级实现与验证方法</summary>

星璃核是一个用 SystemVerilog 从零实现的 32 位 IA-32 兼容软核及配套的仿真优先片上系统。RTL 不依赖厂商处理器 IP，统一使用 `xianli32_` 前缀。核心采用顺序流水线，取指和译码可与上一条指令的多周期执行重叠，外围包含自研内存接口、分页与地址转换单元、中断控制器、定时器、串口和引导逻辑。

主树 `rtl/` 包含 16 个 RTL 模块。流水线配置、适用条件与边界见 [pipeline.md](docs/pipeline.md)。

另有一个可在 **Tang Nano 20K** 上运行的[板级精简版](docs/tang_nano_20k.md)。它复用主树的字节串行译码器、寄存器堆、整数 ALU 和 16550 串口，采用单指令多周期执行和迭代乘除。数据内存可选 8 KiB 片上 RAM 或 [8 MiB 封装内 SDRAM](docs/tn20_sdram.md)。SDRAM 自检版由自研控制器完成刷新与字节选通，x86 程序从复位 ROM 执行全容量读写自检，再响应 USB 串口请求。板级版支持 16 位和 32 位平坦地址整数子集，下文的保护模式、分页和中断交付能力属于主树核心。

[统一内存与 USB 串口加载器](docs/tn20_loader.md)使用同一片 SDRAM 存放指令、数据和栈。复位 ROM 接收程序并读回校验，随后转入 SDRAM 执行。程序用 `HLT` 返回加载器，可以连续换程序。构建时使用 `scripts/build_tn20.ps1 -Loader`，上传使用 `scripts/send_tn20.ps1`。汇编和二进制默认加载 16 位程序。添加 `-Mode32` 可加载最多 8120 KiB 的 32 位裸机映像，使用 32 位相对分支、近调用和高地址栈。

[裸机 C 开发环境](docs/tn20_loader.md#裸机-c-程序)使用 Clang 和 LLD 生成 32 位映像。上传脚本可直接接收 `.c` 文件，自动编译、链接并通过 562500 波特串口发送。启动代码清零 BSS，进入 `main`，返回后交还控制权给 ROM。

## 做了什么

### 处理器核心

- **执行模式**：上电从实模式向量 `0xFFFFFFF0` 开始，可切换至 32 位保护模式。RTL 提供 ring 0 内核态与 ring 3 用户态的平坦段模型、特权级检查、TSS 内核栈切换，以及经中断门进入内核并由 `IRETD` 返回用户态的能力。
- **通用整数运算**：8、16、32 位传送、加减带进位、逻辑、比较、测试、取反、求补、增减、符号扩展、交换、查表、条件设置与条件传送；无符号及有符号乘除、单操作数和双/三操作数形式、溢出异常；移位、循环移位、双精度移位、位测试与位扫描。
- **控制流**：短跳转、近跳转、条件跳转、近调用与返回、远直接调用与返回、间接调用与跳转、`LOOP` 系列、`JECXZ`、`ENTER`/`LEAVE`、`PUSHA`/`POPA`。保护模式下的 `CALL`/`RET` 系列支持压栈、出栈、特权级切换和中断前后现场恢复。
- **变长译码**：支持 8/16/32 位操作数、16/32 位寻址、传统段覆盖、重复前缀与 `LOCK` 前缀，ModRM、SIB、位移和立即数，以及 `A0`-`A3` 直址传送。非法编码与坏前缀转为非法指令异常。
- **串操作与端口**：`MOVS`、`STOS`、`LODS`、`SCAS`、`CMPS`、`INS`、`OUTS` 及重复前缀，方向由 `DF` 控制；独立端口总线支持 8、16、32 位输入输出。
- **保护模式与分段**：`LGDT`、`LIDT`、`LMSW`、`SMSW`、`MOV CR0`、远跳转、代码与数据段选择子加载。每个段寄存器保存隐藏的基址、限长与属性缓存；取指、数据访问、栈操作和远控制转移按模式与特权级做段转换、权限和限长检查。
- **分页与地址转换**：32 位非 PAE 两级页表，4 KB 页粒度，支持 `CR0.PG`、`CR0.WP`、页表存在位/权限位检查、页故障错误码与 `CR2` 故障地址。内置 16 项全相联快照式 TLB：未命中时遍历页表，命中时按当前特权级重新判定读写与取指权限；成功提交时安装翻译，故障指令不留下半成品项。`INVLPG` 按页选择失效，合法写 `CR3` 全刷；取指行在数据写入后丢弃，以维持自修改代码一致性。
- **系统控制与调试**：`CPUID`、`RDTSC`、仅 MSR `0x10` 的 `RDMSR`/`WRMSR`；`SLDT`、`STR`、`LLDT`、`LTR`、`VERR`、`VERW`、`SGDT`、`SIDT`、`LAR`、`LSL`、`CLTS`；`MOV CR2`/`CR3`/`CR4` 与 `MOV DR`，带保留位和特权检查。
- **位操作与原子读改写**：`BSWAP`、`XADD`、`CMPXCHG`、`CMPXCHG8B`；`F0 LOCK` 白名单校验，单核串行执行读改写；`FS`/`GS` 压栈弹栈、`LSS`/`LFS`/`LGS`。
- **异常与中断**：软件 `INT n`、`INT3`、`INTO`、`IRET`/`IRETD`；除零、非法指令、通用保护、段不存在、栈异常、页故障、机器检查、双重故障等经 IDT 门交付。外部可屏蔽中断在指令提交边界接受，经应答取得向量，按中断门清 `IF`、保存现场并转入处理程序。`STI` 使 `IF` 从 0 变 1 时建立一指令影子；`IF` 已为 1 的 `STI` 不再另建影子；`MOV SS`/`POP SS` 后保护紧跟的一条指令；可唤醒 `HLT` 在保护模式且 `IF=1` 时可被可交付中断唤醒。
- **可观测性**：每次指令提交输出退休轨迹，异常接受输出异常轨迹；可配置为关闭、精简或完整快照，另有寄存器调试读口与停机指示。

保护模式与分页能力限于上述明确描述的范围：不声明完整 i386 兼容、ring 3 页保护、硬件访问位/脏位、全部特权门与任务切换，以及任意指令边界或嵌套中断。`CMPXCHG8B` 部分多写故障边界、`POPF`/`IRETD` 开中断的特定实现行为、派生异常顺序等细节，记录在 [architecture.md](docs/architecture.md)、[isa_gap_audit.md](docs/isa_gap_audit.md) 和 [exception_semantics_deviations.md](docs/exception_semantics_deviations.md) 中。

### 片上系统与外设

`xianli32_soc` 将处理器核心与自研外设连接为可仿真运行的 bring-up 平台：

- **片上引导内存**：`xianli32_bringup_ram` 是参数化多存储体同步内存，默认 256 KiB。取指口每次返回 16 字节对齐指令行，数据口按 32 位字访问，可经预载口写入初始程序与数据。
- **可选启动 ROM**：`xianli32_boot_rom` 映射到高 64 KiB 地址窗口，复位向量位于 ROM 顶端。ROM 内的 16 位实模式引导程序初始化串口并发送固定问候串，用于验证真实冷启动取指路径。
- **16550 兼容串口**：`xianli32_uart16550` 实现 COM1 常用寄存器、收发 FIFO、固定 8N1 帧格式、可编程整数分频、回环模式、错误状态与收发中断。收发数据经内部移位寄存器串行发送或采样，对外提供 `txd`/`rxd` 引脚。发送位时钟由自由运行的分频器产生，从空闲启动时首帧起始位宽度会随启动相位变化；精确行为与适用边界见[独立时序审查](docs/verification.md)。
- **8259A 兼容中断控制器**：`xianli32_pic8259` 在一个模块内实现主从级联两片，支持初始化命令、中断屏蔽、边沿或电平触发、固定优先级、IRR/ISR/IMR 访问、普通与指定 EOI、指定基础向量，以及主片 IR2 级联和特殊全嵌套模式。
- **8254 兼容定时器**：`xianli32_pit8254` 实现三个 16 位减计数通道，支持模式 0、2、3、4、二进制计数、门控、计数锁存与分两次读写，通道 0 的脉冲驱动主片 IRQ0。
- **SoC 集成**：CPU 字节端口访问映射到定时器通道 0、串口和中断控制器寄存器；PIC 的 `INT`、向量与核心应答直接相连，PIT 与 UART 中断线接入 PIC。复位、取指、数据访问与中断链路共用同一套顶层时钟，测试台可通过顶层引脚收发串口数据并预装内存。

上述仿真 SoC 不包含 DDR 控制器、块设备、显示设备或外部总线桥，没有上板实现。

## 怎么实现的

### 顺序流水线与多周期执行

核心默认开启 `PIPELINE`。在未启用分页且操作安全时，前端利用已取回的 16 字节指令行提前译码下一条指令。后端锁存当前指令的控制信息，顺序执行和提交。前端只保存指令字节与位置，操作数在执行时读取。发生控制转移、异常或中断时，未采用的提前译码会被丢弃。需要换行时，前端等待指令边界再通过 MMU 取数。写内存、端口访问和系统状态切换仍按多周期状态机顺序处理。

### 取指与译码

核心经 16 字节对齐的指令内存接口取指，总线一次只允许一个未完成请求。返回的 128 位数据进入行缓冲，字节按当前 `CS.base + EIP` 逐字节送给译码器，可跨行拼装最长 15 字节指令。译码器也是状态机，依次收集前缀、操作码、第二操作码、ModRM/SIB、位移和立即数，产生统一控制包，标出操作宽度、寻址方式、寄存器号、条件码以及重复/锁定前缀。取指返回错误只在译码真正取用坏行时报告机器检查。

### 运算、寄存器与提交

寄存器堆包含 16 个 32 位表项：8 个架构通用寄存器、7 个核内临时寄存器与一个空索引。位运算与算术由组合 ALU 完成并产生 CF/PF/AF/ZF/SF/OF。乘除由独立组合单元实现，支持 8/16/32 位有符号与无符号运算、64 位中间结果、溢出判断及除零/商溢出检测。复杂指令在核心内分多个微步骤执行，中间值放临时寄存器或专用锁存器。普通指令在检查源操作数、权限与结果后提交架构状态并输出退休轨迹；已知的近似提交边界在异常语义文档单独列出。

### 内存、分段与地址转换

指令内存使用 128 位行接口，数据内存使用独立 32 位接口，支持 8/16/32 位读写和字节写使能。非对齐数据访问拆成若干对齐字节访问，再按字节通道拼装或写出。保护模式下，段加载把 GDT 描述符中的基址、限长和属性写入隐藏缓存；访问先算偏移与线性地址，再检查段存在位、类型、DPL/RPL/CPL、读写权限与限长。栈类指令和异常帧采用独立状态与地址递进，进入不同特权级时从当前 TSS 读取目标内核栈，异常返回时恢复用户栈与现场。

分页单元接收取指、数据装载与数据写入的线性地址。未命中 TLB 时，它通过物理访问路径读取 PDE 与 PTE，检查有效位、保留位和页级权限，组合成页帧号和有效权限；故障时输出页故障原因与故障线性地址，取指、读、写各有独立错误路径。TLB 为全相联表，每项保存虚拟页号、物理页帧号与合并后的读写/用户权限；查找与遍历互斥，遍历不嵌套翻译。核心按指令或一次成功 `REP` 迭代为提交单位，把本次尝试的候选翻译在提交边界写入 TLB，故障则丢弃候选。`INVLPG` 比较所有表项的虚拟页号做选择失效；重载 `CR3` 或切换分页相关控制位时清空整表。数据写入后清除已取指令行，后续取指重新从物理内存读取字节。

### 异常与中断交付

同步故障在核心内进入异常状态机。需要错误码的向量按规则压入错误码与返回地址，再经 IDT 门描述符装载目标代码段，同时切换栈（若特权级变化）；取门描述符失败可按本核既有派生规则升级为后续异常。异常处理入口保存被中断上下文的 `CS:EIP`、`EFLAGS`、用户栈与通用寄存器。`IRETD` 从栈恢复现场并重新检查目标段与特权级。

外部中断经顶层引脚进入 PIC，核心在指令提交边界采样请求与 `IF`。应答时核心发出单拍应答并锁存 PIC 返回的向量；若是可交付中断，则清除 `IF`、保存现场并跳入中断门。`STI` 与 `MOV SS` 通过一指令影子延后开中断窗口，避免紧跟指令在中途被拆开；中断处理程序写 EOI 后由 `IRETD` 返回被中断的指令边界。`IF=0` 时挂起请求留在 PIC 中，等待允许交付的边界。`HLT` 有两种实现模式：默认停机等待复位，或在 SoC 使能可唤醒模式后进入睡眠状态，等待下一项可交付中断。

### 外设与集成

外设模块采用同步字节从机接口：读数据组合返回，写操作与读副作用在选通有效的时钟沿发生，每次被选通恰好执行一次。UART 用整数分频计数器产生 16 倍过采样节拍，接收器在起始位中点采样，收发各带 FIFO。PIC 用请求、服务中与屏蔽寄存器实现固定优先级仲裁，应答沿更新主从状态。PIT 在每个使能节拍递减计数器，按模式产生输出波形和边沿。SoC 顶层只做地址译码、字节访问的恰好一次选通、中断连线与读数据选择，不对核心做外设相关改动。

## 源码结构

| 路径 | 内容 |
|---|---|
| `rtl/xianli32_pkg.sv` | 共享类型、常量、异常号、总线与轨迹结构 |
| `rtl/xianli32_dec_pkg.sv` | 译码器到核心的控制包与操作枚举 |
| `rtl/xianli32_decoder.sv` | 字节串行变长指令译码器 |
| `rtl/xianli32_core.sv` | 顺序流水线与多周期执行后端 |
| `rtl/xianli32_alu.sv` | 组合整数 ALU 与标志生成 |
| `rtl/xianli32_regfile.sv` | 16 x 32 寄存器堆 |
| `rtl/xianli32_muldiv.sv` | 组合乘除单元 |
| `rtl/xianli32_mem.sv` | 数据访存对齐与字节通道拼接单元 |
| `rtl/xianli32_uart16550.sv` | 16550 兼容串口 |
| `rtl/xianli32_pic8259.sv` | 级联 8259A 兼容中断控制器 |
| `rtl/xianli32_pit8254.sv` | 三通道 8254 兼容定时器 |
| `rtl/xianli32_bringup_ram.sv` | 参数化片上引导内存 |
| `rtl/xianli32_boot_rom.sv` | 高地址窗口引导 ROM |
| `rtl/xianli32_soc.sv` | 核心、内存与外设的 SoC 集成 |
| `rtl/xianli32_mmu.sv` | 分页检查与两级页表遍历 |
| `rtl/xianli32_tlb.sv` | 快照式翻译缓存与失效逻辑 |
| [fpga/common/](fpga/common/README.md) | 可移植精简核平台入口、ROM 与字存储接口、仿真和跨器件族逻辑映射说明 |
| `fpga/rtl/` | 板级精简执行引擎、迭代乘除单元和 32 位 SDR SDRAM 控制器 |
| `fpga/tang_nano_20k/` | 板级顶层、引脚和时钟约束、NASM 启动程序 |
| `sim/` | 自检 SystemVerilog 测试台与汇编测例，覆盖模块、核心、流水线、保护模式、中断与 SoC |
| `scripts/` | Verilator 编译运行脚本，含单项测试、静态检查、流水线对照与并行回归 |
| `verification/` | 独立参考模型、差分探针与验证记录 |
| `docs/` | 架构、微架构、异常语义与验证文档 |

RTL 使用可综合的 SystemVerilog 子集编写，仿真使用 Verilator 与 MSYS2 UCRT64 工具链。

## 仿真与回归

在 Windows 的 PowerShell 7 中，从仓库根目录运行以下命令。

```powershell
pwsh -NoProfile -File scripts/run_regression.ps1 -Jobs 4
pwsh -NoProfile -File scripts/run_pipeline_test.ps1
pwsh -NoProfile -File scripts/test_regression.ps1

# 单项测试，例如最小取指烟测或完整 SoC 烟测
pwsh -NoProfile -File scripts/run_smoke.ps1
pwsh -NoProfile -File scripts/run_soc_smoke.ps1
```

回归入口按名称发现测试，每个脚本在独立的 PowerShell 进程中运行，日志保存在 `build/regress_*.log`，按发现顺序汇总。使用 `-Jobs 1` 可顺序运行，`-NamePattern` 可筛选脚本。

</details>

## License

[CERN Open Hardware Licence Version 2, Strongly Reciprocal](LICENSE) · CERN-OHL-S-2.0
