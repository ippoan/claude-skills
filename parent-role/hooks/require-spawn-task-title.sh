#!/bin/bash
# PreToolUse / matcher: mcp__ccd_session__spawn_task|Bash
# spawn_task の title (と、Bash で打つ claude-spawn の -n の値) を task-split/SKILL.md §1 の命名規約 (正本) の 3 形
# (子 / 後継の親 / 別案件の新しい親) に照らして検査し、当たらなければ deny する。
# 旧形式の枝の子 `[S]/[O] #c<親issue>-<分岐番号> <題>` は廃止したので deny する
# (2026-10-09、Refs ippoan/claude-code-web-split-view#19)。
#
# Why (2026-09-12〜14、Refs ippoan/alc-app-s3#135): #p135 の監督 (親) が spawn_task の
# title に `[S] #p135-c-skills-pending …` `[S] #p135-c-kiosk-measurements …`
# `[S] #p135-c-tenko-video …` を付けた。`c` の後ろが番号でなく語で、どの形にも当たらない
# (前の世代も `#p135-c-dtako` 等で同じことをしていた)。
#
# 既知の穴 (承知の上で入れている):
# (a) spawn_task 経路では、marker が無い親 (set_session_title 前・「#p135-監督」のような
#     誤った親名) は全部素通しする。marker が立つのは、親が手順 0 で正しく `#p<issue> ` を
#     名乗った後だけ。★ Bash (claude-spawn) 経路で -n が子の形のときは逆に marker を要求する
#     (marker が無い・marker の題が `#p<N> ` で始まらない → deny。下の「Bash 経路」の 2 段落目)
# (b) marker は session-role-log.sh の `find -mtime +7` で掃かれ、書き直すのは
#     改名時 (set_session_title を打った瞬間) だけなので、7 日を超えて続く親では
#     この検査が外れる
#
# Bash 経路 (2026-12-04、Refs ippoan/claude-skills#227): ippoan/alc-app#793 で親が
# claude-spawn (Bash から tmux に子を起こす) を使い、spawn_task を通らずに命名の検査を
# 素通りした。Bash では claude-spawn の**起動**だけを見る。起動しない旗
# (-l -k -q -s -w -W -r -R -f -g -A -G -D -U -u -h。~/.local/bin/claude-spawn の getopts が出どころ —
# 旗が増えたら下の getopt 文字列と一緒に直す) と、claude-spawn でない Bash は素通し。
# ★ Bash 経路では「marker が無ければ素通し」(下の (a)) を適用しない。名乗る前の親が
#   claude-spawn で子を起こした実例がそれなので、-n が無い・3 形に当たらないは marker 無しでも deny。
#   issue 番号の照合だけは marker があるときに限る。
# ★ ただし -n が子の形 (`[S]/[O] #p<N>-c<番号> <題>`) なら、Bash 経路では marker を必須にし、
#   marker の中身 (親の題) が `#p<N> ` で始まることまで要求する (2026-12-07、Refs ippoan/alc-app#813)。
#   #p813 の監督が名乗らないまま claude-spawn で子を 5 本起こし、子が ListAgents で `#p813 ` の
#   親を見つけられず [開始]/[完了] を 1 通も送れなかった。別案件の新しい親の形・後継の親の形は
#   今までどおり marker を要求しない。spawn_task 経路は変えない。
# 起動の判定は require-simplify-review.sh と同じ python 片を重複で持つ (lib にはしない —
# 片方だけ直さないこと)。
#
# ★ \S は bash の [[ =~ ]] で効かない。空白以外は [^[:space:]] で書く。
set -u

PARENT_DIR="${HOME}/.claude/state/parent-role"

payload=$(cat 2>/dev/null || true)
[ -n "$payload" ] || exit 0

command -v jq >/dev/null 2>&1 || exit 0

tool=$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null || true)
sid=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)
sid_safe=$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_-' '_')
marker="${PARENT_DIR}/${sid_safe}"

via_bash=0
what="spawn_task の title"
if [ "$tool" = "Bash" ]; then
  cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null || true)
  case "$cmd" in *claude-spawn*) ;; *) exit 0 ;; esac
  # claude-spawn の起動なら「launch:<-n の値>」、起動でなければ「skip」 (require-simplify-review.sh と同じ片)
  spawn=$(printf '%s' "$cmd" | python3 -c '
import getopt, os, shlex, sys
SEP = {";", "&&", "||", "|", "&", "(", ")"}
def parse(t):
    lx = shlex.shlex(t, posix=True, punctuation_chars=True); lx.whitespace_split = True; w = list(lx)
    for i, x in enumerate(w):
        if os.path.basename(x) == "claude-spawn" and (i == 0 or w[i-1] in SEP or w[i-1] in ("bash", "sh", "exec")):
            a = w[i+1:]; a = a[:next((j for j, y in enumerate(a) if y in SEP), len(a))]
            try: o = getopt.getopt(a, "n:d:m:a:u:r:RlfgAGD:U:wW:k:q:s:Th")[0]
            except getopt.GetoptError: o = []
            return "skip" if any(k[1] in "lkqswWrRfguhAGDU" for k, _ in o) else "launch:" + dict(o).get("-n", "")
    return "skip"
s = sys.stdin.read()
for t in [s] + s.splitlines():
    try: print(parse(t)); break
    except ValueError: pass
else: print("launch:")
' 2>/dev/null) || exit 0
  case "$spawn" in launch:*) ;; *) exit 0 ;; esac
  via_bash=1
  what="claude-spawn の -n"
  title="${spawn#launch:}"
