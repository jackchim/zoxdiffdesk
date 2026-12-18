#!/bin/sh
# Usage: ci/ui-fixture.sh DIR
# Makes the small repository the UI tests (M2-19) review: three commits with fixed dates, so the
# list order and the diff are the same on every run.
#   1. "Start the notes"   README.md, src/alpha.txt (40 lines), src/beta.txt
#   2. "Change two files"  two hunks in alpha.txt, one in beta.txt; "zebra" appears twice
#   3. "Add a changelog"   CHANGELOG.md (newest, first in the list)
set -eu
dir=$1
mkdir -p "$dir"
cd "$dir"
git init -q -b main .
export GIT_AUTHOR_NAME="UI Test" GIT_AUTHOR_EMAIL="ui@example.invalid"
export GIT_COMMITTER_NAME="UI Test" GIT_COMMITTER_EMAIL="ui@example.invalid"
commit() {
  export GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1"
  git add -A
  git -c commit.gpgsign=false commit -q -m "$2"
}
mkdir src
printf '# Fixture\n\nA repository for the UI tests.\n' > README.md
i=1; : > src/alpha.txt
while [ $i -le 40 ]; do echo "alpha line $i" >> src/alpha.txt; i=$((i + 1)); done
printf 'beta one\nbeta two\nbeta three\n' > src/beta.txt
commit "2026-01-01T10:00:00Z" "Start the notes"
sed -i.bak -e 's/^alpha line 3$/alpha line 3 zebra/' -e 's/^alpha line 35$/alpha line 35 changed/' src/alpha.txt
rm src/alpha.txt.bak
printf 'beta one\nbeta two zebra\nbeta three\nbeta four\n' > src/beta.txt
commit "2026-01-02T10:00:00Z" "Change two files"
printf '# Changelog\n\n- First notes.\n' > CHANGELOG.md
commit "2026-01-03T10:00:00Z" "Add a changelog"
git log --oneline
