# 随技能分发的运行时脚本统一使用 Python 标准库

为让 Linux、macOS 和 Windows 执行相同的契约，随技能分发的运行时脚本统一采用零第三方依赖的 Python 标准库，
放弃平台专属外部工具带来的便利，允许按平台条件导入 POSIX 的 `fcntl` 和 Windows 的 `msvcrt` 等标准库原语。
仓库自身的维护与安装入口仍可使用 Bash，不属于技能运行时。
