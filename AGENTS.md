# AGENTS.md

本文件是星璃核 Xianli-32 的工程手册，给后续接手的编码、设计、验证代理看。先读本文件，再读 `docs/verification.md` 最新结论和目标任务的短契约。`README.md` 只讲已经做成了什么、怎么实现，不放进度流水账；进度、代码约定、验证流程都记在这里。

## 1. 定位与硬约束

- 项目在 `C:\Tools\x86_cpu_from_scratch`；公开仓库 `https://github.com/linbufan-create/xianli32`，主分支 `main`，许可证 CERN-OHL-S-2.0。
- 目标是从零做可综合的 32 位 IA-32 兼容软核与片上系统，最终启动真实 32 位 Linux。目前是功能基线，不准写成已经运行 Linux、已经上 FPGA 或完整 i386。
- 执行模型由用户定下：**串行、多周期、硬连线状态机**，一次只执行并提交一条指令。先把功能做对做全，再谈流水线、面积或频率；不要擅自改写已验收的单元。
- 核心不依赖厂商处理器 IP，不用 `initial`、延时或仿真原语凑功能。板级内存硬核等只属于未来板级顶层，本轮不碰。
- 不修改 `C:\Tools\z86_pc_minimal` 或其他项目。工具、库和长期文件放安全目录，通常是 `C:\Tools\`，不要把 Downloads 当软件安装位置。不要手写复杂二进制解析器，优先用现成工具或库。
- RTL、测试台、脚本、它们的注释和字符串一律 ASCII：英文标识符、ASCII 标点和符号，不放全角标点或 emoji。中文标点只用于中文 Markdown 和给用户的说明。
- 事实必须能追到文件、实际运行或明确标注的推理；设计自测不是独立验收，推测不是实测。

## 2. 代码内容和关键契约

### 2.1 代码地图

| 文件 | 职责和实现要点 |
|---|---|
| `rtl/xianli32_pkg.sv` | 共享常量、异常号、操作宽度、ALU 枚举、总线请求/响应、退休与异常轨迹结构。字段是核与验证的接口契约，不随意改编码或顺序。内含预留的 uop 结构，不代表核心使用独立微码引擎。 |
| `rtl/xianli32_dec_pkg.sv`、`xianli32_decoder.sv` | 字节串行变长译码器，最长 15 字节，收集传统前缀、操作码、ModRM/SIB、位移、立即数，输出统一译码包。 |
| `rtl/xianli32_core.sv` | 处理器核心。硬连线多周期状态机、16 x 32 寄存器堆端口、段缓存、保护模式与异常/中断交付。大改动先读对应状态和契约，不要只改一条赋值就宣布完成。 |
| `rtl/xianli32_regfile.sv` | 8 个架构 GPR、7 个临时寄存器 `T0`-`T6`、空索引 15；三读一写，小数组复位清零。 |
| `rtl/xianli32_alu.sv` | 组合整数 ALU，支持 8/16/32 位结果和 CF/PF/AF/ZF/SF/OF。内部小于 32 位的结果高位清 0，写回路径再合并架构寄存器高位。 |
| `rtl/xianli32_muldiv.sv` | 纯组合乘除单元，64 位中间结果，有符号/无符号与溢出检测。面积和长路径是已知取舍，不是意外。 |
| `rtl/xianli32_mem.sv` | 数据访存对齐与字节通道拼接，非对齐访问拆成对齐总线访问。 |
| `rtl/xianli32_uart16550.sv` | 自研 16550 兼容串口子集，固定 8N1、整数分频、收发 FIFO、回环、错误和中断。 |
| `rtl/xianli32_pic8259.sv` | 一模块内主从两片 8259A 兼容中断控制器，ICW/OCW、IRR/ISR、固定优先级、EOI、级联 IR2、特殊全嵌套。 |
| `rtl/xianli32_pit8254.sv` | 三通道 16 位减计数定时器，模式 0/2/3/4、二进制计数、门控、锁存和分两次读写。 |
| `rtl/xianli32_bringup_ram.sv` | 参数化多存储体片上引导内存，默认 256 KiB；取指返回 16 字节对齐行，数据口按 32 位访问，测试台可预载。 |
| `rtl/xianli32_boot_rom.sv` | 顶部 64 KiB 窗口启动 ROM，真实冷启动的 16 位实模式引导标记程序，初始化串口发问候串。 |
| `rtl/xianli32_soc.sv` | 核心、片上内存、可选 ROM、PIC/PIT/UART 的集成、地址译码、单次选通和中断连线。 |

核心总线只用片上同步握手，没有 AXI/AHB 桥。实现新指令前先明确它用哪些已有状态、要不要新微步骤、哪些中间值必须先放临时寄存器。

### 2.2 核边界协议

- **指令内存 `xianli32_imem_req_t`/`rsp_t`**：请求 `valid` 保持到 `ready`，地址 16 字节对齐，一次只能有一个未完成请求；响应 `valid` 可在同拍或以后返回，128 位行按小端字节序、首字节在 `[7:0]`。`err` 只标记坏行，等控制流真正取到坏行里的指令才报机器检查异常，`saved_eip` 指向该指令起点。
- **数据内存 `xianli32_dmem_req_t`/`rsp_t`**：请求为自然对齐单元，`size` 0/1/2 表示 1/2/4 字节，`be` 为对齐字内的字节使能，`wdata` 右对齐；响应 `rdata` 右对齐、零扩展。总线错误报机器检查，faulting 指令不得有新的架构提交，已完成的 REP 迭代除外。
- **端口 `xianli32_io_req_t`/`rsp_t`**：16 位 x86 端口地址，`valid` 保持到 `ready`，从机用 `done` 脉冲响应，读数据右对齐。外设共用字节从机节奏：读组合返回，写操作和读副作用只在被选通的时钟沿发生一次；SoC 要把更小访问扩展成恰好一次选通。
- **中断**：`irq_i` 是可屏蔽中断请求，`int_vec_valid_i`/`int_vec_i` 给向量，`int_ack_o` 是接受后单周期确认。影子与边界精确性由专用状态控制，不能靠顶层测试台“晚点再发”掩盖竞争。
- **可观测性**：正常退休用 `xianli32_trace_t`，异常或外部中断接受用 `xianli32_exc_trace_t`，二者有效互斥；调试读口只读。`TRACE_LEVEL` 0/1/2 是关闭、精简、完整仿真快照，不是可随意改变语义的开关。

### 2.3 真实代码样式摘录

核心状态用具名枚举，禁止散落魔法状态号：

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

时序逻辑模板：异步低有效复位、非阻塞赋值、只复位控制状态和小数组：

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

组合逻辑先给默认值再进 `case`，阻塞赋值，避免锁存器：

```systemverilog
always_comb begin
  res    = 32'd0;
  f_cf   = 1'b0;
  f_af   = 1'b0;
  f_of   = 1'b0;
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

