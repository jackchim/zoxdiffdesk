# v0.0.2 设计

## 键盘焦点（R-2、R-5、R-6）

`KeyboardAnchor.swift` 新增视图修饰符 `takesKeyboard(_:request:taken:)`：在控件背后放一个不可见、同尺寸的 AppKit 视图，
收到新的 `request` 时，向上逐层查找覆盖自己中心点的 `NSTextField` / `NSTextView` / `NSTableView`，调用 `makeFirstResponder`。

- **为什么不用 `FocusState`**：macOS 27.2 上，对工具栏里的搜索框设 `FocusState` 没有任何效果，先调用基线的
  `moveKeyboard(to:)` 也一样（真机实测，见 `04-testing.md`）。
- **为什么只应答一次**：表格重绘会重建行视图。编辑框的请求记在 `CommitReview.keyboardRequest`，拿到键盘后立即清除，
  否则后台高亮完成时会把焦点从别处抢回来。
- **找不到控件时**：每 50 ms 重试，最多 20 次，然后放弃，不影响其他功能。
- 命令面板、查找栏、范围框继续用基线的 `focusOnAppear` / `moveKeyboard(to:)`。

## 列宽与长行（R-3、R-4）

- `updateWidth()` 先设 `minWidth` 再设 `width`。AppKit 会把 `width` 限制在 `minWidth` 以上，顺序反了，新宽度就被旧下限挡住，
  列宽总是停在上一次的值。
- SwiftUI 行（文件头、折叠条、占位条、评论）改由 `ViewportRowView` 承载：宽度取可视区，横向位置跟随滚动。
  定位放在布局阶段而不是滚动通知里，因为悬浮文件头由 AppKit 在通知之后才移动，在通知里读到的是旧坐标。

## 分栏（R-7、R-8）

- `SidePane` 取代 `HSplitView`。后者每次重建都按比例重新分配，而切换提交必然重建。宽度存 `UserDefaults`
  （`fileTreeWidth`、`workingTreeListWidth`）。窗口变窄时文件树先让位，存储的选择不变，变宽后恢复。
- 窗口最小宽度由各栏最小宽度相加得出：220 + 340 + 180 + 400 + 10 = 1150。首次尺寸 1440 × 900。
- 分隔条以滑块语义暴露给辅助功能，可读数值、可增减。

## 提交行高（R-9）

macOS 27.2 上，SwiftUI `List` 首次布局时如果只有 1–2 行，行高停在 24 点，直到下次重载。`measuresRowsAgain(when:)` 在行数变化后
让表格重新测量。只处理 10 行以内的列表，避免翻页时白算。

## 数据流

点击行号 → `CommitReview.startDraft` 设 `keyboardRequest` → 表格重建该行 → `DraftView` 传 `wantsKeyboard`
→ 锚点把编辑框设为第一响应者 → `keyboardTaken` 清除请求。

## 风险与回退

| 风险 | 应对 |
| --- | --- |
| 将来 SwiftUI 不再用 `NSTextField` / `NSTableView` 实现控件 | 锚点找不到控件就放弃，退回“需要点一下鼠标”；UI 测试会变红 |
| 未在 macOS 15 / 26 真机上运行 | 只用 macOS 15 起就有的 API；推送后由 `regress.yml` 验证 |

回退：还原本版提交即可。新增的两个偏好键旧版本会忽略，评审数据不受影响。
