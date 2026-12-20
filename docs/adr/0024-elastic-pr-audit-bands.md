# 将 PR 预算切换为三段弹性审计线并解绑行数与质量分

将 PR 行数直接绑定质量分封顶，并叠加 `--allow-migration` 与 `--confirm-necessary` 两套历史补丁，
不仅迫使代理为压行数牺牲可读性或削减契约测试，还在纯重命名与重构同步删改旧测试时频繁误杀或打断无人值守批次。
因此演进 [ADR 0014](0014-one-outcome-per-ticket-and-supersede.md)，在
[`babbage/docs/pr-budget.md`](../../babbage/docs/pr-budget.md) 净删旧预算补丁与旧超限截断，
确立绿（`≤500`）/黄（`501–1500`，`AUDIT_ELASTIC_500_1500`）/橙（`>1500`，`AUDIT_LARGE_TOWER_REVIEW`）三段弹性审计线：
三段均保持 `10/10` 评分上限且不因行数升级用户，纯重命名/搬迁零计数，测试有效量与代码对齐改用 `max(add, del)`，
仅在净增测试（`test_add > test_del`）时触发 `TEST_BLOAT_CHECK`/`WARN_TEST_QUOTA`，
并收紧审查拆票 `[Blocking]` 仅限举证混装 `≥2` 项可独立验收功能，争议由塔台依代码事实终裁。
以“质量只看代码、行数只作分层审计信号”替代机械压分与补丁堆叠，在守住单一结果边界与防测试膨胀的同时消除伪阻塞。
