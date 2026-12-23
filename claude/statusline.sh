#!/usr/bin/env bash
# C numerics so printf parses "42.5" (a comma-decimal locale rejects it and
# truncates); C time so reset days read "Sat", not the locale's "sam.".
export LC_NUMERIC=C
export LC_TIME=C
input=$(cat)

# Standard ANSI indices only: terminal themes remap these to fit their
# background, so they stay legible on both light and dark. No dim attribute.
# Escapes are real ESC bytes here, so everything downstream is plain string work.
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RED=$'\033[1;31m'
# Plain (not bold) red for diff counts: removals are not a warning.
DIFF_RED=$'\033[31m'
MAGENTA=$'\033[1;35m'
CYAN=$'\033[36m'
# Effort colors copy Claude Code's /effort picker
AMBER=$'\033[33m'
INDIGO=$'\033[34m'
VIOLET=$'\033[38;5;91m'
BOLD=$'\033[1m'
RESET=$'\033[0m'

# Single-width Nerd Font glyphs, same set as the agy status line. Codepoints are
# noted because most editors and diffs show these as blanks. Needs a Nerd Font.
ICON_DIR=''    # U+F413 oct-file_directory
ICON_MODEL='󱙺'  # U+F167A md-robot_outline
ICON_CTX=''    # U+F4BC oct-cpu
ICON_5H=''     # U+F4E3 oct-hourglass
ICON_7D=''     # U+F455 oct-calendar
ICON_CACHE=''  # U+F490 oct-flame
ICON_COLD=''   # U+F2DC fa-snowflake
ICON_FAST='󱐌'   # U+F140C md-lightning_bolt_outline

# Percentages arrive fractional (utilization * 100); round once, up front.
# Empty or non-numeric yields nothing, so an absent field drops its segment
# rather than reporting a bogus 0%.
to_int() {
  case "$1" in ''|*[!0-9.]*) return ;; esac
  printf '%.0f' "$1" 2>/dev/null
}

color_for_pct() {
  if   [ "$1" -ge 80 ] 2>/dev/null; then printf '%s' "$RED"
  elif [ "$1" -ge 50 ] 2>/dev/null; then printf '%s' "$YELLOW"
  else printf '%s' "$GREEN"
  fi
}

# Same palette as the /effort picker. Unknown levels stay uncoloured.
color_for_effort() {
  case "$1" in
    low)    printf '%s' "$AMBER" ;;
    medium) printf '%s' "$GREEN" ;;
    high)   printf '%s' "$INDIGO" ;;
    xhigh)  printf '%s' "$VIOLET" ;;
    max)    printf '%s' "$MAGENTA" ;;
  esac
}

bar_for_pct() {
  awk -v p="$1" 'BEGIN{
    n=4;
    filled=int((p+0)/100*n + 0.5);
    if (filled>n) filled=n;
    if (filled<0) filled=0;
    s="";
    for(i=0;i<filled;i++) s=s "\xe2\x96\x88";
    for(i=filled;i<n;i++) s=s "\xe2\x96\x91";
    print s;
  }'
}

# Epoch seconds -> "15:10" when it lands today, "Fri 04:00" within the coming
# week, "Sep 19 04:00" beyond. A bare time on a reset days away reads as today.
fmt_reset() {
  ts="$1"
  case "$ts" in ''|*[!0-9]*) return ;; esac

  d() { date -d "@$1" "+$2" 2>/dev/null || date -r "$1" "+$2" 2>/dev/null; }

  now=$(date +%s)
  if [ "$(d "$ts" %Y%m%d)" = "$(d "$now" %Y%m%d)" ]; then
    d "$ts" %H:%M
  elif [ $((ts - now)) -lt 518400 ]; then
    d "$ts" '%a %H:%M'
  else
    d "$ts" '%b %-d %H:%M'
  fi
}

# "<hourglass> 85% (Sat 04:00)". The icon alone says which window this is, so
# no text label. Colour marks usage severity and nothing else, so it lands on
# the percentage alone -- tinting the reset time just restates the number.
usage_seg() {
  icon="$1"
  pct=$(to_int "$2")
  [ -z "$pct" ] && return
  col=$(color_for_pct "$pct")

  seg="${icon} ${col}${pct}%${RESET}"
  reset_at=$(fmt_reset "$3")
  [ -n "$reset_at" ] && seg="${seg} (${reset_at})"
  printf '%s' "$seg"
}

# Token count -> "1M", "200k". Non-numeric yields nothing.
fmt_tokens() {
  case "$1" in ''|*[!0-9]*) return ;; esac
  awk -v n="$1" 'BEGIN{
    if (n>=1000000) { v=n/1000000; u="M" } else if (n>=1000) { v=n/1000; u="k" } else { v=n; u="" }
    s=sprintf("%.1f", v); sub(/\.0$/, "", s); printf "%s%s", s, u;
  }'
}

