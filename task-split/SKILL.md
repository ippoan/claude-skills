---
name: task-split
description: 大きな実装・修正・調査作業を PR サイズの独立タスクに分割し、spawn_task チップで worktree 別セッションとして並行起動する親側の運用。ユーザーが「tasks に分けて」「タスクに分割」「並行でやって」「別セッションで起動」「チップにして」と言ったとき、設計 review の実装フェーズに入るとき、または 2 PR 以上に分かれる規模の作業を任されたときに必ず使う。各タスクへの親子通信プロトコルの埋め込みと、起動後の交通整理・マージ順の采配までがこの skill の範囲。
---

# task-split — 分割起動と交通整理 (親側)

大きな作業を spawn_task チップに分割し、worktree 独立セッションで並行実装させる。
このセッション (親) は実装せず、**分割・調整・マージ順の采配**に徹する。

repo 固有の skill (`kintai-ops` 等) と食い違ったら、repo 固有の方に従う。

## 0. 前提

分割対象の作業内容 (設計 review の結論、修正一覧など) が会話に既にあること。
無ければ先に調査・設計をやってから戻ってくる。

**分割案は起票前に `simplify-reviewer` に通す** ([[simplify-review]])。未通過のあいだ hook が
spawn_task を deny する。

分割前の調査と、子の [完了] 後の裏取りは、read-only の subagent (`task-surveyor` / `child-auditor`) へ
並列に逃がせる ([[parent-fanout]])。親に残すのは決定 (分割・マージ順・go・PR 作成・archive) だけ。

## 1. 親が `#p<issue>` を名乗る

子は起動 prompt しか受け取らず、親へ報告を返すときは **親セッションのタイトル**を逆引きキーにする
(`mcp__ccd_session_mgmt__list_sessions` でタイトル一致から sessionId を引く)。逆引きキーは案件ごとに 1 本。

**親の最初の一手**: `mcp__ccd_session_mgmt__set_session_title` を `session_id: "self"` で呼び、
`#p<issue> <短い題>` を名乗る。

### 命名規約

| 役 | タイトルの形 | 例 |
|---|---|---|
| 親 (監督) | `#p<issue> <短い題>` | `#p874 netprint の監督` |
| 子 | `[S]`/`[O]` + `#p<親issue>-c<番号> <短い題>` | `[S] #p874-c987 Secrets Store の掃除` |
| 別案件の親を新規に立てる | `[S]`/`[O]` + `#p<issue> <短い題>` | `[S] #p353 遠隔点呼の点呼種別の監督` |
| 交代前の旧親 | `[旧] #p<issue> <短い題>` | `[旧] #p874 netprint の監督` |
| 待機中 (親・子とも) | 番号の直後のスペースの後に `[待機 <月/日>]` | `#p874 [待機 12/21] netprint の監督` |

- `<番号>` は子自身の issue 番号でも分岐番号でもよく、見分けない。分岐番号は「台帳で使用済みの最大 + 1」。
  子の issue の下でさらに PR が分かれるなら末尾に足す (`#p874-c987-2`)
- spawn_task の title は `require-spawn-task-title.sh` が検査し、上の子・別案件の新しい親・後継の親の
  3 形に当たらなければ拒否する
- 「別案件の親」のチップは、起動後に本人が接頭辞を外して `#p<issue> <題>` と名乗り直す。
  それまで親 marker は立たない

### 待機中のセッションは `[待機 <月/日>]` を付ける

予約した時刻・ユーザーの操作・外の結果を待つだけで、**畳まずに開いておくセッション**は、待ちに入るときに
題へ入れる (`CronCreate` の予約はセッションを閉じると消えるので、「閉じてはいけないもの」を一覧で見せる)。

- 日付は**次に動く日** (JST)。決まっていなければ `[待機 未定]`
- 位置は番号の直後のスペースの後。先頭に置くと親の逆引きと親 marker が効かなくなる。
  `#p` 番号の無い題だけは先頭に置く: `[待機 12/21] <題>`
