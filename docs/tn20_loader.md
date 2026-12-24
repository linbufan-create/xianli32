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

## 程序接口

- 用 `bits 16`、`org 0x2000`，映像长度 1 至 57344 字节。低端 8 KiB 留给栈和工作区，入口 ESP 为 0x2000，其余通用寄存器清零。映像外内存可能保留上一次内容。
- 复位从 ROM 取指。ROM 校验通过后执行 `jmp 0:0x2000`，切换到零基址 SDRAM。取指和数据操作占用互斥状态，逐字节等待控制器应答，无指令缓存。写完即可重新取指。
- SDRAM 地址范围 0x000000 至 0x7FFFFF。32 位寄存器间接跳转可进入高地址，顺序取指可以跨 64 KiB，越过 SDRAM 末端触发故障。相对分支、近调用和返回目标限于低 16 位。高地址例程可用寄存器间接跳转返回。只实现[精简指令子集](tang_nano_20k.md)，不支持通用分段、分页或操作系统加载。
- COM1 端口为 0x3F8 至 0x3FF。保持串口配置，输出前检查 0x3FD 的位 5。端口 0x80 写 1 点亮指示灯。端口 0x81 读出冷启动、停机、故障状态，依次为 0、1、2。程序执行 HLT 或发生核心故障时回到 ROM，恢复栈和串口。

## 线协议

38400 波特，8N1，无流控。状态行以 CRLF 结束。空闲时发送 ASCII `?` 查询 `XL32 READY`。

1. 发送 8 字节头，依次为 ASCII `XL32`、小端 16 位长度、小端 16 位 CRC。CRC-16/MODBUS 只覆盖映像，初值 FFFF，低位优先，多项式 A001，无末尾异或。
2. 等待 `XL32 SEND`，再发送指定字节数。ROM 从 SDRAM 读回整个映像计算 CRC，通过后输出 `XL32 RUN` 并跳转。
3. 停机输出 `XL32 DONE`，程序故障输出 `XL32 FAULT`。应用文本应避免以这两个保留标记结束一行。长度、线路、接收超时或校验错误分别输出 `XL32 LENGTH`、`XL32 UART`、`XL32 TIMEOUT`、`XL32 CRC`。等待下一次 READY 后可重新上传。失败的写入不会回滚。

## 实测记录

2026-12-24 本地设计自测。Gowin Education 1.9.11.03，27 MHz，逻辑 6092/20736，寄存器 1273/15915，BSRAM 1/46。受约束路径 setup 和 hold 违例均为 0。仍有 PR1014 通用时钟布线警告，未完成 SDRAM 接口全条件时序签核。

- SRAM 配置读回用户码 0x0000AEAD。位流 SHA-256 为 `6814AFC2DE1698C8769425C8E9181AEE6BCAACC32B8E79A6AFADDEB8E2A81A18`。
- COM4 依次运行 hello、patch、hello。patch 在 0x7FFFFC 写入 MOV AL,'A' 和 JMP BX，执行后只将立即数改为 'B' 再执行，两次比较成功才输出 B。
- 发送 57344 字节映像，前三字节 E9 FC DF，末字节 F4，中间清零。CRC 为 4146，跳至 0xFFFF 后收到 DONE 和 READY。
- 长度 0xE001、错误 CRC、只发魔数后停止、执行 0F 0B，分别收到 LENGTH、CRC、TIMEOUT、FAULT，随后均收到 READY。
- 在仓库根运行 `pwsh -NoProfile -File scripts/run_tn20_loader.ps1` 可复现串口和 SDRAM 引脚功能仿真。板级回归命令为 `pwsh -NoProfile -File scripts/run_regression.ps1 -NamePattern 'run_tn20*.ps1' -Jobs 2`。
