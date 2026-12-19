# S4a3 增量报告：ring3 多拍 PIT 时钟抢占

日期：2026-12-19。角色：隔离实现子代理（云端 deepseek-flash）。负责人：cpu-design-lead。
范围：只做 CPL3 用户态被真实 SoC PIT→8259→核心中断抢占多次；不扩到非 HLT 的 IF0/STI 唤醒、页故障、NMI、Linux 等其它组。

## 1. 结论

| 项目 | 结果 | 证据 |
|---|---|---|
| 新定向 S4a3 | PASS，exit 0，292 项检查全过，0 失败 | `logs/s4a3_ring3_run.log`、`logs/s4a3_checks.log` |
| 真实硬件 tick 交付 | 5 次 ACK，5 次 EOI，5 次 IRETD 回 CPL3 后继续执行 | `logs/s4a3_key_cycles.log` |
| 外部 UART 引脚 | 收齐 169 字节，帧错 0；5 行进度 + 最终 PASS 行 | 同上、TB 的 `UART_TEXT` 比对 |
| RTL 改动 | 零改动。16 个 `.sv` 前后哈希一致，且与冻结快照一致 | `logs/rtl_hash_*.txt`、`logs/rtl_hash_verify.log` |
| Verilator lint | PASS，exit 0，0 Warning / 0 Error | `logs/lint.log` |
| 隔离副本旧全量回归 | 38 脚本 = 37 旧 + 1 新：36 PASS，2 个已知旧基线 FAIL | `logs/regression_full.log`、`logs/regress_raw/` |
| 外层总运行 | exit 0（新定向 PASS、lint PASS、零 RTL 改动、回归只剩已知两红） | `logs/outer_summary.log` |

两点必须说清：
- 旧全量回归本身的原生退出码是 1。红的是快照里本来就红的 `run_batch4b_s2_selftest.ps1` 与 `run_s2v2_cpu_directed.ps1`；新脚本在回归里也是 PASS。没有把这两项粉饰成全绿，也没有改旧验收记录。
- 外层脚本把“新定向 PASS + 旧回归仍恰好只有这两项已知基线红”判为本次增量成功。独立复跑时请看 `logs/outer_summary.log`，不要只看外层 exit code。

## 2. 隔离与交付物

全部写入只读快照的隔离副本及其外层产物目录；原快照只读用于哈希参照，未写入；主树 `rtl/sim/scripts/docs/verification/README` 未触碰；未进入 `C:\Tools\z86_pc_minimal`。

