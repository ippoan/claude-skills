---
name: post-pr-verify
description: PR merge 後 (= 本番反映後) の検証を auth-worker MCP の verify_screenshot / verify_eval で 1〜2 コールで済ませる運用。ログイン済み状態の本番ページのスクショと、ページ内 JavaScript 評価による値アサーションが、dev JWT の受け渡しなし・wrangler dev なしでできる。トリガー: 「PR 後の検証」「merge 後の確認」「本番で確かめて」「デプロイ確認」「ログイン済みでスクショ」「画面を見て」「verify_screenshot」「verify_eval」「Browser Run」「kitesurf」「dtako の画面」「*.ippoan.org の表示確認」等。ippoan / ohishi-exp 系 repo の PR が merge された後の動作確認タスクでは、curl 単発や手元ブラウザ誘導の前に必ずこの skill を読む。
---

# post-pr-verify — merge 後の本番検証を MCP 1〜2 コールで

auth-worker の MCP tool 2 つで、**ログイン済み状態の本番ページ**を検証する。dev JWT の発行と cookie 注入は
auth-worker の中で済むので、token を運ぶ必要も、wrangler dev やローカルブラウザも要らない。

merge 前の検証 (wrangler dev + dev-login) は `dev-login-local-verify` skill。

## 基本レシピ

0. **本番に出ているかを先に確かめる。** 対象 repo の deploy 完了 (Release Wave の flip 含む) を待つ。auth-worker なら
   `curl -s https://auth.ippoan.org/api/health` の `auth_worker_version` が対象 commit の tag か見る
1. **見た目**: `verify_screenshot { urls: ["https://dtako.ippoan.org/"] }`
   → 返る `shot_url` (TTL 5 分) を `curl -o shot.png <shot_url>` → Read で目視
2. **値アサーション**: `verify_eval { url, expression }`。オブジェクトで複数まとめて取るのが効率的:
   `"({ rows: document.querySelectorAll('tbody tr').length, heading: document.querySelector('h1,h2')?.innerText })"`
   `screenshot: true` を足すと**評価後** (クリック等の副作用込み) のスクショも付く

- `urls` は 1〜5 件、対象は **https://*.ippoan.org のみ** (SSRF 境界、fail-closed)。CF Access 配下のホストも
  cookie だけで通過する
- 毎コール新品のブラウザを起動する。コールを跨ぐセッション保持 (開く→クリック→また評価) は無い
- expression は 8192 字まで。戻りは 64KB で切り詰め (`value_truncated: true`) なので、大きなデータは expression 側で絞る
- `engine` は既定の `chromium` でよい。`kitesurf` は軽量な beta で、`access_hops: 1` になるのが正常。スクショがたまに失敗する

## 非 GET を評価する前に、その route の副作用を確かめる

注入される dev JWT は `token_kind:"dev"` で、非 GET は allowlist 以外拒否される。ただし**その判定は `alc-proxy.ts` の
中にしか無い**。consumer が自前で `/auth/introspect` する server route には効かず、`verify_eval` から叩くと
**本番が変わる**。

- 見分け方: その口が `/api/proxy/...` (alc-proxy 経由) か、consumer 自前の server route か。後者は
  `grep -rl buildIntrospectForward server/api/` で列挙できる
- alc-app で素通しの口: `/api/driver-master/run` (employees を書く) と `/api/print/:deviceId` (実物のプリンターに印字)。
  alc-app#162
- 「書けてしまう」と気づいたら、**実行せずに報告して指示を仰ぐ**
- consumer 側で dev token を弾くには、introspect が `active:true` を返した後に JWT payload を自前でデコードして
  `token_kind` を見る (introspect の応答には `token_kind` が無い。署名は検証済みなので claim を信じてよい)

## 本番の connector で staging を見ない

この 2 tool は繋いでいる connector の env に閉じている。本番の connector で `*-staging.ippoan.org` を開くと、本番の
`tenant_id` を持った cookie が入り、staging の API は **200 を返すのに 0 件**になる。検証結果ではないので採用しない。

staging を検証するなら staging の connector を使う:

1. claude.ai の connector に **`https://auth-staging.ippoan.org/mcp/google`** を足して Google 認可する
   (本番は `https://auth.ippoan.org/mcp/google`)
2. staging の KV は別 namespace なので allowlist も要る:
   `wrangler kv key put --binding=MCP_OAUTH_KV --env staging dev_login_allowed_subjects '["google:<email>"]'`
   (`--env staging` を忘れると prod の namespace に書いて 403 のまま)

## 誤読しやすいもの

- **スクショの「空」は、認証が通っていないのか、データが無いのかを区別できない。** 画面のメールアドレスやユーザー名は
  フロントが cookie をデコードして出しているだけで、API が認可された証拠にならない。`verify_eval` で API の status と
  body を取る: `200` + 空配列 = 認可は通っている / `401` `403` = 認可の問題
- **叩く URL は推測せず、画面が実際に叩いたものを拾う。** proxy path は自明ではない (alc-app は `/api/foo` →
  `/api/proxy/foo`。`/api/proxy/api/foo` は 404 + 空 body):
  `performance.getEntriesByType('resource').map(e=>e.name).filter(n=>n.includes('<path片>'))`
  → その URL の `searchParams` を差し替えて再 fetch する
- **WS の口を curl で確かめるときは `--http1.1` を付ける。** HTTP/2 は `Upgrade` ヘッダを運べず、worker に届かないまま
  426 が返る。`-H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Key: <base64>'
  -H 'Sec-WebSocket-Version: 13'` も揃えて初めて 401/101 が返る。ブラウザ側の挙動 (subprotocol にトークンを載せる等) は、
  `verify_eval` の中で `new WebSocket(...)` を張る方が正確

## エラーの読み方

| 応答 | 原因と対処 |
|---|---|
| `not_in_allowlist` (403) | MCP subject が `MCP_OAUTH_KV` の `dev_login_allowed_subjects` に無い。`wrangler kv key put --binding=MCP_OAUTH_KV dev_login_allowed_subjects '["google:<email>"]'` (staging/prod 各 namespace) |
| `google_sub_not_cached` (403) | `google_sub:<email>` cache (30 日) が切れた。claude.ai の dev-login connector を再認可すると callback が再 cache する |
| `browser_binding_not_configured` (503) | その env に `[browser]` binding が無い (wrangler.toml 確認) |
| `url not allowed` (400) | 対象が https://*.ippoan.org 外。仕様 |
| tool 一覧に無い | クライアントは接続時の tools/list をキャッシュする。deploy 直後は次の接続まで見えないが、セッション中に後から現れることもあるので、必要になったら引き直す |

## 実装の所在 (直すとき)

auth-worker の `src/lib/verify-shot.ts` (本体・SSRF 境界・Access hop) / `src/handlers/mcp-tools.ts` (tool 定義) /
`src/handlers/mcp-shot.ts` (`GET /mcp/shot/:id`、PNG 配布)。PNG は `MCP_OAUTH_KV` に TTL 5 分の base64。
`@cloudflare/puppeteer` は `nodejs_compat` flag 必須 (無いと deploy が code 10021)。経緯は auth-worker#494。
