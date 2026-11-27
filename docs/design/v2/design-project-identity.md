# design-project-identity.md — 同路径多 projectID 的客户端归一化（项目身份分裂）

> 日期：2026-11-27｜状态：已实现；1次评审（IR-1..IR-5，无阻塞）+ 2次独立审查（NR-1..NR-2，无阻塞）修复复审 ✅｜实机验证 OK（2026-11-27，0.10.8-155：BI平台1.0 双卡片收敛、旧行会话归并显示）｜analyze 零 issue，全量 1120 测试通过
> 关联：桌面端同型设计 `openbuilder-desktop/docs/design/v2/design-project-identity.md`（2026-11-09，已实现）——本设计为其移动端轻量版；`ref-pseudo-project-cleanup`（桌面端运维手册，§8 项目列表过滤否决裁定）；`design-worktree-branch-sync`（worktree 库存按目录，不受 pid 分裂影响）
> 实证背景：2026-11-27「BI平台1.0」双行（本机 15120 / v2.0.26）：目录 16:48 以非 git 状态建档（`sha1("directory:"+path)`，`vcs IS NULL`）→ 20:10 `git init` → 21:15 身份升级为 origin remote 哈希行；旧行 upsert-only 不回收。同库另有「发布管理平台」「my-tools/opencode」两组双行（§3.5 型：origin 变更）
> 参考来源：官方 app `packages/app/src/runtime/server/runtime.tsx`（`unique` 同路径去重 + `used` 旧 id 映射，注释点名同场景 "a folder resolved before `.git` existed and again after a remote was added"）；`packages/app/src/home/sessions/records.ts`（会话归属 directory 优先）

## 0 问题

### 0.1 分裂机制（上游，桌面端文档已核）

v2 server 的 projectID 由身份优先级链（origin remote → 钉住文件 → 根提交）生成；目录在链输入变化前已被 resolve 过时（典型：git init 前的目录哈希兜底行、加 origin 前的根提交行），旧身份行 **upsert-only 不回收**，同一 canonical 路径留下多行。server 无合并、无删除端点，官方 GUI 容忍分裂为数据常态，全部在客户端消化。

### 0.2 手机端放大（现状代码）

- **项目 Tab 双卡片**：`ProjectsTab._buildItems` 逐行渲染 `serverStore.projects`，同路径两行显示为两个同名项目。
- **会话按 pid 过滤**：项目卡片状态行与会话计数 `sessions.where((s) => s.projectID == p.id)`；详情页 `s.projectID == projectId`。旧行名下会话（server 未重挂的存量）在当前行不可见。
- **排序键按 pid**：`projectOrderKey` 扫描 `s.projectID == projectID`，旧行会话的活跃度计入旧行，当前行沉底。

### 0.3 本库实证（BI平台1.0，2026-11-27）

旧行 `32c3c0c4`（vcs NULL，0 会话）+ 新行 `fe4862dd`（vcs git，2 会话）。桌面端经其归一化只显示 1 个；移动端无同类设计（桌面端文档 2026-11-09 grep 核实），显示 2 个——即本设计的直接动因。

## 1 方案取舍：移动端轻量投影，不搬桌面端全套归一

桌面端按 projectId 键控的状态面大（`projectStates.opened/currentProjectId`、`tabs.memory[].projectId`、`sessionsByProject`、worktree 库存等），故做了 normalize 三面（显示/持久化/运行时）统一重键。移动端逐项核对：

| 桌面端归一点 | 移动端对应物 | 结论 |
| --- | --- | --- |
| `uniqueProjects` 显示去重 | `ProjectsTab._buildItems` 逐行渲染 | **需要** |
| `sessionsByProject` 键重映射 | `_sessions` 全局列表 + 过滤式消费（非按键控 map） | 过滤处归一即可，无需重键 |
| `projectStates.opened/currentProjectId` 持久化归一 | 无对应物（移动端无项目级打开状态持久化） | 不需要 |
| `tabs.memory[].projectId` / `tabs.session` 投影 | 无对应物（移动端无 scope tab 记忆） | 不需要 |
| 会话快照过滤放宽（删 pid filter） | 详情页/Tab 均为派生过滤 | 改为归一比较，保留过滤形态 |
| worktree 库存键归一 | `_worktreeDirs[projectId]` 按行 id 键控 | 不跨行合并（见 D6） |
| `_workspaceEnabled` 推断种子 | `_inferWorkspaceForNewProjects` 按行 id 种 | 改按归一 id 种（D5） |