外层目录 `C:\Tools\x86_cpu_from_scratch\build\c190_s4a3`：
- `proj\`：从冻结快照 `snapshots\xianli32_s4a2_soc_c5b2be1466fe` 复制并去只读的隔离工程；RTL 与旧文件未改。
- `proj\sim\tb_xianli32_s4a3_ring3_preempt.sv`：新定向 TB。
- `proj\sim\tests\s4a3_ring3_preempt.asm`：新裸机/保护模式测试镜像（ASCII）。
- `proj\scripts\run_s4a3_ring3_preempt.ps1`：组装、重建该 TB、运行、计数、打印 PASS/FAIL；重建前清理它自己的 obj 目录，避免 Verilator 增量 make 复用旧可执行文件。
- `run_s4a3_ring3.ps1`：外层复跑入口（哈希、定向、lint、旧全量、证据归档）。
- `logs\`：原始日志（见第 7 节）。
- `S4A3_RING3_REPORT.md`：本报告。

只新增上述测试与脚本；未修改任何既有测试、验收记录、RTL 或文档。外层遗留的临时探查脚本 `assemble_only.ps1` 已删除。

## 3. RTL：零改动

`rtl_hash_verify.log`：
```
RTL_FILES=16
SNAPSHOT_RTL_DIFF_VS_PROJ_BEFORE=0
RTL_MISMATCHES=0
RTL_FILES_AFTER=16
SNAPSHOT_RTL_DIFF_VS_PROJ_AFTER=0
BEFORE_AFTER_DIFF=0
RTL_CHANGED=0
```
即：没有 RTL diff，也没有为测试放宽或改写任何 RTL。现有真实 SoC/PIC/PIT/核心已能完成本片行为，证明靠的是实跑而非推断。关键文件 SHA256（全 16 项见 `logs/rtl_hash_after.txt`）：
- `xianli32_core.sv`：`20ae960e624146f2f7f6d897f1fab3a5ba650509a68135d868b199fd40639c4c`
- `xianli32_soc.sv`：`6241383d227444f89e0f02a0d1c5f09141d5efc323d142d8e7588b520b0511ec`
- `xianli32_pic8259.sv`：`408c1a057f99614b30a00e37d9fa80cc074dde4b5b86841b9ae0cf5d67ae0a51`
- `xianli32_pit8254.sv`：`173d4a85e7775e521443acb9f54ec636a9716b16bc2505b9e87ee5cd759bf886`

## 4. 测试镜像实现

镜像 54290 字节，真实模式入口 0x1000 起，经 GDT 平坦段进保护模式，不开分页。GDT 0x08 内核代码、0x10 内核数据、0x1B 用户代码（RPL3）、0x23 用户数据（RPL3）、0x38 TSS；TSS 在 0xA000，ESP0=0x3F000、SS0=0x10。IDT 在 0xD000：向量 0x20 指向内核定时器 handler，0x80 指向系统调用 handler，均 ring0 中断门。参考 `s4a2_wake_soc.asm`、`s4a2_priv.asm` 的次序：先给 PIT 编程并解除屏蔽，再初始化 8259（ICW1-4、OCW1、OCW3），避免初始化为假 pending。

关键常量：`PIT_COUNT=0x1800`，通道 0 模式 2，每 tick 24576 个 SoC 时钟；`TARGET_TICKS=5`；`USER_ESP=0x30000`；`KERNEL_TOP=0x3F000`；进入 ring0 的硬件帧后 ESP=`KERNEL_ENTRY=0x3EFEC`。

### 4.1 用户态与真实进展

内核用 IRETD 帧（CS=0x1B、SS=0x23、EFLAGS=0x202 即 IF=1/IOPL=0）进入 CPL3；用户随后 `popfd` 设算术标志为 0xA96，IF 仍为 1；不执行 CLI/STI/端口 I/O 等特权指令。

用户循环（EAX 为活计数器，ECX 每轮从共享完成标志读回 0，其余寄存器为固定标记）：
```
user_loop_top @0x233: mov ecx,[V_DONE_FLAG]
user_jecxz    @0x239: jecxz user_done
user_body     @0x23D: lea eax,[eax+1]
user_store    @0x240: mov [V_PROGRESS],eax
user_back     @0x245: jmp user_loop_top
user_done     @0x247: ...
```
每轮只有 EAX 变，写内存只在 0x240；这 5 条指令地址就是注册的合法抢占边界表。TB 对每一次 CPL3 取指 trace 都要求 PC 属于该表，并据标签统计真正提交的指令。5 次返回后 TB 统计到的用户已提交指令数为 2397 条（全部 IF=1），每个返回窗口分别 299、313、298、321、18 条，不存在只重复同一条而不前进的情况。`lea` 在 0x23D 执行但 0x240 才发布，所以 0x240 被抢占时 EIP 应指向尚未执行的 store，`[V_PROGRESS]=EAX-1`；本次 tick1、tick3 正是如此。所有用户例外计数为 0。

第 5 次交付后内核屏蔽主片 IRQ0（OCW1=0xFF）并置 `[V_DONE_FLAG]=1`；IRETD 回 0x233 后用户读到 1，走到 done：保存活寄存器、写 `DONE_MARKER=0x5A5A1234`，执行 `INT 0x80`，EAX=0x80。INT80 handler 核对 tick/完成标志/最终进度范围/最终寄存器，打印 `S4A3 RING3 PREEMPT PASS`，等 UART 发空后写 `0x53344133`、`cli; hlt`。

### 4.2 中断帧处理契约

向量 0x20 handler 仅做必要操作：入口保存现场后，以只读方式从内核栈拷贝 13 dwords 到 `TICK_BASE=0x4200` 起的记录（步长 0x80）。这 13 dwords = pushad 的 8 个寄存器 + 硬件压入的 EIP/CS/EFLAGS/ESP/SS。随后：
- 记录 handler 现场 CS=0x08、SS=0x10、入口 EFLAGS（应为 IF=0、IOPL=0、bit1=1）；本次实测 0x896。
- 从保存帧核对：CS=0x1B（RPL3）、SS=0x23（RPL3）、EFLAGS=0xA96（IF=1、IOPL=0）、用户 ESP=0x30000；EIP 在 5 条边界表内；EAX 大于上一次交付时值，且 EAX 与用户已发布进度差在 {0,1}；ECX=0，EDX=0x44444444，EBX=0x22222222，EBP=0x77777777，ESI=0x55555555，EDI=0x66666666；pushad 保存的 ESP 与入口 ESP 均为 0x3EFEC，证明硬件经 TSS 切到内核栈而非污染用户栈。
- 对 13 dwords 做 `rol5; xor` 校验和（pre）。对主片发 OCW3 0x0B/0x0A 只读 ISR/IRR：EOI 前要求 ISR=0x01、IRR=0x00。随后向 0x20 写单字节 0x20（非特定 EOI），EOI 计数加一；再读 ISR/IRR 要求均为 0x00。发送内核对栈上原始帧重算校验和（post），要求 pre==post，证明 handler 没改帧。任何不符写失败码 0xA3xx 并停机。
- 更新 tick 计数；到目标则屏蔽 IRQ0、置完成标志。最后通过真实 16550 发送 `T<n> EIP=<8hex> EAX=<8hex>\n`，`popad; iretd` 原样返回用户。

所以 IRETD 回到保存的 EIP 后，用户先执行那条“下一条指令”，再沿循环前进；不是跳过指令，也不是重复执行导致卡住。

## 5. 实跑数值

### 5.1 五次真实交付

周期以 PIT 输出边沿 `PIT_RISE` 观测；ACK 指中断应答周期。全部发生在 CPL3、EFLAGS=0xA96 时。

| tick | PIT上升@cycle | ACK@cycle | 上升→应答延迟 | ACK间隔 | 保存EIP | 边界标签/序号 | 保存EAX | 保存时已发布进度 | 相比上次tick的EAX增量 | pre==post 校验和 |
|---:|---:|---:|---:|---:|---|---:|---:|---:|---|
| 1 | 27028 | 27034 | 6 | - | 0x240 | user_store / #3 | 226 (0xE2) | 225 | 226（首次） | 0x8cab4933 |
| 2 | 51604 | 51610 | 6 | 24576 | 0x239 | user_jecxz / #1 | 285 (0x11D) | 285 | 59 | 0x753b4930 |
| 3 | 76180 | 76187 | 7 | 24577 | 0x240 | user_store / #3 | 348 (0x15C) | 347 | 63 | 0xf0ab4930 |
| 4 | 100756 | 100760 | 4 | 24573 | 0x233 | user_loop_top / #0 | 407 (0x197) | 407 | 59 | 0x619b4931 |
| 5 | 125332 | 125347 | 15 | 24587 | 0x233 | user_loop_top / #0 | 471 (0x1D7) | 471 | 64 | 0xe19b4931 |

周期设置 24576 clocks；ACK 间隔最大偏差 +11 clocks，5 次均由真实 PIT 上升沿触发。EIP 采样不是人工指定：后两次自然落在循环顶，前两次有 store 前/后两种状态；不同 tick 的 EAX、进度、增量和校验和各自可区分。EAX 增量严格为正（59..64），与窗口内 299..321 条 trace 相符。第 5 个窗口只有 18 条用户 trace，是因为返回后用户看到完成标志，只执行收尾路径，不再空转。

五次返回进入 CPL3 的 cycle：45399、69702、94577、118687、143409；对应入口 PC 0x240、0x239、0x240、0x233、0x233，与各自保存的 EIP 完全一致。首次进入 CPL3 在 cycle 3089。最后一次 CPL3 离开（INT80）在 143964，PC=0x70a。

### 5.2 帧与 PIC 状态

每次记录均满足：保存 CS=0x001B、SS=0x0023、EFLAGS=0x00000A96、UESP=0x00030000；内核入口 ESP=pushad 保存 ESP=0x0003EFEC；ECX=0、EDX=0x44444444、EBX=0x22222222、EBP=0x77777777、ESI=0x55555555、EDI=0x66666666。EBX/ECX 经 `popfd` 后的 pushad 布局核对；其余标记均为用户在各轮持续保持的值。

每次实时读 PIC：EOI 前 ISR=0x01、IRR=0x00；写 EOI 后 ISR=0x00、IRR=0x00。共 5 次 ACK、5 次 EOI、5 次 PIT 在用户 IF=1 时上升。最终软件状态：`tick_count=5`、`eoi_count=5`、`int80_count=1`、`done_flag=1`、`complete=1`、`fail_code=0`、`final_sig=0x53344133`、`final_irq_mask=0xFF`、`uart_done=1`；总时钟 153563，总 trace 7486 条，其中 CPL3 trace 2397 条且全在 IF=1，用户例外 0。

### 5.3 最终用户状态与 INT80

最终用户 EAX=471、`[V_USER_PROGRESS_FINAL]=471`、`[V_PROGRESS]=471`，与第 5 次保存的 EAX 完全一致（收尾不增计数）；ECX=1（看到完成标志），EDX=0x44444444、EBX=0x22222222、EBP=0x77777777、ESI=0x55555555、EDI=0x66666666，ESP=0x30000、EFLAGS=0xA96。INT80 只有一次，帧 EIP=0x294 等于预期用户标签，CS=0x1B、EFL=0xA96、UESP=0x30000、USS=0x23，入口 ESP=0x3EFEC，保存 EAX=0x80。最终寄存器与完成标志对器是佐证；验收主证据仍是 UART 引脚。

### 5.4 UART 外部观测

UART 引脚是外部验收接口。TB 在 `uart_txd` 上逐位采样、校验起始/停止位并按 LSB-first 组字节，共得 169 字节，`UART_RX_FRAME_ERROR=0`。期望序列（5 行进度各 29 字节，最终行 24 字节，合计 169；实际引脚字符为小写十六进制，TB 不区分大小写核对字母并用真实帧值解码 EAX）：
```
T1 EIP=00000240 EAX=000000E2
T2 EIP=00000239 EAX=0000011D
T3 EIP=00000240 EAX=0000015C
T4 EIP=00000233 EAX=00000197
T5 EIP=00000233 EAX=000001D7
S4A3 RING3 PREEMPT PASS
```
每次 `T<n>` 的 EIP/EAX 与对应内核帧记录逐字段一致（TB 由帧槽与引脚字节独立比对），最终行出现即外部宣告成功，此后才结束仿真。

## 6. 验证方法、独立复跑与未覆盖边界

### 6.1 TB 如何独立验

TB 实例化真实顶层 `xianli32_soc`，驱动只经顶层端口：时钟、复位、RAM 预装端口、UART RX（恒定空闲电平）、调试寄存器地址（只读旁路）。不 force、不直接驱动任何内部状态或外设。UART 字节序列只来自 TX 引脚采样，不看内部 UART 发送 FIFO 作为验收依据。内部只读层次观察（core 状态/PC/CS/EFLAGS/EFLAGS 栈顶、PIT 输出与通道计数、PIC 寄存器、trace）只作佐证和生成期望帧；另在末尾通过顶层调试端口只读回 RAM 观测字。TB 检查项包括：复位/跳转、进入 CPL3、每 tick 的 PIT 上升和 ACK 先后与周期、帧全字段、校验和、PIC ISR/IRR、EOI 单拍与次数、返回 EIP、每次窗口用户提交指令数、用户计数器/进度单调前进、最终状态与签名、UART 无帧错且期望序列完整。失败会打印 `CHECK FAIL` 并置错误退出。

### 6.2 独立可重跑命令

```powershell
# 完整：RTL前后哈希 + 新定向 + lint + 旧全量 + 证据提取
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a3\run_s4a3_ring3.ps1
# 只重跑新定向
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a3\proj\scripts\run_s4a3_ring3_preempt.ps1
# 只重跑 lint / 旧全量（在隔离副本内）
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a3\proj\scripts\lint.ps1
pwsh -NoProfile -File C:\Tools\x86_cpu_from_scratch\build\c190_s4a3\proj\scripts\run_regression.ps1
```
外层默认全量；快速仅定向可加 `-SkipRegression -SkipLint`。外层会重写 `logs\` 下自己的证据并重建 `logs\regress_raw\`，不会写主树或快照。

### 6.3 未覆盖边界（本片明确不做）

- 只测 ring3 在 IF=1 时被可屏蔽硬件 IRQ（PIT 通道 0→主片 IRQ0→向量 0x20）抢占。未测 ring3 的 IF=0 长驻、ring3 执行 STI 的延迟生效边界、非 HLT 的 IF0/STI 唤醒序列（属于另一大组）；也没重跑 HLT 唤醒增量的新行为。
- 未覆盖抢占点落在 CALL/RET/INT/IRET、REP 串操作、跨页取指、缺页/段异常、除零/调试异常、双重故障等复杂边界；本片用户循环只用已验证的 5 个普通指令边界，且用户不碰内存映射到外设的页。
- 不涉及 from-other-rings（ring1/ring2 或嵌套特权切换）、任务门、TSS I/O bitmap、v86；只有一个 TSS 和一个 CPU 上下文。
- 未测 NMI、SMI、处理器间中断、APIC；未测 handler 内再次开中断嵌套；未测多条 IRQ 同时 pending 的优先级/合并、从片级联、spurious IRQ、PIC 轮转/特殊屏蔽/poll 模式。PIT 只验证通道 0 模式 2 的一个计数；其它通道/模式/BCD 不在本片。
- 未测用户态直接做 CLI/STI/IO 触发 #GP 的拒绝路径（本测试用户根本不执行这些）；未测分页开启后的 ring3 隔离、COW、页错误；未测 32 位 Linux 系统调用 ABI、调度器、信号、时间子系统。
- 仅 Verilator RTL 仿真（行为级时序）；无 FPGA、综合时序收敛、形式验证或实机 Linux 启动证据。UART baud 相对 SoC 时钟的物理误差、板级中断极性/延展不在验证内。

### 6.4 风险、调试教训与适用边界

- 周期与 handler 服务时间必须匹配：最初试 `PIT_COUNT=0x0C00`（12288 clocks）时，handler 记账+轮询 UART 约 18.2k clocks，下一次 tick 在 handler 内变成 pending；返回用户只走一条指令就再次被抢占，用户 EAX 在第三次交付停在同一值，测试的“每次交付之间严格前进”检查因此报警。这是测试激励周期过短，不是 RTL 丢中断或帧错误：当时 ACK/EOI/IRETD 与帧均正常。把计数改为 `0x1800`（24576 clocks）后 handler 在下次 tick 前返回，五次都有真实用户窗口且严格前进。不能由本测试推断任意短周期下 handler 仍不丢 tick；真实系统需按中断延迟预算选周期或在 handler 内更早 EOI/缩短关键区。
- 严格 EAX 递增以及 0x240 时进度=EAX-1 是这份用户循环和此周期下的可观测契约，不是所有 ring3 程序的通用保证；若用户停在 HLT 或循环外，语义不同。
- 测试 handler 自己轮询 16550 LSR 并主动在关键区发整行进度，拉长了服务时间；生产内核应避免在中断关键区轮询慢外设。最终 tick 屏蔽 IRQ0 是测试的收尾设计，不是通用驱动做法。
- 内层校验和及 RAM 自检字可能被恶意的 ring3 代码伪造吗？本片用户程序固定且可审计，校验和只用于证明 handler 未改内核栈帧，不是安全认证机制；内核栈帧位于 ring0 栈而用户栈在 0x30000 以下，本片地址空间是刻意布置的测试布局。
- 仅零改动 RTL 不意味着整个 CPU 已完成；旧基线两项红仍是上游待办，本片不触碰也不宣称修复。新测试和脚本只在隔离副本及其外层存在，尚未合并进主树；是否纳入由总负责人决定。

## 7. 日志索引（均为本次真实运行产物）

| 文件（相对 `logs\`） | 内容 |
|---|---|
| `s4a3_ring3_run.log` | 新定向原始全量输出：全部 CHECK、周期 trace、帧槽、UART 断言、`RESULT PASS` |
| `s4a3_ring3_stdout.log` | 定向脚本 console 重定向 |
| `s4a3_checks.log` | 仅 CHECK 行与 RESULT，共 292 条 CHECK PASS、0 CHECK FAIL |
| `s4a3_key_cycles.log` | 关键 cycle/trace：PIT_RISE、PIC_ACK、CPL3_ENTER/LEAVE、帧与最终状态摘要 |
| `lint.log` | Verilator lint 原始输出，LINT PASS |
| `regression_full.log` | 隔离副本旧全量原始输出与汇总（38 项） |
| `regress_raw\regress_*.log` | 38 个脚本各自原始日志；两红原始证据在其中 |
| `rtl_hash_snapshot_reference.txt` / `rtl_hash_before.txt` / `rtl_hash_after.txt` | 16 个 RTL 的 SHA256（快照、隔离副本前、后） |
| `rtl_hash_verify.log` | 哈希对比结论，RTL_CHANGED=0 |
| `outer_summary.log` | 外层最终汇总与旧回归基线说明 |
