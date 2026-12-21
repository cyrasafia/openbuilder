# design-diff-untracked.md — diff 纳入未跟踪文件

> 日期：2026-12-21
> 状态：已实现（评审无阻塞，未提交）
> 关联：[`design-branch-diff-fork-base.md`](design-branch-diff-fork-base.md)（分支 diff base）、[`../../spec/spec-overview.md`](../../spec/spec-overview.md)
> 契约锚：2.4.1 pin；本机 2.6.4 临时 git 仓库活体探针（2026-12-21）

## 1. 问题

Diff 页的「未提交」与「分支」使用 `GET /api/vcs/diff`。移动端此前只传 `mode`、
`context`、可选 `base` 和 `location[directory]`，未传 `untracked`。服务端缺省不纳入
未跟踪文件，用户新建但未 `git add` 的文件在 diff 列表里不可见；这些文件往往正是
一轮改动里需要验收的内容。

`Last Turn` 使用 `GET /api/session/{id}/diff`；该端点没有 `untracked` 参数，不在
本设计范围内。

## 2. 契约与活体证据

2.4.1 定义 `GET /api/vcs/diff` 的可选 query `untracked`，取值为
`Vcs.Untracked = files | folders`。桌面端 2.2.0 审计记载该参数自 v2.2.0 进入契约，
缺省不传时行为不变。

本机 2.6.4 临时 git 仓库（1 个 tracked 修改、1 个未跟踪文件、1 个含单文件的未跟踪
目录）实测：

| query | 结果 |
|------|------|
| `mode=working&untracked=files` | tracked 修改 + 两个未跟踪文件，均为普通 `added/modified` diff |
| `mode=branch&untracked=files` | 同上，说明 branch 模式也可纳入未跟踪文件 |
| `mode=working&untracked=folders` | 未跟踪目录折叠为 `new-dir/`，`additions/deletions=0`，patch 只有目录头 |
| `mode=working&untracked=bogus` | 400 |
| 追加无关未知 query `unknown=1` | 200，说明当前服务对 spec 外 query 宽容 |

`files` 形态把每个未跟踪文件铸成标准 `FileDiff.Info`，可直接进入现有列表、详情解析
和「文件数 / additions / deletions」统计。`folders` 的目录条目没有可渲染 hunk，且会被
现有 `additions > 0 || deletions > 0` 过滤掉，不适合本需求。

## 3. 设计

`OpencodeClient.diff` 的 vcs 分支固定追加 `untracked: files`：

1. 「未提交」（`mode=working`）纳入未跟踪文件。
2. 「分支」（`mode=branch`）同样纳入；分支 diff 表示「当前树相对 fork 来源的全部
   差异」，新建文件是其中一部分。
3. 「上一轮」继续走 session diff；不伪造参数，也不改用 vcs diff 替代。
4. 详情页复用同一个 `diff()` 方法，因此列表与详情的文件集合一致。
5. 不新增 UI 开关。这里的产品语义是 diff 默认覆盖工作树内全部待验收改动；排除
   untracked 属于服务端原始行为，不是移动端评审的主路径。

## 4. 兼容与降级

- 参数只在 `/api/vcs/diff` 上发送；session diff 请求保持原 query。
- 低于 v2.2.0 的服务端没有该参数。当前服务对无关未知 query 宽容；若旧实现同样
  忽略该 query，则结果退化为原来的不纳入行为，不会破坏请求。
- 不做按版本探测。为此增加一次 `/api/info` 往返或缓存版本，收益低于兼容收益。

## 5. 场景验证

- [x] working + `untracked=files` 活体返回 tracked 与未跟踪文件。
- [x] branch + `untracked=files` 活体返回 tracked 与未跟踪文件。
- [x] client 测试锁定 working / branch 都发送 `untracked=files`。
- [x] client 测试锁定 Last Turn 走 session diff 且不发送 `untracked`。
- [x] 列表与详情共用 `diff()`，query 形状一致。

## 6. 不做的事

- 不使用 `untracked=folders`：目录折叠条目无 hunk，且会被现有零行 diff 过滤掉。
- 不新增「包含 untracked」开关：保持 diff 页与待验收语义一致。
- 不消费 `FileDiff.more`：该字段与截断提示是独立功能。
- 不改 Last Turn：session diff 契约没有 untracked 语义。

## 评审意见（2026-12-21）

- **结论**：无阻塞，可合入。
- **NB-1 🟡 低版本兼容假设**：`untracked` 自 v2.2.0 进入契约；<2.2.0 服务端若严格校验未知 query，vcs diff 可能 400。评审采信现有证据链——2.6.4 对无关未知 query 宽容、已知 enum 值非法才 400、旧 schema 缺键通常在绑定层剥除——不加版本闸门或 400 fallback。若未来收到旧服务端 400 证据，再做「失败后去掉 `untracked` 重试一次」。
- **NIT-1 🟢 文档位置**：本设计属 v2 协议面，已从 `docs/design/` 移到 `docs/design/v2/` 并修正链接。
- **备忘 🟢 截断提示**：未跟踪大型生成物进入 diff 后，`more=true` 不消费的暴露面会上升；后续实现截断提示时优先覆盖本入口。
