#!/usr/bin/env bash
# call-gemini.sh — agy (Antigravity CLI) wrapper for claude-prism
# Gemini provider via Google AI Pro OAuth. Replaces @google/gemini-cli
# (sunset 2026-06-18). Filename + [gemini] log tag kept for continuity.
# Usage:
#   call-gemini.sh "your prompt"
#   echo "code" | call-gemini.sh "review this"
#   call-gemini.sh -m model-name "your prompt"
#   call-gemini.sh --dry-run "your prompt"   # test without calling API
#   call-gemini.sh --no-tools "your prompt"  # tell Gemini not to use tools
#   call-gemini.sh --read-repo "your prompt" # let Gemini read this repo (off by default)

set -euo pipefail

MODEL="${GEMINI_MODEL:-}"
DRY_RUN=false
NO_TOOLS=false
READ_REPO=false
# Prepended by --no-tools. In agy headless mode a tool call that is denied can
# end the turn with no output (EMPTY_OUTPUT), even after earlier steps
# succeeded. It is only an instruction to the model; what keeps Gemini out of
# the project's files is "Workspace access" below. Opt-in: /pi-research relies
# on search.
NO_TOOLS_PREFIX="Everything you need is in this prompt: do not run commands, use tools, or read files."
LOG_DIR="${MULTI_AI_LOG_DIR:-$HOME/.claude/logs}"
mkdir -p "$LOG_DIR"

# --- Log rotation (Phase B, v0.14.4+) ---
# Monthly rotation: actual file is multi-ai-YYYY-MM.log; multi-ai.log is a
# symlink to the current month so analyze-log.sh / usage-summary.sh / external
# greppers see "latest view" transparently. Historical query: grep across
# multi-ai-*.log glob. Keep in sync with scripts/call-codex.sh.
LOG_FILE="$LOG_DIR/multi-ai-$(date -u +%Y-%m).log"
LOG_LATEST="$LOG_DIR/multi-ai.log"
# One-time migration: pre-rotation regular file → archive (mv -n is BSD-safe;
# concurrent wrappers race-losing see no-op since source already moved).
if [[ -e "$LOG_LATEST" && ! -L "$LOG_LATEST" ]]; then
    mv -n "$LOG_LATEST" "$LOG_DIR/multi-ai-archive-pre-rotation.log" 2>/dev/null || true
fi
# Maintain "latest" symlink to current month (ln -sf is POSIX atomic on rename).
ln -sf "$(basename "$LOG_FILE")" "$LOG_LATEST" 2>/dev/null || true

# --- Observability capture (Phase A1, v0.14.4+) ---
# Captured early so invoke line + heartbeat + end lines all reference same values.
# Keep in sync with scripts/call-codex.sh.
# CWD: tr strips \n and " to prevent log line splitting / quote escape (OWASP A09).
# CC_VER: AI_AGENT env-var is set by Claude Code harness; fallback "unknown" outside CC.
# CALLER: optional env-var set by skill template (direct / sub-agent / manual).
START_TS=$(date +%s)
MAIN_PID=$$
CALLER="${CLAUDE_PRISM_CALLER:-unknown}"
CWD=$(pwd | tr -d '\n"')
CC_VER="${AI_AGENT:-unknown}"

# --- Logging ---
_log() {
    local level="$1"; shift
    mkdir -p "$LOG_DIR"
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [gemini] [$level] [pid=$$] $*" >> "$LOG_FILE"
}

# --- Lifecycle observability (v0.12.3+) ---
# Distinguish "not invoked" from "invoked then SIGKILL'd" when diagnosing
# Claude Code 2026-04+ auto-background regressions (child gets killed,
# output file stays 0 bytes, ps shows no trace). SIGKILL is uncatchable —
# absence of SUCCESS/ERROR/SIGNAL after INVOKE = likely SIGKILL.
STAGE="entry"
_log_signal() {
    _log WARN "signal SIG$1 stage=$STAGE"
}
trap '_log_signal HUP' HUP
trap '_log_signal INT; exit 130' INT
trap '_log_signal TERM; exit 143' TERM
_log INFO "invoke ppid=$PPID stage=entry caller=\"$CALLER\" cwd=\"$CWD\" cc_ver=\"$CC_VER\" backend=agy"

# --- Parse flags ---
STAGE="parse_flags"
while [[ $# -gt 0 ]]; do
    case "$1" in
        -m|--model)
            [[ $# -ge 2 ]] || { echo "Error: -m requires a model name" >&2; exit 1; }
            MODEL="$2"; shift 2 ;;
        --dry-run)  DRY_RUN=true; shift ;;
        --no-tools) NO_TOOLS=true; shift ;;
        --read-repo) READ_REPO=true; shift ;;
        *) break ;;
    esac
