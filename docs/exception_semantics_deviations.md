# 星璃核精确异常语义: 契约边界与外部语义核对

状态: 2026-12-19 05:55 +08:00, 已按只读调研报告修订. 调研归档 [2026-12-19_exception_cr2_multiwrite.md](research/2026-12-19_exception_cr2_multiwrite.md) (SHA256 `2BE1E37A34EA612A7BAFF3D7FB92D5515EDF65A96B595CD44F6351A02B6D7BFC`). 本文是规范/源码调研后的契约披露, 不修改任何已冻结快照; 研究没有在真实 x86 硬件、Linux 或本核上做实验, 以下不冒充实测结论.

## 1. 内部精确事务契约(已实现和设计自测的范围)

对于非 REP 的普通指令/栈/多写指令, 本核采用全有或全无的快照回滚: 任一必需的数据访存发生 `#PF` 时, 撤销该指令的架构写与写缓冲, 恢复指令入口的 GPR/EFLAGS/ESP/段/CPL 等架构状态, 写 `CR2`, 并以该指令起点作为 saved EIP 交付 `#PF`. 已完成的 REP 迭代按公开契约保留并提交, 失败迭代零写; 修复页后重新执行 REP 只做剩余次数.

这套内部契约自洽, 便于硬件串行状态机和软件页故障重试; 其中多写栈指令的故障现场属于本核自选契约, 见第2节. 设计侧自测证明的是本核符合自身契约; 官方对具体快照的验收结果见各自 README/日志, 不由此文替代.

## 2. 多写栈指令部分完成后的故障现场: 本核事务回滚

