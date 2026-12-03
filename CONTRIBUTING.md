# 参与贡献

简体中文 · [English](CONTRIBUTING.en.md)

欢迎提交 Issue、改进建议或 Pull Request。提交前请花一分钟确认以下几点：

## 基本约定

- **术语与架构真源**：本仓库的领域概念以 [GLOSSARY.md](GLOSSARY.md) 为准，
  架构取舍与维护规范见 [AGENTS.md](AGENTS.md) 和 [docs/adr/](docs/adr/)。
- **保持入口文件精简**：通用规则只在唯一真源定义一次，低频细节与模板放在按需参考文档中，不重复抄写。
- **运行时语言分层**：技能内部规程、角色说明与脚本保持英文，面向用户的说明文档可提供中英双语。

## 提交前检查

运行仓库统一门禁脚本（CI 使用同一入口）：

```bash
./scripts/check.sh
```

若本机配置了 `~/.config/babbage/routing.md`，请确保提交内容、PR 描述和评论不包含本机路径、
密钥、私有实例 ID 或私有网关前缀，可用内置脱敏脚本校验：

```bash
python3 babbage/scripts/check-outbound.py --diff origin/main HEAD
```

## 问题反馈与 PR

- 建议一个 PR 只解决一个清晰的问题或交付一项独立改进。
- 发现流程卡点、文档错漏或脚本边界问题，直接提 Issue 即可。
