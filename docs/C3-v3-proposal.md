# C3 v3 迁移提案：区间与工作区审阅会话（M2-03，2026-12-17 08:41 UTC 负责人批准）

## 为什么要改表

规划 §7.2 的“审阅会话”对一个区间 `base...head`（例如 `main...feature`）做审阅，相当于 GitHub PR 的
“Files changed”。分支 head 会移动，所以会话要按**分支名**记住，而不是按某个提交。

v1/v2 的表都以单个提交为键：

- `commit_review`、`file_view` 的 `commit_oid` 不能为空，存不了“一个区间”的状态和已查看记录；
- `thread` 已有 `base_oid`、`head_oid` 两列（规划 v1 为区间审阅预留），但没有办法知道评论属于哪个会话。

区间 diff 本身（`merge-base` + `diff-tree`）已经做好并有测试（M2-03 底层，与 `git diff main...feature` 一致），
锚点重定位也已完成（M2-04，1000 次随机改动全部找回）。只差把会话存下来。

## 改动（只新增，不改旧表的已有列）

```sql
-- v3
CREATE TABLE review_session (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('range','worktree')),
  base_ref TEXT NOT NULL,          -- 例如 main；工作区会话为 HEAD
  head_ref TEXT NOT NULL,          -- 例如 feature；工作区会话为空字符串
  base_oid TEXT, head_oid TEXT,    -- 上次打开时解析到的对象名，用于判断“自上次以来有新提交”
  status TEXT NOT NULL DEFAULT 'unreviewed'
    CHECK (status IN ('unreviewed','in_progress','approved','changes_requested')),
  created_at REAL NOT NULL, updated_at REAL NOT NULL,
  UNIQUE (repo_id, kind, base_ref, head_ref));

CREATE TABLE session_file_view (
  id INTEGER PRIMARY KEY,
  session_id INTEGER NOT NULL REFERENCES review_session(id) ON DELETE CASCADE,
  path TEXT NOT NULL, blob_oid TEXT,
  viewed_at REAL NOT NULL, UNIQUE (session_id, path));

ALTER TABLE thread ADD COLUMN session_id INTEGER REFERENCES review_session(id) ON DELETE CASCADE;
CREATE INDEX thread_session ON thread(session_id, path);
```

- **状态**沿用提交审阅的四种状态和同一个检查约束。
- **已查看**记 `blob_oid`：head 移动后文件内容变了，已查看自动失效并提示“自上次查看后已更改”（规划 §5.5）。
- **评论**：会话里的评论 `commit_oid` 为空、`session_id` 指向会话，`base_oid/head_oid` 记下写评论时的区间，
  `anchor_hash` 用整份文件的行（M2-04 已加的 `hash(lines:)`）。是否“已过时”在打开时按 §5.6 规则计算，不入库，
  所以旧数据不受影响，规则以后调整也不用再迁移。
- 旧的提交审阅数据一行不动；`thread.session_id` 对旧行为空。

## 接口（C3 随迁移版本走）

`ReviewStore` 新增方法，旧方法不变：

| 方法 | 作用 |
|---|---|
| `session(repo:kind:base:head:)` | 取或建会话 |
| `sessions(repo:)` | 侧栏列出会话 |
| `setStatus(_:session:)` | 会话审阅状态 |
| `viewedFiles(session:)`、`setViewed(_:session:path:blob:)` | 已查看 |
| `threads(session:)`、`addThread(session:…)` | 会话评论 |

## 风险与回退

- 迁移前按 M2-25 的规则先做数据库快照（M2-25 一起做）；新增表和列，不改旧列，回退时旧版本照常读。
- 测试：迁移前后旧数据逐表比对；新会话的增删查；head 移动后已查看失效、评论重定位或标为过时。

## 需要你决定

是否批准按上面的表结构加 v3 迁移？批准后我接着做 M2-03 的会话模型和 M2-11 的会话侧栏。
