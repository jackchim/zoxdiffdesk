#!/usr/bin/env python3
"""Builds the benchmark repository set (design plan §8 "基准与回归", M2-07).

    Tools/bench-repos.py DIR [--only NAME ...] [--skip-network]

Four repositories, each the same on every run so timings can be compared night to night:

  linux         torvalds/linux at tag v6.12, the last 300 commits (shallow, no checkout)
  swift         swiftlang/swift at tag swift-6.0-RELEASE, the last 300 commits (shallow, no checkout)
  hardware      made here: 120 commits of binary board files and text netlists
  monorepo      made here: 100,000 files in 1,000 folders, 60 commits, checked out

The two made here come from a fixed seed through `git fast-import`, with fixed dates and
authors, so their commit ids never change. A folder that already holds a finished repository
(marked by .git/zdd-bench-ready) is kept, so CI can cache them; a kept work tree gets its
index refreshed, because a restored cache changes every file's time.
"""
import argparse
import os
import random
import subprocess
import sys

CLONES = {
    "linux": ("https://github.com/torvalds/linux.git", "v6.12"),
    "swift": ("https://github.com/swiftlang/swift.git", "swift-6.0-RELEASE"),
}
DEPTH = 300
EPOCH = 1_767_225_600  # 2026-01-01T00:00:00Z
READY = "zdd-bench-ready"


def git(*args, cwd=None, data=None):
    env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
    subprocess.run(["git", *args], cwd=cwd, input=data, check=True, env=env)


def clone(path, url, tag):
    git("clone", "--quiet", "--depth", str(DEPTH), "--branch", tag, "--single-branch",
        "--no-checkout", url, path)


class FastImport:
    """Writes a `git fast-import` stream; blobs are inline."""

    def __init__(self):
        self.parts = []
        self.mark = 0

    def commit(self, index, message, changes):
        self.mark += 1
        when = EPOCH + index * 3600
        msg = message.encode()
        out = [b"commit refs/heads/main\n", b"mark :%d\n" % self.mark,
               b"author Bench <bench@example.invalid> %d +0000\n" % when,
               b"committer Bench <bench@example.invalid> %d +0000\n" % when,
               b"data %d\n" % len(msg), msg, b"\n"]
        if self.mark > 1:
            out.append(b"from :%d\n" % (self.mark - 1))
        for path, content in changes:
            if content is None:
                out.append(b"D %s\n" % path.encode())
            else:
                out.append(b"M 100644 inline %s\n" % path.encode())
                out.append(b"data %d\n" % len(content))
                out.append(content)
                out.append(b"\n")
        self.parts.extend(out)

    def run(self, path):
        git("init", "--quiet", "-b", "main", path)
        git("fast-import", "--quiet", cwd=path, data=b"".join(self.parts))


def hardware(path):
    rng = random.Random(2026_07)
    boards = [f"boards/rev{r}/board{b}.kicad_pcb.bin" for r in "ABC" for b in range(4)]
    contents = {p: rng.randbytes(rng.randint(100_000, 1_000_000)) for p in boards}
    fi = FastImport()
    fi.commit(0, "Add the boards", [(p, c) for p, c in contents.items()]
              + [(f"netlists/board{b}.net", net(rng, 2000)) for b in range(4)])
    for i in range(1, 120):
        changes = []
        for p in rng.sample(boards, 2):
            data = bytearray(contents[p])
            for _ in range(50):
                at = rng.randrange(len(data))
                data[at] = rng.randrange(256)
            contents[p] = bytes(data)
            changes.append((p, contents[p]))
        changes.append((f"netlists/board{rng.randrange(4)}.net", net(rng, 2000)))
        fi.commit(i, f"Rework the layout, step {i}", changes)
    fi.run(path)


def net(rng, lines):
    return "".join(f"(net {n} R{rng.randrange(999)} C{rng.randrange(999)} U{rng.randrange(99)})\n"
                   for n in range(lines)).encode()


def monorepo(path):
    rng = random.Random(100_000)
    files = [f"pkg{d:03d}/src/file{f:03d}.swift" for d in range(1000) for f in range(100)]

    def body(p, version):
        return "".join(f"// {p}\nlet value{j} = {version * 31 + j}\n" for j in range(20)).encode()

    fi = FastImport()
    fi.commit(0, "Import the monorepo", [(p, body(p, 0)) for p in files])
    for i in range(1, 60):
        touched = rng.sample(files, 40)
        fi.commit(i, f"Change {len(touched)} files, step {i}", [(p, body(p, i)) for p in touched])
    fi.run(path)
    git("checkout", "--quiet", "main", cwd=path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--skip-network", action="store_true")
    a = ap.parse_args()
    os.makedirs(a.dir, exist_ok=True)
    builders = {"linux": None, "swift": None, "hardware": hardware, "monorepo": monorepo}
    for name, build in builders.items():
        if a.only and name not in a.only:
            continue
        if build is None and a.skip_network:
            continue
        path = os.path.join(a.dir, name)
        if os.path.exists(os.path.join(path, ".git", READY)):
            # A copy restored from the CI cache has new file times, so git would hash every
            # file on each status check. Refresh the index once, as a user's own repository
            # would already be, so the worktree number measures the status check itself.
            if os.path.exists(os.path.join(path, ".git", "index")):
                subprocess.run(["git", "update-index", "-q", "--refresh"], cwd=path, check=False)
            print(f"{name}: kept")
            continue
        if os.path.exists(path):
            sys.exit(f"{path} exists but is not a finished benchmark repository; remove it first")
        print(f"{name}: building", flush=True)
        if build is None:
            clone(path, *CLONES[name])
        else:
            build(path)
        open(os.path.join(path, ".git", READY), "w").close()
        print(f"{name}: ready", flush=True)


if __name__ == "__main__":
    main()
