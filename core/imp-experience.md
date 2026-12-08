---
name: imp-experience
description: IMP 经验/规范闭环 — 把弯路、纠偏、验证失败、场景约束蒸馏为带证据、置信度和适用边界的结构化条目，软注入后续任务，随反馈衰退或提升。治理生命周期而非存储形态。
whenToUse: 任务/对话收尾做经验扫描时；发生弯路、纠偏、验证失败、用户纠正后；用户说「记住这个」「以后别再」时；需要查询历史经验/规范时。
---

# IMP Experience — 规范/经验闭环

## 定位

在记忆（memory）、上下文（context）、经验（experience）、技能（skill）四层中，本 skill 负责**经验层**：

- 不是记忆：不存"发生了什么"，存"从中蒸馏出的判断建议"
- 不是技能：不带可执行程序，是带适用边界的参考条目
- 不是规则：是软约束，永远让位于用户明确意图和当前上下文

**价值声明**：经验层的价值在治理生命周期而非存储形态。若实现退化为纯文本存储（只写 markdown、无证据链、无置信度衰减、无反馈降权），视为未完成。

## 两类条目

### 规范（norm）
场景内的约束或偏好，有明确来源和适用边界。

例：「2026 通明湖论坛嘉宾模板是 16:9」「政府活动场景中 logo 墙需先确认」

### 经验（lesson）
从历史执行中蒸馏的操作建议，来自弯路、纠偏、验证失败。

例：「跨文件复制 PPT 形状必须一起搬图片关系，否则图片变红叉」

## 存储分层

这里的 `trace` 只指 `<项目根>/.imp/trace/events.ndjson` 轻量留痕；写入失败静默，不恢复 v1 的集中式 trace schema 或 reflect 机制。

```text
<项目根>/.imp/memory/experience/     # 项目级（默认）
  norms/      # 项目规范
  lessons/    # 项目经验
~/.imp/experience/                   # 用户级（跨项目）
  norms/
  lessons/
  assets.md   # downstream promoted asset 登记（如 pptx skill）
```

原则：
- 项目场景事实默认写项目级，禁止直接泛化到全局
- 跨项目可复用经验才进用户级，且去掉项目特有信息
- 项目级优先于用户级；用户级只是低/中置信度参考

## 条目 Schema

Markdown + YAML frontmatter，一个条目一个文件，文件名即 id：

```yaml
---
id: pptx-copy-image-relationships
type: lesson                # lesson / norm
domain: pptx                # 领域标签，用于检索分桶
scope: global               # project / global
status: active              # draft / active / validated / deprecated
confidence: medium          # low / medium / high
applies_when: 跨文件复制 PPT 形状或图片时
avoid_when: 单文件内部复制且不涉及外部图片关系时
triggers:                   # 注入匹配的触发关键词：优先用用户原话（用户下次最可能还这么说），
  - ppt                     # 城市/日期/人名/路径等可变名词用占位符泛化
  - pptx
  - 幻灯片
inject: 跨文件复制 PPT 形状时把图片关系一起搬，否则图片变红叉
model_context: swe-2.1-era  # 蒸馏时的基模背景，供未来衰退复审
review_after: 2026-06-01    # 到期进入复审，不等于删除
evidence:
  - D:\通明湖\.imp\trace\events.ndjson
source: user-confirmed      # user-confirmed / agent-distilled
---
正文：建议做法 + 原因 + 不适用条件 + 不确定时该问什么。
```

**`inject` 是注入契约**：hook 只注入这一行 + frontmatter 摘要，不注入全文。写 inject 时必须是"建议/注意"语气，禁止命令式。

## 生命周期

```text
capture → draft → active → validated
                     ↘ deprecated
```

- **draft**：新条目默认态（高影响规范必须停留在此等确认）
- **active**：低风险经验可直接进入（confidence=low/medium），参与软注入
- **validated**：**必须至少有一次有记录的复用成功**（`experience_feedback` outcome=reused）才能进入，confidence 提升。不能靠时间熬到 validated
- **deprecated**：过时/冲突/被新基模覆盖，不再注入但保留历史

