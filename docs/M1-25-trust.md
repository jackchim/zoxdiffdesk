# M1-25 仓库信任检测与安全模式（已批准）

**评审结论（2026-12-17 04:52 UTC）**：负责人按现状批准，包括默认安全模式、信任只对本次打开有效、弹窗文案留待 M1-19 定稿。

对应规划 §9.2。验收标准：**不受信任的仓库不运行任何外部过滤器或钩子。**

## 打开仓库的流程

1. 先用 `rev-parse` 探测仓库。若 git 因“仓库属于其他用户”拒绝读取，界面询问是否**仅本次会话信任**。
   同意后只在命令行加 `-c safe.directory=<路径>`，**从不写入全局 git 配置**，关掉应用即失效。
2. 用 `git config --show-scope --get-regexp` 读取仓库本地（local / worktree 作用域）里会让 git 运行命令的键：
   `filter.*.clean|smudge|process`、`diff.*.textconv|command`、`diff.external`、`core.fsmonitor`。
3. 一个都没有：直接打开（普通模式）。
4. 有任何一个：先弹窗列出这些键和值，默认按钮是“以安全模式打开”，另一个选项是“信任过滤器”。

## 三种模式下会运行什么

| 来源 | 普通 | 安全模式 | 信任过滤器 |
|---|---|---|---|
| 钩子（hooks） | 不运行 | 不运行 | 不运行 |
| fsmonitor | 不运行 | 不运行 | 不运行 |
| `diff.external`、diff 驱动、textconv | 不运行 | 不运行 | 不运行 |
| 网络传输（含部分克隆的懒加载） | 不运行 | 不运行 | 不运行 |
| 仓库自带的 clean / smudge / process 过滤器 | 无 | **全部置空** | 运行 |

- 钩子、fsmonitor、网络传输在每次 git 调用上都由全局参数关掉（`core.hooksPath=/dev/null`、`core.fsmonitor=false`、`protocol.allow=never`）。
- diff 驱动和 textconv 由 `--no-ext-diff --no-textconv` 关掉，任何模式都不开。
- 安全模式对仓库里定义的每个过滤器加 `-c filter.<名>.clean= smudge= process= required=false`。
- 用户全局配置里的过滤器（例如 Git LFS）不在询问范围内，照常运行，因为那是用户自己装的。

## 测试

`OpenRepositoryTests` 用一个“恶意仓库”夹具：它配置了过滤器、diff 驱动、textconv、`diff.external`、fsmonitor 和钩子，
每个命令一旦运行就会写一个标记文件。
- 不带决定打开：返回“需要决定”，列出全部键，标记文件一个都没有。
- 安全模式打开并读日志、diff、文件内容：标记文件一个都没有。
- 信任过滤器打开：只有 clean / smudge / process 的标记出现，diff 驱动、textconv、钩子等仍然没有。
- 仅本次会话信任：`safe.directory` 只出现在命令行参数里，仓库配置不变。CI 里没法造出“属于其他用户”的仓库，所以这一项只测了 git 报错的识别，真实场景要在 Mac 上手动验一次。

## 评审时确认的取舍

- 默认按钮是“以安全模式打开”，而不是“信任”。
- 信任只对本次打开有效，暂不记住；下次打开同一仓库还会再问。若希望记住，可以在 M1 后续加“记住此仓库”的选项。
- 弹窗文案目前是英文占位，等 M1-19 高保真设计统一定稿。
