---
name: kintai-ops
description: 勤怠 (kintai) まわりを 3 repo 横断で触るときの運用知識。rust-ichibanboshi / nuxt-dtako-admin / rust-alc-api の PR 作法・親子通信・勤怠 Worker の測定手段・カバレッジ 100% gate・踏み抜き済みの罠を 1 枚にまとめる。kintai / 勤怠 / 打刻 / 月ゲート / fold / unko_diff / day_summaries / dtako / デジタコ / alc / 運行NO / 拘束時間 / 乗務員 / 読取日 / スクレイプ を扱うタスク、およびこの領域の子タスクとして起動されたセッションは着手前に必ず読む。
---

# kintai-ops — 勤怠まわりの運用知識 (3 repo 横断)

起動 prompt には「目的・受け入れ条件・座標」が書かれ、作法・測定手段・罠はここにあります。

**ここには issue が終わっても生きる知識だけを置きます。** issue 固有の数字や進捗は書きません。

| 種類 | 置き場所 |
|---|---|
| 作法・測定手段・罠 (恒久) | ここ |
| いまの数字・進捗・決着した事実 | memory (`~/.claude/projects/-home-claude-claude260730/memory/`) と GitHub issue のコメント |
| 走行中タスクの受け入れ条件 | 起動 prompt (正本) と §7 の台帳 (写し) |
| repo の内部構造 | 各 repo の `<repo>-map` skill |

## 前提: 作業 PC (ローカル) 専用

この skill・タスク台帳・§4 の測定口は、Cowork / remote / スケジュール実行のセッションからは届きません。
`/home/claude/claude260730/` に 3 repo (`rust-ichibanboshi` / `nuxt-dtako-admin` / `rust-alc-api`) が並んでいれば
作業 PC です。

| 見えたもの | 読み方 |
|---|---|
| `tasks/` フォルダごと無い | 作業 PC ではない。環境の問題で、タスクの状態ではない |
| フォルダはあるが自分のファイルが無い | 親がまだ作っていないか、既に消した。親に聞く |

「ファイルが無い = タスクは終わっている / 条件は無い」と読まないでください。読めない・測れない環境だと気づいたら、
推測で埋めずに親へ `[質問]` で先に伝えます。

## 0. この領域は何か

社内 MariaDB の**打刻**とデジタコ (**dtako**) を Supabase (GCP) に畳んで持ち、勤怠を再計算する仕組み。

| repo | 役割 |
|---|---|
| `ohishi-exp/rust-ichibanboshi` | **勤怠の計算ロジック本体** (fold / 月ゲート / 突合) = `workers/kintai` の **勤怠 Worker** (Cloudflare Worker)。社内 MariaDB (読むだけ) と社内 CakePHP (取り込み・勤務時間再登録) へは勤怠 Worker が Workers VPC で届く。一番星は `workers/ichiban`、root はリモートデスクトップの中継 (rdp-relay) だけ |
| `ippoan/rust-alc-api` | デジタコの生データを渡す基盤 (運行の列挙 / R2 の CSV / etags) |
| `ohishi-exp/nuxt-dtako-admin` | 取り込み (スクレイプ / CSV 分割 / relay) と管理画面 |

**「行が足りない」「値が違う」は症状であって診断ではありません。** 原因は複数あり (窓の外に落ちた / 乗務員が
付いていない / MariaDB の行が古い / 元データが編集された)、処方が全部違います。取り直し等を当てる前に、
§4.7 の切り分けで原因を確かめてください。

## 1. PR = 本番行き。子は branch push まで

**3 repo とも、PR を作ると CI green で auto-merge されます。** 「出してから merge するか考える」はできません。
merge の後に何が本番へ出るかは対象ごとに違います:

| 対象 | main merge で起きること | 本番に出る引き金 |
|---|---|---|
| rust-ichibanboshi `workers/kintai` / `workers/ichiban` | 何も出ない (tag は Tag Release の手動実行で打つ) | tag `worker-kintai-v*` / `worker-ichiban-v*` の push |
| rust-ichibanboshi root の rdp-relay | `ci.yml` がオンプレへ deploy | main merge |
| rust-ichibanboshi の勤怠 migration (`migrations/`) | `kintai-migrate` job が Supabase の本物に当てる | main merge (job の success で適用済み) |
| nuxt-dtako-admin の画面 (front) | staging に deploy、**タグ `v*` が自動で付く** | タグの CI が 0% で置く → Release Wave の **flip** |
| nuxt-dtako-admin の `dtako-scraper-relay` (DO worker) | staging に deploy | **自動で付いたタグで直接本番** (flip は無い) |
| nuxt-dtako-admin の `kyuyo-mcp` / `etc-csv-web` | **main push で直接本番** (single-env) | main merge |
| rust-alc-api | タグが自動で付く | タグの CI が 0% で置く → Release Wave の **flip** |

- **nuxt-dtako-admin の relay と kyuyo-mcp は「マージ = 本番 deploy」です。** 取り直しの走行中に relay を触る PR を
  マージしないこと (§4.7「スクレイプの進捗」)
