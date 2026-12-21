# v0.0.2 测试与验证

环境：Mac15,7（Apple M3 Pro，36 GB），macOS 27.2.1，Xcode 27.2，git 2.54.0；内建屏 120 Hz，外接屏 60 Hz。日期 2026-12-20。

## 自动化测试

| 项目 | 命令 | 结果 |
| --- | --- | --- |
| 严格编译（警告即错误） | `ZDD_WERROR=1 swift build --build-tests` | 通过，0 警告 |
| 单元与集成测试 | `ZDD_TIMINGS=alone swift test --skip-build` | 355 项通过 |
| 计时测试（各自单独跑） | `swift test --skip-build --filter …`（`ci.yml` 里的 5 组） | 通过，数值见下 |
| UI 测试 | `ci/ui-test.sh` | 9 项通过 |
| App 构建与隐私清单 | `ci/build-app.sh` | 通过 |
| golden、设计稿、文案、SBOM | `ci/check-golden.sh`、`ci/check-design.sh`、`ci/check-strings.sh`、`ci/sbom.py` | 通过 |

计时：5000 行提交首屏中位 68 ms（目标 300）；10 万提交首屏 408 ms，有 commit-graph 时 134 ms（目标 500）；
50 MB 提交打开 1667 ms，主线程最长停顿 2 ms，内存峰值 204 MB（上限 400）。

## 新增用例

- `DiffTableLayoutTests`（4 项）：列宽随窗口变化、长行后切并排、文件头跟随横向滚动、可视区计算的边界。
- `KeyboardAndPaneTests`（6 项）：分栏宽度、最小窗口、评论焦点请求只应答一次、锚点查找与重试。
- `KeyboardFocusUITests`（6 项）：R-2、R-5 至 R-9 的端到端检查。

`KeyboardReviewFlowUITests` 改为向应用打字。这台 Mac 启用了两个输入法，系统的输入法气泡会被 XCUITest 当成挡路的对话框，
原写法因此随机失败。新写法更严：焦点不在目标控件上就会失败。

定稿前的一次全量运行有 3 项失败：当时系统处于拼音输入法，打的 “jn” 变成了“机呢”。用例现在先切到英文键盘，结束后切回；
之后特意选中拼音重跑，9 项全部通过，输入法也恢复为拼音。

## 反证

撤掉修复后，对应用例必须变红；检查后源码已恢复。

| 撤掉的修复 | 变红的用例 |
| --- | --- |
| 列宽设置顺序 | `theColumnFollowsTheWindowBothWays`、`splitViewFitsTheWindowAfterALongUnifiedLine` |
| 可视区定位 | `fileHeadersStayInViewBesideALongLine` |
| 评论焦点请求 | `anOpenedCommentEditorAsksForTheKeyboardOnce` |
| 只应答一次 | `aRequestIsAnsweredOnceAndNotRepeatedByRedraws` |
| 锚点、重新测量行高、保存宽度、窗口尺寸（在临时副本里） | `KeyboardFocusUITests` 6 项全部 |

## 回归与真机对照

| 场景 | 修复前 | 修复后 |
| --- | --- | --- |
| 窗口由 1700 缩到 1300 | 可视 400，列宽 558 | 相等 |
| 202 字符的行，1440 宽窗口 | Viewed 在窗口外（1700 宽时位于 x=2689，右边缘 1800） | x=1511，右边缘 1584 |
| 同一提交切到并排 | 列宽仍为 1619 | 618，等于可视宽度 |
| 1–2 个提交的行高 | 24 | 44；浅克隆边界行 60 |
| Release 版滚动 2 万行约 9 秒 | 掉帧 7 次，共 66.7 ms；更新 p95 2.8 ms（`main`） | 掉帧 2 次，共 16.7 ms；更新 p95 3.3 ms |

滚动一行的“修复前”测的是 `main` 而不是 `923522b`，两者之间还有其他改动，只能说明没有明显退化。

## 推理一致性

不适用：应用不含模型。

## 没有覆盖

- macOS 15 和 26：本机没有，推送后由 `regress.yml` 验证。Xcode 16.4 的编译同样如此。
- M1 Air 的滚动验收、大型仓库夜间基准、libFuzzer（Xcode 工具链不带）。
