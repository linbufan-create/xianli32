# PM/IRQ legacy-oracle reconciliation — merged candidate

对象: 只读 `snapshots/xianli32_b4a_cmp8_19e7b351`，core `ffeb6daf7a4771a95d3153f0fe5c9619c3e99df04b976efa68aa50e0f3427da6`。
状态: 对账完成；修订后的独立模型重跑 PM 14/14、IRQ 10/10。未发现新的 RTL 违约；旧红来自过时 oracle/golden，原始红日志保留为历史证据。

## 原始 trace 核实

独立读取 `verification/build/pm_rtl_xianli32_b4a_cmp8_19e7b351/traces/*.log` 与 `verification/build/irq_rtl_xianli32_b4a_cmp8_19e7b351/traces/T-IRQ-009_bad_gate_to_df.log` 的 `E seq vector error has_error saved_eip` 行，并与 `docs/batch4_plan.md` 3.3 对照：

| 测试 | 实际异常事件 | 解释 |
|---|---|---|
| T-PM-007 | E21 vec13 err0x102 saved f05b; E30 vec13 err0x18 saved f067; E39 vec13 err0x1c saved f073; E48 vec11 err0x20 saved f07f; E49 vec8 err0 saved f07f; 后终止 | E21源vector 0x15坏门(非法type)→GP((0x15<<3)|2)=0x102；E30目标RPL/DPL错配→GP(target&~3)=0x18；E39目标TI=1等非法→GP(target&~3)=0x1c；E48源vector 0x23目标present=0→NP(target&~3)=0x20；该派生NP需经IDT11交付但门无效→DF(8,0)，保留saved f07f；后续不再恢复执行。旧golden列9例且用旧门码/误以为仍恢复，已过时。 |
| T-PM-011 | E26 vec0 err0 saved f074; E27 vec11 err2 saved f074; E28 vec8 err0 saved f074; handler到达 | #DE(0)后门交付失败派生#NP(11,2)；IDT8有效则#DF(8,0)交付到handler；frame err=0 saved=f074。初#NP事件不是guest最终交付，不压栈/不跑handler。旧golden只有DE,DF，缺派生NP观测事件。 |
| T-PM-012 | E26 vec0 err0 saved f074; E27 vec11 err2 saved f074; E28 vec8 err0 saved f074; FINAL halted=1 | 与011同前三事件；IDT8无效故#DF无法交付而终止，saved保持f074。旧golden只有DE,DF两条。 |
| T-PM-013 | E26 vec13 err0x402 saved f074; E27 vec8 err0 saved f074 | 汇编映像vector 0x80处是NOP填充0x90909090：P=1,type=0非法门→派生GP((0x80<<3)|2)=0x402；IDT13全0(P=0)→派生NP(gatecode IDT13=0x6A)再升级DF0终端。 |
| T-PM-014 | E26 vec13 err0x402 saved f074; E27 vec8 err0 saved f074; FINAL halted=1 | 与013首两异常同；无有效IDT8故终止。 |
| T-IRQ-009 | E21 vec11 err0x413 saved f05c; E22 vec8 err0 saved f05c | 外部IRQ向量0x82坏门→#NP((0x82<<3)|2|EXT1)=0x413；其交付失败→#DF(8,0)，保留saved f05c。旧irq oracle直接DF(0)漏EXT。 |

说明：设计转述 T-PM-013/014 旧期望0x802/0x402与实际旧金版本可能因打印口径不同；磁盘旧golden首错均0x802。裁决以实际机器码、trace与契约公式为准。诊断文档中“0x90.. type0故非法”已独立用原始trace事件及契约一致确认；生成器实际汇编结果与冻结bin一致，oracle重新生成后事件逐字节匹配验证通过。

## 统一规则与派生 trace 约定

- 门级错误码 `(vector<<3)|2|ext`，IDT位固定1；ext=0用于软件INT/INT3/INTO与同步异常，ext=1仅外部IRQ。门present=0→#NP(gatecode)；门type/保留位/DPL/limit等→#GP(gatecode)。
- 目标违规错误码为`selector&~3`（不带IDT位）：present=0→#NP；类型/DB/DPL/RPL等→#GP。4A冻结契约只允许目标CS `selector.RPL=DPL=newCPL`的(0,0)/(3,3)，拒绝其余为设计契约明确窄化，详见docs/batch4a_target_checks_matrix.md，不在本候选按完整SDM判红。
- 派生事件：正常`_gate`依据源vector生成异常。若该异常递送自身门校验失败，则产生新的派生异常（如#NP/#GP）；trace单列原向量失败事件和最终升级事件。中间派生事件只用于观察，software-visible不交付/不压栈/不写handler帧/原指令保持未提交；若派生的#DF再无法交付则halted且saved_eip保持初始fault边界。此为本核trace事件约定，不声称为所有x86硬件义务，不要求RTL隐藏。
- T-PM-007后续 E30/E39不是门级码而是目标选择子码：`0x18=0x1B&~3`、`0x1c=0x1c&~3`样式（对应测试目标错配/TI）。按实际描述符与契约推导，不按DUT任意值回填。

## oracle 修订与证据

- `verification/ref/pm_ref.py`：`Fault`增派生标记；`_gate`统一门码，present与type/DPL/目标错误分开；软件门不再用旧`(vector<<4)|2`重抛；派生异常递送失败升级#DF(0)并保留原异常边界；#DF再失败才terminal。SHA256 `edaf8f57…`（完整见manifest）。
- `verification/ref/irq_ref.py`：外部坏门先记录`gate_fail=#NP`, `error_code=0x413`, `seq=21`, `vector=130`, `return_eip=0xf05c`到内部acks/irq_trace，再#DF(0)交付/终止；SHA256 `3817ba3c…`。
- `verification/tools/selftest_pm_ref.py`、`selftest_irq.py`同步手算断言；模型自测结果 `b4a_cmp8_19e7b351_selftest_pm_ref.log`（408断言PASS）、`b4a_cmp8_19e7b351_selftest_irq.log`（10脚本PASS）。
- 旧golden备份 `verification/results/incidents/b4a_cmp8_pre_reconcile_golden/`（README含每个旧/新SHA256与理由）；旧24个中只6个变化：T-PM-007（50事件，旧103）、011（44，旧43）、012（29，旧28）、013（43不变但码改）、014（28不变但码改）、IRQ009（39，旧38）。其他18个字节不变。
- 旧红保留：`results/b4a_cmp8_19e7b351_pm.log` SHA256 `5c5e2925…`、`_irq.log` `9116eb71…`。
- 新绿：`results/b4a_cmp8_19e7b351_pm_reconciled.log` 14/14 SHA256 `4b88ca1c…`；`_irq_reconciled.log` 10/10 SHA256 `7206989b…`。与验证侧独立重跑二进制同一只读快照；generation不改变RTL/设计自测。
