# 同仓技能全部自包含，零外部技能依赖

依赖外部上游技能（如 `to-tickets`）不仅迫使 `babbage-tickets` 覆写过半步骤并引入无关适配层，
跨驱动沙箱也未必能读取外部技能缓存，使安装与运行路径脆弱。
因此仓内全部五个技能均独立编写、自包含且不查找外部技能，`babbage-tickets` 直接面向 GitHub Issues 独立工作
（拆票粒度与换票规则见 [ADR 0014](0014-one-outcome-per-ticket-and-supersede.md)）。
需要稳定分发给跨驱动子车的外部参考材料统一原样纳入 [vendor 目录](../../babbage/docs/vendor/) 并附 `SOURCE`，
以少量内嵌维护成本换取零外部技能依赖与确定性分发。
