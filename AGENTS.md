# AGENTS.md

星璃核 Xianli-32 给编码、设计、验证代理的工程规则。先读本文件，再读目标目录的代码、当前任务契约和 `docs/verification.md` 的最新结论。`README.md` 只讲已经做成什么、怎么实现，进度、临时哈希和验收流水账留在 `docs/` 与快照日志里。

本文件只收稳定、非显而易见、重复踩到且能指导行动的规则。当前做到哪一片、哪个候选刚验收，以验证总账为准，不写进这里。

## 1. 工程定位与硬约束

- 仓库在本机 `C:\Tools\x86_cpu_from_scratch`，公开地址 `https://github.com/linbufan-create/xianli32`，主分支 `main`，许可证 CERN-OHL-S-2.0。动手前看 `git status --short`，不覆盖他人的未提交改动。
- 目标是从零做可综合的 32 位 IA-32 兼容软核与 SoC，最终启动真实 32 位 Linux。现有功能基线不是完整 i386，也没有运行过 Linux 或上过 FPGA；对外结论必须保持这个边界。
- 用户定下的执行模型是**串行、多周期、硬连线状态机**，一次只执行并提交一条指令。先把功能做对做全，再谈流水线、面积或频率；不擅自改写已验收单元。
- 核心不依赖厂商处理器 IP，不用 `initial`、延时或仿真原语凑功能。板级内存硬核等属于未来板级顶层，本轮不碰。
- 不改 `C:\Tools\z86_pc_minimal` 或其他项目。工具、库、长期文件放安全目录，通常是 `C:\Tools\`，Downloads 不算安装位置。不手写复杂二进制解析器，优先用现成工具或库。
- RTL、测试台、脚本及其注释和字符串一律 ASCII：英文标识符、ASCII 标点，不放全角标点或 emoji。中文标点只用于中文 Markdown 和给用户的说明。
- 事实必须能追到文件、实际运行或明确标注的推理；设计自测不是独立验收，推测不是实测。

## 2. 先认识代码结构和真实写法

### 2.1 代码地图

| 路径 | 职责 |
|---|---|
| `rtl/xianli32_pkg.sv` | 共享常量、异常号、操作宽度、ALU 枚举、总线请求/响应、退休与异常轨迹结构。字段是核与验证的接口契约，不随意改编码或顺序。预留的 uop 结构不代表核心使用独立微码引擎。 |
| `rtl/xianli32_dec_pkg.sv`、`rtl/xianli32_decoder.sv` | 字节串行变长译码器，最长 15 字节；收集传统前缀、操作码、ModRM/SIB、位移、立即数，输出统一译码包。 |
| `rtl/xianli32_core.sv` | 多周期硬连线处理器核心：取指、译码、执行、访存、保护模式、异常和中断交付。大改动先读对应状态、相关契约与回归，不凭一条赋值猜全局。 |
| `rtl/xianli32_regfile.sv` | 8 个架构 GPR、7 个临时寄存器 `T0`-`T6`、空索引 15；三读一写，小数组复位清零。 |
| `rtl/xianli32_alu.sv` | 组合整数 ALU，支持 8/16/32 位结果和 CF/PF/AF/ZF/SF/OF。窄于 32 位的结果内部高位清 0，写回路径再合并架构寄存器高位。 |
| `rtl/xianli32_muldiv.sv` | 纯组合乘除单元，64 位中间结果，有符号/无符号与溢出检测。面积和长路径是已知取舍，不是意外。 |
| `rtl/xianli32_mem.sv` | 数据访存对齐与字节通道拼接，非对齐访问拆成对齐总线访问。 |
| `rtl/xianli32_uart16550.sv` | 自研 16550 兼容串口子集：固定 8N1、整数分频、收发 FIFO、回环、错误和中断。 |
| `rtl/xianli32_pic8259.sv` | 单模块主从两片 8259A 兼容控制器：ICW/OCW、IRR/ISR、固定优先级、EOI、级联 IR2、特殊全嵌套。 |
| `rtl/xianli32_pit8254.sv` | 三通道 16 位减计数定时器：模式 0/2/3/4、二进制计数、门控、锁存和分两次读写。 |
| `rtl/xianli32_bringup_ram.sv` | 参数化多存储体片上引导内存，默认 256 KiB；取指返回 16 字节对齐行，数据口 32 位访问，测试台可预载。 |
| `rtl/xianli32_boot_rom.sv` | 顶部 64 KiB 窗口启动 ROM，真实冷启动的 16 位实模式标记程序，初始化串口发问候串。 |
| `rtl/xianli32_soc.sv` | 核心、片上内存、可选 ROM、PIC/PIT/UART 的集成、地址译码、单次选通和中断连线。 |

核心只用片上同步握手，没有 AXI/AHB 桥。写新指令前先明确它用哪些已有状态、要不要新微步骤、哪些中间值必须先放临时寄存器。内部深度实现看 `docs/architecture.md`、`docs/microarchitecture.md` 顶部，不把历史蓝图当现状。

### 2.2 不能猜的核边界契约

- **指令内存**：请求 `valid` 保持到 `ready`，地址 16 字节对齐，一次只有一个未完成请求。响应可在同拍或以后返回，128 位行按小端字节序，首字节在 `[7:0]`。`err` 只标记坏行；只有控制流真正取到坏行里的指令才报机器检查异常，`saved_eip` 指向该指令起点。
- **数据内存**：请求为自然对齐单元；`size` 0/1/2 表示 1/2/4 字节；`be` 是对齐字内字节使能；`wdata` 右对齐。响应 `rdata` 右对齐、零扩展。总线错误报机器检查，faulting 指令不得有新的架构提交，已完成的 REP 迭代除外。
- **端口 I/O**：16 位端口地址，`valid` 保持到 `ready`，从机用 `done` 脉冲响应，读数据右对齐。外设是共用字节从机节奏：读组合返回；写和读副作用只在被选通时钟沿发生一次；SoC 要把更小访问扩成恰好一次选通。
- **中断**：`irq_i` 为可屏蔽请求，`int_vec_valid_i`/`int_vec_i` 给向量，`int_ack_o` 在请求被接受后单周期确认。影子与交付边界由专用状态控制，不靠测试台晚发一点掩盖竞争。
- **可观测性**：正常退休走 `xianli32_trace_t`，异常或外部中断接受走 `xianli32_exc_trace_t`，二者有效互斥。调试读口只读。`TRACE_LEVEL` 0/1/2 是关闭、精简、完整仿真快照，不是可随意改变语义的开关。

### 2.3 真实代码样式

状态用具名枚举，禁止散落魔法状态号：

```systemverilog
typedef enum logic [3:0] {
  S_FETCH    = 4'd0,
  S_EXEC     = 4'd1,
  S_MEM_RD   = 4'd2,
  S_MEM_WR   = 4'd3,
  S_TRACE    = 4'd4,
  S_HALT     = 4'd5,
  S_EXC      = 4'd6,
  S_EXC_HALT = 4'd7,
  S_IO       = 4'd8,
  S_DESC     = 4'd9,
  S_INTR     = 4'd10,
  S_SYS      = 4'd11
} state_e;
state_e state_q;
```

时序逻辑：异步低有效复位、非阻塞赋值，只复位控制状态和小数组：

```systemverilog
always_ff @(posedge clk_i or negedge rst_ni) begin
  if (!rst_ni) begin
    for (int i = 0; i < REG_COUNT; i++) begin
      regs_q[i] <= 32'd0;
    end
  end else if (we_i && (waddr_i != REG_NONE)) begin
    regs_q[waddr_i] <= wdata_i;
  end
