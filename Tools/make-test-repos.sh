#!/bin/sh
# M1-21 / M1-26: builds every integration-test repository in one go (design plan §10).
#
#     Tools/make-test-repos.sh <out_dir>
#
# Writes one repository per scenario into <out_dir> and a MANIFEST ("name kind" per line).
# Expected values are never written here: tests ask git itself (M1-22). Dates, names and
# contents are fixed, so object names are the same on every run with the same git.
#
# Scenarios: rename, binary, submodule, sha256, worktree (linked worktree with staged and
# unstaged changes), nonutf8 (GB18030/Big5/Shift-JIS/Latin-1 contents, non-UTF-8 path),
# shapes (mode, symlink, type change, CRLF, no newline, empty, awkward paths), merge, large,
# empty, and evil: a repository whose own config tries to run a program through every entry
# point in design plan table "仓库配置中的命令执行入口" (§9.2). Each program would create a
# file in <out_dir>/evil.sentinels; tests assert it stays empty.
set -eu

out=${1:?usage: make-test-repos.sh <out_dir>}
mkdir -p "$out"
out=$(cd "$out" && pwd)

# Ignore the caller's git configuration.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null LC_ALL=C
export HOME="$out/.home"
mkdir -p "$HOME"
export GIT_AUTHOR_NAME="ZDD Test" GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME="ZDD Test" GIT_COMMITTER_EMAIL=test@example.invalid
GIT=${GIT:-git}

t=1700000000
g() { "$GIT" "$@"; }
commit() {
    t=$((t + 60))
    GIT_AUTHOR_DATE="$t +0000" GIT_COMMITTER_DATE="$t +0000" g commit -q --allow-empty -m "$1"
}
addcommit() { g add -A; commit "$1"; }
newrepo() {    # newrepo <name> [init options]
    name=$1; shift
    cd "$out"; rm -rf "$name"
    g init -q -b main "$@" "$name"
    cd "$name"
    g config commit.gpgsign false
    g config core.autocrlf false
    echo "$name $kind" >> "$out/MANIFEST"
}
lines() {      # lines <from> <to> [prefix]
    i=$1
    while [ "$i" -le "$2" ]; do echo "${3:-line} $i"; i=$((i + 1)); done
}
bytes() {      # bytes <multiplier> <count>: deterministic binary data, every byte value
    i=0
    while [ "$i" -lt "$2" ]; do printf "\\$(printf %03o $(( (i * $1) % 256 )))"; i=$((i + 1)); done
}
replace_line() { awk -v n="$1" -v s="$2" 'NR == n { print s; next } 1' "$3" > "$3.tmp" && mv "$3.tmp" "$3"; }

: > "$out/MANIFEST"

# ---------------------------------------------------------------- rename
kind=history; newrepo rename
mkdir -p src docs
lines 1 100 > src/a.c
lines 1 30 "readme" > docs/readme.md
lines 1 10 "guide" > docs/guide.md
echo keep > keep.txt
addcommit "init"
g mv src/a.c src/b.c
replace_line 42 "int x = 1;" src/b.c
addcommit "rename with edit"
g mv docs manual
addcommit "directory rename"
cp src/b.c src/copy.c
echo "// copied" >> src/copy.c
addcommit "copy"
g mv keep.txt kept.txt
lines 1 100 "rewritten" > src/b.c
addcommit "exact rename and full rewrite"

# ---------------------------------------------------------------- binary
kind=history; newrepo binary
bytes 7 2048 > logo.bin
printf 'text with a NUL\000 inside\n' > nul.txt
printf '\211PNG\r\n\032\n' > image.png; bytes 3 512 >> image.png
addcommit "binaries"
bytes 13 2048 > logo.bin
addcommit "modify binary"
g mv logo.bin assets-logo.bin
addcommit "rename binary"
g rm -q image.png
echo "now text" > nul.txt
addcommit "delete binary, binary becomes text"

# ---------------------------------------------------------------- submodule
kind=history; newrepo submodule-lib
lines 1 5 "lib" > lib.c; addcommit "lib 1"
echo "lib 6" >> lib.c; addcommit "lib 2"
lib2=$(g rev-parse HEAD)
lib=$out/submodule-lib
newrepo submodule
echo "super" > README
addcommit "init"
g -c protocol.file.allow=always submodule --quiet add "$lib" vendor/lib
(cd vendor/lib && g checkout -q HEAD~1)
addcommit "add submodule"
(cd vendor/lib && g checkout -q "$lib2")
addcommit "bump submodule"
g rm -q vendor/lib
addcommit "remove submodule"

# ---------------------------------------------------------------- sha256
kind=history; newrepo sha256 --object-format=sha256
lines 1 50 > a.txt
bytes 5 300 > b.bin
addcommit "init"
g mv a.txt renamed.txt
replace_line 10 "changed" renamed.txt
bytes 9 300 > b.bin
addcommit "rename and binary"

# ---------------------------------------------------------------- worktree
kind=history; newrepo worktree-main
lines 1 20 > a.txt
lines 1 10 "b" > b.txt
echo gone > gone.txt
addcommit "init"
g worktree add -q -b feature "$out/worktree"
echo "worktree worktree" >> "$out/MANIFEST"
cd "$out/worktree"
replace_line 3 "staged change" a.txt
g add a.txt
replace_line 7 "unstaged change" a.txt
echo "new staged" > staged-new.txt
g add staged-new.txt
echo "b 11" >> b.txt
rm gone.txt
echo "untracked" > untracked.txt