上面只是风格示例，真实 ALU 各位宽进位和标志计算在 `rtl/xianli32_alu.sv`，不要照示例简化功能。

## 3. 代码风格规范

### 3.1 格式与命名

- 每个 RTL 文件顶部用 `//` 英文 ASCII 注释写文件用途、重要边界和已知限制。现有项目注释以简洁英文为主，新增 RTL 沿用；可用中文但只能 ASCII 标点且不混 emoji。
- 两空格缩进，不用制表符，一行一个语句；端口表可纵向对齐，行宽尽量约 100 列以内。不要为了对齐产生无意义的大段空白 diff。
- 一个文件一个主模块，模块名、文件名一致，统一 `xianli32_` 前缀；叶子模块用 `endmodule : xianli32_xxx`。测试台用 `tb_xianli32_` 前缀且不是可综合 RTL。
- 端口和内部命名：时钟 `clk_i`，异步低有效复位 `rst_ni`；输入 `_i`，输出 `_o`，低有效加 `n`；时序保存值 `_q`，组合临时量可带 `_c`，次态若使用可带 `_d`/`_n`。不要同名混用。
- 类型：共享枚举 `xianli32_*_e`，共享打包结构 `xianli32_*_t`，文件内 FSM 可用 `state_e`、`tx_state_t` 等。常量全大写下标线：`EXC_GP`、`ALU_ADD`、`WIDTH_32`、`S_FETCH`、`TRACE_FULL`、`REG_EAX`。不要新增全局可见的泛化短名字。
- 宽度写全：`logic [31:0]`、`logic [3:0]`、`logic [N-1:0]`；字面量带位宽，例如 `32'hFFFF_0000`、`8'h03`、`4'd15`、`1'b0`。十六进制按四位一组加下划线。参数按用途用 `int unsigned`、`int` 或明确 `logic` 宽度，不用无位宽裸数字参与硬件表达式。

