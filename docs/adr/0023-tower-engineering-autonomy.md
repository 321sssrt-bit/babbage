# 确立五类必问用户单源边界并将批次内纯工程裁量下放塔台

将可逆的纯工程裁量分散为多处一律停等用户确认的规则，会在已授权持续推进批次中频繁打断无人值守交付，
而笼统放权又容易越界触碰产品契约、真人放行或不可逆安全边界。
因此局部演进 [ADR 0014](0014-one-outcome-per-ticket-and-supersede.md)，在
[`babbage/SKILL.md`](../../babbage/SKILL.md#user-decision-boundary) 确立唯一单源的五类必问用户清单
（其余规程只放指针不复述），仅命中该清单的事项必须停等用户。
已授权 `Continuous Advance` 内其余可逆工程裁量——包括原验收条文与交付意图零变更的纯工程 `Supersede`、
取消 `50` 行硬墙但保留真实 diff 核查与 `r2-closeout` 复核链的 `R2 Closeout Fix`、
依源码与 diff 事实终裁的 `Split-Ticket Overrule` 及隔离确认无关的既有测试基线故障并记录跟进票——
均由塔台自主执行、记入决策账本并事后完整汇报，以无人值守吞吐换取更清晰的“单源硬边界 + 事后留痕”治理模型。
