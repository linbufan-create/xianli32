# 批次4计划:从ring0自检走向真实ring3与分页(设计契约,待实作)

> 状态: 2026-12-19 02:45 更新。4A已由隔离实现子代理落地并经负责人自测,与CMPXCHG8B精确原子修复一起冻结在只读候选 `snapshots/xianli32_b4a_cmp8_19e7b351`;证据见其 `README_CANDIDATE.md`/`CONTRACT_ADDENDUM.md`/`logs/`,主树RTL尚未并入,等待独立验证复跑。4B分页/地址转换仅有下述计划,尚未实作;不得把本计划或4A定向自测当作完整保护模式/Linux已通过。最终合并快照 `snapshots/xianli32_final_251c67c5` 与旧快照保持只读,新代码只在隔离副本开发。

## 1. 方向和依据

最终目标是让真实32位非PAE Linux启动到BusyBox shell。当前快照是真串行多周期FSM、自测23/23脚本通过的保护模式ring0内核;审计确认没有CPL状态,IRETD只弹三槽,INT门不查DPL、只用当前栈,LTR只缓存描述符不读TSS,CLI/STI/POPF/HLT/IN/OUT及MOV CR等没有CPL/IOPL门槛。因此现在最大的结构缺口不是再多补几条整数指令,而是**特权级本身**。先做最小可证伪的ring3闭环,验证“降权-系统调用-提权处理-返回”的提交与回滚边界,再接分页。

另有一个独立P0精确性缺口已有文档证据: CMPXCHG8B成功路径高双字写故障时可能已写低双字且ZF不更新。它可在单独隔离目录先复现/修复,不与4A共用核心副本,不阻塞主线。

## 2. 分批路线(每批单独目录、单独验收)

### 4A 特权基础第一纵切片: ring3 + TSS切栈 + INT n + IRETD

交付一个能实跑的最小闭环: ring0准备32位TSS并LTR、IDT放32位中断/陷阱门、构造五双字帧IRETD进入ring3;用户代码执行int 0x80,CPU用TSS.ss0/esp0切到ring0内核栈并压五槽帧;内核IRETD回到ring3;用户代码与内核均能继续执行。同步实装CPL/IOPL对CLI/STI/POPF/POPFD/IRETD/HLT/IN/OUT/特权系统指令的门槛,以及ring3段装载权限检查。详见第3节。

不在4A: 硬件页表/TLB/#PF、外部PIC/PIT中断从ring3抢占(4B)、硬件任务切换/任务门、调用门/一致代码段、SYSENTER/SYSEXIT、VM86、16位ring3返回、I/O位图、新ring3通用指令。4A只支持32位中断/陷阱门,不支持16位门或任务门(按非法门拒绝并文档化)。

### 4B 分页与地址转换最小纵切片

> 2026-12-19 补充: 4B的详细书面计划、分片退出条件、可证伪验收矩阵与显式限制见 [batch4b_plan.md](batch4b_plan.md)。以下为原路线摘要; 具体契约以详细计划评审稿为准, 当前仍仅为计划, 尚未实作。

CR0.PG/WP真实生效、32位非PAE两级页表、CR3真实根地址及写入刷新、TLB(或先无TLB直接遍历)与INVLPG真实失效、U/S与R/W及P/WT/CD/A/D位策略、CR2、#PF错误码(P/W/U/S/I及保留位)与精确故障重启。先做单页表读取纵切片,再做用户页保护/缺页/页面修复重试,最后时钟+外部中断从ring3抢占与可唤醒HLT协同。验收要求指令级回滚: 故障指令不产生部分寄存器/栈/内存提交(复杂读改写如CMPXCHG8B需先收口)。

### 4C 向真实内核材料推进

在4B可恢复页故障与ring3抢占成立后,再按只读核验后的z86现有Linux内核/BusyBox/initramfs所需补指令、异常入口、时钟、串口;每加一项以真实内核trace为证据,不把自写shell通过写成Linux启动。

## 3. 批次4A验收契约(给实现与独立验证共用)

以下为4A目标语义。未列出的组合不在本批承诺内;旧ring0回归必须继续通过,仅允许更新因本契约明确改变的错误码期望。

### 3.1 CPL与可进出的路径