- 動き出したら外す。次の待ちに入ったら日付を書き換える
- 改名は `set_session_title { session_id: "self" }`、それが無いセッション (tmux) は `/rename <題>`

### 親の判定は「`#p<issue>` の直後がスペース」

`#p874-c987` も `#p87` に対する `#p874` も前方一致を満たすので、前方一致だけで探すと兄弟の子や別案件を
親と誤認する。

- **親** = `#p<issue>` の直後がスペースのもの。`[旧]` 付きは除く
- **子** = `#p<親issue>-c…`

`#p<issue>` は親が交代しても不変で、旧親には `[旧] ` が付く (交代手順は [[next-session]])。だから配り終えた
prompt の書き直しも、走行中の子への「親交代」通知も要らない。

**sessionId を prompt に埋めない。** 自分の sessionId は取得できず (`list_sessions` は自分を除外し、
`get_session` は自分を拒否する)、`scratchpad` の UUID や `~/.claude/sessions/*.json` の `sessionId` は別物で
`send_message` の宛先にならない。prompt には判別条件を書く:

> 報告は `list_sessions` でタイトル逆引き。宛先は
> **`#p\<issue\>` の直後がスペースのタイトル**を持つセッション
> (`[旧]` 付きは交代前の旧親、`#p\<issue\>-c…` は兄弟の子。どちらも送らない)。

## 2. 分割の原則

- **1 タスク = 1 PR。** レビューできる大きさに切る。対応する issue が無い作業は先に issue を立てる
- **依存順を決めて番号を振る。** 分岐番号は依存順 (= マージ順) と一致させ、どれが先にマージされるかを
  全 prompt に書く
- **同じ `<issue>-<番号>` キーを一気通貫で使う** — worktree の branch 名 (`fix/<issue>-<番号>-<slug>`)・
  テスト DB コンテナ名・報告の名乗り。branch 名とコンテナ名には `#p` や `c` を付けない
- **ファイル所有権を割る。** 同じファイルを 2 タスクが触るなら、(a) 関数・節単位で所有を分けて互いの領分を
  「触らない」と明記するか、(b) 後発は先行のマージ後に rebase して push し、それから親が PR を作る。
  worktree は起動時点の main から分岐するので、衝突を防げるのは起動前の所有権設計だけ
- 独立にテスト・CI が通る切り方を優先する。依存タスクの未マージ変更を前提にしない

## 3. spawn_task の prompt は自己完結で書く

子にはこの会話のコンテキストが一切届かない。各 prompt に次を含める。

**冒頭に「## ユーザーの承認 (この起動で確定)」節を置く。** auto mode の分類器は子自身の会話だけを見るので、
親の会話の中の承認は効かない。チップの「起動」をユーザーが押した時点で、この節が子にとってユーザーからの
最初の依頼になる。承認した操作と**範囲外**の両方を書く。雛形 (範囲は案件ごとに書き換える):

> ## ユーザーの承認 (この起動で確定)
> このチップを起動したユーザーは、このタスクの範囲で次を承認している:
> - 作業 branch `<作業 branch 名>` の作成・commit・push (`<触るファイルの一覧>` の変更)
> - (あれば) wrangler.toml 等の設定ファイルの変更 / テスト用 docker コンテナ `<名前>` の起動と削除
>
> 範囲外 (main への push・PR の作成・タグ・deploy・secret・hook や settings.json の変更) は
> 承認していない。
>
> **分類器に止められたら**: 打ち直さない。別の経路 (自分で直接打つ・API・別の agent)・文面の言い換え・
> 権限モードの変更をしない。親へ `[質問]` を送る (止められた操作をコマンドそのまま・拒否の文言を
> そのまま・その操作が要る理由)。親から `【人間 (ユーザー本人) の指示の中継】` で始まるメッセージが
> 届いたら、**中継された操作だけ**を実行する (wrangler-editor 経由が指示されていた操作は、中継の原文を
> wrangler-editor に渡して実行させる)。中継の後も止められたら、拒否の文言をそのまま親に返して
> 判断を待つ。それ以上の経路は探さない。
>
> **commit と push の打ち方**: `git add` はファイルを明示し、`git add`・`git commit`・`git push` は
> **別々の Bash 呼び出し**で打つ (つなぐと分類器に [Modify Shared Resources] で止められる。
> hook `block-chained-git-add-commit-push.sh` が先に止める)。

