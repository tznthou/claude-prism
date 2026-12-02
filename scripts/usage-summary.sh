#!/usr/bin/env bash
# usage-summary.sh — Summarize multi-ai usage from logs
# Usage:
#   usage-summary.sh              # today's usage
#   usage-summary.sh --week       # last 7 days
#   usage-summary.sh --all        # all time
#   usage-summary.sh --date 2026-02-24  # specific date
#
# Reads every log under $LOG_DIR, not just the current month (v0.14.4+ rotates
# monthly): multi-ai-archive-pre-rotation.log, multi-ai.log when it is still a
# pre-rotation regular file (skipped when it is the "latest" symlink, which
# points at a monthly file already read), and multi-ai-YYYY-MM.log for the
# months the range can touch. Lines are still filtered by date afterwards.

set -euo pipefail

LOG_DIR="${MULTI_AI_LOG_DIR:-$HOME/.claude/logs}"

# --- Colors ---
CYAN='\033[0;36m'
DIM='\033[2m'
NC='\033[0m'

# --- Parse args ---
RANGE="today"
FILTER_DATE=""

case "${1:-}" in
    --week)   RANGE="week" ;;
    --all)    RANGE="all" ;;
    --date)
        [[ $# -ge 2 ]] || { echo "Error: --date requires YYYY-MM-DD" >&2; exit 1; }
        FILTER_DATE="$2"
        RANGE="date"
        ;;
    "")       RANGE="today" ;;
    *)        echo "Usage: usage-summary.sh [--week|--all|--date YYYY-MM-DD]" >&2; exit 1 ;;
esac

# --- Build date filter ---
case "$RANGE" in
    today)
        DATE_PREFIX=$(date -u +%Y-%m-%d)
        LABEL="Today ($DATE_PREFIX)"
        ;;
    week)
        # macOS date vs GNU date
        if date -v-7d &>/dev/null 2>&1; then
            WEEK_AGO=$(date -u -v-7d +%Y-%m-%d)
        else
            WEEK_AGO=$(date -u -d '7 days ago' +%Y-%m-%d)
        fi
        DATE_PREFIX=""
        LABEL="Last 7 days (since $WEEK_AGO)"
        ;;
    date)
        DATE_PREFIX="$FILTER_DATE"
        LABEL="Date: $FILTER_DATE"
        ;;
    all)
        DATE_PREFIX=""
        LABEL="All time"
        ;;
esac

# --- Collect log files ---
# Write side (call-codex.sh / call-gemini.sh, v0.14.4+): multi-ai-YYYY-MM.log
# per month, multi-ai.log = symlink to the current month, and the old
# un-rotated log moved once to multi-ai-archive-pre-rotation.log.
# Picking files only narrows the scan; every line is still filtered by date.
# bash 3.2 + set -u: never expand an empty array, so count with LOG_COUNT.
LOG_FILES=()
LOG_COUNT=0

# 1. Pre-rotation archive (months unknown → read for every range).
ARCHIVE_FILE="$LOG_DIR/multi-ai-archive-pre-rotation.log"
if [[ -f "$ARCHIVE_FILE" ]]; then
    LOG_FILES+=("$ARCHIVE_FILE")
    LOG_COUNT=$((LOG_COUNT + 1))
fi

# 2. multi-ai.log only while it is a regular file (not yet rotated). As a
#    symlink it points at a monthly file read in step 3 → would double count.
LATEST_FILE="$LOG_DIR/multi-ai.log"
if [[ -f "$LATEST_FILE" && ! -L "$LATEST_FILE" ]]; then
    LOG_FILES+=("$LATEST_FILE")
    LOG_COUNT=$((LOG_COUNT + 1))
fi

# 3. Monthly files. Strict YYYY-MM glob so the archive above is not matched
#    again (multi-ai-*.log would). Glob expansion is sorted by name.
MONTH_EQ=""
MONTH_MIN=""
case "$RANGE" in
    today) MONTH_EQ="${DATE_PREFIX:0:7}" ;;
    date)  MONTH_EQ="${FILTER_DATE:0:7}" ;;
    week)  MONTH_MIN="${WEEK_AGO:0:7}" ;;
    all)   ;;
esac
for f in "$LOG_DIR"/multi-ai-[0-9][0-9][0-9][0-9]-[0-9][0-9].log; do
    # No match leaves the literal pattern; skip it (no nullglob).
    [[ -f "$f" ]] || continue
    month="${f##*/}"
    month="${month#multi-ai-}"
    month="${month%.log}"
    if [[ -n "$MONTH_EQ" && "$month" != "$MONTH_EQ" ]]; then
        continue
    fi
    if [[ -n "$MONTH_MIN" && "$month" < "$MONTH_MIN" ]]; then
        continue
    fi
    LOG_FILES+=("$f")
    LOG_COUNT=$((LOG_COUNT + 1))
done

if [[ $LOG_COUNT -eq 0 ]]; then
    echo "No log files found in $LOG_DIR"
    echo "Run some commands first (/pi-ask-codex, /pi-ask-gemini, /pi-multi-review, etc.)"
    exit 0
fi

