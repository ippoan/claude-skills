# parent-role/hooks — 親子プロトコルの機械的な栓 (hook 11 本)

**skill ではない** (`SKILL.md` は無い)。hook の置き場と、その**仕様・導入手順の正本**。
[`task-split` §4.5](../task-split/SKILL.md) (親) と [`report-to-parent`](../report-to-parent/SKILL.md) (子) には、
実行時に要る要点だけを書いてある。

親は repo を書かず、子はユーザーに聞かない。この 2 つと archive の中継は、規範を読んでいても
モデルの判断で外れるため、口そのものを塞ぐ。

## hook 11 本

| hook | event / matcher | 何をするか | 素通しする条件 |
|---|---|---|---|
| `session-role-log.sh` | PreToolUse `mcp__ccd_session_mgmt__set_session_title` / UserPromptSubmit | title から役を判定して marker を立てる。`set_session_title` は `session_id == "self"` のときだけ。UserPromptSubmit では transcript の最後の `custom-title` 行 (tmux の `/rename` が書く) を読む。**塞がない** | 常に |
| `block-parent-repo-writes.sh` | PreToolUse `Edit` / `Write` / `NotebookEdit` | parent marker 有 + 書き先の上流に `.git` (worktree・main clone のどちらでも) → **deny** | parent marker 無し |
| `block-parent-commits.sh` | PreToolUse `Bash` | parent marker 有 + `git commit` / `push` / `apply` / `am` / `cherry-pick` → **deny**。`gh pr create` / `gh issue create` / `gh issue comment` / `git branch -D` / `git worktree add`・`remove`・`list` / 読み取り系は許可 | parent marker 無し |
| `block-child-asks-user.sh` | PreToolUse `AskUserQuestion` | child marker 有 → **deny** (親への `[質問]` に寄せる) | child marker 無し |
| `warn-archive-refused.sh` | PostToolUseFailure `mcp__ccd_session_mgmt__archive_session` | 応答に「was not archived」があれば次の一手を出す (exit 2 の文面だけ。**塞がない**)。詳細は下 | 拒否文言でない |
| `require-archive-decision-sent.sh` | PreToolUse `*` | `pending-<session_id>` がある間、その子への `[決定] ユーザー指示で self-archive` の `send_message` と、`list_sessions` / `archive_session` / `ToolSearch` / `Agent` / `get_session` / `set_pinned` 以外を **deny**。正しい送信で pending を消す。`[決定]` は同じ子へ 2 通まで。解除はその送信か、ユーザー本人の `rm` だけ | pending 無し / session_id が取れない |
| `require-spawn-task-title.sh` | PreToolUse `mcp__ccd_session__spawn_task` / `Bash` (`claude-spawn` の起動) | title が task-split §1 の 3 形 (子・別案件の新しい親・後継の親) に当たらなければ **deny**。詳細は下 | 下 |
| `require-child-self-archive.sh` | UserPromptSubmit / PreToolUse `*` / Stop | 子が例外 (b)(c) を受けたら、`archive_session self` を呼ぶまで他のツールとターンの終了を塞ぐ。詳細は下 | child marker 無し / jq 無し / session_id が取れない |
| `block-child-renamed-push.sh` | PreToolUse `Bash` | child marker 有 + `git push` の refspec `<src>:<dst>` で branch 名が違う → **deny** (`worktree-janitor` が同一 branch と判定できなくなるため)。`-u origin <name>` / `<name>:<name>` / `--delete` / tag は通す | child marker 無し / jq 無し / payload が壊れている |
| `block-chained-git-add-commit-push.sh` | PreToolUse `Bash` | **全セッションに効く**。`git add` の `-A` / `--all` / `.`、または 1 コマンド内の `git commit` + `git push` → **deny** (つなぐと auto mode の分類器に [Modify Shared Resources] で止められるため)。引用符・変数展開は解釈しないので、commit メッセージ中の `git push` でも止まりうる | jq 無し / payload が壊れている / command が空 |
| `warn-bg-sessions.sh` | PostToolUse `list_sessions` / PostToolUseFailure `archive_session` (いずれも `mcp__ccd_session_mgmt__`) | `claude agents --json` の `kind == "background"` を additionalContext に出す (`claude --bg` の子は上の 2 tool に出ないため)。**塞がない** | bg が 0 件 / `claude`・jq 無し / JSON 不正 / 5 秒で返らない |

