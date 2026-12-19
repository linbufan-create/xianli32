# D1 契约: 真实 C 裸机冒烟 (第一版可演示的最小可验收切片)

状态: 2026-12-19 设计负责人提出并完成隔离实现; **root 已阶段验收为 D1 真实 C 裸机烟测功能切片(仅限下述范围), 不签完整 ISA/ABI/boot ROM/冷启动/UART 严格恒定周期实时保证/Linux/FPGA**. 基线为已阶段验收的只读快照 `snapshots/xianli32_s4a5_callret_4a977ced3acb`, RTL 聚合 SHA256 `4a977ced3acb9018e08d462e26570717ff8d9dd1038eea10f927bd525a9fca9c`. 最终实现与实跑证据由云端隔离线完成在 `build/c190_demo_c_smoke_cloud/`, 报告见该目录 `D1_C_DEMO_REPORT.md`; 原文第 1 节的旧路径名 `build/c190_demo_c_smoke/` 仅指最初规划, 本地线只留工具链调研草稿, 不是交付证据. 官方独立验证与阶段验收见 [verification.md](verification.md) v3.16 第 0.13o 节(D1)、第 0.13p 节(UART 独立时序审查)及 [verification/README.md](../verification/README.md).

## 0. 验收结果与已记录边界

- 官方验证侧独立重编、独立手写模型、自写只认顶层引脚的探针: `SUMMARY d1_independent pass=123 fail=0 total=123`; root 复核后接受为功能阶段通过. 隔离 RTL 16 文件与已签 S4a5 逐字节相同, D1 不改 RTL; 证据不计设计自报日志为独立证据, 历史全量不改写.
- 冻结真实 C 产物 `build/c190_demo_c_smoke_cloud/build/demo.bin` SHA256 `ac405a9cb1ed907600441d82ef83da1ce38849bde0735850e99185ff5f9439c5`, 真实 Zig 0.17.1 / Clang 22.1.8 编译, 平坦 ring0、IF=0、预载豁免仿真加载. 两次运行都从顶层 UART TX 引脚解回完整 413 字节/23 行, 末行 `XIANLI32 C DEMO PASS`, `CHECKSUM=095C788E`; 独立改输入一字节的 mutant 得 `CHECKSUM=FF364494` 且仅预期四行变化. 不勾选完整 v0.1 boot gate, 不证明从片外/ROM 冷启动、通用 C/完整 ABI、用户态/分页/RTOS/Linux/FPGA.
- **UART 启动相位已知近似(v3.16 精确边界, 不是 D1 功能失败)**: `xianli32_uart16550.sv` 的 baud tick 分频器复位后自由运行, TX 从空闲启动时未锁相到 tick, `TX_ACTIVE` 数满 16 个 tick 发第一数据位. 官方独立时序审查(报告见 [REPORT.md](../verification/prep/d1_c_smoke/official_candidate/independent_probe/uart_timing_audit/REPORT.md))对隔离单元实测 6760 条 0 异常; 范围限 8N1、本组 DLL/DLM 配置、FIFO 预填两字节连续发送. 令有效位格 `T=16D` clocks(`D=0` 时有效 `D=65536`): 第一帧 start 低宽 `w0=T-r`, 基础 clocks 的相位 `r` 实测覆盖 `0..D-1`(D=1..96 每相位穷尽, 大分频加测端点), 相对 `T` 最坏缩短 `D-1` clocks, 少于 `1/16` 位宽; D=12 首帧 start 为 `181..192`, 最坏短 11 clocks; D=65535 为 `983026..1048560`, D=0 有效 65536 为 `983041..1048576`. **两帧内 16 个数据位宽均精确等于 `T`**, 不是“每个位都按整 16*div 从 start 起算”; 第一帧 stop 高到第二帧 start 为 `T+1`; 第二帧 start 低宽在 `D>=2` 为 `T-1`、`D=1` 为 `T`; 首 start 到第二 start 为 `10T-r+1`(D>=2 为 `159D+2..160D+1`). 以上只观察两帧, 不外推第三帧、所有 FIFO/轮询字节或每字节恒 1920. 理想同频名义中心参考模型逐位全部 PASS, 第一帧最坏最近翻转裕量 `7D+1` clocks(D=12 为 85/192=44.27%, 大 D 趋 43.75%), 第二帧 `8D-1` clocks(D>=2); 因此理想中心采样不误码, 但接收裕量收窄是真实位格风险, 不能宣称严格满 16D 起始位或任意对端/频偏/噪声/板级无误. **D1 固定流量原始观察保留**: div=12 时 baseline 两遍各 412 个字节起始间隔均 1920 clocks; mutant 两遍首间隔 1912(短 8)、其后各 411 个为 1920, 所有帧/数据正确且重跑确定; 该 1920/1912 仅是这一流量/相位切片, 不可外推为所有连续字节恒定. 根因是共享自由运行 tick 与 TX 启动未对齐, 不是 C 产物或校验错误; root 接受不做严格恒定 bit/byte 周期实时保证, 冻结 RTL 不为此改动. 若未来另开隔离时序修复候选, 须保留 RX 共享节拍约束并重跑 UART/SoC/全回归, 不直接从本文件推定已修复.

