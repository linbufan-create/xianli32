# 星璃核 C190 异常语义调研：#PF / CR2 与多写栈指令部分完成现场

日期：2026-12-19  
调研对象：Intel SDM、Intel 官方文档变更记录、LKML / Xen-devel / KVM 历史记录、Linux 官方源码镜像（`torvalds/linux` master，读取时为 7.4.0-rc7）。  
限制：本次只做只读资料调研，没有在真实 x86 硬件或星璃核 RTL 上运行实验，没有修改 RTL、内核或测试。报告只区分“规范原文”“二手硬件报告/源码机制”“推断/未核清”，不把源码或论坛结论冒充 Intel 规范。

证据标识：

- **[手册]**：Intel 手册或官方文档原文。优先 Intel 托管；镜像只作检索副本。
- **[强二手]**：Linux/KVM/Xen 维护者提交信息、邮件列表中的硬件观测或代码机制，可说明真实系统行为和依赖，不等于架构规范。
- **[弱二手]**：论坛讨论、检索摘要。
- **[推断]**：由上述证据推出，未经实测。
- **[没核清]**：本次检索不足以下结论。

---

## 1. #PF 的 CR2 定义：跨页写应报哪一个地址

### 1.1 手册明确说了什么

Intel SDM Vol.3 对 Fault 的一般定义（镜像 [asmcourse Vol.3A/3B/3C/3D](http://asmcourse.cs.msu.ru/wp-content/uploads/2022/01/325384-sdm-vol-3abcd.pdf) 检索片段 #46/#51；同文可在 [博洛尼亚大学镜像 Vol.3A](https://www.cs.unibo.it/~ghini/didattica/archcomp/SELEZIONE_IA-32%20Volume%203A%20System%20Programming%20Guide.pdf) 查到）：

> "When a fault is reported, the processor restores the machine state to the state prior to the beginning of execution of the faulting instruction. The return address (saved contents of the CS and EIP registers) for the fault handler points to the faulting instruction, rather than to the instruction following the faulting instruction."

`#PF` 条目的错误码说明（[Felix Cloutier 第三方镜像，当前 SDM 指令参考](https://www.felixcloutier.com/x86/enter)；`#PF` 自身在 Vol.3 异常参考）指出它是 fault，并向 handler 提供错误码，其中 write 位等描述访问类型。

CR2 的传统定义，在 [old Intel IA-32 手册复制页（manualsdir，二手复制老手册，仅佐证措辞）](https://www.manualsdir.com/manuals/129204/intel-ia-32.html?page=228) 为：

> "The processor loads the CR2 register with the 32-bit linear address that generated the exception. The page-fault handler can use this address to locate the corresponding page directory and page-table entries."

同页脚注：

> "Processors update CR2 whenever a page fault is detected. If a second page fault occurs while an earlier page fault is being delivered, the faulting linear address of the second fault will overwrite the contents of CR2 (replacing the previous address)."

这些原文明确的是：**CR2 保存引发此次 page fault 的线性地址，是缺页处理程序查找页表项的输入，且 #PF 交付前的嵌套故障可以覆盖它。**

### 1.2 手册有没有规定“跨页多字节访问失败时，CR2 是操作数起点还是失败页地址”

本次**没有检到** Intel SDM 明文写出以下规则：

- 多字节写从可访问页 A 跨入不可访问页 B 时，CR2 必须等于原操作数的起始字节地址；
- 或者必须精确等于页内第几个字节。

因此对“Intel SDM 是否逐字节明确”的结论是：**一般定义明确，跨页细粒度选择规则本次未检到明文；不能把某个实现契约写成手册明文保证。** 这是“本次检索未找到”，不是证明手册绝对不存在此类句子。由于本次未下载整本当前 SDM PDF，而只检索镜像片段和官方在线文档，需保留这一点不确定性。

### 1.3 强二手机制证据：故障页，而不是操作数起点

**KVM 历史提交**，Avi Kivity，2007-10-28，`c7e75a3db4ecd952e7a5562cea1b27007bf0c01c`，["KVM: x86 emulator: don't depend on cr2 for mov abs emulation"](https://github.com/torvalds/linux/commit/c7e75a3db4ecd952e7a5562cea1b27007bf0c01c.patch)：

> "if an instruction accessed misaligned data that crosses a page boundary, and if the fault happened on the second page, cr2 will point at the second page, not the data itself."

提交同时说明早期 real-mode / FlexPriority 路径可能没有可用 CR2，所以 KVM 模拟器不能总靠 CR2 反推原始数据地址。这是**真实硬件行为改变模拟器设计**的直接源码证据，级别为强二手，不是 Intel 规范。

**Xen-devel 2017-10 线程**，Andrew Cooper 与 Jan Beulich 等，[msg01365 归档](https://lists.xen.org/archives/html/xen-devel/2017-10/msg01365.html)。讨论 AVX/AVX512 masked `VMASKMOV` 一类页边界访问：

- Jan Beulich 描述：CR2 "would point to the start of the page instead of the element being accessed"。
- 对 Haswell 的观测：若 fault 在后面的高页，且低页有 enabled access，"CR2 holds the address of the last byte of the overall range (even if the highest mask bit is clear)"；否则 "the address of the lowest byte actually being accessed"。
- AMD 报告的 Dinar 行为："CR2 always points at the lowest byte of the actually accessed field(s) on the page causing the fault"。
- Andrew Cooper："I am not aware of any statement in any of the vendor manuals which confirms the atomic properties, or declares the behaviour as implementation defined." 同时指出对 guest demand paging 而言只要 CR2 指向正确的 4K frame 就能工作："So long as CR2 points to the correct 4k frame, demand paging will work inside the guest."

这组证据的价值是双重的：

1. 厂商实现会让 CR2 指向**真正发生故障的页内元素**，而不是被中断的整条长访问的起始地址。
2. 复杂 masked 指令的“部分写可见性/原子性”没有在手册中清楚规定，且 Intel（Haswell 样本）与 AMD 报告并不完全一样。**不能把 masked 指令的精确页内规则无条件外推到普通 `MOV`、`PUSH`、`PUSHAD`、`ENTER`；也不能用普通 store 的直觉替所有指令立规。**

### 1.4 对本核的判断

- 若跨页写先在页 A 做了可写访问，再在页 B 触发保护/缺页，则**将 CR2 报到故障页一侧（目前是首个失败对齐单元基址）有强二手机制支持，比报到操作数起始字节更接近真实 x86 与 Linux 的期待**。
- 对普通整数 store，精确到“故障页内首个不可访问字节/元素”是合理的可披露实现契约；对带 mask、REP、字符串、多写栈等复合指令要单独定义。手册不足以保证所有指令页内字节地址完全一致。
- 需注意：报告不宣称“Intel SDM 明确规定跨页写 CR2 必须是第二页基址”。准确措辞应为：**SDM 只给一般定义；真实硬件和 KVM/Xen 维护者报告显示 CR2 落在真正出错的页内访问，而非原始操作数起点。**

---

## 2. ENTER / PUSHAD / PUSHA：Operation、Exceptions、部分写栈与 fault precision

以下指令参考来自 [Felix Cloutier ENTER](https://www.felixcloutier.com/x86/enter) 与 [Felix Cloutier PUSHA/PUSHAD](https://www.felixcloutier.com/x86/pusha:pushad)，它是 SDM 指令参考的第三方 HTML 镜像。语义摘要用于核对，关键句保留英文。

### 2.1 ENTER

**Description 关键句：**

> "The ENTER instruction causes a page fault whenever a write using the final value of the stack pointer (within the current stack segment) would do so."

这说明 ENTER 不只是“若干次 push 后改 ESP”。它还会探测**最终栈指针值所在页面**是否可写；即使展开 0 字节分配或其他操作已经完成，最终写探测也可能出错。

**32-bit Operation 的结构：**

```text
Push(EBP)
FrameTemp := ESP
if nesting > 1:
    循环：EBP := EBP - 4
          Push([EBP])
Push(FrameTemp)              ; 保存调用者栈帧指针
CONTINUE:
EBP := FrameTemp
ESP := ESP - AllocSize
```

外层可带 OperandSize/AddressSize 前缀，实际 push 宽度随属性变化。关键点是：**嵌套层会逐个 push 多个旧 EBP，最后还要写入 FrameTemp，并减一个任意大小的 AllocSize。**

**Protected Mode Exceptions 原文：**

> `#SS(0)` If the new value of the SP or ESP register is outside the stack segment limit.  
> `#PF(fault-code)` If a page fault occurs or if a write using the final value of the stack pointer (within the current stack segment) would cause a page fault.

**手册的缺口：** Operation 只写抽象 Push，没有定义 `#PF` 发生在嵌套 push 之间或最终 SP 探测时，哪些已写字节保留、EBP/ESP/FrameTemp 是中间值还是回滚值。异常表只说会出什么异常和最终 SP 写入可触发 `#PF`。

**真实硬件 / Linux 观测：**

LKML 2006-05-12，[Andi Kleen 转述 Tomasz Malesinski 的实测报告（msg 1392）](https://lkml.iu.edu/hypermail/linux/kernel/0605.1/1392.html)：

> "For the long sequence ESP is already changed when it happens. For ENTER the CPU undoes the change before raising the fault. The page fault handler checks the page fault against ESP to catch invalid references below the stack."

Andi 的评论：

> "Handling it like you expect would require to disassemble the function in the page fault handler and it's probably not worth doing that for this weird case."

含义：在所报告的 i386 硬件与 `ENTER $65535,$31` 大分配测试中，故障前 CPU **撤销了 ESP 的改动**，因此 Linux 页故障处理程序用 fault 地址对照 ESP 判断栈增长后，原指令可以重试。这是强二手观测；CPU 型号细节本次没有独立复核，嵌套 push 中间途故障是否同样回滚也未由该句证明。它不是 Intel 的架构保证。

同线程还有 [Bart Hartgers 等回复摘要（msg 2067）](https://lkml.iu.edu/hypermail/linux/kernel/0605.1/2067.html)。Linus Torvalds 同志愿者线程的言论（检索摘要，非正式规范）：`"enter" (and "pusha" etc) instructions are special and magical, because they _will_ decrement the stack pointer atomically if they succeed.` 这是非正式专家观点；不能把 “if they succeed” 截成“故障时也原子回滚”的规范。

**判断：** ENTER 是已有**真实硅片行为报告支持可回滚 ESP、可透明重启**的指令，证据强于 PUSHAD/PUSHA；但仍属强二手，不是手册逐条承诺，且只明确覆盖观测到的大分配路径。

### 2.2 PUSHA / PUSHAD

**Description 原文：**

> "Pushes the contents of the general-purpose registers onto the stack. The registers are stored on the stack in the following order: EAX, ECX, EDX, EBX, ESP (original value), EBP, ESI, and EDI"（32-bit）

> "The value pushed for the ESP or SP register is its value before prior to pushing the first register"

Operation 是显式 8 次（16 位是 AX,CX,DX,BX,SP,BP,SI,DI 八次）：

```text
Temp := ESP
Push(EAX)
Push(ECX)
Push(EDX)
Push(EBX)
Push(Temp)       ; 压入的是递减前 ESP 原值
Push(EBP)
Push(ESI)
Push(EDI)
```

注意 ESP 原值也被写到栈上，作为最终 ESP 的可见恢复依据；但这不规定故障时中间完成了多少次写。

**Exceptions 原文：**

> `#SS(0)` If the starting or ending stack address is outside the stack segment limit.  
> `#PF(fault-code)` If a page fault occurs.  
> `#AC(0)` If an unaligned lock is attempted.  
> `#UD` If the LOCK prefix is used.

64-bit mode 下 `PUSHA/PUSHAD` 是 `#UD`，不适用。手册同样**没有**写“前几个 push 已提交、后面触发 `#PF` 时 ESP 停在何处；saved EIP 是否回指 PUSHAD 以便重试”。

### 2.3 Fault precision 与 Intel 自己的非可重启例外说明

SDM Vol.3 fault 一般定义称恢复机器状态到指令开始前。但 Intel 官方托管的 [Intel SDM Documentation Changes（intel.co.jp，record 929348，官方片段 #65）](https://www.intel.co.jp/content/www/jp/ja/content-details/929348/) 有 NOTE：

> "One exception subset normally reported as a fault is not restartable. Such exceptions result in loss of some processor state. For example, executing a POPAD instruction where the stack frame crosses over the end of the stack segment causes a fault to be reported. In this situation, the exception handler sees that the instruction pointer (CS:EIP) has been restored as if the POPAD instruction had not been executed. However, internal processor state (the general-purpose registers) will have been modified. Such cases are considered programming errors. An application causing this class of exceptions should be terminated by the operating system."

必须精确解读：

- 这是 **POPAD 的 #SS**，不是 PUSHAD/PUSHA 的 `#PF`，不能直接推 PUSHAD 一定如何。
- 它证明 Intel 自己承认“通常叫 fault”不等于每条指令所有状态都可事务回滚；handler 可以同时看到 **CS:EIP 已指回指令**，但通用寄存器/部分机器状态已被修改。
- 它没有授权把每个 fault 都视为部分提交，也不能证明 PUSHAD 在 `#PF` 后必然保留前几次栈写。

### 2.4 PUSHAD/PUSHA 真实硅片部分写行为的证据状态

本次多轮检索没有找到：Intel/AMD 手册明确条款、CPU erratum、或可信裸机实验，能确定 PUSHA/PUSHAD 跨页 `#PF` 后：

- ESP 是回滚到原值还是保留了已成功 push 的次数；
- 已写入的栈槽在故障交付时可见范围；
- 嵌套中断/调试异常、页级权限变化时是否不同。

**结论：没核清，证据不足。** 可行的只是设计推断：若某真实处理器把 Operation 实现为逐个 push 且每个 push 提交 ESP，再在后续 push 缺页，就可能看到部分栈写与部分递减的 ESP，而 saved EIP 仍指同一 PUSHAD；此时透明重跑会再次压入前几个寄存器。反过来，也不能声称真实硬件一定保留部分现场。星璃核采用回滚 ESP 是**可辩护的自选实现契约**，应披露，不应宣传为所有真实 x86 的已证实共同行为。

### 2.5 三条指令的证据强度对比

| 指令 | 手册对故障提交点 | 强二手机制证据 | 寄存器可回滚并透明重启的证据充分度 | 仍不确定 |
|---|---|---|---|---|
| ENTER | 只给 Operation 和 `#PF` 触发条件，包括最终 ESP 写探测 | Linux 2006 实测转述：故障前 CPU 撤销 ESP 改动 | 较强，但仍是二手而非规范；“可重启”有观察支持 | 仅覆盖大分配路径；嵌套 push 中途故障、不同厂商代际是否一致未独立核对 |
| PUSHA/PUSHAD | 只给 8 次抽象 Push 顺序和 `#PF(fault-code)` | 仅一般 fault 定义/NOTE；未得直接硬件实测 | 不足；不能保证部分提交也不能保证全回滚 | 硅片是否保留部分栈写、ESP 中间值、不同 CPU 行为均没核清 |
| 普通单写 PUSH/CALL crossing page | 一条指令一次主要栈写；一般 fault 定义 | Linux 栈增长/重试机制广泛依赖；KVM/Xen 对 store/CR2 的观察 | 对“ESP 指回原值以重试、CR2 在故障页”有较强系统层面支持 | 跨页字节部分可见性、故障变成信号时已写字节是否对 handler 可见未测 |

---

## 3. Linux 32-bit x86（含非 PAE）相关场景

### 3.1 #PF 入口把 CR2 当地址

读取的 [Linux master `arch/x86/mm/fault.c`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/mm/fault.c)：

```c
address = cpu_feature_enabled(X86_FEATURE_FRED) ? fred_event_data(regs) : read_cr2();
```

随后 `do_user_addr_fault(regs, error_code, address)` 把该地址用于 VMA 查找、缺页处理和错误报告。快速路径先 `lock_vma_under_rcu(mm, address)`，找到 VMA 后 `handle_mm_fault(vma, address, flags | FAULT_FLAG_VMA_LOCK, regs)`；没有找到则走 `lock_mm_and_find_vma(mm, address, regs)`。`bad_area_access_error` 等错误路径用 `force_sig_fault(SIGSEGV, si_code, (void __user *)address)` 填报 `si_addr`。`set_signal_archinfo` 写：

```c
tsk->thread.trap_nr = X86_TRAP_PF;
tsk->thread.error_code = error_code | X86_PF_USER;
tsk->thread.cr2 = address;
```

因此从故障入口开始，**address 就是实际需要内核处理的故障地址**，不是可随意替换为原操作数起点的装饰字段。32-bit 非 PAE 同样走 x86 缺页语义；本次没有对非 PAE 配置单独跑内核，结论来自源码机制。

### 3.2 若把 CR2 改成原操作数起点会出什么问题

设用户代码在已映射、可写、已驻留的页 A 末尾开始写入多字节，跨到尚未因栈增长映射的页 B；首次失败在页 B。若 CR2 报 A 内原操作数起点：

1. 内核按 CR2 查 VMA 与 PTE，可能认为 A 已可写且已驻留；`handle_mm_fault` 无需修任何东西就返回。
2. `iret` 重启原指令，再次写到 B，再次 #PF，CR2 又是 A 起点，形成无进展的 fault 循环。
3. 若 A 属于 `VM_GROWSDOWN` 而 B 是 guard/未映射页，内核的栈增长判定也按 `address` 与 SP 的关系进行；错误的 address 可能导致不扩 B，或错误扩到非目标边界。
4. 若 B 是 COW 或 demand-zero，内核应修复的是 B 的 PTE；报 A 不会触发 B 的修复。

这是源码机制推理，未在星璃核实测，但 KVM 提交正是为避免这类错误而记录的硬件差别。相反，报 B 内首个失败访问地址，符合 Linux 的页粒度需求：就算页内偏移与硬件不完全相同，只要落对页，demand paging、栈增长和 COW 都作用在正确页上。Xen 讨论也指出 guest demand paging 只需要正确 4K frame。

### 3.3 Linux 明确支持用户态 ENTER，并把 PUSHA 的特殊栈行为写入提交说明

历史提交 [`21528454f6dd18231ae20102f98aa8f51b6ec1b9`，"i386: let usermode execute the 'enter' instruction"](https://kunit.googlesource.com/linux/+/21528454f6dd18231ae20102f98aa8f51b6ec1b9%5E%21/#F0)（Chuck Ebbert，2006，Linux 官方树镜像的 commit 视图）说明：i386 页故障处理程序检查用户访问低于当前 SP 的栈扩展时预留的 slack 不足，导致用户态 ENTER 被误拦；补丁放宽到足够 `enter $65535,$31`。提交内测试程序连续嵌套 ENTER，然后执行大分配并写栈；提交说明还引用了：

> "The large cushion allows instructions like enter and pusha to work. ('enter $65535,$31' pushes 32 pointers and then decrements %esp by 65535.)"

相关的 x86_64/compat 提交 [`03fdc2c277afdbd217eccd1ce0cfeff77ebd8b77`，"x86_64: enlarge window for stack growth"](https://kunit.googlesource.com/linux/+/03fdc2c277afdbd217eccd1ce0cfeff77ebd8b77%5E%21/#F0) 也把 ENTER 列为理由，把原先很小的栈下探窗口放宽到覆盖 65536 字节再加嵌套 push 的大小，并提及 `compat_sys_kexec_load()` 的栈使用。

结论：**不能说 Linux 不用 ENTER 或“不用管用户态这种指令”。** 内核开发者明确把它当作合法用户态行为来修复支持；普通编译器是否在当前发行版生成 ENTER/PUSHA、哪些用户程序使用内联汇编/PUSHA 或 ENTER，本次没有运行时统计。用户态 fault 若变成信号，进程通常被终止或由应用自己的 handler 接管，但 fault 处理程序必须先能正确判栈增长或报错，这正是 CR2/ESP 语义可能影响的地方。非 PAE 并不豁免这些指令。

### 3.4 内核入口保存现场是否用 PUSHA/PUSHAD/ENTER

对 [Linux master `arch/x86/entry/entry_32.S`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/entry/entry_32.S) 的文本检索：`SAVE_ALL` 宏以逐条 `pushl` 保存寄存器；未检到 `PUSHA/PUSHAD/ENTER` 指令用于该入口保存路径（`enter` 子串命中的是注释或符号名，不能误当指令）。

限定：这是对关键入口文件的定点检查，不是全内核/全编译产物穷尽审计，也没有运行时计数；不能把“未发现”写成“Linux 全树绝无”。编译器通常也避免多写栈字符串指令，但本次不据此断言所有发行版二进制都没有。

### 3.5 `copy_from_user` 的 REP MOVS：异常表修复，不靠透明重启整条指令

Linux 内核访问用户内存是受控例外。读取的当前相关源码：

- [`arch/x86/lib/copy_user_64.S`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/lib/copy_user_64.S)（当前 master 存在）：`rep_movs_alternative` 注释写明输出 `rcx` 为 uncopied bytes or 0；`rep movsq`、`movb/movq` 等 user access 点挂 `_ASM_EXTABLE_UA`，fault 跳到 fixup label 计算未拷贝字节。大长度路径也可能直接走 `rep movsb`（ERMS）或替代实现。
- [`arch/x86/lib/usercopy_32.c`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/lib/usercopy_32.c)（当前 master 存在，约 10 KB）：`__clear_user`、`__copy_user_intel`、`__copy_user` 等带大量异常表项 `_ASM_EXTABLE_UA` 与 `_ASM_EXTABLE_TYPE_REG(..., EX_TYPE_UCOPY_LEN...)`，fault 后在 fixup 中返回未完成长度。
- `arch/x86/lib/copy_user_32.S` 在当前 master raw 访问 HTTP 404，说明不能按旧教材文件名引用；32 位相关实现分布在上列源码中。[`arch/x86/include/asm/uaccess_32.h`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/include/asm/uaccess_32.h) 也存在。

机制结论：`copy_from_user` 内若 REP MOVS 跨页缺页且地址无效，内核通常由异常表转换到 fixup，返回 `-EFAULT`/未拷贝字节，由调用者决定是否再试或报错；**它不要求处理器必须把整条 REP 指令回滚到原计数后透明重启才算成功**。部分完成是需要被正确报告的常规结果，fixup 本身也会利用剩余计数。这里的“通常”涵盖内核受控 uaccess 路径，不代表用户态任意 REP MOVS 的架构可重启性已实测。

相关风险级别：**内核 usercopy 对“多写栈指令部分提交”这一具体差异大概率不敏感，但这是源码机制判断；本次没有在星璃核运行 Linux 验证。** 对 CR2 页地址仍然敏感：异常表只在被访问的无效地址触发内核 fixup；若访问第一页可写、第二页为有效用户页但需 demand paging，故障应落第二页由 mm 修复。若第二页本身就无效，无论 CR2 是首字节还是页内首失败偏移，页错误处理都走到同一页级判断/fixup；失去页内精确偏移影响的是报告给用户或内核日志的地址精确度，而非页级修复目标。

### 3.6 用户栈增长、单条 PUSH/CALL 跨页与 COW

这是 Linux 最常见、也最直接相关的路径：

- 用户态 `push`、近 `call` 会把 ESP 减 4（或压更多字节）并向新 ESP 写。ESP 可能已跨入未映射的 guard 页，写操作则跨过页边界。Linux 依赖 `#PF` 的 address 判断是否在用户栈允许的 slack 内进行 `VM_GROWSDOWN` 扩展，然后再试指令。
- 星璃核若对单条 PUSH/CALL 在故障时回滚 ESP、将 CR2 报到失败页，再试一次时才会重新递减并写。内核扩展对页后，重试成功；这与 ENTER 报告的硅片行为及 Linux 栈增长模型一致。
- 若故障最终成为 SIGSEGV（越界、无权限等），saved EIP 应指 faulting instruction，ESP 与用户可见的通用寄存器状态决定 signal handler 看到的现场。星璃核若回滚 ESP，则 handler 看到“指令尚未执行”的 ESP；若某真实 CPU 对某多写指令保留部分 ESP，则语义可能不同。目前没有找到应用依赖 PUSHAD 部分提交状态的可信证据，但也没实测其影响。
- COW：第一次写只读的 COW 页会 #PF，内核复制/改 PTE 后重启指令。跨页写若第一页已有可写映射、第二页是 COW，则 fault 应在第二页；报对页才能解除正确页的写保护。已完成写入第一页的字节一般可被重写成相同值，但 fault 转信号时是否可见这些部分内存结果是另一个未实测细节。

**风险归类：用户态普通 PUSH/CALL 的跨页/栈增长/COW 是核心兼容路径，CR2 正确页定位属于高关注、需实测；当前“CR2 报失败页、ESP 回滚”方向与 Linux 期待相容。真实硬件跨页 store 的字节可见性/成信号后的部分内存状态属于潜在影响点，不能仅凭源码说影响小。**

### 3.7 Signal frame、ptrace 与 si_addr 对 CR2 精度的依赖

- **Signal frame 构造**：`arch/x86/kernel/signal_32.c` 的 `__unsafe_setup_sigcontext32` 把 `current->thread.cr2` 保存进用户 signal frame 的 `sc->cr2`；ia32 frame 构造在保存现场时用该字段。`__setup_rt_frame`/`ia32_setup_frame` 对用户栈 frame 写入失败返回 `-EFAULT`；`arch/x86/kernel/signal.c` 中 `signal_setup_done` 的失败路径触发 `force_sigsegv`。这说明若故障转换/压信号帧本身触发新的 #PF，`thread.cr2` 会被新故障覆盖；同时任何压用户栈 frame 的跨页写若语义不对，会把“本应投递 SIGSEGV”变成二次 SIGSEGV。星璃核的普通单写回滚模型应保证 signal frame 压栈失败能正确报错、不丢原现场。
- **ptrace**：`arch/x86/kernel/ptrace.c` 本次查看的通用寄存器 regset（`REGSET32_GENERAL` / `genregs32_get` 等）转储 `pt_regs` 通用寄存器，不是 CR2 的通用导出；未发现 ptrace 通用接口依赖 CR2 页内字节偏移。调试器单步/信号注入关心 saved EIP、ESP、EFLAGS 等是否与“指令重启还是部分完成”一致；多写栈若部分提交而 saved EIP 仍指指令会令调试者和内核的现场解释更困难。这里仅检了通用 regset 路径，不断言所有厂商特定 debug 接口。
- **si_addr**：#PF 送给进程的 `SIGSEGV`/`SIGBUS` 的 `si_addr` 来自上面的 fault `address`，也就是 CR2 语义下的页内首失败偏移或对齐单元基址。页级 demand paging/COW 不依赖页内偏移精确；应用若在自定义 SIGSEGV/SIGBUS handler 中按 `si_addr` 做越界诊断、栈探测、JIT/GC 指针识别或硬件异常模拟，则看到的是核报告的精确地址。报“首个失败对齐单元基址”而非首字节，可能让这类诊断/模拟看到对齐后的地址；这是**潜在影响点、需按目标应用实测**，没有证据说常见 Linux 发行版启动依赖它。把 CR2 改成操作数起点则会让 `si_addr` 指向本可访问的前一页，既误导 handler，也可能让内核缺页路径不进展，危害更实质。

---

## 4. 修正方案评估

### 4.1 跨页写的 CR2

| 方案 | 与手册/硬件证据关系 | 系统兼容性 | 建议 |
|---|---|---|---|
| 保持“首个失败对齐单元/故障页地址” | 手册未逐字节规定；KVM/Xen 支持 CR2 指真实故障页内元素而非操作数起点 | Linux mm 按页修复可进展；若单元是失败页首地址，页内 offset 丢失但页级正确 | 作为主行为保留。不要改为操作数起点。建议文档称“本次访问首次失败的页/对齐单元地址”，不要宣称 Intel 明文保证逐字节一致 |
| 改为原操作数起始地址 | 与 KVM 所述真实硬件相反，也无手册依据 | 可能导致缺页处理作用到已可访问前页、无进展重试或错误栈判断 | 不推荐。除非是独立可选研究模式且明确不兼容标准 OS 重试期待 |
| 精确到故障页内首个失败字节 | 普通 store 与 KVM/Xen 描述一致；复杂指令/跨边界对齐元素是否都这样未由手册保证 | 对 Linux 页级修复无必要但可提高 si_addr 诊断质量 | 可选改进；在简单普通整数写路径容易做则做，并披露故障页内元素粒度/对齐契约，避免过度承诺 |

结论不是“改成操作数起点符合手册”，也不是“当前页地址就是 Intel 规定”；正确落点是：**保留故障页方案有更强真实系统证据，把原子/部分写/页内精确粒度写成本核自选契约并披露。**

### 4.2 多写栈：保留回滚 + 披露、逐指令按手册、双模式

| 方案 | 成本 | 收益 | 风险/限制 | 推荐度 |
|---|---|---|---|---|
| A. 保留现有事务式回滚：所有多写栈在 #PF/#SS 时 ESP/暂存内部值恢复，saved CS:EIP 指原指令，异常帧压回滚后的栈 | 最低，已实现；重点补文档、验证矩阵和断言 | 重试模型干净；与 Linux 对 ENTER 的硬件观测和普通 PUSH/CALL 重启期待相容；避免“帧压在被部分递减的栈上”导致恢复更复杂 | PUSHAD/PUSHA 与未观测到的硅片行为不能宣称完全一致；若未来某真实程序反而依赖部分提交，需要专门兼容 | 默认推荐 |
| B. 逐指令严格按手册/硅片行为 | 很高：需为 ENTER 各嵌套层、最终 ESP 探测、PUSHA/PUSHAD 每次 push 定义精确提交点；需要 silicon ground truth；要验证部分提交时 saved EIP 仍指指令、ESP/寄存器中间值、异常帧压在哪里、handler 返回如何处置 | 若目标是硬核逐指令周期/异常兼容或研究芯片怪癖，有学术价值 | 手册对 PUSHAD/PUSHA 部分提交没有明文，完全“按手册”不可落地；按某颗 CPU 拟合也可能与别代不同；会让标准 OS 的透明重启假设失效，必须同时定义 OS/软件如何清理部分写；验证成本数倍且可能引入新缺陷 | 当前证据不足，不建议作为默认主线 |
| C. 双模式（默认回滚；可配置部分提交/兼容模式） | 中高：两套状态机或提交控制、两个模式各自验证、文档和测试覆盖相乘；若运行时切换还要保证配置不改普通指令路径 | 研究/测试可对照；未来若发现具体硅片证据或真实程序依赖可启用 | 没有证据显示当前目标软件需要 PUSHA/PUSHAD 部分提交；提前增加模式只会增加维护面和“模式差异即 bug”的风险。ENTER 单独已有回滚报告支持，无需为它对所有指令开双模式 | 仅当出现明确硬件实测数据或实际软件兼容需求时再做；可先加可观测性而非改变架构状态 |

把“部分完成现场”完全模拟成“已压的槽保留、ESP 停在中间”还有一个系统级难题：异常入口硬件需要把异常帧压到某个栈。若它使用当前中间 ESP，frame 会压进部分完成的用户栈区域，和用户写入重叠，后续 `iret`/signal 解释复杂；内核通常用 TSS/IST 或从 ring3 切 kernel stack 才缓解，但返回时 ESP 是中间值，saved EIP 仍回指 PUSHAD，会继续执行剩余 push 而把原指令重做。若某 OS 期待“故障即终止进程”，则也许只需保存现场；但 Linux 栈增长场景期待可重试，所以部分提交不能无配套契约地塞进现有异常模型。反之，选择回滚的代价只是对尚未观测到的硅片细节不完全一致。

### 4.3 建议的验证与披露（不做实测，仅列后续项）

1. 在星璃核 RTL 增加定向测试：跨页写第一页可写/第二页缺页、第一页缺页、第二页只读/COW、跨三页；核对 CR2 落在失败页内、saved EIP、ESP、错误码和两次缺页重试。
2. 对 ENTER 分别测试 nesting=0/1/多、AllocSize=0/跨页/大于一页、最终 ESP 探测失败、嵌套 push 中途失败；记录所声明 ESP 回滚/部分栈写规则。
3. PUSHA/PUSHAD：让八个 push 分别成为首个跨页失败点，测试 ESP 原值槽、部分内存、CR2、saved EIP、异常帧放置；文档明确这是实现契约，非已验证硅片规范。
4. 真机对照（若允许）：选 Intel 与 AMD 32-bit 环境，用带自定义 #PF handler/信号与调试器观察 PUSHAD 各失败位置。没有这一步，不把 PUSHAD/PUSHA 结论升级为硬件事实。
5. Linux 32-bit 非 PAE 实跑：ENABLE 用户态 ENTER/PUSHA 小测试，栈增长、COW、signal frame、`copy_from_user` 故障注入；在没有结果前只报告“机制上相容/潜在风险”，不报告“影响小”。

---

## 5. 仍不确定项和最强证据入口

仍不确定：

- 当前完整 Intel SDM 是否有本次未检索到的页内 CR2 精确规则；本报告只断言“本次未检到明文”。
- PUSHA/PUSHAD 真实硅片跨页 `#PF` 的 ESP/内存部分提交行为、不同厂商/代际差异。
- ENTER 除大分配最终探测故障外的嵌套中间 push 故障行为。
- 星璃核上 Linux 32-bit 非 PAE 的实际效应；所有 Linux 结论来自源码机制和历史提交，不是本核实测。
- 普通跨页 store 在故障交付瞬间的内存字节可见性、成信号后部分内存状态、复杂 masked/REP 指令的页内精确规则。
- 当前 master 的精确栈 slack 数值本次未完整重核；历史 2006 提交的明确放宽值仅说明机制和历史问题，不应冒充现代 Linux 全部常量。

最强证据链接（按用途）：

1. CR2 在故障页而非操作数起点：[KVM 提交 c7e75a3d 的 patch 与提交说明](https://github.com/torvalds/linux/commit/c7e75a3db4ecd952e7a5562cea1b27007bf0c01c.patch)；[Xen-devel 2017-10-msg01365](https://lists.xen.org/archives/html/xen-devel/2017-10/msg01365.html)。
2. ENTER/PUSHA 指令原文：[Felix Cloutier ENTER](https://www.felixcloutier.com/x86/enter)、[PUSHA/PUSHAD](https://www.felixcloutier.com/x86/pusha:pushad)。
3. ENTER 硬件撤销 ESP 的 Linux 观测：[LKML 2006-05 实测转述 msg1392](https://lkml.iu.edu/hypermail/linux/kernel/0605.1/1392.html)。
4. Intel 对“fault 但部分状态已修改”的官方 NOTE：[Intel SDM Documentation Changes record 929348](https://www.intel.co.jp/content/www/jp/ja/content-details/929348/)（POPAD #SS 例，不是 PUSHAD #PF）。
5. Linux 明确支持用户态 ENTER/PUSHA 特殊栈语义：[commit 21528454f6dd](https://kunit.googlesource.com/linux/+/21528454f6dd18231ae20102f98aa8f51b6ec1b9%5E%21/#F0)；[x86_64/compat 相关 commit 03fdc2c277af](https://kunit.googlesource.com/linux/+/03fdc2c277afdbd217eccd1ce0cfeff77ebd8b77%5E%21/#F0)。
6. Linux 现行页故障/信号机制：[arch/x86/mm/fault.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/mm/fault.c)、[arch/x86/kernel/signal_32.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/signal_32.c)、[arch/x86/kernel/signal.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/signal.c)、[arch/x86/kernel/ptrace.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/ptrace.c)。
7. uaccess 异常表：[arch/x86/lib/copy_user_64.S](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/lib/copy_user_64.S)、[arch/x86/lib/usercopy_32.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/lib/usercopy_32.c)。

---

## 6. 结论摘要

1. **CR2**：Intel SDM 一般定义是保存“引发 page fault 的线性地址”；本次未检到跨页多字节访问必须报操作数起始字节、或页内精确到某字节的明文条款。KVM 提交和 Xen 硬件讨论强有力地说明真实处理器在跨页故障时 CR2 指向**实际出错的页内访问**，而不是原数据起点；复杂 masked 指令的具体规则可能依厂商而异。
2. **改成操作数起点不符合现有证据且危险**：Linux mm 会把 CR2 直接用于 VMA 查找、栈增长、缺页/COW 修复及 si_addr；报已可访问的前页可能导致无进展重试或修复错页。建议保留“首个失败对齐单元/失败页”方向，不给它套上“Intel 明文保证”的光环；普通写可在容易时精确到失败页内首不可访问字节，并作为自选契约披露。
3. **ENTER**：手册规定可能因最终 ESP 写入或嵌套 push 发生 `#PF`，但未规定故障后的中间提交点。Linux 2006 年硬件实测转述称 CPU 在大分配触发故障前撤销 ESP 改动，这是强二手证据，支持星璃核当前的回滚 + saved EIP 指原指令方向；嵌套中途故障仍是灰区。Linux 明确支持用户态 ENTER，且历史提交也明确把 PUSHA 的特殊栈需求写进去，不能说 Linux 不用、无影响。
4. **PUSHA/PUSHAD**：手册给出了 8 次 push 顺序与 `#PF(fault-code)`，但未规定故障时哪些写已提交；Intel 官方 NOTE 只证明“fault 也可能丢部分状态”的一般可能性，例子是 POPAD #SS，不能直接证明 PUSHAD #PF。真实硅片是否留下部分栈写/中间 ESP，本次**没核清**，因此星璃核回滚 ESP 是合理但应披露的实现选择，不能宣称已完全复刻真实硬件。
5. **Linux 场景分层**：内核 32-bit 入口的 SAVE_ALL 检查未见 PUSHA/PUSHAD/ENTER；`copy_from_user` 的 REP MOVS 由 uaccess 异常表 fixup 报告未拷贝字节，不依赖整条指令透明重启；signal frame/ptrace/si_addr 依赖正确页定位、saved EIP 与现场一致性，页内 offset 更多影响诊断。**用户态 PUSH/CALL 跨页、栈增长/COW、ENTER/PUSHA 是真实的潜在影响点，需在星璃核+Linux 上实测**；不能从源码机制直接下“影响小”结论。
6. **设计取舍**：默认保留事务式回滚成本最低、重试模型最稳，也得到 ENTER 二手硬件观测支持；严格逐指令/双模式成本高、证据缺口大、可能破坏 OS 重试假设。只有获得明确裸机实测数据或真实软件兼容需求后再引入可选兼容模式，并必须配套说明异常帧如何投放、部分写现场如何被 OS 处理。现阶段首选是**行为保持 + 精确文档披露 + 定向 RTL/Linux 实测**，而不是贸然把 CR2 改为操作数起点或默认改为部分提交。
