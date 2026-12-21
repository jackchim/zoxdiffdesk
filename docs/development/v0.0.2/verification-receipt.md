# 验证回执（L2 全量）

**档位**：L2 　**判档理由**：跨模块（App、AppFeature、DiffUI、ci）

## 1. 改动意图

让键盘焦点落在用户正要用的控件上，并让 diff 与各栏始终完整显示在窗口内。

## 2. 讲一遍

路径一：点行号写评论。

| # | file:line | 这一跳之后的具体状态 | 指得出来？ |
|---|---|---|---|
| 1 | `Packages/AppFeature/Sources/AppFeature/CommitReview.swift:760` | 点第 3 行（新侧），`startDraft(file: 0, side: .new, lines: 3...3)` | 是 |
| 2 | `Packages/AppFeature/Sources/AppFeature/CommitReview.swift:769` | `keyboardRequest == .draft(-1)`，随后 `rebuild()` 插入评论行 | 是 |
| 3 | `Packages/AppFeature/Sources/AppFeature/ThreadView.swift:86` | `wantsKeyboard == true`，锚点收到 `request == 1` | 是 |
| 4 | `Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:125` | 找到覆盖中心点的 `NSTextView`，它成为第一响应者 | 是 |
| 5 | `Packages/AppFeature/Sources/AppFeature/CommitReview.swift:775` | `keyboardRequest == nil`，之后重绘不再抢焦点 | 是 |
| 6 | `Packages/AppFeature/Sources/AppFeature/ReviewKeys.swift:18` | 第一响应者是 `NSText`，按 J 返回 false，字母进编辑框 | 是 |

路径二：窗口缩窄。

| # | file:line | 这一跳之后的具体状态 | 指得出来？ |
|---|---|---|---|
| 1 | `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift:220` | 可视宽度 558 变 400：`minWidth` 先降到 400 | 是 |
| 2 | `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift:221` | `width == 400`，不再被旧下限 558 挡住 | 是 |
| 3 | `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift:245` | 可见的 SwiftUI 行标记为需要布局 | 是 |
| 4 | `Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift:36` | 文件头宽度等于可视宽度 400 | 是 |

## 3. 认假设

| # | 假设 | 证据 | 状态 | 假设为假的后果 |
|---|---|---|---|---|
| 1 | AppKit 把 `width` 限制在 `minWidth` 以上 | 反证测试：调换顺序后 `theColumnFollowsTheWindowBothWays` 失败 | 已验证 | 列宽修复无效 |
| 2 | 滚动通知发出时，悬浮文件头已经移动到位 | 测试输出：滚到 350 时文件头在 0，滚到 900 时在 350 | 已验证（为假，已改为在布局阶段定位） | 横向滚动时文件头滞后一步 |
| 3 | 提交行被压扁是新加的列表焦点造成的 | 关掉焦点后仍为 24；基线 `923522b` 也是 24 | 已验证（为假） | 会误删焦点修复 |
| 4 | 压扁由大提交占住主线程造成 | 基线上 1、2 个提交为 24，3、5 个为 44，与提交大小无关 | 已验证（为假） | 只加行高下限，浅克隆边界行仍被裁 |
| 5 | 搜索框设 `FocusState` 无效 | 真机：`main` 与 `923522b` 上按 ⌥⌘F 后搜索框均无焦点 | 已验证 | 锚点多余 |
| 6 | macOS 15 / 26 上控件同样由 `NSTextField`、`NSTableView` 实现 | 无 | 不可验证：缺对应系统的机器，由 `regress.yml` 验证 | 锚点放弃，退回需要点鼠标 |

## 4. 先预测再跑

预期值是测试里先写好的断言，或运行前的判断。

