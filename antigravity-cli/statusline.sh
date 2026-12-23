#!/usr/bin/env bash
# Antigravity CLI (agy) custom status line, ported from ~/.claude/statusline.sh
# with agy-specific state, mode, parallel work, cost, and quota fields.

export LC_NUMERIC=C
export LC_TIME=C
input=$(cat)
[ -z "$input" ] && exit 0

# Standard ANSI indices only: terminal themes remap these to fit their
# background, so they stay legible on both light and dark. No dim attribute.
# Escapes are real ESC bytes here, so everything downstream is plain string work.
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RED=$'\033[1;31m'
MAGENTA=$'\033[1;35m'
CYAN=$'\033[36m'
AMBER=$'\033[33m'
INDIGO=$'\033[34m'
VIOLET=$'\033[38;5;91m'
BOLD=$'\033[1m'
UNDERLINE=$'\033[4m'
RESET=$'\033[0m'
OSC8_OPEN=$'\033]8;;'
OSC8_ST=$'\033\\'

# Single-width Nerd Font glyphs (Octicons + FA/MD, verified in Monaspace Neon NF).
ICON_DIR=''
ICON_BRANCH=''
ICON_PR=''
ICON_MODEL='󱙺'
ICON_CTX=''
ICON_5H=''
ICON_7D=''
ICON_CACHE=''
ICON_SANDBOX=''
ICON_BELL=''
ICON_SUB=''
ICON_BG=''
ICON_ART=''
ICON_QUEUE=''

to_int() {
  case "$1" in ''|*[!0-9.-]*) return ;; esac
  printf '%.0f' "$1" 2>/dev/null
}

color_for_pct() {
  if   [ "$1" -ge 80 ] 2>/dev/null; then printf '%s' "$RED"
  elif [ "$1" -ge 50 ] 2>/dev/null; then printf '%s' "$YELLOW"
  else printf '%s' "$GREEN"
  fi
}

color_for_effort() {
  case "$1" in
    low)         printf '%s' "$AMBER" ;;
    medium)      printf '%s' "$GREEN" ;;
    high)        printf '%s' "$INDIGO" ;;
    xhigh|extra) printf '%s' "$VIOLET" ;;
    max)         printf '%s' "$MAGENTA" ;;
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
# week, "Sep 19 04:00" beyond.
fmt_reset() {
  local ts="$1" now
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

# Token count -> "1M", "200k". Non-numeric yields nothing.
fmt_tokens() {
  case "$1" in ''|*[!0-9]*) return ;; esac
  awk -v n="$1" 'BEGIN{
    if (n>=1000000) { v=n/1000000; u="M" } else if (n>=1000) { v=n/1000; u="k" } else { v=n; u="" }
    s=sprintf("%.1f", v); sub(/\.0$/, "", s); printf "%s%s", s, u;
  }'
}

# Parse ISO-8601 or epoch string to epoch seconds; fallback to now + offset.
parse_reset_ts() {
  local iso="$1" secs="$2" ts=""
  if [ -n "$iso" ]; then
    case "$iso" in
      *[!0-9]*) ts=$(date -d "$iso" +%s 2>/dev/null || true) ;;
      *) ts="$iso" ;;
    esac
  fi
  if [ -z "$ts" ] && [ -n "$secs" ]; then
    case "$secs" in ''|*[!0-9]*) ;; *)
      [ "$secs" -gt 0 ] && ts=$(( $(date +%s) + secs )) ;;
    esac
  fi
  printf '%s' "$ts"
}