cwd=$(echo "$input" | jq -r '.workspace.current_dir // empty')
dir=$(basename "$cwd")

# "(main*)" after the folder: branch neutral, a yellow * when tracked files are
# modified. Untracked files are ignored (-uno) so big repos stay fast; outside a
# repo the segment is simply absent. Detached HEAD shows the short hash.
git_out=""
if [ -n "$cwd" ] && branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null \
    || git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null); then
  dirty=""
  [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain -uno 2>/dev/null | head -n 1)" ] \
    && dirty="${YELLOW}*${RESET}"
  git_out=" (${branch}${dirty})"
fi

# "<robot> Opus 5.5 (high)". Effort is absent on models without it; drop the suffix.
model=$(echo "$input" | jq -r '.model.display_name // empty')
effort=$(echo "$input" | jq -r '.effort.level // empty')
model_out=""
if [ -n "$model" ]; then
  model_out="${ICON_MODEL} ${model}"
  # Parens stay neutral; only the level word carries the colour.
  [ -n "$effort" ] && model_out="${model_out} ($(color_for_effort "$effort")${effort}${RESET})"
  [ "$(echo "$input" | jq -r '.fast_mode // false')" = "true" ] && model_out="${model_out} ${ICON_FAST}"
fi

used_pct=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
ctx_size=$(echo "$input" | jq -r '.context_window.context_window_size // empty')
exceeds=$(echo "$input" | jq -r '.exceeds_200k_tokens // false')
# Tokens in context as of the last API call, output included so the count agrees
# with exceeds_200k_tokens, which turns it yellow. The window size is left out on
# purpose: used_percentage is not measured against it, so "37%/1M" misleads.
ctx_used=$(fmt_tokens "$(echo "$input" | jq -r '.context_window.current_usage // empty
  | if type == "object" then (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0) + (.output_tokens // 0) else empty end')")

ctx_out=""
ctx_pct=$(to_int "$used_pct")
if [ -n "$ctx_pct" ]; then
  col=$(color_for_pct "$ctx_pct")
  # The brackets stay neutral; the bar keeps its colour since it is the gauge.
  ctx_out="${ICON_CTX} [${col}$(bar_for_pct "$ctx_pct")${RESET}] ${col}${ctx_pct}%${RESET}"
  # Token count: green normally, yellow above 200k, red when the window is nearly
  # full (>= 80%). Without a count, fall back to a bare ">200k" so it is not lost.
  if   [ "$ctx_pct" -ge 80 ]; then tok_col="$RED"
  elif [ "$exceeds" = "true" ]; then tok_col="$YELLOW"
  else tok_col="$GREEN"
  fi
  if [ "$exceeds" = "true" ] || [ -n "$ctx_used" ]; then
    ctx_out="${ctx_out}·${tok_col}${ctx_used:->200k}${RESET}"
  fi
fi

five_out=$(usage_seg "$ICON_5H" \
  "$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')" \
  "$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')")

week_out=$(usage_seg "$ICON_7D" \
  "$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty')" \
  "$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // empty')")

# Prompt cache, as Claude Code reports it: "<flame> 60m·94%" is minutes until the
# cache expires and the share of input tokens served from it. The timer turns
# yellow in its last quarter. A cache miss in the last 15 minutes adds its cause
# in yellow, so a sudden slow or costly turn explains itself. Absent until the
# first API call has shown caching, so a fresh session shows nothing.
# last_miss_cause is an object, {"causes":["messages_rewritten",...]}: show the
# first cause in words, plus "+N" for the rest. A plain string works too.
# Fields are split on \x1f, not tab: read collapses runs of tabs, so an empty
# field would shift the later ones (a timestamp then shows up as the hit ratio).
cache_out=""
IFS=$'\x1f' read -r pc_seen pc_exp pc_ttl pc_ratio pc_miss_at pc_cause < <(echo "$input" | jq -r '
  .prompt_cache // {} | [
    (.caching_observed // false), (.expires_at // ""), (.ttl // ""),
    (.hit_ratio // ""), (.last_miss_at // ""), (.last_miss_cause
      | if type == "object" then (.causes // []) else [. // empty] end
      | if length == 0 then "" else
          (.[0] | tostring | gsub("_"; " ")) + (if length > 1 then " +\(length - 1)" else "" end)
        end)
  ] | map(tostring) | join("\u001f")' 2>/dev/null)

# "1h" / "5m" / "30s" -> seconds; anything else falls back to 5 minutes.
ttl_secs() {
  case "$1" in
    *h) printf '%s' $(( ${1%h} * 3600 )) ;;
    *m) printf '%s' $(( ${1%m} * 60 )) ;;
    *s) printf '%s' "${1%s}" ;;
    *)  printf '300' ;;
  esac
}

