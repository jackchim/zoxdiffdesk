#!/usr/bin/env python3
"""Writes schema-vN.sql: a review database as a released build of that schema version left it
(design plan §10b, M2-25). Each file is written ONCE, when its version ships, and then kept as
is: the migration tests load it and migrate it to the newest version, so a change to a
released migration shows up as a failing test. Never regenerate an existing file.

Usage: python3 make-schema-fixtures.py <version>   (reads the migrations from ReviewSchema.swift)
"""
import re, sqlite3, sys, pathlib

here = pathlib.Path(__file__).resolve().parent
swift = (here / "../../../Packages/ReviewStore/Sources/ReviewStore/Contracts/ReviewSchema.swift").read_text()
# The Swift literals are indented four spaces, which Swift removes.
migrations = {v: re.sub(r"(?m)^    ", "", body)
              for v, body in re.findall(r'public static let (v\d+) = """\n(.*?)\n    """', swift, re.S)}

A, B, C = "a" * 40, "b" * 40, "c" * 40
DATA = {
    "v1": """
INSERT INTO repository VALUES (1, 'fixture-identity', 'fixture', '/Users/me/src/fixture', 1765000000.0);
INSERT INTO commit_review VALUES (1, 1, '{A}', 'approved', 1765000100.0);
INSERT INTO commit_review VALUES (2, 1, '{B}', 'changes_requested', 1765000200.0);
INSERT INTO file_view VALUES (1, 1, '{A}', 'src/main.c', '{C}', 1765000110.0);
INSERT INTO file_view VALUES (2, 1, '{A}', 'README.md', NULL, 1765000120.0);
INSERT INTO thread (id, repo_id, commit_oid, base_oid, head_oid, path, side, line_start, line_end, anchor_hash, resolved, created_at)
  VALUES (1, 1, '{B}', NULL, NULL, 'src/main.c', 'new', 10, 12, 'anchor-1', 0, 1765000210.0);
INSERT INTO thread (id, repo_id, commit_oid, base_oid, head_oid, path, side, line_start, line_end, anchor_hash, resolved, created_at)
  VALUES (2, 1, '{B}', NULL, NULL, 'old.txt', 'old', 3, 3, 'anchor-2', 1, 1765000220.0);
INSERT INTO comment VALUES (1, 1, 'Why **42**?', 'Alice', 1765000211.0, NULL);
INSERT INTO comment VALUES (2, 1, 'Fixed in the next commit.', 'Bob', 1765000212.0, 1765000300.0);
INSERT INTO comment VALUES (3, 2, '中文评论也要保留。', 'Alice', 1765000221.0, NULL);
""",
    "v2": """
INSERT INTO file_encoding VALUES (1, 1, 'legacy/gbk.txt', 'GB18030', 1765000400.0);
""",
    "v3": """
INSERT INTO review_session (id, repo_id, kind, base_ref, head_ref, base_oid, head_oid, status, created_at, updated_at)
  VALUES (1, 1, 'range', 'main', 'feature', '{A}', '{B}', 'in_progress', 1765000500.0, 1765000600.0);
INSERT INTO session_file_view VALUES (1, 1, 'src/main.c', '{C}', 1765000510.0);
INSERT INTO thread (id, repo_id, commit_oid, base_oid, head_oid, path, side, line_start, line_end, anchor_hash, resolved, created_at, session_id)
  VALUES (3, 1, NULL, '{A}', '{B}', 'src/main.c', 'new', 5, 5, 'anchor-3', 0, 1765000520.0, 1);
INSERT INTO comment VALUES (4, 3, 'Range comment', 'Bob', 1765000521.0, NULL);
""",
}

def build(version):
    names = sorted(migrations, key=lambda v: int(v[1:]))
    names = names[: names.index(version) + 1]
    db = sqlite3.connect(":memory:")
    db.execute("CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")
    for v in names:
        db.executescript(migrations[v])
        db.execute("INSERT INTO grdb_migrations VALUES (?)", (v,))
        db.executescript(DATA[v].format(A=A, B=B, C=C))
    db.commit()
    lines = [l for l in db.iterdump() if l not in ("BEGIN TRANSACTION;", "COMMIT;")]
    return "\n".join(lines) + "\n"

if __name__ == "__main__":
    v = sys.argv[1]
    out = here / f"schema-{v}.sql"
    if out.exists():
        sys.exit(f"{out.name} exists; released fixtures are never regenerated")
    out.write_text(build(v))
    print("wrote", out.name)