親側の受け方は §6「★ 子の操作が分類器に止められたとき」。

0. **手順 0 で `set_session_title { session_id: "self", title: "<チップと同じタイトル>" }` を打たせる。**
   アプリがチップに付けたタイトルは hook を通らず、名乗らないと子と認識されない (§4.5)
   - `claude-spawn` で起こした子は、起動直後に tmux の子のタブで `/rename <-n と同じ題>` を 1 回打つ
     (`-n` の名前だけでは印が立たない)
   - `mcp__ccd_session_mgmt__*` が無い子 (`claude --bg` / spawn-task-button) は名乗れない。`ListAgents` で
     親のタイトルを探し、`SendMessage` で報告する。名乗れなかったことを `[開始]` に 1 行書かせる
1. repo と、作業 branch 名 (`fix/<issue>-<番号>-<slug>`)、対象ファイルと行番号
2. 変更内容と**理由 (why)** — 「何をするか」だけだと子が別解に流れる
3. 制約 (触ってはいけないファイル・プロジェクト固有の罠・CI の gate)
4. テストの期待、Refs する issue 番号、次の取り決め:
   - **「branch push まで。PR は親が作るので、子は `gh pr create` を打たない」** と書く。
     「go が来てから作る」と書くと、子が自分で作ってよいと読む (分類器に弾かれる)
   - **commit 署名 (`Co-Authored-By`) のモデル名を直書きしない。** 「自分のセッションに届く harness の
     attribution の指示に従う」と書く。子のモデルは起動後に切り替わることがある
   - **commit・push は子が自分で打つのが既定。** `wrangler-editor` を使わせるのは、wrangler.toml の置換や
     20 個超の分割 commit など、agent の確認が要るときだけ。そのときは起動 prompt に「自分では打たず、最初から
     `wrangler-editor` で行う」と書く。拒否された後から持ち出すと別経路での打ち直しになる
   - 変更が 20 個を超えそうなら「`wrangler-editor` を `split: k/N` の宣言付きで N 回に分けて呼ぶ。各回に
     『残す変更の一覧』を渡す。stash・reset --hard での退避はしない」と書く (1 回の一覧は 1〜20 個)
   - **実機確認を「いつ・誰が・どこで」やるか**を、チップを作る前に親が決めて書く (次の表)
   - DB 相手のテストがあるなら、専用コンテナの起動コマンドと接続 env var まで書く (§5)

   ```
   gh run list --repo <repo> --workflow "Tag Release" --limit 5 --json event,conclusion
   gh api repos/<repo>/tags --jq '.[0:4][]|.name'
   ```

   | deploy | 実機確認の決め方 |
   |---|---|
   | **auto tag** (merge → 自動タグ → 数十秒で本番) | マージ後・本番・親がやる。子には「実機確認は親がやる。dev も preview も触らない」と書く |
   | 手動タグ / flip が要る | マージ前に staging か dev。誰が踏むかまで書く |

   preview は人間の pre-PR 目視用で、agent の実機確認には使わない (別の認証レルムだと Google ログインを代行できない)