## 1. 隔离与产物

- 所有开发只在全新隔离目录的副本内进行; 最终落点为 `build/c190_demo_c_smoke_cloud/`(原规划名 `build/c190_demo_c_smoke/`). 主树 `rtl/`、`docs/`、`verification/`、所有 `snapshots/` 只读不动; 正式文档同步仅记录已阶段验收结果, 不改 RTL/验证资产/冻结包. 若发现 RTL 缺陷或缺少指令, 不在本切片偷改 RTL: 归档源码、镜像、反汇编、trace 与根因, 另开修复候选并重新验收.
- 交付 guest C 源、启动/链接所需的最少汇编(stub 只做入口、栈和必要的平台适配, 不做被测算法)、构建脚本、模拟运行脚本、实际编译产物(ELF/扁平二进制及符号/反汇编)、原始构建与仿真日志、`build/c190_demo_c_smoke_cloud/D1_C_DEMO_REPORT.md`.
- 报告实际使用的编译器和版本、完整编译/链接/转换命令、C 源与镜像/ELF SHA256、反汇编片段、RTL 哈希(证明等于基线)、运行周期数与输出原文.

## 2. 软件范围

- 真实由 C 编译器编译为 32 位 x86 保护模式平坦二进制. 仅用 freestanding 整数运算, 不链接 libc; 不生成 x87/MMX/SSE/SSE2 指令. 可使用现有工具链候选 `C:\Users\linbufan\AppData\Local\Programs\zig\zig-x86_64-windows-0.17.1\zig.exe cc` (或本机 MSYS2 clang/gcc), 由实现者实测选择并如实记录; 推荐保守 `i386` 整数基线, 关闭 PIC/PIE、red-zone、stack protector, 明确 freestanding/nostdlib 与链接入口.
- 算法必须实际在 C 中完成并由编译器产生代码, 不能以手写机器码或预计算常量返回冒充. 建议至少包含: 递归或迭代 Fibonacci 并校验; 简单素数筛选/数组排序与校验和; 有符号/无符号乘、除、取余各一; switch 与函数指针间接调用; struct/数组内存读写. 具体数值期望由独立宿主机 C/Python 参考计算给出, 不要从 RTL 结果倒推.
- 输出必须能证明结果正确: 经 16550 UART(例如 COM1 轮询发送)在顶层 TX 引脚解回完整 ASCII 行, 最终含固定 `XIANLI32 C DEMO PASS` 与十六进制校验值; 若将仿真控制台 stdout 作为补充可, 但不能只做寄存器/内部信号检查.

## 3. 平台与运行边界

