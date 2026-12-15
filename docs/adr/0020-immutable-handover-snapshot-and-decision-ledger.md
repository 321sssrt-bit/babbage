# 以不可变快照、决策账本与已合列车索引承载跨代塔台状态

随着换代频次与在途状态增长，仅靠聊天交接单逐代手抄全量状态会推高上下文膨胀与字段漂移风险，而引入外置守护进程或修改宿主源码又违背
[ADR 0010](0010-prompt-workflow-and-script-gates.md) 的零伴侣进程边界。因此局部更新
[ADR 0010](0010-prompt-workflow-and-script-gates.md) 的跨代状态存储条款：由零依赖脚本
`babbage/scripts/handover-state.py` 在本地状态目录维护按代只写一次的不可变 JSON 快照（`gen-<n>-<launch-id>.json`）
与单写入者追加式决策账本（`decisions.tsv`），线程交接仅传递含身份四元组、快照路径与 SHA-256 摘要的短指针。
为避免交付历史撑大快照或迫使继任塔台翻查退役线程，新快照的 `Merged Batch Tickets` 仅存逐票的 `#N` 或跨仓 `owner/repo#N`，
集成支路也保留成员票；交付详情由现任塔台在同一作用域锁与代次守卫下追加到辅助索引 `merged-trains.tsv`，按 PR 与规范票号去重。
索引不参与快照校验或重放，缺失或损坏时停止查询、人工核实，保留原有硬链接防覆盖、校验和与历史快照的字节级重放保证。
