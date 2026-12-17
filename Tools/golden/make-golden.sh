#!/bin/sh
# Builds the golden-patch corpus for DiffCore tests (WBS M0-03).
#
#   Tools/golden/make-golden.sh [out-dir]      (default: Tests/Fixtures/golden)
#
# Each case is the exact stdout of the diff-tree command ZoxDiffDesk runs (CLIGitBackend),
# saved as <case>.zdiff. Expected parse results (<case>.json) are then written by the
# independent reference reader:  python3 -I Tools/golden/reference_parser.py <out-dir>
# Commits use fixed identities and dates, and blob names depend only on content, so
# re-running the script reproduces the same bytes.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${1:-$root/Tests/Fixtures/golden}
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null LC_ALL=C TZ=UTC
export GIT_AUTHOR_NAME=Golden GIT_AUTHOR_EMAIL=golden@example.invalid
export GIT_COMMITTER_NAME=Golden GIT_COMMITTER_EMAIL=golden@example.invalid
n=0
G="git -c color.ui=never -c core.quotePath=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -c protocol.allow=never -c diff.suppressBlankEmpty=false"
DT="diff-tree -p --raw -z --no-commit-id --full-index --no-ext-diff --no-textconv -M50% --diff-algorithm=histogram"

commit() {  # commit <message>
  n=$((n+1)); d="$((1700000000 + n*60)) +0000"
  git add -A
  GIT_AUTHOR_DATE="$d" GIT_COMMITTER_DATE="$d" git commit -q --allow-empty -m "$1"
}
save() {    # save <case> [extra diff-tree args...]   — diff of HEAD against HEAD~1
  name=$1; shift
  $G $DT -U3 "$@" HEAD~1 HEAD -- > "$out/$name.zdiff"
}

r=$work/repo; git init -q -b main "$r"; cd "$r"
git config core.autocrlf false

printf 'alpha\nbeta\ngamma\n' > hello.txt
commit root
$G $DT -U3 --root HEAD -- > "$out/01-root-commit.zdiff"

printf 'alpha\nBETA\ngamma\n' > hello.txt;                          commit m;  save 02-modify-one-line
printf 'new file\n' > added.txt;                                    commit a;  save 03-add-file
git rm -q added.txt;                                                commit d;  save 04-delete-file

seq 1 40 | sed 's/^/line /' > src.txt;                              commit s
git mv src.txt moved.txt; sed -i.bak 's/^line 20$/line twenty/' moved.txt; rm -f moved.txt.bak
commit r; save 05-rename-with-edit
git mv moved.txt renamed-again.txt;                                 commit r2; save 06-pure-rename

chmod +x hello.txt;                                                 commit x;  save 07-mode-change

printf '\000\001\002\003binary' > blob.bin;                         commit b1; save 08-binary-add
printf '\000\001\002\004binary!' > blob.bin;                        commit b2; save 09-binary-modify

printf 'one\ntwo\nthree' > nonl.txt;                                commit n1
printf 'one\ntwo\nthree\n' > nonl.txt;                              commit n2; save 10-no-newline-old-side
printf 'one\ntwo\nTHREE' > nonl.txt;                                commit n3; save 11-no-newline-both-sides

mkdir -p "dir with space"; printf 'x\n' > "dir with space/中文 文件.txt"
printf 'q\n' > "quote\"and\\back.txt"; printf 't\n' > "$(printf 'tab\there.txt')"
commit p; save 12-special-paths

cat > code.c <<'C'
#include <stdio.h>

static int add(int a, int b)
{
	return a + b;
}

static int sub(int a, int b)
{
	return a - b;
}

int main(void)
{
	printf("%d\n", add(1, 2));
	printf("%d\n", sub(5, 3));
	return 0;
}
C
commit c1
sed -i.bak -e 's/return a + b;/return b + a;/' -e 's/sub(5, 3)/sub(9, 4)/' code.c; rm -f code.c.bak
commit c2; save 13-multi-hunk-function-context

printf 'diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\nplain\n' > tricky.txt; commit t1
printf 'diff --git a/y b/y\n--- a/y\n+++ b/y\n@@ -2 +2 @@\nplain\n\\ No newline\n' > tricky.txt; commit t2
save 14-content-looks-like-headers

: > empty.txt;                                                      commit e;  save 15-empty-file-add

printf 'crlf one\r\ncrlf two\r\n' > crlf.txt;                       commit w1
printf 'crlf one\r\ncrlf 2\r\n' > crlf.txt;                         commit w2; save 16-crlf-lines

printf '\304\343\272\303\n' > gb.txt;                               commit g1   # "你好" in GB18030
printf '\304\343\272\303\n\312\300\275\347\n' > gb.txt;             commit g2; save 17-non-utf8-content

printf 'target\n' > target.txt; ln -s target.txt link;              commit l1; save 18-symlink-add
rm link; printf 'now a file\n' > link;                              commit l2; save 19-typechange

printf 'a\n\nb\n\nc\n' > blank.txt;                                 commit k1
printf 'a\n\nB\n\nc\n' > blank.txt;                                 commit k2; save 20-blank-context-lines

seq 1 30 > zero.txt;                                                commit z1
sed -i.bak -e '5d' -e '20a\
inserted' zero.txt; rm -f zero.txt.bak;                             commit z2
$G $DT -U0 HEAD~1 HEAD -- > "$out/21-zero-context.zdiff"

printf 'if (x) {\n  y();\n}\n' > ws.c;                              commit ws1
printf 'if (x) {\n    y();\n}\nz();\n' > ws.c;                      commit ws2
$G $DT -U3 -w HEAD~1 HEAD -- > "$out/22-ignore-whitespace.zdiff"

git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
GIT_AUTHOR_DATE="1700009000 +0000" GIT_COMMITTER_DATE="1700009000 +0000" git commit -q -m sub1
git update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub
GIT_AUTHOR_DATE="1700009060 +0000" GIT_COMMITTER_DATE="1700009060 +0000" git commit -q -m sub2
save 23-submodule-update

echo "wrote $(ls "$out"/*.zdiff | wc -l) patches to $out"