| # | 跳（file:line） | 预期状态 | 实测状态 | 分叉？ |
|---|---|---|---|---|
| 1 | `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift:245` | 滚到 350、900 时，文件头左边缘为 350、900 | 首次运行为 0、350；改为布局阶段定位后为 350、900 | **是** |
| 2 | `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift:221` | 窗口 900→500→700→420→419，列宽都等于可视宽度 | 相等 | 否 |
| 3 | `Packages/AppFeature/Sources/AppFeature/RootView.swift:599` | 关掉列表焦点后，行高恢复 44 | 仍为 24 | **是** |
| 4 | `Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:73` | 重新测量后，浅克隆两行为 44、60 | 44、60 | 否 |

**第一偏离点**：第 1 行。**被证伪的是 §3 的哪条假设**：第 2 条；第 3 行的分叉证伪第 3 条。

## 5. 探针复查

### 5a. 通用检查表

| 项 | 适用 / 不适用 / 已处理 | 理由 或 file:line |
|---|---|---|
| NULL / nil | 已处理 | 不在窗口或没有请求时直接返回，`Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:124` |
| 空集合 | 已处理 | 列表 0 行不测量，`Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:70` |
| 边界值 | 已处理 | 回弹越界夹在行内，`Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift:52` |
| 类型转换 | 不适用 | 只有 `Double` 与 `CGFloat` 互转，macOS 上等宽 |
| 单位 | 不适用 | 全部是点 |
| 精度 | 不适用 | 布局容差 1 点，测试按此断言 |
| 并发 | 已处理 | 全部在主线程；延后执行用弱引用，`Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:120` |
| 生命周期 | 已处理 | 重试最多 20 次后停止，`Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:127` |
| 状态机 | 已处理 | 请求、应答、清除三态，`Packages/AppFeature/Sources/AppFeature/CommitReview.swift:775` |
| 缓存 | 不适用 | 没有动文本布局缓存 |
| 数据库事务 | 不适用 | 没有动评审数据库 |
| API 返回值 | 已处理 | `makeFirstResponder` 返回 false 时重试，`Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift:125` |
| 错误处理 | 不适用 | 没有新增会抛错的调用 |
| 权限 | 不适用 | 没有新增文件或网络访问 |
| 时间 / 时区 | 不适用 | 没有动日期 |

| 新增分支 | 触发它的具体输入 |
|---|---|
| 同一行已有草稿 | 在第 2 行连点两次行号 |
| `request` 变回 nil 时清空 `served` | 评论框拿到焦点后，再点同一行 |
| 行数超过 10 不测量 | 打开有 11 个以上提交的仓库 |
| `seen.width >= bounds.width` | 没有长行的提交 |

## 6. 实际执行

### 6a. 软件验证

```
$ swift test --skip-build --filter 'DiffTableLayoutTests|KeyboardAndPaneTests'
Test run with 4 tests in 1 suite passed
Test run with 6 tests in 1 suite passed
$ ci/ui-test.sh
9 个用例全部 passed，退出码 0
```

| 项 | 填写内容 |
|---|---|
| 通过判据 | 列宽与可视宽度相差不到 1 点；直接打字后 `commentEditor` 的值为 “Why j n v here?”；J 之后标题为 “Change two files” |
| 走到改动行的证明 | 撤掉修复后，单元测试 5 项、UI 测试 6 项变红（见 `04-testing.md` 的反证表） |

### 6b. 其它执行

```
$ ZDD_TIMINGS=alone ci/watchdog.sh 480 swift test --skip-build
355 项通过
$ ci/build-app.sh
app built，隐私清单通过
```

| 类别 | 状态 |
|---|---|
| 编译 / 构建 | 通过（警告即错误） |
| 单元测试 | 通过（355 项） |
| 集成测试 | 通过（含在上面的 355 项与 9 项 UI 测试中） |
| 手动验证 | 真机逐条操作 R-2 至 R-9，Instruments 测滚动 |

## 7. 剩余风险与未验证项

- 不可验证项：macOS 15 / 26 与 Xcode 16.4，缺对应机器，推送后看 `regress.yml` 与 `ci.yml`。
- 未验证项：M1 Air 上的帧率，缺该机型。
- 需要人确认：最小窗口宽度提高到 1150 是否合适；它由各栏最小宽度相加得出，设计稿没有规定。