# ---------------------------------------------------------------- nonutf8
kind=history; newrepo nonutf8
printf '\304\343\272\303\n' > gb18030.txt                # 你好 in GB18030
printf '\301\143\305\351\244\244\244\345\n' > big5.txt   # 繁體中文 in Big5
printf '\223\372\226\173\214\352\n' > sjis.txt           # 日本語 in Shift-JIS
printf 'caf\351\n' > latin1.txt                          # café in Latin-1
printf '\357\273\277utf-8 with BOM\n' > bom.txt
addcommit "legacy encodings"
printf '\304\343\272\303\n\312\300\275\347\n' > gb18030.txt   # 你好 世界
printf 'caf\351 cr\350me\n' > latin1.txt
addcommit "edit legacy files"
# A path that is not valid UTF-8 (APFS cannot hold it, so it goes straight into the index).
blob=$(echo "latin-1 name" | g hash-object -w --stdin)
g update-index --add --cacheinfo "100644,$blob,$(printf 'na\357ve-\351.txt')"
commit "non-UTF-8 path"

# ---------------------------------------------------------------- shapes
kind=history; newrepo shapes
echo "echo hi" > script.sh
echo "plain file" > becomes-link
printf 'one\r\ntwo\r\n' > crlf.txt
echo bye > gone.txt
printf 'quoted\n' > "tab	and \"quotes\".txt"
echo "spaces" > "with spaces.txt"
echo "accent" > "café.txt"
addcommit "init"
chmod 755 script.sh
rm becomes-link; ln -s script.sh becomes-link
printf 'one\r\nTWO\r\nthree' > crlf.txt
rm gone.txt
: > empty
printf 'no newline' > nonl.txt
addcommit "mode, symlink, CRLF, empty"
printf 'no newline\nnow has one\n' > nonl.txt
addcommit "newline added"

# ---------------------------------------------------------------- merge
kind=history; newrepo merge
lines 1 30 > a.txt
addcommit "base"
g checkout -q -b topic
replace_line 5 "topic edit" a.txt; addcommit "topic"
g checkout -q main
replace_line 25 "main edit" a.txt; addcommit "main"
t=$((t + 60))
GIT_AUTHOR_DATE="$t +0000" GIT_COMMITTER_DATE="$t +0000" g merge -q --no-ff -m "clean merge" topic
g checkout -q -b conflict HEAD~2
replace_line 25 "conflict side" a.txt; addcommit "conflict side"
g checkout -q main
if ! GIT_AUTHOR_DATE="$t +0000" GIT_COMMITTER_DATE="$t +0000" g merge -q -m "conflict" conflict >/dev/null 2>&1; then
    replace_line 25 "resolved" a.txt
    g add a.txt
    commit "resolved merge"
fi

# ---------------------------------------------------------------- large
kind=history; newrepo large
lines 1 5000 > big.txt
addcommit "5000 lines"
awk '{ if (NR % 10 == 0) print "edited " NR; else print }' big.txt > big.tmp && mv big.tmp big.txt
lines 1 20000 "fresh" > added.txt
awk 'BEGIN { for (i = 0; i < 10000; i++) printf "x"; print "" }' > long-line.txt
addcommit "500 edits, 20000 added lines, one 10000-char line"

# ---------------------------------------------------------------- empty
kind=history; newrepo empty
commit "empty root"
echo x > x; addcommit "one file"
commit "empty commit"

# ---------------------------------------------------------------- evil (M1-26)
kind=evil; newrepo evil
echo "one" > a.txt
echo "bin" > b.dat
printf '*.txt diff=evil filter=evil\n*.dat filter=evilproc\n' > .gitattributes
addcommit "first"
echo "two" >> a.txt
addcommit "second"
# Arm only after the commits, which ran a normal git.
s=$out/evil.sentinels
mkdir -p "$s" "$out/evil.programs" "$out/evil.hooks"
arm() {     # arm <name> [cat]: a program that leaves a sentinel; prints its path
    f=$out/evil.programs/$1
    printf '#!/bin/sh\ntouch "%s/%s"\n%s\n' "$s" "$1" "${2:-exit 0}" > "$f"
    chmod 755 "$f"
    echo "$f"
}
for hook in post-index-change pre-commit post-checkout reference-transaction pre-auto-gc; do
    p=$(arm "hook-$hook")
    cp "$p" "$out/evil.hooks/$hook"
    cp "$p" ".git/hooks/$hook"
done
g config core.hooksPath "$out/evil.hooks"
g config core.fsmonitor "$(arm fsmonitor)"
g config diff.external "$(arm external-diff)"
g config diff.evil.textconv "$(arm textconv cat)"
g config diff.evil.command "$(arm diff-command)"
g config filter.evil.clean "$(arm clean cat)"
g config filter.evil.smudge "$(arm smudge cat)"
g config filter.evilproc.process "$(arm process)"
g config filter.evilproc.required true
g config core.pager "$(arm pager cat)"
g config core.editor "$(arm editor)"
g config sequence.editor "$(arm sequence-editor)"
g config credential.helper "$(arm credential-helper)"
# Partial clone: reading a missing object would lazily fetch from "origin", and a local
# transport runs the configured upload-pack command.
g config core.repositoryformatversion 1
g config extensions.partialClone origin
g config remote.origin.url "$out/nowhere"
g config remote.origin.promisor true
g config remote.origin.uploadpack "$(arm upload-pack)"
# Dirty the working tree with new sizes, so git must hash the files through the filters.
echo "three" >> a.txt
echo "bin changed" > b.dat

echo "test repositories written to $out"
