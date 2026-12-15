<p align="center">
  <img src="assets/babbage-film-strip.png" alt="Babbage" width="540" />
</p>

<p align="center">
  <strong>多模型各司其职、取长补短的软件协作套件。</strong><br/>
  简体中文 · <a href="README.en.md">English</a> · <a href="GLOSSARY.md">术语表</a> · <a href="LICENSE">MIT</a>
</p>

我是一个零代码基础的用户，甚至 `Hello World` 都要敲半天。

AI 项目做久了以后，我发现限制我的并不是本身的知识和决策能力，而是**指挥 AI 的能力**，以及
**让 AI 正确实施决策的能力**，外加几个怎么也绕不开的老问题：

- 「会话越长，会话越笨」
- 「既写又审，裁判和选手是一个人，永远满意得不得了」
- 「SOTA 的额度永远不够用」

折腾下来，我最大的实际心得是：**不同模型结合使用、取长补短，才是最重要的。**

**Babbage** 就是我长期探索后整理出的一套多模型协作技能套件，目前基于
[T3 Code](https://github.com/pingdotgg/t3code) 运行。你不用一行行盯代码——只需要用你最熟悉的办法做完需求，
让**塔台**（Tower）去指挥其他 Agent 干活就好。Tower 会把真正需要你拍板的必要决策、以及界面改动的前后对比图拿给你看；
剩余的活，全交给 Tower 派出的 **Train** 各司其职。

## 快速开始

**前置条件**：[T3 Code](https://github.com/pingdotgg/t3code)（至少配置 2 个不同基座族的模型，
标准异构双审建议 3 个）、已登录的 GitHub CLI（`gh`）、Git 和 Python 3.12 或更高版本。
Windows 可直接用 Python 运行检查器。下方安装脚本依赖 Bash 和 POSIX 符号链接，原生 Windows 安装暂不支持。

```bash
git clone https://github.com/321sssrt-bit/babbage.git ~/.agents/babbage
~/.agents/babbage/scripts/install.sh
```

调用任一技能前，调用方须确认能读取对应的 SKILL.md。入口缺失或不可读时立即停步并报告，
禁止绕过 Babbage 规程修改项目或合入 PR。

在 T3 Code 里打开你的目标仓库，四步就能用起来：

1. **配好模型分工**：运行 `/babbage-setup`，按你手头已有的模型生成互补路由表
   （保存在仓外 `~/.config/babbage/routing.md`），支持同模型多账号池轮询与额度冷却切流，
   顺便检查仓库根文档和门禁命令，也可按项目配置自定义专属轨。
2. **把需求拆成小工单**：用你最顺手的方式把需求聊清后，运行 `/babbage-tickets`，拆出一张张带依赖顺序的
   GitHub Issue。
3. **启动塔台干活**：唤起 `/babbage`，说 `盘点` 看现在能做什么，说 `发车` 开始并发推进，说 `只出 PR 别合`
   或 `叫停` 随时刹住。
4. **按需大扫除和复盘**：存量废代码多了跑一次 `/babbage-cleanup`，用一阵子后跑 `/babbage-retro` 看看哪个模型掉链子、
   顺手调优配模。

## 跑起来是什么样

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/diagrams/workflow-zh-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/diagrams/workflow-zh-light.png" />
    <img src="assets/diagrams/workflow-zh-light.png" alt="Babbage 多模型交付流水线" width="100%" />
  </picture>
</p>

平时实际用起来大概是这样：

- **你只跟塔台对话，不把主会话聊爆**。说完 `发车`，Tower 挑出互不打架的工单，默认同时派出 **3 辆车**，
  各自在独立的 git worktree 里干活，干完一辆自动补下一辆，干完即退。
- **选手和裁判彻底分开**。写码的车不能自己放行——必须经过两个不同基座族模型的独立双审（自动避开写码模型同族），
  先把漏洞和过度防御在开 PR 前打回去修干净；涉及界面改动，还会按真实设备参数拍修改前后对比图给你亲眼确认。
- **脚本看底线，确认没走样再合入**。PR 体积、测试配额、外发脱敏（拦住本机路径、线程 ID、密钥和内网地址）全靠脚本检查；
  Tower 盯着 CI 绿灯且精确提交版本一致后才合入，顺手清掉临时 worktree 和分支。
- **会话变长也不变笨，偶发故障不卡死**。Tower 快触及上下文阈值时会自动打包在途状态（含冷却账号与轮询位置），
  无损交班给下一代继续盯；遇到单账号耗尽、模型 429/早停或单槽异常，会按池切流、热修单个子代理槽位或先发其他健康票，
  并给静默排队车补齐超时监测。

## 核心设计理念

- **小切片、少粘连，同时留出合理弹性**：每张 Ticket 只干一件事，起草以 ≤350 手写行为目标，再由独立 PR
  预算脚本把关。遇到确实拆不开的 `501–1000` 行高质改动，或同轨核心文件重叠的最多 2 票**受控合车**
  （Co-dispatch），双审过关后可由 Tower 裁量放行；任一成员失格或超千行则**静默解编**（De-bundle）退回单票重审。
  [Python 预算检查器](babbage/docs/pr-budget.md)对代码改写按增删较大值计重，保留大删减豁免。
  明确授权的单票迁移可在 `1001–1500` 行进入拆分评审，合计上限 2000 行。测试绝对提醒线和硬线上调至
  300 和 500 行（常规为 200 和 350 行），比例限制不变。
- **取长补短、互相把关**：把写码、审稿、看图、跑门禁、清扫和调研分给各自最擅长的模型，用跨基座族双审治好“自己审自己”。
- **内部全英文，跟你聊用你的语言**：规程、任务单、子代理提示和双审报告统一走英文（支持可选 `outputSchema` 结构化收口），
  避免跨模型来回翻译走样；面向你自动说你的语言，发去 GitHub 的 Issue 和 PR 随目标仓库语言。
- **少靠自觉，多靠脚本和原生工具**：预算、测试配额、任务单与路由校验、工作树洁净核验、逐提交外发脱敏全部脚本化，
  日常 PR/CI、线程、预览和设备操作直接走 T3 Code 原生工具链。

## 五个技能与四种车

| 技能 | 做什么 | 什么时候用 |
| --- | --- | --- |
| `/babbage-setup` | 按你的可用模型生成 13+1 岗位路由表（支持同模型多账号池），顺便检查文档与门禁 | 首次接入或换模型订阅时 |
| `/babbage-tickets` | 把聊好的需求拆成带 `Blocked by` 依赖和 `track:*` 标签的小 Issue | 每次做完需求或排障后 |
| `/babbage` | 常驻塔台，负责盘点、并发派车、容错切流、裁决可逆细节、盯 CI、合入与换代交班 | 日常持续推进 |
| `/babbage-cleanup` | 专清死代码、低价值测试、废注释和旧文档，跨族复核且严格 `+0` 新增行 | 仓库积灰想瘦身时 |
| `/babbage-retro` | 只读复盘近期塔台、车和 PR 的真实记录，找出模型短板与流程卡点 | 跑完一轮迭代想调优时 |

Tower 会按活的性质派出四种车：**代码车**（独立 worktree 写码、双审、开 PR）、**只读探索车**（只查不改出事实报告）、
**清扫车**（严格只删不增）和**执行车 `Runner Train`**（经你明确授权针对固定版本跑长时任务或监看，无 QA、不改代码、不开 PR）。

## 自用搭配分享与参考

没有哪个模型能通吃所有岗位，我日常实测下来最顺手的组合如下：

| 岗位 | 推荐模型 | 说明 |
| --- | --- | --- |
| **后端写码** | `Sol 6.2` · `Astra 6.2` · `Opus 5.5` | 长工具链、后端逻辑与边界处理稳 |
| **前端与视觉** | `Neon` · `Opus 5.5` | 界面审美、交互还原与页面手感好 |
| **异构主审** | `Carbon` · `Sol 6.2` · `Opus 5.5` · `K3.1 Pro` | 自动避开写码同族，交叉把关 |
| **视觉审图** | `Hydrogen` | 核对真实设备实拍与修改前后对比拼图 |
| **高频 Worker** | `Haiku 5.5` · `Terra 6.1` · `V4.1 Flash` · `SWE-2` · `HY4 Flash` · `Hydrogen` | 跑门禁、拍基线、清扫扫删与分片探索 |

<sub>注：不推荐用 `Neon` 做代码审查；如果希望审稿抓 Bug 更严，优先选 `Carbon`、`Sol 6.2` 或 `Opus 5.5`。</sub>

## 为什么叫 Babbage？

查尔斯·巴贝奇（Charles Babbage）设计了分析机，也是提出**巴贝奇原理**的先驱：把工作按技能拆开，每道工序只花它真正需要的成本，不必让最贵的工匠从头干到尾——这和“强模型写码审稿、轻量模型跑门禁杂活”不谋而合。

选这个名字也是因为我很喜欢《尸者帝国》（*屍者の帝国*）——作品里那台驱动整套体系的巨型齿轮分析机“查尔斯·巴贝奇”，恰好坐落在**伦敦塔**（Tower）中。

## 致谢与许可

- **[T3 Code](https://github.com/pingdotgg/t3code)** — 我用过的最顺手的 ADE 软件，让我可以随时随地坐牢（vibe coding）。
  本套件也依托其多模型编排、独立 worktree、原生 PR/CI/Issue/线程工具与预览设备能力运行。
- **[Matt Pocock (`mattpocock/skills`)](https://github.com/mattpocock/skills)** — 从入门到入土从来没有抛弃过的 skill，
  每个阶段都能用它学到新知识；工单切片、术语表/ADR 与代码设计理念深受启发，仓库内收编了其 MIT 许可的 `codebase-design`。
- **[Cursor `pstack` (`cursor/plugins`)](https://github.com/cursor/plugins)** — 真正启发了这个项目：automatic flow
  才是我们这个时代的用户最需要的，AI 不应该成为我们的负担，而应该是我们的助手；仓库内收编了其 MIT 许可的边界纪律参考
  `principle-boundary-discipline`。

基于 [MIT License](LICENSE) 开源。