done

PROMPT="${1:-}"

if [[ -z "$PROMPT" ]]; then
    echo "Usage: call-gemini.sh [-m model] [--dry-run] [--no-tools | --read-repo] \"prompt\"" >&2
    exit 1
fi

if [[ "$NO_TOOLS" == true && "$READ_REPO" == true ]]; then
    _log ERROR "--no-tools and --read-repo given together"
    echo "Error: --no-tools and --read-repo cannot be combined." >&2
    exit 1
fi

# none   = default: no access to files (see "Workspace access" below)
# repo   = --read-repo
# legacy = CLAUDE_PRISM_NO_ADD_DIR, which wins over --read-repo
REPO_ACCESS=none
[[ "$READ_REPO" == true ]] && REPO_ACCESS=repo
[[ -n "${CLAUDE_PRISM_NO_ADD_DIR:-}" ]] && REPO_ACCESS=legacy

# --- Append stdin if available ---
# Keep in sync with scripts/call-codex.sh — any edit to the stdin block must mirror.
# Only read stdin when it's an actual pipe or regular file — i.e. a source that
# will reach EOF. `! -t 0` alone deadlocks `cat` when Claude Code v0.12.3+
# subshells pass through a non-TTY stdin that never closes; allowing -f as well
# preserves `call-gemini.sh "..." < file.txt` redirect usage without silent drop.
STAGE="stdin_read"
if [[ ! -t 0 && ( -p /dev/stdin || -f /dev/stdin ) ]]; then
    STDIN_DATA=$(cat)
    PROMPT="${PROMPT}

${STDIN_DATA}"
fi

# Prefix before the size guard so it counts toward the limit.
if [[ "$NO_TOOLS" == true ]]; then
    PROMPT="${NO_TOOLS_PREFIX}

${PROMPT}"
fi

# --- ARG_MAX guard (agy 1.1.2+ prompt-via-arg limitation) ---
# Gemini-only: agy does not support stdin or --prompt-file; prompt is passed
# as -p arg, subject to OS execve limits (macOS ~1MB, Linux ~128KB per-arg).
# call-codex.sh pipes via stdin and is not subject to this limit.
# Linux caps a single argument at ~128KB (MAX_ARG_STRLEN), so the guard there
# is 120000 bytes. macOS has no per-arg cap, only ARG_MAX (~1MB) for args plus
# environment; 480000 bytes still admits every prompt the old character-count
# guard let through (120000 chars x at most 4 bytes per UTF-8 char).
# `${#PROMPT}` counts characters in a UTF-8 locale; a mostly-CJK prompt is
# ~3 bytes per character, so measure bytes explicitly.
case "$(uname -s)" in
    Darwin) PROMPT_LIMIT=480000 ;;
    *)      PROMPT_LIMIT=120000 ;;
esac
PROMPT_BYTES=$(printf '%s' "$PROMPT" | LC_ALL=C wc -c | tr -d ' \n')
if (( PROMPT_BYTES > PROMPT_LIMIT )); then
    _log ERROR "prompt_too_large prompt_bytes=$PROMPT_BYTES limit=$PROMPT_LIMIT"
    echo "Error: PROMPT_TOO_LARGE: prompt is ${PROMPT_BYTES} bytes, exceeds ${PROMPT_LIMIT}-byte limit for agy command-line delivery. Reduce input size or split into smaller calls." >&2
    exit 1
fi

_log INFO "model=${MODEL:-(default)} prompt_len=${#PROMPT} dry_run=$DRY_RUN no_tools=$NO_TOOLS repo_access=$REPO_ACCESS"

# --- Dry run mode (no binary needed) ---
STAGE="dry_run"
if [[ "$DRY_RUN" == true ]]; then
    echo "[DRY RUN] Would call: agy -p \"...\"${MODEL:+ --model $MODEL}"
    echo "[DRY RUN] Prompt length: ${#PROMPT} chars"
    echo "[DRY RUN] Repo access: $REPO_ACCESS"
    _log INFO "dry run complete"
    exit 0
fi

# --- Resolve agy binary ---
STAGE="binary_resolve"
AGY_BIN="${AGY_BIN:-}"
# GEMINI_BIN: deprecated alias from the pre-agy era, for setups that already
# re-pointed it at an agy binary (rename-not-revalue transition). Values that
# are not an executable named agy — e.g. a leftover path to the old gemini
# CLI, which would choke on agy-only flags like --print-timeout — are ignored
# with a WARN so resolution falls through to the candidate list below.
if [[ -z "$AGY_BIN" && -n "${GEMINI_BIN:-}" ]]; then
    if [[ -x "$GEMINI_BIN" && "$(basename "$GEMINI_BIN")" == "agy" ]]; then
        AGY_BIN="$GEMINI_BIN"
        _log WARN "GEMINI_BIN env-var is deprecated; rename to AGY_BIN"
    else
        gemini_bin_safe=$(printf '%s' "$GEMINI_BIN" | tr -d '\n"')
        _log WARN "ignoring deprecated GEMINI_BIN=\"$gemini_bin_safe\" (not an executable agy binary) — using standard agy resolution"
    fi
