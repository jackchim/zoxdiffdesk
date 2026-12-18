# M1-23 负责人试用一周

M1 的界面与自动化测试已完成，CI 在 macOS 与 Linux 上全绿。按计划，下一步由负责人在自己的 Mac 上日常使用一周，记录问题；之后进入 M1-24 MVP 门禁评审。

## 负责人决定

- 2026-12-17：负责人同意开始一周试用（M1-23）。
- 2026-12-17：负责人同意 CI 性能检查只在超过目标 2 倍时失败，每次照常打印是否达标；是否达标按设计 §8 在基准机上判定。

## 构建（本机，未签名）

```sh
git clone https://github.com/jackchim/zoxdiffdesk.git
cd zoxdiffdesk
git switch claude/project-thread-jg5m89
brew install xcodegen          # 若尚未安装
ci/build-app.sh
open build/DerivedData/Build/Products/Debug/ZoxDiffDesk.app
```

签名与公证（D6）需要负责人的 Apple 开发者账号，尚未配置。本机构建的 app 可直接打开。

## 建议每天试一遍的用户故事

| 编号 | 做法 |
| --- | --- |
| US-01 | 把仓库文件夹拖进窗口，或 ⌘O 打开；重启后它在最近列表第一位 |
| US-02 | ⇧⌘R 聚焦范围输入框，输入 `main..feature` |
| US-03 | 选一个提交，左侧文件树的 +/− 与 `git show --stat` 一致 |
| US-04 | ⌘1 / ⌘2 切换统一与并排视图，重启后保持 |
| US-05 | 改动行里变化的词有加深底色，代码有语法颜色 |
| US-06 | 点折叠条的“向上展开 20 行”“向下展开 20 行”或“全部展开”，行号连续 |
| US-07 | 点行号写评论（按住 ⇧ 再点可选多行），⌘↩ 提交；重启后仍在 |
| US-08 | V 标记文件已查看，文件折叠，顶部进度更新；重启后保持 |
| US-09 | 提交头部菜单设置状态（⌥A 通过 / ⌥R 要求修改），列表徽章与过滤器同步 |

导航：J/K 上下提交，N/P 上下 hunk，]/[ 上下文件，空格折叠，⌥⌘B 显示或隐藏文件树，⌘R 重新读取历史。

## 已知缺口与风险

- ⌘F（查找）、⌘L（跳到行）、⇧⌘P（命令面板）尚未实现（US-13，R 级）。
- 并排视图左右两半各自截断长行，不能各自横向滚动。
- 编码：`working-tree-encoding` 文件在 git 中按 UTF-8 存储，只有遇到非法 UTF-8 时才用属性里的编码，与设计 §6.2 第 3 条不同（见 docs/contracts.md）。
- 性能数字都来自 CI 共享机器，波动很大；是否达标按 §8 在 M1 MacBook Air 上判定，尚未测。60 fps 滚动也待在 M1 Air 上确认。
- 10 万提交仓库的首屏取决于仓库是否有 commit-graph 文件：没有时 `git log --topo-order` 要先遍历全部历史。（M2 已改：提交列表改用 git 默认顺序，首屏不再依赖 commit-graph，见 docs/M2-decisions.md。）

## 记录问题

试用中遇到的问题请直接发给 Claude，注明是哪个用户故事、仓库大小和复现步骤。
