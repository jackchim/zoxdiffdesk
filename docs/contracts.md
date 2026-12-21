# 接口契约 C1–C3（已冻结）

规划 §13.4.1 规定：契约冻结后，各模块只依赖契约编程；冻结和变更都要负责人批准。
契约代码放在各包的 `Contracts/` 目录，改动这些文件需要审批。

**评审结论（2026-12-17 04:39 UTC）**：负责人批准按现状冻结 C1、C2、C3，包括下文列出的六处与规划不同的取舍。
此后 `Contracts/` 目录下的文件按变更规则修改，改动需负责人批准。

| 契约 | 文件 | 批准点 | 状态 |
|---|---|---|---|
| C1 | `Packages/GitKit/Sources/GitKit/Contracts/GitBackend.swift`、`Packages/DiffCore/Sources/DiffCore/Contracts/Model.swift` | M1-01 | 已冻结（12-17） |
| C2 | `Packages/DiffCore/Sources/DiffCore/Contracts/DisplayRow.swift` | M1-01 | 已冻结（12-17） |
| C3 | `Packages/ReviewStore/Sources/ReviewStore/Contracts/ReviewSchema.swift`，以及 `ReviewStore.swift` 里 `ReviewStore` 的公开方法 | M1-03 | 已冻结（12-17） |

变更规则（照搬规划）：C1、C2 只允许新增可选字段；破坏性变更需负责人批准，并在同一次合入中更新
`FakeGitBackend` 的 fixture。C2 新增行类型时要附渲染示例。C3 的表结构只能通过新迁移改，接口随迁移版本走。

## C1：Git 访问接口

`GitBackend` 协议，七个方法：

| 方法 | 作用 |
|---|---|
| `repositoryInfo()` | 顶层目录、git 目录、是否浅克隆、对象格式（SHA-1/SHA-256） |
| `resolve(_:)` | 把引用名、短哈希解析成完整对象名 |
| `log(_:paths:skip:limit:)` | 提交列表，可按路径过滤、分页 |
| `diff(from:to:options:)` | 一个提交相对父提交的 diff，按文件流式返回 |
| `worktreeDiff(staged:options:)` | 工作区未暂存或已暂存的改动 |
| `blob(_:)` | 读取文件内容 |
| `refs()` | 分支、标签及其上游 |

错误约定：未知的引用名抛 `GitError.failed`；对象不存在抛 `GitError.missingObject`；调用方取消时停止底层 git 进程。

**FakeGitBackend**（`Packages/GitKit/Sources/GitKit/FakeGitBackend.swift`）：界面和测试不需要 git 就能跑。两种造法：

- `FakeRepositoryBuilder`：用补丁文本逐个提交造一段线性历史，对象名确定（`0…01`、`0…02`），适合界面 fixture。
- `FakeGitBackend.capture(_:)`：从真实仓库抓取一份快照，之后离线使用。

契约测试 `ContractTests.fakeMatchesCLI` 用同一个临时仓库（4 个提交，含重命名、二进制文件、标签和未暂存改动）比较
`FakeGitBackend` 和 `CLIGitBackend`，七个方法的结果和错误类型逐项一致。QA 按 C1 写集成测试时直接用这个 fake。

### 与规划 §5.1 的出入

1. **Commit 的字段**：规划写的是 `author: Signature, committer: Signature`，实现是平铺的
   `authorName`、`authorEmail`、`authorDate`、`committerName`、`committerDate`。M0 的解析器和基准测试已按平铺字段跑通；
   改成 `Signature` 只是换个包装，我建议保持平铺。
2. **FileDiff 的形状**：规划的 `FileDiff` 带 `kind`、`oldBlob`、`newBlob`、`id`。实现保留 git 原始记录（`raw: RawEntry`，
   含状态、相似度、两个 blob 名、模式）和整段补丁字节（`storage`），行文本按字节区间引用，不复制。
   这是 M0-03 解析器的格式，零拷贝且能逐字节还原补丁（黄金测试依赖这一点）。
3. **DiffLine.text**：规划是 `Substring`，实现是 `storage` 里的字节区间 `textRange`。原因同上：非 UTF-8 文件也能原样保留。
4. **提交列表的顺序**（M2，2026-12-17）：规划 §6 和附录 A.3 的 `git log` 带 `--topo-order`，实现去掉了，按 git 默认顺序
   （提交时间从新到旧，边遍历边输出）。原因：没有可用的 commit-graph 文件时（新克隆没有，浅克隆用不了），`--topo-order`
   要先遍历全部历史才输出第一个提交，Linux 内核仓库首屏约 7 秒。方法签名不变，顺序从来不在契约里。详见 docs/M2-decisions.md。