fi
if [[ -z "$AGY_BIN" ]]; then
    for candidate in \
        "$HOME/.local/bin/agy" \
        "$(command -v agy 2>/dev/null || true)" \
        "/usr/local/bin/agy"; do
        if [[ -n "$candidate" && -x "$candidate" ]]; then
            AGY_BIN="$candidate"
            break
        fi
    done
fi

if [[ -z "$AGY_BIN" ]]; then
    _log ERROR "agy CLI not found"
    echo "Error: CLI_NOT_FOUND: agy (Antigravity CLI) not installed. Install: curl -fsSL https://antigravity.google/cli/install.sh | bash" >&2
    exit 1
fi

# --- Execute ---
# NOTE: prompt delivery DIVERGES from call-codex.sh here.
#   gemini: -p "$PROMPT" < /dev/null  (agy 1.1.2+ treats -p value as prompt, ignores stdin)
#   codex:  printf | codex exec ... -  (stdin pipe, no ARG_MAX limit)
# Remaining blocks (timeout/heartbeat/first-byte/OUT_TMP) still mirror.
# Trade-off: prompt content is visible in `ps` output; acceptable until agy
# adds --prompt-file or stdin mode.
# Stream directly to stdout (no buffering) so callers that background this
# script can still capture output in real time.
STAGE="exec"
CMD=("$AGY_BIN")
[[ -n "$MODEL" ]] && CMD+=(--model "$MODEL")

# --- Workspace access (closed by default since 2026-12-25) ---
# agy reads far more than --add-dir names. Measured on agy 1.6.4 with random
# tokens in dummy files, called from inside a project and WITHOUT --add-dir:
# Gemini returned a project file, a git-ignored .claude/ file and a file outside
# the project, and had the project's AGENTS.md in context without opening it.
# The launch directory is agy's primary workspace, and its default Auto mode
# also reads files outside the workspace (1.5.14+) and runs commands it
# considers safe. So leaving out --add-dir is not enough. By default:
#   1. agy starts in an empty private directory, so no project rule files
#      (AGENTS.md, GEMINI.md, ...) are loaded and relative paths find nothing;
#   2. deny rules block its file, command and MCP tools. Deny beats every allow
#      rule and mode. --settings applies to this run only and saves nothing.
# Google search is not covered by these rules and keeps working.
# An agy without --settings rejects the flag: the call fails, nothing opens up.
#
# --read-repo grants the repo root and starts agy where the caller is. It adds
# no deny rules, so agy's own mode decides about commands, edits and files
# elsewhere. No bundled command uses it: they put what Gemini needs in the prompt.
#
# CLAUDE_PRISM_NO_ADD_DIR exists for the S3 recall benchmark and keeps what it
# always did: no --add-dir, launch directory unchanged, no deny rules. As
# measured above that leaves the project readable, --no-tools or not, so it is
# NOT a privacy switch. Leave it unset everywhere else.
AGY_DENY_SETTINGS='{"permissions":{"deny":["read_file(*)","write_file(*)","command(*)","mcp(*)"]}}'
case "$REPO_ACCESS" in
    none)   CMD+=(--settings "$AGY_DENY_SETTINGS") ;;
    repo)   CMD+=(--add-dir "$(command git rev-parse --show-toplevel 2>/dev/null || pwd)") ;;
    legacy) _log WARN "CLAUDE_PRISM_NO_ADD_DIR is set: the launch directory stays readable to Gemini" ;;
esac

# --- agy session log: which model actually answered (v0.16.1, gemini-only) ---
# GEMINI_MODEL is normally unset, so model= above logs "(default)" and agy
# picks the model itself — and agy self-upgrades several versions a week.
# agy writes one log file per run (cli-YYYYMMDD_HHMMSS.log) and names the
# selected model there as `label="..."`. Snapshot the file list here; after the
# run, the one file that was added is this call's. The format is undocumented,
# so this is best-effort and never touches rc or output: no new file or no
# label line → "unknown"; two or more new files (another agy run started
# meanwhile, so which one is ours cannot be told) → "ambiguous".
# No codex mirror: codex keeps its session files, so its model can be looked
# up afterwards; agy prunes its log dir (rule undocumented — files from
# September 2026 were gone by October 9), so the label is read right away.
# Placed before the temp files below are created: a failure past that point
# and before the EXIT trap is installed would leave them behind.
# `${HOME:-}`: under set -u an unset HOME must degrade to "unknown", not abort
# the call. `-f` (here and below) skips FIFOs, which would block grep forever.
AGY_LOG_DIR="${HOME:-}/.gemini/antigravity-cli/log"
_agy_logs() {
    local f
    for f in "$AGY_LOG_DIR"/cli-*.log; do
        [[ -f "$f" ]] && printf '%s\n' "${f##*/}"
    done
    return 0
}
AGY_LOGS_BEFORE=$(_agy_logs)