if [ "$pc_seen" = "true" ] && [ -n "$pc_exp" ]; then
  now=$(date +%s)
  left=$(( pc_exp - now ))
  if [ "$left" -gt 0 ]; then
    ttl=$(ttl_secs "$pc_ttl" 2>/dev/null || echo 300)
    mins=$(( (left + 59) / 60 ))
    col="$GREEN"
    [ "$left" -lt $(( ttl / 4 )) ] && col="$YELLOW"
    cache_out="${ICON_CACHE} ${col}${mins}m${RESET}"
    hit_sep="·"
  else
    # The snowflake alone says the cache expired; no timer to join with "·".
    # Cyan so it is not mistaken for the flame at a glance.
    cache_out="${CYAN}${ICON_COLD}${RESET}"
    hit_sep=" "
  fi

  hit=$(awk -v r="$pc_ratio" 'BEGIN{ if (r ~ /^[0-9.]+$/) printf "%d", r*100 + 0.5 }')
  # Hit ratio: >=70% green, 40-69% yellow, <40% red.
  if [ -n "$hit" ]; then
    if   [ "$hit" -ge 70 ]; then col="$GREEN"
    elif [ "$hit" -ge 40 ]; then col="$YELLOW"
    else col="$RED"
    fi
    cache_out="${cache_out}${hit_sep}${col}${hit}%${RESET}"
  fi

  # last_miss_at may be epoch seconds or ISO-8601; accept either.
  miss_ts=""
  case "$pc_miss_at" in
    '') ;;
    *[!0-9]*) miss_ts=$(date -d "$pc_miss_at" +%s 2>/dev/null) ;;
    *) miss_ts="$pc_miss_at" ;;
  esac
  if [ -n "$miss_ts" ] && [ -n "$pc_cause" ] && [ $(( now - miss_ts )) -lt 900 ]; then
    cache_out="${cache_out} ${YELLOW}miss: ${pc_cause:0:32}${RESET}"
  fi
fi

# Lines changed this session: "+120 -34", green and red like a diff. Hidden
# while both are zero so a fresh session stays quiet.
lines_out=""
read -r added removed < <(echo "$input" | jq -r '[(.cost.total_lines_added // 0), (.cost.total_lines_removed // 0)] | map(tostring) | join(" ")' 2>/dev/null)
case "${added}${removed}" in ''|*[!0-9]*) ;; *)
  if [ "$added" -gt 0 ] || [ "$removed" -gt 0 ]; then
    lines_out="${GREEN}+${added}${RESET} ${DIFF_RED}-${removed}${RESET}"
  fi ;;
esac

# Left group: where/what/context. Right group: account rate limits.
left=()
[ -n "$dir" ] && left+=("${ICON_DIR} ${BOLD}${dir}${RESET}${git_out}")
[ -n "$model_out" ] && left+=("$model_out")
[ -n "$ctx_out" ] && left+=("$ctx_out")
[ -n "$cache_out" ] && left+=("$cache_out")
[ -n "$lines_out" ] && left+=("$lines_out")
right=()
[ -n "$five_out" ] && right+=("$five_out")
[ -n "$week_out" ] && right+=("$week_out")

join() {
  local out="" p
  for p in "$@"; do
    if [ -z "$out" ]; then out="$p"; else out="${out} | ${p}"; fi
  done
  printf '%s' "$out"
}

# Display width in terminal cells: strip ANSI escapes, then count characters
# (Nerd Font icons are single-width, so they need no correction).
vis_width() {
  local s
  s=$(printf '%s' "$1" | sed $'s/\033\[[0-9;]*m//g')
  LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ "$s"
}

l=$(join "${left[@]}")
r=$(join "${right[@]}")

# Claude Code sets COLUMNS to the terminal width, but indents the line 2 cols
# and truncates with "…" on overflow. The margin covers that; tune if needed.
MARGIN=4
width=$(( ${COLUMNS:-0} - MARGIN ))

if [ -z "$r" ]; then
  out="$l"
elif [ -z "$l" ]; then
  out="$r"
else
  gap=$(( width - $(vis_width "$l") - $(vis_width "$r") ))
  if [ "$gap" -ge 3 ]; then
    out="${l}$(printf '%*s' "$gap" '')${r}"
  else
    # Too narrow (or width unknown): fall back to the plain joined line.
    out="${l} | ${r}"
  fi
fi

printf '%s\n' "$out"