**裁定**：移动端 = 纯函数身份索引 + 显示投影（`uniqueProjects`）+ 会话/排序消费点归一（`sessionsOfProject` / `projectOrderKey`），不做持久化迁移（移动端无 pid 键控持久化项目状态；缓存里的 `_projects`/`_workspaceEnabled` 保持原样，见 §6）。

## 2 语义裁定

1. **当前行**：同 canonical（字符串精确比较，同桌面端 §2.1）多行中 `time.created` 最大者；created 同则 id 字典序小者。不用 server 的 active 序——旧行会话活跃打点会使「当前行」翻转抖动（桌面端 §1.2 同裁定）。
2. **会话归属**：pid 归一后比较。同路径下无论 server 记哪代 pid，会话一律归属当前行显示；与桌面端「directory 纽带」同语义，实现上取 pid 归一（移动端过滤形态保留 pid 比较位，改动面最小）。
3. **`_projects` 保持 server 全量与返回序**：去重只做派生投影（`uniqueProjects`）。旧行保留全量的意义：`projectOf` / `displayNameForSession` 按 id 反查旧行（会话副标题显示项目名）、缓存 round-trip 不丢行。
4. **空 canonical 行 passthrough**：移动端保留 v1 global 行（`canonical == ''`）的展开分支（`_buildItems` 的 global per-directory 展开），空 canonical 行不参与按路径归组、逐行透出；透出行追加在去重结果尾部——两个消费点（`_buildItems` 按 `lastActivity` 排序、`_inferWorkspaceForNewProjects` 顺序无关）均不依赖原始相对位置（2次审查 nit-2 确认无影响）。与桌面端（无 global 行）的差异点。
5. **server 旧行不清理**（上游 upsert-only 无回收，无删除端点）；客户端归一化后旧行对用户透明。存量清理走桌面端运维手册（SQL），与本设计正交。

## 3 实现

### 3.1 纯函数层（`lib/core/session/project_identity.dart`）

```
ProjectIdentityIndex        currentByPath（仅分裂路径）+ legacyToCurrent（旧 id → 当前行 id）
isNewerProjectIdentity      created 大者新；同 created id 字典序小者新
buildProjectIdentityIndex   按 canonical 分组；无分裂返回 null（快路径）
normalizeProjectId          未命中（当前 id / 未知 id / 无分裂）原样返回
dedupeProjectsByIdentity    每路径取当前行；空 canonical 行逐行透出
```

### 3.2 ServerStore 接线

| 成员 | 语义 |
| --- | --- |
| `uniqueProjects` | 去重投影（每次调用重建索引；项目量级 ~60，成本可忽略） |
| `normalizedProjectId(id)` | 入口归一（详情页路由参数、会话 Diff 能力判定用） |
| `sessionsOfProject(projectID)` | 归一后过滤 `_sessions`（一次建索引，逐会话归一比较） |
| `projectOrderKey(projectID)` | 归一后取未归档会话 `time.updated` 最大值；水位线回退同样按归一键折叠（旧行 `_lastActivityByKey` 条目计入当前行） |
| `_projectByCanonical` | 同 canonical 多行时取**当前行**（经 `currentByPath`），无分裂保持首个匹配——worktree 写路径（`removeWorktree` / `createSessionInNewWorktree`）不再落旧行 pid（D7，1次评审 IR-2） |
| `_hasMultipleWorktrees` / `worktreeDisplayOf` | 归一比较（worktree 标签对合并会话口径一致，1次评审 IR-3） |
| `_inferWorkspaceForNewProjects` | 会话按归一 pid 聚合、种子遍历 `uniqueProjects`（旧行不再种自己的开关键） |

不改：`projectOf`（按 id 全量反查）、`worktreeDirsOf`（D6）、`globalDirOrderKey`（global 分支键控不变）、缓存 `toJson`/`fromJson`（全量 round-trip，D4）。

### 3.3 UI

- **`ProjectsTab._buildItems`**：遍历基底 `serverStore.projects` → `uniqueProjects`；非 global 分支的会话集合 `sessions.where(pid)` → `sessionsOfProject(p.id)`。global 分支不变（全局会话 `projectID == 'global'` 与 pid 分裂正交）。排序逻辑不变（`projectOrderKey` 已内部归一）。
- **`ProjectDetailScreen.build`**：入口一次 `final pid = serverStore.normalizedProjectId(projectId)`，`projectOf(pid)`、`sessionsOfProject(pid)` 均以 pid 消费；下游 `project.id` 全部取到当前行 id（workspace 开关、编辑、worktree reconcile 自动跟随）。旧 id 深链/缓存恢复路径经入口归一无感。
- **`ConversationScreen` Diff 入口**：`canDiff = projectOf(normalizedProjectId(s.projectID))?.workspaceCapable`——旧行 pid 会话按当前行 vcs 判能力，顶栏 Diff 按钮不因分裂丢失（1次评审 IR-1）。