- 场景: 多写栈指令(高嵌套 `ENTER`、`PUSHA/PUSHAD`、连续压栈的 `CALL`/`PUSH` 等)在跨入 non-present/受限页前已完成若干次压栈, 随后触发 `#PF` 或 `#NP` 类故障.
- 本核行为: 快照回滚后 ESP 恢复为指令入口值, 已完成的压栈字节不保留; 随后 `#PF` 交付在回滚后的 ESP 上构造错误码/返回帧. `saved EIP` 仍为该指令起点, 处理器无部分寄存器/内存提交; 修复页后重新执行整条指令.
- `ENTER`: Intel SDM 只说明最终 ESP 写入探测也可能触发 `#PF`, 未逐条规定嵌套压栈中途故障时哪些字节/EBP/ESP 已提交. LKML 2006-05-12 邮件串联 (https://lkml.iu.edu/hypermail/linux/kernel/0605.1/1392.html) 转述 Tomasz Malesinski 的 i386 硬件实测: `For ENTER the CPU undoes the change before raising the fault.` 这只明确覆盖所报告的大分配路径; 嵌套 push 中途故障、其他厂商/代际是否一致未独立核对. 本核对把该证据列为强二手转述而非 SDM 明文; 本核回滚 ESP 对该路径获较强支持, 但不称已复刻所有 ENTER 故障路径.
- `PUSHA/PUSHAD`: 指令参考的 Operation/Exceptions 没有规定 `#PF` 后中间已写多少槽、ESP/SP 是否已推进; 本次没有找到可信裸机实验或勘误能确定真实硅片是部分提交还是全回滚, 结论是未核清. Intel Documentation Changes 的 NOTE 只举 `POPAD` 跨段 `#SS` 不可重启为例, 证明 Intel 承认并非所有通常归类为 fault 的异常都可完全重启, 但不能直接外推到 `PUSHAD` 的 `#PF`. 本核回滚是合理且须披露的自选实现契约, 不能称已与真实硅片逐位一致.
- Linux 关联(只读源码机制, 非本核实测): Linux 并非不用 `ENTER/PUSHA`. 提交 `21528454f6dd18231ae20102f98aa8f51b6ec1b9` (https://kunit.googlesource.com/linux/+/21528454f6dd18231ae20102f98aa8f51b6ec1b9%5E%21/#F0) 明确放宽 i386 页故障栈增长窗口以支持用户态 `enter $65535,$31` 和 `pusha`; `arch/x86/entry/entry_32.S` 的 `SAVE_ALL` 抽查用逐条 push, 未见这些多写栈指令, 但这不是全内核/全二进制穷尽审计. 用户态普通 `PUSH/CALL` 跨页栈增长和 COW 是核心兼容路径, 需在星璃核上实测才能判断影响; 真实硬件跨页 store 部分写可见性/成信号后内存现场也未实测, 不能称影响小.
- `copy_from_user` 的 REP 串操作: 只读核对表明 uaccess 路径常在异常表 fixup 中利用已复制的剩余计数返回未拷贝长度/`-EFAULT`, 并不要求处理器把整条 REP 回滚到原始计数透明重启. 本核"已完成 REP 迭代保留、失败迭代零写"与这种 fixup 机制相容, 但完整 Linux 启动/所有 fixup 路径仍需实测.

## 3. 跨页写故障的 CR2: 首个失败对齐单元/故障页地址

- 场景: 一次写访问起始于 present 页末尾, 跨入下一页时下一页 non-present 或权限不足.
- 本核行为: 对齐拆分单元按低地址到高地址访问, `CR2` 记录首个失败对齐单元的起始线性地址. 对跨入 non-present 页的写, 该值为第二页页基址(对齐单元起点), 不是整条写操作数的起始线性地址. 错误码 `W=1` 按写故障给出; 若第一页只读而先失败, 则 CR2 仍为第一失败单元. 取指故障的 CR2 口径见 batch4b 契约(16 字节行基址).
- 与手册/证据关系: Intel SDM 一般定义只称 CR2 保存 generating linear address / 触发 `#PF` 的线性地址; 本次调研未检到"跨页多写必须报原始操作数起始地址或页内首字节"的明文(只做在线检索, 未下载整本当前 SDM, 保留未检到的局限). KVM 提交 `c7e75a3db4ecd952e7a5562cea1b27007bf0c01c` (https://github.com/torvalds/linux/commit/c7e75a3db4ecd952e7a5562cea1b27007bf0c01c.patch) 说明 "if ... crosses a page boundary, and if the fault happened on the second page, cr2 will point at the second page, not the data itself." Xen-devel 2017-10 归档 (https://lists.xen.org/archives/html/xen-devel/2017-10/msg01365.html) 也记录 CR2 指实际发生故障的页内元素; 这些是强二手机制证据, 不是 Intel 规范原文, 也不能直接外推到全部带掩码/复合指令.
- 对 Linux 的意义(源码机制推理, 未实测): Linux `arch/x86/mm/fault.c` 把实际 `read_cr2()` 地址用于 VMA 查找/栈增长/`handle_mm_fault`/`si_addr`. 若在第二页才缺页时把 CR2 改报已可访问的第一页内的操作数起点, 处理器重试时可能反复命中已驻留的第一页而不再修复真正缺页/COW/栈增长的页, 形成无进展的 fault 循环或把修复作用到错页. 本核报故障页方向有 KVM/Xen 证据与 Linux 需求支持, 更可能兼容; 精确到故障页内首个失败对齐单元(例如第二页基址而非访问跨入该页的实际字节偏移)只是本核自选契约, 不宣称 SDM 明文保证 Intel 硬件逐位如此.
- 决定: 撤回早期拟议的 B1 "把拆分访存对外 CR2 改为原始操作数起点"; 本阶段不改相应 RTL. B1 若实施反而很可能偏离真实硬件与 Linux 需求. 后续若验证/内核实测发现页内偏移精度要求, 再另立有证据的定向, 不在 S2 修复或 S3a TLB 包内夹带改 CR2.

## 4. 待后续定向实测与不应夸大的结论

- 研究没有在真实 x86 硬件、Linux 或星璃核 RTL 上运行实验; 验证侧文档保持"行为披露、不把 CR2 第二个页/首个失败对齐单元列为已确认缺陷或起点 golden". ENTER/PUSHA 多写回滚仅披露, 不称硅片完全一致或影响小.
- 后续定向测试清单(交验证备后续, 不阻塞 S2-v2 重验): (a) 跨页 unaligned store 低页可写/高页 non-present、RO、用户权限、保留位, 分别记录 CR2/错误码/部分写与 handler 修复重试结果; (b) 跨页 stack growth 与 COW: 单条 PUSH/CALL 跨到需扩栈或 COW 的页, handler 以 CR2 定位并修复, IRETD 重试成功后旧页/哨兵/计数; (c) ENTER 大分配最终 ESP 探测故障、嵌套层次中途故障, 对照记录本核回滚后 ESP/栈字节/异常帧位置; (d) PUSHA/PUSHAD/PUSHFD 跨页故障回滚并披露为本核契约, 不用作"已复刻硅片"断言的唯一证据; (e) REP MOVS/STOS 跨页故障: 已完成迭代保留、失败迭代零写、异常表 fixup 所需剩余计数语义; (f) copy_from_user/copy_to_user 的 uaccess fixup 在星璃核上的实际启动/故障注入验证, 再评估影响面.
- 以上是已核对的语义边界, 不是完整 x86 差异清单; 外层 IRETD 仅提交一次、门目标 RPL 窄化、跨页 locked CMPXCHG8B 设备 `#GP(0)`、无 TLB/A-D 硬件更新、S2 候选 mmu 首请求旧值 P0 等见各自章节与官方报告. 任何 RTL 变更走新隔离目录/新快照并重跑全回归, 旧冻结快照不修改.
