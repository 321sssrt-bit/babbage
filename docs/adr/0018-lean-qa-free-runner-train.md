# 新增极简无 QA 的执行车（Runner Train），以固定版本与独占锁隔离长时运行

承接 [ADR 0007](0007-two-car-kinds-project-declared-tracks.md) 对代码车与工作轨的边界划分，长时训练、评测、压测或状态观测不需要改代码、双审或开 PR，
若强行复用代码车或新增内置轨只会引入冗余 QA 仪式与路由破坏。因此新增仅由用户显式授权触发的轻量 `Runner Train` 车种，要求固定只读 `Code Ref`、
独占资源锁、持久产物目录、预算熔断与退出前资源释放核验，不设 `Runner Verifier`、代码审查或 `report-pr` 模式。可选 `Runner` 路由槽缺省继承有效
`Code: Backend`，既避免老项目路由表失效，也防止普通代码变更借道绕过双审门禁。