## 4 场景验证

- S1 BI双行收敛：`32c3c0c4`（created 16:48）+ `fe4862dd`（created 21:15）→ Tab 单卡片，`fe4862dd`；2 条会话（pid=fe4862dd）状态行正常。
- S2 旧行会话归并：`发布管理平台` 型（旧行 f82d 挂 2 条 v2 会话、当前行 727c 零会话）→ 单卡片且会话状态/计数计入当前行，详情页可见 2 条。
- S3 排序不沉底：S2 型当前行 `projectOrderKey` 取旧行会话活跃度（未归档）或旧行水位线（全归档后），不因归并归零沉底。
- S4 详情入口旧 id：深链/恢复路径携旧行 id 进详情页 → 归一到当前行，标题/会话/worktree 正常。
- S5 无分裂快路径：常规单行项目，`buildProjectIdentityIndex` 返回 null，全部消费点零行为变化（回归面：全部现有项目 Tab/详情测试）。
- S6 global 分支：`canonical == ''` 行逐行透出、per-directory 展开与排序不受影响。
- S7 缓存 round-trip：`_saveCache`/`_loadCache` 全量行（含旧行）进出，投影在读取后派生，无 schema 变更。
- S8 `project.updated` 事件：原位替换 `_projects[idx]`（可能翻转「当前行」，如 active 打点不改 created 则不翻转）→ 下次 build 投影重算，无需事件面改动。
- S9 详情页 worktree 分段：归并进来的旧行会话按 directory 分组（`groupSessionsByWorktree` 目录基），主仓/子 worktree 段落正确。
- S9b worktree 标签：同项目两代 pid 的会话（主仓 + worktree 目录各一）标签口径一致，不因 pid 代际差异有无标签（1次评审 IR-3 补）。

## 5 关键设计决策

- **D1 轻量投影，不重键**：移动端无 pid 键控持久化项目状态，桌面端 normalize 三面中仅显示面 + 过滤面需要；持久化归一层整体不搬。
- **D2 当前行 = created 最大（tie id 小）**：与桌面端一致，拒绝 active 序（防抖）。
- **D3 空 canonical passthrough**：v1 global 行兼容；两个及以上空 canonical 行不互并（防 global 行被误并）。
- **D4 缓存全量往返**：`_projects` 存全量含旧行；投影读取时派生。升级路径无迁移（旧缓存无旧行亦正确）。
- **D5 workspace 开关按归一键种**：`_inferWorkspaceForNewProjects` 种子走 `uniqueProjects`；历史遗留旧行键（缓存 `workspaceEnabled`）成死条目，无害不清理（读取只走当前行 id）。
- **D6 worktree 库存不跨行合并**：`_worktreeDirs` 按行 id 键控；当前行的库存查询不回退旧行键。旧行名下 worktree 目录的会话经 directory 分组仍正确显示（归入「其他目录」段），仅 worktree 排序权重缺失——存量场景仅发布管理平台/opencode 两组且无 worktree，接受。
- **D7 worktree 写面归一（1次评审 IR-2）**：`_projectByCanonical` 分裂路径取当前行——`removeWorktree` / `createSessionInNewWorktree` 写入统一走当前行 id 与键位，绕开「DELETE 以旧行 pid 调用时服务端按行还是按目录定位」的不确定性（该行为未实证，归一后不再依赖）。读面（D6）维持不合并。

## 6 不做的事

- 不清理 server 旧行（上游问题；SQL 清理走桌面端 `ref-pseudo-project-cleanup` §5.2/§5.3）。
- 不做伪行指纹过滤（ref §8 裁定：指纹易误伤，病根在上游）。本设计的归一是**精确 canonical 匹配 + 官方对齐**，与该裁定不冲突。
- 不做桌面端式持久化迁移（移动端无对应键控状态）。
- 不改 `opencode_client.dart` / 上游协议。
- 不为旧行补发 worktree 查询（D6）。

## 7 评审意见

### 1次评审意见（2026-11-27，reviewer 子代理，未提交改动全量评审）

