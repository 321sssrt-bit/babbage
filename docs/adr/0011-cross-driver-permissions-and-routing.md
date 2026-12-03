# 按父会话权限上界选择跨驱动静默路径

宿主限制子线程和消息目标的权限不得高于调用方，且各驱动的静默执行行为并不一致：
`antigravity` 仅在 `full-access` 下可无提示运行（不支持显式 `auto`），而 `codex` 在叶子任务显式使用 `auto` 更少触发人工审批。
因此无论路由是否含 `antigravity`，全部顶层车（Code / Visual / Read-only / Sweeper）一律省略 `runtimeMode` 继承塔台权限、
严禁 `Tower > Car` 以保证回报畅通；叶子 `codex` 子代理仅在父会话权限至少为 `auto` 时才显式传 `auto`。
路由含 `antigravity` 时须以 `full-access` 运行塔台，若父会话权限低于 `full-access`，
则按[路由表规程](../../babbage/docs/routing.md)避开 `antigravity` 并选用满足异构约束的兼容替补，无合格替补则停步交用户裁决。
