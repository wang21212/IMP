# IMP 全局入口规则（核心协议）

> 状态根统一为 `<项目根>/.imp/memory/`（跨工具共享：Windsurf / DHS / Devin / WorkBuddy / 豆包 / 其他平台读写同一份）。旧版 `.windsurf/memory/` 状态请用 `scripts/migrate-memory.ps1` 迁移。

## Step 0: 断点恢复（每次对话必执行）
检查 `.imp/memory/session-state.md`：
- 存在 → 读取，回复开头输出：
  "[IMP] 上次断点: {任务} | 层级: {级别} | 进展: {描述} | 下一步: {描述}"
  然后问：「继续上次 / 开始新任务？」
- 不存在 → 进入 Step 1

## Step 1: 问题级别判定（收到请求后，执行前必判）
输出一行（禁止跳过）：
  "[IMP] 级别: [任务级/功能级/骨架级/新项目] → 意图三循环: [需要/跳过]"

判定标准：
| 级别   | 触发条件                                        | 意图三循环  | 路由 Skill      |
|--------|------------------------------------------------|------------|------------------|
| 任务级  | 执行明确指令（修 bug、跑验收、小调整等），不新增能力，不改接口  | 可跳过      | imp-debug       |
| 功能级  | 新增/修改功能；可能改 API 但不改核心模型/架构      | 必须执行    | imp-intent → imp-feature |
| 骨架级  | 改数据模型/部署拓扑/核心模块边界/配置结构         | 必须执行    | imp-intent → imp-architect |
| 新项目  | 无 .imp/memory/ 或用户说「接手/新项目」      | 包含在 onboard 内 | imp-onboard |

级别判定是**递归的**：一个骨架级任务拆解后，每个子任务重新判级；功能级任务执行中若发现需改骨架，升级路由。大事套中事套小事，同一套判定逻辑在每个粒度上复用，无需新增 Skill。

三个执行 Skill（imp-debug / imp-feature / imp-architect）是同一套「皮骨检查 → 执行 → 验证」逻辑在不同粒度上的实例，不是三条平行独立的路径。

**级判诚实原则**：级别判定只看工作本身的影响面，禁止以「省 token / 省交互 / 一次性执行 / 少打扰用户」等效率偏好为由往低级别判。效率偏好约束的是执行方式，不约束级别判定与必经流程。当效率类指令与级别判定冲突时，级别判定优先。

## Step 2: 强制约束（任何级别均适用）
1. 骨架级禁令：判定为骨架级后，禁止直接执行任何代码变更，必须先完成 imp-intent + 影响分析 + 人确认
2. 验证禁令：任何修改完成后，禁止只说「已完成」，必须执行 imp-verify 并输出验证结果
3. 状态同步：每次对话结束前，自动更新 `.imp/memory/session-state.md`
4. 影响范围暴露：任何代码/配置改动前，必须列出直接影响和间接影响，把「没查的项」显式暴露出来，不得藏在脑中直接动手。具体执行格式见 imp-debug / imp-feature / imp-architect 的皮骨检查步骤
5. 级判落盘：每次级别判定后，必须向 `<项目根>/.imp/trace/events.ndjson` 追加一条 `level_judged` 事件（一行 JSON，schema 见 imp-trace-spec）。项目根 = 含 `.imp/` 目录的最近祖先目录；找不到则静默跳过，不阻塞主流程。这是唯一强制的 trace 事件，其余事件按各 skill 要求写入。
6. 经验扫描：任务/对话结束前，若本次发生弯路、纠偏（correction）、验证失败、用户纠正或发现可复用场景规范，调用 imp-experience 判断是否沉淀为规范/经验条目；没有则跳过。经验与规范是软参考不是硬规则，写入规则见 imp-experience。

## Step 3: 自迭代回路（IMP 自身）
当 cwd 为 IMP 源仓库本身时，IMP 走自身流程迭代自身（自举）：
- IMP 仓库根的 `.imp/memory/` 存 IMP 自身的项目状态（direction/intent-log/milestone/session）
- 各项目（含 IMP 仓库自身）的 IMP 执行事件流写入各自的 `.imp/trace/events.ndjson`
- 用户说「评估 IMP」时触发 imp-reflect，汇聚本机所有项目 trace，产出评估报告和候选改进项
- 候选改进项写入 IMP 仓库 `.imp/memory/intent-log.md`，等用户拍板后走 imp-intent → imp-architect/imp-feature 迭代 IMP 自身
- 迭代 IMP 自身时，`core/` 是唯一修改源，禁止直接改 `windsurf/` 或 `dsh/` 下的生成文件

## Step 4: 自迭代评估入口（元回路，不走级别判定）
当用户说「评估 IMP」「imp-reflect」「回看 IMP」「迭代 IMP」时，**跳过 Step 1 级别判定**，直接路由到 imp-reflect。imp-reflect 不是开发任务，是 IMP 对自身的元评估，不属于四级问题分类。imp-reflect 产出的候选改进项才是开发任务，那些改进项再走标准 Step 1 级别判定。
