# 4A 目标代码段检查判定矩阵与限制提案

状态: 2026-12-19 负责人只读判定; 对象为只读候选 `snapshots/xianli32_b4a_cmp8_19e7b351` 的
`rtl/xianli32_core.sv` (SHA256 `FFEB6DAF...427DA6`)。本文不修改快照、验证台或黄金模型。
结论待 lead 与验证侧裁决。4A 尚未通过独立验收, 不能把下文任何"接受"当成 4B/Linux 已完成。

## 1. 盘面契约与 RTL 现状

- [batch4_plan.md](batch4_plan.md) 3.3 在 2026-12-19 02:50 更新的盘面文字已明确:
  "4A只支持目标selector.RPL=目标DPL=newCPL的(0,0)或(3,3)组合; 除此之外的组合
  (如RPL0指向DPL3段)即使DPL<=CPL也报#GP(target&~3)." 同节还限定目标为 GDT 内、
  present、非一致、可读、DB=1、32位中断/陷阱门。3.4 的外层 IRETD 同样限定当前 CPL0
  返回 RPL=DPL=3 非一致可读 DB=1 GDT 目标。
- 因此以 02:50 之后的盘面文本为准, RTL 与"显式限制后的 3.3/3.4"一致, 并非 RTL 偷偷拒绝;
  但若与完整 IA-32 规则或更早的摘要口径 "目标 RPL<=CPL, DPL<=CPL, 4A不完整支持" 对照,
  存在下面第 3 节列出的真实过严拒绝。最严重的一类是门目标选择子的 RPL 位。
- 冻结 RTL 依据: `xianli32_core.sv` S_INTR 4'd4 第 3344-3348 行要求
  `(trpl==0 && tdpl==0) || (trpl==3 && tdpl==3)` 且 `tdpl<=cpl_q`; 第 3357 行记录
  `intr_new_cpl_q<=tdpl`; 第 3530 行把门里的原始 `intr_cs_sel_q` 直接写入 CS。S_IRET
  第 3626-3630 行要求非一致可读 DB1、`trpl==tdpl`, 外层还要求旧 CPL0、trpl=tdpl=3。

## 2. 完整 IA-32 规则摘要(仅列与4A相关部分)

依据: Intel 80386 Programmer's Reference Manual INT/IRET 操作伪码与 Intel SDM 的
TRAP-OR-INTERRUPT-GATE / PROTECTED-MODE-RETURN 描述:
- <https://css.csail.mit.edu/6.858/2022/readings/i386.txt>
- <https://www.intel.com/content/dam/www/public/ijkk/jp/ja/documents/developer/24531904_j.pdf>
- <https://courses.cs.washington.edu/courses/cse451/25wi/documentation/i386/chp17-i3.htm>

中断/陷阱门交付:
1. 门级: 向量越 IDT limit、非中断/陷阱门、软件 INT 时门 DPL<CPL 报 #GP(gatecode);
   门 P=0 报 #NP(gatecode)。gatecode=(vector<<3)|2|EXT。