end
```

组合逻辑先给默认值再进 `case`，只用阻塞赋值，避免锁存器：

```systemverilog
always_comb begin
  res  = 32'd0;
  f_cf = 1'b0;
  f_af = 1'b0;
  f_of = 1'b0;
  case (op_i)
    ALU_ADD, ALU_ADC: begin
      res  = add_wide[31:0] & mask;
      f_cf = (width_i == WIDTH_8)  ? add_wide[8]  :
             (width_i == WIDTH_16) ? add_wide[16] : add_wide[32];
    end
    default: begin
    end
  endcase
end
```

以上是真实风格摘录，不是完整实现；各位宽进位和标志以 `rtl/xianli32_alu.sv` 为准，不照示例简化。

## 3. RTL 代码规范

### 3.1 格式与命名

- 每个 RTL 文件顶部用 `//` ASCII 注释写文件用途、重要边界和已知限制；现有注释以简洁英文为主，新增沿用。
- 两空格缩进，不用制表符，一行一个语句；端口表可纵向对齐，行宽尽量约 100 列。不做无意义的大段对齐 diff。
- 一个文件一个主模块，模块名和文件名一致，统一 `xianli32_` 前缀；叶子用 `endmodule : xianli32_xxx`。测试台用 `tb_xianli32_` 前缀，不是可综合 RTL。
- 时钟 `clk_i`，异步低有效复位 `rst_ni`；输入 `_i`、输出 `_o`，低有效加 `n`；时序保存值 `_q`，组合临时量 `_c`，次态需要时 `_d`/`_n`。不混用同名信号。
- 共享枚举 `xianli32_*_e`、共享打包结构 `xianli32_*_t`；文件内状态可用 `state_e`、`tx_state_t`。常量全大写下划线，如 `EXC_GP`、`ALU_ADD`、`WIDTH_32`、`S_FETCH`、`TRACE_FULL`、`REG_EAX`；不新增泛化短全局名。
- 显式位宽：`logic [31:0]`、`logic [3:0]`、`logic [N-1:0]`；字面量写全，如 `32'hFFFF_0000`、`8'h03`、`4'd15`、`1'b0`，十六进制按四位分组。参数用 `int unsigned`、`int` 或明确位宽，不让裸数字进硬件表达式。