ERR_TMP=$(mktemp)
# Per-invocation OUT_TMP (v0.14.2+): prevents concurrent-tee interleaving when two
# sub-agents / sessions invoke this wrapper simultaneously. Symlink updated post-wait
# below. Keep in sync with scripts/call-codex.sh — mktemp + symlink block mirrors.
# BSD mktemp requires XXXXXX at end of template (pattern verified at TIMEOUT_MARKER).
# Phase 2 (v0.14.3+): CLAUDE_PRISM_OUT_TMP env-var lets caller (skill layer) own
# the path — eliminates cross-session same-provider fallback wrong-file selection
# on shared symlink. When unset, falls back to v0.14.2 legacy (mktemp in LOG_DIR).
OUT_TMP="${CLAUDE_PRISM_OUT_TMP:-$(mktemp "${LOG_DIR}/pi-gemini-last-XXXXXX")}"

# --- Soft-timeout: wall-clock guard (v0.14.0+) ---
# Keep in sync with scripts/call-codex.sh — any edit to the timeout block must mirror.
# Fires before the caller kills the script (e.g. the Claude Code Bash tool
# timeout) so the script exits with a structured marker (sentinel + log event +
# rc=124) rather than silent SIGKILL. The 110s default applies to direct wrapper
# calls; pi-* commands set CLAUDE_PRISM_TIMEOUT to 300 or 540, leaving at least
# 60s of headroom under the 600s Claude Code Bash tool limit.
# Mechanism: bg pipeline + watcher subshell + pkill -P parent + per-invocation
# marker file for unambiguous classification. Validated on Bash 5.3.9 + Bash 3.2.57
# (see .claude/pi-plans/soft-timeout-call-scripts.md).
TIMEOUT_S="${CLAUDE_PRISM_TIMEOUT:-110}"
# Upper bound 3600 (1h) prevents values that `sleep` rejects. On macOS BSD sleep,
# `sleep 9999999999` exits immediately with usage error, which under `set -e` in
# the watcher subshell kills the watcher before it can log or pkill — silently
# disabling the timeout guard entirely (the exact regression this change prevents).
if ! [[ "$TIMEOUT_S" =~ ^[1-9][0-9]*$ ]] || (( TIMEOUT_S > 3600 )); then
    _log WARN "invalid CLAUDE_PRISM_TIMEOUT=$TIMEOUT_S (must be integer 1..3600) — falling back to 110"
    TIMEOUT_S=110
fi

# agy's own print-mode timeout (default 5m) must stay strictly behind the
# wrapper's soft-timeout so the structured marker + rc=124 classification
# fires first; +30s buffer, Go duration format.
CMD+=(--print-timeout "$((TIMEOUT_S + 30))s")

# Per-invocation marker: solves PID reuse false positives. mktemp guarantees
# uniqueness; watcher writes non-empty content only when it actually fires, so
# parent can distinguish "we timed out" from "some prior pid=$$ invocation timed out".
TIMEOUT_MARKER=$(mktemp "${TMPDIR:-/tmp}/claude-prism-timeout.XXXXXX")

# --- First-byte detector marker (Phase A2 tri-state, v0.14.6+) ---
# Per-invocation marker; detector subshell writes unix-ts on first non-empty
# OUT_TMP observation; main shell reads after wait.
#
# Why private dir (mode 0700) instead of bare mktemp file: closes the
# mktemp-then-write TOCTOU race where an attacker with write access to
# TMPDIR could unlink + symlink-replace the marker between mktemp return
# and the detector's first write (bash `>` calls open(2) without O_NOFOLLOW).
# With mktemp -d, parent /tmp sticky bit + dir mode 0700 means only the
# current user can enter $_FIRST_BYTE_DIR, and the marker file itself
# doesn't exist until the detector writes — nothing to swap.
# Keep in sync with call-codex.sh.
_FIRST_BYTE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/claude-prism-fb.XXXXXX")
FIRST_BYTE_MARKER="$_FIRST_BYTE_DIR/ts"