**新增可选字段（M2-06，按“只允许新增可选字段”的规则）**：`FileDiff.deferred: DeferredBody?` 和
`DiffOptions.deferLargeBodies`（默认关闭）。打开后，超过 5,000 行改动或 2 MB 补丁的文件只保留 hunk 头和计数，
`deferred` 记下增删行数与总行数，`lines` 为空；`FileDiff.loadingDeferredLines()` 在点“加载 diff”时补齐，结果与完整解析逐项相同。
默认行为和黄金测试不变。

## C2：显示行模型

渲染层只消费展平后的 `[DisplayRow]`，一个元素对应表格一行：

| 行类型 | 含义 |
|---|---|
| `fileHeader(file:)` | 文件标题行 |
| `hunkHeader(file:hunk:)` | `@@` 行 |
| `expander(file:gap:)` | 两个 hunk 之间（或文件开头）被隐藏的未改动行，点开可展开 |
| `unified(LineRef)` | 统一视图的一行 |
| `split(file:left:right:)` | 并排视图的一行；删除段和紧随的新增段逐行配对，多出的一侧为空 |
| `thread(ThreadID)` | 内嵌评论线程，插在锚定行之后 |
| `placeholder(file:reason:)` | 二进制、无内容变化、过大（默认超过 2 万行；`deferred` 的文件在加载前总是显示这张卡片）、手动折叠、已查看折叠 |

`DisplayRowBuilder` 负责生成；切换统一/并排视图只重建行数组，不重新调用 git。

**1.1 新增（2026-12-18，按"只增"规则，评审见 `docs/1.1-plan.md`）**：`Placeholder` 加两个原因。
`lfsPointer(old:new:)`：Git LFS 指针文件显示为"Git LFS 对象：1.2 MB → 1.5 MB · sha256 1a2b3c4d → 5e6f7a8b
［显示指针文本］"；`submodule(SubmoduleChange)`：子模块显示为"子模块：1a2b3c4d → 5e6f7a8b · 新提交 3 个
［显示原文］"，下面每个提交一行（"+ 提交标题"，回退为"− 提交标题"）。`DisplayRowBuilder` 加可选参数
`submoduleLogs`、`pointerText`，默认值不改变已有行为；文件上有评论时仍显示原文行。

1.1-03（2026-12-18）：`FileDiff` 加只增字段 `combinedParents`（普通 diff 为 0）。合并提交的组合差异（`--cc`）
不加新的行类型，仍用 `unified` 行：符号列显示每个父提交一个标记，例如
"`++` both"（结果新加、两个父提交都没有）、"`- ` main"（第一个父提交有、合并去掉了）；左侧只显示结果的行号。

**高亮区间格式**：`LineDecorations` 每行两组区间，`syntax`（语法高亮，`HighlightSpan` = 区间 + `TokenKind`）和
`emphasis`（行内增删强调）。区间是**相对该行文本的 UTF-8 字节偏移**。M2-13 按"只增可选字段"的规则加了 `found`（diff 内查找的命中）
和 `currentFound`（⌘G 当前停在的命中），偏移规则相同，默认为空。

### 与规划 §5.2 的出入

1. **行引用用下标**：规划的 `unified(fileID:line: DiffLine)` 直接内嵌 `DiffLine`；实现用 `LineRef(file, hunk, line)` 三个下标。
   行数组因此很小（每行 3 个整数），并且 `DisplayRow` 可以直接作为表格行的稳定标识。
2. **文件用下标**：规划用 `FileDiff.ID`（路径字符串），实现用文件在本次 diff 里的下标，同样是为了轻量。
3. **区间用 UTF-8 字节**：规划 §6 写的是 UTF-16 区间（与 `NSAttributedString` 一致）。tree-sitter 输出的是字节偏移，
   补丁本身也按字节存，所以契约里统一用字节，转换成 UTF-16 只在绘制那一步做一次。

这三处是我建议的取舍，批准契约即视为接受。

## C3：评审存储

SQLite（GRDB 7，WAL 模式，外键开启），迁移 `v1` 的建表语句与规划 §5.5 的清单逐字一致：
`repository`、`commit_review`、`file_view`、`thread`、`comment` 五张表，删除仓库时级联删除其余数据。