| 编号 | 优先级 | 位置 | 问题 | 修复 |
| --- | --- | --- | --- | --- |
| IR-1 | 🟡 | `conversation_screen.dart` Diff 入口 | `canDiff` 按原始 pid `projectOf` 判 `workspaceCapable`——典型分裂旧行 `vcs IS NULL` 判 false，旧行会话顶栏丢 Diff 按钮 | 已修：`projectOf(normalizedProjectId(s.projectID))` |
| IR-2 | 🟡 | `server_store.dart` `_projectByCanonical`（`removeWorktree`/`createSessionInNewWorktree`） | 同 canonical 首个匹配可能落旧行 pid：新建 worktree 以旧行 id 调 `createWorktree`、`_worktreeDirs` 落旧行键，当前行读面（D6 不回退）永远看不到 → 排序权重缺失 + 写入持续给旧行供料。改动前即存在，非本设计回归，但与本设计目标场景强相关 | 已修：`_projectByCanonical` 分裂路径取当前行（D7）；「DELETE 旧行 pid 服务端行为待确认」随写面统一绕开，不再依赖 |
| IR-3 | 🟢 | `server_store.dart` `worktreeDisplayOf`/`_hasMultipleWorktrees` | 标签判定按原始 pid，同项目两代 pid 会话标签口径不一致（分裂 + 多 worktree 场景） | 已修：`worktreeDisplayOf` 传参归一 + `_hasMultipleWorktrees` 归一比较 |
| IR-4 | 🟢 | `test/project_identity_test.dart` | ① D5 种子逻辑零测试 ② 无 ≥3 行分裂用例 ③ S4 详情页入口无 widget 级测试 | ①② 已补（D5 用例 + PI-6 三代折叠）；③ 延后（见下） |
| IR-5 | nit | `project_identity.dart` 消费点 | `uniqueProjects`/`normalizedProjectId`/`sessionsOfProject`/`projectOrderKey` 每次调用各自重建索引，`_buildItems` 每项目重复构建（~10⁵ 次 map 操作/次构建） | 不改：设计 §3.2 已声明接受该成本，实测亚毫秒级；如后续量级增长再 hoist |

**S4 widget 级测试延后说明**：详情页入口归一的行为已由 S4 store 层用例（`normalizedProjectId`）+ 全量回归覆盖；widget 级用例需要详情页完整脚手架（worktree/agent/model 拉取桩），收益/成本比低，随下一次详情页相关改动顺带补。

### 修复复审（2026-11-27）

| 编号 | 修复内容 | 复核 |
| --- | --- | --- |
| IR-1 | `conversation_screen.dart`：Diff 能力判定经 `normalizedProjectId` 归一 | ✅ analyze 零 issue |
| IR-2 | `server_store.dart` `_projectByCanonical`：`currentByPath` 优先，无分裂保持首个匹配；`removeWorktree`/`createSessionInNewWorktree` 自动跟随；新增 D7 落档 | ✅ 既有 worktree 全量测试通过（worktree_branch/reconcile/remove/shell_rescue） |
| IR-3 | `worktreeDisplayOf` 传参归一 + `_hasMultipleWorktrees` 归一比较；新增 S9b 用例 | ✅ |
| IR-4 | 新增 D5 用例（`inferWorkspaceForTesting` 入口）、PI-6 三代折叠、S9b；S4 widget 级延后并落档 | ✅ |
| IR-5 | 接受不改，声明在档（§3.2） | ✅ |

验证：`scripts/analyze.sh` 零 issue；全量 1120 测试通过（含本设计 14 用例）。

### 2次审查（2026-11-27，reviewer 子代理，未提交改动全量独立审查）

结论：**核心实现可合入，无阻塞**。独立复核了 D1-D7 语义、`projectOrderKey` 水位线折叠（归档会话先打点再移出，回退语义成立；`global\0dir` 复合键 passthrough 不误折）、`_projectByCanonical` 写面自洽、Diff 能力判定无半归一残留、全库 pid 精确比较点扫描（非 global 仅剩归一化后 4 处，无漏改）。

| 编号 | 级别 | 内容 | 处置 |
| --- | --- | --- | --- |
| NR-1 | 非阻塞 | `opencode_openapi_v2.json` 变更非行尾噪音——系 2026-11-25 桌面端主导的 2.1.3 → 2.4.1 契约升级（`ref-pin-bump-2.4.1`：+26/−1 paths 与文档记载吻合，版本锚 2.4.1），按仓库惯例应单独成 commit 并配注记 | ✅ 拆分：不卷入本功能 commit；pin commit 及注记同步（ref-pin-bump-2.4.1 §8 未做项）另行处理。1次评审「行尾噪音」表述据此订正 |
| NR-2 | nit | `dedupeProjectsByIdentity` 空 canonical 行移至尾部 | 无需改：消费点无顺序依赖（§2 裁定 4 已补记） |