# agy's launch directory (see "Workspace access"): empty and private by default.
# Kept apart from $_FIRST_BYTE_DIR so nothing else ever appears in it.
AGY_CWD="$PWD"
_AGY_EMPTY_DIR=""
if [[ "$REPO_ACCESS" == none ]]; then
    _AGY_EMPTY_DIR=$(mktemp -d "${TMPDIR:-/tmp}/claude-prism-cwd.XXXXXX")
    AGY_CWD="$_AGY_EMPTY_DIR"
    # A relative AGY_BIN must still resolve after the cd below.
    [[ "${CMD[0]}" == */* && "${CMD[0]}" != /* ]] && CMD[0]="$PWD/${CMD[0]}"
fi

# --- Stale-content defense (Phase A2 tri-state, v0.14.6+) ---
# tee opens OUT_TMP with O_TRUNC but lazily (after fork+exec). The detector
# subshell starts in parallel and may observe stale bytes from a pre-existing
# CLAUDE_PRISM_OUT_TMP (Phase 2 caller-owned path), falsely classifying a
# pure stall as method=measured with near-zero ms while output_bytes=0.
# Synchronously truncate regular files before the pipeline+detector race;
# skip non-regular (FIFO/socket) — `-f` guards elsewhere already reject
# those paths. Keep in sync with call-codex.sh.
if [ -f "$OUT_TMP" ]; then
    : > "$OUT_TMP" 2>/dev/null || true
fi

# Only agy changes directory, so relative caller paths (OUT_TMP, LOG_DIR) keep
# working. `exec` keeps agy a direct child of $$, which the watcher's
# `pkill -P $$` relies on. A failed cd ends the call instead of running agy in
# the project.
{ cd "$AGY_CWD" && exec "${CMD[@]}" -p "$PROMPT"; } < /dev/null 2>"$ERR_TMP" | tee "$OUT_TMP" &
LAST=$!

# --- First-byte detector subshell (Phase A2 tri-state, v0.14.6+) ---
# Polls OUT_TMP at 1s; writes ts and exits when [[ -s ]] OR when pipeline dies.
# Second-precision (BSD date no %N); ms-precision upgrade deferred to Phase A3.
# `-s` cheaper than wc -c (boolean check). Keep in sync with call-codex.sh.
FIRST_BYTE_POLL_S=1
(
    while :; do
        if [[ -f "$OUT_TMP" && -s "$OUT_TMP" ]]; then
            date +%s > "$FIRST_BYTE_MARKER"
            exit 0
        fi
        kill -0 "$LAST" 2>/dev/null || exit 0
        sleep "$FIRST_BYTE_POLL_S"
    done
) >/dev/null 2>&1 &
FBPID=$!

# --- Heartbeat subshell (Phase A1, v0.14.4+) ---
# Writes [DEBUG] alive line every 30s while pipeline runs. Two purposes:
#   1. Forensic timeline — bytes count per heartbeat reveals stall onset
#      (e.g. bytes stuck at N for 60s = upstream stalled at second 30).
#   2. Silent-kill death-time estimate — if Claude Code SIGKILLs wrapper,
#      last heartbeat ≈ death moment (SIGKILL is uncatchable, no exit log).
# DEBUG level: grep -E '\[(INFO|WARN|ERROR)\]' filters these out for daily monitoring;
# use `grep pid=N` for forensic full timeline. Keep in sync with scripts/call-codex.sh.
HEARTBEAT_INTERVAL_S=30
(
    while sleep "$HEARTBEAT_INTERVAL_S"; do
        kill -0 "$LAST" 2>/dev/null || break
        bytes=$([ -f "$OUT_TMP" ] && wc -c < "$OUT_TMP" 2>/dev/null | tr -d ' \n' || echo 0)
        elapsed=$(($(date +%s) - START_TS))
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [gemini] [DEBUG] [pid=$MAIN_PID] alive elapsed_s=$elapsed bytes=$bytes" >> "$LOG_FILE"
    done
) >/dev/null 2>&1 &
HBPID=$!

# Watcher: after sleep T, verify pipeline is still alive before firing.
# `kill -0` gate avoids boundary race where pipeline completes during sleep —
# without it, a natural-success run could still leave soft_timeout in the log.
# Order inside the gate: marker → log → pkill (so classification has truth even
# if pkill is a no-op on already-dead pipeline).
# The marker/log writes end in `|| true`: under `set -e` a failed write (full
# disk, unwritable log) would exit this subshell before pkill and silently
# disable the timeout.
# KILL escalation: `wait "$LAST"` below returns only once every process of the
# pipeline job has exited, so a CLI that ignores TERM keeps this wrapper blocked
# until it exits by itself, long after the soft-timeout fired. KILL_GRACE_S
# after TERM the watcher sends KILL to whatever is left. It ignores TERM first:
# it is a child of $$ too, and its own pkill would otherwise end it before the
# escalation. When TERM is enough, the main shell exits and its EXIT trap kills
# the watcher during the grace sleep, so the escalation never runs.
KILL_GRACE_S=5
(
    sleep "$TIMEOUT_S"
    if kill -0 "$LAST" 2>/dev/null; then
        echo "$TIMEOUT_S" > "$TIMEOUT_MARKER" || true
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [gemini] [WARN] [pid=$$] soft_timeout stage=exec elapsed_s=$TIMEOUT_S" >> "$LOG_FILE" || true
        trap '' TERM
        pkill -TERM -P $$ 2>/dev/null || true
        sleep "$KILL_GRACE_S" || true
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [gemini] [WARN] [pid=$$] soft_timeout kill_escalation grace_s=$KILL_GRACE_S" >> "$LOG_FILE" || true
        pkill -KILL -P $$ 2>/dev/null || true
    fi
) >/dev/null 2>&1 &
WPID=$!

# EXIT trap: kill watcher + heartbeat + first-byte detector + KILL-escalate any
# surviving pipeline members + clean temp files (incl. first-byte marker).
# SIGHUP still handled by _log_signal HUP trap (set earlier — preserves bg detach).
# DO NOT rm "$OUT_TMP" here — skill fallback reads it after this wrapper exits (v0.14.2 contract).
trap 'kill "$WPID" "$HBPID" "$FBPID" 2>/dev/null || true; pkill -KILL -P $$ 2>/dev/null || true; rm -f "$ERR_TMP" "$TIMEOUT_MARKER"; rm -rf "${_FIRST_BYTE_DIR:-}" ${_AGY_EMPTY_DIR:+"$_AGY_EMPTY_DIR"} 2>/dev/null || true' EXIT

# --- First-byte timestamp helper (Phase A2 tri-state, v0.14.6+) ---
# Sets FIRST_BYTE_MS and FIRST_BYTE_METHOD as globals (three states):
#   measured: detector observed first byte, marker has valid unix-ts
#   fallback: marker empty but OUT_TMP non-empty (race / fast-path);
#             ms value is wait-LAST exit time, NOT first-byte arrival.
#   na:       marker empty and OUT_TMP empty (pure stall / Mode A)
# Downstream consumers MUST filter on method=measured before using ms
# as latency. `tr -d ' \n'` + `^[0-9]+$` validate marker content (OWASP A09).
# Keep in sync with call-codex.sh.
_first_byte_meta() {
    local ts delta elapsed_now
    if [[ -s "$FIRST_BYTE_MARKER" ]]; then
        ts=$(tr -d ' \n' < "$FIRST_BYTE_MARKER" 2>/dev/null || printf '')
        if [[ "$ts" =~ ^[0-9]+$ ]]; then
            delta=$((ts - START_TS))
            (( delta < 0 )) && delta=0
            FIRST_BYTE_MS="$((delta * 1000))"
            FIRST_BYTE_METHOD="measured"
            return 0
        fi
    fi
    if [[ -f "$OUT_TMP" && -s "$OUT_TMP" ]]; then
        elapsed_now=$(($(date +%s) - START_TS))
        (( elapsed_now < 0 )) && elapsed_now=0
        FIRST_BYTE_MS="$((elapsed_now * 1000))"
        FIRST_BYTE_METHOD="fallback"
        return 0
    fi
    FIRST_BYTE_MS="NA"
    FIRST_BYTE_METHOD="na"
}

# --- agy session meta helper (v0.16.1, see the snapshot block above) ---
# Sets AGY_MODEL_LABEL and AGY_LOG_NAME as globals. The label pattern excludes
# `"` and newlines, and the file name is stripped of both, so neither can
# split or forge a log line (OWASP A09).
_agy_session_meta() {
    local f name new=0 ours="" label
    AGY_MODEL_LABEL="unknown"
    AGY_LOG_NAME="none"
    for f in "$AGY_LOG_DIR"/cli-*.log; do
        [[ -f "$f" ]] || continue
        name="${f##*/}"
        case $'\n'"$AGY_LOGS_BEFORE"$'\n' in
            *$'\n'"$name"$'\n'*) continue ;;
        esac
        new=$((new + 1))
        ours="$f"
    done
    if (( new > 1 )); then
        AGY_MODEL_LABEL="ambiguous"
        AGY_LOG_NAME="ambiguous($new)"
    elif (( new == 1 )); then
        AGY_LOG_NAME=$(printf '%s' "${ours##*/}" | tr -d '\n"')
        label=$(grep -m1 -o 'label="[^"]*"' "$ours" 2>/dev/null || true)
        label="${label#label=\"}"
        label="${label%\"}"
        [[ -n "$label" ]] && AGY_MODEL_LABEL="${label:0:100}"
    fi
    return 0
}

