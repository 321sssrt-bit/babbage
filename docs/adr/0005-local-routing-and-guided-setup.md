# 用户配置目录本机路由表与引导式配模

订阅与网关实例因用户和机器而异，不能随版本库分发具体绑定。因此版本库仅提供[配模指南](../../babbage/docs/routing-guide.md)
与[脱敏示例](../../babbage/docs/routing.example.md)，实际主表存于用户配置目录
（`${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`）并由显式调用的 `/babbage-setup` 引导生成。
目标仓可另挂仓库级覆盖表按岗位覆写基座族、模型短名与档位策略，但审查模式与可用实例映射仍以本机主表为准，
缺表、缺岗或映射有歧义时停步交用户处理。
