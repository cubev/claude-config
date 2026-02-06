#!/bin/bash

# Read JSON input from stdin
input=$(cat)

# Extract values from JSON
cwd=$(echo "$input" | jq -r '.workspace.current_dir')
model_name=$(echo "$input" | jq -r '.model.display_name')
current_dir=$(basename "$cwd")

# Git branch and status
git_info=""
if git -C "$cwd" rev-parse --git-dir > /dev/null 2>&1; then
    branch=$(git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null || echo "detached")
    if git -C "$cwd" --no-optional-locks diff --quiet 2>/dev/null && \
       git -C "$cwd" --no-optional-locks diff --cached --quiet 2>/dev/null; then
        status="✓"
    else
        status="*"
    fi
    git_info=" | git:$branch$status"
fi

# Context window usage (how much of the context window is consumed)
ctx_pct=$(echo "$input" | jq -r '.context_window.used_percentage // 0' 2>/dev/null)
# Strip to integer (handle float like "34.5")
ctx_pct_int=$(echo "$ctx_pct" | awk '{printf "%d", $1+0.5}')
[ -z "$ctx_pct_int" ] && ctx_pct_int=0

# Context bar: visual 10-char bar showing usage
filled=$((ctx_pct_int / 10))
empty=$((10 - filled))
[ "$filled" -gt 10 ] && filled=10
[ "$empty" -lt 0 ] && empty=0
bar_fill=""
bar_empty=""
for i in $(seq 1 $filled 2>/dev/null); do bar_fill="${bar_fill}█"; done
for i in $(seq 1 $empty 2>/dev/null); do bar_empty="${bar_empty}░"; done
[ "$filled" -eq 0 ] && bar_fill="" && bar_empty="░░░░░░░░░░"

# Color: green < 50%, yellow 50-79%, red >= 80%
if [ "$ctx_pct_int" -ge 80 ]; then
    ctx_color="31" # red
elif [ "$ctx_pct_int" -ge 50 ]; then
    ctx_color="33" # yellow
else
    ctx_color="32" # green
fi
ctx_bar="\033[${ctx_color}mctx:${bar_fill}${bar_empty} ${ctx_pct_int}%\033[0m"

# Token usage (cumulative session tokens)
input_tokens=$(echo "$input" | jq -r '.context_window.total_input_tokens // 0' 2>/dev/null)
output_tokens=$(echo "$input" | jq -r '.context_window.total_output_tokens // 0' 2>/dev/null)
# Force base-10 interpretation
input_tokens=$((10#${input_tokens:-0}))
output_tokens=$((10#${output_tokens:-0}))
total_tokens=$((input_tokens + output_tokens))
if [ "$total_tokens" -ge 1000000 ]; then
    total_fmt="$(LC_NUMERIC=C awk "BEGIN{printf \"%.1f\", $total_tokens/1000000}")M"
elif [ "$total_tokens" -ge 1000 ]; then
    total_fmt="$((total_tokens / 1000))K"
else
    total_fmt="$total_tokens"
fi
token_info="tok:${total_fmt}"

# Session cost
cost_info=""
cost=$(echo "$input" | jq -r '.cost.total_cost_usd // 0' 2>/dev/null)
if [ "$cost" != "0" ] && [ "$cost" != "null" ] && [ -n "$cost" ]; then
    cost_fmt=$(LC_NUMERIC=C awk "BEGIN{printf \"%.2f\", $cost}")
    cost_info="$cost_fmt"
fi

# Session duration
duration_info=""
duration_ms=$(echo "$input" | jq -r '.cost.total_duration_ms // 0' 2>/dev/null)
if [ "$duration_ms" != "0" ] && [ "$duration_ms" != "null" ] && [ -n "$duration_ms" ]; then
    duration_sec=$((10#${duration_ms} / 1000))
    if [ "$duration_sec" -ge 3600 ]; then
        dur_h=$((duration_sec / 3600))
        dur_m=$(( (duration_sec % 3600) / 60 ))
        duration_info=" | ${dur_h}h${dur_m}m"
    elif [ "$duration_sec" -ge 60 ]; then
        dur_m=$((duration_sec / 60))
        dur_s=$((duration_sec % 60))
        duration_info=" | ${dur_m}m${dur_s}s"
    fi
fi

# Time until next rate limit reset (midnight UTC)
utc_h=$(date -u +%-H)
utc_m=$(date -u +%-M)
utc_s=$(date -u +%-S)
secs_since_midnight=$(( utc_h * 3600 + utc_m * 60 + utc_s ))
secs_until_reset=$(( 86400 - secs_since_midnight ))
reset_h=$((secs_until_reset / 3600))
reset_m=$(( (secs_until_reset % 3600) / 60 ))
reset_info="rst:${reset_h}h${reset_m}m"

# Build cost+duration segment
cost_dur=""
if [ -n "$cost_info" ]; then
    cost_dur=" | \033[32m\$${cost_info}\033[0m"
fi
if [ -n "$duration_info" ]; then
    cost_dur="${cost_dur}${duration_info}"
fi

# Output: dir | git:branch | Model | ctx:███░░░░░░░ 34% | tok:341K | $2.47 | 8m5s | rst:14h22m
printf "\033[36m%s\033[0m%s | \033[35m%s\033[0m | %b | %s%b | \033[33m%s\033[0m" \
    "$current_dir" "$git_info" "$model_name" "$ctx_bar" "$token_info" "$cost_dur" "$reset_info"