set +e
wait "$LAST" 2>/dev/null
rc=$?
set -e

# Reap first-byte detector only when already completed (avoid block on no-output paths).
# Capture FIRST_BYTE_MS + FIRST_BYTE_METHOD globals; used by both success and
# soft_timeout end-log paths. Keep in sync with call-codex.sh.
if [[ -s "$FIRST_BYTE_MARKER" ]]; then
    wait "$FBPID" 2>/dev/null || true
fi
_first_byte_meta

# Logged before any outcome branch so every exit path (success, soft-timeout,
# CLI error, EMPTY_OUTPUT, AUTH_ERROR) carries the model line.
_agy_session_meta
_log INFO "agy_session model_label=\"$AGY_MODEL_LABEL\" agy_log=\"$AGY_LOG_NAME\""

# Atomic symlink update (v0.14.2+): "pi-gemini-last.out" points to this invocation's
# OUT_TMP. Runs after wait so OUT_TMP is fully written. Not conditioned on rc —
# partial output from soft-timeout or error paths stays readable by skill diagnostics.
# Concurrent invocations each own their mktemp file; last ln -sf wins the symlink,
# matching "latest" semantics of the fallback. Keep in sync with scripts/call-codex.sh.
# `|| true`: symlink is best-effort observability; its failure must NOT mask the
# soft-timeout rc=143/137 classification that runs below (otherwise set -e exits
# with ln's rc and skill layer can't tell "timed out" from "CLI error").
# Phase 2 (v0.14.3+): legacy mode only. Env-var callers own $CLAUDE_PRISM_OUT_TMP
# path (may be outside LOG_DIR, where basename-relative symlink would dangle);
# they read their own OUT_TMP directly and don't need shared symlink.
if [ -z "${CLAUDE_PRISM_OUT_TMP:-}" ]; then
    ln -sf "$(basename "$OUT_TMP")" "${LOG_DIR}/pi-gemini-last.out" || true