- 自動タグは repo の `tag-release.yml` (`workflow_dispatch`) ではなく、外側 (`ippoan/ci-workflows` 側) が打ちます。
  deploy の安全性は、workflow のトリガー条件だけでなく「その push / tag を誰が起こすか」まで見て判断してください
- 「deploy 成功」は run 名と conclusion だけで判断せず、どの push で `wrangler deploy` に `--env` が付いたかを見ます
- flip は `release_wave_pending_state` で切り替え待ちを確かめてから行います (`release-flip` skill)

子がやること:

- **`gh pr create` を実行しないでください。** branch push までやって親に報告 → PR は親が作ります
- **branch push では CI が回らない repo があります**:
  - `ippoan/rust-alc-api` / `ippoan/alc-app` は 1 本も回りません。`coverage gate` と `skills-check` も PR だけ
  - `ohishi-exp/rust-ichibanboshi` の `worker-*.yml` (workers の test と 100% gate) は PR と main push だけ
    (`ci.yml` は `fix/**`・`feat/**`・`claude/**` 等の push でも走る)
  - そのときは「CI 未実施」と明記し、手元で回せるもの (`cargo test --test <bin> -- <filter>` / `cargo fmt` /
    `cargo clippy`) の結果を添えてください

repo 固有:

- **`ippoan/rust-alc-api`** — 同一作者の open PR は 1 本まで (2 本目は PR Limit Check で落ちる)。`crates/` / `src/` を
  触ったら同じ PR で map 再生成 (map-check は enforce=fail)。migration は `ippoan/alc-migrations` に置く
  (`alc-workers-ops` skill)
- **`ohishi-exp/nuxt-dtako-admin`** — root の `npm install` は手元で通りません (`@ippoan/*` が GitHub Packages で
  `read:packages` が要る)。front は CI が初検証、relay worker だけローカルで回ります
  - front の目視は preview で足ります。main 以外への push で `https://dtako-preview.ippoan.org` に自動デプロイ
    されるので、ローカル dev を立てないこと
  - ただし preview は Cloudflare Access の背後で、エージェントはログインを代行できません。画面を見る人を確保してから
    頼んでください

## 2. 親子通信

作法の本体は [[report-to-parent]] です。この領域で追加で守ること:

- **仮説が固まったら、実装前に**親へ送る
- 前提が崩れたら `[質問]` を付けて聞く。無理に作らない
- `[完了]` には branch / commit SHA / 触ったファイル / 実データで叩いた結果を、**受け入れ条件に 1 対 1 で答えた形**で書く

## 3. 子への行動規範

親の推測も間違います。prompt に書かれた親の作業仮説は、疑ってよい対象です。子が言われたとおりに作らなかったことで、
誤った診断やバグが本番に出る前に何度も止まっています。

- **結論を親に寄せないでください。** 一致しないなら「一致しない」と書く
- **前提が成り立たないなら、親の指示でも作らないでください。** `[質問]` を投げる
- **仮説は falsifiable な形で先に宣言してください。** 予想を書かずに作ると、外れたときに「壊した」のか
  「元からそうだった」のかが区別できません

## 4. 測定手段 — 勤怠 Worker の口と kyuyo-mcp の tool

**勤怠 Worker (`ichibanboshi-kintai`) の口は Service Binding を持つ Worker からだけ呼べます。** 手元から `curl` で
直接叩く経路はありません。**kyuyo-mcp の tool** か、**ログイン済みブラウザから relay の口**
(`dtako.ippoan.org` の `/restraint-api/kintai/*` 等) を使います。口の一覧と応答の形の正本は `rust-ichibanboshi` の
`workers/kintai/README.md`、tool の一覧の正本は `nuxt-dtako-admin/workers/kyuyo-mcp/src/mcp/tools.ts` です。

| 勤怠 Worker の口 | 読む / 書く先 | kyuyo-mcp の tool | 経路 |
|---|---|---|---|
| `GET /api/kintai/events` (driver 必須) | 社内 MariaDB | `get_kosoku_events` | kyuyo-mcp → 勤怠 Worker (直) |
| `GET /api/kintai/rest-diff` | 社内 MariaDB | `get_rest_diff` | 直 |
| `GET /api/kintai/kosoku-daily` (+ CakePHP 中継の `pdf-json`) | 社内 MariaDB / 社内 CakePHP | `get_timecard_diff` (紙 = `pdf-json` との比較) | 直 |
| `GET /api/kintai/kosoku-daily` ↔ Supabase の `day_summaries` | 両側 | `get_kintai_diff` | MariaDB 側は直、GCP 側は relay (`/kintai-relay/{day-summaries,shift-overlaps}`) |
| Supabase の `day_summaries` | Supabase | `get_kintai_day_summaries` | relay (`/kintai-relay/day-summaries`) |
| `GET`/`POST /api/kintai/recalc` (fold) | Supabase + auth-worker | `run_kintai_recalc` | relay (`/kintai-relay/recalc`) |
| `POST /api/dtako/autoload` (② と ③) | 社内 CakePHP (+ ③の材料は MariaDB で数える) | `run_dtako_reimport` | relay (`/kintai-relay/dtako-reimport`) |
| `PUT /api/restraint/summaries`・`GET /api/restraint/{wage-source,synced-months}` | D1 | `run_kintai_restraint_sync` 等 | relay |
| `GET /api/kintai/reading-dates` | 社内 MariaDB | **tool なし** | relay が内部で使う (画面の読取日まわり) |
| `GET /api/kintai/tail-gap-probe` | 社内 MariaDB | **tool なし** | 新しい tool が要る |
| `GET /api/kintai/day-events`・`GET /api/dtako/worktime` | 社内 MariaDB | **tool なし** | relay の `/restraint-api/kintai/day-events-lookup` (画面の「day-events で23桁を引く」) |
| `GET /api/kintai/unko-gaps` | Supabase + alc etags | **tool なし** | relay の `/restraint-api/kintai/unko-gaps` (画面) |
| `GET /api/kintai/version`・`timecard/*`・`stale-months` ほか | — | **tool なし** | relay / 画面 / 新しい tool |

