#!/usr/bin/env bash
# Undo an accidental `--tags` fetch in a shallow orca clone: drop tags that reach behind the
# shallow boundary (they pin the old history), then prune.
set -euo pipefail

cd "${1:-.}"
GIT_DIR=$(git rev-parse --absolute-git-dir)
[ -s "$GIT_DIR/shallow" ] || { echo "not a shallow repo; nothing to do" >&2; exit 1; }

keep=$(while read -r b; do git tag --contains "$b"; done < "$GIT_DIR/shallow" | sort -u)
drop=$(git tag | sort | comm -23 - <(printf '%s\n' "$keep" | sed '/^$/d'))

echo "keep $(printf '%s\n' "$keep" | sed '/^$/d' | wc -l) tags, drop $(printf '%s\n' "$drop" | sed '/^$/d' | wc -l)"
printf '%s\n' "$drop" | sed '/^$/d' | sed 's#^#delete refs/tags/#' | git update-ref --stdin

git reflog expire --expire=now --all
git gc -q --prune=now
rm -f "$GIT_DIR/objects/info/commit-graph"
rm -rf "$GIT_DIR/objects/info/commit-graphs"
git fsck --connectivity-only >/dev/null
du -sh "$GIT_DIR"