2. 目标 CS: 选择子非空、索引在描述符表 limit 内; 读描述符; 必须是代码段;
   对非一致代码段要求 DPL<=CPL (DPL>CPL 报 #GP(target&~3)); P=0 报 #NP(target&~3);
   偏移 <= limit。 **INT/INT3/INTO 伪码不检查门目标选择子的 RPL 位**; 选择子的
   RPL(0..3)不是入口资格条件。非一致且 DPL<CPL 走跨特权 TSS 栈切换, 新 CPL=目标 DPL;
   一致代码段或 DPL=CPL 走同层, 新 CPL=旧 CPL。新 CS 的 RPL 应为新 CPL。
   (非一致代码 DPL<CPL 外的同层分支: 非一致 DPL==CPL; 一致代码 DPL<=CPL。)
3. 完整 ISA 还允许 LDT 内目标、16位目标(DB=0)、只执行不可读代码(R=0)、一致代码段、
   DPL1/2 跨特权栈(经 TSS 对应槽)。这些均不是 Linux 常用内核/用户代码段形状,
   但 4A 明确未实现, 见第 5 节正式限制清单。

IRETD:
1. 弹 EIP/CS/EFLAGS; 返回 CS 选择子 RPL<CPL 报 #GP(selector);
   一致代码段 DPL>RPL 报 #GP(selector); 非一致代码段 DPL!=RPL 报 #GP(selector);
   P=0 先/后按顺序报 #NP(selector); 越限 #GP(0/selector)。
2. RPL>CPL 为外层返回, 还要弹 ESP/SS 并做栈检查; 完整 ISA 允许 RPL=1/2/3 的外层返回,
   允许返回到满足 RPL 规则的一致代码段(CPL 变为 RPL), 也允许 LDT/16位等。
3. 对非一致代码段要求 RPL=DPL 是手册规则, 不是过严; 外层 RPL>CPL 也正确。
   过严处只在于 4A 只实现 oldCPL0 -> RPL3 的非一致分支。

## 3. 软件 INT n / 32位中断-陷阱门 判定矩阵

前提: 门存在、P=1、type E/F、32位、保护模式; 软件 INT 已满足门 DPL>=CPL; 目标描述符
present、DB=1、GDT、可读(G=任意对矩阵结论无影响); N=非一致, C=一致。RTL 结果均为
本核 4A 实际; 错误码取 selector&~3。CPL1/2 在本核3.4路径下不可达, 不列执行行。

| 当前CPL | 目标类型 | 目标DPL | 门内目标RPL | 完整IA-32 | RTL4A实际 | 分类 |
|---|---|---|---|---|---|---|
| 0 | N | 0 | 0 | 接受, 同层CPL0 | 接受 | 基本一致 |
| 0 | N | 0 | 1 | 接受, 同层CPL0, CS.RPL规范为0 | #GP(tgt&~3) | **真过严, 最小可复现** |
| 0 | N | 0 | 2 | 接受, 同层CPL0 | #GP(tgt&~3) | **真过严** |
| 0 | N | 0 | 3 | 接受, 同层CPL0 | #GP(tgt&~3) | **真过严; T-PM-007 v0x21即此形** |
| 0 | N | 1,2,3 | 任意 | #GP(tgt&~3), 非一致不允许降权 | #GP(tgt&~3) | 一致拒绝 |
| 0 | C | 0 | 0..3 | 接受, CPL保持0 | #GP(tgt&~3) | 已声明未支持一致段 |
| 0 | C | 1..3 | 任意 | #GP(DPL>CPL) | #GP | 一致拒绝 |
| 0 | N | 0 | 0..3, R=0 | 接受(只执行代码) | #GP(tgt&~3) | 已声明只支持可读(acc[1]=1) |
| 0 | N | 0 | 0..3, DB=0 | 完整ISA支持16位处理入口 | #GP(tgt&~3) | 已声明4A仅32位目标 |
| 0 | N | 0 | 0..3, TI=1(LDT) | 完整ISA可经LDT | #GP(tgt&~3) | 已声明4A仅GDT目标 |
| 3 | N | 0 | 0 | 接受, 跨特权经TSS到CPL0 | 接受(SS0/ESP0切栈) | 基本一致, int0x80形 |
| 3 | N | 0 | 1 | 接受, 跨特权到CPL0 | #GP(tgt&~3) | **真过严** |
| 3 | N | 0 | 2 | 接受, 跨特权到CPL0 | #GP(tgt&~3) | **真过严** |
| 3 | N | 0 | 3 | 接受, 跨特权到CPL0, CS.RPL规范为0 | #GP(tgt&~3) | **真过严, 最小可复现** |
| 3 | N | 3 | 3 | 接受, 同层CPL3 | 接受 | 基本一致, 用户软件中断 |
| 3 | N | 3 | 0 | 接受, 同层CPL3, CS.RPL规范为3 | #GP(tgt&~3) | **真过严** |
| 3 | N | 3 | 1 | 接受, 同层CPL3 | #GP(tgt&~3) | **真过严** |
| 3 | N | 3 | 2 | 接受, 同层CPL3 | #GP(tgt&~3) | **真过严** |
| 3 | N | 1,2 | 任意 | 接受, 跨特权到CPL1/2, 经TSS对应槽 | #GP(tgt&~3) | 4A未实现的真ISA能力(仅CPL0/3) |
| 3 | C | 0..3(<=CPL) | 任意 | 接受, 同层CPL保持3 | #GP(tgt&~3) | 已声明未支持一致段 |
| 3 | C | >3无 | - | - | - | - |
| 3 | N | 0/3 | 任意, R=0或DB=0或TI=1 | 完整ISA可接受(视对应条件) | #GP(tgt&~3) | 已声明限制: 可读/32位/GDT |

真实过严的最小情况可归为同一根因: S_INTR 第3344行对 `trpl==tdpl` 的无条件拒绝。
手册并未要求门目标 RPL 等于 DPL; 本核把一个合法目标当成 #GP。没有发现本核 4A 接受而
完整 ISA 拒绝的门目标组合(错误码优先级另论; 门P=0/type/limit顺序按盘面合同)。

## 4. IRETD 判定矩阵

前提: 保护模式32位 IRETD; 目标描述符 present、GDT、非一致可读 DB1(除注明一致);
外层帧四槽可读等容量/地址条件满足; N=非一致, C=一致。

| 旧CPL | 返回CS.RPL | 类型 | 目标DPL | 完整IA-32 | RTL4A实际 | 分类 |
|---|---|---|---|---|---|---|
| 0 | 0 | N | 0 | 同层接受, CPL0 | 接受(3槽) | 一致 |
| 0 | 0 | N | !=0 | #GP(CS&~3)(非一致DPL!=RPL) | #GP(CS&~3) | 一致拒绝 |
| 0 | 0 | C | 0 | 同层接受, CPL0 | #GP(CS&~3) | 已声明未支持一致段 |
| 0 | 3 | N | 3 | 外层接受, 弹5槽, CPL3 | 接受(外层) | 一致, Linux返回用户形 |
| 0 | 3 | N | !=3 | #GP(CS&~3) | #GP(CS&~3) | 一致拒绝 |
| 0 | 3 | C | 0..3 | 外层返回到一致代码, CPL=RPL=3(手册允许) | #GP(CS&~3) | 已声明4A仅非一致外层 |
| 0 | 1或2 | N | 等于RPL | 完整ISA外层到CPL1/2, 弹5槽 | #GP(CS&~3) | 4A未实现的真ISA能力(仅0->3) |
| 0 | 1或2 | C | <=RPL | 完整ISA外层到CPL1/2 | #GP(CS&~3) | 同上且一致未支持 |
| 0 | 3 | N | 3, R=0 / DB=0 / TI=1 | 完整ISA可接受(条件满足时) | #GP(CS&~3) | 已声明限制 |
| 3 | 3 | N | 3 | 同层接受, CPL3 | 接受(3槽) | 一致 |
| 3 | 3 | N | !=3 | #GP(CS&~3) | #GP(CS&~3) | 一致拒绝 |
| 3 | 3 | C | 0..3 | 同层接受, CPL保持3 | #GP(CS&~3) | 已声明未支持一致段 |
| 3 | 0,1,2 | 任意 | 任意 | RPL<CPL -> #GP(CS&~3) | #GP(CS&~3) | 一致拒绝 |
| 0..2 | >旧CPL | 任意 | 任意 | 外层返回(详见上) | 仅0->RPL3/DPL3 | 明确窄化, 非Linux常用路径 |

IRETD 的 RPL=DPL 要求来自手册, 本身正确; 现有缺口是 conforming/CPL1-2 未实现, 已在
3.4 声明, 不建议在4A内扩展。外层 IRETD 若判定顺序(先CS后SS)与手册不同, 属错误码优先级
问题, 不在本矩阵的接受/拒绝集合内。

## 5. 正式限制提案(方案R)与最小修复提案(方案F)

### 方案R: 把现有窄化写成正式推荐限制条款(不改RTL)

建议在 batch4_plan 3.3/3.4 与验证模型说明中加"4A目标代码段资格窄化条款":
1. 软件 INT/异常门目标只接受 GDT 内、present、非一致(C=0)、可读(R=1)、DB=1 的 32位
   代码段, 且选择子 RPL==描述符 DPL==新 CPL, 只支持(0,0)与(3,3)。
2. 上述范围之外, 即使完整 IA-32 本会接受(例如 DPL0 代码配 RPL3 选择子、DPL3 代码配
   RPL0 选择子、一致代码段、CPL3 到 DPL1/2), 本核4A按 #GP(selector&~3) 拒绝并停机于
   异常交付路径; 不宣称兼容完整保护模式。Linux 常用段不受影响, 理由见第6节。
3. 独立黄金模型对4A必须按该窄化设备规则建模, 不能一边用完整SDM允许又判红;
   应另设"已知偏离"清单, 待后续批次修正时更新。
4. T-PM-007 的 v0x21(0x1B指向DPL0) 在完整SDM是合法目标; 若保留在4A黄金的红灯序列,
   名称应改成"4A窄化契约拒绝"而非宣称通用门失败。它同时会改变后续事件数, 需要验证侧
   重算整条轨迹。

### 方案F: 只修门目标RPL过严(小范围、新隔离目录)

若验证侧愿意把新预期调整为完整规则, 改动本身很小:
1. S_INTR 4'd4: 删除 `trpl==tdpl` 与 `(trpl==0&&tdpl==0)||(trpl==3&&tdpl==3)` 条件;
   保留 present、非一致可读、DB1、GDT、tdpl<=cpl_q、limit检查; 额外只允许
   `tdpl==0 || tdpl==3` (显式拒绝/记录CPL1/2不支持), 对DPL1/2保持 #GP(tgt&~3)。
2. 接受后把目标CS选择子规范成 `{tgt_sel[15:2], tdpl}` (即CS.RPL=newCPL)再用于可见CS/
   同层压栈; 不得把 RPL 位原样带入可见CS, 否则后续同层IRETD会把旧CPL0当外层返回。
3. 保留门DPL检查、错误码selector&~3、内核栈/用户栈原子提交路径不变。新增独立定向:
   ① ring0 int gate目标GDT代码DPL0但选择子RPL3→成功进ring0 handler, CS可见=规范RPL0,
   返回后原CPL0; ② ring3→DPL0目标选择子RPL1/2/3→成功切TSS内核栈进handler, 压栈帧
   返回CS仍是用户CS 0x1B(或测试用户段), handler CS规范RPL0, IRETD回用户; ③ ring3→
   DPL3目标选择子RPL0/1/2→同层成功, CS规范RPL3; ④ 反向负例仍#GP: ring0→DPL3,
   ring0→DPL1/2, ring3→DPL1/2, conforming/只执行/非GDT/DB0; ⑤ 所有旧回归更新受影响期望。
4. 不能影响已通过的CMPXCHG8B原子修复、旧核心/SoC/hotfix/批次2/3自测。需重跑全回归,
   冻结新快照, 验证独立复跑后才能称4A通过。旧19e7b351保持只读不动。
5. 本方案不实现一致段、CPL1/2、LDT目标、16位目标、只执行目标; 这些仍写为已声明限制。

### 负责人建议

Linux 常用路径不依赖RPL错配(见第6节), 功能基线与时间优先可选方案R立即冻结4A文字并继续
4B分页; 但方案F的RTL改动局部且可证伪, 若验证侧愿意同步修订门目标黄金, 建议在进入4B前
用新隔离目录完成, 可显著减少"4A门规则"与真实i386的偏差。无论选哪项, 不可把现在的
RPL错配拒绝称为完整SDM语义, 也不可未经验证就把方案F合并称为4A通过。

## 6. 对 Linux 常用选择子的影响评估

32位 x86 Linux 的典型GDT布局(不同内核版本常量可不同, 但形状一致):
- 内核代码 CS: selector RPL0, descriptor DPL0, 非一致可读32位, 通常0x08/0x60;
- 内核数据 DS/SS: selector RPL0, descriptor DPL0, 可写数据;
- 用户代码 CS: selector RPL3, descriptor DPL3, 非一致可读32位, 通常0x1B/0x73;
- 用户数据/栈 DS/SS: selector RPL3, descriptor DPL3, 可写数据, 通常0x23/0x7B。
门目标(内核入口)用内核CS选择子 RPL=DPL=0; 用户软件中断int0x80的门DPL3、目标内核CS RPL=DPL=0;
硬件中断/异常门DPL0、目标同样RPL=DPL=0; 外层IRETD回到用户CS RPL=DPL=3。TSS ring0 SS0:
RPL=DPL=0; 用户SS RPL=DPL=3。全部命中4A允许的(0,0)/(3,3)且非一致可读DB1 GDT路径。
用户代码段一般可读(0xFA/0xFB含R位), 不依赖一致段、DPL1/2、LDT入口或RPL错配。TLS常用
GDT/LDT数据段经MOV装DS/GS, 不是门目标; 其检查由数据段路径负责不在本矩阵。
因此方案R不构成常见32位Linux启动到用户态/系统调用的已知阻塞; 但4A还缺分页、外部中断从
ring3抢占、I/O位图等, 本评估绝不等于Linux已可启动。
