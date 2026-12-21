---
name: parent-fanout
description: >
  親 (監督役) が抱え込みがちな**調査**と**子 PR の裏取り (review)** を、
  Agent tool の read-only サブエージェント (`task-surveyor` / `child-auditor`) へ
  並列に逃がし、親は決定だけを握るループの回し方。並列で子を起動したのに
  「調査も review も親 1 本」で詰まる状態を解消する。[[task-split]] の分割・起票と対で、
  こちらは**その前後 (調査フェーズと裏取りフェーズ)** を担当する。
  トリガー:「調査が親のボトルネック」「review が追いつかない」「並列で子を立てたのに親が詰まる」
  「調査を agent に投げたい」「PR の裏取りを並列で」「parent-fanout」「fan-out」
  「子の [完了] をまとめて捌きたい」等。
---

# parent-fanout — 調査と裏取りを親から剥がす

## 0. 何を逃がし、何を残すか

子を N 本並列に起動しても親は 1 本のままなので、事実を集める仕事と、親が打つと拒否されやすい操作を
専用 agent に逃がす。

| フェーズ | agent | なぜ逃がすか |
|---|---|---|
| **調査** (分割の前) | `task-surveyor` | N 個の範囲を親が順番に読むと詰まり、context も食う |
| **裏取り** (子の [完了] 後) | `child-auditor` | 子が同時に終わると N 件が直列で待つ |
| **archive** (マージ後) | `session-archiver` | 弾かれたときに子が止まるのを待つ役が要る |
| **掃除** (archive 後) | `worktree-janitor` | 子が拒否された `git worktree remove` / `git branch -D` を親が打つと「拒否された操作の代行」になる |
| **台帳への追記** | `ledger-keeper` | 親の直接追記は auto mode の分類器に拒否されることがある |

**決定 (分割・マージ順・go・PR 作成・archive してよいかの判定) は親に残す。**

候補が 1 つだけ、または数回の読み取りで済む調査なら、agent を立てずに親が読めばよい。

## 1. 調査フェーズ — `task-surveyor` を並列に撒く

タスク候補が N 個あるなら、**1 メッセージで N 本の Agent を同時に起動する**。各 prompt に入れるもの:

1. **担当範囲を 1 つに絞る** — 「この repo 全体」ではなく「この機能のこの経路」
2. 対象の**絶対パス** (探索の起点)
3. repo と、既知の制約・gate
4. 「決めずに `## 親の判断が要る点` に選択肢で返せ」の 1 行

返ってくる座標がそのまま spawn_task prompt の材料になる ([[task-split]] §3.5)。

調査を子セッション (spawn_task) にしない。[[task-split]] の「調査・設計は切り出さない」は判断を委ねるなという意味で、
判断しない read-only の surveyor とは衝突しない。

## 2. 分割・起票は親がやる

surveyor の `## 親の判断が要る点` を読んで決め、`## 座標` と `## 罠` を prompt に畳み込む。**出力をそのまま子に
丸投げしない** — 判断が空欄のまま渡ると、子が別解に流れる。

起票の前に、座標を畳み込んだ**後**の分割案の全文を `simplify-reviewer` に通す ([[simplify-review]]。未通過のあいだ
hook が spawn_task を deny する)。

## 3. 裏取りフェーズ — `child-auditor` を並列に撒く

子から [完了] が届いたら、その子ぶんの `child-auditor` を 1 本起動する (複数同時なら 1 メッセージで)。渡すもの
(欠けると `要確認` が返る):

- repo (`<owner>/<name>`) と worktree の絶対パス
- **基点 SHA** と **branch 名**
- 子の [完了] 申告 — **原文のまま**
- 受け入れ条件、触ってはいけないファイル (所有権)

auditor は `go` / `rebase-first` / `no-go` / `要確認` を推奨で返す。親はそれを読んで決める。

## 3.4 archive — `session-archiver` はまず打ち、拒否されたときだけ待つ

**畳む前に子へ何も送らない** ([PR] 通知・「畳んでよい」・背景タスクの停止依頼も)。子はメッセージを受けるたびに
ターンを始め、「live work」で弾かれる。送らなければ子は止まっていて 1 回で通る。

基準 3 点 ([[task-split]] §6) を親が判定したら、`session-archiver` を `Agent` の `run_in_background: true` で
起動する。渡すもの (欠けると `要確認`):

- 子の sessionId
- 対応する PR (`owner/repo#N`) と、MERGED を確かめたこと
- 掃除の状態 (済み / archive 後に `worktree-janitor` で片付ける)
- 未消化の申し送りが無いこと

agent は待たずに 1 回打ち、拒否されたときだけ子が止まるのを待って再試行する (実質 2 回まで・上限 15 分)。
2 回とも弾かれたら拒否文言を返すので、[[task-split]] §6「アプリが親の `archive_session` を拒否したとき」の
手順 2 以降へ進む。成功したら §3.5 へ。