- **「tool なし」の口を「0 件だった」と読まないこと。** 叩けていないだけです
- **新しい口を足しても、tool が無ければ測れません。** 測る手段まで同じ作業に含めるか、先に親へ `[質問]` で伝えます
- **到達性は応答で確かめます。** 勤怠 Worker が社内側に届かないときは 502 / 503 に段と種別 (`stage` / `kind`、
  `MariaDB query failed: <段>:<種別>` 等) が出ます。config を読んで推論しない
- **見えない MCP tool を 1 回で「無い」と決めないこと。** connector は接続が終わると遅れて一覧に現れます。
  ただし自分で足した tool はそのセッションからは呼べません。要るならユーザーに connector 追加を頼みます

**GCP 側の「拘束の内訳 (どの時刻からどの時刻までを拘束と見たか)」を覗く口はありません。** `get_kosoku_events` は
社内 MariaDB の `dtako_events` だけ、`get_kintai_day_summaries` と `get_kintai_diff` は集計値だけを返します。
最後まで詰めるには、勤怠 Worker に診断用の口と、それを測る tool を足します。

管理画面 `https://dtako.ippoan.org` — 運行一覧 / スクレイプ (読み取り日ベースのカレンダー) / アップロード。
ブラウザから `/api/proxy/api/operations/{22桁の運行NO}` で `reading_date` / `operation_date` / `has_kudgivt` が引けます。

### `get_restraint_summary` と `get_wage_report` はライブ値ではない

どちらも **R2 の給与比較アーカイブ**を読みます。`fetched_at` / `last_verified_at` が数週間前のことがあり、
暦日ベースなので `day_summaries` (`乗務員CD|暦日|開始時刻` = シフト境界ベース) とは軸も違います。
差の調査にも、画面の異常の否定にも使わないこと。

| 経路 | 読む先 |
|---|---|
| MCP `get_wage_report` / `get_restraint_summary` | R2 のスナップショット (`loadMonthSummaries` → `restraint/{comp}/…`) |
| 画面「拘束×賃金」 `/restraint-api/wage-report` | relay 経由のライブ (`loadWageReportSource` = 勤怠 Worker の `GET /api/restraint/wage-source` (D1) + 打刻の live-build) |

画面の数字を検証したいなら、画面と同じ口をブラウザから叩きます (次)。

### 画面と同じライブ値をブラウザから取る

`claude-in-chrome` でログイン済みタブから叩きます。認証は `localStorage.logi_auth` の Google JWT。
`theearth-session` の token は期限切れでも画面が動くので、使うと 401 で詰まります。
`authHeaders()` (`restraint-wage.vue`) の実装が正:

```
X-Theearth-Comp-Id: <compId>
X-Theearth-User-B64: base64url("viewer")
Authorization: Bearer <logi_auth の accessToken>
```

fetch を含む JS はハングすることがある (§4.8) ので、`window.__x` に結果を置いて即 return → 別呼び出しで読む
2 段にします。表の実値は DOM から直接読むのが確実です:

```js
[...document.querySelectorAll('tr')]
  .find(tr => tr.querySelector('td')?.textContent.trim() === '<乗務員CD>')
  ?.querySelectorAll('td')  // → [CD, 氏名, 実働, 基本給, …, 差分, …]
```

### 最低賃金チェックの「差分 (実働 − 表合計)」は 0 が不変条件

0 でなければ本物の不整合です。「別ソースだから」「まだ畳んでいないから」で流さないこと。

見つけ方: 過大分を区分ごとに出す → その和と一致する 1 日を GCP の日別から探す → `summary.days.length` が月の日数を
超えていないか見る。`summary.days` に同じ暦日の行が重複すると、GCP 値の割り当て (`overlayGcpDayTimes`、
`gcp-day-summaries.ts`) が二重計上になります。

## 4.5 認証と到達性 — どこから何に届くか

「サーバ側で自動化できるか」はここで決まります。

