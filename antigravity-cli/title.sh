#!/usr/bin/env bash
# Antigravity CLI (agy) dynamic terminal window/tab title.
# Plain text single line only (agy strips ANSI/control characters).

export LC_ALL=C.UTF-8
IFS= read -r -d '' input || true
[ -z "$input" ] && exit 0

readarray -t f < <(jq -r '
  def clean: tostring | gsub("[\r\n\t]"; " ");
  [
    (.workspace.current_dir? // .cwd? // ""),
    (.agent_state? // "idle"),
    (.tool_confirmation_pending? // false),
    (.conversation_title? // "")
  ] | .[] | clean
' <<< "$input" 2>/dev/null)

[ "${#f[@]}" -lt 4 ] && exit 0

cwd="${f[0]}"
state="${f[1]}"
confirm="${f[2]}"
title="${f[3]}"

dir="agy"
if [ -n "$cwd" ]; then
  dir="${cwd%/}"
  dir="${dir##*/}"
  [ -z "$dir" ] && dir="/"
fi

# Material Design Nerd Font glyphs (U+F0xxx): avoid DejaVu Sans PUA collisions
# in GTK window/tab titles (Ubuntu Sans falls back cleanly to Monaspace NF).
if [ "$confirm" = "true" ]; then
  icon="󰂚"
  prefix="approve · "
else
  prefix=""
  case "$state" in
    error)          icon="󰅙" ;;
    reviewing)      icon="󰈈" ;;
    working|tool_use|thinking) icon="󰓦" ;;
    authenticating) icon="󰌆" ;;
    *)              icon="" ;; # 󰚩
  esac
fi

out="${icon:+${icon} }${prefix}${dir}"
if [ -n "$title" ]; then
  if [ "${#title}" -gt 40 ]; then
    title="${title:0:39}…"
  fi
  out="${out} — ${title}"
fi

printf '%s\n' "$out"
