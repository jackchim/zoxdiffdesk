# M0 门禁评审包（M0-09）

## 评审结论（2026-12-17 04:17 UTC）

- 负责人 JACKCHIM 确认 **D1–D6 全部六项**，状态均为“确认”，包括 D3（未等真机测试）。
- **待办检查（不阻塞 M1）**：在 M1 MacBook Air 上运行第 4 节的滚动验收，确认 2 万行不低于 60 fps。结果不达标时重新评估 D3。
- 视觉规范的两个问题负责人未作选择，暂用默认值并标为暂定，在 M1-19 设计评审时再定：深色背景用固定色 `#111418`；统一视图和分栏视图都显示加减号列。见 `Design/visual-spec.md`。
- K：未另行指定，M1 排期先按建议值 0.1。
- M0 结束，进入 M1。D4、D5 确认后，M1 引入 SwiftTreeSitter 与 GRDB。

本文件供负责人评审 D1–D6 和 M0 演示用。设计依据：设计规划 v1.3，第 13 章 WBS 的 M0 部分。
CI：分支 `claude/project-thread-jg5m89` 上的 GitHub Actions，三个任务（golden、Linux、macOS）。

## 1. M0 各项完成情况

| 编号 | 内容 | 验收标准 | 状态与证据 |
| --- | --- | --- | --- |
| M0-01 | 工程脚手架 | 主干可构建，CI 每次推送跑单元测试 | 完成。根 `Package.swift` 含 7 个模块（DiffCore、GitKit、Highlight、ReviewStore、RepoWatch、DiffUI、AppFeature）+ `zdd-bench` 工具；App 工程用 XcodeGen 由 `project.yml` 生成；macOS 构建开启“警告即错误”；未签名 app 在 CI 中构建成功 |
| M0-02 | git 探测与 ProcessRunner | 流式读取 log/diff，取消时子进程退出 | 完成。`posix_spawn` 启动 git，独立进程组；取消或空闲超时会结束整个进程组；测试覆盖 3.4 MB 流式输出、取消、超时、错误分类、环境变量白名单 |
| M0-03 | diff 解析器与 golden 框架 | 20 个 golden patch 与期望 JSON 一致 | 完成。23 个 golden 样例，期望 JSON 由独立的 Python 参考解析器生成；另测试分块方式不影响结果、可逐字节还原 git 输出 |
| M0-04 | 2000 提交对照脚本 | 逐字节对照报告，失败可复现 | 完成。`zdd-bench compare` 对 apple/swift-nio 最近 2000 个提交：9697 个文件、598,627 行 diff、约 32 MB，**失败 0**，耗时 6.3 秒（Linux CI，git 2.43）。失败时报告会给出复现命令 |
| M0-05 | 10 万行滚动原型 | 2 万行 diff 在 M1 MacBook Air 上不低于 60 fps | 原型完成，**验收需在你的 Mac 上跑**（见第 4 节）。CI 虚拟机上的离屏基准仅作参考，见第 3 节 |
| M0-06 | 跨行选择与复制 | 跨 3 行以上选择，按侧复制正确 | 完成并有单元测试（选区模型、按侧复制）；交互手感需你在原型窗口里试一下 |
| M0-07 | 沙盒内调用 git | 书面结论，确认 D6 | 完成，CI 实测。沙盒内系统 git 直接拒绝运行（`xcrun: cannot be used within an App Sandbox`），Homebrew git 不可见，仓库目录无授权不可读，HOME 指向沙盒容器。结论见 `docs/M0-07-sandbox.md`，建议确认 D6 |
| M0-08 | 视觉规范初稿 | 浅色与深色两套样张 | 完成。`Design/visual-spec.md`，样张 `Design/specimen-light.svg`、`Design/specimen-dark.svg`；颜色取自规划 §7，CI 检查样张与代码中的色板一致、正文对比度不低于 4.5 |

## 2. 决策 D1–D6：建议

