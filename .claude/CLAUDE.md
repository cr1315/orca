@../AGENTS.md

# この clone の運用（cr1315 の個人作業用）

upstream の規約は上で取り込んだ `AGENTS.md`。CLAUDE.md があると AGENTS.md は自動で読まれないので、この取り込みは消さない。ここに書くのは、この clone 固有のブランチ運用と、remote の名前から来る注意だけ。経緯は https://github.com/cr1315/orca/issues/5

## remote

- `origin` = stablyai/orca（upstream）。fetch するのは `main` だけで、タグは自動では取らない。
- `fork` = cr1315/orca。fetch するのは `cr/*` だけ。push の既定の送り先（`remote.pushDefault`）。

## Issue and PR references

**In replies:** write every issue or PR as a Markdown link with the repo name, fork and upstream alike.

- `[cr1315/orca#3](https://github.com/cr1315/orca/issues/3)`
- `[stablyai/orca#15496](https://github.com/stablyai/orca/issues/15496)`

Never leave `#\d+` outside a link, not even as "fork の #1". Orca's chat links every bare `#N` to `origin` (stablyai/orca).

**In text posted to GitHub** (issues, PRs, comments, commit messages): bare `#N` means the repo it lands in. Write `owner/repo#N` for any other repo.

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
- `fork-build.yml` は、自分では止めていないのに、何度も `disabled_manually` になる。止まるのは run が終わった直後（早いと 1 分以内）。fork の macOS ビルドが `github-staff` に止められた報告（community discussion #214796）と同じ形なので、GitHub 側の自動処理と見ている（security log では未確認）。`fork-build-dispatch.yml` は、dispatch の前に状態を見て、止まっていれば enable し直し、run に warning を残す。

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
- macOS arm64 の runner が取れずに失敗した（annotation が「was not acquired by Runner」）ときは、EC2 で `.ci/fork-build-retry.sh`（bash、`~/.netrc` の api.github.com を使う）を回して再実行する。
  - 1 回の起動で、`cr/release` の最新の `fork-build` の run を 1 度だけ見て終わる。runner が取れなかっただけの失敗なら、`fork-build.yml` が止まっていれば enable し直してから、失敗したジョブを再実行する（上限は 10 attempt）。実行中、成功、ほかの理由での失敗、上限に達した、のどれかなら、何もしない。
  - 15 分ごとに起動するのは、systemd の user timer `fork-build-retry.timer`（2026-12-19 に 3 分から延ばした。v1.4.314 以降は runner が毎回 attempt 1 で取れているため）。入れるのも直すのも `bash .ci/install-fork-build-retry-timer.sh`（何度実行してもよい。clone を動かしたら実行し直す）。各回の結果は `journalctl --user -u fork-build-retry`。
  - linger は有効にしていない。リブート（SSM のパッチ）のあとは、最初のログインで user manager が起動するまで timer は動かない（Orca がつなぎ直せば動く）。SSH が切れても、orcad が session に残っているあいだは user manager は止まらない。linger を入れない理由は、Orca の terminal daemon が orcad の cgroup から user manager の側に移るため。
  - `setsid nohup` で常駐させる形は使わない。Orca が agent のセッションを evict したときに、プロセスの木ごと消される（`orca-provider-exec` が subreaper になっている）。
  - timer が動いている間に `cr/release` へ push してもよい。`cancel-in-progress` で今の run が止まり、次の回からは新しい run を見る。
  - GitHub 側で retry する形はやめた。`workflow_run` は一度も起動しなかった。`schedule` の `fork-build-runner-retry.yml` は、数時間遅れて 2 回だけ起動し、どちらも `fork-build.yml` が止められていたため「Unable to retry disabled workflow」で失敗した。
