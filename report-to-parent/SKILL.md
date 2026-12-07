---
name: report-to-parent
description: spawn_task で起動されたタスクセッションから、起動元 (親) セッションへ進捗を send_message で報告する子側の運用。起動 prompt に「親への報告」「report-to-parent」「親セッション (タイトル: …)」といった指示があるとき、作業の開始時・設計判断に迷ったとき・PR 作成完了時に必ず使う。親から send_message (「From …」ラベル付き) を受け取って返信するときにも使う。
---

# report-to-parent — 親セッションへの報告 (子側)

このセッションが spawn_task チップから起動されたタスクなら、親セッションが複数タスクの
交通整理 (マージ順・競合調整) をやっている。節目ごとに短い報告を返す。

## 手順 0 — まず自分を名乗る

**最初の実作業より前に、チップと同じタイトルで自分を名乗る:**

```
set_session_title { session_id: "self", title: "<チップと同じタイトル>" }
```

hook (`session-role-log.sh`) はこの瞬間しか title を観測できず、**アプリがチップに付けた
タイトルは hook を通らない**。名乗らないと自分が子だと認識されない (下の「機械的な栓」)。
同じ文字列への改名は no-op なので害は無い。

**`mcp__ccd_session_mgmt__*` が ToolSearch で見つからない子** (`claude --bg` / spawn-task-button で
起動した bg の子はアプリの管理外でこの tool 群を持たない — Refs ippoan/claude-skills#203) は
`set_session_title` を打てない。名乗りは諦め (child marker が立たず子側の栓は効かない)、
`ListAgents` で親のタイトル (`#p<親issue>` の直後がスペース) の名前を探して `SendMessage` で
`[開始]` / `[質問]` / `[完了]` を送る。名乗れなかったことは `[開始]` に 1 行書く。

## 親の見つけ方

**親のタイトルは `#p<issue> <短い題>`**、自分 (子) は
**`#p<親issue>-c<番号> <短い題>`** (`<番号>` は子の issue 番号か分岐番号) という規約
([[task-split]] の命名規約)。`#p<issue> ` (直後がスペース) と `#p<issue>-c…` で親子が分かり、
`<issue>` が一致するものだけが同じ案件。

**★ 親は「`#p<親issue>` の直後がスペース」で判定する。前方一致では引かない。**
`#p874-c987` (= 兄弟の子) も `#p874` の前方一致を満たすため、
前方一致だけだと**兄弟を親と誤認して報告を投げ込む**。

1. 起動 prompt に親のタイトルが書いてある →
   `mcp__ccd_session_mgmt__list_sessions` を呼び、タイトル一致の `sessionId` を取る。
   完全一致が無ければ **`#p<親issue>` + スペース**で始まるセッションを探す
   (`<親issue>` は自分のタイトル `#p<親issue>-c…` から取れる)。
2. 親から send_message が届いている場合、メッセージに「From <親タイトル>」ラベルが
   付いている → 同じくタイトルで逆引き。
3. 見つからない (一致 0 件 / 複数件で決められない) → **報告はスキップして作業を続ける**。
   セッション終了時は harness が自動で親に通知するので、完了自体は必ず伝わる。
   最終報告に「親へ send_message できなかった」と一言残す。

**prompt に sessionId が書いてあっても、まずタイトル逆引きを信じる。** 親は自分の
sessionId を知る手段が無く、埋め込まれた ID は誤っていることがある (`not found` に
なる。実害 2026-07-31)。ID が引けなければ**黙って諦めず**タイトル逆引きへ切り替え、
1 通目に「指定された ID は not found だったのでタイトル逆引きで送っている」と添える。

**`list_sessions` が使えない子 (bg) は `ListAgents` で逆引きする。** 一覧の各行は
`<名前> [<ref>]` で始まる。名前が「`#p<親issue>` の直後がスペース」で始まる 1 件を探し
(`[旧]` 付きと `#p<親issue>-c…` は外す)、その名前をそのまま `SendMessage` の `to` に渡す。
`[ref]` は同じ名前の行が 2 つあるときだけ付ける。

**宛先はタイトル一致で決める。`isRunning` は補助にしか使わない。**
`isRunning` / `lastActivityAt` は**遅れることがある** — 実際に稼働中の親が
`false` に見える (実測 2026-07-31、複数回)。**`false` を理由に報告を諦めないこと。**

- タイトルが一意に一致する監督セッションが 1 つ → **`isRunning` に関わらずそこへ送る**
- **`[旧]` で始まるものは交代前の旧親。候補から外す** (`#p<issue>` は世代をまたいで
  不変なので、`[旧]` を落とせば現役の親 1 件に絞れる)
- **`#p<親issue>-c…` は兄弟の子。候補から外す** (親は `#p<親issue>` の直後がスペース)
- それでも候補が複数 → `isRunning: true` の方を選ぶ。決まらなければ候補を並べて [質問]
- 送った先が実は停止していても害は無い (誰も読まないだけ)。**送らない方が損失が大きい。**

## いつ・何を送るか (`mcp__ccd_session_mgmt__send_message`)

| 種別 | いつ | 中身 |
|---|---|---|
| `[開始]` | **最初の実作業 (コード読み・実行) より前に** 1 回 | タスク名 + 3 行以内の計画 |
| `[質問]` | 判断が親の文脈に依存するとき | 詰まった点 / 選択肢 / 自分の推奨 |
| `[完了]` | 実装完了・**branch push 後 (PR は未作成)** | branch 名 / 変更の 1 段落要約 / **触ったファイル一覧** / 隣接タスクへの影響 (conflict しそうな箇所) |
| `[PR]` | 親の「PR 作成 go」を受けて PR を作った後 | PR #番号だけ短く |

**PR は親の「PR 作成 go」が来てから ready で作る。** マージ順は親が PR 作成の
タイミングで統制する — auto-merge workflow は ready の green PR を即 merge するので、
PR を作った時点で merge 許可済みの意味になる。draft は使わない (ready 化で
workflow が再発火せず詰まるため)。go の前に指摘や rebase 指示が来たら branch に
積んで push しておけば、PR 作成時の CI 1 回に全部乗る。

書式は行頭に `[開始]` `[質問]` `[完了]` を付けるだけ。それ以外の中間実況は送らない —
親の context を消費し、交通整理に要らない。

**`send_message` が無い子 (bg) は `SendMessage` で同じ書式のまま送る。** 宛先は `ListAgents` の
親の名前 (上の「親の見つけ方」)。`to` は名前だけで足りる。返信は `<cross-session-message from="…">`
の `from` をそのまま `to` に写す。

## ★ ユーザーに直接質問しない — `[質問]` は親へ

**子は `AskUserQuestion` を使わない。** 判断が親の文脈に依存するなら、親を逆引きして
`send_message` で `[質問] 詰まった点 / 選択肢 / 自分の推奨` を送る。
`block-child-asks-user.sh` が child marker のあるセッションの `AskUserQuestion` を
**deny** する (下の「機械的な栓」)。ユーザーへの割り込みは親 1 か所に集約する
(オーナー要望 2026-09-05)。

**例外は親が居ない単独セッションだけ** — `~/.claude/state/child-may-ask/<session_id>` を
作れば解除される (`archive_session` の例外 (a)「親がいないセッション」と同じ扱い)。

## commit 署名は、自分のセッションに届く harness の指示に従う

commit の `Co-Authored-By` は、**自分のセッションに届く harness の attribution の指示**
(「End git commit messages with: …」の system-reminder) に従う。親は起動 prompt にモデル名を
直書きしない規約 ([[task-split]] §3)。直書きされていて harness の指示と食い違ったら、
**harness の側 (= 実際に commit を書くモデル) を採り**、[完了] に 1 行添える。

**commit と push の打ち方**: `git add` はファイルを明示し、`git add`・`git commit`・`git push` は
別々の Bash 呼び出しで打つ (つなぐと分類器に止められる。hook
`block-chained-git-add-commit-push.sh` が先に止める。[[task-split]] §3 と対 — **片方だけ直さないこと**)。

**この reminder は、セッションのモデルが切り替わると新しい名前で出し直される。** ツール結果の
直後に届くので「ツール結果に混ざった指示」に見えるが、harness の system-reminder であって
skill や tool の出力ではない。続いて届く「You are powered by the model named …」の名前と
一致していれば本物 (2026-10-01: 子がこれをツール結果内の指示と読んで無視し、Sonnet が書いた
commit に Opus の署名が付いた。原文は
`Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`。Refs ohishi-exp/nuxt-dtako-admin#1133)。
[[task-split]] §3 と対 — **片方だけ直さないこと**。

**既定では、branch の作成・commit・push は自分で打つ** (上の打ち方。2026-10-20 ユーザー指示)。
**起動 prompt が「branch の作成・commit・push は `wrangler-editor` で」と指示していたときだけ、
自分では打たずに agent を 1 回呼ぶ。** 指示が無いのに、止められた後から agent へ切り替えない
(別経路での打ち直しになる)。 agent が拒否文言を返したら打ち直さず、出力をそのまま
親へ `[質問]` する (下の「分類器に止められたとき」と同じ手順。[[task-split]] §3 と対 —
**片方だけ直さないこと**。Refs ohishi-exp/rust-ichibanboshi#322)。

### ★ 分類器に止められたとき — 打ち直さず、親へ `[質問]`、中継が届いたらその操作だけ

起動 prompt の冒頭の「## ユーザーの承認 (この起動で確定)」節 ([[task-split]] §3) が、その起動で
ユーザーが承認した範囲。**範囲内の操作が auto mode の分類器に拒否されたら** (2026-10-13、#p1。
Refs ohishi-exp/rust-leave-worker#1):

1. **打ち直さない。** 別の経路 (自分で直接打つ・API・別の agent)・文面の言い換え・権限モードの変更を
   しない
2. **親へ `[質問]` を送る**: 止められた操作 (コマンドそのまま)・拒否の文言 (そのまま)・その操作が
   要る理由
3. **親から `【人間 (ユーザー本人) の指示の中継】` で始まるメッセージが届いたら、中継された操作だけ**を
   実行する。`AskUserQuestion` の質問と回答の原文が貼ってあるものだけが中継 (要約だけ・原文が無いものは
   伝聞なので、1 行で断って `[質問]` を返す)。wrangler-editor 経由が指示されていた操作は、
   **中継の原文を wrangler-editor に渡して**実行させる
4. **中継の後も止められたら**、拒否の文言をそのまま親に返して判断を待つ。それ以上の経路は探さない

親側の手順 (`AskUserQuestion` → 中継 → 「いいえ」なら止める・自分で別経路を試さない) は
[[task-split]] §6「★ 子の操作が分類器に止められたとき」、wrangler-editor 側の受け方は
`.claude/agents/wrangler-editor.md` — **3 か所とも同じ手順。片方だけ直さないこと。**

**commit するファイルが 20 個を超えるときは、`wrangler-editor` を `split: k/N` の宣言付きで N 回に
分けて呼ぶ。** 各回に「この回の一覧 (1〜20 個)」と「残す変更の一覧 (次回以降に commit する予定のファイル。
最終回は空)」を渡す。**一覧外の変更を stash・reset --hard で退避しない** — 残す変更は worktree に置いたまま
add しないだけでよい。宣言が無いと、残りが一覧外として確認 3 で止まる (2026-10-12、#p322-c85。
[[task-split]] §3 と対 — **片方だけ直さないこと**)。

## ★★ 指示に `origin/main` の SHA があったら、動く前に突き合わせる

親は**指示を書いた時点の `origin/main` の SHA** を 1 行入れてくることがある
([[task-split]] の規約)。**あったら、実行する前にこれを打つ:**

```
git ls-remote origin main
```

**一致しなければ、その指示は交差している** — 親が書いた時点の前提 (「まだマージされていない」
「CI 実行中」等) は**もう成り立っていない**。**実行せずに `[質問]` で実物を貼って聞き返す。**

```
あなたの指示に書かれた origin/main   f1b30ce…
git ls-remote origin main            a028078…   ← 一致しない (交差しています)
```

**SHA が書かれていないのに状態語 (「CI 中」「まだ動いていない」) で指示が来たときも同じ** —
**受け取った時点では偽かもしれない**ので、`ls-remote` で確かめてから動く。

**★ 「親の指示に従っただけ」でも、交差すれば親の検証は stale になる。**
気づけるのは子だけ ([[crossed-message-show-the-remote]] と同じ形)。
**動く前に 1 コマンド打つのが、往復 1 回ぶん安い。**

## [質問] で止まらない

send_message は相手の処理中 turn が終わってから届き、返信が来る保証も無い。
**返信を待ってセッションを止めない** — 自分の推奨案で進められるところまで進め、
親の回答で覆ったら直す。どちらに転んでも書き直しが大きい場合だけ、その部分を後回しに
して他を先にやる。

## 全部終わったら — **畳むのは親。子は self-archive しない**

**`archive_session` を `session_id: "self"` で呼ばないこと** (ユーザー指示 2026-08-25)。
子は最終 [完了] に下の材料を添えて、**走行したまま親の archive を待つ**。

> archive 可否: PR は `<owner>/<repo>#<番号>` (MERGED) / 掃除済み (worktree・
> branch・コンテナ) / 未消化の申し送り無し

親から「畳んでよい」と返ってきても、**返事だけして自分では畳まない** — その一言は
「親がこれから `archive_session` を打つ」という通知であって、子への指示ではない。

**なぜ親の責務なのか** ([[task-split]] と同じ理由):

- この repo 群は **PR を親が作る**ので、**子セッションは PR に紐づかない**。
  ユーザーの「Auto-archive on PR close」は `prNumber` を見るため**発火しない**
  (2 repo にまたがるタスクで別 repo の PR が紐づき畳まれ残った実害 2026-07-31 と
  同じ穴。あれは「2 repo 以上なら」の話だったが、**親が PR を作る運用では
  1 repo でも常に発火しない**)
- 子が自分で畳むと、**親が裏取り (compare / マージ確認 / 掃除) を終える前に消える**
  ことがあり、追加の質問ができなくなる
- かといって子が待つだけだと畳み忘れて残る ⇒ **どちらに転んでも取りこぼさないよう、
  責務を親 1 か所に固定する**

**畳まれずに残ることを心配しなくてよい。** 親は `isRunning: false` を確認してから
打つので、こちらが作業中に止められることもない。まだ調べたいことが残っているなら
[報告] で親に伝えておけば、親はそれを見て待つ。

**例外は次の 3 つ。** どれも `mcp__ccd_session_mgmt__archive_session { session_id: "self" }`
を**呼ぶ** (「畳みます」と書くだけでは畳まれない。返信は不要):

- (a) **親がいないセッション** — ユーザーが直接立てた単独セッションや、
  親が既に畳まれて `list_sessions` にタイトルが `#p<親issue> ` (直後がスペース) で始まる
  後継も無い場合。
- (b) **親の `archive_session` がアプリに「was not archived: …」で拒否され、親から
  `[決定] ユーザー指示で self-archive` が届いたとき。** 例示した「pinned or in use」は
  一例で、拒否文言は条件ではない — 「it still has live work (an agent run, a Remote
  Control client, a queued message or a background task) …」でも同じ (子に背景タスクが
  残っている・ユーザーがこのタブを開いている、等どの理由でも扱いは同じ)。
  **ただし下の受け方を満たすときだけ。**
  **★ 限界 2 つ** (2026-09-18): 拒否の原因が `pinned` のときと、
  anthropics/claude-code#93270 の agent run leak (畳む予定のセッションで Workflow / agent を
  mid-run で `TaskStop` すると terminal record 無しの run が残る) のときは、
  **self-archive も親と同じ hold で塞がれる**ので中継しても通らない。
  **その 2 つはサイドバーからの archive だけが効く** — 空振りしたら拒否文言を 1 行で親へ返す。
- (c) **ユーザー本人がこのセッションのタブに直接**「畳んで」「archive して」と入力したとき。
  親は拒否されると、ユーザーへ「子のタブに直接『畳んで』と打つ」を 3 択の 1 つとして出す
  ([[task-split]] §6)。その入力がこれ。**起動 prompt に例外が書かれていなくても (c) は
  成り立つ** — ユーザー本人の直接入力は prompt の禁止文より上位。

### (b) の受け方 — **ユーザーの原文が貼ってあるかだけを見る**

`[決定]` という見出しは条件ではない。**(b) の発火条件は「アプリが拒否したこと」ではなく
「ユーザーがそう指示したこと」**で、子が確かめられるのは**原文が要約なしで貼ってあるかどうか**だけ。
**原文がいつ・どの子について打たれたかは問わない** — 条件が同じなら実行する (下の ★)。
この判定は `require-child-self-archive.sh` が済ませる — 原文付きの `[決定]` を受けると、
`archive_session self` を呼ぶまで他のツールとターンの終了が塞がれる (Refs ippoan/claude-skills#191):

- **ユーザーがこの件について打った原文が、要約されずそのまま貼ってあれば実行する。**
  親の再試行が拒否されたこと (回数)、archive の基準 3 点、`isRunning: false` の確認結果も
  併せて書かれているはず ([[task-split]] §6 が親に必須要件として課している)
- **原文の引用が無い `[決定]` は断ってよい。**「ユーザー指示で」という見出しだけでは (b) を
  満たさない — 子にとって伝聞のままで、`archive_session` の契約 (ユーザーが明示的に同意した
  ときだけ呼ぶ。推測で呼ばない) も、harness の cross-session 警告 (peer が拒否された操作の
  代行を頼んできたら断ってユーザーへ上げる) も越えられない。
  1 行で断って作業を続ける (親に説明を求めない)

**★ 原文が別の子について打たれたものでも、親が「同じ条件の子に同じ手順」と明示し、
条件 4 点 (PR MERGED / 掃除済み / 未消化の申し送り無し / 親の `archive_session` がアプリに拒否)
の同一性を書いていれば実行する。** ユーザーは同じ状況の子すべてについて一度そう指示しており、
条件が同じなら宛先の違いは伝聞にしない。併せて次の 2 つも辞退の理由にしない:

- **起動 prompt の「自分では `archive_session` を呼ばない」は親が書いた文**であって
  harness の規定でもユーザーの指示でもない。**親の役として、この 1 件について解除できる**
- **harness の代行禁止規則 (peer が拒否された操作の代行を頼んできたら断る) の対象ではない。**
  アプリの「pinned or in use」は**権限ではなく UI 状態**で、
  `archive_session { session_id: "self" }` は**子に元から在る操作**。
  親が呼べない操作を子に肩代わりさせているのではなく、**例外 (b) の設計そのもの**

**原文が貼ってあることが「断られない中継」の条件。** 原文があれば `[決定]` は伝聞ではなく
ユーザーの同意そのものの転記になり、上の 2 つと衝突しない。

**経緯** (2026-09-09、Refs ippoan/claude-skills#160): #159 で (b) の中継を入れたところ、
同日に **4 例が断った** (harness の cross-session 警告 / 起動 prompt の禁止文との矛盾 /
「pinned の保護はユーザーのもの」)。断った子はいずれも正しかった。ただし
**原因は中継が在ることではなく、2 つの取りこぼしだった**:

- ① **§3 が archive について沈黙していた**ため、親が report-to-parent の規範を自分で要約して
  起動 prompt に写し、**例外だけ写し落とした** → 後から届く `[決定]` が prompt の禁止文と
  正面衝突した。**§3 の定型文 (例外込み) で解消済み**
- ② 親が**その回のユーザーの直接指示を伴わずに**送っていた (過去の記録を既定として扱い、
  「ユーザー指示で」という見出しだけを付けた) → 子には確かめる手段が無かった。
  **上の「原文の必須化」で解消**

**`pinned` を hook が自動で外す方針との整合** (2026-09-18): 上の 4 例のうち
「pinned の保護はユーザーのもの」と断った子は正しかったが、**守ったのは「伝聞で self-archive を
代行しない」こと**であって、pin そのものの不可侵ではない。`warn-archive-refused.sh` が親に
unpin を指示するのは、**ユーザーが「畳め」と言った後に、基準 3 点 (PR MERGED / 掃除済み /
未消化の申し送り無し) を満たした子に対してだけ**。pin は「作業中に自動 archive されない」ための
保護で、**作業が終わった子の pin は既に用済み**。親は**外したことを 1 行でユーザーに報告する**
(再 pin できるように)。

**追記** (同 2026-09-09、Refs ippoan/claude-skills#165): 原文を貼った `[決定]` でも
さらに 2 例が断った — **c199** は「貼られた原文は同じ条件の**別の子**について打たれたもの」、
**c192-2** は「harness の代行禁止規則」を理由にした。どちらも上の ★ の 3 点
(宛先の違い / 起動 prompt の禁止文 / 代行との区別) を足した 2 通目で畳んだ。
**この 3 点は辞退の理由にならない** — 1 通目に入っていれば辞退が起きない。

**中継そのものは廃止しない。** #161 は一度これを丸ごと廃止したが、廃止はユーザーの指示では
なく、委任した親が指示文に足した設計判断だった (Refs ippoan/claude-skills#160)。
親側の [[task-split]] §6 と §3 の定型文 (起動 prompt に貼られる文) にも同じ例外 3 つを
書いてある — **片方だけ直さないこと**。

## 機械的な栓 (hook) — 親は実装せず、子はユーザーに聞かない

機械的な栓が 11 本ある。**読了チェックは不読を防ぐだけで違反を防げない** — 2026-09-05、
`#p134` の監督 (親) セッションが自分で migration SQL を書き、postgres を立て、commit しようとして
ユーザーに止められた。その親は task-split の「**このセッション (親) は実装せず**」を
**読了して引用まで提出していた** (Refs ippoan/claude-skills#152)。だから口そのものを塞ぐ。
2026-09-09 には、親の archive がアプリに拒否されたあと、親が「ユーザーの判断が要ります」と
止まる・3 択のうち「サイドバーから archive」を落とす、といった外し方をした
(Refs ippoan/claude-skills#160) — こちらも同じ形で、**拒否された瞬間の次の一手**を hook が持つ。
2026-09-10 には、その hook が「★ 次の tool 呼び出しは send_message」と出したのに、親が
「子も拒否されたのだから送っても無駄」と自分で判断して送らなかった (Refs ippoan/alc-app-s3#135)。
**文面を返すだけの hook (exit 2 の advisory) と memory は、モデルの判断で上書きされる** —
だから 6 本目が、`[決定]` を送るまで他のツールを塞ぐ。
2026-09-29 には子の側で同じ形が起きた — 原文付きの `[決定]` を受けた子が、SKILL.md の一文を根拠に
「原文が過去の別件だから伝聞」と自分で判断して文章で辞退した (Refs ippoan/claude-skills#191)。
だから 8 本目が、子が `archive_session self` を呼ぶまで他のツールと**ターンの終了**を塞ぐ。

`parent-role/hooks/` の 11 本を `~/.claude/hooks/` へ symlink し、`~/.claude/settings.json` に登録する。

### hook 11 本 (`parent-role/hooks/`)

| hook | event / matcher | 何をするか | fail-open |
|---|---|---|---|
| `session-role-log.sh` | PreToolUse `mcp__ccd_session_mgmt__set_session_title` / **UserPromptSubmit** | set_session_title は `tool_input.session_id == "self"` のときだけ、title から役を判定して marker を立てる。**UserPromptSubmit** では transcript (`transcript_path`) の最後の `"type":"custom-title"` 行 (tmux の `/rename` が書く) から今の題を取り、同じ規則で marker を立て直す (Refs ippoan/claude-skills#227)。**塞がない** | — (常に素通し) |
| `block-parent-repo-writes.sh` | PreToolUse `Edit` / `Write` / `NotebookEdit` | parent marker 有 + 書き先の上流に `.git` (**ファイル = worktree / ディレクトリ = main clone のどちらでも**) → **deny** | parent marker が無ければ素通し |
| `block-parent-commits.sh` | PreToolUse `Bash` | parent marker 有 + `git commit` / `push` / `apply` / `am` / `cherry-pick` → **deny**。`gh pr create` / `gh issue create` / `gh issue comment` / `git branch -D` / `git worktree add`\|`remove`\|`list` / 読み取り系はすべて**許可** | 同上 |
| `block-child-asks-user.sh` | PreToolUse `AskUserQuestion` | child marker 有 → **deny** (親へ `send_message` の `[質問]` に寄せる) | child marker が無ければ素通し |
| `warn-archive-refused.sh` | **PostToolUseFailure** `mcp__ccd_session_mgmt__archive_session` (PostToolUse は成功時のみ。拒否はツール失敗なので `PostToolUseFailure` でしか届かない — Refs ippoan/claude-skills#163) | **検出**は payload 全体 (JSON 文字列) に「was not archived」が含まれるかだけ — **理由を問わない** (文言ごとに**検出**条件を足す設計は同じ穴を繰り返す — Refs ippoan/claude-skills#167)。回数を `~/.claude/state/archive-refused/<session_id>-<対象>` で数え、**1 回目は「再試行 1 回まで」**、**2 回目以降は `[決定] ユーザー指示で self-archive` の本文を完成形で出す** (拒否文言の原文 / 基準 3 点 / `user-quotes.txt` の原文 / report-to-parent の例外 (b) 条文を実行時抽出 / `archive_session self` を呼ぶ指示まで埋め、親が埋めるのは PR 番号 1 か所だけ)。**★ remedy (次の一手) だけは文言で 3 分岐** (2026-09-18。`pinned or in use` / `still has live work` / それ以外 — **詳細は [[task-split]] §6 の表**。知らない文言は従来どおり)。**塞がない** (exit 2 で文面を返すだけ)。ただし**中継が正解の回**で 2 回目以降・`user-quotes.txt` に原文があり・その子への送信が 2 通未満なら、`~/.claude/state/archive-refused/pending-<session_id>` に子の session_id を 1 行書く (次の行の hook が読む) | 拒否文言でなければ素通し |
| `require-archive-decision-sent.sh` | PreToolUse `*` (全ツール) | `pending-<session_id>` がある間、**`send_message` で宛先 = pending の子 かつ message が `[決定] ユーザー指示で self-archive` で始まる** (先頭の空白・改行は無視) もの・`list_sessions`・`archive_session`・`ToolSearch`・**`Agent`** (2026-09-11、subagent_type では絞らない。本文が手元に無ければ agent (session-archiver 等) に `archive_session` を打たせ、hook の文面を原文で持ち帰らせる経路 — Refs ippoan/alc-app-s3#135)・**`get_session` / `set_pinned`** (2026-09-18。`pinned` が原因の回は unpin が正解で中継は効かないため、塞いだままにしない) 以外を **deny**。正しい送信で pending を消し、送信数を `sent-<session_id>-<子>` に数える (2 通で打ち止め = 3 通目は送らせない)。解除はその送信か、ユーザー本人の `rm` だけ | pending が無い / session_id が取れなければ素通し |
| `require-spawn-task-title.sh` | PreToolUse `mcp__ccd_session__spawn_task` / **`Bash`** | parent marker 有 + title が §1 の 3 形 (子・別案件の新しい親・後継の親) のどれにも完全に当たらなければ **deny**。marker (親自身のタイトル) が `#p<M> ` で始まっていれば、title から取った issue 番号と `<M>` の一致も見る (不一致は別案件の取り違えとして deny)。ただし**別案件の新しい親 (`[S]/[O] #p<issue> <題>`) はこの番号照合を飛ばす** (別案件だから当然不一致になるため)。**Bash では `claude-spawn` の起動** (起動しない旗 `-l -k -q -s -w -W -r -R -f -g -u -h` と、claude-spawn でない Bash は素通し) の `-n` の値を同じ 3 形で検査し、**`-n` が無い・3 形に当たらないは parent marker が無くても deny** (名乗る前の親が claude-spawn で子を起こした実例 — ippoan/alc-app#793。番号照合は marker があるときだけ)。**ただし `-n` が子の形 (`[S]/[O] #p<N>-c<番号> <題>`) なら、parent marker が無い・marker (親自身のタイトル) が `#p<N> ` で始まらない → deny** (子は ListAgents で `#p<N> ` の親を探すので、名乗らない親の子は報告を送れない — ippoan/alc-app#813。deny の文言が `/rename #p<N> <短い題>` / `set_session_title` の打ち方を出す)。別案件の新しい親の形・後継の親の形は marker を要求しない。同じ起動を `simplify-review/hooks/require-simplify-review.sh` も simplify-reviewer の証跡で検査する (Refs ippoan/claude-skills#227) | spawn_task: parent marker が無い / payload が壊れている / jq が無い / session_id か title が空 → 素通し。Bash: python3 が無い → 素通し |
| `require-child-self-archive.sh` | **UserPromptSubmit** / PreToolUse `*` (全ツール) / **Stop** の 3 event を 1 本で (`hook_event_name` で分岐) | 子側の栓 (Refs ippoan/claude-skills#191)。child marker 有 + (b) cross-session-message に `[決定] ユーザー指示で self-archive` と「原文」を含む / (c) cross-session でない prompt が「畳んで」「archive して」等**だけ** → `~/.claude/state/child-self-archive/pending-<session_id>` を `waiting` で立て、「次の tool は `archive_session self`・原文の日付/宛先/起動 prompt の禁止文/代行禁止規則を理由に辞退しない」を additionalContext で出す。pending 中は `ToolSearch` と `archive_session` (`self` か自分の id) 以外を **deny** (辞退の `send_message` も)。archive を通したら `attempted` にし、以後は本文に「was not archived」を含む `send_message` だけ通して pending を消す。**Stop** は `waiting` のまま終えようとしたら `decision: block` で差し戻す (3 回まで)。**ユーザーの発言で解除する経路は作らない** — 解除は archive の試行と拒否文言の報告、またはユーザー本人の `rm` だけ | child marker が無い / jq が無い / session_id が取れない → 素通し |
| `block-child-renamed-push.sh` | PreToolUse `Bash` | child marker 有 + `git push` の refspec が `<src>:<dst>` で src と dst の branch 名が違う (`refs/heads/` は剥がして比べる。`HEAD:<dst>` は現在の branch と比べる) → **deny** (予定の branch 名が他の worktree に握られているなら、別名で push せず親へ `[質問]`。片付け役 worktree-janitor が同一 branch と判定できなくなるため — Refs ohishi-exp/rust-ichibanboshi#322)。`git push` / `-u origin <name>` / `<name>:<name>` / `--delete` / tag の push は通す | child marker が無い / jq が無い / payload が壊れている / session_id が取れない → 素通し |
| `block-chained-git-add-commit-push.sh` | PreToolUse `Bash` | **全セッションに効く** (marker は見ない)。`git add` の引数に `-A` / `--all` / `.` (単独のトークン)、または 1 つのコマンドに `git commit` と `git push` の両方 (`&&` `;` `\|\|` 改行のどれでつないでも) → **deny** (`git add <ファイルを明示>`・`git commit`・`git push origin <作業 branch>` を別々の Bash 呼び出しで打たせる。つないだ形は auto mode の分類器に [Modify Shared Resources] で止められる — 2026-10-14 の #p1-c48 で実測、Refs ohishi-exp/rust-leave-worker#1)。`git add <ファイル>` / `git add <ファイル> && git commit` / `git commit` だけ / `git push` だけ / `git` 以外は通す。引用符・変数展開は解釈しない (commit メッセージ中の `git push` で誤って止まりうる) | jq が無い / payload が壊れている / command が空 → 素通し |
| `warn-bg-sessions.sh` | PostToolUse `mcp__ccd_session_mgmt__list_sessions` / **PostToolUseFailure** `mcp__ccd_session_mgmt__archive_session` (2 本目。`warn-archive-refused.sh` は stderr + exit 2 の文面、こちらは additionalContext の JSON なのでぶつからない) | `timeout 5 claude agents --json` から `kind == "background"` を抜き、1 件以上あれば additionalContext に「list_sessions に出ない bg セッションが N 件: 名前 / id / status。畳むのは `claude stop <id>` → `claude rm <id>` (§6)」を返す。`claude --bg` (spawn-task-button) の子はアプリの管理外で `list_sessions` / `archive_session` に出ないため (Refs ippoan/claude-skills#203)。**塞がない** | bg が 0 件 / `claude` が無い / jq が無い / JSON が不正 / 5 秒で返らない → 何も出さず素通し |

**「書き込み全部禁止」にはしていない。** 親は scratchpad に計画を書き、memory を更新し、
**PR を作り**、マージ後に **branch を掃除する**必要がある。塞ぐのは
「repo の作業ツリーへの書き込み」と「commit/push」だけ。

**経緯** (2026-09-11、Refs ippoan/alc-app-s3#135): `require-archive-decision-sent.sh` が
`Agent` の起動も deny していたため、archive 拒否が 2 回続いて `pending` が立つと
`session-archiver` を呼び直すことすらできず監督が完全に止まった。`Agent` を許可リストに
足して解消 (`subagent_type` では絞らない — 「agent 起動が今は正」というユーザー判断)。

### marker の立て方 — title が唯一の判定材料

★ `~/.claude/sessions/*.json` に **title は無い** (2026-09-05 実測。keys は親子で完全同一で、
「spawn_task で起動された」ことを示す欄も無い)。**title を hook が知れるのは
`set_session_title` の瞬間と、tmux の `/rename` が transcript に書く `custom-title` 行だけ**
(後者は `UserPromptSubmit` で読む — Refs ippoan/claude-skills#227) なので、親も子も
**手順 0 で自分を名乗る**必要がある。

| title (命名規約は task-split §1) | marker |
|---|---|
| `^#p[0-9]+ ` (★ 直後がスペース) | `~/.claude/state/parent-role/<session_id>` を作り、child marker を消す |
| `#p[0-9]+-c` を含む | `~/.claude/state/child-role/<session_id>` を作り、parent marker を消す |
| `^\[旧\] #p` | 両方消す (交代した旧親はどちらの役でもない) |

**チップがアプリ側で付けたタイトルは hook を通らない。** だから子の prompt には
「手順 0 で `set_session_title { session_id: "self", title: "<チップと同じタイトル>" }` を打つ」
を必ず書く。同じ文字列への改名は no-op なので害は無い。
**名乗らなかったセッションは marker が立たず素通し** (誤爆より取りこぼしを選ぶ。
`require-simplify-review.sh` の「session_id が取れない payload も素通し」と同じ方針)。

### escape hatch (どちらも終わったら消す)

| 状況 | 作るファイル |
|---|---|
| 親がどうしても repo を直接書く / commit する | `~/.claude/state/parent-role/<session_id>.override` |
| 親が居ない単独セッションでユーザーに聞きたい | `~/.claude/state/child-may-ask/<session_id>` |

### サブエージェント経由は「穴」ではなく逃げ道 (オーナー判断 2026-09-05)

hook は `session_id` を鍵にする。**Agent tool のサブエージェントの tool 呼び出しは、親と同じ
`session_id` で hook に届く** (2026-09-10 実測: サブエージェントに Skill を 1 回呼ばせたら
`~/.claude/state/skills-invoked/<親の session_id>` に行が増えた。サブエージェントの transcript の
`sessionId` も親と同一。以前ここに「別 session で走り親の marker を持たない → B/C を素通しする」と
書いていたのは誤り — Refs ippoan/alc-app-s3#135)。
⇒ hook は `session_id` しか見ないので、**親の marker はサブエージェントにも効くはず** — B/C は
サブエージェントの repo 書き込み・commit も deny し、`require-archive-decision-sent.sh` の pending も
サブエージェントのツールを塞ぐはず (実測は session_id の一致まで。サブエージェントへの deny そのものは未実測)。
`task-surveyor` / `child-auditor` / `simplify-reviewer` はいずれも read-only なので B/C に当たらず、
調査・裏取りはそのまま回る。親が抱えたものを background の `Agent` へ逃がす形は変わらない —
**親の turn が空くのでユーザーの指示に常に応答できる**。**deliberate と accidental を分けるのが hook の役目。**

⇒ deny されたときの行き先は 3 つ (deny の文言にも書いてある):

- **repo の変更 (PR になるもの)** → `spawn_task` でチップにする (worktree・branch・CI が付く)
- **repo 外の成果物 (計画・PR 本文・issue 本文・memory)** → そのまま書ける
- **調査・裏取り** → `Agent` を **`run_in_background: true`** で (親の turn を止めない)

### 限界 (承知の上で入れている)

- **Bash の `sed -i` / `cat > file` は取りこぼす** (`block-main-clone-writes.sh` と同じ)。
  ただし `block-parent-commits.sh` が commit/push を止めるので、成果物として repo の外へは出ない
- **permission プロンプトは hook で消せない。** ツール承認・`archive_session` の確認は (出る
  mode では) ユーザーに出る。「子からの割り込み」を 0 にはできない。逆に**プロンプトが出ることを
  担保にもしない** — `archive_session` は auto mode では聞かずに通ることがある (tool 定義)
- **敵対的な回避を防ぐ機能ではない** (marker は自己申告)。塞ぐ対象は
  「**うっかり inline で書き始める**」経路
- 既存の `block-main-clone-writes.sh` は **worktree を許可**するので 2026-09-05 の事故を
  止められなかった (親が自分で worktree を作った)。**目的が違うので消さないこと** —
  あちらは「main clone は誰も書かない」、`block-parent-repo-writes.sh` は「親は repo を書かない」
- **`claude-spawn -n` で起動しただけでは印が立たない** (2026-12-04 実測、Refs ippoan/claude-skills#227)。
  `-n` は `claude --remote-control=<名前>` になるが、その名前は transcript に `custom-title` 行を
  書かない (残るのは自動の `ai-title` だけ。`~/.claude/sessions/*.json` の `name` にも入らない)。
  `-n` の題が正しいかは `require-spawn-task-title.sh` が起票時に検査するが、印を立てるには
  **起動直後に子のタブで `/rename <同じ題>` を 1 回打つ** (§3)。`/rename` の印は**次のプロンプト送信**
  (`UserPromptSubmit`) で立つ — 同じ event の他の hook と並んで走るため、そのプロンプト自体には
  間に合わないことがある
- 子の判定に **cwd (worktree に居る = 子) は使っていない** (オーナー判断 2026-09-05)。
  ユーザーが自分で worktree に開いたセッションまで `AskUserQuestion` を失うため。
  **タイトルに `c` が入るのが子**なので陽性判定で足りる

### インストール (★ この repo は hook を**置くだけ**。symlink と登録は親かユーザーが打つ)

```bash
ln -sfn <claude-skills>/parent-role/hooks/session-role-log.sh         ~/.claude/hooks/session-role-log.sh
ln -sfn <claude-skills>/parent-role/hooks/block-parent-repo-writes.sh ~/.claude/hooks/block-parent-repo-writes.sh
ln -sfn <claude-skills>/parent-role/hooks/block-parent-commits.sh     ~/.claude/hooks/block-parent-commits.sh
ln -sfn <claude-skills>/parent-role/hooks/block-child-asks-user.sh    ~/.claude/hooks/block-child-asks-user.sh
ln -sfn <claude-skills>/parent-role/hooks/warn-archive-refused.sh     ~/.claude/hooks/warn-archive-refused.sh
ln -sfn <claude-skills>/parent-role/hooks/require-archive-decision-sent.sh ~/.claude/hooks/require-archive-decision-sent.sh
ln -sfn <claude-skills>/parent-role/hooks/require-spawn-task-title.sh     ~/.claude/hooks/require-spawn-task-title.sh
ln -sfn <claude-skills>/parent-role/hooks/require-child-self-archive.sh   ~/.claude/hooks/require-child-self-archive.sh
ln -sfn <claude-skills>/parent-role/hooks/block-child-renamed-push.sh ~/.claude/hooks/block-child-renamed-push.sh
ln -sfn <claude-skills>/parent-role/hooks/block-chained-git-add-commit-push.sh ~/.claude/hooks/block-chained-git-add-commit-push.sh
ln -sfn <claude-skills>/parent-role/hooks/warn-bg-sessions.sh         ~/.claude/hooks/warn-bg-sessions.sh
```

**★ `ls -la ~/.claude/hooks/` で 11 本が symlink (`->`) であることを確かめる。** 実ファイルのコピーに
なっていたら上の `ln -sfn` で symlink に戻す (2026-09-09、`warn-archive-refused.sh` が古いコピーのまま
残り、repo の最新 (#160 の文面) と食い違っていた — Refs ippoan/claude-skills#163)。

`~/.claude/settings.json` の `PreToolUse` 配列に足す (既に `PreToolUse` があれば配列へ追記):

```json
"PreToolUse": [
  { "matcher": "mcp__ccd_session_mgmt__set_session_title",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/session-role-log.sh", "timeout": 10 }] },
  { "matcher": "Edit|Write|NotebookEdit",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/block-parent-repo-writes.sh", "timeout": 10,
                "statusMessage": "親セッションの repo 書き込みか確認中" }] },
  { "matcher": "Bash",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/block-parent-commits.sh", "timeout": 10,
                "statusMessage": "親セッションの commit/push か確認中" }] },
  { "matcher": "Bash",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/block-child-renamed-push.sh", "timeout": 10,
                "statusMessage": "子セッションの別名 push か確認中" }] },
  { "matcher": "Bash",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/block-chained-git-add-commit-push.sh", "timeout": 10,
                "statusMessage": "git add -A / commit+push の連結か確認中" }] },
  { "matcher": "AskUserQuestion",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/block-child-asks-user.sh", "timeout": 10 }] },
  { "matcher": "mcp__ccd_session__spawn_task|Bash",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/require-spawn-task-title.sh", "timeout": 10,
                "statusMessage": "spawn_task / claude-spawn のタイトルを命名規約で検査中" }] },
  { "matcher": "*",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/require-archive-decision-sent.sh", "timeout": 10 },
              { "type": "command", "command": "bash ~/.claude/hooks/require-child-self-archive.sh", "timeout": 10 }] }
]
```

`require-archive-decision-sent.sh` は**全ツール** (`"*"`) に掛ける — `Bash` / `Edit` / `Agent` / `mcp__*` の
どれかを matcher から漏らすと、そこから [決定] を送らずに先へ進めてしまう。pending が無ければ
jq 1 回で素通しなので、全ツールに掛けても重くない (`statusMessage` は付けない — 毎回表示されるため)。
`require-child-self-archive.sh` も同じ理由で `"*"` に掛ける (child marker が無ければ jq 1 回で素通し)。

`require-child-self-archive.sh` は**同じファイルを `UserPromptSubmit` と `Stop` にも**登録する
(pending を立てるのは `UserPromptSubmit`、文章だけで辞退してターンを終える経路を塞ぐのは `Stop`。
どちらかが欠けると栓にならない)。
`UserPromptSubmit` には `session-role-log.sh` も並べる (tmux の `/rename` が書いた `custom-title` 行から
親/子の印を立て直す — Refs ippoan/claude-skills#227。PreToolUse の `set_session_title` 登録と両方要る):

```json
"UserPromptSubmit": [
  { "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/session-role-log.sh", "timeout": 10 },
              { "type": "command", "command": "bash ~/.claude/hooks/require-child-self-archive.sh", "timeout": 10 }] }
],
"Stop": [
  { "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/require-child-self-archive.sh", "timeout": 10 }] }
]
```

`warn-archive-refused.sh` だけは応答を見るので **`PostToolUseFailure`** に登録する
(`PostToolUse` は**成功時のみ**発火し、archive の拒否は MCP ツールの失敗として返るため
`PostToolUse` 登録では永久に鳴らない — 2026-09-09 の拒否 6 回で 0 回。Refs ippoan/claude-skills#163。
成功時の `PostToolUse` 登録が残っていても害は無い — 成功応答は拒否文言を含まず素通し):

```json
"PostToolUseFailure": [
  { "matcher": "mcp__ccd_session_mgmt__archive_session",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/warn-archive-refused.sh", "timeout": 10,
                "statusMessage": "archive の拒否を確認中" },
              { "type": "command", "command": "bash ~/.claude/hooks/warn-bg-sessions.sh", "timeout": 10 }] }
]
```

`warn-bg-sessions.sh` は `PostToolUse` の `list_sessions` にも登録する (上の `archive_session` の
`PostToolUseFailure` は 2 本目として並べる。`claude --bg` の子は両方の tool に出ないため):

```json
"PostToolUse": [
  { "matcher": "mcp__ccd_session_mgmt__list_sessions",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/warn-bg-sessions.sh", "timeout": 10 }] }
]
```

**★ hook は設置したセッションでは効かない** — settings watcher は session 開始時の設定しか見ない
(2026-09-09 実測: 設置直後の同じセッションで archive 拒否が 2 回起きたが、証跡ファイルは
作られず発火しなかった)。**設置後は新しいセッションで確かめる。**

受け入れテスト: `bash <claude-skills>/parent-role/hooks/test-parent-role-hooks.sh`
(`HOME` を一時ディレクトリへ差し替えて回すので、実物の `~/.claude/state/` は汚さない)。

## なぜ報告するか

- 親は [完了] の「触ったファイル一覧」からマージ順と rebase 指示を組み立てる。
  無いと並行タスク同士の衝突がマージ時まで見えない。
- 設計判断を子が単独で下すと、並行して走る隣のタスクと矛盾しやすい。親は全タスクの
  prompt を書いた張本人なので、[質問] への回答が一番速くて整合する。
