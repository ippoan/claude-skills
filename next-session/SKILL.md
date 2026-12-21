---
name: next-session
description: >
  今のセッションを畳んで続きを次のセッションへ引き継ぐ。**local Claude Code では
  引き継ぎメモではなく task チップとして次を起動し、起動確認まで見届けてから
  畳む**のが既定。CCoW (Claude Code on the Web) ではコンテナが ephemeral で
  次セッションは main の fresh clone から始まるため、引き継ぎ用 GitHub issue への
  投稿を唯一の正本とし、permalink をユーザーに提示する (handoff.md は作らない)。
  task も issue も使えない環境では handoff.md / memory に残す。plan ファイルが
  あれば進捗も更新する。監督役 (親) の交代手順もここ。resume-session と対。
  トリガー:「引き継ぎ作成」「next-session」「セッション終わり」「申し送り」
  「handoff 保存」「次のセッションへ」「続きは次」「セッションを畳む」
  「ここまでにする」「親を引き継ぐ」等。
---

# 次セッションへの引き継ぎ

**引き継ぎは「メモを置いて消える」のではなく、次の担い手を起動してから消える。**

## 0. 環境を見る — 引き継ぎの形は環境で決まる

| 環境 | 判定 | 引き継ぎの形 |
|---|---|---|
| **local Claude Code** | `mcp__ccd_session__spawn_task` が使える | **task チップで次を起動** (既定) → §1 |
| **CCoW (リモート)** | spawn_task 無し。コンテナ ephemeral | **引き継ぎ用 GitHub issue が唯一の正本** → §2 |
| **その他** (claude.ai / 非対話) | 同上 | handoff.md / memory → §3 |

**共通の第 0 手**: `plan/implementation-plan.md` 等の plan ファイルがあれば進捗を更新する
(完了タスクに `[x]`、Phase 見出しに ✅ (完了) / 🔧 (進行中))。次に `git status` で未コミットの変更・push 済み
ブランチを把握する。

---

## 1. task 引き継ぎ (local Claude Code) — 既定

### 1-1. 残件を洗い出してチップ化する

- 残件が複数あるなら分割して複数チップにする。分割の作法・prompt の書き方・worktree と共有資源の扱いは
  [[task-split]] に従う
- prompt は**完全に自己完結**させる。決定事項・座標 (file:line)・受け入れ条件・罠を全部書く
- **`cwd` を必ず渡す** (hook が未指定を拒否する)
- 引き継ぎ先が親を持たない場合は「報告はユーザーへ直接。親セッションは畳まれている」と明記する。
  自分が畳まず監督を続けるなら [[report-to-parent]] の宛先として自分を書く
- 監督役 (親) を引き継ぐ場合は、下の「監督役の交代」に従う

### 1-2. 起動を確認する

チップはユーザーがクリックして初めて起動する。起票しただけで畳むと仕事が消えるので、次のどれかが取れるまで待つ:

- 「タスクを開始した」旨の system-reminder が届く
- `list_sessions` に該当タイトルの `isRunning: true` が出る
- 子から `[開始]` が届く

ユーザーがすぐ起動しないなら、畳まずに待つか、「起票だけしておくので好きなときに起動してください」と伝えて畳むかを
ユーザーに確認する。起動後は、prompt に書ききれなかった補足を `send_message` で送ってよい。

### 1-3. 自分を畳む — ただし子を先に片付ける

archive は親の責務なので、未 archive の子を残して親が消えると誰も畳めなくなる。

1. `list_sessions` でこの案件の子を洗い出す
2. 完了している子は archive する (基準は [[task-split]] §6)
3. まだ走っている子は、引き継ぎ prompt の「子セッション台帳」に載せて後継へ渡す
4. 最後の応答で、起票したチップの一覧 (title と何をするか)・いま分かっている状態・次に人が判断する点・
   畳んだ子と引き渡した子の一覧をユーザーに残す
5. `mcp__ccd_session_mgmt__archive_session { session_id: "self" }` を**呼ぶ** (書くだけでは畳まれない)。
   **監督役を交代した旧親は呼ばない** — 新親が畳む (下)

### 監督役の交代 — 起動通知 → 新親が畳む

旧親が先に消えてはいけない。順序:

1. 旧親が後継チップを起票する。prompt に下の「引き継ぎ prompt に入れるもの」と、後継の義務 (手順 2〜4) を書く
2. **後継は起動したら、まず名前を入れ替える。この順で** (逆だと `#p<issue> ` で始まるセッションが一瞬 2 件になり、
   子の報告が旧親へ流れる):
   1. **旧親**を `set_session_title` で `[旧] #p<issue> <短い題>` へ改名
   2. **自分**を `set_session_title { session_id: "self" }` で `#p<issue> <短い題>` へ改名

   旧親の改名が拒否されたら、次の起動通知に「`[旧] ` を自分で前置してください」と書き添える
3. **後継は旧親へ `send_message` で「[引き継ぎ完了] 起動通知」を送る**。中身:
   - 監督を引き受けた
   - 再開した場合は、子からの報告を後継へ転送し、自分では返信しない
   - 背景タスク (Monitor / `run_in_background` のコマンド / `tail -f`) を全部止めて、止まったら `[停止完了]` と
     1 通だけ返す
   - 畳むのは新親なので、自分では `archive_session { session_id: "self" }` を呼ばない