### 3.2 可综合与时序纪律

- RTL 用 `logic`、`always_ff`、`always_comb`、`assign`；不用旧式 `reg`/`wire`。RTL 禁止 `initial`、`#delay`、`$display`、`$finish` 等仿真语句，不写 `` `timescale ``。测试台自己设延时和打印。
- 统一单时钟 `posedge clk_i` 和异步低有效复位 `negedge rst_ni`。复位分支最前，用 `<=` 给确定值。小状态数组用 `for` 清零保证仿真确定；大 RAM/FIFO 数据阵列可单独用无复位 `always_ff @(posedge clk_i)`，但必须由有效的复位控制状态保证未写好前不会被当成有效数据使用。不要顺手把其余状态搬出复位块。
- `always_comb` 只做组合计算，开头给所有输出和局部变量默认值，所有 `if`/`case` 有完整或 `default` 路径，块内只用 `=`。`always_ff` 只做状态更新，只用 `<=`。禁止在两个 always 块里写同一个变量，禁止组合块赋 `_q`。
- FSM 显式保存 `state_q`，下一动作在完整 `case` 中决定；复杂组合可拆命名块，例如核心里的 `shift_unit`、`imul_unit`。优先复用 `xianli32_pkg` 中的枚举和辅助函数，不复制一套等价定义。
- 先算后提交：结果、标志、内存/栈写请求和异常判断先放组合信号或临时寄存器，确认不会故障再写架构状态。异常的精确边界与提交点是契约的一部分，不是实现细节。
- 独立模块可沿用 UART/PIC/PIT/BOOT_ROM 的 `` `ifndef XIANLI32_<FILE>_SV `` 守卫；现有文件风格不整齐，不要为了“统一”大改已验证文件。只按团队约定加必要的 Verilator 局部抑制注释，并配对 `lint_off`/`lint_on`，不要全局压制警告。

### 3.3 x86 语义和接口纪律

- 位宽不等于寄存器宽度：8/16 位运算先按操作数宽度解释，结果高位清 0，写回时按架构规则保留目的寄存器高位；符号扩展与零扩展显式写。标志只按指令定义更新，INC/DEC 保留 CF、逻辑运算不影响 AF 等规则不要凭直觉。
- 栈、异常帧、返回地址和 EFLAGS 槽按 32 位或对应模式契约处理；常量、掩码和复位值引用共享定义，不重抄魔数。
- 改 `xianli32_pkg`/`dec_pkg` 的结构字段、枚举编码、握手或轨迹语义属于跨模块接口改动，必须同时更新所有驱动、采样、测试台和文档；没被要求就不要改。
- 不在普通提交路径混入调试用长延迟或不可综合存储。新特性先在隔离构建目录和明确候选里实现，不要直接改已冻结快照或已验证基线。

## 4. 测试台和脚本风格

- 测试文件 `sim/tb_xianli32_<topic>.sv`，模块同名，`import xianli32_pkg::*;`；文件头写用途、期望来源、运行脚本和通过标志。测试台可用 `initial`、`#` 延时、`$display`，通常时钟每 5 时间单位翻转，时序刺激在负边沿或边沿后避开竞争。
- 自检用 `task automatic check_*`、`function automatic` 和统一 `errors` 计数；比较用 `!==`/`===` 抓 X/Z，失败打印 `FAIL ...` 和实际/期望，成功逐项打印 `ok ...`。结尾仅在 `errors == 0` 时打印唯一稳态标志如 `SMOKE PASS`，失败必须非零退出，别让回归脚本误认 PASS。期望值从手册、手算或验证侧独立模型来，不抄 DUT 输出当黄金。
- 每个场景一个 `scripts/run_<name>.ps1`，ASCII 英文注释。模板约定：`$ErrorActionPreference = 'Stop'`，`$root = Split-Path -Parent $PSScriptRoot`，临时目录只放 `build\obj_*`，调用前后检查 `$LASTEXITCODE` 和可执行文件存在，成功失败都明确退出码。参考 `scripts/run_smoke.ps1`。
- Verilator 构建沿用现有参数与工具链：`C:\msys64\ucrt64\bin\verilator_bin.exe`，设 `VERILATOR_ROOT` 和 PATH；`--binary --timing -j 0 -Wall -Wno-DECLFILENAME -Wno-UNUSEDPARAM`；MSYS2 g++ 16.2 的旧 ABI 需同时传 `-CFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0'` 和 `-LDFLAGS '-D_GLIBCXX_USE_CXX11_ABI=0'`。新增源文件要登记进对应 runner 和 `scripts/lint.ps1`。
- `scripts/run_regression.ps1` 自动发现排序后的 `run_*.ps1`，每个单独起 `pwsh` 进程以免 `exit` 结束总扫，要求退出码 0 且日志含 PASS/LINT PASS。不要改这套判定来让失败项变绿。
- PowerShell 命令保持可读、分步；长复杂脚本带变量、通配删除或管道容易触发工具守卫，拆成简单命令并核对绝对路径。Git push 遇 HTTP2 超时用 `git -c http.version=HTTP/1.1 push origin main` 重试并核对远端 SHA。

