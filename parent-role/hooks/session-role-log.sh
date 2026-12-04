#!/bin/bash
# PreToolUse / matcher: mcp__ccd_session_mgmt__set_session_title
# UserPromptSubmit (matcher なし)
# 「このセッションは親か子か」の証跡を立てるだけ。ブロックはしない (常に素通し)。
# block-parent-repo-writes.sh / block-parent-commits.sh / block-child-asks-user.sh が
# これを読む。
#
# 記録の形: 親はタイトルを 1 行 ~/.claude/state/parent-role/<session_id>
#          子は空ファイル      ~/.claude/state/child-role/<session_id>
#
# Why: ~/.claude/sessions/*.json に **title は無い** (2026-09-05 実測。keys は親子で
# 完全同一で、「spawn_task で起動された」ことを示す欄も無い)。title を hook が知れるのは
# set_session_title の瞬間だけなので、役割の判定材料はこの形しか無い。
#
# 命名規約の正本は task-split skill §1:
#   親        `#p<issue> <題>`            (★ #p<数字> の直後がスペース)
#   子        `[S]/[O] #p<親issue>-c<番号> <題>`   (<番号> は子の issue 番号か分岐番号)
#   旧親      `[旧] #p<issue> <題>`
#
# UserPromptSubmit では transcript (payload の transcript_path) の最後の
# `"type":"custom-title"` 行から今の題を取り、同じ規則で印を立て直す。tmux の `/rename` は
# set_session_title を通らないため (2026-12-04、Refs ippoan/claude-skills#227)。読み方は
# ~/.local/bin/claude-spawn の wait_change (末尾 512 KB から最後の題) に合わせている。
# ★ claude-spawn -n (claude --remote-control=<名前>) の名前は custom-title 行にならない
#   (2026-12-04 実測)。-n で起動した子は起動直後に `/rename <同じ題>` を打つ必要がある。
#
# ★ set_session_title では tool_input.session_id == "self" のときだけ働く。他セッションの改名 (旧親を [旧] へ
#   付け替える等) で自分に marker が立つのを防ぐ。
set -u

STATE_ROOT="${HOME}/.claude/state"
PARENT_DIR="${STATE_ROOT}/parent-role"
CHILD_DIR="${STATE_ROOT}/child-role"

payload=$(cat 2>/dev/null || true)
[ -n "$payload" ] || exit 0

sid=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)
[ -n "$sid" ] || exit 0

event=$(printf '%s' "$payload" | jq -r '.hook_event_name // empty' 2>/dev/null || true)
if [ "$event" = "UserPromptSubmit" ]; then
  tp=$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null || true)
  [ -n "$tp" ] && [ -f "$tp" ] || exit 0
  title=$(tail -c 524288 "$tp" 2>/dev/null | grep -F '"type":"custom-title"' | tail -n 1 |
          jq -r '.customTitle // empty' 2>/dev/null || true)
else
  target=$(printf '%s' "$payload" | jq -r '.tool_input.session_id // empty' 2>/dev/null || true)
  [ "$target" = "self" ] || exit 0
  title=$(printf '%s' "$payload" | jq -r '.tool_input.title // empty' 2>/dev/null || true)
fi
[ -n "$title" ] || exit 0

mkdir -p "$PARENT_DIR" "$CHILD_DIR" 2>/dev/null || exit 0
sid_safe=$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_-' '_')

if printf '%s' "$title" | grep -qE '^\[旧\] #p'; then
  # 交代した旧親。どちらの役でもない
  rm -f "${PARENT_DIR}/${sid_safe}" "${CHILD_DIR}/${sid_safe}" 2>/dev/null || true
elif printf '%s' "$title" | grep -qE '#p[0-9]+-c'; then
  : > "${CHILD_DIR}/${sid_safe}" 2>/dev/null || true
  rm -f "${PARENT_DIR}/${sid_safe}" 2>/dev/null || true
elif printf '%s' "$title" | grep -qE '^#p[0-9]+ '; then
  printf '%s\n' "$title" > "${PARENT_DIR}/${sid_safe}" 2>/dev/null || true
  rm -f "${CHILD_DIR}/${sid_safe}" 2>/dev/null || true
fi

# 7 日より古い証跡は掃く (セッションは終わっているはず)
find "$PARENT_DIR" "$CHILD_DIR" -type f -mtime +7 -delete 2>/dev/null || true
exit 0