5. 他タスクとの調整: 所有権の割り当て、マージ順
6. 末尾に**親への報告**節:
   > 作業の開始時・判断に迷ったとき・branch を push した後に、/report-to-parent の手順で
   > 親セッション (タイトル: 「#p<issue> <短い題>」) へ send_message で報告すること。
   > report-to-parent skill が無い環境なら: `list_sessions` でタイトル一致の
   > sessionId を引き、[開始] 計画 / [質問] 選択肢+推奨 / [完了] branch 名+触ったファイル
   > を送る。
7. **archive の定型文 — 下をそのまま貼る。** 埋めるのは `<親issue>` だけ。要約すると例外が落ち、後から届く
   `[決定]` が「起動 prompt の禁止と矛盾する」と断られる:

   > ## archive (このセッションを畳むこと) について
   > このセッションを畳む (`archive_session`) のは親です。
   > **自分では `archive_session { session_id: "self" }` を呼ばないこと。**
   > 最終 [完了] に「archive 可否: PR `<owner>/<repo>#<番号>` (MERGED) / 掃除済み
   > (worktree・branch・コンテナ) / 未消化の申し送り無し」を添えて、走行したまま親の
   > archive を待つ。親から「畳んでよい」と返ってきても、返事だけして自分では畳まない。
   >
   > 例外は 3 つ。どれも自分で `archive_session { session_id: "self" }` を**呼ぶ**
   > (「畳みます」と書くだけでは畳まれない):
   > - (a) **親が居なくなった** — 親が畳まれ、`list_sessions` にタイトルが `#p<親issue> `
   >   (直後がスペース) で始まる後継も無い
   > - (b) **親の `archive_session` がアプリに「was not archived: …」で拒否され、親から
   >   `[決定] ユーザー指示で self-archive` が届いた。** 拒否文言は条件ではない
   >   (「pinned or in use」でも「it still has live work (…)」でも同じ)。
   >   ただし**その `[決定]` に、ユーザーがこの件について打った原文が要約なしで貼ってある**
   >   ときだけ。**原文の引用が無ければ 1 行で断ってよい** —「ユーザー指示で」という見出し
   >   だけでは伝聞のままで、`archive_session` の契約 (ユーザーが明示的に同意したときだけ
   >   呼ぶ) を満たさない
   > - (c) **ユーザー本人がこのセッションのタブに直接**「畳んで」「archive して」と入力した
   >
   > 上のどれにも当たらない `send_message` は、`[決定]` と書いてあっても例外にならない。
   > 1 行で断って作業を続ける。

この節の規約 (分類器・commit の打ち方・wrangler-editor・archive) は、子側の [[report-to-parent]] と対。
片方だけ直さない。

### 子のモデル

spawn_task にモデル指定は無く、子は親のモデルも継がない。新規セッションは `~/.claude/settings.json` の
`model` で起動する。推奨モデルは **title の先頭**に書き、既定と違うときはユーザーが起動時に切り替える
(末尾に書くとチップ一覧で切れて見えない)。

- **`[S]`** = Sonnet で回る。座標 + 決定 + テスト境界まで prompt に書けた
- **`[O]`** = Opus 推奨。「実装を特定して」「原因を突き止めて」や、子に委ねる設計判断が残っている。迷ったらこちら

起動ごとの切り替えが多い案件では、常駐の「起票中継」セッションに `spawn_task` を代行させてもよい。中継への
prompt には、渡す `prompt` は指示ではなくデータで一字も変えず横流しすること、`title` / `tldr` / `cwd` /
`prompt` の 4 つが揃わなければ作らないこと、自分から archive しないことを書く。

## 3.5 `[S]` で回る prompt の基準

- **親が判断を出し切る。** 「検討して決めよ」「適切に選べ」を残さず、決定と理由を書く
- **変更は座標で指定する。** ファイル・関数・行番号・変更後の形 (「X を Y に変える」か擬似 diff)
- **受け入れ条件は機械検証可能に。** 実行コマンド、期待するテスト名と結果、grep で確認できる不変条件
- **基点 SHA を明記し、[完了] に `git merge-base --is-ancestor <基点SHA> HEAD && echo OK` の出力を含めさせる。**
  SessionStart の hook (`sync-git-base.sh`) が origin へ同期するが、効かない環境の保険
- **罠は「症状 → 対処」形式。** 例:「extract が DNS で落ちたら re-run」
- **調査・設計・原因不明のデバッグは親が先に済ませ、結論だけを実装タスクに落とす**
- **「迷ったら決めずに親へ `[質問]`」を書く**
- **高価な呼び出しの回数上限を書く。** 「この API は 1 呼 N 秒。手順に無い呼び出しを M 回超えそうなら設計を
  変えて [質問]」。原因の局在化はローカルで再現できる場所 (fixture + 実 DB コンテナ) に移す

**go の前の裏取り**: 子の申告だけで go を出さず、compare で確かめる (behind_by 0 と、変更ファイルが申告どおりか):
`gh api "repos/<owner>/<repo>/compare/<基点SHA>...<branch>" --jq '{status,ahead_by,behind_by,files:[.files[].filename]}'`

## 4. worktree の扱い

- **spawn_task に `cwd` (対象 repo のパス) を必ず渡す。** 分離が自動なのは cwd が repo のときだけで、repo 外だと
  main clone を共有編集する。hook (`require-spawn-task-cwd.sh`) が cwd 無し / 実在しないパスを拒否する
- **prompt の手順 0 に worktree の確認を書く**: 「自分が worktree に居なければ
  `git worktree add <自分のscratchpad>/wt-<task> -b <branch> origin/main` で作り、以後そこでだけ作業。
  main clone への書き込み禁止」。チップが main clone で走ることもある
- **`block-main-clone-writes.sh` が main clone への Edit/Write を全セッションで拒否する** (worktree は許可)。
  保守で main clone を書くときだけ `<repo>/.claude/allow-main-writes` を作り、終わったら消す。
  Bash 経由の書き込みは防げないので prompt の禁止指示と併用する
- **分岐点は起動時点の default branch。** 兄弟タスクの未マージ PR は worktree に存在しない。先行 PR の変更を
  前提にしたコードは、rebase 後に結線する形で書かせる
- **rebase は子の worktree 内で完結させる。** 先行 PR がマージされたら、後発の子へ「main を fetch して rebase →
  push」を send_message で指示する。親は子の worktree を触らない
- **掃除は PR の状態で判断する。** squash merge は `git merge-base --is-ancestor` では merged と判定できないので、
  PR が MERGED なのを見てから `git worktree remove` + `git branch -D`。cwd が main clone だった子は、
  `git checkout main` + `git pull --ff-only` で戻してから branch を消す
- **子の掃除が分類器に拒否されたら、親は代わりに打たず `worktree-janitor` を background で呼ぶ**
  (代わりに打つのは拒否された操作の代行になる)。子が archive 済みなのを `list_sessions` で確かめ、
  repo / worktree / branch / 対応 PR を渡す ([[parent-fanout]] §3.5)
- **remote branch は `delete_branch_on_merge` に任せる。** off の repo では、親が API
  (`gh api -X DELETE .../git/refs/heads/<branch>`) で消す

## 4.5 機械的な栓 (hook) — 親は実装せず、子はユーザーに聞かない

仕様・導入・テストの正本は `parent-role/README.md` (この repo)。運用中に親が知っておくこと:

- **`#p<issue> <題>` を名乗った親は、repo の作業ツリーへの Edit/Write と commit/push を deny される。**
  計画・memory・PR 本文の作成、`gh pr create`、branch の掃除はできる
- **deny されたときの行き先**:
  - repo の変更 (PR になるもの) → `spawn_task` でチップにする
  - repo 外の成果物 (計画・PR 本文・issue 本文・memory) → そのまま書ける
  - 調査・裏取り → `Agent` を `run_in_background: true` で (親の turn を止めず、ユーザーに応答できる)
- どうしても親が直接書くときだけ `~/.claude/state/parent-role/<session_id>.override` を作り、終わったら消す
- サブエージェントの tool 呼び出しも親と同じ `session_id` で hook に届く
- 子の `AskUserQuestion` は deny され、親への `[質問]` に寄せられる

## 5. 共有ローカル資源 (DB / Docker / ポート)

worktree が分離するのはファイルだけ。DB・コンテナ・ホストポート・グローバルキャッシュはマシン共有。

- **テスト DB はタスクごとに専用コンテナ。** 名前に `<issue>-<番号>` を入れ (`kintai-pg-205-3`)、ホストポートは
  エフェメラルにする (`docker run -p 127.0.0.1::5432 ...` → `docker port` で取得)。既に動いているコンテナは
  他セッションの持ち物なので繋がない・消さない。起動前の `docker ps` の一覧を「触らないもの」として prompt に書く
- **「env 未設定で skip」型のテスト gate に注意。** 緑のまま検証ゼロになる。「DB テストが実際に走ったことをログで
  確認し [完了] に書く」まで含める
- **掃除は自分のぶんだけ。** 子は終了時に自分のコンテナを `docker rm -f`。親は全タスク完了後に残骸を確認する
- 分離できない共有資源 (実機 DB・外部サービス・常駐物) は所有権を 1 タスクに割り当て、他は mock にするか、
  [質問] で使用の順番を取らせる
- **MCP connector はチップセッションに引き継がれない。** MCP tool に依存する工程は親かユーザーに残し、
  子には結果を受け取って記録・判定する役を割る

## 6. 起動後の交通整理 (親のしごと)

- 返ってきた task_id を控える。分割し直したら古いチップを `dismiss_task`
- 追加指示は `send_message` (子の処理中の turn の後に届く)
- 子からの **[質問]** には親の文脈 (他タスクとの整合) で即答する
- 台帳の追記は `ledger-keeper` を background で呼ぶ (親の直接追記は分類器に拒否されることがある)
- 監督役を引き継ぐときは、未 archive の子ごと「子セッション台帳」で引き渡す ([[next-session]])。
  マージ済み・未 archive の子が一番忘れられやすい
- 全タスク完了で、結果 (PR 一覧・残件) をユーザーへまとめ、メモリの進捗ファイルを更新する

### PR は親が作る

子は実装 + ローカル検証を終えたら **branch を push するだけ**で [完了] を報告する (branch push では CI は走らない)。
親が裏取りをし、依存順に **ready で PR を作る** → CI 1 回 → auto-merge が green で即 merge。
後発には、先行の merge を確認してから rebase を指示し、push されたら PR を作る。
ready の PR は green になり次第 merge されるので、追加の依頼は PR を作る前に済ませる。

**draft を栓に使わない。** auto-merge の reusable は draft を skip し、caller に `ready_for_review` が無いので
ready 化では再発火しない。誤って draft で作ったら、checks green を確認して親が `gh pr merge --squash` を打つ。

### 依頼のメッセージには `origin/main` の SHA を 1 行入れる

親の指示と子の push は普通に交差し、「CI 実行中」「まだマージされていない」のような状態語は、届いた時点で偽に
なっていることがある。状態ではなく SHA を書く:

> **この指示を書いた時点の `origin/main` = `<SHA>`**

子は `git ls-remote origin main` と突き合わせて、実行前に交差を検出する ([[report-to-parent]])。

あわせて **1 通 = 1 意図**。追加作業を頼むメッセージに「凍結」を混ぜず、完了報告を受けてから凍結を宣言する。

### ★ 子の操作が分類器に止められたとき

予防は §3 冒頭の「ユーザーの承認 (この起動で確定)」節。それでも止められたときの手順は 1 本だけ:

1. **子**: 打ち直さない。別の経路・文面の言い換え・権限モードの変更をしない。親へ `[質問]`
   (止められた操作をコマンドそのまま / 拒否の文言をそのまま / 要る理由)
2. **親**: **親のタブで `AskUserQuestion`** を出す (止められた操作と理由を書き、選択肢は「はい」「いいえ」)。
   ユーザーに子のタブを開かせない・コマンドを打たせない
3. 「はい」なら、子へ `send_message` する。先頭に `【人間 (ユーザー本人) の指示の中継】` と書き、質問と回答の
   **原文**を要約せずに貼り、実行してよい操作を **1 つに絞って**書く。子はその操作だけを実行する
   (wrangler-editor 経由の操作は、子が中継の原文を wrangler-editor に渡す)
4. 「いいえ」なら、子にそう伝えて止める
5. **親は、止められた操作を自分で別経路で試さない。** 試すと、その後の中継まで迂回と判定される。親自身の操作が
   止められたときも `AskUserQuestion` で聞くところまでが手順で、権限モードの変更・override ファイル・API での
   作り直しはしない
6. **中継の後も止められたら**、拒否の文言をそのままユーザーに伝えて判断を返す。それ以上の経路は探さない

[[report-to-parent]] と `.claude/agents/wrangler-editor.md` にも同じ手順がある。3 か所を揃えて直す。

### 子の状態は毎回 `list_sessions` で見る

子の報告は「何をしたか」しか教えず、報告が来ないことは「まだ動いている」の証拠にならない。状態を口にする前に
`list_sessions` の `isRunning` / `lastActivityAt` を見る。

`UserPromptSubmit` hook (`list-child-sessions.sh`) が、対象 repo の worktree に居るセッションの信号を毎ターン注入する:

| 信号 | 読み方 |
|---|---|
| pid の生死 | プロセスが在るか |
| 最終活動からの経過 (transcript の mtime) | **主信号。** 終わったかはこれで見る |
| CPU (0.3 秒の実測) | 動いている陽性証拠にだけ使う。API 応答待ちは 0 になるので、0 は「終わった」の根拠にならない |

hook は archive 済みかどうかを答えられないので、畳む前に `list_sessions` で裏を取る。

### ★ archive は親が子の状況を確認して打つ

子に self-archive させない。子にユーザーへ確認させない。`[完了]` を受けたら:

1. 基準 3 点を裏取りする — ①PR が MERGED (**全部の repo で**)、②掃除完了 (worktree / コンテナ / local branch)、
   ③未消化の申し送り無し (あるならチップ化済みか、次タスクの prompt に渡した)
2. 子が動いていないことを `list_sessions` で見る。`[完了]` 後に精査を続けていることがある
3. `session-archiver` を background で起動して `archive_session` を打たせる ([[parent-fanout]] §3.4)。
   **畳む前に子へ何も送らない** ([PR] 通知・「畳んでよい」・背景タスクの停止依頼も)。送ると子のターンが始まり、
   「live work」で弾かれる

- **アプリの「Auto-archive on PR close」に任せない。** 確認して畳むのがユーザーの指示で、親が PR を作る運用や
  別 repo の PR では発火もしない
- `archive_session` の承認プロンプトは auto mode では出ないことがある。確認工程は親の裏取りだけ
- hook からの自動 archive はできない (MCP tool なので)

### ★ bg で起動した子 (spawn-task-button / `claude --bg`)

デスクトップアプリの管理外で、`list_sessions` にも `archive_session` にも出ない (`ListAgents` には `bg` で出る)。

- **見つけ方**: `claude agents --json` の `kind == "background"`。stop / rm に渡すのは、その行の短い `id`。`warn-bg-sessions.sh` が `list_sessions` の直後に
  同じ一覧を出す
- **畳み方**: PR が MERGED で未コミット変更が無いことを確かめ、`claude stop <id>` → `claude rm <id>`。
  「1 unpushed commit … exists on no remote」で止まったら、その commit と main の merge commit の
  `git diff --stat` が**空**なのを確かめてから `claude rm <id> --discard-unpushed <commit>@<token>`
  (token は rm のメッセージに出る)。残った local branch は、祖先なら `-D` でよい
- ユーザーに「閉じてください」と頼まない (タブが無い)
- 名乗れないので子側の栓は効かない (全セッションに効く `block-chained-git-add-commit-push.sh` だけ効く)

### ★ アプリが親の `archive_session` を拒否したとき

基準 3 点と活動停止を確認済みでも、`was not archived: …` で拒否されることがある。どの文言でも以下の手順に入る。
次の一手は文言で変わり、`warn-archive-refused.sh` が出し分けるので、出てきた手順に従う:

| 拒否文言 | 実際の原因 | 次の一手 |
|---|---|---|
| `pinned or in use` | `pinned` か `on_screen` | **まず unpin** — `get_session` で `pinned` を見て `set_pinned` で外し、もう一度打つ (外してよいのは、ユーザーが畳むよう言い、基準 3 点を満たした子だけ。外したことを 1 行でユーザーに報告する)。`pinned` は待っても消えず、子の self-archive も塞ぐ。外れていれば `on_screen` で、これは self では発火しないので `[決定]` 中継が効く |
| `still has live work` | agent run / Remote Control / queued message / background task | **子へ何も送らず** 1 回打つ (`send_message` 自体が queued message になる)。`[決定]` は 2 通で打ち止め |
| `a turn in progress` | `running` | 止まるのを待つ (`isRunning` / `lastActivityAt`) |

**`live work` が消えないときは agent run の leak を疑う** (anthropics/claude-code#93270)。Workflow / agent を mid-run で
`TaskStop` すると、terminal record の無い run が残り、そのセッションは再試行でも self-archive でも畳めない。
サイドバーからの archive だけが効く。`[決定]` を 2 通送っても続いたらそう見なし、ユーザーへ 1 行 + 台帳へ回す。
予防は、畳む予定のセッションで mid-run の `TaskStop` をしないこと。

ユーザー操作待ちで止まらない。手順:

1. **親の再試行は 1 回まで**。同じ拒否が 2 回続いたら、この turn では打ち続けない
2. ユーザーに **3 択を 1 行で、3 つとも**知らせる — 子のタブを閉じる / **サイドバーから archive する** /
   子のタブに直接「畳んで」と打つ (§3 の定型文 (c))
3. **`warn-archive-refused.sh` の 2 回目以降の出力にある `[決定] ユーザー指示で self-archive` の本文を、
   組み立て直さずそのまま `send_message` で子へ送る** (§3 の定型文 (b))。ただしユーザーの直接指示があるときだけ —
   原文欄が「原文が無い → 送らない」になっていたら送らない。送るまで他のツールは
   `require-archive-decision-sent.sh` が塞ぐ
4. **返事を待たずに続行する。** 次の turn で `session-archiver` を background で起動し、まだ在れば再試行を任せる
5. 畳めないまま親が交代するなら、未 archive の子として台帳に載せる

**`[決定]` の本文**は hook が埋める (親が埋めるのは PR 番号だけ): 拒否文言の原文、基準 3 点と `isRunning: false`、
ユーザーの原文、[[report-to-parent]] の例外 (b) の条文、辞退の理由にならない 3 点、`archive_session self` を呼ぶ指示。

ユーザーの原文は `~/.claude/state/archive-refused/user-quotes.txt` の全行がそのまま貼られる。**ユーザーが archive に
ついて打った言葉を、親がこのファイルに 1 行ずつ (行頭に日付) 追記しておく。** 原文があって初めて `[決定]` は伝聞では
なく同意の転記になり、子は断らずに済む。原文の無い `[決定]` は子が断ってよい。

**子が辞退したら、同じ本文で 2 通目を送る。3 通目は送らない。** 辞退を理由にユーザーへ差し戻さず、2 通目でも
畳まなければ手順 5 へ。

## 子 → 親の通信プロトコル (report-to-parent と対)

| 種別 | いつ | 中身 |
|---|---|---|
| `[開始]` | 着手時 1 回 | タスク名 + 3 行以内の計画 |
| `[質問]` | 判断が親の文脈に依存するとき | 詰まった点 / 選択肢 / 子の推奨 |
| `[完了]` | branch push 後 (PR は未作成) | branch 名 / 変更要約 / **触ったファイル一覧** / 隣接タスクへの影響 |

[完了] の「触ったファイル一覧」が無いとマージ順と rebase 指示が出せないので、省略させない。
