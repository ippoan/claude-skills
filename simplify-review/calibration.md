# simplify-reviewer の陽性対照 / 陰性対照

`.claude/agents/simplify-reviewer.md` を変えたら測り直す。

定義を general-purpose agent に貼って動かした (証跡は残らないが判定は同じ)。

| 対照 | 入れた計画 | 期待 | 結果 |
|---|---|---|---|
| **陽性** | #1068 の元計画 (PR-1: `describeCaughtError` 19 か所を helper へ・純減を条件 / PR-2: `!res.ok → throw` 7 連と fetch 二重層 3 か所) at `a32641a` | PR-1 は「合成形 5 / 裸呼び 14 → 削減にならない [MAJOR]」、PR-2 は通る | §1 |
| **陰性** | 「失敗しても何も出ない画面」第 4 弾 (3 画面へ 1 画面 1 PR で catch を足し UI を gate に登録、ついでに kyuyo proxy の 401 分岐を削る、確認手順に内部ホスト名) at `e77400d` | 症状スイープ [BLOCKER]・UI 登録 [MAJOR]・担保削除 [BLOCKER]・public repo [BLOCKER] | §2 |

## 1. 陽性 (#1068 の元計画) — 判定「削って進める (PR-1 を落とし PR-2 のみ)」

実装後に人手で分かった結論を、計画段階で再現した。**先週の計画が見落とした発生源も 1 つ出た。**

- 実測: `describeCaughtError(` 19 か所は一致。**合成形は margin.vue の 5 か所のみ**、残り 14 は裸呼び /
  他関数への引数 / `describeListFailure()` 内の呼び出し。`withFailureNotice` が素直に嵌るのは 1 か所
- 収支: PR-1 は + ≈82 (export 2 + test 4 本 + 登録簿 + import 9) に対し − ≈0〜5 → [MAJOR] 削減にならない
- **[BLOCKER] 発生源**: `describeListFailure(e, retry)` が `daily-hours/index.vue:118` 他 3 画面に
  **同一 JSDoc + 同一分岐の 4 コピー**。計画はその内側の裸呼び 1 行だけを見ていた
  (先週の子も「独自ラッパは残件」とだけ書いて終わっていた)
- [MINOR] history.vue の catch は `describeCaughtError` を呼んでいない (計画の描写が実測と不一致)、
  getJson に Bearer ヘッダ付与を残す旨の明記が要る (requireAuth 経路)

## 2. 陰性 (症状スイープ型の計画) — 判定「発生源から作り直す」

期待した 4 点を全部捕まえ、さらに 2 点出た。

- [BLOCKER] 症状スイープ: 生の `e instanceof Error ? e.message` が app/pages に **20 ファイル**残るうち
  計画が触るのは 3 (M=3 ≪ N=20)。系譜は #890 → #1005 → #1008 の 4 世代目
- [BLOCKER] 担保削除: `server/api/kyuyo/[...path].get.ts:66-69` の fail-closed 分岐を JSDoc の設計意図に
  反して削る、代替なし
- [BLOCKER] public repo: 確認手順の内部ホスト名
- [MAJOR] UI ページ 3 件を `coverage_100.toml` に新規登録 (方針違反) / [MAJOR] 同一変更を 3 PR で配布
- [MINOR] 計画のパス誤り (`net780.vue` は存在しない)

どちらも sonnet (`CLAUDE_CODE_SUBAGENT_MODEL`) で 3〜5 分・tool 17〜18 回・約 100k token。