# --- Filter log lines ---
# LOG_FILES is non-empty from here on. `awk 1` concatenates the files and
# ends each one with a newline, so a file missing its final newline cannot
# glue its last line onto the next file's first line.
if [[ "$RANGE" == "week" ]]; then
    # For week range, filter by comparing dates
    LINES=$(awk 1 "${LOG_FILES[@]}" | while IFS= read -r line; do
        line_date="${line:0:10}"
        if [[ ! "$line_date" < "$WEEK_AGO" ]]; then
            echo "$line"
        fi
    done)
elif [[ -n "$DATE_PREFIX" ]]; then
    LINES=$(grep -h "^$DATE_PREFIX" "${LOG_FILES[@]}" || true)
else
    LINES=$(awk 1 "${LOG_FILES[@]}")
fi

LOG_NAMES=""
for f in "${LOG_FILES[@]}"; do
    LOG_NAMES="$LOG_NAMES ${f##*/}"
done

if [[ -z "$LINES" ]]; then
    echo "No log entries for: $LABEL"
    exit 0
fi

# --- Count calls per provider ---
CODEX_CALLS=$(echo "$LINES" | grep -c '\[codex\].*prompt_len' || true)
GEMINI_CALLS=$(echo "$LINES" | grep -c '\[gemini\].*prompt_len' || true)
CODEX_SUCCESS=$(echo "$LINES" | grep -c '\[codex\].*success' || true)
GEMINI_SUCCESS=$(echo "$LINES" | grep -c '\[gemini\].*success' || true)
CODEX_ERRORS=$(echo "$LINES" | grep -c '\[codex\].*\[ERROR\]' || true)
GEMINI_ERRORS=$(echo "$LINES" | grep -c '\[gemini\].*\[ERROR\]' || true)
CODEX_DRYRUN=$(echo "$LINES" | grep -c '\[codex\].*dry run complete' || true)
GEMINI_DRYRUN=$(echo "$LINES" | grep -c '\[gemini\].*dry run complete' || true)

# --- Sum prompt and response lengths ---
# Disable pipefail in this section: any grep returning rc=1 on no-match would
# kill the pipeline under set -e + pipefail (e.g. dry-run-only logs lack
# response_len; provider-absent logs lack [provider] tag). awk's END always
# prints "0" so missing matches naturally yield 0.
set +o pipefail
CODEX_PROMPT_CHARS=$(echo "$LINES" | grep '\[codex\]' | grep -oE 'prompt_len=[0-9]+' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}')
CODEX_RESP_CHARS=$(echo "$LINES" | grep '\[codex\]' | grep -oE 'response_len=[0-9]+' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}')
GEMINI_PROMPT_CHARS=$(echo "$LINES" | grep '\[gemini\]' | grep -oE 'prompt_len=[0-9]+' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}')
GEMINI_RESP_CHARS=$(echo "$LINES" | grep '\[gemini\]' | grep -oE 'response_len=[0-9]+' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}')
set -o pipefail

TOTAL_PROMPT=$((CODEX_PROMPT_CHARS + GEMINI_PROMPT_CHARS))
TOTAL_RESP=$((CODEX_RESP_CHARS + GEMINI_RESP_CHARS))

# --- Estimate tokens (rough: 1 token ~ 4 chars for English) ---
est_tokens() { echo $(( $1 / 4 )); }

# --- Format numbers with K suffix ---
fmt() {
    local n=$1
    if [[ $n -ge 1000000 ]]; then
        printf "%.1fM" "$(echo "scale=1; $n/1000000" | bc)"
    elif [[ $n -ge 1000 ]]; then
        printf "%.1fK" "$(echo "scale=1; $n/1000" | bc)"
    else
        echo "$n"
    fi
}

# --- Output ---
echo ""
echo -e "${CYAN}Multi-AI Usage Summary${NC}"
echo -e "${DIM}$LABEL${NC}"
echo ""
echo "Provider    Calls  Success  Errors  Dry-run"
echo "─────────── ────── ──────── ─────── ───────"
printf "%-11s %-6s %-8s %-7s %s\n" "Codex" "$CODEX_CALLS" "$CODEX_SUCCESS" "$CODEX_ERRORS" "$CODEX_DRYRUN"
printf "%-11s %-6s %-8s %-7s %s\n" "Gemini" "$GEMINI_CALLS" "$GEMINI_SUCCESS" "$GEMINI_ERRORS" "$GEMINI_DRYRUN"
echo ""
echo "Characters (prompt / response):"
echo "  Codex:  $(fmt $CODEX_PROMPT_CHARS) sent / $(fmt $CODEX_RESP_CHARS) received"
echo "  Gemini: $(fmt $GEMINI_PROMPT_CHARS) sent / $(fmt $GEMINI_RESP_CHARS) received"
echo -e "  ${DIM}Total:  $(fmt $TOTAL_PROMPT) sent / $(fmt $TOTAL_RESP) received${NC}"
echo ""
echo -e "Estimated tokens ${DIM}(~4 chars/token, rough)${NC}:"
echo "  ~$(fmt "$(est_tokens $TOTAL_PROMPT)") input + ~$(fmt "$(est_tokens $TOTAL_RESP)") output = ~$(fmt "$(est_tokens $((TOTAL_PROMPT + TOTAL_RESP)))") total"
echo ""
echo -e "${DIM}Log files (${LOG_COUNT}):${LOG_NAMES}${NC}"
