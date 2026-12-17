#!/usr/bin/env bash
# Claude Code status line — managed by chezmoi (dot_claude/executable_statusline.sh)
# Two lines: identity/git, then context · limits · cache · cost · time.
# Works for subscription (5h/7d limits), API key (cost only) and gateway (spend limit).
# Needs: bash, jq, git. Portable macOS/Linux (no GNU/BSD-specific flags).
set -o pipefail

input=$(cat)
now=$(date +%s)

# ── one jq pass: every field, tab-separated, empty when absent ─────────────
IFS=$'\t' read -r \
  model effort fast agent vim wt_name \
  cwd proj repo_name sid \
  lines_add lines_del cost dur_ms \
  ctx_pct ctx_used ctx_size \
  h5_pct h5_reset d7_pct d7_reset \
  sp_pct sp_used sp_limit sp_period has_rl \
  c_hit c_warm c_exp c_miss \
  pr_num pr_url pr_state \
  < <(jq -r '[
    (.model.display_name // .model.id // "Claude"),
    (.effort.level // ""),
    (if .fast_mode == true then "1" else "" end),
    (.agent.name // ""),
    (.vim.mode // ""),
    (.worktree.name // ""),
    (.workspace.current_dir // .cwd // ""),
    (.workspace.project_dir // ""),
    (.workspace.repo.name // ""),
    (.session_id // "nosession"),
    (.cost.total_lines_added // 0),
    (.cost.total_lines_removed // 0),
    (.cost.total_cost_usd // 0),
    (.cost.total_duration_ms // 0),
    (.context_window.used_percentage // ""),
    (.context_window.total_input_tokens // 0),
    (.context_window.context_window_size // 0),
    (.rate_limits.five_hour.used_percentage // ""),
    (.rate_limits.five_hour.resets_at // ""),
    (.rate_limits.seven_day.used_percentage // ""),
    (.rate_limits.seven_day.resets_at // ""),
    (.rate_limits.spend_limit.used_percentage // ""),
    (.rate_limits.spend_limit.used_usd // ""),
    (.rate_limits.spend_limit.limit_usd // ""),
    (.rate_limits.spend_limit.period // ""),
    (if .rate_limits then "1" else "" end),
    (.prompt_cache.hit_ratio // ""),
    (if .prompt_cache then (if .prompt_cache.warm then "1" else "0" end) else "" end),
    (.prompt_cache.expires_at // ""),
    (.prompt_cache.misses // 0),
    (.pr.number // ""),
    (.pr.url // ""),
    (.pr.review_state // "")
  ] | map(tostring | if . == "" then "-" else . end) | @tsv' <<<"$input" 2>/dev/null)

# "-" is a placeholder so `read` doesn't collapse empty tab fields; strip it back.
for v in model effort fast agent vim wt_name cwd proj repo_name sid lines_add lines_del cost dur_ms \
         ctx_pct ctx_used ctx_size h5_pct h5_reset d7_pct d7_reset sp_pct sp_used sp_limit sp_period \
         has_rl c_hit c_warm c_exp c_miss pr_num pr_url pr_state; do
  [ "${!v}" = "-" ] && eval "$v=''"   # names are fixed above; eval keeps bash 3.2 (macOS /bin/bash) happy
done

# ── styling ────────────────────────────────────────────────────────────────
E=$'\033'
RST="${E}[0m"; BOLD="${E}[1m"; DIM="${E}[2m"
rgb() { printf '%s[38;2;%s;%s;%sm' "$E" "$1" "$2" "$3"; }
C_ACC=$(rgb 203 166 247)   # mauve  – model
C_BLU=$(rgb 137 180 250)   # blue   – git
C_GRN=$(rgb 166 227 161)
C_YEL=$(rgb 249 226 175)
C_RED=$(rgb 243 139 168)
C_TEA=$(rgb 148 226 213)   # teal   – cache
C_GRY=$(rgb 127 132 156)

color_for_pct() { # int pct -> color
  local p=${1%.*}; p=${p:-0}
  if   (( p >= 80 )); then printf '%s' "$C_RED"
  elif (( p >= 50 )); then printf '%s' "$C_YEL"
  else                     printf '%s' "$C_GRN"; fi
}

bar() { # pct width
  local p=${1%.*} w=${2:-10} i out=""
  p=${p:-0}; (( p > 100 )) && p=100
  local filled=$(( (p * w + 50) / 100 ))
  for (( i = 0; i < w; i++ )); do
    if (( i < filled )); then out+="█"; else out+="░"; fi
  done
  printf '%s' "$out"
}

fmt_tokens() { # 116000 -> 116k, 1000000 -> 1M
  local n=${1%.*}; n=${n:-0}
  if   (( n >= 1000000 )); then
    local t=$(( n / 100000 )); local w=$(( t / 10 )) f=$(( t % 10 ))
    (( f == 0 )) && printf '%dM' "$w" || printf '%d.%dM' "$w" "$f"
  elif (( n >= 1000 )); then printf '%dk' $(( (n + 500) / 1000 ))
  else printf '%d' "$n"; fi
}

fmt_dur() { # seconds -> 3d4h / 2h14m / 42m / 30s
  local s=${1%.*}; s=${s:-0}; (( s < 0 )) && s=0
  local d=$(( s / 86400 )) h=$(( s % 86400 / 3600 )) m=$(( s % 3600 / 60 ))
  if   (( d > 0 )); then (( h > 0 )) && printf '%dd%dh' "$d" "$h" || printf '%dd' "$d"
  elif (( h > 0 )); then printf '%dh%02dm' "$h" "$m"
  elif (( m > 0 )); then printf '%dm' "$m"
  else printf '%ds' "$s"; fi
}

join() { # join non-empty args with two spaces
  local out="" a
  for a in "$@"; do [ -n "$a" ] && out+="${out:+  }$a"; done
  printf '%s' "$out"
}

# ── git (cached 5s per session) ────────────────────────────────────────────
branch="" dirty=0
dir=${cwd:-$proj}
if [ -n "$dir" ] && command -v git >/dev/null 2>&1; then
  cache="${TMPDIR:-/tmp}/claude-sl-${sid//[^A-Za-z0-9_-]/}"
  cache_ok=""
  if [ -f "$cache" ]; then
    IFS=$'\t' read -r c_ts c_dir c_branch c_dirty < "$cache"
    if [ "$c_dir" = "$dir" ] && (( now - ${c_ts:-0} < 5 )); then
      branch=$c_branch; dirty=${c_dirty:-0}; cache_ok=1
    fi
  fi
  if [ -z "$cache_ok" ]; then
    if git --no-optional-locks -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      branch=$(git --no-optional-locks -C "$dir" branch --show-current 2>/dev/null)
      [ -z "$branch" ] && branch=$(git --no-optional-locks -C "$dir" rev-parse --short HEAD 2>/dev/null)
      dirty=$(git --no-optional-locks -C "$dir" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
    fi
    printf '%s\t%s\t%s\t%s\n' "$now" "$dir" "$branch" "${dirty:-0}" > "$cache" 2>/dev/null
  fi
fi

# ── line 1: identity · git · diff · PR ─────────────────────────────────────
id="${C_ACC}${BOLD}◆ ${model}${RST}"
[ -n "$effort" ] && id+=" ${C_GRY}·${effort}${RST}"
[ -n "$fast" ]   && id+=" ${C_YEL}·fast${RST}"
[ -n "$agent" ]  && id+=" ${C_TEA}@${agent}${RST}"
[ -n "$vim" ]    && id+=" ${DIM}[${vim}]${RST}"

git_seg=""
if [ -n "$branch" ] || [ -n "$repo_name" ]; then
  rname=${repo_name:-${proj##*/}}
  rname=${rname:-${dir##*/}}
  git_seg="${C_BLU}⎇ ${rname}${branch:+${C_GRY}:${C_BLU}${branch}}${RST}"
  [ -n "$wt_name" ] && git_seg+=" ${C_GRY}(wt ${wt_name})${RST}"
  (( dirty > 0 )) && git_seg+=" ${C_YEL}±${dirty}${RST}"
fi

diff_seg=""
if (( ${lines_add%.*} > 0 || ${lines_del%.*} > 0 )); then
  diff_seg="${C_GRN}+${lines_add}${RST} ${C_RED}−${lines_del}${RST}"
fi

pr_seg=""
if [ -n "$pr_num" ]; then
  case "$pr_state" in
    approved)          g="${C_GRN}✓" ;;
    changes_requested) g="${C_RED}✗" ;;
    pending)           g="${C_YEL}●" ;;
    draft)             g="${C_GRY}◌" ;;
    *)                 g="" ;;
  esac
  label="PR #${pr_num}"
  [ -n "$pr_url" ] && label="${E}]8;;${pr_url}${E}\\${label}${E}]8;;${E}\\"
  pr_seg="${C_ACC}${label}${RST}${g:+ ${g}${RST}}"
fi

line1=$(join "$id" "$git_seg" "$diff_seg" "$pr_seg")

# ── line 2: context · limits · cache · cost · time ─────────────────────────
ctx_seg=""
if [ -n "$ctx_pct" ]; then
  p=${ctx_pct%.*}; col=$(color_for_pct "$p")
  ctx_seg="${C_GRY}▕${col}$(bar "$p" 10)${C_GRY}▏${RST} ${col}${BOLD}${p}%${RST}"
  (( ${ctx_size%.*} > 0 )) && ctx_seg+=" ${C_GRY}$(fmt_tokens "$ctx_used")/$(fmt_tokens "$ctx_size")${RST}"
  (( p >= 90 )) && ctx_seg+=" ${C_RED}⚠${RST}"
else
  ctx_seg="${C_GRY}▕$(bar 0 10)▏ ctx –${RST}"
fi

limit_seg() { # label pct resets_at
  [ -z "$2" ] && return
  local p=${2%.*} col; col=$(color_for_pct "$p")
  local s="${C_GRY}${1}${RST} ${col}${p}%${RST}"
  [ -n "$3" ] && (( ${3%.*} > now )) && s+=" ${C_GRY}↻$(fmt_dur $(( ${3%.*} - now )))${RST}"
  printf '%s' "$s"
}
h5_seg=$(limit_seg 5h "$h5_pct" "$h5_reset")
d7_seg=$(limit_seg 7d "$d7_pct" "$d7_reset")

sp_seg=""
if [ -n "$sp_pct" ]; then
  col=$(color_for_pct "${sp_pct%.*}")
  if [ -n "$sp_used" ] && [ -n "$sp_limit" ]; then
    sp_seg="${col}\$$(printf '%.0f' "$sp_used")/\$$(printf '%.0f' "$sp_limit")${RST}${sp_period:+ ${C_GRY}${sp_period}${RST}}"
  else
    sp_seg="${C_GRY}spend${RST} ${col}${sp_pct%.*}%${RST}"
  fi
fi

cache_seg=""
if [ -n "$c_warm" ]; then
  hit=""
  [ -n "$c_hit" ] && hit=" $(awk -v r="$c_hit" 'BEGIN{printf "%d%%", r*100+0.5}')"
  if [ "$c_warm" = "1" ]; then
    left=""
    [ -n "$c_exp" ] && (( ${c_exp%.*} > now )) && left=" $(fmt_dur $(( ${c_exp%.*} - now )))"
    cache_seg="${C_TEA}⚡cache${hit} warm${left}${RST}"
  else
    cache_seg="${C_GRY}⚡cache${hit} ${C_YEL}cold${RST}"
  fi
  (( ${c_miss%.*} > 0 )) && cache_seg+=" ${C_GRY}· ${C_YEL}${c_miss} miss${RST}"
fi

cost_fmt="\$$(printf '%.2f' "${cost:-0}")"
if [ -z "$has_rl" ]; then
  cost_seg="${C_YEL}${BOLD}${cost_fmt}${RST}"   # API billing: cost is the usage signal
else
  cost_seg="${C_GRY}${cost_fmt}${RST}"
fi

time_seg="${C_GRY}⏱ $(fmt_dur $(( ${dur_ms%.*} / 1000 )))${RST}"

line2=$(join "$ctx_seg" "$h5_seg" "$d7_seg" "$sp_seg" "$cache_seg" "$cost_seg" "$time_seg")

printf '%s\n%s\n' "$line1" "$line2"
