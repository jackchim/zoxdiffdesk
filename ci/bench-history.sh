#!/bin/sh
# Usage: ci/bench-history.sh DIR
# Downloads the benchmark reports that earlier runs on this branch uploaded in the last eight
# days (artifact "bench-results") into DIR/<artifact id>/, for ci/bench-gate.py. Needs GH_TOKEN
# with actions:read. Missing history is not an error: the first nights have none.
set -eu
dest=$1
mkdir -p "$dest"
since=$(date -u -v-8d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '8 days ago' +%Y-%m-%dT%H:%M:%SZ)
branch=${GITHUB_REF_NAME:-$(git rev-parse --abbrev-ref HEAD)}
ids=$(gh api "repos/${GITHUB_REPOSITORY}/actions/artifacts?name=bench-results&per_page=100" \
  --jq ".artifacts[] | select(.expired == false and .created_at >= \"$since\" and .workflow_run.head_branch == \"$branch\") | .id" \
  || true)
n=0
for id in $ids; do
  mkdir -p "$dest/$id"
  if gh api "repos/${GITHUB_REPOSITORY}/actions/artifacts/$id/zip" > "$dest/$id.zip" \
     && unzip -q -o "$dest/$id.zip" -d "$dest/$id"; then
    n=$((n + 1))
  fi
done
echo "earlier benchmark reports: $n"