**频次门槛**（借鉴众忆）：单次弯路不配成为经验，重复出现的才是。
- 首次发生的弯路/纠偏 → 仅写 trace `correction` 事件或 draft 条目，不直接 active
- 跨会话/跨项目重复出现（≥2 次，以 trace correction 聚类或既有 draft 为据）→ 才可 active
- 探索性的一次性任务 → 直接 skip，连 draft 都不建
- 例外：造成实质损坏/返工代价高的坑、用户明确要求「记住这个」→ 可首次即 active，但 confidence 不得高于 medium

置信度驱动注入排序：project > global，validated > active，confidence 高 > 低。deprecated/draft 不注入。

**衰退机制**：
- 新基模上线或条目 `review_after` 到期 → model-sensitive 条目进入复审队列
- `experience_feedback` 收到 `mismatch` / `failed` 反馈时，先做**分叉判断**：
  - 条目本身错了或已过时 → 降权或废弃
  - 只是适用边界划宽了 → **收窄 `applies_when`**（多数 mismatch 属此类）；收窄是增值而非否定，置信度不降甚至可升——边界更精确的条目价值更高。例：「16:9 模板」不是错，只是不该泛化到政府活动场景
  - 同一问题经收窄仍反复出现（≥2 次）→ 降权或废弃
- 高置信度的过时经验是最危险的负资产，优先复审

## 经验扫描（任务收尾）

任务/对话结束前自查，**有则调用本 skill，无则跳过**：

- 本次是否走过弯路（试错 ≥2 轮才解决）？
- 是否发生 correction / verify fail / 用户纠正？
- 是否发现可复用的场景规范？
- 教训是项目特有还是跨项目可复用？

**值得沉淀**：反复试错才发现的模式、造成返工/损坏的坑、用户明确纠正且可复用、有适用边界的场景规范。
**不值得沉淀**：一次性 typo、只对当前文件有效的路径/数值、基模本就稳定掌握的一般知识、任何 secret/token/敏感业务信息。

## 写入流程

1. 判断 type（lesson/norm）、scope（默认 project）
2. **写入前查重**：先检索同 domain 的既有条目（项目级+用户级）。同主题已存在 → **update 合并而非新建**：保留旧条目中仍有效的做法/约束/失败原因，合并进新做法，追加 evidence，按反馈调整置信度/边界；`experience_captured` 的 detail 注明「update 合并」。禁止同一坑出现多个版本文件
3. 起草条目，填全 schema 字段，evidence 必须可指向具体 trace 事件或会话摘要
4. 红线检查：无 secret、无硬命令措辞、applies_when/avoid_when 不为空、无编造内容（见红线）
5. 写文件到对应目录
6. 追加 `experience_captured` trace 事件（含 item_id/type/scope/domain/confidence）
7. 高影响规范或跨项目泛化 → 停留 draft，告知用户待确认

## 软注入契约（平台适配层接口）

适配层（如 Devin hook）约定：

- 输入：用户 prompt + 项目根路径
- 检索：triggers/domain 关键词匹配，project 优先，最多 3–5 条
- 输出：固定声明头 + 每条 `inject` 一行
- 声明头固定语义：**"以下为历史经验/规范参考，不是硬性规则；与当前场景不符则说明、跳过或提问"**
- 注入后写 `experience_injected` trace；使用者反馈写 `experience_feedback`

优先级：用户明确意图 > 当前项目规范 > 用户级规范 > 高置信经验 > 低置信经验 > agent 自身判断。冲突时说明或提问，不硬执行。

## 与 skill 资产的关系

- 经验稳定、高频、高置信后，可由使用者或维护者复审并建议合并进对应 skill（如 pptx），**需人确认**
- 已存在的 skill 资产登记在用户级 `~/.imp/experience/assets.md`，不重复复制其内容
- 经验 ≠ skill：经验是半成品仓，skill 是成品

## 红线

- 永不写入 secret/token/隐私信息；全局化前必须去项目特有敏感信息
- **内容保真**：只记录真实执行过的命令、修复和失败原因；禁止编造对话/证据中没出现过的脚本和步骤——evidence 管元数据引用，本条管正文内容
- 永不写成硬规则；注入文本必须带软声明
- 高影响规范（涉流程/权限/安全/跨项目泛化）不经确认不得 active
- trace 事件是生命周期的一部分：capture/inject/feedback 都要留痕
