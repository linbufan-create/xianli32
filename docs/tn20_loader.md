# Tang Nano 20K 统一内存与 USB 串口加载器

精简版位于 `fpga/tang-nano-20k` 分支。板上 ROM 运行星璃核支持的 x86 指令，通过 16550 接收程序。启动后指令、数据和栈共用同一片 8 MiB SDRAM。程序只写入易失内存。只上传可信的裸机程序，加载器没有隔离或身份认证。

## 快速使用

在仓库根目录使用 PowerShell 7、NASM 和 Gowin Education 构建。电脑通过开发板 USB 调试器的串口通信，示例端口为 COM4。上传前关闭占用该端口的终端。

```powershell
pwsh -NoProfile -File scripts/build_tn20.ps1 -Loader
```

使用 Gowin Programmer 的 SRAM Program 将该次输出目录中 `impl/pnr/xianli32_tn20.fs` 下载到 GW2AR-18C。仅配置一次即可连续上传。断电后需重新配置。默认构建使用片上 RAM，`-Sdram` 单独使用时运行[全容量自检](tn20_sdram.md)，会覆盖 SDRAM。

```powershell
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/hello.asm -WaitForHalt
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/patch.asm -WaitForHalt
```

第一条输出 `Hello from Xianli-32 SDRAM!`，第二条输出 `B`。传入 .asm 会调用 NASM，其余文件按裸二进制读取。省略 `-WaitForHalt` 时脚本在收到 RUN 后关闭串口。等待模式默认等待程序 30 秒，可以用 `-TimeoutSeconds` 调整。超时只结束电脑端等待。程序死循环时按板上复位键重新进入 ROM。

### 32 位裸机程序

在仓库根运行以下示例。选项 `-Mode32` 同时选择 32 位协议和 CPU 默认位宽，不会自动转换 16 位机器码。输入为 NASM 平坦映像，不直接接受 ELF 或 PE。旧 ROM 需先更新位流。

```powershell
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/flat32.asm -Mode32 -WaitForHalt
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/large32.asm -Mode32 -WaitForHalt
pwsh -NoProfile -File scripts/send_tn20.ps1 -Port COM4 -File examples/tn20/quarter32.asm -Mode32 -WaitForHalt
```

前两项成功时输出 32，第三项输出 Q。串口仍为 38400 波特，每秒约 3840 字节，传输 256 KiB 至少需要 68 秒，另有读回校验时间。

## 程序接口

- 用 `bits 16`、`org 0x2000`，映像长度 1 至 57344 字节。低端 8 KiB 留给栈和工作区，入口 ESP 为 0x2000，其余通用寄存器清零。映像外内存可能保留上一次内容。
- 新模式用 `bits 32`、`org 0x2000`，映像从 0x002000 到 0x7EFFFF，最多 8314880 字节。初始 ESP 为 0x800000，第一次压入双字写 0x7FFFFC。顶部 64 KiB 留给向下增长的栈，程序自行管理栈深度，没有栈保护。
- 复位和返回监控程序时采用 16 位译码。ROM 通过 `jmp 0:0x2000` 或 `jmp 8:0x2000` 分别进入 16 位或 32 位程序。选择子 8 是板级约定，控制默认操作数、地址和栈指针宽度。没有 GDT、分页、特权隔离或完整保护模式。取指和数据操作占用互斥状态，逐字节等待控制器应答，无指令缓存。
- SDRAM 范围为 0x000000 至 0x7FFFFF。32 位模式支持相对 JMP、Jcc、LOOP、直接和寄存器或内存间接近 CALL、RET、RET imm16、LEAVE 及寄存器、立即数和内存入栈。16 位操作数的近控制转移仍截断至低 16 位。32 位栈上的 16 位 PUSH/POP 使用完整 ESP，每次移动两字节。超出 SDRAM 的取指或栈访问触发故障。仅支持精简整数指令子集。
- COM1 端口为 0x3F8 至 0x3FF。保持串口配置，输出前检查 0x3FD 的位 5。端口 0x80 写 1 点亮指示灯。端口 0x81 读出冷启动、停机、故障状态，依次为 0、1、2。程序执行 HLT 或发生核心故障时回到 ROM，恢复栈和串口。