- 新增体系结构状态CPL(2位),复位、进入/离开保护模式为0;仅在成功提交特权转移时更新,任何故障不改变CPL。
- 4A支持: 从CPL0用32位IRETD弹出外层帧返回CPL3;CPL3同层IRETD;CPL0经32位中断/陷阱门接受软件INT n到ring0再IRETD返回。far JMP/CALL/RET、调用门、一致代码段与任务门的跨特权行为不在4A;不得静默当成已支持。
- CPL3下CS选择子RPL=3;进入用户态后已装载的SS须为DPL=RPL=3可写数据段。内核在IRETD前负责把DS/ES/FS/GS重装为用户段;4A的IRETD不自动清空或重验所有既有数据段缓存,这是本切片明确的软件前置条件,后续4B收紧。旧用户栈内容保持的保证以旧用户栈与新ring0栈在物理/线性地址上不重叠为前提(4A无分页);不能把本简化当作完整ring3隔离已实现。

### 3.2 TSS与栈切换

- 只支持GDT中的32位TSS描述符(available type=9可被LTR装载,busy type=0xB只可是当前TR缓存的类型)。LTR源检查顺序: 源选择子为空/非GDT/越GDT limit或描述符present=0报#NP(源选择子&~3); 非32位available TSS(type!=9,含type=1的16位TSS、已是0xB、调用门等)报#GP(源选择子&~3); 32位TSS limit<0x67报#TS(源选择子&~3)。均不写GDT、不提交TR。通过后按现有做法把GDT描述符busy位(9->0xB)置1并等写完成,成功才提交TR选择子/base/limit/缓存;失败不提交。已加载TR用tr_sel表示当前隐藏TR选择子。旧测试若用短TSS或16位TSS做合法LTR路径,须改为#TS/#GP新期望并在报告列出。
- 仅当软件INT目标为更内层(4A即CPL3到DPL0)时经TSS切栈。要求TR有效、当前TR缓存为32位available/busy TSS(type9/0xB)且limit>=0x67,否则#TS(tr_sel&~3),不写任何栈。
- 从`tr_base+4`取ESP0、`tr_base+8`取SS0。SS0须非空、RPL=0、GDT索引有效、present、可写数据段、DPL=0,否则#TS(ss0&~3)或#TS(0)(空选择子),不写任何栈。
- 新栈容量在发第一笔写之前检查: ESP0>=20且`ESP0-1<=SS0.limit`(32位栈,base按现有段缓存处理;4A无分页,不考虑页故障)。不满足报#TS(ss0&~3),用户旧栈与新栈均不得出现半帧。
- 成功时一次性提交: 新SS=SS0,新ESP=ESP0-20,新CPL=目标DPL0,CS缓存为门目标;旧SS(零扩32)、旧ESP、EFLAGS、旧CS、返回EIP依次位于`ESP0-4, -8, -12, -16, -20`(即内存低地址起EIP,CS,EFLAGS,ESP,SS)。无错误码压栈。旧用户栈内容、旧ESP与用户寄存器不被修改。
- 交付失败(门非法、目标非法、TSS/SS0/容量非法)必须在第一笔栈写之前判定;失败时CPL/GPR/段缓存/EFLAGS/EIP均不变、无该INT的提交trace,再按异常投递#TS/#NP/#GP。若异常投递自身失败,沿用现有#DF升级/停机。

### 3.3 INT n门规则与错误码

