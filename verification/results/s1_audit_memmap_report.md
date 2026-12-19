# 星璃核 S1 内存映射独立验证报告 (audit-memmap-pro)

归档验证对象: `c4120401` (snapshots/xianli32_s1_c4120401)
独立工作目录: `verification/prep/batch4b/s1/audit_memmap_pro/` (RTL 只读复制, 未改动任何归档文件)
日期: 2026-12-19
方法: 独立编写汇编探针 + 独立 Verilator 测试台, 对归档 RTL 实跑观测, 不依赖设计自带的 gap 测试台结论。

## 结论总览

三项独立实跑全部通过, 未发现真 bug。设计在 ring0 分页下对系统表访问、门交付、INS/OUTS 端口握手、REP count0 与 ENTER 128 项缓冲边界的行为, 均与设计意图一致。发现一处「值得注意的设计特性」(非 bug), 见 §4。

| 探针 | 覆盖 gap | 结果 |
|------|----------|------|
| audit1_sysmap | PG1 ring0 非恒等系统表 (IDT/GDT/TSS/门/LLDT/LTR/SGDT/SIDT) + #PF 负例 + 零半提交 | PASS (17 检查) |
| audit2_io | 分页 INS/OUTS 成功握手 + NP/RSVD 负例零 I/O 副作用 | PASS (18 检查) |
| audit3_rep_enter | REP count0 + ENTER L=31 128 项边界负控 | PASS (20 检查) |

## 1. 交付物清单

- 汇编探针: `verification/prep/batch4b/s1/audit_memmap_pro/sim/tests/`
  - `audit_common.inc` (共享 boot/异常处理/恒等 GDT-IDT 骨架, 独立于设计的 batch4b_s1_common.inc)
  - `audit1_sysmap.asm`, `audit2_io.asm`, `audit3_rep_enter.asm`
- 测试台: `verification/prep/batch4b/s1/audit_memmap_pro/sim/tb_audit_memmap.sv`
  (1MiB 字节 RAM, 组合 imem 16B/行 + dmem 字节使能, 端口自动应答 rdata=0xA5 且计数握手 io_count, 0xB004 打点 snoop, 异常追踪日志)
- 运行脚本: `verification/prep/batch4b/s1/audit_memmap_pro/scripts/run_audit.ps1`
  (nasm 汇编 → bin → hex@0x1000, Verilator 5.054 --binary --timing 构建 tb_audit_memmap, `+TEST=audit1|audit2|audit3`)
- 日志 (全部 `RESULT PASS`):
  - `verification/results/s1_audit_memmap_audit1.log`
  - `verification/results/s1_audit_memmap_audit2.log`
  - `verification/results/s1_audit_memmap_audit3.log`

## 2. audit1 — 非恒等系统表 (实际观测)

在虚拟 0x00410000 → 物理 0x41000 处重建非恒等 GDT/IDT/TSS, 身份位置 (0xC000/0xD000/0xE000 等) 放诱饵内容; 通过软件 INT/异常交付、SGDT/SIDT、LLDT/LTR busy 位判别读到的物理帧。

- **非恒等 IDT 门交付**: `int 0x80` 经重映射 IDT (0x00410000) 交付到 isr_sw80, 观测 OBS 值 `0x00008080`。期望=交付来自重映射物理帧; 实际=匹配。
- **SIDT 存储翻译**: SIDT 把 limit+base 存到线性目标 (非恒等页), 观测 base=`0x00411000`, limit=`0x000007FF`。SGDT 存 base=`0x00410000`, limit=`0x00000030`。期望=系统表读全部走 MMU 翻译 (bypass=0); 实际=匹配。
- **LTR busy 写回翻译**: LTR 载入后 busy 位写在重映射 GDT 物理帧 `0x4102C`, 观测类型字节=`0x8B` (busy 32-bit TSS); 诱饵身份 GDT entry5 仍 `0x09` (not-present) 未被误写。STR=`0x28`, SLDT=`0x30`。期望=busy 写回落到重映射物理帧而非身份帧; 实际=匹配。
- **#PF 负例 + 事务零半提交**:
  - not-present 读 (`mov eax,[0x00413000]`): #PF, EAX 保持 `0x12345678` (零提交)。
  - 跨页 4 字节写 (0x00412FFE 跨入 NP 页 0x13): #PF, 目标帧哨兵 `0xDEADBEEF` 完整 (零半提交)。
  - 异常日志 3 条: 读 NP (err=0), 写 NP (err=2), 跨页写 (err=2); CR2 分别为 0x00413000 / 0x00413000 / 0x00413000。
  - 期望=#PF 时寄存器零提交、MMU 写缓冲整体丢弃; 实际=匹配。

