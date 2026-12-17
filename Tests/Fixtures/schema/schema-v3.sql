CREATE TABLE comment (
  id INTEGER PRIMARY KEY,
  thread_id INTEGER NOT NULL REFERENCES thread(id) ON DELETE CASCADE,
  body_md TEXT NOT NULL, author TEXT NOT NULL,
  created_at REAL NOT NULL, edited_at REAL);
INSERT INTO "comment" VALUES(1,1,'Why **42**?','Alice',1765000211.0,NULL);
INSERT INTO "comment" VALUES(2,1,'Fixed in the next commit.','Bob',1765000212.0,1765000300.0);
INSERT INTO "comment" VALUES(3,2,'中文评论也要保留。','Alice',1765000221.0,NULL);
INSERT INTO "comment" VALUES(4,3,'Range comment','Bob',1765000521.0,NULL);
CREATE TABLE commit_review (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  commit_oid TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'unreviewed'
    CHECK (status IN ('unreviewed','in_progress','approved','changes_requested')),
  updated_at REAL NOT NULL, UNIQUE (repo_id, commit_oid));
INSERT INTO "commit_review" VALUES(1,1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','approved',1765000100.0);
INSERT INTO "commit_review" VALUES(2,1,'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb','changes_requested',1765000200.0);
CREATE TABLE file_encoding (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  path TEXT NOT NULL, encoding TEXT NOT NULL,
  updated_at REAL NOT NULL, UNIQUE (repo_id, path));
INSERT INTO "file_encoding" VALUES(1,1,'legacy/gbk.txt','GB18030',1765000400.0);
CREATE TABLE file_view (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  commit_oid TEXT NOT NULL, path TEXT NOT NULL, blob_oid TEXT,
  viewed_at REAL NOT NULL, UNIQUE (repo_id, commit_oid, path));
INSERT INTO "file_view" VALUES(1,1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','src/main.c','cccccccccccccccccccccccccccccccccccccccc',1765000110.0);
INSERT INTO "file_view" VALUES(2,1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','README.md',NULL,1765000120.0);
CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
INSERT INTO "grdb_migrations" VALUES('v1');
INSERT INTO "grdb_migrations" VALUES('v2');
INSERT INTO "grdb_migrations" VALUES('v3');
CREATE TABLE repository (
  id INTEGER PRIMARY KEY, identity TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL, last_path TEXT, created_at REAL NOT NULL);
INSERT INTO "repository" VALUES(1,'fixture-identity','fixture','/Users/me/src/fixture',1765000000.0);
CREATE TABLE review_session (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('range','worktree')),
  base_ref TEXT NOT NULL,
  head_ref TEXT NOT NULL,
  base_oid TEXT, head_oid TEXT,
  status TEXT NOT NULL DEFAULT 'unreviewed'
    CHECK (status IN ('unreviewed','in_progress','approved','changes_requested')),
  created_at REAL NOT NULL, updated_at REAL NOT NULL,
  UNIQUE (repo_id, kind, base_ref, head_ref));
INSERT INTO "review_session" VALUES(1,1,'range','main','feature','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb','in_progress',1765000500.0,1765000600.0);
CREATE TABLE session_file_view (
  id INTEGER PRIMARY KEY,
  session_id INTEGER NOT NULL REFERENCES review_session(id) ON DELETE CASCADE,
  path TEXT NOT NULL, blob_oid TEXT,
  viewed_at REAL NOT NULL, UNIQUE (session_id, path));
INSERT INTO "session_file_view" VALUES(1,1,'src/main.c','cccccccccccccccccccccccccccccccccccccccc',1765000510.0);
CREATE TABLE thread (
  id INTEGER PRIMARY KEY,
  repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
  commit_oid TEXT,
  base_oid TEXT, head_oid TEXT,
  path TEXT NOT NULL, side TEXT NOT NULL CHECK (side IN ('old','new')),
  line_start INTEGER NOT NULL, line_end INTEGER NOT NULL,
  anchor_hash TEXT NOT NULL,
  resolved INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, session_id INTEGER REFERENCES review_session(id) ON DELETE CASCADE);
INSERT INTO "thread" VALUES(1,1,'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',NULL,NULL,'src/main.c','new',10,12,'anchor-1',0,1765000210.0,NULL);
INSERT INTO "thread" VALUES(2,1,'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',NULL,NULL,'old.txt','old',3,3,'anchor-2',1,1765000220.0,NULL);
INSERT INTO "thread" VALUES(3,1,NULL,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb','src/main.c','new',5,5,'anchor-3',0,1765000520.0,1);
CREATE INDEX thread_lookup ON thread(repo_id, commit_oid, path);
CREATE INDEX thread_session ON thread(session_id, path);
