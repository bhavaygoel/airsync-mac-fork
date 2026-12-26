#!/usr/bin/env bash
# Pushes PNG snapshots written by the tests to the `pr-screenshots` branch, under
# pr-<number>/<short sha>/, so a pull request description can link them.
# The branch holds images only and is never merged.
set -euo pipefail

src="${SNAPSHOT_OUTPUT_DIR:?}"
shopt -s nullglob
pngs=("$src"/*.png)
if (( ${#pngs[@]} == 0 )); then
  echo "No snapshots to publish."
  exit 0
fi

: "${PR_NUMBER:?}" "${HEAD_SHA:?}" "${GITHUB_REPOSITORY:?}"
short_sha="${HEAD_SHA:0:7}"
dest="pr-${PR_NUMBER}/${short_sha}"
workdir="$(mktemp -d)"
remote="https://x-access-token:${GH_TOKEN:?}@github.com/${GITHUB_REPOSITORY}.git"

git -C "$workdir" init -q
git -C "$workdir" config user.name "github-actions[bot]"
git -C "$workdir" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
if git -C "$workdir" fetch -q --depth 1 "$remote" pr-screenshots 2>/dev/null; then
  git -C "$workdir" checkout -q -B pr-screenshots FETCH_HEAD
else
  git -C "$workdir" checkout -q --orphan pr-screenshots
fi

mkdir -p "$workdir/$dest"
cp "${pngs[@]}" "$workdir/$dest/"
git -C "$workdir" add "$dest"
if git -C "$workdir" diff --cached --quiet; then
  echo "Snapshots unchanged."
  exit 0
fi
git -C "$workdir" commit -q -m "Snapshots for PR #${PR_NUMBER} at ${short_sha}"
git -C "$workdir" push -q "$remote" HEAD:pr-screenshots

echo "Published:"
for f in "${pngs[@]}"; do
  echo "https://github.com/${GITHUB_REPOSITORY}/blob/pr-screenshots/${dest}/$(basename "$f")"
done
