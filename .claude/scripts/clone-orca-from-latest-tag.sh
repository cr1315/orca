#!/usr/bin/env bash
# Clone stablyai/orca starting at the latest stable release tag's branch point on main.
set -euo pipefail

DIR=${1:-$HOME/build/orca}
UPSTREAM=https://github.com/stablyai/orca.git
FORK=git@github.com:cr1315/orca.git
PREFIX=cr # own branches live under cr/* on the fork

if [ -e "$DIR" ]; then
  echo "$DIR already exists; remove it first" >&2
  exit 1
fi

git init -q "$DIR"
cd "$DIR"

# origin = upstream (repo scripts such as check:changed expect origin/main); main only, no tags.
git remote add origin "$UPSTREAM"
git config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main'
git config remote.origin.tagOpt --no-tags

# fork = own fork; only own branches, and the default push target.
git remote add fork "$FORK"
git config remote.fork.fetch "+refs/heads/$PREFIX/*:refs/remotes/fork/$PREFIX/*"
git config remote.fork.tagOpt --no-tags
git config remote.pushDefault fork

# Old tags pin the full 2GB history; block bulk tag fetches (`--tags`, `--prune-tags`).
# Not honored when a refspec is also given (e.g. `git pull --tags origin main`), hence git.pullTags below.
git config --add remote.origin.fetch '^refs/tags/*'
git config --add remote.fork.fetch '^refs/tags/*'

TAG=$(git ls-remote --tags --refs origin 'v*' \
  | sed 's#.*refs/tags/##' \
  | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -V | tail -1)
echo "latest stable tag: $TAG"

git fetch --shallow-exclude=main origin tag "$TAG" # release-only commits
git fetch --deepen=1 origin tag "$TAG"             # + branch point on main
git fetch origin                                   # main since the branch point

git switch -c "$PREFIX/develop" "$TAG"

# VS Code Pull/Sync run `git pull --tags <remote> <branch>` by default. .vscode/ is gitignored upstream.
mkdir -p .vscode
[ -e .vscode/settings.json ] || printf '{\n  "git.pullTags": false\n}\n' > .vscode/settings.json
du -sh .git