`test-parent-role-hooks.sh` は受け入れテスト (下)。

### `warn-archive-refused.sh` の詳細

- **検出は文言を問わない** (「was not archived」を含むかだけ)。回数は
  `~/.claude/state/archive-refused/<session_id>-<対象>` で数え、1 回目は「再試行 1 回まで」、2 回目以降は
  `[決定] ユーザー指示で self-archive` の本文を完成形で出す (親が埋めるのは PR 番号だけ)
- **次の一手だけは文言で 3 分岐** (`pinned or in use` / `still has live work` / それ以外 — task-split §6 の表)
- 中継が正解の回で、2 回目以降・`user-quotes.txt` に原文があり・その子への送信が 2 通未満なら
  `~/.claude/state/archive-refused/pending-<session_id>` に子の session_id を書く
- **`report-to-parent/SKILL.md` の例外 (b) を実行時に抜き出す** — 行頭 `- (b)` から「断られない中継」を含む行まで。
  この 2 つの目印を消さないこと

### `require-spawn-task-title.sh` の詳細

- parent marker があれば、title の issue 番号と親自身の `#p<M>` の一致も見る (別案件の新しい親の形だけは飛ばす)
- `Bash` では `claude-spawn` の起動だけを見る (起動しない旗 `-l -k -q -s -w -W -r -R -f -g -u -h` は素通し)。
  `-n` が無い・3 形に当たらない → parent marker が無くても **deny**
- `-n` が子の形なのに、親自身が `#p<N> ` を名乗っていない → **deny** (子が親を見つけられず報告を送れない)
- 素通し: `spawn_task` は parent marker 無し / payload が壊れている / jq 無し / session_id か title が空。`Bash` は python3 無し
- 同じ起動を `simplify-review/hooks/require-simplify-review.sh` も検査する

### `require-child-self-archive.sh` の詳細

- 立つ条件: (b) cross-session-message に `[決定] ユーザー指示で self-archive` と「原文」を含む / (c) cross-session でない
  prompt が「畳んで」「archive して」等**だけ** → `~/.claude/state/child-self-archive/pending-<session_id>`
- pending 中は `ToolSearch` と `archive_session` (`self` か自分の id) 以外を deny (辞退の `send_message` も)
- archive を試した後は、本文に「was not archived」を含む `send_message` だけ通して pending を消す
- Stop は、試さずに終えようとしたら差し戻す (3 回まで)
- 解除は archive の試行と拒否文言の報告、またはユーザー本人の `rm` だけ

## marker — title が唯一の判定材料

`~/.claude/sessions/*.json` に title も「spawn_task で起動された」印も無い。hook が title を知れるのは
`set_session_title` の瞬間と、`/rename` が transcript に書く `custom-title` 行だけなので、親も子も手順 0 で名乗る。

| title (命名規約は task-split §1) | marker |
|---|---|
| `^#p[0-9]+ ` (直後がスペース) | `~/.claude/state/parent-role/<session_id>` を作り、child marker を消す |
| `#p[0-9]+-c` を含む | `~/.claude/state/child-role/<session_id>` を作り、parent marker を消す |
| `^\[旧\] #p` | 両方消す |

- アプリがチップに付けたタイトルは hook を通らない
- `claude-spawn -n` の名前は transcript に `custom-title` 行を書かないので、`/rename` が要る。その印は
  **次のプロンプト送信**で立つ (そのプロンプト自体には間に合わないことがある)