4. **新親は `[停止完了]` を受けてから、`session-archiver` を background で起動して旧親を畳む**。
   返らないまま旧親が沈黙したら、`list_sessions` の `isRunning: false` を確認して打ってよい。拒否されたときの
   扱いは子と同じ ([[task-split]] §6)
5. 台帳の追記は `ledger-keeper` を background で呼ぶ

畳む主体を新親に寄せるのは、旧親の self-archive が背景タスクの残りなどで失敗し、`[旧]` が残り続けるため。

走行中の子への「親交代」通知は要らない。`#p<issue>` は世代をまたいで不変で、子の判別条件はそのまま新しい親を指す。

### 引き継ぎ prompt に入れるもの (監督役の交代)

- **宛先の判別条件** — sessionId ではなくタイトルで書く (文面は [[task-split]] §1)
- **最初に読む skill のチェック表**。並べて「読め」と書くだけでは落ち、「必要になったら読む」は戻る引き金が無いので
  不読と同じになる。1 行 1 項目にし、全部読んでから最初の作業に入らせ、読了はその文書にしか無い 1 行の引用で示させる:

  ```
  | # | 読むもの | 何のために | 引用 (その文書にしか無い 1 行) |
  |---|---|---|---|
  | 1 | この prompt を最後まで | | |
  | 2 | /task-split | 親の作法の正本 (PR は親が作る / archive は親が打つ / 命名規約) | |
  | 3 | /parent-fanout | 調査と裏取りを read-only subagent へ逃がす | |
  | 4 | /report-to-parent | 子側の通信プロトコル | |
  | 5 | /next-session | さらに次の交代のため | |
  | … | (案件固有の skill。CI を待つなら /gh-actions-live) | | |
  ```

- **「Agent tool を使ってよい」と明記する。** 既定の運用指示が agent の自発的な起動を控えさせる環境では、黙っていると
  後継は fan-out を選択肢から外し、裏取りが全部直列になる
- worktree で始まる後継には、`git diff --stat origin/main -- .claude/skills/` を 1 回打たせる (worktree の skill が
  古いことがある)
- **子セッション台帳** — 走行中・完了済みを問わず、この案件の子を全部。旧親が畳む前に `list_sessions` で洗い出す:

  | 子 | 状態 | 親がやること |
  |---|---|---|
  | `[S] #p874-c12 …` | push 済み・PR 未作成 | PR を作る → マージ確認 → archive |
  | `[O] #p874-c13 …` | 走行中 | [質問] に答える → 完了後 PR → archive |
  | `[S] #p874-c11 …` | マージ済み・**未 archive** | archive だけ (一番忘れられやすい) |

---

## 2. CCoW (リモート) — issue のみ

次セッションは main の fresh clone から始まり、feature ブランチの handoff.md は見えないので作らない。
引き継ぎ用 issue に投稿する:

- **引き継ぎ先 issue を決める** (1 本に集約して乱立を防ぐ):
  - `$ARGUMENTS` に issue 番号 / URL があればそれを使う
  - 無ければ `handoff` ラベルの open issue を探して再利用する
  - それも無ければ新規作成する (title: `🔁 Session handoff`, label: `handoff`)
- **GitHub MCP の issue コメント tool** (例: `mcp__github__add_issue_comment`。環境により server prefix が異なる) で
  下記 3 セクションを投稿する。先頭に「日付・どのブランチからの引き継ぎか」を 1 行入れる
- push 済みブランチ名、関連 PR / commit のリンクを本文に含める
- **`Refs #N` を使う** (`Closes` / `Fixes` / `Resolves #N` は禁止 — auto-close 防止)
- 投稿した **issue コメントの permalink** をユーザーに提示し、次セッションでは
  `/resume-session <permalink>` にそのまま渡せる旨を添える

---

## 3. メモ引き継ぎ (task も issue も使えない環境)

置き場所は「次に読む人が必ず通る場所」を選ぶ:

- repo がある → `.claude/handoff.md` に書き、ローカル経路で add → commit → `git push -u origin <branch>` を
  1 つずつ打つ (`create_or_update_file` / `push_files` は使わない)。path をユーザーに提示する
- 進行中の調査 → **memory** の該当ファイル (project 型) を更新
- issue / PR がある作業 → そこへコメント (数値と実測は本文に、URL は memory に)
- どれも無い → ユーザーに「どこに残すか」を聞く

内容は task の prompt と同じ基準。「続きをやる人が最初に打つコマンド」を 1 つ書いておく。

---

## 引き継ぎ本文 (3 セクション、全環境共通)

```markdown
## 未コミットの変更
- (あれば git status の結果)

## 次にやること
- 最優先タスク
- その次のタスク

## 注意点
- 次のセッションで知っておくべき制約や決定事項のみ
```

## ルール

- **秘密の値 (token / API key / password) を本文に書かない** — 名前だけ書き、値は
  `secret-inject` 経由。会話・log・issue に値が出た時点で compromised
- **内部アドレス (社内 DNS / tailscale 等) を commit / PR 本文 / docs に書かない。** 測定に使うのは可
- 過去にやったことの要約は書かない (plan ファイル / git にある)
- `$ARGUMENTS` が issue 指定でなく自由文なら、それを「次にやること」の先頭に含める
- 引き継ぎ先が読めない場所 (このセッションの scratchpad、揮発する tmp) に成果物を置いたまま畳まない