## 3. audit2 — 分页 INS/OUTS (实际观测)

- **成功握手**: 1 次 INS (`insb`, 端口 0x3F8 读) + 1 次 OUTS (`outsb`) = `io_count=2`。INS 把 0xA5 写到重映射目标物理帧 0x41000, EDI 前进 1 (0x00410001); OUTS 后 ESI 前进 1 (0x00411001), 源帧 0x51000 保持 0x5A。期望=分页下端口握手在翻译成功后正常发生; 实际=匹配。
- **零 I/O 副作用负例** (构造 4 例, 全部在端口握手前 #PF):
  - INS 目的 not-present (0x00412000): #PF err=2 (写), CR2=0x00412000, EDI 不变, io_count 不增。
  - OUTS 源 not-present (0x00412000): #PF err=0 (读), CR2=0x00412000, ESI 不变。
  - INS 目的 RSVD (bit7=1, 0x00413000): #PF err=0xB (P=1 W=1 RSVD=1), EDI 不变。
  - OUTS 源 RSVD (0x00413000): #PF err=0x9 (P=1 W=0 RSVD=1), ESI 不变。
  - 期望=#PF 发生在端口握手之前, 零 I/O 副作用、寄存器零提交 (C_PRB 探针先于握手); 实际=匹配。

## 4. 值得注意的设计特性 (非 bug)

**异常交付的「指令级原子性 / 零半提交」扩展到 ESP 回滚, 交付帧落在回滚后的 ESP。**

ENTER 0,31 (32 次 dword 压栈 = 128 字节写 = 恰好写缓冲 BUF_N=128) 在最后一次压栈跨入 NP 页时 #PF。核心在每个指令边界拍全量架构快照 (take_snap_f), #PF 时整体回滚 (restore_snap_f + MMU 写缓冲丢弃)。实测:

- 前 30 次压栈 (在 present 页 0x10) 全部丢弃: 物理 0x41003 (push30)、0x41043 (push14) 保持哨兵 0xCCCCCCCC。
- ESP 回滚到指令起始值 0x0041007B (非中间值 0x00410003)。
- #PF 交付帧 (同环: EFLAGS/CS/EIP/错误码) 落在**回滚后的 ESP**: 0x4106B=错误码 0x00000002, 0x41073=CS 0x00000008, 0x41077=EFLAGS (pushed_efl = (eflags & 0x7FD5)|0x2)。

这与真实 x86 语义不同 (x86 中 ENTER 已提交的压栈保留、处理器帧在「当前」ESP), 但与该设计文档化的「事务零半提交」目标自洽 —— 故障指令整体原子、ESP 一并回滚后再交付异常。**结论: 按设计意图验证通过, 非缺陷**, 但对期望精确 x86 语义的使用方需留意。另: 跨页写 CR2 报告 NP 页基址 (0x00413000) 而非写起始字节 (0x00412FFE), 与逐页翻译的 walker 语义一致, 亦非缺陷。

## 5. REP count0 (audit3)

`rep movsd` ECX=0 且源/目的均在 not-present 页: 无 #PF (exc_events 不增), ESI=0x00414000 / EDI=0x00411000 / ECX=0 全部不变 (OP_STRING step0 count0 守卫, 零内存触碰)。正例 ECX=2 先行验证映射与 REP 机制 (复制 0x11223344/0x55667788 正确)。

## 6. 结论

归档 c4120401 的 S1 内存映射行为经三项独立实跑验证, 全部通过, 无真 bug。设计对系统表访问的翻译、门交付、LTR busy 写回、INS/OUTS 握手的 #PF 前置、REP count0 与 ENTER 128 项边界的零半提交, 均符合设计意图。唯一需向集成方转达的是 §4 的异常交付原子性语义 (帧落在回滚 ESP), 属设计特性而非缺陷。