- 适用保护模式软件INT n(含INT3/INTO同一软件门路径,单步/溢出语义沿用已有测试)。32位门须present、type=0xE中断门或0xF陷阱门;16位门/任务门视为非法门。门DPL必须>=当前CPL(CPL3只能调用DPL3的0xEE/0xEF门)。目标为非一致可读代码段,DB=1,present且在GDT限内;**4A只支持目标selector.RPL=目标DPL=newCPL的(0,0)或(3,3)组合**;除此之外的组合(如RPL0指向DPL3段)即使DPL<=CPL也报#GP(target&~3)。4A跨特权支持CPL3经门到DPL0/RPL0目标;ring0同层原目标DPL0继续工作,不会经中断门降到ring3。
- **统一修正经门交付的门级错误码**: 门不存在报#NP((vector<<3)|2|ext),门类型/门DPL/向量越界等门级违规报#GP((vector<<3)|2|ext);其中IDT位固定为1,ext=1仅用于来自可屏蔽外部IRQ引脚的向量,ext=0用于软件INT/INT3/INTO及同步异常(它们不是外部硬件事件)。例如INT 0x80门不存在报#NP(0x402),旧实现0x802是非标准双倍索引;外部IRQ向量v的门违规报(v<<3)|3。软件INT与同步异常的交付失败升级规则(#DF等)保持,外部IRQ交付失败若升级为#DF则其错误码为0。目标选择子(目标CS/SS/TSS)违规不带此IDT格式,分别按目标选择子&~3报#NP/#GP/#SS/#TS。4A必须把软件INT和硬件异常/外部IRQ共用的门错误码生成统一,旧自测只更新确有错误码变化的期望并逐条列出依据。
- **门检查优先级**(便于唯一golden): 先判向量/描述符是否越过IDT limit报#GP(gatecode); 再present=0报#NP(gatecode); 再非32位中断/陷阱门报#GP(gatecode); 再门DPL<CPL报#GP(gatecode); 这些都先于任何目标读取或栈写。之后目标CS按 null或越GDT limit报#GP(target&~3), GDT描述符present=0报#NP(target&~3), 再类型/DB/DPL/RPL不等于newCPL报#GP(target&~3)(非GDT归入#GP)。#NP仅用于present=0,其余目标违规为#GP。
- 目标CS DPL<CPL时新CPL=目标DPL,IF/EFLAGS提交规则: 中断门0xE清IF,陷阱门0xF保持IF;两类都清TF与NT(保留其余现有EFLAGS写掩码`0x7FD5`内位)。IF从0变1(如ring0 IRETD返回用户或同层)沿用现有STI一指令中断阴影。
- 失败时INT指令不提交,保存的返回EIP为INT指令起始;门DPL不足不得先写栈。

### 3.4 IRETD外层返回(4A核心)

- 保护模式32位IRETD(无66前缀)在当前SS:ESP依次弹EIP、CS、EFLAGS;若CS.RPL>当前CPL为外层返回,再弹newESP、newSS五个双字。当前栈只读探测,ESP只在最终提交时增加20。
- 4A外层只允许当前CPL0返回RPL=DPL=3非一致可读代码段(DB=1、EIP<=CS.limit);newSS须RPL=DPL=3、present、可写数据段且newESP<=SS.limit。目标CS=0报#GP(0),否则CS描述符not-present报#NP(CS&~3),其余CS违规(RPL/DPL/类型/DB/越限)报#GP(CS&~3);newSS=0报#SS(0),非空SS的present/可写/RPL/DPL/newESP越界全部报#SS(SS&~3)。判定顺序先CS后SS,外层帧先全部只读校验完再写。所有错误均不得改变CS/SS/ESP/EIP/EFLAGS/CPL,不得只提交半帧。
- 成功时一次性提交CS/SS选择子与缓存、EIP、ESP=newESP、EFLAGS、CPL=3。EFLAGS特权过滤按**IRET开始时的旧CPL**判断: 外层返回时旧CPL=0,IF按弹出映像可写,IOPL仅旧CPL0可写。重装已提交后若IF由0到1,挂一指令阴影。
- CPL3同层IRETD只弹三槽;目标CS规则为CPL3非一致可读代码: CS=0报#GP(0),not-present报#NP(CS&~3),CS.RPL!=3或DPL!=3或类型/DB/EIP越限报#GP(CS&~3)。IF仅在旧CPL<=旧EFLAGS.IOPL时按弹出映像写,否则保留原IF;IOPL仅旧CPL0可改,CPL3即使IOPL=3也不能通过IRETD改IOPL。失败无部分提交。
- 保护模式16位IRET(操作数大小16的CF)在4A明确不支持: 报#UD且不提交任何状态(实模式既有16位IRET行为不变);原保护模式若有用例依赖16位IRET须改为32位IRETD或按新契约更新期望。

### 3.5 标志与特权检查