| 相手 | 認証 | 誰が届くか |
|---|---|---|
| **勤怠 Worker** (`ichibanboshi-kintai`) | Service Binding。書き込みの口 (`POST /api/dtako/autoload` 等) は **`X-Kintai-Write-Token`** も要る | relay / kyuyo-mcp (binding 経由)。手元からは直接届かない |
| **社内 CakePHP (nginx)** | `view` / `autoload` など主要 action は `AppController::beforeFilter` の `addUnauthenticatedActions` で認証免除。ただし CSRF は別で、フォームに `_csrfToken` があり対の cookie は HttpOnly | **勤怠 Worker が Workers VPC で届く** (`KINTAI_CAKEPHP_VPC`)。他の Worker からは勤怠 Worker を通す |
| **社内 MariaDB** | 勤怠 Worker の資格情報 (secret) | **勤怠 Worker が Workers VPC で届く (SELECT だけ)** |
| **`dtako.ippoan.org` (nuxt SPA)** | 要る。token は `localStorage`、サーバ側 DO の TTL 8h (`useTheearthSession`)。`authHeaders()` が読む | **relay / kyuyo-mcp は自前で theearth にログインできる** (`DTAKO_ACCOUNTS` を KV に持つ) |

- 社内 CakePHP の `pdf-json` (勤怠 PDF の元 JSON) は勤怠 Worker の `GET /api/kintai/pdf-json` が中継します
  (kyuyo-mcp の `get_timecard_diff` が読む。画面からは relay の `/restraint-api/kintai/pdf-json`)。
  relay の `timecard-compare` の fixture (`workers/dtako-scraper-relay/test/fixtures/pdf-json-*.json`) は、この応答を
  3 名 × 数日に間引いたもの (repo のコメントでは手順を伏せてあり、ここが正本)
- token を URL に載せる案は成立しません (8 時間で失効し、履歴とログに残る)
- CSRF cookie が HttpOnly なので、フォーム投稿はそのページを開いたブラウザからしか通りません。サーバ側から投げるのは
  CSRF の迂回になるので、やらない
- ブラウザ操作 (claude-in-chrome) が使えるなら最短です。資格情報をどこにも移さずに済みます
- **社内側に secret を置くのは不可 (オーナー判断)。** 資格情報は Cloudflare 側 (relay・勤怠 Worker) に持ち、
  Worker から VPC で届く方向にします

## 4.6 `unko_no` の桁が MariaDB 由来と GCP で違う

**社内 MariaDB 由来は 23 桁、GCP (alc 由来) は 22 桁**で、突合は先頭 22 桁で当てています (`unko_diff_trials` の
`prefix22`)。社内 CakePHP の URL キーは 23 桁なので、リンクを作れるのは MariaDB 由来の値だけです。

桁の中身は 23 桁 = 開始日時 12 桁 + 車輌CD 10 桁 + 対象CD 1 桁。末尾の長さは可変なので、先頭だけを見て後ろは見ません。

## 4.7 ずれた値を直す導線

```
① csvdata.zip を取る       theearth        relay が DTAKO_ACCOUNTS で自前ログインできる
② 社内 CakePHP へ取り込む   autoload        勤怠 Worker が VPC で中継 (POST /api/dtako/autoload)
③ 勤務時間再登録            resetbyUnkoNo   勤怠 Worker が②の後に打つ (reset_timecard=true) / 人が画面のボタンを押す
```

### どの tool がどこへ書くか

| 直したい側 | tool | 書く先 |
|---|---|---|
| 社内 MariaDB | `run_dtako_reimport` (①②。`reset_timecard: true` = tool の既定で③も) | ② = `dtako_events` / ③ = `time_card_dtako` |
| alc / GCP (`unko_diff`・「dtako 入力欠け」・按分ずれ) | `run_dtako_alc_upload` (運行 1 件) | alc の R2 と operations |
| alc / GCP (読取日まるごと) | `run_dtako_scrape` | 同上。その日の全乗務員を巻き込む |

`run_dtako_reimport` は alc / GCP 経路には触りません。MariaDB 側が既にデータを持っていれば no-op です。

**②と③は書く先が違い、読む側も違います。**

| | 読む先 | 更新するのは |
|---|---|---|
| **MariaDB 由来の値** (勤怠 Worker の `kosoku-daily`) | `dtako_events` | **②** |
| **GCP の fold** | `time_card_dtako` 由来 (`dtako` source) | **③ だけ** |
| 取り込み漏れ候補の一覧 (`MONTH_OPERATIONS_SQL`) | `time_card_dtako` | **③ だけ** |

fold の入力は `PUSHED_SOURCES = ["timecard","dtako"]` (`rust-ichibanboshi` の
`workers/kintai/kosoku/src/kintai_push.rs`) で、`dtako_events` は入りません。だから**②を何回打っても GCP が
動かないときは、③を打っていないことを疑います**。②で値が直っても候補一覧に残るのは正常です。
`bytes` が同じでも③で直ることがあります。

### ③ の前に必ず ②

**③ は `time_card_dtako` を削除して作り直します。材料が無いまま打つと、削除だけが走って戻りません。**
必ず ② を先に打って材料を入れてから ③ の順にすること。