### 3.2 可综合与时序纪律

- RTL 用 `logic`、`always_ff`、`always_comb`、`assign`，不用旧式 `reg`/`wire`。RTL 不放 `initial`、`#delay`、`$display`、`$finish`，不写 `timescale`；这些只属于测试台。
- 统一单时钟 `posedge clk_i` 和异步低有效复位 `negedge rst_ni`。复位分支放最前，用 `<=` 给确定值。小状态数组用 `for` 清零；大 RAM/FIFO 数据阵列可单独用无复位 `always_ff @(posedge clk_i)`，但必须由复位后的控制状态保证未写好前不会当有效数据使用。不顺手把其余状态搬出复位块。
- `always_comb` 开头给所有输出和局部变量默认值，每个 `if`/`case` 有完整或 `default` 路径，块内只用 `=`。`always_ff` 只更新状态，只用 `<=`。同一变量只能在一个 always 块赋值，组合块不赋 `_q`。
- 显式保存 `state_q`，下一动作在完整 `case` 决定；复杂组合可拆命名块，如核心的 `shift_unit`、`imul_unit`。优先复用 `xianli32_pkg` 的枚举和辅助函数，不复制等价定义。
- 先算后提交：结果、标志、栈/内存写请求和异常判断先落组合信号或临时寄存器，确认不故障再写架构状态。异常的精确边界和提交点是契约，不是实现细节。新增硬件不得只在注释里声明不变量，能断言就断言。
- 独立模块沿用 UART/PIC/PIT/BOOT_ROM 的 `` `ifndef XIANLI32_<FILE>_SV `` 守卫；现有风格不完全整齐，不为了“统一”重写已验证文件。只按团队约定加必要的 Verilator 局部抑制，并配对 `lint_off`/`lint_on`，不全局压制警告。

### 3.3 x86 语义与接口

- 位宽不等于寄存器宽度：8/16 位运算先按操作数宽度解释，内部高位清 0，写回时按架构规则保留目的寄存器高位；符号扩展、零扩展显式写。标志只按指令定义更新，例如 INC/DEC 保留 CF、逻辑运算不影响 AF，不凭直觉。
- 栈、异常帧、返回地址和 EFLAGS 槽按对应模式的契约处理；常量、掩码、复位值引用共享定义，不重抄魔数。
- 改 `xianli32_pkg`/`xianli32_dec_pkg` 的结构字段、枚举编码、握手或轨迹语义属于跨模块接口改动，必须同步所有驱动、采样、测试台和文档；没被要求就不要改。
- 普通提交路径不混入调试用长延迟或不可综合存储。新特性在隔离构建目录和明确候选里实现，不直接改已冻结快照或已验证基线。代码审查优先看正确性和清晰度；注释解释“为什么”，不复述代码或写改动史。

## 4. 测试台、脚本与运行命令

- 测试文件 `sim/tb_xianli32_<topic>.sv`，模块同名，`import xianli32_pkg::*;`；文件头写用途、期望来源、运行脚本和通过标志。测试台可用 `initial`、`#` 延时、`$display`，通常时钟每 5 时间单位翻转，刺激在负边沿或边沿后给，避开竞争。
- 自检用 `task automatic check_*`、`function automatic` 和统一 `errors`；用 `!==`/`===` 抓 X/Z，失败打印 `FAIL ...` 和实际/期望，成功逐项 `ok ...`。仅在 `errors == 0` 时打印唯一稳态标志，如 `SMOKE PASS`，失败必须非零退出。期望从手册、手算或验证侧独立模型来，不抄 DUT 输出当黄金。
- 每个场景一个 `scripts/run_<name>.ps1`，ASCII 英文注释。模板：`$ErrorActionPreference = 'Stop'`，`$root = Split-Path -Parent $PSScriptRoot`，临时目录只放 `build\obj_*`，检查 `$LASTEXITCODE` 和可执行文件存在，成败都明确退出码。参考 `scripts/run_smoke.ps1`。
- 在仓库根运行单项或全套：

  ```powershell
  pwsh -NoProfile -File scripts/run_smoke.ps1
  pwsh -NoProfile -File scripts/run_regression.ps1
  ```