# Single jq pass for all scalar fields (one line per field; empty stays empty).
readarray -t f < <(printf '%s' "$input" | jq -r '
  def clean: tostring | gsub("[\r\n]"; " ");
  [
    (.workspace.current_dir // .cwd // ""),
    (.vcs.type // ""),
    (.vcs.branch // ""),
    (if (.vcs | type) == "object" and (.vcs | has("dirty")) then .vcs.dirty else "" end),
    (.model.display_name // .model.id // ""),
    (.model.effort // ""),
    (.context_window.used_percentage // ""),
    (.exceeds_200k_tokens // false),
    (if (.context_window.current_usage | type) == "object"
     then (.context_window.current_usage.input_tokens // 0)
        + (.context_window.current_usage.cache_creation_input_tokens // 0)
        + (.context_window.current_usage.cache_read_input_tokens // 0)
     else "" end),
    (if (.context_window.current_usage | type) == "object"
     then (.context_window.current_usage.input_tokens // 0)
        + (.context_window.current_usage.cache_creation_input_tokens // 0)
        + (.context_window.current_usage.cache_read_input_tokens // 0)
        + (.context_window.current_usage.output_tokens // 0)
     else "" end),
    (if (.context_window.current_usage | type) == "object"
     then (.context_window.current_usage.cache_read_input_tokens // 0)
     else "" end),
    (.agent_state // ""),
    (.cycle_mode // ""),
    (if (.sandbox | type) == "object" and (.sandbox | has("enabled")) then .sandbox.enabled else "" end),
    (.vim.mode // ""),
    (if (.subagents | type) == "array"
     then ([.subagents[] | select(.status == "running")] | length)
     else 0 end),
    (.task_count // 0),
    (.artifact_count // 0),
    (.pending_input_count // 0),
    (.tool_confirmation_pending // false),
    (.cost.total_usd // ""),
    (.cost.estimated // false),
    (.terminal_width // 0)
  ] | .[] | clean
' 2>/dev/null)

[ "${#f[@]}" -lt 23 ] && exit 0

cwd="${f[0]}"
vcs_type="${f[1]}"
vcs_branch="${f[2]}"
vcs_dirty="${f[3]}"
model="${f[4]}"
effort="${f[5]}"
used_pct="${f[6]}"
exceeds="${f[7]}"
ctx_in_raw="${f[8]}"
ctx_total_raw="${f[9]}"
cache_read_raw="${f[10]}"
agent_state="${f[11]}"
cycle_mode="${f[12]}"
sandbox_enabled="${f[13]}"
vim_mode="${f[14]}"
subagents_running="${f[15]}"
task_count="${f[16]}"
artifact_count="${f[17]}"
pending_inputs="${f[18]}"
confirm_pending="${f[19]}"
cost_usd="${f[20]}"
cost_estimated="${f[21]}"
term_width="${f[22]}"

# Read agy settings once to avoid duplicating fields agy already renders:
# - stack_with_default: built-in status line renders model/effort, cycle_mode,
#   and usageIndicators "quota" / "reset" (weekly).
# - usageIndicators "context": rendered on the bottom prompt divider regardless
#   of stack_with_default.
stacked=false
hide_ctx_pct=false
hide_weekly_pct=false
hide_weekly_reset=false
settings_file="${AGY_SETTINGS_FILE:-${HOME}/.gemini/antigravity-cli/settings.json}"
if [ -r "$settings_file" ]; then
  readarray -t cfg < <(jq -r '
    (.usageIndicators | if type == "array" then . else [] end) as $ui
    | [
        (.statusLine.stack_with_default == true),
        ($ui | index("context") != null),
        ($ui | index("quota") != null),
        ($ui | index("reset") != null)
      ] | .[]
  ' "$settings_file" 2>/dev/null)
  if [ "${#cfg[@]}" -ge 4 ]; then
    [ "${cfg[0]}" = "true" ] && stacked=true
    [ "${cfg[1]}" = "true" ] && hide_ctx_pct=true
    if [ "$stacked" = "true" ]; then
      [ "${cfg[2]}" = "true" ] && hide_weekly_pct=true
      [ "${cfg[3]}" = "true" ] && hide_weekly_reset=true
    fi
  fi
fi

dir=""
[ -n "$cwd" ] && dir=$(basename "$cwd")

# Branch (or short detached HEAD) when in a git repo; otherwise fall back to
# the folder name. Prefer payload vcs.branch/dirty, else fast git -C (-uno).
git_label=""
git_branch=""
if [ -n "$vcs_branch" ]; then
  git_branch="$vcs_branch"
  dirty=""
  [ "$vcs_dirty" = "true" ] && dirty="${YELLOW}*${RESET}"
  git_label="${BOLD}${vcs_branch}${RESET}${dirty}"
elif [ -n "$cwd" ] && { [ -z "$vcs_type" ] || [ "$vcs_type" = "git" ]; }; then
  if branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null); then
    git_branch="$branch"
    dirty=""
    [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain -uno 2>/dev/null | head -n 1)" ] \
      && dirty="${YELLOW}*${RESET}"
    git_label="${BOLD}${branch}${RESET}${dirty}"
  elif branch=$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null); then
    dirty=""
    [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain -uno 2>/dev/null | head -n 1)" ] \
      && dirty="${YELLOW}*${RESET}"
    git_label="${BOLD}${branch}${RESET}${dirty}"
  fi
fi

# Open MR (!123 via glab) or PR (#123 via gh) for the current branch, shown as
# a clickable OSC 8 link in the left group after cost (clear of Ghostty's
# bottom-left URL preview overlay). Cached per (repo, branch) with stale-while-
# revalidate so renders never block on network calls after the first lookup.
PR_CACHE_TTL=60
pr_label=""
pr_url=""

pr_remote_host() {
  local u="$1"
  u="${u#*://}"
  u="${u%%/*}"
  u="${u#*@}"
  u="${u%%:*}"
  printf '%s' "$u" | tr '[:upper:]' '[:lower:]'
}

pr_detect_forge() {
  local dir_path="$1" branch="$2" remote url host host_re gh_cfg glab_cfg
  remote=$(git -C "$dir_path" --no-optional-locks config --get "branch.${branch}.remote" 2>/dev/null)
  [ -z "$remote" ] && remote="origin"
  url=$(git -C "$dir_path" --no-optional-locks remote get-url "$remote" 2>/dev/null)
  if [ -z "$url" ]; then
    remote=$(git -C "$dir_path" --no-optional-locks remote 2>/dev/null | head -n 1)
    [ -n "$remote" ] && url=$(git -C "$dir_path" --no-optional-locks remote get-url "$remote" 2>/dev/null)
  fi
  [ -z "$url" ] && return

  host=$(pr_remote_host "$url")
  [ -z "$host" ] && return
  host_re=$(printf '%s' "$host" | sed 's/[.[\*^$()+?{|]/\\&/g')

  gh_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/gh/hosts.yml"
  if [[ "$host" == "github.com" || "$host" == *.github.com ]] \
      || { [ -r "$gh_cfg" ] && grep -qiE "^[[:space:]]*${host_re}:" "$gh_cfg" 2>/dev/null; }; then
    command -v gh >/dev/null 2>&1 && printf 'gh'
    return
  fi

  glab_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/glab-cli/config.yml"
  if [[ "$host" == *gitlab* ]] \
      || { [ -r "$glab_cfg" ] && grep -qiE "^([[:space:]]*host:[[:space:]]*|[[:space:]]+)${host_re}(:|[[:space:]]*$)" "$glab_cfg" 2>/dev/null; }; then
    command -v glab >/dev/null 2>&1 && printf 'glab'
    return
  fi
}

pr_fetch() {
  local dir_path="$1" forge="$2" secs="$3" raw="" num="" url=""
  case "$forge" in
    glab)
      raw=$(cd "$dir_path" && GLAB_CHECK_UPDATE=false GLAB_NO_PROMPT=1 \
        timeout "$secs" glab mr view --output json \
        --jq 'select(.state == "opened") | [(.iid // empty | tostring), (.web_url // "")] | @tsv' \
        </dev/null 2>/dev/null) || raw=""
      IFS=$'\t' read -r num url <<< "$raw"
      url="${url%$'\r'}"
      case "$num" in ''|*[!0-9]*) return ;; esac
      case "$url" in http://*|https://*) ;; *) url="" ;; esac
      printf '!%s\t%s' "$num" "$url"
      ;;
    gh)
      raw=$(cd "$dir_path" && GH_PROMPT_DISABLED=1 \
        timeout "$secs" gh pr view --json number,state,url \
        --jq 'select(.state == "OPEN") | [(.number // empty | tostring), (.url // "")] | @tsv' \
        </dev/null 2>/dev/null) || raw=""
      IFS=$'\t' read -r num url <<< "$raw"
      url="${url%$'\r'}"
      case "$num" in ''|*[!0-9]*) return ;; esac
      case "$url" in http://*|https://*) ;; *) url="" ;; esac
      printf '#%s\t%s' "$num" "$url"
      ;;
  esac
}

pr_resolve() {
  local dir_path="$1" branch="$2" repo_root forge cache_dir cache_key cache_file lock_file
  local now mtime lmtime age refresh val tmp

  repo_root=$(git -C "$dir_path" --no-optional-locks rev-parse --show-toplevel 2>/dev/null) || return
  [ -z "$repo_root" ] && return
  forge=$(pr_detect_forge "$dir_path" "$branch")
  [ -z "$forge" ] && return

  cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/agy-statusline"
  if ! mkdir -p "$cache_dir" 2>/dev/null || [ ! -w "$cache_dir" ]; then
    cache_dir="/tmp/agy-statusline-$(id -u)"
    mkdir -p "$cache_dir" 2>/dev/null || cache_dir=""
  fi
  if [ -z "$cache_dir" ] || [ ! -w "$cache_dir" ]; then
    IFS=$'\t' read -r pr_label pr_url <<< "$(pr_fetch "$dir_path" "$forge" 2)"
    return
  fi

  cache_key=$(printf '%s\n%s' "$repo_root" "$branch" | sha256sum 2>/dev/null | cut -c1-16)
  [ -z "$cache_key" ] && cache_key=$(printf '%s\n%s' "$repo_root" "$branch" | cksum | awk '{print $1 "-" $2}')
  cache_file="${cache_dir}/pr2-${cache_key}"
  lock_file="${cache_file}.lock"

  if [ -f "$cache_file" ]; then
    IFS=$'\t' read -r pr_label pr_url < "$cache_file" || { pr_label=""; pr_url=""; }
    mtime=$(stat -c %Y "$cache_file" 2>/dev/null || stat -f %m "$cache_file" 2>/dev/null || echo 0)
    now=$(date +%s)
    age=$(( now - mtime ))
    if [ "$age" -ge "$PR_CACHE_TTL" ]; then
      refresh=0
      if [ ! -e "$lock_file" ]; then
        refresh=1
      else
        lmtime=$(stat -c %Y "$lock_file" 2>/dev/null || stat -f %m "$lock_file" 2>/dev/null || echo 0)
        [ $(( now - lmtime )) -ge 30 ] && refresh=1
      fi
      if [ "$refresh" -eq 1 ]; then
        (
          trap 'rm -f "$lock_file"' EXIT
          : > "$lock_file"
          val=$(pr_fetch "$dir_path" "$forge" 5)
          tmp="${cache_file}.tmp.$$"
          printf '%s\n' "$val" > "$tmp" && mv -f "$tmp" "$cache_file"
        ) </dev/null >/dev/null 2>&1 &
      fi
    fi
  else
    val=$(pr_fetch "$dir_path" "$forge" 2)
    IFS=$'\t' read -r pr_label pr_url <<< "$val"
    tmp="${cache_file}.tmp.$$"
    printf '%s\n' "$val" > "$tmp" 2>/dev/null && mv -f "$tmp" "$cache_file" 2>/dev/null || rm -f "$tmp"
  fi
}

if [ -n "$git_branch" ] && [ "$git_branch" != "HEAD" ] \
    && [ -n "$cwd" ] && { [ -z "$vcs_type" ] || [ "$vcs_type" = "git" ]; }; then
  pr_resolve "$cwd" "$git_branch"
fi

# Strip trailing effort suffix from agy display_name (e.g. "Gemini 4 Neon (High)")
# so we can render it once; $model is also used below for quota bucket matching.
effort_lc=$(printf '%s' "$effort" | tr '[:upper:]' '[:lower:]')
if [ -n "$model" ] && [[ "$model" =~ ^(.*)[[:space:]]\(([Ll]ow|[Mm]edium|[Hh]igh|[Xx][Hh]igh|[Ee]xtra|[Mm]ax)\)$ ]]; then
  model="${BASH_REMATCH[1]}"
  [ -z "$effort_lc" ] && effort_lc=$(printf '%s' "${BASH_REMATCH[2]}" | tr '[:upper:]' '[:lower:]')
fi

# Consistent slot between folder/MR and context:
# - stacked:     "🛡️ sandboxed" (only when sandboxed)
# - non-stacked: "🛡️ auto · Gemini 4 Neon (high)" (shield + cycle_mode left of model)
model_out=""
if [ "$stacked" = "true" ]; then
  [ "$sandbox_enabled" = "true" ] && model_out="${ICON_SANDBOX} ${GREEN}sandboxed${RESET}"
else
  model_parts=()
  mode_badge=""
  case "$cycle_mode" in
    plan)         mode_badge="${INDIGO}plan${RESET}" ;;
    accept-edits) mode_badge="${YELLOW}accept-edits${RESET}" ;;
    auto)         mode_badge="${GREEN}auto${RESET}" ;;
  esac
  if [ "$sandbox_enabled" = "true" ]; then
    if [ -n "$mode_badge" ]; then
      model_parts+=("${ICON_SANDBOX} ${mode_badge}")
    else
      model_parts+=("${ICON_SANDBOX}")
    fi
  elif [ -n "$mode_badge" ]; then
    model_parts+=("$mode_badge")
  fi
  if [ -n "$model" ]; then
    model_str="$model"
    if [ -n "$effort_lc" ]; then
      ecol=$(color_for_effort "$effort_lc")
      if [ -n "$ecol" ]; then
        model_str="${model_str} (${ecol}${effort_lc}${RESET})"
      else
        model_str="${model_str} (${effort_lc})"
      fi
    fi
    model_parts+=("$model_str")
  fi
  for p in "${model_parts[@]}"; do
    if [ -z "$model_out" ]; then model_out="$p"; else model_out="${model_out} · ${p}"; fi
  done
fi

# " [██░░] 42%·84k" (or " 84k" when agy's context indicator already shows %).
# Includes last-turn output tokens so the displayed count aligns with
# exceeds_200k_tokens. Token count: green normally, yellow above 200k, red when
# close to the auto-compaction ceiling (used_percentage >= 80).
ctx_out=""
ctx_used=$(fmt_tokens "$ctx_total_raw")
ctx_pct=$(to_int "$used_pct")
if [ -n "$ctx_pct" ] && [ "$ctx_pct" -ge 80 ] 2>/dev/null; then
  tok_col="$RED"
elif [ "$exceeds" = "true" ]; then
  tok_col="$YELLOW"
else
  tok_col="$GREEN"
fi
if [ "$hide_ctx_pct" = "true" ]; then
  if [ "$exceeds" = "true" ] || [ -n "$ctx_used" ]; then
    ctx_out="${ICON_CTX} ${tok_col}${ctx_used:->200k}${RESET}"
  fi
else
  if [ -n "$ctx_pct" ]; then
    col=$(color_for_pct "$ctx_pct")
    ctx_out="${ICON_CTX} [${col}$(bar_for_pct "$ctx_pct")${RESET}] ${col}${ctx_pct}%${RESET}"
    if [ "$exceeds" = "true" ] || [ -n "$ctx_used" ]; then
      ctx_out="${ctx_out}·${tok_col}${ctx_used:->200k}${RESET}"
    fi
  fi
fi

# Last-turn prompt cache hit ratio: >=70% green, 40-69% yellow, <40% red.
cache_out=""
case "${ctx_in_raw}${cache_read_raw}" in ''|*[!0-9]*) ;; *)
  if [ "$ctx_in_raw" -gt 0 ] && [ "$cache_read_raw" -gt 0 ]; then
    hit=$(awk -v r="$cache_read_raw" -v t="$ctx_in_raw" 'BEGIN{ printf "%.0f", (r / t) * 100 }')
    if   [ "$hit" -ge 70 ] 2>/dev/null; then ccol="$GREEN"
    elif [ "$hit" -ge 40 ] 2>/dev/null; then ccol="$YELLOW"
    else ccol="$RED"
    fi
    cache_out="${ICON_CACHE} ${ccol}${hit}%${RESET}"
  fi ;;
esac

# Session spend in USD (hidden when absent or zero).
cost_out=""
if [ -n "$cost_usd" ]; then
  cost_fmt=$(awk -v c="$cost_usd" 'BEGIN{
    if (c ~ /^[0-9.]+$/ && c + 0 > 0) {
      if (c + 0 < 0.01) printf "$%.3f", c;
      else printf "$%.2f", c;
    }
  }')
  if [ -n "$cost_fmt" ]; then
    [ "$cost_estimated" = "true" ] && cost_fmt="~${cost_fmt}"
    cost_out="$cost_fmt"
  fi
fi

# Actionable agy state badges (silent when idle). Agent state is tracked
# separately so it always renders last in the left-aligned group.
badges=()
[ "$confirm_pending" = "true" ] && badges+=("${ICON_BELL} ${YELLOW}approve${RESET}")
[ -n "$vim_mode" ] && badges+=("${BOLD}${vim_mode}${RESET}")

agent_state_out=""
case "$agent_state" in
  error)          agent_state_out="${RED}error${RESET}" ;;
  reviewing)      agent_state_out="${YELLOW}review${RESET}" ;;
  tool_use)       agent_state_out="${MAGENTA}tool${RESET}" ;;
  working)        agent_state_out="${CYAN}working${RESET}" ;;
  authenticating) agent_state_out="${YELLOW}auth${RESET}" ;;
esac

# Parallel work counts (grouped with ·, hidden when all zero).
work=()
case "$subagents_running" in ''|*[!0-9]*|0) ;; *) work+=("${ICON_SUB} ${CYAN}${subagents_running}${RESET}") ;; esac
case "$task_count"        in ''|*[!0-9]*|0) ;; *) work+=("${ICON_BG} ${YELLOW}${task_count}${RESET}") ;; esac
case "$artifact_count"    in ''|*[!0-9]*|0) ;; *) work+=("${ICON_ART} ${artifact_count}") ;; esac
case "$pending_inputs"    in ''|*[!0-9]*|0) ;; *) work+=("${ICON_QUEUE} ${YELLOW}${pending_inputs}${RESET}") ;; esac

work_out=""
for w in "${work[@]}"; do
  if [ -z "$work_out" ]; then work_out="$w"; else work_out="${work_out}·${w}"; fi
done

# Right group: agy .quota buckets -> "<hourglass> 18% (14:30) | <calendar> 6% (Mon 07:50)".
# Converts remaining_fraction (0..1 remaining) into used % so colour severity
# matches Claude's statusline (<50% green, 50-79% yellow, >=80% red).
readarray -t q_lines < <(printf '%s' "$input" | jq -r --arg m "$model" '
  (.quota // {}) | to_entries
  | map(select((.value | type) == "object" and (.value.disabled != true)))
  | map({
      k: .key,
      rem: .value.remaining_fraction,
      amt: .value.remaining_amount,
      rt: (.value.reset_time // ""),
      rs: (.value.reset_in_seconds // 0),
      weekly: ((.key | test("week|7d"; "i")) or ((.value.reset_in_seconds // 0) > 86400)),
      used: (if (.value.remaining_fraction | type) == "number"
             then ((1 - .value.remaining_fraction) * 100)
             else -1 end)
    })
  | if length > 2 then
      ($m | ascii_downcase) as $ml
      | (map(select(.weekly or ((.k | ascii_downcase | split("-")[0]) as $p | ($p != "") and ($ml | contains($p)))))) as $matched
      | (if ($matched | length) > 0 then $matched else . end)
      | sort_by([.weekly, (-.used)]) | .[0:2]
    else
      sort_by([.weekly, .k])
    end
  | .[]
  | "\(.k)\u001f\(if .weekly then 1 else 0 end)\u001f\(.used)\u001f\(.amt // "")\u001f\(.rt)\u001f\(.rs)"
' 2>/dev/null)

short_count=0
week_count=0
for line in "${q_lines[@]}"; do
  [ -z "$line" ] && continue
  IFS=$'\x1f' read -r _qkey _qwk _rest <<< "$line"
  if [ "$_qwk" = "1" ]; then week_count=$((week_count + 1)); else short_count=$((short_count + 1)); fi
done

right=()
for line in "${q_lines[@]}"; do
  [ -z "$line" ] && continue
  IFS=$'\x1f' read -r q_key q_wk q_used q_amt q_rt q_rs <<< "$line"
  if [ "$q_wk" = "1" ]; then
    icon="$ICON_7D"
    need_label=$(( week_count > 1 ))
  else
    icon="$ICON_5H"
    need_label=$(( short_count > 1 ))
  fi

  label=""
  if [ "$need_label" -eq 1 ]; then
    short_key="${q_key%-weekly}"
    short_key="${short_key%-daily}"
    label="${short_key} "
  fi

  show_pct=true
  show_reset=true
  if [ "$q_wk" = "1" ]; then
    [ "$hide_weekly_pct" = "true" ] && show_pct=false
    [ "$hide_weekly_reset" = "true" ] && show_reset=false
  fi

  pct_part=""
  if [ "$show_pct" = "true" ]; then
    if [ -n "$q_used" ] && [ "$q_used" != "-1" ]; then
      pct=$(awk -v u="$q_used" 'BEGIN{ p=int(u + 0.5); if(p<0) p=0; if(p>100) p=100; printf "%d", p }')
      col=$(color_for_pct "$pct")
      pct_part="${col}${pct}%${RESET}"
    elif [ -n "$q_amt" ]; then
      pct_part="${q_amt}"
    else
      continue
    fi
  fi

  reset_at=""
  if [ "$show_reset" = "true" ]; then
    reset_ts=$(parse_reset_ts "$q_rt" "$q_rs")
    reset_at=$(fmt_reset "$reset_ts")
  fi

  if [ -n "$pct_part" ] && [ -n "$reset_at" ]; then
    seg="${icon} ${label}${pct_part} (${reset_at})"
  elif [ -n "$pct_part" ]; then
    seg="${icon} ${label}${pct_part}"
  elif [ -n "$reset_at" ]; then
    seg="${icon} ${label}${reset_at}"
  else
    continue
  fi
  right+=("$seg")
done

# Assemble left group: where / what / context / cache / cost / MR / parallel work / badges / agent state.
left=()
if [ -n "$git_label" ]; then
  left+=("${ICON_BRANCH} ${git_label}")
elif [ -n "$dir" ]; then
  if [ -n "$vcs_type" ]; then
    left+=("${ICON_DIR} ${BOLD}${dir}${RESET} (${vcs_type})")
  else
    left+=("${ICON_DIR} ${BOLD}${dir}${RESET}")
  fi
fi
[ -n "$model_out" ] && left+=("$model_out")
[ -n "$ctx_out" ] && left+=("$ctx_out")
[ -n "$cache_out" ] && left+=("$cache_out")
[ -n "$cost_out" ] && left+=("$cost_out")
if [ -n "$pr_label" ]; then
  if [ -n "$pr_url" ]; then
    pr_display="${BOLD}${UNDERLINE}${OSC8_OPEN}${pr_url}${OSC8_ST}${pr_label}${OSC8_OPEN}${OSC8_ST}${RESET}"
  else
    pr_display="${BOLD}${pr_label}${RESET}"
  fi
  left+=("${ICON_PR} ${pr_display}")
fi
[ -n "$work_out" ] && left+=("$work_out")
for b in "${badges[@]}"; do left+=("$b"); done
[ -n "$agent_state_out" ] && left+=("$agent_state_out")

join() {
  local out="" p
  for p in "$@"; do
    if [ -z "$out" ]; then out="$p"; else out="${out} | ${p}"; fi
  done
  printf '%s' "$out"
}

# Display width in terminal cells: strip ANSI SGR and OSC escapes, then count
# characters (all Nerd Font icons are single-width cells).
vis_width() {
  local s
  s=$(printf '%s' "$1" | sed -E $'s/\033\\][^\033\007]*(\033\\\\|\007)//g; s/\033\\[[0-9;]*m//g')
  LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ "$s"
}

l=$(join "${left[@]}")
r=$(join "${right[@]}")

MARGIN=0
case "$term_width" in ''|*[!0-9]*|0) term_width="${COLUMNS:-0}" ;; esac
width=$(( term_width - MARGIN ))

if [ -z "$r" ]; then
  out="$l"
elif [ -z "$l" ]; then
  out="$r"
else
  gap=$(( width - $(vis_width "$l") - $(vis_width "$r") ))
  if [ "$gap" -ge 3 ]; then
    out="${l}$(printf '%*s' "$gap" '')${r}"
  else
    out="${l} | ${r}"
  fi
fi

printf '%s\n' "$out"