- CLI/STI: 保护模式CPL>IOPL时#GP(0),IF不变;CPL<=IOPL时CLI清IF,STI置IF并挂阴影。实模式行为不变。
- POPF/POPFD: 保留现有实模式/CPL0写掩码;保护模式CPL>0时IOPL字段不可改,当前CPL>当前IOPL时IF不可改,均静默忽略而非#GP;其余允许位正常写。CPL0可改IOPL/IF。IF 0->1挂阴影。
- HLT: CPL!=0报#GP(0),不进入停机。IN/OUT: 保护模式CPL>IOPL或CPL>0且IOPL<3时#GP(0)(4A无I/O位图,一概拒绝);无I/O握手、无副作用。CPL0且IOPL>=CPL仍允许。
- MOV CR0-4/DR、LGDT/LIDT/LLDT/LTR/CLTS/INVLPG/RDMSR/WRMSR在CPL>0时报#GP(0)且无副作用。SMSW非特权保持可读;LMSW按特权指令CPL0限制。4A不实现TF单步、AC/ID、VM86、I/O位图与SYSENTER。
- 数据段装载(DS/ES/FS/GS): 非空须present且可读,且max(CPL,RPL)<=DPL;特权不足#GP(sel&~3),不存在#NP(sel&~3),失败不改变原段。SS装载须RPL=DPL=CPL、present、可写;失败#SS(sel&~3)或空#SS(0),不提交。现有CPL0错误码/优先级测试保持。

### 3.6 4A必须新增的自测(独立脚本,输出可核对trace)

1. ring0构造帧IRETD进入ring3,断言CS=0x1B、SS=0x23、EIP/ESP/EFLAGS正确,用户ALU/访存提交。
2. 三次以上int 0x80: 0xEE中断门清IF、0xEF陷阱门保IF;handler断言ring0 CS=0x08/SS=0x10/ESP=ESP0-20与五槽帧字节逐一等于期望;参数经EAX传回并经IRETD恢复用户态;返回后用户栈内容未变。
3. ring3在IOPL0下CLI与STI各自#GP(0),由ring0 #GP处理器递送并IRETD返回,IF未变;IOPL3下CLI/STI成功且STI一指令阴影有效。
4. POPFD在ring3 IOPL0下改CF/ZF成功、IF/IOPL不变;IOPL3下IF可改而IOPL不变;CPL0可改IOPL。CPL0外层IRETD在IOPL0下把IF恢复为1(证明按旧CPL判权),CPL3同层IRETD在IOPL0下不能把IF从0改1。IOPL3用户态IRETD可将IF置1且挂阴影。
5. 负例: INT 0x81的DPL0门从ring3调用->#GP(0x40A);INT 0x82不存在->#NP(0x412);坏目标CS缺失->#NP(sel norm),类型/特权非法->#GP(sel norm);每个失败INT不改用户ESP/CS/SS/EFLAGS,用户栈哨兵保持,再由合法#GP/#NP ring0 handler收尾并返回。
6. ring3 IN/OUT/HLT/CLI/STI/LLDT/LTR/LGDT/INVLPG/MOV CR等被#GP(0)拒绝且无副作用;ring3加载ring0 DS=0x10或SS=0x10分别#GP(0x10)/#SS(0x10),原DS/SS保留;加载0x23/0x33合法用户数据成功;非present用户段按#NP/#SS。
7. TSS负例(可在隔离testbench观察首故障与#DF/停机): 未LTR、短limit、SS0空/不可写/非0特权、ESP0<20或>SS0.limit分别得到#TS(tr_sel)或#TS(ss0);用户旧栈与新栈哨兵均无部分帧。LTR短limit本身#TS且TR未变。
8. 原23项回归全部通过(protected_smoke/ext_irq等仅更新3.3/3.5明确改变的错误码期望),lint PASS;新增用例还应核对同步异常门不存在与外部IRQ门违规的ext位差异;输出新增脚本实跑日志、冻结新快照哈希交独立复跑。
9. 上述3.2-3.4冻结口径的补充定向: LTR非present->#NP、type=1/0xB/代码段->#GP、短limit->#TS且不改GDT/TR;软件INT门目标RPL/DPL组合不匹配->#GP(target&~3);外层IRETD坏CS/坏SS的逐字段错误码与失败后CS/SS/ESP/EIP/EFLAGS/CPL不变;CPL3同层IRETD坏CS错误码;保护模式16位IRET->#UD无提交。独立验证模型以本文件更新后的文字为准。

## 4. 风险与停止条件

- 最大风险是中断交付先写后验导致半提交和错误优先级混乱。4A任何新栈写之前必须先完成全部校验,把暂存结果只在最终一次提交。
- 第二个风险是把“ring3自检可调用INT 0x80”宣传成Linux可运行。4A没有分页、外部时钟抢占、页故障、C库/ELF加载,离真实Linux仍有4B及4C。
- 若实现中发现需大改译码器/存储引擎才能保证提交边界,先冻结小步可证明的失败用例与设计说明,不降低验收或把失败写成通过。