`ReviewStore`（actor）的公开方法：

| 方法 | 作用 |
|---|---|
| `init(url:)`、`init(inMemory:)` | 打开或新建数据库并执行迁移 |
| `repository(identity:displayName:path:)` | 按仓库身份取行号，首次打开时创建；仓库移动后保留评审数据 |
| `repositories()`、`deleteRepository(_:)` | 列出、删除仓库 |
| `setStatus(_:repo:commit:)`、`status(repo:commit:)` | 提交的评审状态：未评审、进行中、通过、需修改 |
| `setViewed(_:repo:commit:path:blob:)`、`viewedFiles(repo:commit:)` | 文件“已查看”标记，记下当时的 blob，文件变化后可失效 |
| `addThread(_:repo:)`、`threads(repo:commit:)`、`observeThreads(repo:commit:)` | 评论线程；`observe…` 在数据变化时推送新列表 |
| `comments(thread:)`、`addComment`、`editComment`、`deleteComment` | 评论；删掉线程的最后一条评论时线程一起删除 |
| `setResolved(_:thread:)` | 标记线程已解决 |
| `setEncoding(_:repo:path:)`、`encodings(repo:)` | 迁移 v2：每个文件手动选的编码，按仓库加路径记录，所有提交通用 |
| `session(repo:kind:base:head:)`、`sessions(repo:)`、`deleteSession(_:)` | 迁移 v3：审阅会话，按分支名取或建，最近用过的在前 |
| `recordOpened(base:head:session:)`、`setStatus(_:session:)` | 会话打开时解析到的合并基与 head；会话审阅状态 |
| `setViewed(_:session:path:blob:)`、`viewedFiles(session:)` | 会话里的“已查看”，记下 blob，head 移动后文件变了自动失效 |
| `addThread(_:repo:session:base:)`、`threads(session:)` | 会话评论；`commit_oid` 为空，`head_oid`/`base_oid` 记下写评论时的区间，指纹按整份文件算 |
| `lastSnapshot`、`backupDirectory(for:)` | 已有数据的数据库在执行新迁移前先整库复制到旁边的 `Backups/`（M2-25 的迁移前快照） |
| `exportAll(repo:appVersion:)`、`export(repo:commit:appVersion:)`、`export(session:appVersion:)` | M2-15：导出为 `ReviewExport`（JSON 格式定义见 `docs/export-schema-v1.json`，带 `schemaVersion`） |
| `importReviews(_:)` | M2-15：把导出文件并入数据库，按仓库身份合并；同一文件导入两次不会重复 |
| `url`、`quickCheck()`、`close()` | M2-25：数据库位置；启动时 `PRAGMA quick_check`；恢复前关闭连接 |
| `dailyBackup(calendar:)` | M2-25：每天一份 `Backups/daily-<日期>.sqlite`，保留 7 份；每 7 天做一次 `PRAGMA integrity_check` |
| `ReviewStore.backups(for:)`、`ReviewStore.restore(_:to:now:)` | M2-25：列出备份；从备份恢复，先把当前库移到 `Backups/replaced-<时间>.sqlite`，失败就放回原库 |

**迁移 v2（2026-12-17 05:23 UTC 负责人批准）**：新增 `file_encoding` 表（`repo_id`、`path`、`encoding`、`updated_at`，
`(repo_id, path)` 唯一，删除仓库时级联删除），用来保存 M1-27 的单文件编码选择（规划 §6.2）。`encoding` 存
`TextDecoding.choices` 的标识，比如 `GB18030`。v1 的五张表不变，旧数据库打开时自动升级。

**迁移 v3（2026-12-17 08:41 UTC 负责人批准，提案见 `docs/C3-v3-proposal.md`）**：新增 `review_session`、
`session_file_view` 两张表，`thread` 加可空列 `session_id`（删除会话时级联删除）和索引 `thread_session`。
旧表的已有列和数据不变。评论是否“已过时”在打开会话时按 §5.6 计算，不入库。

## 测试

- C1：`GitKitTests/ContractTests.swift`（fake 与真实 git 对照、错误约定、构造器）。
- C2：`DiffCoreTests/DisplayRowTests.swift`（统一、并排、折叠/已查看/过大、线程插入、1 万行构建耗时）。
- C3：`ReviewStoreTests/ReviewStoreTests.swift`（迁移与重新打开、按身份去重、状态、已查看、线程与评论、级联删除、变更推送）。
