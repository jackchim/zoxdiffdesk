# v0.0.2 实现说明

## 模块

| 文件 | 内容 |
| --- | --- |
| `Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift`（新） | `KeyboardTarget`、`takesKeyboard`、`measuresRowsAgain`；`ControlFinderView` 负责查找，`KeyboardAnchorView`、`RowMeasurerView` 继承它 |
| `Packages/AppFeature/Sources/AppFeature/SidePane.swift`（新） | `SidePaneLimits`（宽度计算）、`WindowLayout`（窗口尺寸）、`SidePane`（分栏视图） |
| `Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift`（新） | 把 SwiftUI 行限制在可视区内 |
| `DiffTextView.swift` | 列宽设置顺序；横向滚动与尺寸变化时重排 SwiftUI 行 |
| `CommitReview.swift` | `CommentEditorID`、`keyboardRequest`、`keyboardTaken(by:)` |
| `ThreadView.swift` | 编辑框接收键盘请求；单条评论用单数文案 |
| `RootView.swift` | 提交列表、搜索框接入锚点；空状态填满列；Esc 回到列表 |
| `DetailView.swift`、`WorkingTreeView.swift` | `HSplitView` 换成 `SidePane` |
| `ZoxDiffDeskApp.swift` | 最小与初始窗口尺寸 |
| `ci/ui-test.sh` | 备份并恢复用户偏好；增加单提交浅克隆夹具 |

## 关键函数

- `SidePaneLimits.width(chosen:available:)`：`chosen` 为 0 表示用户没选过，用 `ideal`；结果夹在最小值与“可用宽度 − 400”之间。
- `ViewportRowView.frame(in:seen:)`：纯函数，回弹滚动越过两端时仍留在行内。
- `KeyboardAnchorView.serve()`：`request` 与上次应答过的值相同就不动作；请求变回 nil 后，同一个值算新请求。

## 配置

| 键 | 含义 | 默认 |
| --- | --- | --- |
| `fileTreeWidth` | 文件树宽度 | 0（用 260） |
| `workingTreeListWidth` | 未提交文件列表宽度 | 0（用 280） |

UI 测试新增环境变量 `ZDD_SHALLOW_FIXTURE`，由 `ci/ui-test.sh` 设置。

## 与上一版的差异

- 最小窗口宽度由 1000 变为 1150；保存过更窄尺寸的用户，下次打开时窗口会变宽。
- 文件树默认 260 点，不再占详情区的一半。
- UI 测试运行时临时切到英文键盘，结束后切回用户的输入法。
- UI 测试改为向应用打字，不再向指定控件打字：焦点不对就会失败，也不受系统输入法气泡干扰。
