#!/usr/bin/env bash
# Antigravity CLI (agy) custom status line, ported from ~/.claude/statusline.sh
# with agy-specific state, mode, parallel work, cost, and quota fields.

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

BARS=('░░░░' '█░░░' '██░░' '███░' '████')

color_for_pct() {
  if   [ "$1" -ge 80 ] 2>/dev/null; then _col="$RED"
  elif [ "$1" -ge 50 ] 2>/dev/null; then _col="$YELLOW"
  else _col="$GREEN"
  fi
}

color_for_effort() {
  case "$1" in
    low)         _ecol="$AMBER" ;;
    medium)      _ecol="$GREEN" ;;
    high)        _ecol="$INDIGO" ;;
    xhigh|extra) _ecol="$VIOLET" ;;
    max)         _ecol="$MAGENTA" ;;
    *)           _ecol="" ;;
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
# week, "Sep 19 04:00" beyond. Pure Bash printf %(...)T (no date forks).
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

# Parse ISO-8601 (pre-parsed by jq, including UTC and numeric offsets) or epoch
# string to epoch seconds; fallback to date -d, then now + offset.
parse_reset_ts() {
  local iso="$1" secs="$2" ts="$3"
  _reset_ts=""
  if [ -z "$ts" ] && [ -n "$iso" ]; then
    case "$iso" in
      *[!0-9]*) ts=$(date -d "$iso" +%s 2>/dev/null || true) ;;
      *) ts="$iso" ;;
    esac
  fi
  if [ -z "$ts" ] && [ -n "$secs" ]; then
    case "$secs" in ''|*[!0-9]*) ;; *)
      [ "$secs" -gt 0 ] && ts=$(( NOW + secs )) ;;
    esac
  fi
  _reset_ts="$ts"
}

printf -v NOW '%(%s)T' -1

# Read agy settings once (pure Bash, 0 forks) and pass into the single jq call.
settings_raw=""
settings_file="${AGY_SETTINGS_FILE:-${HOME}/.gemini/antigravity-cli/settings.json}"
if [ -r "$settings_file" ]; then
  IFS= read -r -d '' settings_raw < "$settings_file" || true
fi