材料 = `dtako_events` の `運行NO IN (先頭22桁+"1", 先頭22桁+"2")` かつ `イベント名 IN ('休息','運行開始','運行終了')`
(`休憩` は別のイベントで、材料ではない)。勤怠 Worker の `POST /api/dtako/autoload` は、②が 2xx のあと材料を数え
(`RESET_MATERIAL_SQL`)、1 件以上のときだけ③を打ちます。

### `run_dtako_reimport` (MCP) — ①②③を 1 本で通す

```
run_dtako_reimport { comp_id, ope_no_22, start_ope, unko_no, reset_timecard? }
  → relay が theearth から zip 取得 (自前ログイン) → 検証
  → 勤怠 Worker の POST /api/dtako/autoload へ → 社内 CakePHP へ取り込み (②)
  → (reset_timecard=true なら) 材料を数えてから勤務時間再登録 (③)
```

- **`uncertain: true` が返ったら同じ引数で再実行しない** — 取り込みは応答より前に走っています
- **`reset_timecard: false` では、取り込む中身を決めるのは zip (`ope_no` + `start_ope`)** で、`unko_no` は歯止めと監査
  ラベルです (`dtako-reimport.ts` の `UNKO_NO_RE`)。23 桁目 (対象CD) が意味を持つのは③のときだけ
- **2マンの運行も 22 桁 1 本の投入で主・助手の両方が入ります** (`operations_count: 2` が返る。
  `run_dtako_alc_upload` も同じ)。`…1` と `…2` の 2 回呼びは不要
- 応答の **`theearth_logins`** はログイン回数 (続けて叩けば 2 回目以降は `0`)、**`theearth_kicked`** は誰かの
  セッションを蹴ったか。`true` が続くなら人が使っている可能性を疑います。`run_dtako_alc_upload` /
  `get_operation_zip` にも載り、`run_dtako_alc_upload_driver` には載りません

### `run_dtako_alc_upload` — alc 側を運行 1 件だけ上げ直す

```
POST /kintai-relay/dtako-alc-upload
body: {ope_no, start_ope, comp_id?}     header: X-Alc-Proxy-Secret
```

- `unko_no` は不要。`ope_no` / `start_ope` は `kintai-diff.ts` の `deriveOpeNoFromUnkoNo(unkoNo)` で導出できます
  (`ope_no22 = unkoNo.slice(0,22)`、`start_ope` は先頭 12 桁 `YYMMDDHHmmss` → `"YYYY/MM/DD H:mm:ss"`、**時は 0 埋めなし**)
- **投入前に `get_operation_zip` を同じ引数で叩き**、KUDGURI/KUDGIVT が entries に居るかを見ます (read-only)
- **応答の `split_confirmed` は常に `false`。`split_failed: 0` を「分割済み」と読まない** (split は非同期)
- **`has_kudgivt` は `DEFAULT FALSE` に戻る** — split が通るまで、その運行は読み取り側から一時的に消えます
- **並列に叩かない。** 同一 comp_id の theearth セッションロックで hang / 500 になり得ます
- 運行数と突き合わせるなら `run_kintai_recalc` の `unko_diff_gcp_only_in_month_by_driver[].gcp_only` (22 桁運行数) を
  見ます。`operations_count` は 2マンのぶん上振れします

### CakePHP の口 (`POST <社内 CakePHP>/dtako-events/autoload`)

- **認証も CSRF も免除済み** (`addUnauthenticatedActions` と `Application.php` の CSRF ホワイトリスト)。正規にサーバから
  POST できます
- **MIME 決め打ち。** `application/x-zip-compressed` でしか受けず、`application/zip` は**エラーも出ず黙って無視**されます
- 1 回の POST で取り込みが実際に走るのは 1 回だけです (ループは 9 回回るが、2 回目以降は CSV が `rename` 済みで no-op)。
  timeout 120 秒は余裕であって所要時間ではありません
- zip 無しで叩くと、ディレクトリに残った CSV を再取り込みします (意図的な許容)
- **③ `resetbyUnkoNo` は `postLink` (POST + CSRF) で、ホワイトリストに入っていません。** GET リンクにはできません

### 切り分けの順序

0. **拘束が桁違いに大きい (数千分) / 差が数百件規模** → まず `run_kintai_recalc { month, stale_only: true }`
   (`apply` を省けば 1 行も書かない) の `warnings` と `stale.drivers` を見る。下の型の表で当てる
1. **②(`run_dtako_reimport`) を打つ** → MariaDB 由来の日別サマリ (`kosoku-daily`) を前後で比較
   - **動いた** → MariaDB 側が古かった
   - **1 行も動かない** → theearth の現在値 = MariaDB 側の現在値。古いのは alc 側
2. **alc を疑う** → `/api/proxy/api/operations/{22桁}` (ブラウザ、読むだけ) の `raw_data.対象乗務員CD` / `uploaded_at` と、
   `get_operation_zip` の `KUDGIVT.csv` の `対象乗務員CD` を突き合わせる。食い違えば alc が古い →
   `run_dtako_alc_upload`
3. **alc を上げ直しても動かない** → `run_dtako_reimport { reset_timecard: true }` (③込み) まで進める。単独乗務の運行で、
   これで解消した例がある (`drivers_written` が `0` でも直る)
