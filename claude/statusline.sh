#!/usr/bin/env bash
# C numerics so printf parses "42.5" (a comma-decimal locale rejects it and
# truncates); C time so reset days read "Sat", not the locale's "sam.".
export LC_NUMERIC=C
export LC_TIME=C
IFS= read -r -d '' input || true
[ -z "$input" ] && exit 0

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

BARS=('░░░░' '█░░░' '██░░' '███░' '████')

color_for_pct() {
  if   [ "$1" -ge 80 ] 2>/dev/null; then _col="$RED"
  elif [ "$1" -ge 50 ] 2>/dev/null; then _col="$YELLOW"
  else _col="$GREEN"
  fi
}

# Same palette as the /effort picker. Unknown levels stay uncoloured.
color_for_effort() {
  case "$1" in
    low)    _ecol="$AMBER" ;;
    medium) _ecol="$GREEN" ;;
    high)   _ecol="$INDIGO" ;;
    xhigh)  _ecol="$VIOLET" ;;
    max)    _ecol="$MAGENTA" ;;
    *)      _ecol="" ;;
  esac
}

bar_for_pct() {
  local p="$1" filled
  filled=$(( (p * 4 + 50) / 100 ))
  [ "$filled" -gt 4 ] && filled=4
  [ "$filled" -lt 0 ] && filled=0
  _bar="${BARS[$filled]}"
}

# Epoch seconds -> "15:10" when it lands today, "Fri 04:00" within the coming
# week, "Sep 19 04:00" beyond. A bare time on a reset days away reads as today.
# Pure Bash printf %(...)T (no date forks).
fmt_reset() {
  local ts="$1" ts_day now_day
  _reset_at=""
  case "$ts" in ''|*[!0-9]*) return ;; esac

  printf -v ts_day '%(%Y%m%d)T' "$ts"
  printf -v now_day '%(%Y%m%d)T' "$NOW"
  if [ "$ts_day" = "$now_day" ]; then
    printf -v _reset_at '%(%H:%M)T' "$ts"
  elif [ $((ts - NOW)) -lt 518400 ]; then
    printf -v _reset_at '%(%a %H:%M)T' "$ts"
  else
    printf -v _reset_at '%(%b %-d %H:%M)T' "$ts"
  fi
}

# "<hourglass> 85% (Sat 04:00)". The icon alone says which window this is, so
# no text label. Colour marks usage severity and nothing else, so it lands on
# the percentage alone -- tinting the reset time just restates the number.
usage_seg() {
  local icon="$1" pct="$2" reset_ts="$3"
  _seg=""
  [ -z "$pct" ] && return
  color_for_pct "$pct"

  _seg="${icon} ${_col}${pct}%${RESET}"
  fmt_reset "$reset_ts"
  [ -n "$_reset_at" ] && _seg="${_seg} (${_reset_at})"
}

git_dirty_mark() {
  local dir_path="$1" out rc
  _dirty=""
  out=$(timeout 0.5 git -C "$dir_path" --no-optional-locks status --porcelain -uno 2>/dev/null)
  rc=$?
  if [ "$rc" -eq 124 ]; then
    _dirty="${YELLOW}?${RESET}"
  elif [ "$rc" -eq 0 ] && [ -n "$out" ]; then
    _dirty="${YELLOW}*${RESET}"
  fi
}

printf -v NOW '%(%s)T' -1