- 允许在隔离副本复用现有仿真 harness 的内存预载口/调试口把编译产物装入 bring-up RAM; 这是**显式豁免的仿真加载捷径**, 预载本身不是 ROM/外部加载/冷启动能力, D1 不勾选 v0.1 boot gate, 不写从片外介质启动. 若日志写"复位"须区分先预载保持复位再释放; 只核对释放后首取指来自声明的入口/复位向量, 不把 boot ROM 记为已验. 第一片不要求改 boot ROM 或做冷启动介质. 必须由真实 `xianli32_soc`/`xianli32_core` RTL 取指执行并实际访问内存与 UART 外设; 不得用宿主机解释 C、纯软件模拟 CPU 结果或修改 RTL 来迎合编译器.
- 第一片以 ring0 平坦保护模式或现有测试等价入口为准, 不要求多任务/中断; 与 S4a5 已验特权/中断无关的普通指令路径可复用此前独立证据. 若需要引导 stub, 可复用现成 `xianli32_boot_rom`/脚本, 或由最小引导 stub 设置保护模式后跳 C 入口; 报告中写明实际起点与是否有预载. D1 只覆盖编译器实际发出的调用/返回/帧约定, 不外推完整 SysV ABI.
- **启动与数据归属写死**: 扁平镜像须由启动桩显式设置 ESP、零 BSS、初始化已初始化数据再进 C; 若 harness 按 ELF 段预载 `.data/.bss`, 明确它是仿真加载器服务而非真实启动代码已验证. 记录栈顶、GDT/保护模式入口、段选择子、链接基址/入口, 使他人可从清单复原. 若手写入口/stub 只允许平台适配, 不可包含被测算法.
- **工具链与隐式 helper 冻结**: 报告注明具体交叉编译器/链接器/汇编器/objcopy/objdump 版本、目标三元组、完整 flags、linker script、全部启动源. 推荐 `-m32 -march=i386 -ffreestanding -fno-pic -fno-pie -fno-stack-protector -mno-80387 -mno-sse -nostdlib -static`, 同时禁 builtins/自动 `memcpy/memset`/`__udivdi3` 等隐式运行时调用(或显式列出允许的 helper 并证明来源与正确性; 第一片更简单: 不使用会产生这些 helper 的 64 位运算或结构体整块拷贝). freestanding 不等于自动无隐式调用; 核对 nm/objdump 无未解析符号、无运行时重定位、无 x87/SIMD/未支持扩展; 不把 libc/libgcc/ELF 加载器算进小程序.
- 至少重复运行两次得到相同输出; UART 验收精确定义: 记录实际格式/分频/时钟假设, 只从真实顶层 `uart_txd_o` 等引脚解帧, 记录原始字节流与每个字节时间. 允许的 reset 前噪声/前导空字节(若有)必须明确列举, 建议默认首个有效字节就是声明输出; 固定输出原文(含换行约定如 `\r\n`), 不得只搜到 PASS 子串就过; 最后一个声明字节后设静默窗口, 期间再有额外 TX 即 FAIL; 同时检查帧/覆盖错误=0. 任何 CPU 异常、非预期 IRQ、未映射/越界访问、TX 超时均 FAIL 并保留原始证据, 不可跳过字符或忽略尾部垃圾.

## 4. 验收清单(独立验证口径; 下方历史原文保留, 实际结果见第 0 节)

1. 从干净副本按文档命令可重建 C 镜像(仅使用工作副本中源文件与已记录工具链), 镜像/反汇编确实含编译器生成的被测整数逻辑, 非空壳; 验证侧独立重编译比对 `.text`(若绝对路径/时间造成差异须逐字节核对最终冻结 bin 并解释), 用 retired PC 覆盖证明实际执行了 C 计算/输出函数, 不能仅凭字符串或设计自报.
2. RTL 实跑输出各中间校验值与独立参考一致, 最终固定 PASS 串; 期望值须由算法/冻结输入数据独立手算或宿主机参考算出并硬编码到检查器, 不调用 DUT 或复用设计自报结果; 确认校验值不是编译期常量折叠或硬编码答案, 至少做一次修改一个输入字节的宿主反例证明输出/期望随输入变化. RTL PASS 只对应冻结的数据/向量. 顶层 UART TX 引脚解码为权威证据, 记录字节流与周期/时间, 原始 trace/日志保留.
3. 编译器未生成未支持编码时 PASS; 若遇到合法编译器编码而本核失败, 结论为发现缺口而非通过, 并提交最小反汇编/指令根因.
4. 不夸大: D1 PASS 只证明该 C 小程序的 RTL 裸机运行, 不证明完整 i386/C 标准库/RTOS/Linux/FPGA.