4. **それでも動かない** → KUDGIVT の区分=2 が空欄かを見る (下)
5. **拘束そのものが違う** → 打刻を疑う。`day-events` で 始業/終業/運行開始/運行終了 を並べ、**始業→終業** と
   **始業→運行終了** を分で出すと、どちらが GCP・どちらが MariaDB 由来か一致する

投入前の確認:

- **その運行が本当に対象日の差分と一致するか。** 長時間シフトは複数の運行にまたがるので、`day-events` を単一の日付で
  引くと別日開始の運行を見落とし、同じ枠内の別の運行に打ってしまいます。シフト全体の範囲で引くか、`unko_diff` /
  「dtako 入力欠け」と突き合わせます。「①②③すべて試しても直らない」は、まず打った運行の取り違えを疑います
- **diff のエントリ数 ≠ 運行数。** 長距離運行 1 本が複数の暦日に差を出すので、`ope_no` で重複を畳みます
- **一般化の前に反証を 1 本探す。** 同じ乗務員の他の日や、同じ形の別の運行が一致しているなら、一律のロジック欠陥では
  ありません

### 値ずれの型

| 型 | 見分け方 | 直し方 |
|---|---|---|
| 読取日が古い | — | 読取日を取り直す |
| `dtako_events` が古い + `time_card_dtako` に残骸 | `get_rest_diff` に出る | ①②③ |
| `dtako_events` が古い (残骸なし) | `rest-diff` に出ないが②が効く | ② |
| **alc が古い** | ②を打っても 1 行も動かない。実働+休憩の和が両側一致 (下) | `run_dtako_alc_upload` |
| **R2 に CSV が無い** | `warnings` に「KUDGIVT 取得失敗 … NoSuchKey」「dtako 入力欠け」。拘束が桁違い | 名指しの 22 桁を `run_dtako_alc_upload` |
| **助手が未登録** | 何を打っても動かない。KUDGIVT の区分=2 の `対象乗務員CD` が空欄 (下) | theearth 側で登録してから取り直す |
| **打刻と運行終了がずれる** | 差が 始業→終業 と 始業→運行終了 の差に一致する | 打刻を直す → ①運び直し → 畳み直し |
| **0 分シフト (`DegenerateShift`)** | `shift_source: "timecard"` が終業 1 点だけを拾っている | 本社所属なら欠けている始業を入れる (下の「打刻ゼロ」) |
| **月の fold が未実行** | `only_onprem_other` が数百〜千件規模。`stale.drivers` が大半 | `run_kintai_recalc { apply: true }` |
| **月末の月跨ぎ勤務** | `warnings` に「push 窓ずれ: … 翌月1日に打刻が0行」。差が月末日に偏る | 翌月の打刻が push されるまで待つ。fold 後に残る少数の差を、確かめずにこの型にしない |
| 実働 > 拘束 | 運行間の空白を実働に数えている | 未解決 |
| `over_24h` | 拘束が極端に違う | 未解決 |

**R2 に CSV が無い型**: KUDGIVT が読めないと GCP は休息を見られず、打刻の 始業→終業 1 組だけで畳むので、長距離運行が
まるごと 1 日になります。畳み方の欠陥ではなく、取り込めば直ります。長距離運行の打刻が 始業/終業 の 2 個しかないのは
正常で、通常は休息で分割されます。`stale.drivers: 0` / `fold.drivers_written: 0` なら畳み直しは済んでいて、
再計算しても動きません。

`run_kintai_recalc` の dry-run が返す `fold.shifts` / `day_summaries` / `day_parts` は「この回に新しく書く数」です。
月の総数は `get_kintai_day_summaries` で読みます。

### 「実働+休憩の和が両側一致」= alc が古い (最も件数が多い型)

`get_kintai_diff` の `value_diff_restraint_match` に出て、`working_minutes + break_minutes` が両側で一致します。
同じ拘束時間を、実働と数えるか休憩と数えるかの振り分けだけが違います。

- **warnings には出ません。** 「KUDGIVT 取得失敗」が出るのは CSV が無い (404) ときだけで、在るが古いときは無音です。
  warnings が 0 でも R2 が健全とは限りません
- 裏付けは、`get_operation_zip` の KUDGIVT.csv の休憩合計が MariaDB 由来の `break_minutes` と一致すること
- 直すのは `run_dtako_alc_upload` で運行 1 件ずつ。2マン特有ではなく、単独乗務でも起きます

**alc が古くなる原因は後からの編集** (乗務員の付け替え、イベント分類 (休憩⇄運転) の編集) です。同じ運行が両側で別の
乗務員に付くと、休憩がそっくり別人に計上され、2 人ぶんの差 (向きが逆で同じ分数) になります。

### 何を打っても動かない按分ずれ → KUDGIVT の区分=2 の `対象乗務員CD` を見る

`get_operation_zip` で KUDGIVT.csv を読むだけで判別できます。同じ休息イベントが 区分=1 (主) / 区分=2 (助手枠) の
2 行ずつあり、theearth 側で助手が登録されていないと区分=2 の `対象乗務員CD` が空欄になります。