## 线协议

38400 波特，8N1，无流控。状态行以 CRLF 结束。空闲时发送 ASCII `?` 查询 `XL32 READY`。

1. 默认发送 8 字节头，依次为 ASCII `XL32`、小端 16 位长度、小端 16 位 CRC。32 位模式发送 10 字节头，依次为 ASCII `XL33`、小端 32 位长度、小端 16 位 CRC。两种模式均使用 XL32 状态行。CRC-16/MODBUS 只覆盖映像，初值 FFFF，低位优先，多项式 A001，无末尾异或。
2. 等待 `XL32 SEND`，再发送指定字节数。ROM 从 SDRAM 读回整个映像计算 CRC，通过后输出 `XL32 RUN` 并跳转。
3. 停机输出 `XL32 DONE`，程序故障输出 `XL32 FAULT`。应用文本应避免以这两个保留标记结束一行。长度、线路、接收超时或校验错误分别输出 `XL32 LENGTH`、`XL32 UART`、`XL32 TIMEOUT`、`XL32 CRC`。等待下一次 READY 后可重新上传。失败的写入不会回滚。

## 实测记录

### 32 位加载与执行

2026-12-24 设计自测，GW2AR-18C，SRAM 用户码 0x0000331A。位流 SHA-256 为 `93A61B359621F8927719DD68BED56C95CF18DEB469EE50287EE2FEF64A0ECEF5`。27 MHz，逻辑 6497/20736，寄存器 1290/15915，BSRAM 1/46。受约束路径 setup、hold 违例均为零，PR1014 通用时钟布线警告仍在，未做 SDRAM 接口全条件时序签核。

- COM4 运行 flat32（146 字节，CRC 60B7）、large32（69697 字节，CRC 183B）均输出 32。large32 从 0x2026 调用 0x13000，再回调 0xFFFE 处跨界的五字节 MOV，检查循环、寄存器和栈间接调用、LEAVE、RET 4 以及 ESP 和 EBP 恢复。
- quarter32（262144 字节，CRC 9FF6）读取 0x41FFC 的末双字，条件跳转至 0x41FC0，检查 CALL 压入的完整返回地址，输出 Q。三个例程均收到 DONE 和 READY。
- 0、0x7EE001 和 0x01000001 长度均被拒绝。0x7EE000 只测头部接受和无载荷超时恢复，未传完整上限映像。坏 CRC 被拒收，旧版 hello 仍可运行。设置 ESP=2 后 PUSH EAX 触发 FAULT，随后重新加载 flat32 成功。
- 项目 lint 和六项板级回归通过。引脚仿真另检查栈中实存的参数 0x12345678 和返回地址 0x202B。

### 初版 16 位加载器

2026-12-24 本地设计自测。Gowin Education 1.9.11.03，27 MHz，逻辑 6092/20736，寄存器 1273/15915，BSRAM 1/46。受约束路径 setup 和 hold 违例均为 0。仍有 PR1014 通用时钟布线警告，未完成 SDRAM 接口全条件时序签核。

- SRAM 配置读回用户码 0x0000AEAD。位流 SHA-256 为 `6814AFC2DE1698C8769425C8E9181AEE6BCAACC32B8E79A6AFADDEB8E2A81A18`。
- COM4 依次运行 hello、patch、hello。patch 在 0x7FFFFC 写入 MOV AL,'A' 和 JMP BX，执行后只将立即数改为 'B' 再执行，两次比较成功才输出 B。
- 发送 57344 字节映像，前三字节 E9 FC DF，末字节 F4，中间清零。CRC 为 4146，跳至 0xFFFF 后收到 DONE 和 READY。
- 长度 0xE001、错误 CRC、只发魔数后停止、执行 0F 0B，分别收到 LENGTH、CRC、TIMEOUT、FAULT，随后均收到 READY。
- 在仓库根运行 `pwsh -NoProfile -File scripts/run_tn20_loader.ps1` 可复现串口和 SDRAM 引脚功能仿真。板级回归命令为 `pwsh -NoProfile -File scripts/run_regression.ps1 -NamePattern 'run_tn20*.ps1' -Jobs 2`。