else
  [ -n "$sid" ] || exit 0
  title=$(printf '%s' "$payload" | jq -r '.tool_input.title // empty' 2>/dev/null || true)
  [ -n "$title" ] || exit 0
  [ -e "$marker" ] || exit 0
fi

reason_forms="${what} は task-split/SKILL.md §1 の命名規約 (正本) の 3 形のどれかに完全に当たる必要があります:
 1. 子:               [S]/[O] #p<親issue>-c<番号> <題>       例: [S] #p874-c987 題 / [S] #p135-c18 題
                      (<番号> は子の issue 番号か分岐番号。旧形式の #c<親issue>-<番号> は廃止)
 2. 後継の親:         #p<issue> <題>                         例: #p135 題
 3. 別案件の新しい親: [S]/[O] #p<issue> <題>                 例: [S] #p353 題
分岐番号は台帳で使用済みの最大 + 1 にしてください。"

if [ "$via_bash" -eq 1 ] && [ -z "$title" ]; then
  reason="claude-spawn を -n 無しで起動しようとしています (子が自動の名前で起動し、親子の印も立ちません)。
-n '<題>' を付けてください。
${reason_forms}
起動した子は、起動直後に /rename <同じ題> を 1 回打ってください (-n の名前は transcript に残らず、印が立たないため)。"
  jq -nc --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
fi

child_re='^\[(S|O)\] #p([0-9]+)-c[0-9]+(-[0-9]+)? [^[:space:]]'
successor_re='^#p([0-9]+) [^[:space:]]'
newparent_re='^\[(S|O)\] #p([0-9]+) [^[:space:]]'

parent_issue=""
skip_number_check=0
if [[ "$title" =~ $child_re ]]; then
  parent_issue="${BASH_REMATCH[2]}"
elif [[ "$title" =~ $newparent_re ]]; then
  # 形3: 別案件の新しい親。既存の marker (同じ案件の issue) との番号照合は
  # 意味を成さない (別案件だから当然不一致になる) ので飛ばす。
  parent_issue="${BASH_REMATCH[2]}"
  skip_number_check=1
elif [[ "$title" =~ $successor_re ]]; then
  parent_issue="${BASH_REMATCH[1]}"
else
  reason="${what}「${title}」は命名規約に当たりません。
${reason_forms}"
  jq -nc --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
fi

# Bash (claude-spawn) 経路の子の形: 呼んだセッション (親) が `#p<N> <題>` を名乗っていることを要求する。
# 子は ListAgents で `#p<N> ` (直後がスペース) の親を探すので、名乗っていないと報告が届かない。
if [ "$via_bash" -eq 1 ] && [[ "$title" =~ $child_re ]]; then
  parent_title=""
  [ -n "$sid" ] && [ -e "$marker" ] && parent_title=$(cat "$marker" 2>/dev/null || true)
  named_re="^#p${parent_issue} "
  if ! [[ "$parent_title" =~ $named_re ]]; then
    reason="子 \`#p${parent_issue}-c…\` を起こす前に、このセッション (親) が \`#p${parent_issue} <短い題>\` を名乗っていない。子は ListAgents で \`#p${parent_issue} \` (直後がスペース) の親を探すので、名乗らないと報告が届かない。claude-spawn で動いている親は \`claude-spawn -l\` で自分の tmux 名を引き、\`tmux send-keys -t <自分の tmux 名> \"/rename #p${parent_issue} <短い題>\" Enter\` を打つ (印は次のプロンプト送信で立つ)。アプリのセッションなら \`set_session_title { session_id: \"self\", title: \"#p${parent_issue} <短い題>\" }\`
(いまの親の題: ${parent_title:-<名乗っていない>})"
    jq -nc --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
    exit 0
  fi
fi

# 親の marker (自分のタイトル。session-role-log.sh が書く) と issue 番号を突き合わせる。
# marker が空 (改名前に立った古い marker 等) や形3 (別案件の新しい親) ならこの照合は飛ばす。
if [ "$skip_number_check" -eq 0 ] && [ -e "$marker" ]; then
  parent_title=$(cat "$marker" 2>/dev/null || true)
  if [ -n "$parent_title" ]; then
    parent_marker_re='^#p([0-9]+) '
    if [[ "$parent_title" =~ $parent_marker_re ]]; then
      marker_issue="${BASH_REMATCH[1]}"
      if [ -n "$parent_issue" ] && [ "$parent_issue" != "$marker_issue" ]; then
        reason="${what}「${title}」の issue 番号 (${parent_issue}) が、
このセッションの親 issue (#p${marker_issue}) と一致しません (別案件の番号の取り違え)。
${reason_forms}"
        jq -nc --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
        exit 0
      fi
    fi
  fi
fi

exit 0