```
直らない運行   区分=1 対象乗務員CD="<主>"   区分=2 対象乗務員CD=""        ← 空欄
直った運行     区分=1 対象乗務員CD="<主>"   区分=2 対象乗務員CD="<助手>"
```

GCP は乗務員CD の無い区分=2 を弾くので休憩が減り、同じ分だけ実働が増えます (拘束は動かない)。
**材料に乗務員が入っていないので、何度運んでも同じ値です。** theearth 側で助手を登録してから取り直します
(F-DES1011 の乗務員変更、または F-DES1013 の `btnMultiManEdit` 交代データ修正)。

「GCP の取り込みが 2マンの助手枠を落としている」と考えてコード修正に向かう前に、直った 2マン運行の KUDGIVT と
比べてください。直った運行では区分=2 が正常に機能しています。

### 打刻ゼロを見たら、まず所属を確かめる

| 所属 | 打刻 | 打刻ゼロは |
|---|---|---|
| **営業所** | 打たないのが正常 | 正常 |
| **本社** | 打つのが正常 | 欠けている |

打刻の有無そのものは差の原因ではありません (`shift_source: rest` で回る乗務員は打刻無しでも休憩が入る)。
`DegenerateShift` / 0 分シフトを見たら、`day-events` で始業・終業が対で揃っているかと、その乗務員の所属の両方を見ます。
所属を取り違えると、欠けた始業を入れるべきところで終業を消す処方になります。

```
timecard 終業    <時刻 T>   ← 始業が欠けている (本社所属)
dtako   運行終了 <時刻 T>
dtako   休息     <時刻 T>
```

### 画面の「③ に入れる」は③を打てない (22桁/23桁)

`restraint-wage` の取り込み漏れ候補の「③ に入れる」は、22 桁を欄に入れてスクロールするだけです。③は 23 桁でないと
拒否し、画面は 23 桁目を知りません (別の乗務員の行を消しかねないので、コードは意図的に捏造しない)。手順:

1. 「③ に入れる」で 22 桁が欄に入る
2. 「勤務時間再登録まで行う (③)」のチェックを外して ①② だけ実行
3. 「day-events で23桁を引く」で実物の 23 桁を引く (乗務員CD が要る。②の反映は非同期なので、時間をおいて押し直す)
4. 引けた 23 桁を欄に入れ直し、③のチェックを入れて実行

### スクレイプの進捗は `get_dtako_scrape_progress` で見る

DO 自身が持つ `scrapeQueue` を返すので無人実行でも見え、`pending / running / done / failed` と取り込み後の畳み直し
(`fold_state` / `fold_drivers_written`) まで入ります (手で `run_kintai_recalc` を打つ必要は無い)。1 読取日あたり約 3 分。
`get_dtako_scrape_status` は画面から実行したぶんしか載りません。

**取り直し中に relay を deploy しない (= relay を触る PR をマージしない)。** deploy で DO が evict されると走行中の job が
「DO 再起動 (deploy / evict) で中断しました」で落ち、`upload_id` も記録されないので「CSV分割」での復旧もできません。
マージの前に、キューが空なことを `get_dtako_scrape_progress` で確かめます。

### 読取日 ≠ 運行日

**「差が出た暦日」を読取日として `run_dtako_scrape` に投入しないこと。** 日跨ぎ勤務は翌日に読まれるのが常態で、半数超の
運行で読取日と運行開始日が違います。読取日として 1 件も存在しない日もあります。「投入したのに差が残った」の第一容疑は、
狙った運行に当たっていないことです。

運行 1 件なら、読取日を介さない `run_dtako_alc_upload` を使います。読取日で取り直すなら、差が出た勤務の `unko_no` を
特定し、勤怠 Worker の `/api/kintai/reading-dates?month=&driver=` の `items` でその `reading_date` を引いてから投入します
(この口の tool は無い — §4 の表)。

### 幽霊行 (2マン登録を削った残骸)

2マンで登録して後から削ると、対象CD=2 の派生行が `time_card_dtako` に残ります (`_setbyUnkoNo` は INSERT しかしない)。
`_setbyUnkoNo` は `dtako_rows` を 23 桁で引いて `->first()->対象乗務員CD` を読むので、運行レコードごと消してある残骸に③は
使えず、SQL で消すことになります。

**この SQL を誰がどこから打つか (書き込み経路) は未調査です。** 勤怠 Worker は社内 MariaDB を SELECT しかしません。
打つ前に親へ `[質問]` で経路を確かめること。消すときの座標 (CakePHP の実コードで確認済み):

- `time_card_dtako` の運行NO 列は **`unko_no`**、`dtako_events` の運行NO 列は日本語の **`運行NO`**
- **`driver_id` を必ず条件に入れる。** 同じ 23 桁に複数の乗務員の行がぶら下がることがあり、`unko_no` だけで消すと正当な行を
  巻き添えにします
- `dtako_events` 側に対象CD=2 が残っていると、相方に③を打った瞬間に復活します (③は末尾 1 と 2 の両方を読む)

### ① の zip は 2 系統ある