- 名乗らなかったセッションは素通し (誤爆より取りこぼしを選ぶ)
- 子の判定に cwd (worktree に居るか) は使わない。ユーザーが自分で worktree に開いたセッションまで
  `AskUserQuestion` を失うため

## escape hatch (終わったら消す)

| 状況 | 作るファイル |
|---|---|
| 親がどうしても repo を直接書く / commit する | `~/.claude/state/parent-role/<session_id>.override` |
| 親が居ない単独セッションでユーザーに聞きたい | `~/.claude/state/child-may-ask/<session_id>` |

## 限界 (承知の上で入れている)

- **Bash の `sed -i` / `cat > file` は取りこぼす。** ただし `block-parent-commits.sh` が commit / push を止める
- **サブエージェントの tool 呼び出しは親と同じ `session_id` で hook に届く。** 親の marker と pending は
  サブエージェントにも効くはず (session_id の一致までは実測。deny そのものは未実測)
- **permission プロンプトは hook で消せない。** 逆にプロンプトが出ることを担保にもしない —
  `archive_session` は auto mode では聞かずに通ることがある
- 敵対的な回避を防ぐ機能ではない (marker は自己申告)。塞ぐのは「うっかり inline で書き始める」経路
- `block-main-clone-writes.sh` とは目的が違うので両方置く。あちらは「main clone は誰も書かない」で worktree は許可する

## インストール

この repo は hook を置くだけ。symlink と登録は親かユーザーが打つ。

```bash
for h in session-role-log block-parent-repo-writes block-parent-commits block-child-asks-user \
         warn-archive-refused require-archive-decision-sent require-spawn-task-title \
         require-child-self-archive block-child-renamed-push block-chained-git-add-commit-push \
         warn-bg-sessions; do
  ln -sfn <claude-skills>/parent-role/hooks/$h.sh ~/.claude/hooks/$h.sh
done
ls -la ~/.claude/hooks/   # 11 本とも symlink (->) であること。実ファイルのコピーは古いまま残る
```

`~/.claude/settings.json` の `hooks` に足す (同じ event の配列が既にあれば追記):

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
],
"UserPromptSubmit": [
  { "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/session-role-log.sh", "timeout": 10 },
              { "type": "command", "command": "bash ~/.claude/hooks/require-child-self-archive.sh", "timeout": 10 }] }
],
"Stop": [
  { "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/require-child-self-archive.sh", "timeout": 10 }] }
],
"PostToolUseFailure": [
  { "matcher": "mcp__ccd_session_mgmt__archive_session",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/warn-archive-refused.sh", "timeout": 10,
                "statusMessage": "archive の拒否を確認中" },
              { "type": "command", "command": "bash ~/.claude/hooks/warn-bg-sessions.sh", "timeout": 10 }] }
],
"PostToolUse": [
  { "matcher": "mcp__ccd_session_mgmt__list_sessions",
    "hooks": [{ "type": "command", "command": "bash ~/.claude/hooks/warn-bg-sessions.sh", "timeout": 10 }] }
]
```

- `"*"` の 2 本は matcher を絞らない。漏れたツールから先へ進めてしまう (該当しなければ jq 1 回で素通し)
- `require-child-self-archive.sh` は 3 event すべてに要る (pending を立てるのは UserPromptSubmit、
  文章だけで辞退して終える経路を塞ぐのは Stop)
- archive の拒否は**ツール失敗**なので `PostToolUseFailure` に置く。`PostToolUse` は成功時しか発火しない
- **設置したセッションでは効かない** (設定は session 開始時に読まれる)。新しいセッションで確かめる

## テスト

```bash
bash parent-role/hooks/test-parent-role-hooks.sh
```

`HOME` を一時ディレクトリへ差し替えて回すので、実物の `~/.claude/state/` は汚さない。
CI でも毎 PR 回る (`.github/workflows/test.yml` の `test_script`)。

上流の未修正 issue: anthropics/claude-code#93259 #93269 (拒否文言が潰れている) / #93270 (agent run の leak)