fi

# Soft-timeout classification: rc=143/137 + non-empty marker = our watcher fired.
# Marker is per-invocation (mktemp), eliminating PID-reuse false positives that
# would occur if we grepped the shared log file by pid alone.
# output_bytes: 0 = upstream stall (no byte before kill); >0 = slow but progressing.
# `-f` guard rejects FIFO / device / symlink-to-blocking-source paths (Phase 2 env-var
# caller may supply non-regular file; wc would read-block indefinitely → re-hang).
# Keep in sync with scripts/call-codex.sh.
if { [[ $rc -eq 143 ]] || [[ $rc -eq 137 ]]; } && [[ -s "$TIMEOUT_MARKER" ]]; then
    # tr strips space AND newline: BSD wc may emit leading \n; unsanitized newline
    # in $out_bytes would split the log line (OWASP A09 Log Injection — same vector
    # err_text_safe defends below).
    out_bytes=$([ -f "$OUT_TMP" ] && wc -c < "$OUT_TMP" 2>/dev/null | tr -d ' \n' || echo 0)
    echo "[CLAUDE-PRISM: soft-timeout at STAGE=exec after ${TIMEOUT_S}s]" >&2
    _log ERROR "soft_timeout killed agy after ${TIMEOUT_S}s output_bytes=$out_bytes first_byte_ms=$FIRST_BYTE_MS first_byte_method=$FIRST_BYTE_METHOD"
    exit 124
fi

if [[ $rc -ne 0 ]]; then
    err_text=$(cat "$ERR_TMP")
    # Classify the error for better diagnostics
    err_lower=$(printf '%s' "$err_text" | tr '[:upper:]' '[:lower:]')
    if [[ $rc -eq 137 || $rc -eq 143 ]]; then
        diag="TIMEOUT: agy was killed (signal $((rc - 128))). Likely capacity issue or search grounding delay."
    elif [[ "$err_lower" =~ 429|rate.limit|quota|capacity ]]; then
        diag="RATE_LIMIT: Gemini backend returned 429/quota error. Check Google AI Pro quota or try again later."
    elif [[ "$err_lower" =~ permission.denied|eperm ]]; then
        diag="PERMISSION: Filesystem permission denied. Check temp directory and file permissions."
    elif [[ "$err_lower" =~ auth|oauth|token|credential|403 ]]; then
        diag="AUTH_ERROR: agy authentication failed. Run agy interactively to re-login."
    elif [[ "$err_lower" =~ network|connect|econnrefused|etimedout|dns ]]; then
        diag="NETWORK: Cannot reach the Gemini backend. Check internet connection."
    else
        diag="CLI_ERROR: agy exited with code $rc."
    fi
    # Strip newlines from $err_text before logging — CLI stderr can echo
    # prompt fragments that, if injected with "\n[INFO] [pid=N] ..." tokens,
    # would forge log entries (OWASP A09 Log Injection).
    err_text_safe=$(printf '%s' "$err_text" | tr '\n' ' ')
    _log ERROR "agy call failed ($diag): $err_text_safe"
    echo "Error: $diag" >&2
    [[ -n "$err_text" ]] && echo "Details: $err_text" >&2
    exit $rc