- `v1.4.314` に載せ直した `cr/release` を force-push した直後、リポジトリの Actions そのものが無効になっていて（UI で確認）、`fork-build-dispatch.yml` は起動しなかった。誰が無効にしたかは確かめていない（GitHub の自動処理か、force-push に反応したものか）。UI から Actions を有効に戻すと、workflow ごとの状態は元のまま残っていた。push してから数分たっても `Fork Build Dispatch` の run が出なければ、まず `GET /repos/cr1315/orca/actions/permissions` の `enabled` を見る。そのうえで `fork-build.yml` を enable し、`workflow_dispatch` で `cr/release` を起動する。
- フォークの workflow は、`fork-build.yml`、`fork-build-dispatch.yml`、`qualified-orcad-template.yml`、`release-javascript.yml` 以外を API で disable してある。upstream から workflow が増えると、増えた分は `active` のまま入ってくるので、同じように disable し直す。
- Mac への入れ替えは `.ci/install-orca-macos.zsh`（zsh、Mac 側で実行）。今の `/Applications/Orca.app` と profile を `~/OrcaBackups/<日時>/` に退避してから入れる。`--tag` / `--run` / `--dmg` / `--official` / `--rollback` を選ぶ。入れたあとは、Orca を起動し、Orca が管理している SSH の server（orcad）をすべて `orca environment update --environment <id> --force --yes` で更新し、最後に `open /Applications/Orca.app` で前に出す。`--no-launch` なら入れるだけ。`--rollback` では server を更新しない（強制すると、host の新しい orcad を古い版で上書きするため）。
  - 設定画面の server の Update は、host で chat の provider が 1 つでも読み込まれていると「chat が動いている」として待つ（何もしていない chat も数に入る）。画面からは越えられず、CLI の `--force --yes` だけが越える。terminal は別の daemon なので残り、chat は進行中の turn だけが切れる。
  - Launchpad は、`~/OrcaBackups` の退避も Orca として並べる（`Orca.app.bak` に名前を変えても並ぶ）。2026-12-21 に、修正前の版で動いていたのはこれが原因だった。起動はいつもパスで（`open /Applications/Orca.app`）。
- Windows への入れ替えは `.ci/install-orca-windows.ps1`（PowerShell 5.1 / 7、Windows 側で `powershell -NoProfile -ExecutionPolicy Bypass -File` で実行）。x64、ユーザー単位のインストールだけ。exe を `/S` で黙って入れる。入れる前に、今のバージョンを `~\OrcaBackups\<日時>\version.txt` に、profile（`%APPDATA%\orca`）を同じ場所に退避する。`-Tag` / `-Run` / `-Exe` / `-Official` / `-Rollback` を選ぶ。`-Rollback` は、mac と違ってアプリ本体の退避を戻すのではなく、記録した公式のバージョンを stablyai/orca から入れ直す。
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
- 万一膨らんだら、`bash .ci/slim-orca-tags.sh` で戻せる。
- clone し直すときは `bash .ci/clone-orca-from-latest-tag.sh <dir>` を実行する（対象のディレクトリが既にあると何もせず止まる）。

## この machine で重い処理を回すとき

この EC2 は、RAM 15 GB に swap 16 GB が付いている。メモリが足りなくなると、kernel は処理を kill せずに swap に逃げるので、machine ごと固まる（Orca のセッションも SSM も止まり、リブートが要る）。2026-12-20 に、型チェックでこれが起きた。

- 重い処理は、上限を付けて包む。上限を超えたら、その処理だけが kill される。`MemoryMax` は、その時点の空きメモリ（`free` の available）より小さくする。

  ```bash
  systemd-run --user --wait --pipe -E PATH="$PATH" -E HOME="$HOME" \
    -p MemoryMax=<空きより小さい値> -p MemorySwapMax=0 -p WorkingDirectory="$PWD" <command>
  ```

  - Node は、cgroup の上限から heap の上限の既定値を決める（上限なしで 4.3 GB、9 GB の cgroup の中で 2.2 GB）。小さく包むと、普段は通る check が heap の不足で落ちる。そのときは `-E NODE_OPTIONS=--max-old-space-size=<MiB>` を足す。

- 重い処理を 2 つ重ねない。前の実行が残っていないかを `ps` で確かめてから、次を始める。
- 重いもの（v1.4.316 で測った値）：
  - `pnpm check:changed`：check を 3 本並列に動かし、cgroup の peak は 11.6 GB（process 1 つで最大 4.9 GB）。包んで回す。
  - 型チェックの `--compiler=native`（TypeScript 7 の Go の tsc）：checker を 1 つにしても、node の project だけで 8 GB を超える。使わない。
- 軽いもの：`pnpm tc:node` / `tc:web` / `tc:cli`（bun で、cache なしでも最大 2.4 GB）、`pnpm test <file> --maxWorkers=2`（0.6 GB）、`oxlint` / `oxfmt`（0.1 GB）。