- agent の拒否も親の回数に数えられる (hook から見ると同じ session_id)。2 回目で pending が立つと agent 内の
  `Bash` も deny され、`中断(pending)` で返る。**親が先に自分で打つと回数が進む**ので、最初から agent に任せる
- pending 中も `Agent` の起動は通る。[[task-split]] §6 手順 3 の [決定] の本文は、agent に `archive_session` を
  もう一度打たせて取る

## 3.5 掃除フェーズ — `worktree-janitor` を background で呼ぶ

子が自分の worktree と local branch を消せずに残ったとき (分類器の拒否など) に、`Agent` の
`run_in_background: true` で起動する。渡すもの (欠けると `要確認`):

- repo の絶対パス / 片付ける worktree の絶対パス (worktree が既に消えて branch だけなら `worktree 無し`) /
  消す local branch 名
- 対応する PR (`owner/repo#N`)。PR の無い worktree (旧親・repo を変えずに終わった子) は `PR 無し` — agent が
  origin/main の祖先かで代わりに確かめる
- **その子が archive 済みであることを `list_sessions` で確かめた結果**

agent は安全確認をすべて満たしたときだけ `git worktree remove` (`--force` なし) → `git branch -D` (PR MERGED) または
`-d` (PR 無し) → `git worktree prune` を実行する。remote branch・main clone・他セッションの worktree には触らない。

## 3.6 台帳への追記 — `ledger-keeper` を background で呼ぶ

台帳は `/home/claude/claude260730/handoff/<案件>/ledger-children.md` (git repo の外のローカルメモ)。直接追記が拒否されても、
`sed -i` やリトライで押し切らない。渡すもの (欠けると `要確認`):

- 台帳の絶対パス
- 世代の表示 (例: `10 世代目`)
- 追記する行 (1〜10 行。**親が事実だけを書いたもの**)

agent は追記のみ行い、既存行は変えない。本番の識別子 (端末 ID・資格情報・内部ホスト名) を含む行は書かない。

## 4. ループの回し方 — `sleep` で待たない

```
子の [完了] / harness の終了通知 で親が起きる
        ↓
child-auditor を並列起動 (終わった子のぶんだけ)
        ↓
判定を読む → go の子から順に 親が PR 作成
        ↓
マージ確認 → 後発の子へ rebase 指示 (send_message)
        ↓
session-archiver → worktree-janitor
        ↓
残件があれば task-surveyor へ戻る
```

| 待つ対象 | 起こしてもらう手段 |
|---|---|
| 子の進捗 | 子の `send_message` ([[report-to-parent]]) と harness の終了通知 |
| CI の結果 | [[gh-actions-live]] の bridge (push で届く) |
| issue の動き | `subscribe_issue_activity` (MCP) |
| 子が止まること (archive の前) | push で知る手段が無い → `session-archiver` を background で置く (§3.4) |

子の報告が来ないことは「まだ動いている」の証拠にならない。状態を口にする前に `list_sessions` を見る。

## 5. 並列度の決め方

- **調査**: タスク候補の数だけ。範囲が重なるなら先に親が線を引く
- **裏取り**: 終わった子の数だけ。待っている子のぶんを先回りで起動しない (branch が動いている最中の compare は無意味)

## 6. 罠

- **agent 定義は `~/.claude/agents/` に置いた直後は `not found` になる。** 数分〜1 ターン後に同じセッションに現れる。
  定義は正しいので、1 回で「使えない」と結論しない
- **MCP connector はサブエージェントには届くが、spawn_task の子には引き継がれない**
- **`tools:` に明示列挙した名前のうち、その環境で解決できないものは黙って落ちる。** `ToolSearch` が落ちると deferred な
  MCP tool を load できないので、意味検索を要求する agent は `tools:` に `mcp__<server>__<tool>` を名指しで足す
- **connector の `status: pending` は接続中であって失敗ではない。** ターンをまたいで引き直すと deferred tool 一覧へ
  降りてくる。`reconnect_session_connector` は connector には効かない
- **surveyor の「該当なし」を「無い」と読まない** ([[search-zero-hits-is-not-proof]])
- **auditor の `go` は CI green の保証ではない。** compare の実測と申告の一致までしか見ていない
- **auditor に「ついでに直して」と言わない。** 自分の変更を自分で承認することになる
- **`CLAUDE_CODE_SUBAGENT_MODEL` が設定されていると、agent 定義の `model:` は無視される。** 違うモデルで回っていると
  思ったらここを見る

## インストール

```bash
for a in task-surveyor child-auditor session-archiver worktree-janitor ledger-keeper wrangler-editor; do
  ln -sfn <claude-skills>/.claude/agents/$a.md ~/.claude/agents/$a.md
done
```

## 関連

- `subagent-orchestration` (`.claude/skills/`) — 1 セッション内で実装を回すループ (planner→plan-reviewer→coder→
  code-reviewer) と、thrash 対策・短ターン設計・wave 並列の正本。並列度の考え方はあちらに従う
- [[task-split]] — 分割・起票・交通整理の正本
- [[report-to-parent]] — 子側の通信プロトコル
- [[next-session]] — 親の交代