- Verilator 沿用现有工具链：`C:\msys64\ucrt64\bin\verilator_bin.exe`，设 `VERILATOR_ROOT` 和 PATH；`--binary --timing -j 0 -Wall -Wno-DECLFILENAME -Wno-UNUSEDPARAM`；MSYS2 g++ 16.2 旧 ABI 需同时传 `-CFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0'` 和 `-LDFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0'`。新增源文件登记进对应 runner 和 `scripts/lint.ps1`。
- `scripts/run_regression.ps1` 自动发现排序后的 `run_*.ps1`，每项单独起 `pwsh` 防提前 `exit` 吞掉后续，要求退出码 0 且日志含 `PASS`/`LINT PASS`。不改判定逻辑来让失败项变绿；部分运行在开发时可接受，汇报时写清覆盖范围。
- PowerShell 命令保持可读、分步；带变量、通配删除或复杂管道的长单行容易触发工具守卫，拆成简单命令并核对绝对路径。Git push 遇 HTTP2 超时用 `git -c http.version=HTTP/1.1 push origin main` 重试，并核对远端 SHA。

## 5. 证据、快照与协作

- 证据分层：root 排期、快速复现、审证据并最终宣布阶段接受；实现方在隔离目录写 RTL、自测、冻结清单和哈希；官方验证负责人重算哈希、隔离重编、自写独立 guest/测试台/检查器并分阶段出结论；只读审查代理只找问题，不改 RTL。设计自测、root 复现、官方独立验证、root 接受不能互相冒充，设计自测不是独立验收。
- 冻结包只读不改，修复开新候选、新哈希、新日志。仓库公开的 `rtl/` 已由 root 从干净发布候选逐字节提升，当前与 D2c 干净候选及 S4a5 权威快照同字节；是否再演进或合入新候选仍由 root 按证据决定，子代理不自行推进。`build/`、`snapshots/`、`verification/build/`、`verification/prep/` 被忽略，不入库；`verification/results/` 和 manifest 只追加不改写。废弃候选只留负控，不删除或覆盖。
- 零半提交必须在异常处理入口直接读 ESP、CS、EFLAGS、错误码、返回地址和 GPR。只看重试成功后 ESP 回到原值，会漏掉“入口写错、返回时凑巧修回”的缺陷。故障注入要证明打中的是目标控制位或访问，负控撤掉条件后应恢复。
- 区分严格内部命中、边界命中、未命中和预期异常；测试条数不等于覆盖。改地址、自修改代码或改宏后重新核对反汇编字节、跳转目标和 PIT 周期相位，不把没命中的用例算通过。
- 参考模型、检查器、测试台也会错。先修手算、黄金或台架自身错误再重跑，并单独记教训；不为过测放宽断言。组合乘除面积/时序风险、CMPXCHG8B 多写近似、受控存储的系统寄存器、HLT/STI 阴影近似等必须写在契约和审计文档，不藏近似，不把旧失败日志润色成成功。

## 6. 文档、规则维护与提交

- `README.md` 只讲已实现功能和实现方法，不放阶段进度、提交哈希、验收分数、测试流水或待办；改功能才同步实现描述，纯文档提交不碰 RTL。
- `docs/architecture.md`、`microarchitecture.md` 顶部是当前实现，下方含历史蓝图与远期优化；`milestones.md`、`isa_gap_audit.md`、`exception_semantics_deviations.md` 看口径与已知边界；`docs/verification.md` 是验证总账，`batch4*.md`/`s4a*.md` 是增量契约与结果，新结果优先于旧计划。状态写在这些文档或任务日志，不写回本文件。
- 新增本文件规则要同时满足：非显而易见、重复遇到、足够具体能指导动作。只出现一次的观察先留在任务记录，等验证后再提炼；架构细节能靠读代码和专门文档获得，这里只留给代理的“避坑规则”，不堆会过期的现状地图。
- 提交前跑 `git diff --check`，只暂存预期文件；提交信息简短说明目的，如 `Rewrite README for implementation overview`。推送后核对远端 SHA 与原始网页，临时构建或日志不入公开仓库。对用户用平实中文汇报，路径、命令、报错原样，不夸大结论。
