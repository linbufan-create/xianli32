# 星璃核精简版的可移植平台层

[平台顶层](xianli32_platform.sv) 提供独立于板卡引脚的集成入口。它使用现有精简核的外部 RAM 与统一取指配置。原有 Tang Nano 20K 工程继续直接使用自己的系统顶层、ROM 和 SDRAM 控制器。两个入口互不替换。

## 模块和板级责任

```text
BSP                            xianli32_platform
clock / reset ---------------> reset synchronizer ---> platform_rst_no
64 KiB ROM <-----------------> xianli32_compact
                                |-- xianli32_decoder
                                |-- xianli32_regfile
                                |-- xianli32_alu
                                |-- xianli32_muldiv_iter
UART RX / TX <---------------> xianli32_uart16550 <--> port decode
status pin <------------------ logical status <------- OUT 0x80
word memory <----------------> xianli32_word_bridge <-> compact byte port
```

[综合清单](platform.f) 按依赖顺序列出两个包和八个模块，不包含 Tang 顶层、ROM 固件、管脚、SDRAM 控制器或厂商原语。板级工程负责产生稳定时钟、复位、引脚极性和电气标准，提供 ROM 与能访问完整 8 MiB 的存储后端。需要跨时钟传输时，由板级工程实现握手或异步 FIFO。在得到目标板的时序、复位和管脚证据之前，不把这个顶层直接连接到实体引脚。

## 接口契约

所有同步握手在同一个 `clk_i` 上升沿采样。ROM 和内存分别最多一笔在途请求。请求端在等待接受时保持有效及载荷不变。接受条件为 valid 与 ready 同时为 1。响应没有反压，允许接受当拍或之后一次返回，禁止无请求响应。持续不响应会使 CPU 停等。

| 接口 | 行为 |
| --- | --- |
| 复位 | 上电必须主动拉低 `rst_ni`，异步置位复位状态，解除后两个时钟沿才拉高 `platform_rst_no`。两个后端须使用同一复位并丢弃在途响应。复位不回滚已接受的写入。 |
| ROM | `rom_line_o` 是复位窗口 0xFFFF0000 内的 12 位行号。每行 16 字节，低地址在低位。只在响应有效时解释 `rom_rsp_err_i`。首个复位向量位于行 0xFFF。 |
| RAM | `mem_word_addr_o` 是 21 位字索引，物理字节地址右移两位。掩码 0000 为读。写入只启用目标字节的一个掩码位，数据在四条通道复制。读响应返回完整 32 位小端字。写也必须返回一次完成响应。 |
| 串口 | 使用已有 16550 的 RX 同步级，COM1 位于 0x3F8 至 0x3FF，未接中断。固件选择整数分频。当前兼容测试使用每位 48 拍，在 27 MHz 下为 562500 波特。改变频率要同步核对固件分频和主机速率。 |
| 状态 | 字节写 0x80 时数据为 1 则置位，否则清零。逻辑高有效，板级决定 LED 极性。`halted_o` 和 `fault_o` 反映 CPU 的当前状态，访存程序返回 ROM 时不锁存。 |

例如在时钟沿 0 请求写地址 0x2003，字索引为 0x800，掩码为 1000。若沿 2 才 ready，则沿 0 至 2 保持同一请求。沿 2 接受后撤销 valid。若沿 5 返回完成，CPU 在该沿推进，最早沿 6 可接受新的一笔。响应当拍完成的后端允许连续每拍接受一笔。桥依赖精简核在完成前保持字节地址，读通道据此选择。没有缓存、成组写入、总线错误回传或超时恢复。跨字写入不保证原子性。

## 复现

仓库根目录下使用 PowerShell 7。仿真沿用 MSYS2 UCRT64 Verilator、GNU Make、NASM 及现有运行助手。综合脚本使用带内建 read_slang 的 OSS CAD Suite，支持 `-Suite` 指定安装目录，或从 PATH 获取 Yosys。

```powershell
pwsh -NoProfile -File scripts/lint.ps1
pwsh -NoProfile -File scripts/run_platform.ps1
pwsh -NoProfile -File scripts/synth_platform.ps1 -Family all
pwsh -NoProfile -File scripts/run_regression.ps1 -NamePattern 'run_tn20*.ps1' -Jobs 2
```

[测试台](../../sim/tb_xianli32_platform.sv) 在外部 ROM 中使用原版 loader.asm，通过模拟串口传入 flat32.asm。该测试固定程序长度、CRC、参数和返回地址。修改测试程序时需要独立检查反汇编与预期值。零等待模型和延迟模型均要打印 32、DONE 和 READY。测试还检查 ROM 故障、事务未完成时复位、载荷稳定、字节掩码、去重和高地址栈。

## 本次证据范围

基线 `d332047`，本地设计自测。Verilator 5.054 对两种模型分别记录 2385 次接受、2385 次响应，等待周期分别为 0 和 3347。隔离副本删除桥上 pending 对 valid 的抑制后，延迟模型在重复发起事务处按预期失败。项目 lint 和六项原有 Tang Nano 20K 回归通过。未执行全主树回归。

OSS CAD Suite 20261223，Yosys 0.72+113，使用同一清单和顶层做无 I/O 焊盘的逻辑映射。三条流程均通过 `check -assert`。日志位于脚本输出的新建目录中。

| 目标 | Yosys 路径 | 映射后 cells | 证据级别 |
| --- | --- | ---: | --- |
| Gowin GW2A | synth_gowin | 10229 | 开源工具映射 |
| AMD/Xilinx 7 系列 | synth_xilinx xc7 | 5380 | 开源工具映射 |
| Intel Cyclone V | synth_intel_alm cyclonev | 6001 | 开源工具映射 |

各库的 cell 定义不同，这些数字不能用来比较板卡利用率。映射不含外部 ROM、RAM、PLL、板级 I/O 或物理约束。工具日志含 ABC 映射提示，部分目标有库文件的词法提示。本轮没有进行厂商实现、布局布线、STA、CDC 签核或新板测试。新板验收需要独立设备型号、时钟与内存参数、约束覆盖、时序报告和真实串口记录。