## 5. 状态快照与协作规则

状态会变，动手前重读最新契约、`docs/verification.md` 和相关结果。本文件最后更新时：

- 公开 `main` 的 `rtl/` 是可综合基线 `251c67c5`，14 个 RTL 文件；`build/`、`snapshots/`、`verification/build/`、`verification/prep/` 被忽略，不入库。
- 后续分页、页保护、外部中断、影子与边界修复是开发机只读快照里的阶段增量，尚未并入主树。合入主树与切换默认顶层由 root 根据证据统一决定，设计和验证代理不得自行推进。
- 最新获 root 阶段接受的是 `xianli32_s4a4_sti_4a977ced3acb`，只限该增量已验的 STI 影子与挂起中断交付，不等于完整 S4a/S4b、M4、C/RTOS 或 Linux。
- 下一片 S4a5 做 CALL/RET 边界原子提交，契约 `docs/s4a5_callret_contract.md`，此前只在 `build\c190_s4a5_callret` 隔离调试，未冻结未验收。旧候选如 `41a44fc9` 因临时写缓冲不足废弃，只留作负控，不能删除或覆盖。

角色分开：root 排期、快速复现、审证据并最终宣布阶段验收；实现方在独立目录写 RTL、自测、冻结清单和哈希；官方验证负责人重算哈希、隔离重编、自写独立 guest/测试台/checker 并分阶段出结论；只读审查代理只找问题，不改 RTL。冻结包不改，修复开新候选、新哈希、新日志。设计自测、root 复现、官方独立验证、root 接受是不同证据层，不能互相冒充。

## 6. 证据规则与常见坑

- 零半提交必须在异常处理入口直接读 ESP、CS、EFLAGS、错误码、返回地址和 GPR。只看重试成功后 ESP 回到原值会漏掉“入口写错、返回时凑巧修回”的缺陷。故障注入要证明打中的是那条控制位或那次访问，负控撤掉条件后必须恢复。
- 区分严格内部命中、边界命中、未命中和预期异常；测试条数不等于覆盖。自修改代码或改宏地址后重新核对反汇编字节、跳转目标与 PIT 周期相位，别把没命中的用例算通过。
- 参考模型和测试台也会错。先修正手算/黄金/台架自身错误再重跑，并单独记教训；不要把 RTL 当前输出当标准，也不要为了过测放宽断言。
- 组合乘除面积时序风险、CMPXCHG8B 多写近似边界、受控存储的系统寄存器、HLT/STI 阴影近似等必须写明在对应契约和审计文档，不藏近似，不把旧失败日志润色成成功。

## 7. 文档地图与提交

- `README.md`：只写已实现功能与实现方法，不写阶段进度、提交哈希、测试分数或待办。改功能才同步对应实现描述，文档提交不碰 RTL。
- `docs/architecture.md`、`microarchitecture.md`：顶部看当前实现，下方含历史蓝图与远期优化，不要全读成现状；`milestones.md`、`isa_gap_audit.md`、`exception_semantics_deviations.md` 看口径与已知边界。`docs/verification.md` 是验证总账，各 `batch4*.md`/`s4a*.md` 是增量短契约和结果，新结果优先于旧计划。
- `snapshots/` 下只读候选不等于都已验收；`verification/` 放独立参考、探针与结果，`results/` 和 manifest 只追加不改写；`build/` 是可删构建产物，不能当唯一证据。
- 提交前看 `git status --short`、`git diff --check`、只暂存预期文件；推送后核对远端 SHA 与原始网页。临时构建或日志不进公开仓库，历史失败证据保留不动。面向用户用平实中文汇报，路径、命令、报错原样，不夸大结论。
