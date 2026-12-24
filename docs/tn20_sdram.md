# 星璃核精简版使用 Tang Nano 20K 的 8 MiB SDRAM

**每次配置或按 KEY1 复位都会覆盖全部 SDRAM 内容。** 测试完成后，栈、普通数据和串口程序的计算结果都使用 SDRAM。指令仍从独立的 64 KiB ROM 窗口取出。该配置只在星璃核板级整数子集中使用平坦的 23 位物理数据地址，并以地址大小覆盖访问高地址。没有实现保护模式、分页、从 RAM 装载可执行文件或统一取指。

## 构建与复测

使用 PowerShell 7、NASM、MSYS2 UCRT64 Verilator 和 Gowin Education 1.9.11.03。以下命令在仓库根目录执行，不会接触开发板。

```powershell
pwsh -NoProfile -File scripts/run_regression.ps1 -NamePattern 'run_tn20*.ps1' -Jobs 2
pwsh -NoProfile -File scripts/build_tn20.ps1 -Sdram
```

省略 `-Sdram` 会构建原来的 [8 KiB 片上 RAM 版](tang_nano_20k.md)。使用 SDRAM 时，脚本将工程放入新建的 `build/obj_tn20_sdram_*` 目录。输出包含启动二进制、NASM 列表、生成的 ROM、工程、时序报告及 `impl/pnr/xianli32_tn20.fs`。

1. 在 Gowin Programmer 中确认设备为 GW2AR-18C，JTAG ID 为 `0x0000081B`。选择本次生成的配置文件、**SRAM Program** 和 2.5 MHz。FPGA 配置 SRAM 断电丢失，板载 Flash 保持不变。
2. 打开该板 USB 通道 B 的串口，选择 38400、8N1、无流控。先打开串口再下载，或者打开后按 KEY1 重新开始。正常测试需要约 43 秒，观察下方输出，最后一行出现后用户 LED 常亮。
3. 关闭串口终端，再运行下方命令。COM4 为本次实测端口，只对已完成自检的本例程使用。

```powershell
pwsh -NoProfile -File scripts/test_tn20_serial.ps1 -Port COM4
```

对每个单字节输入 x，CPU 计算 `x * 0x10203 + 0x12345678`，写入 `0x7FFC00 + 4*x`，清空结果寄存器，再从相同地址加载结果并发送。256 个输入覆盖最后 1 KiB。串口端只在收到上一条应答后发送下一字节。

## 内存通路

[板卡规格](https://wiki.sipeed.com/hardware/zh/tang/tang-nano-20k/nano-20k.html)给出 64 Mbit、32 位 SDR SDRAM。按[高云内置 SDRAM 接口说明](https://www.gowinsemi.com/upload/database_doc/2265/document/68f697b42e222.pdf#page=23)，[顶层](../fpga/tang_nano_20k/xianli32_tn20_sdram.sv)使用固定的 `O_sdram_*` 和 `IO_sdram_dq` 端口名，由工具连接封装内部引脚。工程未实例化厂商 SDRAM 控制器 IP。

- [共享板级系统](../fpga/tang_nano_20k/xianli32_tn20_system.sv)选择精简核的外部存储路径。数据范围为 `0x000000–0x7FFFFF`，栈使用低 16 位 SP。每条访问先检查整个范围，再按小端字节序逐次发请求。地址、写使能和写数据保持至完成，任一时刻只允许一个请求。
- [自研控制器](../fpga/rtl/xianli32_sdram.sv)以地址位 22–21 选存储体、20–10 选行、9–2 选列、1–0 选字节。每个存储体有 2,048 行，每行 256 个 32 位字。写入时以 DQM 屏蔽其余三条字节通道，读取时采样整个字再提取所需字节。
- 仅按板载 27 MHz 设计。控制逻辑在上升沿更新，向 SDRAM 输出反相时钟。上电等待 8,192 拍，执行全部预充电、8 次刷新、模式设置，使用单次传输、CAS 延迟 2、自动预充电。约每 320 拍请求一次刷新，最多先完成一个正在进行的传输。此版本优先验证正确性，尚未做连续突发传输。

## 2026-12-24 实板记录

[启动程序](../fpga/tang_nano_20k/boot.asm)在启用 SDRAM 时包含 [sdram.inc](../fpga/tang_nano_20k/sdram.inc)。CPU 从地址 0 开始，每次加 4，直到到达排他的地址上界 `0x800000`。第 i 个 32 位字的第一轮写入值为 `(0x13579BDF + i * 0x9E3779B9) mod 2^32`，第二轮逐位取反。每轮写完整片后先执行不访问数据内存的延时循环，再从起点读回并比较。每个阶段都检查末尾累加值。测试完成前不使用栈，避免破坏待比对内容。

本次从 COM4 捕获的实际启动行如下。

```text
SDRAM 8M
W0
R0
W1
R1
DQM OK
XIANLI32-TN20 PASS 55415254
```

| 观察项 | 结果 |
|---|---|
| W0、R0、W1、R1 | 每轮写入并比较 2,097,152 个 32 位字，两轮共写入 16 MiB、读回 16 MiB，未报告不匹配 |
| DQM OK | 从 `0x1FFFFF` 跨存储体写入 4 字节，两侧未指定的字节均保留。单独写入 `0x7FFFFF` 后最后一个字为 `0x9A345678` |
| 串口 | 从首行到完成行主机记录间隔 42.677 秒。后续全部 256 个输入响应正确 |
| 工程 | 逻辑 6,729 / 20,736，BSRAM 1 / 46。27 MHz 下内部时钟建立与保持违例均为 0。保留 PR1014 时钟布线警告，未做外部接口全温压时序签核 |
| 配置 | 用户码 `0x0000E02F`、状态码 `0x00006020`、CRC 和配置回读保护开启。验证对象为数据 SDRAM，未逐位回读 FPGA 配置 SRAM |
| 板级回归 | 项目 lint 与五项 TN20 仿真通过。原版 SoC 对照使用原有 8 KiB 程序，不外推到本版 8 MiB 地址空间 |

若读回不匹配，程序输出 `FAIL` 和首个故障的字节地址、预期值、实测值，然后停机。[引脚测试台](../sim/tb_xianli32_tn20_sdram.sv)使用缩短的 32 点程序，检查地址、写入数据、屏蔽、命令、刷新间隔以及末字节访问。第二次仿真启动时注入一次 DQ0 翻转，得到 `00000000 13579BDF 13579BDE`，验证比较失败路径。早期测试台误把跨存储体写入后地址 `0x200000` 的预期值当作写入前的值，修正后同时增加了逐字节写入监测。

以上是本地设计自测，包含两轮实板全容量读写，未做长时间老化、环境极限或独立验收。实测文件哈希如下。

| 文件 | SHA-256 |
|---|---|
| boot.bin | `270429A96CC5FAFA5FA1D510113E3C4AF971554D236BDD15AE02DCCC55DDF7D9` |
| xianli32_tn20.fs | `ACBA4527A12538755E9AE97BBC21E58897FE4E6607B0426DDDBF868966DE4412` |