# Single jq pass for all scalar fields, settings flags, formatted metrics, and
# quota buckets (replaces 3 jq calls + 5 awk calls).
readarray -t f < <(jq -r --arg cfg_raw "$settings_raw" '
  def clean: tostring | gsub("[\r\n]"; " ");
  def round_int:
    if (type == "number") then (if . >= 0 then (. + 0.5 | floor) else (. - 0.5 | ceil) end)
    elif (type == "string" and test("^-?[0-9]+(\\.[0-9]+)?$")) then (tonumber | if . >= 0 then (. + 0.5 | floor) else (. - 0.5 | ceil) end)
    else "" end;
  def fmt_tok:
    if (type == "number") then
      (if . >= 1000000 then {v: (. / 1000000), u: "M"}
       elif . >= 1000 then {v: (. / 1000), u: "k"}
       else {v: ., u: ""} end)
      | (((.v * 10 + 0.5) | floor) / 10 | tostring | sub("\\.0$"; "")) + .u
    else "" end;
  def fmt_cost:
    (if (type == "string" and test("^[0-9.]+$")) then tonumber else . end)
    | if (type == "number" and . > 0) then
        if . < 0.01 then
          (((. * 1000 + 0.5) | floor) | tostring) as $d
          | "$0." + ("000"[0:(3 - ($d | length))]) + $d
        else
          (((. * 100 + 0.5) | floor) | tostring) as $d
          | if ($d | length) <= 2 then "$0." + ("00"[0:(2 - ($d | length))]) + $d
            else "$" + $d[0:($d | length - 2)] + "." + $d[($d | length - 2):] end
        end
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

  (($cfg_raw | fromjson? | objects) // {}) as $cfg
  | ($cfg.usageIndicators? | if type == "array" then . else [] end) as $ui
  | (.model.display_name? // .model.id? // "") as $raw_model
  | ($raw_model | tostring | sub(" \\((low|medium|high|xhigh|extra|max)\\)$"; ""; "i")) as $m
  | (.context_window.current_usage? | if type == "object" then . else null end) as $cu
  | (if $cu != null
     then (($cu.input_tokens? | numbers) // 0)
        + (($cu.cache_creation_input_tokens? | numbers) // 0)
        + (($cu.cache_read_input_tokens? | numbers) // 0)
     else null end) as $ctx_in
  | (if $ctx_in != null
     then $ctx_in + (($cu.output_tokens? | numbers) // 0)
     else null end) as $ctx_tot
  | (if $ctx_in != null
     then (($cu.cache_read_input_tokens? | numbers) // 0)
     else null end) as $cache_read
  | (
      [
        (.workspace.current_dir? // .cwd? // ""),
        (.vcs.type? // ""),
        (.vcs.branch? // ""),
        (if (.vcs? | type) == "object" and (.vcs | has("dirty")) then .vcs.dirty else "" end),
        $raw_model,
        (.model.effort? // ""),
        ((.context_window.used_percentage? // null) | round_int),
        (.exceeds_200k_tokens? // false),
        ($ctx_tot | fmt_tok),
        (if ($ctx_in != null and $ctx_in > 0 and $cache_read != null and $cache_read > 0)
         then (($cache_read / $ctx_in * 100) | round_int) else "" end),
        (.agent_state? // ""),
        (.cycle_mode? // ""),
        (if (.sandbox? | type) == "object" and (.sandbox | has("enabled")) then .sandbox.enabled else "" end),
        (.vim.mode? // ""),
        (if (.subagents? | type) == "array"
         then ([.subagents[] | select((type == "object") and .status == "running")] | length)
         else 0 end),
        (.task_count? // 0),
        (.artifact_count? // 0),
        (.pending_input_count? // 0),
        (.tool_confirmation_pending? // false),
        ((.cost.total_usd? // null) | fmt_cost),
        (.cost.estimated? // false),
        (.terminal_width? // 0),
        (($cfg.statusLine.stack_with_default? // false) == true),
        ($ui | index("context") != null),
        ($ui | index("quota") != null),
        ($ui | index("reset") != null)
      ] | .[] | clean
    ),
    (
      ((.quota? | objects) // {}) | to_entries
      | map(select((.value | type) == "object" and (.value.disabled != true)))
      | map({
          k: .key,
          amt: (.value.remaining_amount // ""),
          rt: (.value.reset_time // ""),
          rt_ep: ((.value.reset_time // null) | parse_iso),
          rs: ((.value.reset_in_seconds | numbers) // 0),
          weekly: ((.key | test("week|7d"; "i")) or (((.value.reset_in_seconds | numbers) // 0) > 86400)),
          used: (if (.value.remaining_fraction | type) == "number"
                 then (((1 - .value.remaining_fraction) * 100 + 0.5) | floor | if . < 0 then 0 elif . > 100 then 100 else . end)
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
      | "\(.k)\u001f\(if .weekly then 1 else 0 end)\u001f\(.used)\u001f\(.amt)\u001f\(.rt)\u001f\(.rs)\u001f\(.rt_ep)"
    )
' <<< "$input" 2>/dev/null)

[ "${#f[@]}" -lt 26 ] && exit 0

cwd="${f[0]}"
vcs_type="${f[1]}"
vcs_branch="${f[2]}"
vcs_dirty="${f[3]}"
model="${f[4]}"
effort="${f[5]}"
ctx_pct="${f[6]}"
exceeds="${f[7]}"
ctx_used="${f[8]}"
cache_hit="${f[9]}"
agent_state="${f[10]}"
cycle_mode="${f[11]}"
sandbox_enabled="${f[12]}"
vim_mode="${f[13]}"
subagents_running="${f[14]}"
task_count="${f[15]}"
artifact_count="${f[16]}"
pending_inputs="${f[17]}"
confirm_pending="${f[18]}"
cost_fmt="${f[19]}"
cost_estimated="${f[20]}"
term_width="${f[21]}"

# Avoid duplicating fields agy already renders:
# - stack_with_default: built-in status line renders model/effort, cycle_mode,
#   and usageIndicators "quota" / "reset" (weekly).
# - usageIndicators "context": rendered on the bottom prompt divider regardless
#   of stack_with_default.
stacked=false
hide_ctx_pct=false
hide_weekly_pct=false
hide_weekly_reset=false
[ "${f[22]}" = "true" ] && stacked=true
[ "${f[23]}" = "true" ] && hide_ctx_pct=true
if [ "$stacked" = "true" ]; then
  [ "${f[24]}" = "true" ] && hide_weekly_pct=true
  [ "${f[25]}" = "true" ] && hide_weekly_reset=true
fi

q_lines=("${f[@]:26}")

dir=""
if [ -n "$cwd" ]; then
  dir="${cwd%/}"
  dir="${dir##*/}"
  [ -z "$dir" ] && dir="/"
fi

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

# Branch (or short detached HEAD) when in a git repo; otherwise fall back to
# the folder name. Prefer payload vcs.branch/dirty, else fast .git/HEAD read
# (only when owned by us and not a reftable placeholder) and bounded git
# fallback so large repos or slow mounts cannot stall renders.
git_label=""
git_branch=""
if [ -n "$vcs_branch" ]; then
  git_branch="$vcs_branch"
  dirty=""
  [ "$vcs_dirty" = "true" ] && dirty="${YELLOW}*${RESET}"
  git_label="${BOLD}${vcs_branch}${RESET}${dirty}"
elif [ -n "$cwd" ] && { [ -z "$vcs_type" ] || [ "$vcs_type" = "git" ]; }; then
  branch=""
  if [ -O "${cwd}/.git" ] && [ -f "${cwd}/.git/HEAD" ] \
      && IFS= read -r _head_line < "${cwd}/.git/HEAD" 2>/dev/null \
      && [[ "$_head_line" == "ref: refs/heads/"* ]]; then
    _cand="${_head_line#ref: refs/heads/}"
    if [ -n "$_cand" ] && [ "$_cand" != ".invalid" ]; then
      branch="$_cand"
      git_branch="$branch"
    fi
  fi
  if [ -z "$branch" ]; then
    if branch=$(timeout 0.5 git -C "$cwd" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null); then
      git_branch="$branch"
    else
      branch=$(timeout 0.5 git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null) || branch=""
    fi
  fi
  if [ -n "$branch" ]; then
    git_dirty_mark "$cwd"
    git_label="${BOLD}${branch}${RESET}${_dirty}"
  fi
fi

# Open MR (!123 via glab) or PR (#123 via gh) for the current branch, shown as
# a clickable OSC 8 link in the left group after cost (clear of Ghostty's
# bottom-left URL preview overlay). Cached per (dir, branch) with stale-while-
# revalidate and non-blocking cold fetch so renders never block on network or
# extra git subprocesses.
PR_CACHE_TTL=60
pr_label=""
pr_url=""

pr_remote_host() {
  local u="$1"
  u="${u#*://}"
  u="${u%%/*}"
  u="${u#*@}"
  u="${u%%:*}"
  printf '%s' "${u,,}"
}

pr_detect_forge() {
  local dir_path="$1" branch="$2" remote url host host_re gh_cfg glab_cfg
  remote=$(git -C "$dir_path" --no-optional-locks config --get "branch.${branch}.remote" 2>/dev/null)
  [ -z "$remote" ] && remote="origin"
  url=$(git -C "$dir_path" --no-optional-locks remote get-url "$remote" 2>/dev/null)
  if [ -z "$url" ]; then
    IFS= read -r remote < <(git -C "$dir_path" --no-optional-locks remote 2>/dev/null)
    [ -n "$remote" ] && url=$(git -C "$dir_path" --no-optional-locks remote get-url "$remote" 2>/dev/null)
  fi
  [ -z "$url" ] && return

  host=$(pr_remote_host "$url")
  [ -z "$host" ] && return
  # shellcheck disable=SC2016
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
  local dir_path="$1" branch="$2" cache_dir cache_key cache_file lock_file
  local ts age refresh=0

  cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/agy-statusline"
  if [ ! -d "$cache_dir" ] || [ ! -w "$cache_dir" ]; then
    if ! mkdir -p "$cache_dir" 2>/dev/null || [ ! -w "$cache_dir" ]; then
      cache_dir="/tmp/agy-statusline-${UID:-$(id -u)}"
      [ -d "$cache_dir" ] || mkdir -p "$cache_dir" 2>/dev/null || return
      [ -w "$cache_dir" ] || return
    fi
  fi

  cache_key="${dir_path}--${branch}"
  cache_key="${cache_key//[^A-Za-z0-9._-]/_}"
  if [ "${#cache_key}" -gt 180 ]; then
    cache_key="${#dir_path}-${cache_key: -170}"
  fi
  cache_file="${cache_dir}/pr3-${cache_key}"
  lock_file="${cache_file}.lock"

  if [ -f "$cache_file" ]; then
    IFS=$'\t' read -r ts pr_label pr_url < "$cache_file" || { ts=0; pr_label=""; pr_url=""; }
    case "$ts" in ''|*[!0-9]*) ts=0 ;; esac
    age=$(( NOW - ts ))
    [ "$age" -ge "$PR_CACHE_TTL" ] && refresh=1
  else
    refresh=1
  fi

  if [ "$refresh" -eq 1 ]; then
    (
      exec 9>"$lock_file" 2>/dev/null || exit 0
      flock -n 9 || exit 0
      tmp="${cache_file}.tmp.${BASHPID:-$$}"
      trap 'rm -f "$tmp"' EXIT
      forge=$(pr_detect_forge "$dir_path" "$branch")
      val=""
      [ -n "$forge" ] && val=$(pr_fetch "$dir_path" "$forge" 5)
      printf -v done_ts '%(%s)T' -1
      printf '%s\t%s\n' "$done_ts" "$val" > "$tmp" && mv -f "$tmp" "$cache_file"
    ) </dev/null >/dev/null 2>&1 &
  fi
}

if [ -n "$git_branch" ] && [ "$git_branch" != "HEAD" ] \
    && [ -n "$cwd" ] && { [ -z "$vcs_type" ] || [ "$vcs_type" = "git" ]; }; then
  pr_resolve "$cwd" "$git_branch"
fi

# Strip trailing effort suffix from agy display_name (e.g. "Gemini 4 Neon (High)")
# so we can render it once.
effort_lc="${effort,,}"
if [ -n "$model" ] && [[ "$model" =~ ^(.*)[[:space:]]\(([Ll]ow|[Mm]edium|[Hh]igh|[Xx][Hh]igh|[Ee]xtra|[Mm]ax)\)$ ]]; then
  model="${BASH_REMATCH[1]}"
  [ -z "$effort_lc" ] && effort_lc="${BASH_REMATCH[2],,}"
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
      color_for_effort "$effort_lc"
      if [ -n "$_ecol" ]; then
        model_str="${model_str} (${_ecol}${effort_lc}${RESET})"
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
    color_for_pct "$ctx_pct"
    bar_for_pct "$ctx_pct"
    ctx_out="${ICON_CTX} [${_col}${_bar}${RESET}] ${_col}${ctx_pct}%${RESET}"
    if [ "$exceeds" = "true" ] || [ -n "$ctx_used" ]; then
      ctx_out="${ctx_out}·${tok_col}${ctx_used:->200k}${RESET}"
    fi
  fi
fi

# Last-turn prompt cache hit ratio: >=70% green, 40-69% yellow, <40% red.
cache_out=""
if [ -n "$cache_hit" ]; then
  if   [ "$cache_hit" -ge 70 ] 2>/dev/null; then ccol="$GREEN"
  elif [ "$cache_hit" -ge 40 ] 2>/dev/null; then ccol="$YELLOW"
  else ccol="$RED"
  fi
  cache_out="${ICON_CACHE} ${ccol}${cache_hit}%${RESET}"
fi

# Session spend in USD (hidden when absent or zero).
cost_out=""
if [ -n "$cost_fmt" ]; then
  [ "$cost_estimated" = "true" ] && cost_fmt="~${cost_fmt}"
  cost_out="$cost_fmt"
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
  IFS=$'\x1f' read -r q_key q_wk q_used q_amt q_rt q_rs q_ep <<< "$line"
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
      color_for_pct "$q_used"
      pct_part="${_col}${q_used}%${RESET}"
    elif [ -n "$q_amt" ]; then
      pct_part="${q_amt}"
    else
      continue
    fi
  fi

  reset_at=""
  if [ "$show_reset" = "true" ]; then
    parse_reset_ts "$q_rt" "$q_rs" "$q_ep"
    fmt_reset "$_reset_ts"
    reset_at="$_reset_at"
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
  _joined="$out"
}

# Display width in terminal cells: strip ANSI SGR and OSC escapes in pure Bash,
# then count UTF-8 characters (all Nerd Font icons are single-width cells).
vis_width() {
  local s="$1"
  local re_osc=$'\033\\][^\033\007]*(\033\\\\|\007)'
  local re_sgr=$'\033\\[[0-9;]*m'
  while [[ "$s" =~ $re_osc ]]; do
    s="${s//"${BASH_REMATCH[0]}"/}"
  done
  while [[ "$s" =~ $re_sgr ]]; do
    s="${s//"${BASH_REMATCH[0]}"/}"
  done
  local LC_ALL=C.UTF-8
  _vis_w="${#s}"
}

join "${left[@]}"; l="$_joined"
join "${right[@]}"; r="$_joined"

MARGIN=0
case "$term_width" in ''|*[!0-9]*|0) term_width="${COLUMNS:-0}" ;; esac
width=$(( term_width - MARGIN ))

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
    out="${l} | ${r}"
  fi
fi

printf '%s\n' "$out"
