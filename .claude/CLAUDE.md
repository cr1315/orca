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
- `cr/release`：フォークの default branch。自分用ビルドのトリガー専用で、直接 commit しない。「今ビルドしたい commit」を指すだけ。詳しくは下の「自分用のビルド」。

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

## 自分用のビルド（`cr/release`）

`.github/workflows/fork-build.yml` が、`cr/release` への push をきっかけに、署名なしの macOS (arm64) と Windows (x64) をビルドする。成果物は run の Artifacts に置く。経緯は https://github.com/cr1315/orca/issues/2

- push を直接受けるのは `fork-build-dispatch.yml` で、`fork-build.yml` を `workflow_dispatch` で起動するだけ。`fork-build.yml` を push で起動すると、再利用している `node-server-tests.yml` が push の差分で lane を絞り、template の lane を全部 skip してしまうため。
- `fork-build.yml` は、誰が止めたか分からないまま 2 回 `disabled_manually` になった（GitHub の自動停止なら `disabled_fork` / `disabled_inactivity` になる）。`fork-build-dispatch.yml` は、dispatch の前に状態を見て、止まっていれば enable し直し、run に warning を残す。

- workflow 本体は `cr/develop` に置く（`personal:` の commit）。`cr/release` は `cr/develop` を指し直すだけ：

  ```bash
  git push --force-with-lease fork cr/develop:cr/release
  ```

- 作業ブランチの変更を試すときは、それを `cr/release` として送る。通ったら `cr/develop` に merge し、上のコマンドで `cr/release` を戻す。

  ```bash
  git push --force-with-lease fork cr/<topic>:cr/release
  ```

- 同じ commit をもう一度ビルドするときは、Actions の UI から `workflow_dispatch` で起動する。`cr/release` が default branch なので、起動の口が出る。
- 新しいリリースタグに載せ直したあとにビルドするなら、`cr/develop` を push したあとに、上のコマンドで `cr/release` も指し直す。
- macOS arm64 の runner が取れずに失敗した（annotation が「was not acquired by Runner」）ときは、`fork-build-runner-retry.yml` が再実行する。
  - 普段は disable してある。`fork-build.yml` の最後の `arm-runner-retry` ジョブが、run が終わるたびにこれを enable する（成功していれば、見回りの最初の回で自分を disable する）。失敗したときだけ enable する条件は書けなかった。reusable の `orcad-template` の中のジョブが cancelled になっても、`needs.*.result` は failure にも cancelled にもならなかった。
  - enable されている間は 30 分ごと（毎時 17 分と 47 分）に起動し、`cr/release` の最新の `fork-build` の run だけを見る。実行中なら次の回まで待つ。runner が取れなかっただけの失敗なら、失敗したジョブを再実行する（上限は 10 attempt）。成功していた、上限に達した、ほかの理由で失敗していた、のどれかなら、自分を disable して止まる。
  - `workflow_run` ではなく `schedule` にしたのは、`GITHUB_TOKEN` で dispatch した run が終わっても `workflow_run` が一度も起動しなかったため（原因は確かめていない）。
  - 2026-12-18 時点では、enable されていても schedule の run が一度も起動していない（原因は未調査）。そのあいだは、同じ判定を手元で回す `.ci/fork-build-retry.sh`（bash、`~/.netrc` の api.github.com を使う）を、使い方の欄に書いたとおり `systemd-run --user` で user unit として実行する（`setsid nohup` で起動したものは、Orca のセッションが切れたときに、ログを残さず消えた）。再実行の前に `fork-build.yml` の状態を見て、止まっていれば enable し直す。
- フォークの workflow は、`fork-build.yml`、`fork-build-dispatch.yml`、`qualified-orcad-template.yml`、`release-javascript.yml` 以外を API で disable してある（`fork-build-runner-retry.yml` は上のとおり、必要なときだけ enable される）。upstream から workflow が増えると、増えた分は `active` のまま入ってくるので、同じように disable し直す。
- Mac への入れ替えは `.claude/scripts/install-orca-macos.zsh`（zsh、Mac 側で実行）。今の `/Applications/Orca.app` と profile を `~/OrcaBackups/<日時>/` に退避してから入れる。`--tag` / `--run` / `--dmg` / `--official` / `--rollback` を選ぶ。
- フォークの `main` は、どこからも使っていない。同期は不要で、同期すると `main` への push として扱われ、push で起動する workflow が動く。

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