fi

# --- rc=0 content classification (agy migration, 2026-06-10) ---
# Failure modes that exit 0 and would otherwise be logged as success:
#   network failure  → empty stdout, empty stderr          (agy 1.0.6)
#   missing auth     → OAuth prompt text on STDOUT          (agy 1.0.6)
#   tool auto-denied → empty stdout, explanation on stderr  (agy 1.1.28 / 1.2.17 / 1.3.2):
#     headless print mode cannot ask for permission, so a tool call that needs
#     approval is denied, and the run can end without an answer.
# Classify on output content so the skill layer sees a real error instead of
# an empty file or an OAuth URL masquerading as a model response.
# EMPTY_OUTPUT relays agy's own stderr when there is any, and otherwise names
# no cause (GH #20): the old "likely network" text was wrong for all 4
# EMPTY_OUTPUTs of 2026-10-04..09 whose agy log survives — each one had a
# soft-deny line, and none of the 6 successes in that window did.
# Whitespace-only output counts as empty. LC_ALL=C: bytes that are invalid in
# the current locale must count as output instead of making grep fail.
# Keep in sync with scripts/call-codex.sh.
if [[ ! -f "$OUT_TMP" ]] || ! LC_ALL=C grep -q '[^[:space:]]' "$OUT_TMP" 2>/dev/null; then
    err_text=$(cat "$ERR_TMP" 2>/dev/null || true)
    if [[ -n "$err_text" ]]; then
        # Same newline strip as the CLI-error path below (OWASP A09).
        err_text_safe=$(printf '%s' "$err_text" | tr '\n' ' ')
        # The match only shapes the summary and the note below; agy's wording
        # is undocumented, so if it changes this degrades to a plain relay.
        # The summary leads the log message because analyze-log.sh shows
        # only its first 80 characters.
        tool_denied=false
        empty_summary="rc=0 with no output"
        if [[ "$err_text" == *auto-denied* || "$err_text" == *dangerously-skip-permissions* ]]; then
            tool_denied=true
            empty_summary="tool call auto-denied in headless mode"
        fi
        _log ERROR "agy call failed (EMPTY_OUTPUT: $empty_summary; agy stderr: $err_text_safe)"
        echo "Error: EMPTY_OUTPUT: agy exited 0 but produced no output (agy's explanation below)." >&2
        echo "Details: $err_text" >&2
        # agy's explanation ends by suggesting --dangerously-skip-permissions,
        # which this wrapper deliberately does not pass (see Workspace access
        # above): auto-approving every tool would let a model that is reading
        # untrusted input, such as a third-party diff, run shell commands.
        # Counter that advice and name the remedy that fits here.
        if [[ "$tool_denied" == true ]]; then
            echo "Note: claude-prism deliberately does not auto-approve agy tools (no --dangerously-skip-permissions); include what Gemini needs, such as command output or a diff, in the prompt instead." >&2
        fi
    else
        _log ERROR "agy call failed (EMPTY_OUTPUT: rc=0 with no output and empty stderr; cause not determined, agy_log=$AGY_LOG_NAME)"
        echo "Error: EMPTY_OUTPUT: agy exited 0 with no output and nothing on stderr; cause not determined. Check agy's log dir $AGY_LOG_DIR (this run: $AGY_LOG_NAME)." >&2
    fi
    exit 1
fi
# Dual-condition fingerprint: first-line prefix AND an OAuth URL in the body.
# Either alone is forgeable/mis-matchable (a model answer could start with the
# same sentence); together they only match agy's actual login transcript.
if grep -q '^Authentication required\.' <<< "$(head -1 "$OUT_TMP")" \
   && grep -q 'accounts\.google\.com/o/oauth2' "$OUT_TMP"; then
    _log ERROR "agy call failed (AUTH_ERROR: rc=0 with OAuth prompt — not logged in)"
    echo "Error: AUTH_ERROR: agy is not authenticated. Run agy interactively to log in." >&2
    exit 1
fi

STAGE="done"
_log INFO "success response_len=$(wc -c < "$OUT_TMP" | tr -d ' \n') elapsed_s=$(($(date +%s) - START_TS)) first_byte_ms=$FIRST_BYTE_MS first_byte_method=$FIRST_BYTE_METHOD"
