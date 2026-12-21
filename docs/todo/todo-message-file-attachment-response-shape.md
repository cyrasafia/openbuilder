# TODO: 权威 user message 附件只解析 `uri`，`data`/`mime`/`source` 响应被丢弃

> 状态：✅ 已修复（2026-12-21，评审无阻塞） ｜ 优先级：中 ｜ 发现：2026-12-21，2.4.1 pin 消费面评审 ｜ 关联设计：[`design-image-attachment-thumbnail.md`](../design/design-image-attachment-thumbnail.md)

## 现象

REST 历史消息或权威消息回填中的 user message 附件使用标准 `Prompt.FileAttachment` 时，`FileAttachment.fromJson`（`lib/domain/models.dart`）只读取顶层 `uri`、`name`、`description`。标准响应没有顶层 `uri`，因此 `uri` 变成空字符串，`data`、`mime` 与 `source` 也全部丢失。

乐观消息和部分测试使用请求侧 `{uri, name}` 形状，暂时覆盖不到这个问题。

## 根因

OpenAPI 把两个附件结构分开定义：

- 请求侧 `PromptInput.FileAttachment`：必填 `uri`。
- 响应侧 `Prompt.FileAttachment`：必填 `data`、`mime`、`source`；`source` 为 `{type:"inline"}` 或 `{type:"uri", uri}`。

2.1.3 与 2.4.1 pin 的这两个 schema 相同，因此这是既有解析缺口，不是 2.4.1 升级引入的变化。现有附件 fixture 多数只构造请求侧 `{uri, name}`。

2026-12-21 在本机 2.6.4 服务上只读抽样 3 个带附件的 user message，均为 `data`/`mime`/`name`/`source` 结构且无顶层 `uri`。该抽样是旁证；决定性依据是两版 pin 的 schema 一致。

## 影响

- 历史消息、他端消息和回填消息中的附件可能无法显示缩略图，也无法取得打开/下载所需的 URI 或内联数据。
- 文本消息不受影响。
- 本端乐观插入的 `uri` 形状附件不受影响。

## 修复方向

1. 扩展 `FileAttachment`，同时兼容响应侧与请求侧形状：
   - 保留顶层 `uri` 的现有行为。
   - `source.type == "uri"` 时读取 `source.uri`。
   - 内联 `data` 与 `mime` 按现有图片缓存/下载链路选择最小适配，避免丢失 MIME。
2. 补充标准响应形状的 `fromJson`、store 回填和附件 widget 测试；保留现有 `{uri, name}` 回归用例。

## 验收标准

- [x] 标准 `Prompt.FileAttachment` fixture 解析后 URI 或内联数据可用，MIME 与文件名不丢失。
- [x] 历史/回填消息中的图片附件能显示缩略图，点击可进入既有图片查看页。
- [x] 现有 `{uri, name}` 请求侧形状与乐观消息行为不变。
- [x] `scripts/analyze.sh` 与 `flutter test` 通过。

## 实现记录（2026-12-21）

`FileAttachment` 现在保留 `mime`、`data`、`sourceType`、`sourceUri`，并通过 `resolvedUri` 按「顶层 `uri` → `source.uri` → `data:$mime;base64,$data`」归一化。`ConversationStore._toDisplay` 使用归一化后的 URI 与 MIME；旧 data URL 的 MIME 推导移入模型，`filename` 可作为 `name` 的回退。

新增标准 inline 图片、`source.uri` 优先级、inbox 缓存往返和 widget 缩略图/全屏测试。旧 `{uri, name}` 与乐观消息路径保留。

验证：`./scripts/analyze.sh` 零 issue；`flutter test` 1131 项全部通过。

遗留边界：`file://` 来源目前只保留并传递 URI，不转成可点击的会话内文件引用。现有文件页需要会话相对路径；目录外文件的打开方式另行设计。

评审结论（2026-12-21）：无阻塞。`NB-1` 记录标准 inline 附件重建后的 data URL 会进入会话缓存，属回填缩略图的预期代价，后续留意缓存体积；`NIT-1` 记录 `name` 为空字符串时不回退 `filename` 的理论缝隙，接受不改。