# Single jq pass for all fields and formatting (replaces 14 jq calls + 3 awk calls).
readarray -t f < <(jq -r '
  def clean: tostring | gsub("[\r\n]"; " ");
  def round_pos_int:
    if (type == "number" and . >= 0) then ((. + 0.5) | floor)
    elif (type == "string" and test("^[0-9]+(\\.[0-9]+)?$")) then (((tonumber) + 0.5) | floor)
    else "" end;
  def fmt_tok:
    if (type == "number" and . >= 0) then
      (if . >= 1000000 then {v: (. / 1000000), u: "M"}
       elif . >= 1000 then {v: (. / 1000), u: "k"}
       else {v: ., u: ""} end)
      | (((.v * 10 + 0.5) | floor) / 10 | tostring | sub("\\.0$"; "")) + .u
    else "" end;
  def parse_iso:
    if (type == "string" and length > 0) then
      if test("^[0-9]+$") then .
      else (
        sub("\\.[0-9]+"; "")
        | if test("[zZ]$") then ((sub("[zZ]$"; "Z") | fromdateiso8601?) // "")
          elif test("[+-][0-9]{2}:?[0-9]{2}$") then
            (capture("^(?<base>.+)(?<sign>[+-])(?<hh>[0-9]{2}):?(?<mm>[0-9]{2})$")
             | ((.base + "Z") | fromdateiso8601?) as $t
             | if $t == null then ""
               else ($t + ((if .sign == "+" then -1 else 1 end) * ((.hh | tonumber) * 3600 + (.mm | tonumber) * 60)))
               end)
          else "" end
      ) end
    elif (type == "number") then (floor | tostring)
    else "" end;

  ((.prompt_cache? | objects) // {}) as $pc
  | (.context_window.current_usage? | if type == "object" then . else null end) as $cu
  | (if $cu != null
     then (($cu.input_tokens? | numbers) // 0)
        + (($cu.cache_creation_input_tokens? | numbers) // 0)
        + (($cu.cache_read_input_tokens? | numbers) // 0)
        + (($cu.output_tokens? | numbers) // 0)
     else null end) as $ctx_tot
  | [
      (.workspace.current_dir? // ""),
      (.model.display_name? // ""),
      (.effort.level? // ""),
      (.fast_mode? // false),
      ((.context_window.used_percentage? // null) | round_pos_int),
      (.exceeds_200k_tokens? // false),
      ($ctx_tot | fmt_tok),
      ((.rate_limits.five_hour.used_percentage? // null) | round_pos_int),
      ((.rate_limits.five_hour.resets_at? // null) | parse_iso),
      ((.rate_limits.seven_day.used_percentage? // null) | round_pos_int),
      ((.rate_limits.seven_day.resets_at? // null) | parse_iso),
      ($pc.caching_observed? // false),
      ($pc.expires_at? // ""),
      ($pc.ttl? // ""),
      (($pc.hit_ratio? // null) | if (type == "number") then ((. * 100 + 0.5) | floor)
                       elif (type == "string" and test("^[0-9.]+$")) then (((tonumber) * 100 + 0.5) | floor)
                       else "" end),
      ($pc.last_miss_at? // ""),
      (($pc.last_miss_at? // null) | parse_iso),
      ($pc.last_miss_cause?
        | if type == "object" then ((.causes? | arrays) // []) else [. // empty] end
        | if length == 0 then "" else
            (.[0] | tostring | gsub("_"; " ")) + (if length > 1 then " +\(length - 1)" else "" end)
          end),
      (.cost.total_lines_added? // 0),
      (.cost.total_lines_removed? // 0)
    ] | .[] | clean
' <<< "$input" 2>/dev/null)

[ "${#f[@]}" -lt 20 ] && exit 0

cwd="${f[0]}"
model="${f[1]}"
effort="${f[2]}"
fast_mode="${f[3]}"
ctx_pct="${f[4]}"
exceeds="${f[5]}"
ctx_used="${f[6]}"
five_pct="${f[7]}"
five_reset="${f[8]}"
week_pct="${f[9]}"
week_reset="${f[10]}"
pc_seen="${f[11]}"
pc_exp="${f[12]}"
pc_ttl="${f[13]}"
pc_hit="${f[14]}"
pc_miss_at="${f[15]}"
pc_miss_ep="${f[16]}"
pc_cause="${f[17]}"
added="${f[18]}"
removed="${f[19]}"

dir=""
if [ -n "$cwd" ]; then
  dir="${cwd%/}"
  dir="${dir##*/}"
  [ -z "$dir" ] && dir="/"
fi

# "(main*)" after the folder: branch neutral, a yellow * when tracked files are
# modified. Untracked files are ignored so big repos stay fast; outside a repo
# the segment is simply absent. Detached HEAD shows the short hash.
git_out=""
if [ -n "$cwd" ]; then
  branch=""
  if [ -O "${cwd}/.git" ] && [ -f "${cwd}/.git/HEAD" ] \
      && IFS= read -r _head_line < "${cwd}/.git/HEAD" 2>/dev/null \
      && [[ "$_head_line" == "ref: refs/heads/"* ]]; then
    _cand="${_head_line#ref: refs/heads/}"
    [ -n "$_cand" ] && [ "$_cand" != ".invalid" ] && branch="$_cand"
  fi
  if [ -z "$branch" ]; then
    branch=$(timeout 0.5 git -C "$cwd" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null \
      || timeout 0.5 git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null) || branch=""
  fi
  if [ -n "$branch" ]; then
    git_dirty_mark "$cwd"
    git_out=" (${branch}${_dirty})"
  fi
fi

# "<robot> Opus 5.5 (high)". Effort is absent on models without it; drop the suffix.
model_out=""
if [ -n "$model" ]; then
  model_out="${ICON_MODEL} ${model}"
  # Parens stay neutral; only the level word carries the colour.
  if [ -n "$effort" ]; then
    color_for_effort "$effort"
    model_out="${model_out} (${_ecol}${effort}${RESET})"
  fi
  [ "$fast_mode" = "true" ] && model_out="${model_out} ${ICON_FAST}"
fi

# Tokens in context as of the last API call, output included so the count agrees
# with exceeds_200k_tokens, which turns it yellow. The window size is left out on
# purpose: used_percentage is not measured against it, so "37%/1M" misleads.
ctx_out=""
if [ -n "$ctx_pct" ]; then
  color_for_pct "$ctx_pct"
  bar_for_pct "$ctx_pct"
  # The brackets stay neutral; the bar keeps its colour since it is the gauge.
  ctx_out="${ICON_CTX} [${_col}${_bar}${RESET}] ${_col}${ctx_pct}%${RESET}"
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

usage_seg "$ICON_5H" "$five_pct" "$five_reset"; five_out="$_seg"
usage_seg "$ICON_7D" "$week_pct" "$week_reset"; week_out="$_seg"

# Prompt cache, as Claude Code reports it: "<flame> 60m·94%" is minutes until the
# cache expires and the share of input tokens served from it. The timer turns
# yellow in its last quarter. A cache miss in the last 15 minutes adds its cause
# in yellow, so a sudden slow or costly turn explains itself. Absent until the
# first API call has shown caching, so a fresh session shows nothing.
# last_miss_cause is an object, {"causes":["messages_rewritten",...]}: show the
# first cause in words, plus "+N" for the rest. A plain string works too.
ttl_secs() {
  case "$1" in
    *h) _ttl=$(( ${1%h} * 3600 )) ;;
    *m) _ttl=$(( ${1%m} * 60 )) ;;
    *s) _ttl="${1%s}" ;;
    *)  _ttl=300 ;;
  esac
}

cache_out=""
if [ "$pc_seen" = "true" ] && [ -n "$pc_exp" ]; then
  case "$pc_exp" in ''|*[!0-9]*) pc_exp="" ;; esac
fi
if [ "$pc_seen" = "true" ] && [ -n "$pc_exp" ]; then
  left=$(( pc_exp - NOW ))
  if [ "$left" -gt 0 ]; then
    ttl_secs "$pc_ttl" 2>/dev/null || _ttl=300
    mins=$(( (left + 59) / 60 ))
    col="$GREEN"
    [ "$left" -lt $(( _ttl / 4 )) ] && col="$YELLOW"
    cache_out="${ICON_CACHE} ${col}${mins}m${RESET}"
    hit_sep="·"
  else
    # The snowflake alone says the cache expired; no timer to join with "·".
    # Cyan so it is not mistaken for the flame at a glance.
    cache_out="${CYAN}${ICON_COLD}${RESET}"
    hit_sep=" "
  fi

  # Hit ratio: >=70% green, 40-69% yellow, <40% red.
  if [ -n "$pc_hit" ]; then
    if   [ "$pc_hit" -ge 70 ]; then col="$GREEN"
    elif [ "$pc_hit" -ge 40 ]; then col="$YELLOW"
    else col="$RED"
    fi
    cache_out="${cache_out}${hit_sep}${col}${pc_hit}%${RESET}"
  fi

  # last_miss_at may be epoch seconds or ISO-8601; accept either.
  miss_ts="$pc_miss_ep"
  if [ -z "$miss_ts" ] && [ -n "$pc_miss_at" ]; then
    case "$pc_miss_at" in
      *[!0-9]*) miss_ts=$(date -d "$pc_miss_at" +%s 2>/dev/null || true) ;;
      *) miss_ts="$pc_miss_at" ;;
    esac
  fi
  if [ -n "$miss_ts" ] && [ -n "$pc_cause" ] && [ $(( NOW - miss_ts )) -lt 900 ]; then
    cache_out="${cache_out} ${YELLOW}miss: ${pc_cause:0:32}${RESET}"
  fi
fi

# Lines changed this session: "+120 -34", green and red like a diff. Hidden
# while both are zero so a fresh session stays quiet.
lines_out=""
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
  _joined="$out"
}

# Display width in terminal cells: strip ANSI escapes in pure Bash, then count
# UTF-8 characters (Nerd Font icons are single-width, so they need no correction).
vis_width() {
  local s="$1"
  local re_sgr=$'\033\\[[0-9;]*m'
  while [[ "$s" =~ $re_sgr ]]; do
    s="${s//"${BASH_REMATCH[0]}"/}"
  done
  local LC_ALL=C.UTF-8
  _vis_w="${#s}"
}

join "${left[@]}"; l="$_joined"
join "${right[@]}"; r="$_joined"

# Claude Code sets COLUMNS to the terminal width, but indents the line 2 cols
# and truncates with "…" on overflow. The margin covers that; tune if needed.
MARGIN=4
width=$(( ${COLUMNS:-0} - MARGIN ))

if [ -z "$r" ]; then
  out="$l"
elif [ -z "$l" ]; then
  out="$r"
else
  vis_width "$l"; lw="$_vis_w"
  vis_width "$r"; rw="$_vis_w"
  gap=$(( width - lw - rw ))
  if [ "$gap" -ge 3 ]; then
    printf -v pad '%*s' "$gap" ''
    out="${l}${pad}${r}"
  else
    # Too narrow (or width unknown): fall back to the plain joined line.
    out="${l} | ${r}"
  fi
fi

printf '%s\n' "$out"