| | 認証 |
|---|---|
| `GET /daily-report-api/zip` (画面用) | ブラウザ由来のセッション。`Authorization: Bearer` + `X-Theearth-Comp-Id` + `X-Theearth-User-B64` の 3 つ全部が要る。素のリンクでは開けない |
| relay の自前ログイン (無人用) | `DTAKO_ACCOUNTS` (KV)。ブラウザ不要 |

画面用の token は localStorage の **`theearth-session`**。`daily-report-edit-session` は同じ形で中身が別なので 401 になります。

`opeNo` は 22 桁 (`OPE_NO_RE = /^\d{22}$/`)、`startOpe` は `"YYYY/MM/DD H:mm:ss"` (**時は 0 埋めなし**、`START_OPE_RE`)。
MariaDB 由来の `unko_no` は 23 桁なので末尾 1 桁を落とします。

## 4.8 claude-in-chrome の使いどころと限界

- 小さい読み取り JS は即返りますが、**fetch を含む大きい JS は 1 分半ハングして返らないことがあります**。fetch を JS 内で
  await しない
- `javascript_tool` は session/token を含む値の返却をブロックします (`[BLOCKED: Sensitive key]`)。ページ内で使うのは
  通るので、トークンを読み出さずに fetch させます
- オリジンをまたぐバイト列は URL fragment で運べます (サーバに送られない)。ページが再読込されると消えます

## 5. rust-ichibanboshi の gate

詳細 (座標・コマンド・各 workflow の job) は `rust-ichibanboshi-map` skill が正本です。踏みやすい要点だけ:

- **カバレッジ 100% gate**: `coverage_100.toml` は root (rdp-relay) と `workers/` の各 Worker に 1 本ずつあり、登録した
  ファイルは 100% 行カバレッジ維持。100% に到達したファイルは足します。ただし実行行 0 のファイルは登録できません
- **`tracing` マクロと `format!` を複数行にしないでください。** フォーマット文字列が独立行になると (rustfmt の折り返しでも)
  llvm-cov の行カバレッジに乗らず gate が落ちます。折り返しは 81 文字程度から起きるので、メッセージを短くし、長い説明は
  コメントへ回します
- **`CLAUDE.md` は 50 行 / 2000 字が上限**。書き足すなら map skill へ
- **`migrations/` の適用済み migration はコメント 1 文字でも変えない** (SHA-384 照合で loud fail)。新表の migration には
  `GRANT` を書く (`GRANT ON ALL TABLES` は既存表だけ。pg テストは所有者で繋ぐので、書き忘れを検知できない)
- **勤怠の版 `logic_version` は、`LOGIC_BASE` (`workers/kintai/kosoku/src/kintai_fold.rs`) と TOML (KosokuParams) だけで
  決まります。** ファイル名やソースを触っても版は変わらず、全乗務員が stale になることも畳み直しもありません
  (etag は変わる)。**計算結果を変える変更では**:
  1. `LOGIC_BASE` を手で上げる
  2. `KINTAI_GOLDEN_APPEND=1 cargo test -p kintai-kosoku --test logic_golden` で golden の表
     (`workers/kintai/kosoku/tests/golden/logic_outputs.tsv`) に 1 行足す
  3. 本番に出してから (§1: tag `worker-kintai-v*`) `run_kintai_recalc` で畳み直す

  上げ忘れは golden テストが CI で落としますが、固定入力が通らない分岐は検知できないので、分岐を足したら入力も足します
- **ローカルで全体テストや `make cov-check` を回さないでください** (時間が溶ける)。`cargo fmt --all` だけかけて push し、
  CI に回させます

## 6. 踏み抜き済みの罠

- **「検索して 0 件」を「無い」の根拠にしない。** GitHub の code search はこの org で `total=0` を返します。clone して
  `git grep` が唯一信用できます。月や範囲を絞った検索の 0 件も同じです
- **1 回の測定で結論を出さない。** split は非同期で、取り直し直後の `unsplit_total` は 1 分後に 0 になることがあります
- **split が失敗すると、運行が読み取り側 3 クエリ全部から消えます** (`has_kudgivt` が FALSE のまま)。復旧は管理画面
  `dtako.ippoan.org/upload` の「CSV分割」ボタン (`POST /api/split-csv/{id}`)
- 応答が大きい tool 結果はファイルに落ちるので、python で必要な部分だけ抜きます
- **操作が拒否されたら、文言をそのまま引用して報告し、迂回路を探さない。** 権限モードを知る手段は無いので、拒否文言が
  auto mode を名指ししていても「auto mode だから弾かれた」と断定しません。親も prompt に断定して書かないこと

## 7. タスクフォルダ

走行中のタスクは `/home/claude/claude260730/tasks/<番号>-<slug>.md` で管理されています (git の外・3 repo 共通・作業 PC 限定)。
自分のファイルがあれば読んでください — 受け入れ条件の表と、親からの指示の変更履歴があります。

- 子は「子からの報告」節に追記します (親への `send_message` と同じ内容でよい)
- 受け入れ条件の表は親が書き、親が突き合わせます。子は編集しない
- 完了したファイルは親が消します。子は消さない

書式と運用は `/home/claude/claude260730/tasks/README.md` にあります。
