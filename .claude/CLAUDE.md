@../AGENTS.md

# この clone の運用（cr1315 の個人作業用）

upstream の規約は上で取り込んだ `AGENTS.md`。CLAUDE.md があると AGENTS.md は自動で読まれないので、この取り込みは消さない。ここに書くのは、この clone 固有のブランチ運用だけ。経緯は https://github.com/cr1315/orca/issues/5

## remote

- `origin` = stablyai/orca（upstream）。fetch するのは `main` だけで、タグは自動では取らない。
- `fork` = cr1315/orca。fetch するのは `cr/*` だけ。push の既定の送り先（`remote.pushDefault`）。

## ブランチ

- `cr/develop`：最新のリリースタグの上に、個人用の変更を重ねたもの。
  - 個人用の変更とは、`.claude/`、hooks、changelogs、logs など、upstream には出さないもの。
  - 今どのタグを起点にしているかは、`git describe --tags --abbrev=0 cr/develop` で分かる。
- `cr/<topic>`：`cr/develop` から切る作業ブランチ。そこからさらに子ブランチを切ってよい。終わったら、`git merge --no-ff` で親のブランチに merge する。
- `cr/pr-<topic>`：PR 専用のブランチ。`origin/main` から切り、機能の commit だけを cherry-pick する。個人用の変更は入れない。
- 自分用のリリースは `cr/develop` から作る。そのためのスクリプトはまだない。

## commit の分け方

- 個人用の変更と機能の変更は、同じ commit に混ぜない。個人用の commit は件名を `personal:` で始める。PR を作るときに、cherry-pick から外しやすくするため。

## 新しいリリースタグが出たら

リリースタグは main の上にない。main から分岐させた系統に cherry-pick を積んだもの。そのため、タグを `cr/develop` に merge すると、自分の変更と関係のないコンフリクトが出る。merge ではなく、自分の commit を新しいタグの上に載せ直す。

```bash
OLD=$(git describe --tags --abbrev=0 cr/develop) NEW=v1.4.XXX
git fetch origin
git fetch origin tag "$NEW"
git rebase --rebase-merges --update-refs --onto "$NEW" "$OLD" cr/develop
git rebase --onto cr/develop 'cr/develop@{1}' cr/<まだ merge していない topic>
git push --force-with-lease fork cr/develop cr/<topic>...
```

## PR を出すとき

```bash
git fetch origin
git switch -c cr/pr-<topic> origin/main
git cherry-pick <機能の commit>          # personal: の commit は除く
pnpm check:changed
git push -u fork cr/pr-<topic>           # PR は cr1315:cr/pr-<topic> → stablyai:main
```

## 差分の見方

- 自分の変更だけを見るときは、起点のタグと比べる：`git log <base tag>..`、`git diff <base tag>`。
- `origin/main` と比べると、リリースの cherry-pick と、リリース後に main に入った commit が混ざる。
- `cr/*` のブランチで `pnpm check:changed` を実行するときは、`--base=$(git describe --tags --abbrev=0)` を付ける。付けないと `origin/main` が比較の起点になり、リリース分の差分までチェック対象になる。

## shallow clone の制約

- 履歴は、起点のタグが main から分岐した点より先しかない。境界の commit は `.git/shallow` に記録されている。`git log` や `git blame` はそこで止まる。
- `--tags`、`--prune-tags`、`--unshallow`、`--depth`、古いタグや古いブランチを名指しした fetch は使わない。全履歴（約 2GB）を取りに行く。
- 万一膨らんだら、`bash .claude/scripts/slim-orca-tags.sh` で戻せる。
- clone し直すときは `bash .claude/scripts/clone-orca-from-latest-tag.sh <dir>` を実行する（対象のディレクトリが既にあると何もせず止まる）。