| 决策 | 内容 | M0 证据 | 建议 |
| --- | --- | --- | --- |
| D1 | SwiftUI 外壳 + AppKit 核心，macOS 15 | App 外壳（SwiftUI）与 DiffUI（NSTableView 包装）在 Xcode 16.4 下构建通过 | 确认 |
| D2 | 使用 git CLI | 2000 提交逐字节一致；安全加固测试证明仓库配置的钩子、过滤器、textconv、外部 diff、懒拉取都不会被执行 | 确认 |
| D3 | NSTableView + Core Text | 10 万行原型可用；CI 虚拟机平滑滚动 p95 9.9 ms | 待你在 M1 Air 上跑完 60 fps 验收后确认 |
| D4 | SwiftTreeSitter | M0 未引入依赖，只建了语言注册表的骨架 | 确认后在 M1 引入 |
| D5 | SQLite + GRDB | M0 未引入依赖，只定义了评审记录的键和模式版本 | 确认后在 M1 引入 |
| D6 | Developer ID + 公证、Hardened Runtime、不用沙盒、Sparkle | M0-07 实测：沙盒内 git CLI 不可用 | 确认。签名和公证需要你的 Apple 开发者账号，M0 未配置 |

## 3. 原型数据（CI，仅供参考）

macOS CI 虚拟机（VirtualMac2,1，macOS 15.8.3），10 万行，离屏布局 + 绘制，单帧预算 16.67 ms：

- 平滑滚动（每帧 3 行）：平均 5.06 ms，p95 9.91 ms，p99 15.28 ms，超过 25 ms 的帧 0.33%。
- 拖动滚动条（每帧 400 行）：平均 12.36 ms，p95 22.06 ms，超过 25 ms 的帧 2.5%。

虚拟机没有真实显示器和 GPU，这不是 60 fps 测量。拖动滚动条的长尾值得在真机上看一下。

## 4. 需要你在 Mac 上做的验收（约 5 分钟）

需要 Xcode 16.4 或更新版本，macOS 15。

```sh
git clone https://github.com/jackchim/zoxdiffdesk.git
cd zoxdiffdesk && git checkout claude/project-thread-jg5m89
cd Prototypes/ScrollProto
swift run -c release scroll-proto --autoscroll --rows 20000 --seconds 20
```

窗口会自动滚动 20 秒后退出并打印报告。合格线：至少 99% 的帧在一次刷新内完成（报告最后一行）。

选择与复制：

```sh
swift run -c release scroll-proto
```

在左侧或右侧拖动选中 3 行以上，按 ⌘C，粘贴到任意文本编辑器，应只包含那一侧的文本。

## 5. 与规划的偏差

1. GitKit 依赖 DiffCore（规划的模块图里两者平级）。GitKit 直接产出 DiffCore 的模型类型，省掉一层转换。
2. `git for-each-ref` 没有 `-z` 选项，引用列表改用不会出现在引用名里的分隔符解析。
3. App 工程用 XcodeGen 生成，`.xcodeproj` 不入库。
4. 额外固定 `diff.suppressBlankEmpty=false`，否则用户配置会改变空上下文行的前缀，导致解析与 git 不一致。
5. SwiftTreeSitter 和 GRDB 等 D4、D5 确认后再引入（新增第三方依赖需要你同意）。
6. golden 样例 23 个（规划要求 20 个）。
7. 不再使用 Foundation 的 `Process`：它在 Linux 并发测试中会丢失尾部输出和退出通知，在 macOS 测试中会卡住，也无法把 git 放进独立进程组。改为 `posix_spawn`。
8. 视觉规范有两个待你决定的问题，见 `Design/visual-spec.md` 末尾。

## 6. K 校准

规划中 K = 智能体日历耗时（工作日）÷ 规模（人日当量），默认 0.3。

M0-01 到 M0-08 规模合计 19 人日当量。本次由一个智能体串行完成，墙钟时间约 1 小时 20 分钟（含等你开仓库权限的约 10 分钟、CI 等待和 4 轮修复），按每个工作日 8 小时折算约 0.17 个工作日，实测 K 约 0.01。

这个数字偏乐观：M0 都是原型，没有评审智能体参与，M0-05 的真机验收也还没做。建议重新排期时取一个保守值，比如 0.1，再用 M1 第一周的实测修正：

```sh
WBS_K=0.1 python3 tools/gen_wbs.py
```
