#!/usr/bin/env bash
# smoke-test.sh — Verify that scripts and CLIs are functional
# Usage: ./tests/smoke-test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

PASS=0
FAIL=0
SKIP=0

pass() { echo -e "  ${GREEN}PASS${NC} $*"; PASS=$((PASS + 1)); }
fail() { echo -e "  ${RED}FAIL${NC} $*"; FAIL=$((FAIL + 1)); }
skip() { echo -e "  ${YELLOW}SKIP${NC} $*"; SKIP=$((SKIP + 1)); }

# Log isolation: wrappers write to ${MULTI_AI_LOG_DIR:-$HOME/.claude/logs}, even
# on --dry-run. If the caller did not set it (CI does), point it at a private
# temp dir so tests without their own MULTI_AI_LOG_DIR prefix (Test 4/5, 8, 11,
# 12) never touch the real log. Only this self-created dir is removed on exit;
# a caller-supplied dir is left alone.
#
# T13_LOGDIRS collects every per-test temp dir (Test 6 onward) and is
# initialized here, before any test appends to it, so nothing added early is
# lost. The EXIT trap below is set unconditionally and removes both
# SMOKE_OWN_LOG_DIR (empty when the caller supplied MULTI_AI_LOG_DIR) and
# T13_LOGDIRS, covering an abort before Test 12. Test 12 replaces it with
# _t12_t13_cleanup, which removes the same dirs plus its own.
# Bash 3.2 + set -u: ${arr[@]+"${arr[@]}"} is the empty-array-safe expansion.
SMOKE_OWN_LOG_DIR=""
T13_LOGDIRS=()
if [[ -z "${MULTI_AI_LOG_DIR:-}" ]]; then
    SMOKE_OWN_LOG_DIR=$(mktemp -d)
    export MULTI_AI_LOG_DIR="$SMOKE_OWN_LOG_DIR"
fi
trap 'rm -rf ${SMOKE_OWN_LOG_DIR:+"$SMOKE_OWN_LOG_DIR"} ${T13_LOGDIRS[@]+"${T13_LOGDIRS[@]}"}' EXIT

echo ""
echo "╔══════════════════════════════════════════╗"
echo "║   claude-prism smoke test                ║"
echo "╚══════════════════════════════════════════╝"
echo ""

# ─── Test 1: Scripts exist and are executable ───
echo "1. Script files..."

for script in call-gemini.sh call-codex.sh; do
    if [[ -x "$SCRIPT_DIR/scripts/$script" ]]; then
        pass "$script exists and is executable"
    else
        fail "$script missing or not executable"
    fi
done

# ─── Test 2: Commands exist ───
echo ""
echo "2. Command files..."

for cmd in pi-ask-codex pi-ask-gemini pi-multi-review pi-plan pi-research pi-ui-design; do
    if [[ -f "$SCRIPT_DIR/commands/$cmd.md" ]]; then
        pass "/$(basename "$cmd") command definition exists"
    else
        fail "/$(basename "$cmd") command definition missing"
    fi
done

# ─── Test 3: CLI availability ───
echo ""
echo "3. External CLI availability..."

# agy (Antigravity CLI) — Gemini provider
if command -v agy &>/dev/null || [[ -x "$HOME/.local/bin/agy" ]]; then
    pass "agy CLI available"
else
    skip "agy CLI not installed (optional)"
fi

# Codex
if command -v codex &>/dev/null || [[ -x "$HOME/.npm-global/bin/codex" ]]; then
    pass "Codex CLI available"
else
    skip "Codex CLI not installed (optional)"
fi

# ─── Test 4: Dry run ───
echo ""
echo "4. Dry run tests..."

# Gemini dry run
DRY_GEMINI=$("$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "hello" 2>&1) || true
if grep -q "\[DRY RUN\]" <<< "$DRY_GEMINI"; then
    pass "call-gemini.sh --dry-run works"
else
    fail "call-gemini.sh --dry-run unexpected output: $DRY_GEMINI"
fi

# Codex dry run (needs git repo)
TEMP_REPO=$(mktemp -d)
git -C "$TEMP_REPO" init -q
DRY_CODEX=$(cd "$TEMP_REPO" && "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "hello" 2>&1) || true
rm -rf "$TEMP_REPO"
if grep -q "\[DRY RUN\]" <<< "$DRY_CODEX"; then
    pass "call-codex.sh --dry-run works"
else
    fail "call-codex.sh --dry-run unexpected output: $DRY_CODEX"
fi

# ─── Test 5: Logging ───
echo ""
echo "5. Logging..."

LOG_DIR="${MULTI_AI_LOG_DIR:-$HOME/.claude/logs}"
LOG_FILE="$LOG_DIR/multi-ai.log"

if [[ -f "$LOG_FILE" ]]; then
    RECENT=$(tail -2 "$LOG_FILE" | grep -c "dry_run=true" || true)
    if [[ "$RECENT" -ge 1 ]]; then
        pass "Dry run calls were logged to $LOG_FILE"
    else
        fail "Log file exists but dry run entries not found"
    fi
else
    fail "Log file not created at $LOG_FILE"
fi

# ─── Test 6: Usage summary script ───
echo ""
echo "6. Usage summary..."

if [[ -x "$SCRIPT_DIR/scripts/usage-summary.sh" ]]; then
    pass "usage-summary.sh exists and is executable"
else
    fail "usage-summary.sh missing or not executable"
fi

# Isolated LOG_DIR + fake-fast CLI to generate one success entry, then summarise.
# (Phase B rotation note: prod multi-ai.log became symlink to current month, which
# may be empty of success entries; isolation makes this test deterministic.)
T6_LD=$(mktemp -d); T13_LOGDIRS+=("$T6_LD")
T6_FAKE="$T6_LD/fake-fast"
cat > "$T6_FAKE" <<'T6FAKE'
#!/bin/bash
cat > /dev/null 2>&1 || true
echo "fake-done"
T6FAKE
chmod +x "$T6_FAKE"
MULTI_AI_LOG_DIR="$T6_LD" CODEX_BIN="$T6_FAKE" \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1 || true
SUMMARY_OUT=$(MULTI_AI_LOG_DIR="$T6_LD" "$SCRIPT_DIR/scripts/usage-summary.sh" --all 2>&1) || true
if grep -q "Provider" <<< "$SUMMARY_OUT"; then
    pass "usage-summary.sh --all produces output"
else
    fail "usage-summary.sh unexpected output: $SUMMARY_OUT"
fi

# ─── Test 7: retired scripts (v0.19.0) ───
# No command writes review-insights.jsonl since /pi-code-review was folded
# into /pi-multi-review --codex-only, so the script that read it is gone.
# calibrate-timeout.sh left timed-out calls out of its p99, so it suggested
# timeouts that were too short; nothing called it.
echo ""
echo "7. Retired scripts..."

if [[ ! -e "$SCRIPT_DIR/scripts/review-insights.sh" ]]; then
    pass "T7.1 review-insights.sh is no longer shipped"
else
    fail "T7.1 review-insights.sh still in scripts/"
fi

if [[ ! -e "$SCRIPT_DIR/scripts/calibrate-timeout.sh" ]]; then
    pass "T7.2 calibrate-timeout.sh is no longer shipped"
else
    fail "T7.2 calibrate-timeout.sh still in scripts/"
fi

# ─── Test 8: CI review script ───
echo ""
echo "8. CI review script..."

if [[ -x "$SCRIPT_DIR/scripts/ci-review.sh" ]]; then
    pass "ci-review.sh exists and is executable"
else
    fail "ci-review.sh missing or not executable"
fi

# Dry run (no API keys needed, --dry-run exits before reading input)
DRY_CI=$("$SCRIPT_DIR/scripts/ci-review.sh" --dry-run 2>&1) || true
if [[ "$DRY_CI" == *"[DRY RUN]"* ]]; then
    pass "ci-review.sh --dry-run works"
else
    fail "ci-review.sh --dry-run unexpected output: $DRY_CI"
fi

# No input and no API keys → error
NO_INPUT_RESULT=$("$SCRIPT_DIR/scripts/ci-review.sh" 2>&1 || true)
if grep -qi "error" <<< "$NO_INPUT_RESULT"; then
    pass "ci-review.sh reports error when no input provided"
else
    fail "ci-review.sh no-input error handling unexpected: $NO_INPUT_RESULT"
fi

# ─── Test 9: GitHub Actions workflow ───
echo ""
echo "9. GitHub Actions workflow..."

if [[ -f "$SCRIPT_DIR/.github/workflows/ai-review.yml" ]]; then
    pass "ai-review.yml workflow exists"
else
    fail "ai-review.yml workflow missing"
fi

# ─── Test 10: Domain detection ───
echo ""
echo "10. Domain detection..."

if [[ -x "$SCRIPT_DIR/scripts/detect-domain.sh" ]]; then
    pass "detect-domain.sh exists and is executable"
else
    fail "detect-domain.sh missing or not executable"
fi

# Pure frontend
result=$(printf 'src/App.tsx\ncomponents/Header.tsx\nstyles/main.css\n' \
    | "$SCRIPT_DIR/scripts/detect-domain.sh")
if [[ "$result" == "frontend" ]]; then
    pass "detect-domain: pure frontend → frontend"
else
    fail "detect-domain: pure frontend expected 'frontend', got '$result'"
fi

# Pure backend
result=$(printf 'api/handler.go\nmodels/user.go\nmigrations/001.sql\n' \
    | "$SCRIPT_DIR/scripts/detect-domain.sh")
if [[ "$result" == "backend" ]]; then
    pass "detect-domain: pure backend → backend"
else
    fail "detect-domain: pure backend expected 'backend', got '$result'"
fi

# Mixed → fullstack
result=$(printf 'src/App.tsx\napi/handler.go\n' \
    | "$SCRIPT_DIR/scripts/detect-domain.sh")
if [[ "$result" == "fullstack" ]]; then
    pass "detect-domain: mixed → fullstack"
else
    fail "detect-domain: mixed expected 'fullstack', got '$result'"
fi

# Empty input → fullstack
result=$(echo "" | "$SCRIPT_DIR/scripts/detect-domain.sh")
if [[ "$result" == "fullstack" ]]; then
    pass "detect-domain: empty input → fullstack"
else
    fail "detect-domain: empty input expected 'fullstack', got '$result'"
fi

# Neutral extensions → fullstack
result=$(printf 'utils/helper.ts\nconfig.json\nindex.js\n' \
    | "$SCRIPT_DIR/scripts/detect-domain.sh")
if [[ "$result" == "fullstack" ]]; then
    pass "detect-domain: neutral files → fullstack"
else
    fail "detect-domain: neutral expected 'fullstack', got '$result'"
fi

# ─── Test 11: Codex sandbox downgrade outside git repo ───
echo ""
echo "11. Error handling..."

if command -v codex &>/dev/null || [[ -x "$HOME/.npm-global/bin/codex" ]]; then
    TEMP_DIR=$(mktemp -d)
    NO_GIT_RESULT=$(cd "$TEMP_DIR" && "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "test" 2>&1 || true)
    rm -rf "$TEMP_DIR"
    if grep -q -- "--skip-git-repo-check" <<< "$NO_GIT_RESULT"; then
        pass "call-codex.sh passes --skip-git-repo-check outside git repo"
    else
        fail "call-codex.sh no-git --skip-git-repo-check missing: $NO_GIT_RESULT"
    fi

    # Drift-proof: wrapper's sandbox value MUST appear in codex CLI's possible values list.
    # Guards against codex CLI renaming/removing sandbox modes (e.g. 0.130.0 dropped 'none')
    # silently breaking the wrapper. Extracts both sides and asserts subset.
    WRAPPER_SANDBOX=$(echo "$NO_GIT_RESULT" | grep -oE -- "--sandbox [a-z-]+" | head -1 | awk '{print $2}')
    CODEX_VALID=$(codex exec --help 2>&1 | grep -A 4 -- "--sandbox <SANDBOX_MODE>" | grep -oE "\[possible values:.*\]" | head -1)
    if [[ -n "$WRAPPER_SANDBOX" ]] && grep -q -- "$WRAPPER_SANDBOX" <<< "$CODEX_VALID"; then
        pass "call-codex.sh sandbox value '$WRAPPER_SANDBOX' is in codex CLI valid list"
    else
        fail "DRIFT: wrapper uses sandbox='$WRAPPER_SANDBOX' but codex valid list is $CODEX_VALID"
    fi
else
    skip "Codex no-git sandbox test skipped (Codex CLI not installed)"
fi

# ─── Test 12: Stdin regression scenarios ───
# Guards against the v0.12.3→v0.12.5 bug shapes: silent drop on file redirect,
# deadlock on non-EOF stdin. Any edit to the stdin block in call-{codex,gemini}.sh
# must keep these six cases green. Assertions check exact prompt_len so that a
# silent truncation (appending only separators or fragments of stdin) still fails.
#
# Intentionally excluded: inherited non-EOF fd (anonymous pipe via /dev/fd). FIFO
# is not a valid proxy (guard's -p predicate returns true for named pipes, so it
# blocks on cat instead of skipping), and macOS lacks `timeout`. See
# .claude/pi-plans/stdin-duplication-evaluation.md Simplify Review for details.
echo ""
echo "12. Stdin regression..."

STDIN_FIXTURE_DIR=$(mktemp -d)
STDIN_CODEX_REPO=$(mktemp -d)
T13_DIR=""
# T13_LOGDIRS is initialized at the top of the file (log isolation block) and
# already holds Test 6's dir by now; do not reset it here.
# shellcheck disable=SC2329  # invoked via trap
_t12_t13_cleanup() {
    # Bash 3.2 + set -u: "${arr[@]}" on empty array aborts. ${arr[@]+"${arr[@]}"}
    # is the standard empty-array-safe guard (same shape as ${T13_DIR:+...}).
    # SMOKE_OWN_LOG_DIR is empty when the caller supplied MULTI_AI_LOG_DIR.
    rm -rf "$STDIN_FIXTURE_DIR" "$STDIN_CODEX_REPO" ${T13_DIR:+"$T13_DIR"} ${T13_LOGDIRS[@]+"${T13_LOGDIRS[@]}"} \
        ${SMOKE_OWN_LOG_DIR:+"$SMOKE_OWN_LOG_DIR"}
}
# Replaces the log-isolation EXIT trap set near the top (one EXIT handler only);
# that trap's SMOKE_OWN_LOG_DIR and T13_LOGDIRS cleanup is carried over above.
trap _t12_t13_cleanup EXIT

STDIN_FIXTURE="$STDIN_FIXTURE_DIR/fixture.txt"
STDIN_PAYLOAD="hi from stdin"
printf '%s\n' "$STDIN_PAYLOAD" > "$STDIN_FIXTURE"

# Prompt length accounting when guard consumes stdin:
#   PROMPT = "q" + "\n\n" + STDIN_DATA
# STDIN_DATA is $(cat), which strips the trailing newline echo/printf adds, so
# it equals STDIN_PAYLOAD byte-for-byte. Expected = 1 + 2 + len(payload).
STDIN_EXPECT_CONSUMED=$(( 1 + 2 + ${#STDIN_PAYLOAD} ))
STDIN_EXPECT_SKIPPED=1

git -C "$STDIN_CODEX_REPO" init -q

_check_prompt_len() {
    local label="$1" output="$2" expected="$3" len
    len=$(grep -oE 'Prompt length: [0-9]+' <<< "$output" | grep -oE '[0-9]+' | head -1 || true)
    if [[ "$len" == "$expected" ]]; then
        pass "$label (prompt_len=$len)"
    else
        fail "$label: expected len=$expected, got '$len'"
    fi
}

STDIN_OUT=$(printf '%s\n' "$STDIN_PAYLOAD" | "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" 2>&1 || true)
_check_prompt_len "call-gemini.sh stdin via pipe" "$STDIN_OUT" "$STDIN_EXPECT_CONSUMED"

STDIN_OUT=$("$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" < "$STDIN_FIXTURE" 2>&1 || true)
_check_prompt_len "call-gemini.sh stdin via file redirect" "$STDIN_OUT" "$STDIN_EXPECT_CONSUMED"

STDIN_OUT=$("$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" < /dev/null 2>&1 || true)
_check_prompt_len "call-gemini.sh stdin from /dev/null skipped" "$STDIN_OUT" "$STDIN_EXPECT_SKIPPED"

STDIN_OUT=$(cd "$STDIN_CODEX_REPO" && printf '%s\n' "$STDIN_PAYLOAD" | "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" 2>&1 || true)
_check_prompt_len "call-codex.sh stdin via pipe" "$STDIN_OUT" "$STDIN_EXPECT_CONSUMED"

STDIN_OUT=$(cd "$STDIN_CODEX_REPO" && "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" < "$STDIN_FIXTURE" 2>&1 || true)
_check_prompt_len "call-codex.sh stdin via file redirect" "$STDIN_OUT" "$STDIN_EXPECT_CONSUMED"

STDIN_OUT=$(cd "$STDIN_CODEX_REPO" && "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" < /dev/null 2>&1 || true)
_check_prompt_len "call-codex.sh stdin from /dev/null skipped" "$STDIN_OUT" "$STDIN_EXPECT_SKIPPED"

# Cleanup handled by EXIT trap set above.

# ─── Test 13: Soft-timeout regression scenarios (v0.14.0+) ───
# Guards against regressions in the CLAUDE_PRISM_TIMEOUT wall-clock guard block
# in call-{codex,gemini}.sh. Uses fake CLI binaries (shell scripts) injected via
# CODEX_BIN / AGY_BIN env vars so no real API calls are made.
# 5 assertions: normal path (rc=0), timeout fires (rc=124 + sentinel + log event),
# custom TIMEOUT=5 honoured, no orphan processes, gemini mirror fires identically.
# T13.7-T13.9 add $(...) capture checks (GH #24): the caller must not wait on
# orphaned background sleeps.
echo ""
echo "13. Soft-timeout regression..."

T13_DIR=$(mktemp -d)
T13_FAKE_SLOW="$T13_DIR/fake-slow-cli"
T13_FAKE_FAST="$T13_DIR/fake-fast-cli"

cat > "$T13_FAKE_SLOW" <<'FAKESLOW'
#!/bin/bash
# Consume stdin first (avoids SIGPIPE on printf upstream), then hang.
cat > /dev/null 2>&1 || true
sleep 30
echo "slow-done"
FAKESLOW
chmod +x "$T13_FAKE_SLOW"

cat > "$T13_FAKE_FAST" <<'FAKEFAST'
#!/bin/bash
cat > /dev/null 2>&1 || true
echo "fake-done"
FAKEFAST
chmod +x "$T13_FAKE_FAST"

# T13.1 Normal completion under timeout (codex, fast CLI, TIMEOUT=10)
T13_LD1=$(mktemp -d); T13_LOGDIRS+=("$T13_LD1")
set +e
MULTI_AI_LOG_DIR="$T13_LD1" CODEX_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=10 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > "$T13_LD1/out" 2> "$T13_LD1/err"
T13_RC1=$?
set -e
if [[ $T13_RC1 -eq 0 ]] && \
   ! grep -q "CLAUDE-PRISM: soft-timeout" "$T13_LD1/err" && \
   ! grep -q "soft_timeout" "$T13_LD1/multi-ai.log" && \
   grep -q "success response_len" "$T13_LD1/multi-ai.log"; then
    pass "T13.1 codex normal completion under timeout (rc=0, no sentinel, no soft_timeout log event)"
else
    fail "T13.1 codex normal: expected rc=0 + no sentinel + no soft_timeout log + success log, got rc=$T13_RC1; err=$(cat "$T13_LD1/err")"
fi

# T13.2 Timeout fires (codex, slow CLI, TIMEOUT=2)
T13_LD2=$(mktemp -d); T13_LOGDIRS+=("$T13_LD2")
set +e
MULTI_AI_LOG_DIR="$T13_LD2" CODEX_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > "$T13_LD2/out" 2> "$T13_LD2/err"
T13_RC2=$?
set -e
if [[ $T13_RC2 -eq 124 ]] && \
   grep -q "CLAUDE-PRISM: soft-timeout at STAGE=exec after 2s" "$T13_LD2/err" && \
   grep -q "soft_timeout stage=exec elapsed_s=2" "$T13_LD2/multi-ai.log"; then
    pass "T13.2 codex timeout fires (rc=124 + sentinel + log event)"
else
    fail "T13.2 codex timeout: expected rc=124 + sentinel + log, got rc=$T13_RC2; err=$(cat "$T13_LD2/err")"
fi

# T13.3 Custom CLAUDE_PRISM_TIMEOUT=5 honoured (~5s, tolerance ±2s)
T13_LD3=$(mktemp -d); T13_LOGDIRS+=("$T13_LD3")
T13_START=$(date +%s)
set +e
MULTI_AI_LOG_DIR="$T13_LD3" CODEX_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=5 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
set -e
T13_ELAPSED=$(( $(date +%s) - T13_START ))
if (( T13_ELAPSED >= 3 && T13_ELAPSED <= 8 )); then
    pass "T13.3 codex custom TIMEOUT=5 honoured (elapsed=${T13_ELAPSED}s)"
else
    fail "T13.3 codex custom TIMEOUT=5: expected elapsed~5s, got ${T13_ELAPSED}s"
fi

# T13.4 No orphan processes after timeout fires
# Brief settle delay to let OS reap zombies.
# pgrep -f sees the whole machine: match this run's temp dir, so another smoke
# run at the same time is not reported as an orphan. basename, not the full
# path: the pattern is a regex and $TMPDIR may contain regex characters.
sleep 1
T13_ORPHAN=$(pgrep -f "$(basename "$T13_DIR")/fake-slow-cli" 2>/dev/null | head -3 || true)
if [[ -z "$T13_ORPHAN" ]]; then
    pass "T13.4 no orphan fake-slow-cli processes after timeout fires"
else
    fail "T13.4 orphan pids found: $T13_ORPHAN"
fi

# T13.6 Invalid TIMEOUT value (Codex review Finding 1 regression guard):
# Large values like 9999999999 are rejected by macOS BSD sleep, which would
# silently disable the timeout guard entirely if the validation only checked
# integer format. Upper bound 3600 forces these into the fallback path.
T13_LD6=$(mktemp -d); T13_LOGDIRS+=("$T13_LD6")
set +e
MULTI_AI_LOG_DIR="$T13_LD6" CODEX_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=9999999999 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > "$T13_LD6/out" 2> "$T13_LD6/err"
T13_RC6=$?
set -e
if [[ $T13_RC6 -eq 0 ]] && \
   grep -q "invalid CLAUDE_PRISM_TIMEOUT=9999999999" "$T13_LD6/multi-ai.log" && \
   grep -q "success response_len" "$T13_LD6/multi-ai.log"; then
    pass "T13.6 overflow TIMEOUT falls back to 110 with WARN log (Finding 1 regression guard)"
else
    fail "T13.6 overflow TIMEOUT: expected rc=0 + WARN fallback log, got rc=$T13_RC6"
fi

# T13.5 Gemini mirror fires identically (sanity check on byte-sync)
T13_LD5=$(mktemp -d); T13_LOGDIRS+=("$T13_LD5")
set +e
MULTI_AI_LOG_DIR="$T13_LD5" AGY_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T13_LD5/out" 2> "$T13_LD5/err"
T13_RC5=$?
set -e
if [[ $T13_RC5 -eq 124 ]] && \
   grep -q "CLAUDE-PRISM: soft-timeout at STAGE=exec after 2s" "$T13_LD5/err" && \
   grep -q "\[gemini\].*soft_timeout stage=exec elapsed_s=2" "$T13_LD5/multi-ai.log"; then
    pass "T13.5 gemini timeout mirrors codex (rc=124 + sentinel + [gemini] log event)"
else
    fail "T13.5 gemini timeout: expected rc=124 + sentinel + [gemini] log, got rc=$T13_RC5"
fi

# T13.7-T13.9 Command-substitution capture returns promptly (GH #24 regression guard).
# The pi-* templates capture wrapper output with wrapper_out=$(... 2>&1), which
# waits for EOF on every write end of the pipe. The background subshells
# (first-byte detector / heartbeat / watcher) used to inherit stdout, so their
# orphaned `sleep` kept the pipe open and the caller waited the full TIMEOUT
# (or the 30s heartbeat interval) even when the provider answered instantly.
# T13.1-T13.6 redirect to files and never exercise this path.

# T13.7 codex, fast CLI, TIMEOUT=40, $(...) capture: caller gets output in <3s
T13_LD7=$(mktemp -d); T13_LOGDIRS+=("$T13_LD7")
T13_START=$(date +%s)
set +e
T13_OUT7=$(MULTI_AI_LOG_DIR="$T13_LD7" CODEX_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=40 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" < /dev/null 2>&1)
T13_RC7=$?
set -e
T13_EL7=$(( $(date +%s) - T13_START ))
if [[ $T13_RC7 -eq 0 ]] && (( T13_EL7 < 3 )) && [[ "$T13_OUT7" == *fake-done* ]]; then
    pass "T13.7 codex \$(...) capture returns promptly (elapsed=${T13_EL7}s, TIMEOUT=40)"
else
    fail "T13.7 codex \$(...) capture: expected rc=0 + <3s + fake-done, got rc=$T13_RC7 elapsed=${T13_EL7}s"
fi

# T13.8 codex, slow CLI, TIMEOUT=5, $(...) capture: soft-timeout still fires and
# the caller returns soon after it (the 30s heartbeat sleep must not hold the pipe)
T13_LD8=$(mktemp -d); T13_LOGDIRS+=("$T13_LD8")
T13_START=$(date +%s)
set +e
T13_OUT8=$(MULTI_AI_LOG_DIR="$T13_LD8" CODEX_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=5 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" < /dev/null 2>&1)
T13_RC8=$?
set -e
T13_EL8=$(( $(date +%s) - T13_START ))
if [[ $T13_RC8 -eq 124 ]] && (( T13_EL8 >= 3 && T13_EL8 <= 9 )) && \
   [[ "$T13_OUT8" == *"CLAUDE-PRISM: soft-timeout"* ]]; then
    pass "T13.8 codex \$(...) capture with soft-timeout (rc=124 + sentinel, elapsed=${T13_EL8}s)"
else
    fail "T13.8 codex \$(...) soft-timeout: expected rc=124 + 3-9s + sentinel, got rc=$T13_RC8 elapsed=${T13_EL8}s"
fi

# T13.9 gemini mirror of T13.7 (Keep in sync sibling guard)
T13_LD9=$(mktemp -d); T13_LOGDIRS+=("$T13_LD9")
T13_START=$(date +%s)
set +e
T13_OUT9=$(MULTI_AI_LOG_DIR="$T13_LD9" AGY_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=40 \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" < /dev/null 2>&1)
T13_RC9=$?
set -e
T13_EL9=$(( $(date +%s) - T13_START ))
if [[ $T13_RC9 -eq 0 ]] && (( T13_EL9 < 3 )) && [[ "$T13_OUT9" == *fake-done* ]]; then
    pass "T13.9 gemini \$(...) capture returns promptly (elapsed=${T13_EL9}s, TIMEOUT=40)"
else
    fail "T13.9 gemini \$(...) capture: expected rc=0 + <3s + fake-done, got rc=$T13_RC9 elapsed=${T13_EL9}s"
fi

# ─── Test 14: Phase A1 observability (v0.14.4+) ───
# Guards regressions in: invoke-line caller/cwd/cc_ver fields, success-line
# elapsed_s/first_byte_ms fields, soft_timeout-line first_byte_ms field.
# Heartbeat firing is verified out-of-band (ad-hoc) due to 30s interval cost;
# smoke守 fast assertions only — heartbeat code is < 10 lines and shellcheck-clean.
echo ""
echo "14. Phase A1 observability fields..."

# T14.1 invoke line contains caller/cwd/cc_ver (dry-run path, fast)
T14_LD1=$(mktemp -d); T13_LOGDIRS+=("$T14_LD1")
MULTI_AI_LOG_DIR="$T14_LD1" CLAUDE_PRISM_CALLER="smoke-T14" \
    "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" > /dev/null 2>&1
if grep -q 'invoke .*caller="smoke-T14"' "$T14_LD1/multi-ai.log" && \
   grep -q 'invoke .*cwd="' "$T14_LD1/multi-ai.log" && \
   grep -q 'invoke .*cc_ver="' "$T14_LD1/multi-ai.log"; then
    pass "T14.1 codex invoke line contains caller/cwd/cc_ver fields"
else
    fail "T14.1 codex invoke missing observability fields"
fi

# T14.2 gemini mirror — same fields (Keep in sync sibling guard)
T14_LD2=$(mktemp -d); T13_LOGDIRS+=("$T14_LD2")
MULTI_AI_LOG_DIR="$T14_LD2" CLAUDE_PRISM_CALLER="smoke-T14" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" > /dev/null 2>&1
if grep -q 'invoke .*caller="smoke-T14"' "$T14_LD2/multi-ai.log" && \
   grep -q 'invoke .*cwd="' "$T14_LD2/multi-ai.log" && \
   grep -q 'invoke .*cc_ver="' "$T14_LD2/multi-ai.log"; then
    pass "T14.2 gemini invoke line mirrors codex (caller/cwd/cc_ver fields)"
else
    fail "T14.2 gemini invoke missing observability fields"
fi

# T14.3 success line contains elapsed_s + first_byte_ms (codex fast CLI)
T14_LD3=$(mktemp -d); T13_LOGDIRS+=("$T14_LD3")
MULTI_AI_LOG_DIR="$T14_LD3" CODEX_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=10 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
if grep -qE 'success.*elapsed_s=[0-9]+.*first_byte_ms=(NA|[0-9]+) first_byte_method=(measured|fallback|na)' "$T14_LD3/multi-ai.log"; then
    pass "T14.3 success line contains elapsed_s + first_byte_ms + first_byte_method (Phase A2 tri-state, strict ms/method)"
else
    fail "T14.3 success line missing observability end fields"
fi

# T14.4 soft_timeout ERROR line contains first_byte_ms
T14_LD4=$(mktemp -d); T13_LOGDIRS+=("$T14_LD4")
set +e
MULTI_AI_LOG_DIR="$T14_LD4" CODEX_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
set -e
if grep -qE 'soft_timeout killed.*first_byte_ms=NA first_byte_method=na' "$T14_LD4/multi-ai.log"; then
    pass "T14.4 soft_timeout ERROR contains first_byte_ms=NA + first_byte_method=na (pure stall path)"
else
    fail "T14.4 soft_timeout ERROR missing first_byte_ms or first_byte_method"
fi

# T14.5 every pi-*.md skill that calls a wrapper must set CLAUDE_PRISM_CALLER on
# that invocation (without it, log entries fall back to caller="unknown" and
# per-skill p99 analysis breaks). An alias that only runs another command
# (/pi-code-review) calls no wrapper, so the command it runs sets the caller.
T14_MISSING_CALLER=()
for f in "$SCRIPT_DIR"/commands/pi-*.md; do
    grep -q -E "call-(codex|gemini)\.sh" "$f" || continue
    grep -q "CLAUDE_PRISM_CALLER=" "$f" || T14_MISSING_CALLER+=("$(basename "$f")")
done
if [ ${#T14_MISSING_CALLER[@]} -eq 0 ]; then
    pass "T14.5 all pi-*.md skills set CLAUDE_PRISM_CALLER"
else
    fail "T14.5 missing CLAUDE_PRISM_CALLER in: ${T14_MISSING_CALLER[*]}"
fi

# ─── Test 15: Phase B log rotation (v0.14.4+) ───
# Guards: (1) writes go to monthly file multi-ai-YYYY-MM.log;
# (2) multi-ai.log becomes symlink pointing to current month;
# (3) one-time migration archives pre-rotation regular file.
echo ""
echo "15. Phase B log rotation..."
T15_MONTH=$(date -u +%Y-%m)

# T15.1 Fresh dir — wrapper writes to monthly file + creates symlink
T15_LD1=$(mktemp -d); T13_LOGDIRS+=("$T15_LD1")
MULTI_AI_LOG_DIR="$T15_LD1" "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" > /dev/null 2>&1
if [[ -f "$T15_LD1/multi-ai-$T15_MONTH.log" ]] && \
   [[ -L "$T15_LD1/multi-ai.log" ]] && \
   [[ "$(readlink "$T15_LD1/multi-ai.log")" == "multi-ai-$T15_MONTH.log" ]]; then
    pass "T15.1 fresh dir: monthly file + symlink created"
else
    fail "T15.1 expected multi-ai-$T15_MONTH.log + symlink, got: $(ls -la "$T15_LD1")"
fi

# T15.2 Pre-existing regular multi-ai.log → archived on first run
T15_LD2=$(mktemp -d); T13_LOGDIRS+=("$T15_LD2")
echo "old-data" > "$T15_LD2/multi-ai.log"
MULTI_AI_LOG_DIR="$T15_LD2" "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" > /dev/null 2>&1
if [[ -f "$T15_LD2/multi-ai-archive-pre-rotation.log" ]] && \
   [[ "$(cat "$T15_LD2/multi-ai-archive-pre-rotation.log")" == "old-data" ]] && \
   [[ -L "$T15_LD2/multi-ai.log" ]]; then
    pass "T15.2 pre-existing regular file archived + symlink replaces it"
else
    fail "T15.2 archive migration failed: $(ls -la "$T15_LD2")"
fi

# T15.3 Existing symlink (re-run) → idempotent (no double-archive)
T15_LD3=$(mktemp -d); T13_LOGDIRS+=("$T15_LD3")
MULTI_AI_LOG_DIR="$T15_LD3" "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" > /dev/null 2>&1
MULTI_AI_LOG_DIR="$T15_LD3" "$SCRIPT_DIR/scripts/call-codex.sh" --dry-run "q" > /dev/null 2>&1
if [[ ! -f "$T15_LD3/multi-ai-archive-pre-rotation.log" ]] && \
   [[ -L "$T15_LD3/multi-ai.log" ]] && \
   [[ "$(grep -c 'invoke' "$T15_LD3/multi-ai-$T15_MONTH.log")" == "2" ]]; then
    pass "T15.3 second run: idempotent, no spurious archive"
else
    fail "T15.3 idempotency broken: $(ls -la "$T15_LD3")"
fi

# T15.4 Gemini mirrors codex (Keep in sync sibling guard)
T15_LD4=$(mktemp -d); T13_LOGDIRS+=("$T15_LD4")
MULTI_AI_LOG_DIR="$T15_LD4" "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" > /dev/null 2>&1
if [[ -f "$T15_LD4/multi-ai-$T15_MONTH.log" ]] && [[ -L "$T15_LD4/multi-ai.log" ]]; then
    pass "T15.4 gemini wrapper rotation mirrors codex"
else
    fail "T15.4 gemini rotation missing"
fi

# ─── Test 16: Phase A2 first-byte detector tri-state (v0.14.6+) ───
# Guards: (1) detector subshell emits first_byte_ms + first_byte_method;
# (2) three-state contract (measured/fallback/na) honored across short-success,
# long-success, pure-stall, mid-stall paths; (3) no orphan detector procs or
# marker files survive parent exit; (4) field vocabulary strictly bounded;
# (5) gemini wrapper mirrors codex (byte-sync sibling guard).
echo ""
echo "16. Phase A2 first-byte detector tri-state..."

# Build extra fakes for T16.2 (slow-progress) and T16.4 (mid-stall).
# Reuse T13_FAKE_SLOW (pure stall) and T13_FAKE_FAST (instant) for T16.1/T16.3/T16.5.
T16_FAKE_PROGRESS="$T13_DIR/fake-progress-cli"
T16_FAKE_MID_STALL="$T13_DIR/fake-mid-stall-cli"

cat > "$T16_FAKE_PROGRESS" <<'FAKEPROGRESS'
#!/bin/bash
# Write 1 byte, sleep 3s (detector wins race), write remainder, exit cleanly.
cat > /dev/null 2>&1 || true
printf 'a'
sleep 3
printf 'bcdef\n'
FAKEPROGRESS
chmod +x "$T16_FAKE_PROGRESS"

cat > "$T16_FAKE_MID_STALL" <<'FAKEMID'
#!/bin/bash
# Write 1 byte then hang. Used to verify detector measures first byte then
# watcher kills on TIMEOUT (mid-stall: method=measured + output_bytes>=1).
cat > /dev/null 2>&1 || true
printf 'x'
sleep 30
echo "should-not-reach"
FAKEMID
chmod +x "$T16_FAKE_MID_STALL"

# T16.1 Short-success: fast CLI, detector may race (measured or fallback acceptable, never na)
T16_LD1=$(mktemp -d); T13_LOGDIRS+=("$T16_LD1")
MULTI_AI_LOG_DIR="$T16_LD1" CODEX_BIN="$T13_FAKE_FAST" CLAUDE_PRISM_TIMEOUT=10 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
if grep -qE 'success.*first_byte_method=(measured|fallback)' "$T16_LD1/multi-ai.log" && \
   ! grep -qE 'success.*first_byte_method=na' "$T16_LD1/multi-ai.log"; then
    pass "T16.1 short-success: method ∈ {measured, fallback}, never na"
else
    fail "T16.1 short-success: expected method ∈ {measured, fallback}, log: $(grep success "$T16_LD1/multi-ai.log")"
fi

# T16.2 Long-success (slow-progress): detector wins race, method=measured strictly
T16_LD2=$(mktemp -d); T13_LOGDIRS+=("$T16_LD2")
MULTI_AI_LOG_DIR="$T16_LD2" CODEX_BIN="$T16_FAKE_PROGRESS" CLAUDE_PRISM_TIMEOUT=15 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
if grep -qE 'success.*first_byte_method=measured' "$T16_LD2/multi-ai.log"; then
    pass "T16.2 long-success (slow-progress): method=measured strictly"
else
    fail "T16.2 long-success: expected method=measured, log: $(grep success "$T16_LD2/multi-ai.log")"
fi

# T16.3 Pure stall (Mode A): T13_FAKE_SLOW (cat + sleep 30) + TIMEOUT=2.
# Expected: method=na + ms=NA + output_bytes=0
T16_LD3=$(mktemp -d); T13_LOGDIRS+=("$T16_LD3")
set +e
MULTI_AI_LOG_DIR="$T16_LD3" CODEX_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
set -e
if grep -qE 'soft_timeout killed.*output_bytes=0 first_byte_ms=NA first_byte_method=na' "$T16_LD3/multi-ai.log"; then
    pass "T16.3 pure stall (Mode A): output_bytes=0 + ms=NA + method=na"
else
    fail "T16.3 pure stall: expected ms=NA + method=na + bytes=0, log: $(grep soft_timeout "$T16_LD3/multi-ai.log")"
fi

# T16.4 Mid-stall: write 1 byte then hang, TIMEOUT=2.
# Expected: method=measured + ms numeric + output_bytes>=1
T16_LD4=$(mktemp -d); T13_LOGDIRS+=("$T16_LD4")
set +e
MULTI_AI_LOG_DIR="$T16_LD4" CODEX_BIN="$T16_FAKE_MID_STALL" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-codex.sh" "q" > /dev/null 2>&1
set -e
if grep -qE 'soft_timeout killed.*output_bytes=[1-9][0-9]* first_byte_ms=[0-9]+ first_byte_method=measured' "$T16_LD4/multi-ai.log"; then
    pass "T16.4 mid-stall: output_bytes>=1 + ms numeric + method=measured"
else
    fail "T16.4 mid-stall: expected method=measured + ms numeric + bytes>=1, log: $(grep soft_timeout "$T16_LD4/multi-ai.log")"
fi

# T16.5 Gemini mirror — pure stall on gemini wrapper (byte-sync sibling guard)
T16_LD5=$(mktemp -d); T13_LOGDIRS+=("$T16_LD5")
set +e
MULTI_AI_LOG_DIR="$T16_LD5" AGY_BIN="$T13_FAKE_SLOW" CLAUDE_PRISM_TIMEOUT=2 \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > /dev/null 2>&1
set -e
if grep -qE '\[gemini\].*soft_timeout killed.*output_bytes=0 first_byte_ms=NA first_byte_method=na' "$T16_LD5/multi-ai.log"; then
    pass "T16.5 gemini pure stall mirrors codex (method=na)"
else
    fail "T16.5 gemini mirror failed, log: $(grep soft_timeout "$T16_LD5/multi-ai.log")"
fi

# T16.6 Orphan cleanup contract: detector subshell is anonymous (no argv
# string match), so BSD pgrep can't reliably observe it. Instead, marker
# DIR presence is the EXIT trap cleanup contract — `rm -rf _FIRST_BYTE_DIR`
# in the trap is the only place markers are removed. A surviving marker dir
# proves the trap failed (which also implies detector orphan, since both
# share the same trap line). Brief settle delay matches T13.4 pattern.
# Pattern `claude-prism-fb.*` matches the private-dir prefix (security
# upgrade from per-file `claude-prism-first-byte.*` to mktemp -d 0700 dir).
sleep 1
T16_ORPHAN_MARKERS=$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'claude-prism-fb.*' -mmin -1 2>/dev/null | head -3 || true)
if [[ -z "$T16_ORPHAN_MARKERS" ]]; then
    pass "T16.6 no orphan first-byte marker dirs after wrapper exit (EXIT trap cleanup contract)"
else
    fail "T16.6 orphan marker dirs found (EXIT trap cleanup broken): $T16_ORPHAN_MARKERS"
fi

# T16.7 Tri-state vocabulary strict: union of first_byte_method values across
# T16.1-T16.5 logs MUST be subset of {measured, fallback, na}. Token-boundary
# regex `[^ ]+` (rather than `[a-zA-Z_]+`) catches drift values like
# `measured-unsafe` or `na123` that would otherwise prefix-reduce to a valid
# token and false-pass the strict-vocabulary assertion below.
T16_METHODS=$(cat "$T16_LD1/multi-ai.log" "$T16_LD2/multi-ai.log" "$T16_LD3/multi-ai.log" "$T16_LD4/multi-ai.log" "$T16_LD5/multi-ai.log" 2>/dev/null \
    | grep -oE 'first_byte_method=[^ ]+' | sort -u)
T16_BAD=$(echo "$T16_METHODS" | grep -vE '^first_byte_method=(measured|fallback|na)$' || true)
if [[ -z "$T16_BAD" ]]; then
    pass "T16.7 first_byte_method vocabulary strict (observed: $(echo "$T16_METHODS" | tr '\n' ' '))"
else
    fail "T16.7 unexpected first_byte_method value: $T16_BAD"
fi

# ─── Test 17: rc=0 content classification (agy migration, 2026-06-10) ───
# agy exits rc=0 on network failure (empty stdout) and on missing auth (OAuth
# prompt on stdout) — empirically verified on agy 1.0.6. The wrapper must
# classify these from output content instead of trusting rc. Fake CLIs
# injected via AGY_BIN; no real API calls.
echo ""
echo "17. rc=0 content classification..."

T17_DIR=$(mktemp -d); T13_LOGDIRS+=("$T17_DIR")
T17_FAKE_EMPTY="$T17_DIR/fake-empty-cli"
T17_FAKE_AUTH="$T17_DIR/fake-auth-cli"

cat > "$T17_FAKE_EMPTY" <<'FAKEEMPTY'
#!/bin/bash
cat > /dev/null 2>&1 || true
exit 0
FAKEEMPTY
chmod +x "$T17_FAKE_EMPTY"

cat > "$T17_FAKE_AUTH" <<'FAKEAUTH'
#!/bin/bash
cat > /dev/null 2>&1 || true
echo "Authentication required. Please visit the URL to log in:"
echo "  https://accounts.google.com/o/oauth2/auth?client_id=fake"
echo ""
echo "Error: authentication timed out."
exit 0
FAKEAUTH
chmod +x "$T17_FAKE_AUTH"

# T17.1 empty output + rc=0 → EMPTY_OUTPUT, exit 1. stderr is empty too, so
# the wrapper must not guess a cause (GH #20: it used to blame the network).
# HOME → temp dir: the wrapper lists agy's log dir, never read the real one.
T17_LD1=$(mktemp -d); T13_LOGDIRS+=("$T17_LD1")
set +e
HOME="$T17_LD1" MULTI_AI_LOG_DIR="$T17_LD1" AGY_BIN="$T17_FAKE_EMPTY" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T17_LD1/out" 2> "$T17_LD1/err"
T17_RC1=$?
set -e
if [[ $T17_RC1 -eq 1 ]] && \
   grep -q "EMPTY_OUTPUT" "$T17_LD1/err" && \
   grep -q "EMPTY_OUTPUT" "$T17_LD1/multi-ai.log" && \
   ! grep -qi "network" "$T17_LD1/err" && \
   ! grep -qi "EMPTY_OUTPUT.*network" "$T17_LD1/multi-ai.log"; then
    pass "T17.1 rc=0 + empty output classified EMPTY_OUTPUT (rc=1 + stderr + log, no guessed cause)"
else
    fail "T17.1 EMPTY_OUTPUT: expected rc=1 + diagnostics without a guessed cause, got rc=$T17_RC1; err=$(cat "$T17_LD1/err")"
fi

# T17.2 OAuth prompt + rc=0 → AUTH_ERROR, exit 1 (dual-condition fingerprint:
# first-line prefix AND OAuth URL marker must both match)
T17_LD2=$(mktemp -d); T13_LOGDIRS+=("$T17_LD2")
set +e
HOME="$T17_LD2" MULTI_AI_LOG_DIR="$T17_LD2" AGY_BIN="$T17_FAKE_AUTH" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T17_LD2/out" 2> "$T17_LD2/err"
T17_RC2=$?
set -e
if [[ $T17_RC2 -eq 1 ]] && \
   grep -q "AUTH_ERROR" "$T17_LD2/err" && \
   grep -q "AUTH_ERROR" "$T17_LD2/multi-ai.log"; then
    pass "T17.2 rc=0 + OAuth prompt classified AUTH_ERROR (rc=1 + stderr + log)"
else
    fail "T17.2 AUTH_ERROR: expected rc=1 + diagnostics, got rc=$T17_RC2; err=$(cat "$T17_LD2/err")"
fi

# ─── Test 18: agy session meta + EMPTY_OUTPUT explanation (v0.16.1) ───
# Every gemini call logs the model agy actually used, read from the one file
# agy added to its log dir during the call — or unknown / ambiguous when that
# cannot be told — without touching rc or output. On rc=0 + empty stdout,
# agy's own stderr explanation is relayed instead of a guessed cause (GH #20).
# HOME → per-test temp dir, so the real agy log dir is never read; the fake
# CLIs write their own log files there.
echo ""
echo "18. agy session meta + EMPTY_OUTPUT explanation..."

T18_DIR=$(mktemp -d); T13_LOGDIRS+=("$T18_DIR")
T18_FAKE_LABELED="$T18_DIR/fake-labeled-cli"
T18_FAKE_TWOLOGS="$T18_DIR/fake-twologs-cli"
T18_FAKE_DENIED="$T18_DIR/fake-denied-cli"

# Log lines copied from a real agy 1.3.2 log (2026-10-09), model name changed.
cat > "$T18_FAKE_LABELED" <<'FAKELABELED'
#!/bin/bash
d="$HOME/.gemini/antigravity-cli/log"; mkdir -p "$d"
printf '%s\n' \
  'I1009 19:06:38.977053       1 model_config_manager.go:327] Propagating selected model override to backend: label="Gemini 9.9 Test (High)"' \
  'I1009 19:06:40.734110     454 model_config_manager.go:327] Propagating selected model override to backend: label="Gemini 9.9 Test (High)"' \
  > "$d/cli-20991231_235959.log"
echo "PONG"
FAKELABELED
chmod +x "$T18_FAKE_LABELED"

cat > "$T18_FAKE_TWOLOGS" <<'FAKETWOLOGS'
#!/bin/bash
d="$HOME/.gemini/antigravity-cli/log"; mkdir -p "$d"
echo 'label="Gemini 9.9 Test (High)"' > "$d/cli-20991231_235958.log"
echo 'label="Gemini 9.9 Test (High)"' > "$d/cli-20991231_235959.log"
echo "PONG"
FAKETWOLOGS
chmod +x "$T18_FAKE_TWOLOGS"

# stderr text verbatim from agy 1.3.2 (2026-10-09 probe: a prompt that made
# the model run `pwd` → rc=0, stdout empty, this on stderr).
cat > "$T18_FAKE_DENIED" <<'FAKEDENIED'
#!/bin/bash
d="$HOME/.gemini/antigravity-cli/log"; mkdir -p "$d"
printf '%s\n' \
  'I1009 19:06:38.977053       1 model_config_manager.go:327] Propagating selected model override to backend: label="Gemini 9.9 Test (High)"' \
  'I1009 19:06:45.700209     508 tool_confirmation_manager.go:212] Print mode: soft-denying tool confirmation "RunCommand" at step 2' \
  > "$d/cli-20991231_235959.log"
echo 'jetski: no output produced — a tool required the "command" permission that headless mode cannot prompt for, so it was auto-denied. Add an allow-rule under permissions.allow in settings.json (e.g. command(<target>)). Alternatively, re-run with --dangerously-skip-permissions to auto-approve all tools.' >&2
exit 0
FAKEDENIED
chmod +x "$T18_FAKE_DENIED"

# T18.1 one new log file → its label is logged; a file that existed before the
# call (different model) must not be picked up; rc + output pass through.
T18_LD1=$(mktemp -d); T13_LOGDIRS+=("$T18_LD1")
mkdir -p "$T18_LD1/.gemini/antigravity-cli/log"
echo 'label="Old Model"' > "$T18_LD1/.gemini/antigravity-cli/log/cli-20200101_000000.log"
set +e
HOME="$T18_LD1" MULTI_AI_LOG_DIR="$T18_LD1" AGY_BIN="$T18_FAKE_LABELED" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T18_LD1/out" 2> "$T18_LD1/err"
T18_RC1=$?
set -e
if [[ $T18_RC1 -eq 0 ]] && [[ "$(cat "$T18_LD1/out")" == "PONG" ]] && \
   grep -q 'agy_session model_label="Gemini 9.9 Test (High)" agy_log="cli-20991231_235959.log"' "$T18_LD1/multi-ai.log" && \
   ! grep -q "Old Model" "$T18_LD1/multi-ai.log"; then
    pass "T18.1 model label read from the one new agy log (pre-existing log ignored, rc/output intact)"
else
    fail "T18.1 model label: rc=$T18_RC1 out=$(cat "$T18_LD1/out"); log=$(grep agy_session "$T18_LD1/multi-ai.log" || echo '(no agy_session line)')"
fi

# T18.2 no new log file (agy log dir absent) → unknown, rc + output intact
T18_LD2=$(mktemp -d); T13_LOGDIRS+=("$T18_LD2")
set +e
HOME="$T18_LD2" MULTI_AI_LOG_DIR="$T18_LD2" AGY_BIN="$T13_FAKE_FAST" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T18_LD2/out" 2> "$T18_LD2/err"
T18_RC2=$?
set -e
if [[ $T18_RC2 -eq 0 ]] && [[ "$(cat "$T18_LD2/out")" == "fake-done" ]] && \
   grep -q 'agy_session model_label="unknown" agy_log="none"' "$T18_LD2/multi-ai.log"; then
    pass "T18.2 no new agy log → model_label=unknown (rc/output intact)"
else
    fail "T18.2 unknown: rc=$T18_RC2 out=$(cat "$T18_LD2/out"); log=$(grep agy_session "$T18_LD2/multi-ai.log" || echo '(no agy_session line)')"
fi

# T18.3 two new log files (a concurrent agy run) → ambiguous, never a guess
T18_LD3=$(mktemp -d); T13_LOGDIRS+=("$T18_LD3")
set +e
HOME="$T18_LD3" MULTI_AI_LOG_DIR="$T18_LD3" AGY_BIN="$T18_FAKE_TWOLOGS" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T18_LD3/out" 2> "$T18_LD3/err"
T18_RC3=$?
set -e
if [[ $T18_RC3 -eq 0 ]] && [[ "$(cat "$T18_LD3/out")" == "PONG" ]] && \
   grep -q 'agy_session model_label="ambiguous"' "$T18_LD3/multi-ai.log"; then
    pass "T18.3 two new agy logs → model_label=ambiguous (rc/output intact)"
else
    fail "T18.3 ambiguous: rc=$T18_RC3 out=$(cat "$T18_LD3/out"); log=$(grep agy_session "$T18_LD3/multi-ai.log" || echo '(no agy_session line)')"
fi

# T18.4 tool auto-denied (rc=0, empty stdout, explanation on stderr) →
# EMPTY_OUTPUT relays agy's words, names no network, and counters agy's
# --dangerously-skip-permissions advice; the model line is logged on this
# error path too.
T18_LD4=$(mktemp -d); T13_LOGDIRS+=("$T18_LD4")
set +e
HOME="$T18_LD4" MULTI_AI_LOG_DIR="$T18_LD4" AGY_BIN="$T18_FAKE_DENIED" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T18_LD4/out" 2> "$T18_LD4/err"
T18_RC4=$?
set -e
if [[ $T18_RC4 -eq 1 ]] && \
   grep -q "EMPTY_OUTPUT" "$T18_LD4/err" && grep -q "auto-denied" "$T18_LD4/err" && \
   grep -q "EMPTY_OUTPUT: tool call auto-denied in headless mode; agy stderr: jetski" "$T18_LD4/multi-ai.log" && \
   ! grep -qi "network" "$T18_LD4/err" && \
   grep -q "deliberately does not auto-approve" "$T18_LD4/err" && \
   grep -q 'agy_session model_label="Gemini 9.9 Test (High)"' "$T18_LD4/multi-ai.log"; then
    pass "T18.4 auto-denied tool → EMPTY_OUTPUT relays agy's stderr + counter-note (no network guess, model logged)"
else
    fail "T18.4 auto-denied: rc=$T18_RC4; err=$(cat "$T18_LD4/err"); log=$(grep -E 'EMPTY_OUTPUT|agy_session' "$T18_LD4/multi-ai.log" || echo '(none)')"
fi

# T18.5 HOME unset → the lookup degrades to unknown instead of aborting the
# call under set -u (with AGY_BIN + MULTI_AI_LOG_DIR set, nothing else in the
# wrapper needs HOME).
T18_LD5=$(mktemp -d); T13_LOGDIRS+=("$T18_LD5")
set +e
env -u HOME MULTI_AI_LOG_DIR="$T18_LD5" AGY_BIN="$T13_FAKE_FAST" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" "q" > "$T18_LD5/out" 2> "$T18_LD5/err"
T18_RC5=$?
set -e
if [[ $T18_RC5 -eq 0 ]] && [[ "$(cat "$T18_LD5/out")" == "fake-done" ]] && \
   grep -q 'agy_session model_label="unknown"' "$T18_LD5/multi-ai.log"; then
    pass "T18.5 HOME unset → model_label=unknown, call unaffected"
else
    fail "T18.5 HOME unset: rc=$T18_RC5 out=$(cat "$T18_LD5/out"); err=$(cat "$T18_LD5/err")"
fi

# ─── Test 19: integrity manifest coverage + npm-subset install (GH #23) ───
# checksums.sha256 must cover every file install.sh deploys (scripts/*.sh,
# commands/*.md) plus install.sh / uninstall.sh — four CI-only scripts were
# never enrolled (#23). Channels ship different subsets: the npm package
# leaves those scripts out (package.json "files"), and the v0.14.6 / v0.15.0
# npm installs aborted because the manifest named files the package lacked.
# T19.2 / T19.3 copy the exact npm file set (asked from npm itself, not
# re-derived) and run the real install.sh on it with HOME in a temp dir.
echo ""
echo "19. Integrity manifest coverage + npm-subset install..."

T19_EXPECTED=$(cd "$SCRIPT_DIR" && printf '%s\n' scripts/*.sh commands/*.md install.sh uninstall.sh | LC_ALL=C sort)
T19_LISTED=$(awk '{print $2}' "$SCRIPT_DIR/checksums.sha256" | LC_ALL=C sort)
if [[ "$T19_EXPECTED" == "$T19_LISTED" ]]; then
    pass "T19.1 checksums.sha256 covers exactly scripts/*.sh + commands/*.md + install.sh + uninstall.sh"
else
    T19_MISSING=$(LC_ALL=C comm -23 <(printf '%s\n' "$T19_EXPECTED") <(printf '%s\n' "$T19_LISTED") | tr '\n' ' ')
    T19_EXTRA=$(LC_ALL=C comm -13 <(printf '%s\n' "$T19_EXPECTED") <(printf '%s\n' "$T19_LISTED") | tr '\n' ' ')
    fail "T19.1 manifest coverage drift — missing: ${T19_MISSING:-none}; extra: ${T19_EXTRA:-none}"
fi

if command -v npm &>/dev/null && command -v node &>/dev/null; then
    T19_DIR=$(mktemp -d); T13_LOGDIRS+=("$T19_DIR")
    T19_PKG="$T19_DIR/pkg"
    # --cache keeps npm's cache/logs inside the temp dir; no lifecycle scripts run.
    T19_NPM_FILES=$(cd "$SCRIPT_DIR" && npm pack --dry-run --json --ignore-scripts --cache "$T19_DIR/npm-cache" 2>/dev/null \
        | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{for(const f of JSON.parse(s)[0].files)console.log(f.path)})' \
        || true)
    _t19_copy_pkg() {  # $1 = destination dir; copies the npm file set
        local f
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            mkdir -p "$1/$(dirname "$f")"
            cp -p "$SCRIPT_DIR/$f" "$1/$f"
        done <<< "$T19_NPM_FILES"
    }
    _t19_copy_pkg "$T19_PKG"
    T19_ABSENT=0
    while read -r _ path; do
        [[ -f "$T19_PKG/$path" ]] || T19_ABSENT=$((T19_ABSENT + 1))
    done < "$SCRIPT_DIR/checksums.sha256"

    # T19.2 untouched npm subset installs; manifest entries for files the
    # package does not ship are skipped, not failed.
    set +e
    HOME="$T19_DIR/home2" bash "$T19_PKG/install.sh" > "$T19_DIR/install2.out" 2>&1
    T19_RC2=$?
    set -e
    if [[ $T19_RC2 -eq 0 ]] && grep -q "All checksums verified" "$T19_DIR/install2.out" && \
       [[ -f "$T19_DIR/home2/.claude/scripts/call-codex.sh" ]] && \
       [[ -f "$T19_DIR/home2/.claude/commands/pi-askall.md" ]]; then
        pass "T19.2 npm package subset installs ($T19_ABSENT manifest entries not shipped, skipped)"
    else
        fail "T19.2 npm subset install: rc=$T19_RC2 npm_files=$(grep -c . <<< "$T19_NPM_FILES"); $(grep -i -E 'checksum|FAILED' "$T19_DIR/install2.out" | head -3 | tr '\n' ' ')"
    fi

    # T19.3 a shipped file altered → install aborts before deploying anything
    # (skipping absent entries must not weaken the check on present ones).
    echo "# tampered" >> "$T19_PKG/scripts/call-codex.sh"
    set +e
    HOME="$T19_DIR/home3" bash "$T19_PKG/install.sh" > "$T19_DIR/install3.out" 2>&1
    T19_RC3=$?
    set -e
    if [[ $T19_RC3 -ne 0 ]] && grep -q "Checksum verification failed" "$T19_DIR/install3.out" && \
       [[ ! -e "$T19_DIR/home3/.claude/scripts/call-codex.sh" ]]; then
        pass "T19.3 altered file in npm subset → install aborts (rc=$T19_RC3, nothing deployed)"
    else
        fail "T19.3 tamper check: rc=$T19_RC3; deployed=$([[ -e "$T19_DIR/home3/.claude/scripts/call-codex.sh" ]] && echo yes || echo no)"
    fi

    # T19.4 manifest without a trailing newline: its last entry is still
    # checked (a skipped last line would let that file through unverified).
    T19_PKG4="$T19_DIR/pkg4"
    _t19_copy_pkg "$T19_PKG4"
    printf '%s' "$(cat "$T19_PKG4/checksums.sha256")" > "$T19_PKG4/checksums.sha256"
    T19_LAST=$(tail -n 1 "$T19_PKG4/checksums.sha256" | awk '{print $2}')
    echo "# tampered" >> "$T19_PKG4/$T19_LAST"
    set +e
    HOME="$T19_DIR/home4" bash "$T19_PKG4/install.sh" > "$T19_DIR/install4.out" 2>&1
    T19_RC4=$?
    set -e
    if [[ $T19_RC4 -ne 0 ]] && grep -q "Checksum verification failed" "$T19_DIR/install4.out"; then
        pass "T19.4 manifest without trailing newline → last entry ($T19_LAST) still verified"
    else
        fail "T19.4 last manifest line skipped: altered $T19_LAST passed, rc=$T19_RC4"
    fi

    # T19.5 every script a command invokes ships in the npm package. T19.2's
    # install skips manifest entries the package lacks, so it cannot tell the
    # deliberate omissions (CI-only scripts) from a forgotten runtime script
    # in package.json "files" — that would install fine and break at run time.
    T19_NEEDED=$(grep -oh -E 'scripts/[A-Za-z0-9_.-]+\.sh' "$SCRIPT_DIR"/commands/*.md | LC_ALL=C sort -u || true)
    T19_UNSHIPPED=$(LC_ALL=C comm -23 <(printf '%s\n' "$T19_NEEDED") <(printf '%s\n' "$T19_NPM_FILES" | LC_ALL=C sort) | tr '\n' ' ')
    if [[ -z "$T19_NEEDED" ]]; then
        fail "T19.5 no script references found in commands/*.md (pattern no longer matches?)"
    elif [[ -n "${T19_UNSHIPPED// /}" ]]; then
        fail "T19.5 commands invoke scripts the npm package does not ship: $T19_UNSHIPPED"
    else
        pass "T19.5 every script the commands invoke ships in the npm package ($(grep -c . <<< "$T19_NEEDED") scripts)"
    fi
elif [[ -n "${CI:-}" ]]; then
    # CI runners ship node/npm today (not pinned); if an image ever drops them,
    # these checks must fail loudly rather than turn into SKIPs on a green run.
    fail "T19.2-T19.5 npm/node missing on CI — npm-subset checks did not run"
else
    skip "T19.2 npm/node not available — npm-subset install not exercised"
    skip "T19.3 npm/node not available — tamper check not exercised"
    skip "T19.4 npm/node not available — trailing-newline check not exercised"
    skip "T19.5 npm/node not available — command-script shipping check not exercised"
fi

# ─── Test 20: retired commands removed on upgrade (v0.17.0, v0.19.0) ───
# install.sh copies only what commands/ ships, so a command dropped from the
# repo would otherwise stay installed — unmaintained but still callable.
# /pi-ui-review was retired in v0.17.0, /pi-fact-check in v0.19.0. Runs the
# real install.sh with HOME in a temp dir; nothing under the real ~/.claude is
# touched.
# A file listed in checksums.sha256 (scripts/, commands/, install.sh,
# uninstall.sh) that changed without a regenerated manifest turns every T20
# red: install.sh fails its integrity check and exits 1 before cleanup runs.
echo ""
echo "20. Retired command cleanup on upgrade..."

# T20.1 an earlier install left pi-ui-review.md behind → removed, with a reason
T20_HOME1=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME1")
mkdir -p "$T20_HOME1/.claude/commands"
echo "# copy installed by an earlier version" > "$T20_HOME1/.claude/commands/pi-ui-review.md"
set +e
HOME="$T20_HOME1" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME1/install.out" 2>&1
T20_RC1=$?
set -e
if [[ $T20_RC1 -eq 0 ]] && [[ ! -e "$T20_HOME1/.claude/commands/pi-ui-review.md" ]] && \
   grep -q "Removed /pi-ui-review" "$T20_HOME1/install.out" && \
   [[ -f "$T20_HOME1/.claude/commands/pi-multi-review.md" ]]; then
    pass "T20.1 upgrade removes the retired /pi-ui-review and says why (other commands installed)"
else
    fail "T20.1 retired-command cleanup: rc=$T20_RC1 still_installed=$([[ -e "$T20_HOME1/.claude/commands/pi-ui-review.md" ]] && echo yes || echo no) message=$(grep -c 'Removed /pi-ui-review' "$T20_HOME1/install.out")"
fi

# T20.2 fresh install → no removal message
T20_HOME2=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME2")
set +e
HOME="$T20_HOME2" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME2/install.out" 2>&1
T20_RC2=$?
set -e
if [[ $T20_RC2 -eq 0 ]] && ! grep -q -E "pi-ui-review|pi-fact-check|review-insights|calibrate-timeout" "$T20_HOME2/install.out"; then
    pass "T20.2 fresh install prints nothing about retired commands or scripts"
else
    fail "T20.2 fresh install: rc=$T20_RC2; $(grep -E 'pi-ui-review|pi-fact-check|review-insights|calibrate-timeout' "$T20_HOME2/install.out" | head -2 | tr '\n' ' ')"
fi

# T20.3 an earlier install left pi-fact-check.md behind → removed, with a reason
T20_HOME3=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME3")
mkdir -p "$T20_HOME3/.claude/commands"
echo "# copy installed by an earlier version" > "$T20_HOME3/.claude/commands/pi-fact-check.md"
set +e
HOME="$T20_HOME3" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME3/install.out" 2>&1
T20_RC3=$?
set -e
if [[ $T20_RC3 -eq 0 ]] && [[ ! -e "$T20_HOME3/.claude/commands/pi-fact-check.md" ]] && \
   grep -q "Removed /pi-fact-check" "$T20_HOME3/install.out" && \
   [[ -f "$T20_HOME3/.claude/commands/pi-research.md" ]]; then
    pass "T20.3 upgrade removes the retired /pi-fact-check and says why (other commands installed)"
else
    fail "T20.3 retired-command cleanup: rc=$T20_RC3 still_installed=$([[ -e "$T20_HOME3/.claude/commands/pi-fact-check.md" ]] && echo yes || echo no) message=$(grep -c 'Removed /pi-fact-check' "$T20_HOME3/install.out")"
fi

# T20.4 an earlier install left the full pi-code-review.md behind → the upgrade
# replaces it with the alias, keeps it installed, and does not announce a removal
T20_HOME4=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME4")
mkdir -p "$T20_HOME4/.claude/commands"
echo "# copy installed by an earlier version" > "$T20_HOME4/.claude/commands/pi-code-review.md"
set +e
HOME="$T20_HOME4" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME4/install.out" 2>&1
T20_RC4=$?
set -e
if [[ $T20_RC4 -eq 0 ]] && cmp -s "$SCRIPT_DIR/commands/pi-code-review.md" "$T20_HOME4/.claude/commands/pi-code-review.md" && \
   ! grep -q "Removed /pi-code-review" "$T20_HOME4/install.out"; then
    pass "T20.4 upgrade replaces an earlier /pi-code-review with the alias and keeps it installed"
else
    fail "T20.4 pi-code-review upgrade: rc=$T20_RC4 installed_is_alias=$(cmp -s "$SCRIPT_DIR/commands/pi-code-review.md" "$T20_HOME4/.claude/commands/pi-code-review.md" && echo yes || echo no) removal_message=$(grep -c 'Removed /pi-code-review' "$T20_HOME4/install.out")"
fi

# T20.5 an earlier install left review-insights.sh behind → removed; the
# user's review-insights.jsonl is left alone
T20_HOME5=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME5")
mkdir -p "$T20_HOME5/.claude/scripts" "$T20_HOME5/.claude/logs"
echo "# copy installed by an earlier version" > "$T20_HOME5/.claude/scripts/review-insights.sh"
echo '{"date":"2026-01-01T00:00:00Z"}' > "$T20_HOME5/.claude/logs/review-insights.jsonl"
set +e
HOME="$T20_HOME5" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME5/install.out" 2>&1
T20_RC5=$?
set -e
if [[ $T20_RC5 -eq 0 ]] && [[ ! -e "$T20_HOME5/.claude/scripts/review-insights.sh" ]] && \
   grep -q "Removed review-insights.sh" "$T20_HOME5/install.out" && \
   [[ -s "$T20_HOME5/.claude/logs/review-insights.jsonl" ]] && \
   [[ -f "$T20_HOME5/.claude/scripts/call-codex.sh" ]]; then
    pass "T20.5 upgrade removes the retired review-insights.sh and keeps review-insights.jsonl"
else
    fail "T20.5 retired-script cleanup: rc=$T20_RC5 still_installed=$([[ -e "$T20_HOME5/.claude/scripts/review-insights.sh" ]] && echo yes || echo no) jsonl_kept=$([[ -s "$T20_HOME5/.claude/logs/review-insights.jsonl" ]] && echo yes || echo no)"
fi

# T20.6 an earlier install left calibrate-timeout.sh behind → removed, with a reason
T20_HOME6=$(mktemp -d); T13_LOGDIRS+=("$T20_HOME6")
mkdir -p "$T20_HOME6/.claude/scripts"
echo "# copy installed by an earlier version" > "$T20_HOME6/.claude/scripts/calibrate-timeout.sh"
set +e
HOME="$T20_HOME6" bash "$SCRIPT_DIR/install.sh" > "$T20_HOME6/install.out" 2>&1
T20_RC6=$?
set -e
if [[ $T20_RC6 -eq 0 ]] && [[ ! -e "$T20_HOME6/.claude/scripts/calibrate-timeout.sh" ]] && \
   grep -q "Removed calibrate-timeout.sh" "$T20_HOME6/install.out" && \
   [[ -f "$T20_HOME6/.claude/scripts/call-codex.sh" ]]; then
    pass "T20.6 upgrade removes the retired calibrate-timeout.sh and says why (other scripts installed)"
else
    fail "T20.6 retired-script cleanup: rc=$T20_RC6 still_installed=$([[ -e "$T20_HOME6/.claude/scripts/calibrate-timeout.sh" ]] && echo yes || echo no) message=$(grep -c 'Removed calibrate-timeout.sh' "$T20_HOME6/install.out")"
fi

# ─── Test 21: fan-out sub-agents pin the working directory (v0.17.0) ───
# The main conversation can cd elsewhere (a scratch dir, say) before it
# dispatches the provider sub-agents, and they inherit that directory: the
# wrapper then runs outside the project (codex gets --skip-git-repo-check and
# reads the wrong directory). Each fan-out command
# records the directory in Step 0 and the sub-agent template cds back to it
# first. Exact-line checks on purpose: these lines are the whole fix, and
# whether the main conversation fills <WORKDIR> correctly only shows up in a
# real run.
echo ""
echo "21. Sub-agent working-directory pin..."

for t21_cmd in pi-multi-review pi-askall pi-plan; do
    t21_file="$SCRIPT_DIR/commands/$t21_cmd.md"

    # T21.1 Step 0 records the directory before any other step
    t21_step0=$(grep -n '^### 0\. Pin the working directory' "$t21_file" | head -1 | cut -d: -f1 || true)
    t21_step1=$(grep -n '^### 1\. ' "$t21_file" | head -1 | cut -d: -f1 || true)
    if [[ -n "$t21_step0" && -n "$t21_step1" ]] && (( t21_step0 < t21_step1 )); then
        pass "T21.1 $t21_cmd: Step 0 pins the working directory before Step 1"
    else
        fail "T21.1 $t21_cmd: no '### 0. Pin the working directory' ahead of '### 1.' (step0=${t21_step0:-none} step1=${t21_step1:-none})"
    fi

    # T21.2 the sub-agent's Bash command starts by returning to <WORKDIR>
    t21_first=$(awk '/^Step 1\. Run this exact Bash command/ { in_step = 1; next }
                     in_step && /^    [^ ]/ { print; exit }' "$t21_file")
    if [[ "$t21_first" == '    cd "<WORKDIR>" || exit 1' ]]; then
        pass "T21.2 $t21_cmd: sub-agent template opens with cd \"<WORKDIR>\" || exit 1"
    else
        fail "T21.2 $t21_cmd: sub-agent template opens with '${t21_first}'"
    fi

    # T21.3 the dispatch step tells the main conversation to fill <WORKDIR>
    t21_dispatch=$(grep 'Send ONE response with two .Agent. tool calls' "$t21_file" || true)
    if [[ "$t21_dispatch" == *'<WORKDIR>'* ]]; then
        pass "T21.3 $t21_cmd: dispatch step says how to fill <WORKDIR>"
    else
        fail "T21.3 $t21_cmd: dispatch step never mentions <WORKDIR>"
    fi
done

# ─── Test 22: rc=0 failures and a CLI that ignores TERM ───
# Each of these used to end as a success, or outlive the soft-timeout:
#   codex rc=0 with empty or whitespace-only output was logged as success;
#   gemini whitespace-only output passed the EMPTY_OUTPUT check (it tested -s);
#   gemini's ARG_MAX guard counted characters, so a CJK prompt passed at ~3x;
#   a CLI ignoring TERM kept `wait "$LAST"` blocked until it exited by itself.
echo ""
echo "22. Empty output on rc=0, prompt size in bytes, KILL escalation..."

T22_DIR=$(mktemp -d); T13_LOGDIRS+=("$T22_DIR")
T22_FAKE_EMPTY="$T22_DIR/fake-empty-cli"
T22_FAKE_BLANK="$T22_DIR/fake-blank-cli"
T22_FAKE_DEAF="$T22_DIR/fake-deaf-cli"

cat > "$T22_FAKE_EMPTY" <<'FAKEEMPTY'
#!/bin/bash
cat > /dev/null 2>&1 || true
exit 0
FAKEEMPTY

cat > "$T22_FAKE_BLANK" <<'FAKEBLANK'
#!/bin/bash
cat > /dev/null 2>&1 || true
printf '\n \t\n'
FAKEBLANK

# Ignores TERM. `exec` keeps it one process, a direct child of the wrapper,
# so the pid it wrote to $T22_PIDFILE is the pid the wrapper has to kill.
cat > "$T22_FAKE_DEAF" <<'FAKEDEAF'
#!/bin/bash
trap '' TERM
cat > /dev/null 2>&1 || true
echo $$ > "$T22_PIDFILE"
exec sleep 30
FAKEDEAF
chmod +x "$T22_FAKE_EMPTY" "$T22_FAKE_BLANK" "$T22_FAKE_DEAF"

# T22.1-T22.3 rc=0 with no usable output → EMPTY_OUTPUT, exit 1, no success line.
# HOME → temp dir: call-gemini.sh lists agy's log dir, never read the real one.
_t22_expect_empty() {  # $1 = test name, $2 = wrapper script, $3 = BIN=path assignment
    local ld rc
    ld=$(mktemp -d); T13_LOGDIRS+=("$ld")
    set +e
    env HOME="$ld" MULTI_AI_LOG_DIR="$ld" "$3" \
        "$SCRIPT_DIR/scripts/$2" "q" > "$ld/out" 2> "$ld/err" < /dev/null
    rc=$?
    set -e
    if [[ $rc -eq 1 ]] && \
       grep -q "EMPTY_OUTPUT" "$ld/err" && \
       grep -q "EMPTY_OUTPUT" "$ld/multi-ai.log" && \
       ! grep -q "\] success " "$ld/multi-ai.log"; then
        pass "$1"
    else
        fail "$1: expected rc=1 + EMPTY_OUTPUT in stderr and log, got rc=$rc; err=$(cat "$ld/err")"
    fi
}
_t22_expect_empty "T22.1 codex rc=0 + empty output classified EMPTY_OUTPUT (rc=1, no success line)" \
    call-codex.sh "CODEX_BIN=$T22_FAKE_EMPTY"
_t22_expect_empty "T22.2 codex whitespace-only output classified EMPTY_OUTPUT" \
    call-codex.sh "CODEX_BIN=$T22_FAKE_BLANK"
_t22_expect_empty "T22.3 gemini whitespace-only output classified EMPTY_OUTPUT (mirror)" \
    call-gemini.sh "AGY_BIN=$T22_FAKE_BLANK"

# T22.4 / T22.5 ARG_MAX guard measures bytes, with a per-OS limit mirroring
# call-gemini.sh (Darwin 480000, else 120000). The payload goes in on stdin
# from a file: as an argument it would hit Linux's per-arg cap before the guard.
# The wrapper prompt is "q" + "\n\n" + payload, so it is payload + 3 bytes.
case "$(uname -s)" in
    Darwin) T22_LIMIT=480000; T22_ALLOW=130000 ;;
    *)      T22_LIMIT=120000; T22_ALLOW=100000 ;;
esac

# T22.4 three-byte CJK characters, just over the limit in bytes but a third of
# it in characters. The UTF-8 locale is what makes ${#var} count characters;
# where that locale is missing the shell counts bytes either way and this test
# cannot fail on the old guard.
T22_LD4=$(mktemp -d); T13_LOGDIRS+=("$T22_LD4")
T22_CJK_N=$(( T22_LIMIT / 3 + 1000 ))
perl -e 'print "測" x $ARGV[0]' "$T22_CJK_N" > "$T22_LD4/in"
T22_BYTES4=$(( T22_CJK_N * 3 + 3 ))
set +e
LC_ALL=en_US.UTF-8 MULTI_AI_LOG_DIR="$T22_LD4" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" < "$T22_LD4/in" > "$T22_LD4/out" 2> "$T22_LD4/err"
T22_RC4=$?
set -e
if [[ $T22_RC4 -eq 1 ]] && \
   grep -q "PROMPT_TOO_LARGE: prompt is $T22_BYTES4 bytes, exceeds ${T22_LIMIT}-byte limit" "$T22_LD4/err" && \
   grep -q "prompt_too_large prompt_bytes=$T22_BYTES4 limit=$T22_LIMIT" "$T22_LD4/multi-ai.log"; then
    pass "T22.4 gemini ARG_MAX guard counts bytes ($T22_CJK_N CJK chars = $T22_BYTES4 bytes > $T22_LIMIT rejected)"
else
    fail "T22.4 gemini byte guard: expected rc=1 + PROMPT_TOO_LARGE at $T22_BYTES4 bytes / limit $T22_LIMIT, got rc=$T22_RC4; err=$(head -c 300 "$T22_LD4/err")"
fi

# T22.5 an ASCII prompt under this OS's limit still passes (no false positive).
# On Darwin it is above the Linux limit, so a hard-coded 120000 fails here.
T22_LD5=$(mktemp -d); T13_LOGDIRS+=("$T22_LD5")
perl -e 'print "a" x $ARGV[0]' "$T22_ALLOW" > "$T22_LD5/in"
set +e
MULTI_AI_LOG_DIR="$T22_LD5" \
    "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" < "$T22_LD5/in" > "$T22_LD5/out" 2> "$T22_LD5/err"
T22_RC5=$?
set -e
if [[ $T22_RC5 -eq 0 ]] && grep -q "DRY RUN" "$T22_LD5/out"; then
    pass "T22.5 gemini $T22_ALLOW-byte ASCII prompt passes the guard (limit $T22_LIMIT)"
else
    fail "T22.5 gemini byte guard false positive at $T22_ALLOW bytes: rc=$T22_RC5; err=$(head -c 300 "$T22_LD5/err")"
fi

# T22.6 / T22.7 a CLI that ignores TERM is KILLed after the grace period:
# TIMEOUT=2 + KILL_GRACE_S=5 → the wrapper returns at ~7s, not when the CLI's
# own 30s run ends, and the CLI process is gone.
_t22_expect_kill() {  # $1 = test name, $2 = wrapper script, $3 = BIN=path assignment
    local ld rc start el pid
    ld=$(mktemp -d); T13_LOGDIRS+=("$ld")
    start=$(date +%s)
    set +e
    env HOME="$ld" T22_PIDFILE="$ld/pid" MULTI_AI_LOG_DIR="$ld" CLAUDE_PRISM_TIMEOUT=2 "$3" \
        "$SCRIPT_DIR/scripts/$2" "q" > "$ld/out" 2> "$ld/err" < /dev/null
    rc=$?
    set -e
    el=$(( $(date +%s) - start ))
    pid=$(cat "$ld/pid" 2>/dev/null || true)
    if [[ $rc -eq 124 ]] && (( el >= 6 && el <= 12 )) && \
       grep -q "soft_timeout kill_escalation" "$ld/multi-ai.log" && \
       [[ "$pid" =~ ^[0-9]+$ ]] && ! kill -0 "$pid" 2>/dev/null; then
        pass "$1 (rc=124, elapsed=${el}s, CLI pid gone)"
    else
        fail "$1: expected rc=124 + 6-12s + kill_escalation log + CLI gone, got rc=$rc elapsed=${el}s pid=${pid:-none}"
        [[ "$pid" =~ ^[0-9]+$ ]] && kill -KILL "$pid" 2>/dev/null || true
    fi
}
_t22_expect_kill "T22.6 codex CLI ignoring TERM is KILLed after the grace period" \
    call-codex.sh "CODEX_BIN=$T22_FAKE_DEAF"
_t22_expect_kill "T22.7 gemini CLI ignoring TERM is KILLed after the grace period (mirror)" \
    call-gemini.sh "AGY_BIN=$T22_FAKE_DEAF"

# T22.8 a CLI that honours TERM never reaches the escalation: T13.2's run
# finished more than KILL_GRACE_S ago, so a watcher that outlived its wrapper
# would have logged the escalation by now.
if [[ -f "$T13_LD2/multi-ai.log" ]] && ! grep -q "kill_escalation" "$T13_LD2/multi-ai.log"; then
    pass "T22.8 ordinary soft-timeout (T13.2) did not escalate to KILL"
else
    fail "T22.8 T13.2's log is missing or shows a KILL escalation for a CLI that honours TERM"
fi

# ─── Test 23: call-gemini.sh --no-tools prefix ───
# agy headless auto-denies tool calls and the turn ends with no output, so
# --no-tools prepends a line telling Gemini not to use tools. Opt-in only:
# without the flag agy must receive the prompt unchanged.
echo ""
echo "23. Gemini --no-tools prefix..."

T23_DIR=$(mktemp -d); T13_LOGDIRS+=("$T23_DIR")
T23_FAKE="$T23_DIR/fake-capture-agy"
T23_PREFIX="Everything you need is in this prompt: do not run commands, use tools, or read files."
# Writes the -p value to $T23_CAPTURE byte for byte, then answers.
cat > "$T23_FAKE" <<'FAKECAPTURE'
#!/bin/bash
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-p" ]]; then printf '%s' "$2" > "$T23_CAPTURE"; shift 2; else shift; fi
done
echo "ok"
FAKECAPTURE
chmod +x "$T23_FAKE"

_t23_capture() {  # $1 = dir; remaining args go to call-gemini.sh
    local ld="$1"; shift
    env HOME="$ld" MULTI_AI_LOG_DIR="$ld" AGY_BIN="$T23_FAKE" T23_CAPTURE="$ld/prompt" \
        "$SCRIPT_DIR/scripts/call-gemini.sh" "$@" > "$ld/out" 2> "$ld/err" < /dev/null
}

# T23.1 with the flag, agy's prompt is the prefix, a blank line, then the prompt.
T23_LD1=$(mktemp -d); T13_LOGDIRS+=("$T23_LD1")
set +e; _t23_capture "$T23_LD1" --no-tools "review this"; T23_RC1=$?; set -e
if [[ $T23_RC1 -eq 0 ]] && [[ "$(cat "$T23_LD1/prompt" 2>/dev/null)" == "${T23_PREFIX}

review this" ]] && grep -q "no_tools=true" "$T23_LD1/multi-ai.log"; then
    pass "T23.1 --no-tools: agy prompt starts with the no-tools line"
else
    fail "T23.1 --no-tools: rc=$T23_RC1; prompt=$(head -c 200 "$T23_LD1/prompt" 2>/dev/null); err=$(head -c 300 "$T23_LD1/err")"
fi

# T23.2 without the flag, agy receives the prompt unchanged.
T23_LD2=$(mktemp -d); T13_LOGDIRS+=("$T23_LD2")
set +e; _t23_capture "$T23_LD2" "review this"; T23_RC2=$?; set -e
if [[ $T23_RC2 -eq 0 ]] && [[ "$(cat "$T23_LD2/prompt" 2>/dev/null)" == "review this" ]] && \
   grep -q "no_tools=false" "$T23_LD2/multi-ai.log"; then
    pass "T23.2 no flag: agy prompt unchanged"
else
    fail "T23.2 no flag: rc=$T23_RC2; prompt=$(head -c 200 "$T23_LD2/prompt" 2>/dev/null); err=$(head -c 300 "$T23_LD2/err")"
fi

# T23.3 the prefix counts toward the size guard: a prompt exactly at the limit
# passes alone (T22_LIMIT, set in Test 22) and is rejected with the prefix.
T23_LD3=$(mktemp -d); T13_LOGDIRS+=("$T23_LD3")
perl -e 'print "a" x ($ARGV[0] - 3)' "$T22_LIMIT" > "$T23_LD3/in"
set +e
MULTI_AI_LOG_DIR="$T23_LD3" "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run "q" \
    < "$T23_LD3/in" > /dev/null 2>&1
T23_RC3A=$?
MULTI_AI_LOG_DIR="$T23_LD3" "$SCRIPT_DIR/scripts/call-gemini.sh" --dry-run --no-tools "q" \
    < "$T23_LD3/in" > /dev/null 2> "$T23_LD3/err"
T23_RC3B=$?
set -e
if [[ $T23_RC3A -eq 0 && $T23_RC3B -eq 1 ]] && grep -q "PROMPT_TOO_LARGE" "$T23_LD3/err"; then
    pass "T23.3 --no-tools prefix counts toward the $T22_LIMIT-byte guard"
else
    fail "T23.3 prefix vs guard: without flag rc=$T23_RC3A (want 0), with flag rc=$T23_RC3B (want 1)"
fi

# T23.4 /pi-multi-review passes --no-tools to call-gemini.sh instead of writing
# the line into its prompt, so the wording lives in the wrapper only.
T23_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if grep -q 'call-gemini.sh --no-tools' "$T23_SKILL" && ! grep -qF "$T23_PREFIX" "$T23_SKILL"; then
    pass "T23.4 pi-multi-review uses --no-tools, no inline copy of the line"
else
    fail "T23.4 pi-multi-review: expected 'call-gemini.sh --no-tools' and no inline no-tools line"
fi

# ─── Test 24: /pi-multi-review no longer writes review insights ───
# The step that appended a record to review-insights.jsonl after every
# multi-provider review was removed (v0.18.0); since v0.19.0 no command
# writes it.
echo ""
echo "24. pi-multi-review insights step removed..."

T24_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if ! grep -q 'review-insights' "$T24_SKILL" && ! grep -q '^### 8\. ' "$T24_SKILL"; then
    pass "T24.1 pi-multi-review has no review-insights step"
else
    fail "T24.1 pi-multi-review still mentions review-insights or has a '### 8.' step"
fi

# ─── Test 25: /pi-multi-review reports on the first provider ───
# The report no longer waits for both providers; the later one is added as
# an addendum that checks whether it reviewed the current diff.
echo ""
echo "25. pi-multi-review early report + addendum..."

T25_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if ! grep -q 'When both return' "$T25_SKILL" && grep -q '^### 7\.1 Gemini addendum' "$T25_SKILL" && \
   grep -q 'DIFF_HASH' "$T25_SKILL" && grep -q 'reason/pending' "$T25_SKILL"; then
    pass "T25.1 pi-multi-review reports early and has a Gemini addendum step"
else
    fail "T25.1 pi-multi-review: expected no 'When both return', a '### 7.1 Gemini addendum' step, DIFF_HASH, and a pending status"
fi

# ─── Test 26: /pi-multi-review --recheck ───
# A recheck goes to Codex only, Gemini is marked skipped, and it is the
# last round: the report does not suggest a third.
echo ""
echo "26. pi-multi-review --recheck..."

T26_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if grep -q '^- `--recheck`' "$T26_SKILL" && grep -q 'send only the Codex agent' "$T26_SKILL" && \
   grep -q 'skipped (recheck)' "$T26_SKILL" && grep -q 'Two rounds at most per change' "$T26_SKILL" && \
   grep -q 'run `/pi-multi-review --recheck` at most once' "$T26_SKILL"; then
    pass "T26.1 pi-multi-review has --recheck (Codex only) and a two-round cap"
else
    fail "T26.1 pi-multi-review: expected --recheck in the argument list, Codex-only dispatch, 'skipped (recheck)', and the two-round cap"
fi

# T26.2 a recheck checks the previous round's findings one by one: Codex gets
# them in its prompt, and Claude checks them too (Gemini is not consulted).
if grep -q 'BEGIN PREVIOUS FINDINGS' "$T26_SKILL" && grep -qF '[Fixed|Still present|Not verified]' "$T26_SKILL" && \
   grep -q '^#### 6\.4a Previous findings' "$T26_SKILL" && grep -qF '### Previous Findings (recheck)' "$T26_SKILL"; then
    pass "T26.2 pi-multi-review --recheck checks previous findings item by item"
else
    fail "T26.2 pi-multi-review: expected the previous-findings block in the Codex prompt, the three labels, Step 6.4a, and the Previous Findings table"
fi

# ─── Test 27: /pi-multi-review labels findings instead of scoring them ───
# Confidence scores, --verbose and show scores are gone; each finding is
# Confirmed / Refuted / Unconfirmed, and the addendum's fix labels match
# --recheck (no "Moved").
echo ""
echo "27. pi-multi-review validity labels..."

T27_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if ! grep -q 'score = clamp' "$T27_SKILL" && ! grep -q -- '--verbose' "$T27_SKILL" && \
   ! grep -q 'show scores' "$T27_SKILL" && ! grep -q 'Moved' "$T27_SKILL" && \
   grep -q 'Confirmed / Refuted / Unconfirmed' "$T27_SKILL" && \
   grep -q '^##### Hallucination verification' "$T27_SKILL" && grep -q '^#### 6\.5 Refuted findings' "$T27_SKILL"; then
    pass "T27.1 pi-multi-review labels findings Confirmed/Refuted/Unconfirmed, no scores"
else
    fail "T27.1 pi-multi-review: expected no 'score = clamp', --verbose, show scores or Moved; the three labels, hallucination verification, and 6.5 Refuted findings"
fi

# ─── Test 28: /pi-multi-review Out of scope label ───
# Real issues outside the diff (existing code, linter-caught) are Out of
# scope, listed apart from Refuted; Refuted no longer covers pre-existing code.
echo ""
echo "28. pi-multi-review Out of scope label..."

T28_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
T28_REFUTED=$(grep '^| \*\*Refuted\*\* |' "$T28_SKILL")
if grep -q '^| \*\*Out of scope\*\* |' "$T28_SKILL" && grep -q '^#### 6\.6 Out of scope findings' "$T28_SKILL" && \
   grep -qF '### Out of Scope Findings' "$T28_SKILL" && [[ -n "$T28_REFUTED" ]] && \
   ! grep -qi 'pre-existing' <<< "$T28_REFUTED" && ! grep -qi 'linter' <<< "$T28_REFUTED"; then
    pass "T28.1 pi-multi-review has an Out of scope label and section; Refuted excludes pre-existing and linter cases"
else
    fail "T28.1 pi-multi-review: expected the Out of scope label row, 6.6, the Out of Scope Findings table, and a Refuted row without pre-existing/linter"
fi

# ─── Test 29: /pi-multi-review --codex-only ───
# /pi-code-review was folded in: --codex-only sends Codex alone, with the full
# attack surface (the security list plus empty-state/null/timeout), Gemini
# marked skipped, and no addendum. /pi-code-review itself ships only as an
# alias that runs /pi-multi-review --codex-only.
echo ""
echo "29. pi-multi-review --codex-only..."

T29_SKILL="$SCRIPT_DIR/commands/pi-multi-review.md"
if grep -q '^- `--codex-only`' "$T29_SKILL" && grep -q '^\*\*Codex-only substitutions\*\*' "$T29_SKILL" && \
   grep -q 'With `--codex-only`, send only the Codex agent' "$T29_SKILL" && \
   grep -q 'skipped (codex-only)' "$T29_SKILL" && \
   grep -q '^  5\. Empty-state, null, timeout, degraded dependency behavior$' "$T29_SKILL" && \
   ! grep -q 'pi-code-review' "$T29_SKILL"; then
    pass "T29.1 pi-multi-review has --codex-only (Codex alone, full attack surface)"
else
    fail "T29.1 pi-multi-review: expected --codex-only in the argument list, Codex-only substitutions with the empty-state item, Codex-only dispatch, 'skipped (codex-only)', and no pointer to /pi-code-review"
fi

T29_ALIAS="$SCRIPT_DIR/commands/pi-code-review.md"
T29_OTHERS=$(grep -l 'pi-code-review' "$SCRIPT_DIR"/commands/*.md | grep -v '/pi-code-review\.md$' || true)
if [[ -f "$T29_ALIAS" ]] && grep -q '^command: pi-code-review$' "$T29_ALIAS" && \
   grep -q 'Run the `pi-multi-review` command through the Skill tool' "$T29_ALIAS" && \
   grep -q '^--codex-only \$ARGUMENTS$' "$T29_ALIAS" && \
   ! grep -q -E 'call-(codex|gemini)\.sh' "$T29_ALIAS" && [[ -z "$T29_OTHERS" ]]; then
    pass "T29.2 /pi-code-review ships as a thin alias for /pi-multi-review --codex-only, and no other command points to it"
else
    fail "T29.2 pi-code-review alias: expected the alias file forwarding '--codex-only \$ARGUMENTS' to pi-multi-review through the Skill tool with no wrapper call; other commands mentioning it: ${T29_OTHERS:-none}"
fi

# ─── Test 30: ci-review.sh treats a non-JSON provider body as a failure (GH #45) ───
# A proxy or gateway can answer with an HTML error page. jq exits non-zero on
# it; under set -e that ended call_*_api before it printed ERROR:, and the
# collector counted the empty result as a review, so CI went green on a review
# that never happened. A stub curl first on PATH answers every request, so
# nothing leaves the machine: the keys are placeholders, and any real key in
# the caller's environment is unset before ci-review.sh starts.
echo ""
echo "30. ci-review.sh non-JSON provider response..."

T30_DIR=$(mktemp -d); T13_LOGDIRS+=("$T30_DIR")
mkdir -p "$T30_DIR/stub-html" "$T30_DIR/stub-json"
cat > "$T30_DIR/stub-html/curl" <<'T30HTML'
#!/bin/sh
printf '<html><body><h1>502 Bad Gateway</h1></body></html>'
T30HTML
cat > "$T30_DIR/stub-json/curl" <<'T30JSON'
#!/bin/sh
printf '{"candidates":[{"content":{"parts":[{"text":"T30-STUB-REVIEW"}]}}]}'
T30JSON
chmod +x "$T30_DIR/stub-html/curl" "$T30_DIR/stub-json/curl"
printf 'diff --git a/x b/x\n+echo hi\n' > "$T30_DIR/d.diff"

# Runs from the case dir, so no CLAUDE.md from the repo is read as a guideline.
_t30_run() {  # $1 = case dir, $2 = stub dir; remaining args: NAME=value assignments
    local ld="$1" stub="$2"; shift 2
    mkdir -p "$ld"
    (cd "$ld" && env -u GEMINI_API_KEY -u OPENAI_API_KEY -u ANTHROPIC_API_KEY -u GEMINI_MODEL \
        -u GH_TOKEN -u GITHUB_TOKEN PATH="$stub:$PATH" HOME="$ld" MULTI_AI_LOG_DIR="$ld" "$@" \
        "$SCRIPT_DIR/scripts/ci-review.sh" --diff "$T30_DIR/d.diff" > "$ld/out" 2> "$ld/err" < /dev/null)
}

if ! command -v jq &>/dev/null; then
    skip "T30.1-T30.3 jq not installed — ci-review.sh requires it"
else
    # T30.1 Gemini and OpenAI both get an HTML page, no Claude key: both are
    # failures, nothing is posted as a review, rc=1.
    T30_LD1="$T30_DIR/c1"
    set +e; _t30_run "$T30_LD1" "$T30_DIR/stub-html" GEMINI_API_KEY=placeholder OPENAI_API_KEY=placeholder; T30_RC1=$?; set -e
    if [[ $T30_RC1 -eq 1 ]] && grep -q "no providers returned results" "$T30_LD1/err" && \
       grep -q "gemini failed: ERROR: Gemini returned a non-JSON response" "$T30_LD1/multi-ai.log" && \
       grep -q "openai failed: ERROR: OpenAI returned a non-JSON response" "$T30_LD1/multi-ai.log" && \
       ! grep -q "success response_len" "$T30_LD1/multi-ai.log"; then
        pass "T30.1 HTML body from Gemini and OpenAI → both failed, rc=1, no empty review"
    else
        fail "T30.1 non-JSON body: expected rc=1 + 'no providers returned results' + two non-JSON failures in the log, got rc=$T30_RC1; err=$(head -c 300 "$T30_LD1/err" 2>/dev/null); log=$(grep -E 'failed|success' "$T30_LD1/multi-ai.log" 2>/dev/null | head -3 | tr '\n' ' ')"
    fi

    # T30.2 with a Claude key too: Claude's solo fallback gets the same page,
    # so the run ends in "all providers failed" instead of a green check.
    T30_LD2="$T30_DIR/c2"
    set +e; _t30_run "$T30_LD2" "$T30_DIR/stub-html" GEMINI_API_KEY=placeholder OPENAI_API_KEY=placeholder ANTHROPIC_API_KEY=placeholder; T30_RC2=$?; set -e
    if [[ $T30_RC2 -eq 1 ]] && grep -q "all providers failed" "$T30_LD2/err" && \
       ! grep -q "AI Code Review" "$T30_LD2/out" && \
       ! grep -q "success response_len" "$T30_LD2/multi-ai.log"; then
        pass "T30.2 HTML body from all three providers → 'all providers failed', rc=1"
    else
        fail "T30.2 non-JSON body with Claude: expected rc=1 + 'all providers failed' + no review on stdout, got rc=$T30_RC2; err=$(head -c 300 "$T30_LD2/err" 2>/dev/null)"
    fi

    # T30.3 a well-formed Gemini reply still counts as a review (the new checks
    # reject only bad bodies).
    T30_LD3="$T30_DIR/c3"
    set +e; _t30_run "$T30_LD3" "$T30_DIR/stub-json" GEMINI_API_KEY=placeholder; T30_RC3=$?; set -e
    if [[ $T30_RC3 -eq 0 ]] && grep -q "T30-STUB-REVIEW" "$T30_LD3/out" && \
       grep -q "gemini success response_len=" "$T30_LD3/multi-ai.log"; then
        pass "T30.3 well-formed Gemini JSON → review posted, rc=0"
    else
        fail "T30.3 JSON body: expected rc=0 + the stub's text on stdout + a gemini success log line, got rc=$T30_RC3; err=$(head -c 300 "$T30_LD3/err" 2>/dev/null)"
    fi
fi

# ─── Test 31: analyze-log.sh default log follows MULTI_AI_LOG_DIR (GH #49) ───
# With no argument, analyze-log.sh must read $MULTI_AI_LOG_DIR/multi-ai.log,
# the file the wrappers write, and fall back to ~/.claude/logs/multi-ai.log
# only when the variable is unset. An explicit path still wins. HOME points
# at a scratch dir so the real ~/.claude/logs is never read.
echo ""
echo "31. analyze-log.sh honors MULTI_AI_LOG_DIR..."

T31_ROOT=$(mktemp -d); T13_LOGDIRS+=("$T31_ROOT")
mkdir -p "$T31_ROOT/override" "$T31_ROOT/home/.claude/logs" "$T31_ROOT/empty" "$T31_ROOT/explicit"
_t31_fixture() {
    printf '%s\n' \
        "2026-12-01T00:00:00Z [codex] [INFO] [pid=$2] invoke caller=smoke" \
        "2026-12-01T00:00:05Z [codex] [INFO] [pid=$2] success response_len=10" > "$1"
}
_t31_fixture "$T31_ROOT/override/multi-ai.log" 3101
_t31_fixture "$T31_ROOT/home/.claude/logs/multi-ai.log" 3102
_t31_fixture "$T31_ROOT/explicit/multi-ai.log" 3103

T31_OUT1=$(HOME="$T31_ROOT/home" MULTI_AI_LOG_DIR="$T31_ROOT/override" \
    bash "$SCRIPT_DIR/scripts/analyze-log.sh" 2>&1); T31_RC1=$?
if [[ $T31_RC1 -eq 0 ]] && grep -qF "Log: $T31_ROOT/override/multi-ai.log" <<< "$T31_OUT1" && \
   grep -q '3101' <<< "$T31_OUT1" && ! grep -q '3102' <<< "$T31_OUT1"; then
    pass "T31.1 no argument + MULTI_AI_LOG_DIR set reads \$MULTI_AI_LOG_DIR/multi-ai.log"
else
    fail "T31.1 expected rc=0 and the override log (pid 3101), got rc=$T31_RC1: $(head -c 300 <<< "$T31_OUT1")"
fi

T31_OUT2=$(HOME="$T31_ROOT/home" MULTI_AI_LOG_DIR="$T31_ROOT/empty" \
    bash "$SCRIPT_DIR/scripts/analyze-log.sh" "$T31_ROOT/explicit/multi-ai.log" 2>&1); T31_RC2=$?
if [[ $T31_RC2 -eq 0 ]] && grep -qF "Log: $T31_ROOT/explicit/multi-ai.log" <<< "$T31_OUT2" && \
   grep -q '3103' <<< "$T31_OUT2"; then
    pass "T31.2 an explicit path argument wins over MULTI_AI_LOG_DIR"
else
    fail "T31.2 expected rc=0 and the explicit log (pid 3103), got rc=$T31_RC2: $(head -c 300 <<< "$T31_OUT2")"
fi

T31_OUT3=$(env -u MULTI_AI_LOG_DIR HOME="$T31_ROOT/home" \
    bash "$SCRIPT_DIR/scripts/analyze-log.sh" 2>&1); T31_RC3=$?
if [[ $T31_RC3 -eq 0 ]] && grep -qF "Log: $T31_ROOT/home/.claude/logs/multi-ai.log" <<< "$T31_OUT3" && \
   grep -q '3102' <<< "$T31_OUT3"; then
    pass "T31.3 MULTI_AI_LOG_DIR unset falls back to ~/.claude/logs/multi-ai.log"
else
    fail "T31.3 expected rc=0 and the HOME log (pid 3102), got rc=$T31_RC3: $(head -c 300 <<< "$T31_OUT3")"
fi

# ─── Test 32: usage-summary.sh reads every monthly log (GH #44) ───
# Since v0.14.4 the wrappers write multi-ai-YYYY-MM.log and keep multi-ai.log
# as a symlink to the current month, so reading only multi-ai.log made --all
# count the current month alone. usage-summary.sh must read the pre-rotation
# archive, a plain (never rotated) multi-ai.log, and the monthly files picked
# by range, and must skip multi-ai.log when it is a symlink so the current
# month is not counted twice. Synthetic log lines only; HOME points at a
# scratch dir so the real ~/.claude/logs is never read.
echo ""
echo "32. usage-summary.sh reads every monthly log..."

T32_ROOT=$(mktemp -d); T13_LOGDIRS+=("$T32_ROOT")
mkdir -p "$T32_ROOT/home" "$T32_ROOT/c1" "$T32_ROOT/c2" "$T32_ROOT/c3" "$T32_ROOT/c5" "$T32_ROOT/c6"

# _t32_run <log dir> <args...>: sets T32_OUT and T32_RC.
_t32_run() {
    local ld="$1"; shift
    T32_RC=0
    T32_OUT=$(HOME="$T32_ROOT/home" MULTI_AI_LOG_DIR="$ld" \
        bash "$SCRIPT_DIR/scripts/usage-summary.sh" "$@" 2>&1) || T32_RC=$?
}
# _t32_calls <output>: prints the Calls column of the Codex row (empty if absent).
_t32_calls() {
    { grep '^Codex ' <<< "$1" || true; } | awk '{print $2}'
}

# Case 1 layout: two monthly files plus multi-ai.log -> current month symlink.
printf '%s\n' "2026-10-20T10:00:00Z [codex] [INFO] prompt_len=100" > "$T32_ROOT/c1/multi-ai-2026-10.log"
printf '%s\n' "2026-11-02T10:00:00Z [codex] [INFO] prompt_len=100" > "$T32_ROOT/c1/multi-ai-2026-11.log"
ln -s multi-ai-2026-11.log "$T32_ROOT/c1/multi-ai.log"

_t32_run "$T32_ROOT/c1" --all
T32_OUT1="$T32_OUT"; T32_RC1="$T32_RC"; T32_N=$(_t32_calls "$T32_OUT1")
if [[ $T32_RC1 -eq 0 && "$T32_N" == "2" ]]; then
    pass "T32.1 --all counts every monthly file once (symlink not double-counted)"
else
    fail "T32.1 expected rc=0 and Codex Calls=2 (1 = older month missed, 3 = symlink counted twice), got rc=$T32_RC1 calls='$T32_N': $(head -c 300 <<< "$T32_OUT1")"
fi

# Case 2: pre-rotation archive + one monthly file + symlink.
printf '%s\n' "2026-09-15T10:00:00Z [codex] [INFO] prompt_len=100" > "$T32_ROOT/c2/multi-ai-archive-pre-rotation.log"
printf '%s\n' "2026-11-02T10:00:00Z [codex] [INFO] prompt_len=100" > "$T32_ROOT/c2/multi-ai-2026-11.log"
ln -s multi-ai-2026-11.log "$T32_ROOT/c2/multi-ai.log"

_t32_run "$T32_ROOT/c2" --all; T32_N=$(_t32_calls "$T32_OUT")
if [[ $T32_RC -eq 0 && "$T32_N" == "2" ]]; then
    pass "T32.2 --all includes multi-ai-archive-pre-rotation.log"
else
    fail "T32.2 expected rc=0 and Codex Calls=2 (archive + month), got rc=$T32_RC calls='$T32_N': $(head -c 300 <<< "$T32_OUT")"
fi

# Case 3: never rotated — multi-ai.log is a regular file, no monthly files.
printf '%s\n' \
    "2026-09-15T10:00:00Z [codex] [INFO] prompt_len=100" \
    "2026-09-16T10:00:00Z [codex] [INFO] prompt_len=100" > "$T32_ROOT/c3/multi-ai.log"

_t32_run "$T32_ROOT/c3" --all; T32_N=$(_t32_calls "$T32_OUT")
if [[ $T32_RC -eq 0 && "$T32_N" == "2" ]]; then
    pass "T32.3 --all reads a plain (not yet rotated) multi-ai.log"
else
    fail "T32.3 expected rc=0 and Codex Calls=2 from the plain multi-ai.log, got rc=$T32_RC calls='$T32_N': $(head -c 300 <<< "$T32_OUT")"
fi

# Case 4: --date picks the matching month, including an older one.
_t32_run "$T32_ROOT/c1" --date 2026-10-20; T32_RC4A="$T32_RC"; T32_N4A=$(_t32_calls "$T32_OUT"); T32_OUT4A="$T32_OUT"
_t32_run "$T32_ROOT/c1" --date 2026-11-02; T32_RC4B="$T32_RC"; T32_N4B=$(_t32_calls "$T32_OUT"); T32_OUT4B="$T32_OUT"
if [[ $T32_RC4A -eq 0 && "$T32_N4A" == "1" && $T32_RC4B -eq 0 && "$T32_N4B" == "1" ]]; then
    pass "T32.4 --date reads the matching month (older month and current month)"
else
    fail "T32.4 expected rc=0 and Codex Calls=1 for both dates, got 2026-10-20 rc=$T32_RC4A calls='$T32_N4A', 2026-11-02 rc=$T32_RC4B calls='$T32_N4B': $(head -c 200 <<< "$T32_OUT4A") | $(head -c 200 <<< "$T32_OUT4B")"
fi

# Case 5: --week. Dates are relative to today (UTC); same macOS/GNU fallback
# as usage-summary.sh. Each line goes into the file for its own month.
if date -v-2d &>/dev/null; then
    T32_D2=$(date -u -v-2d +%Y-%m-%d)
    T32_D40=$(date -u -v-40d +%Y-%m-%d)
else
    T32_D2=$(date -u -d '2 days ago' +%Y-%m-%d)
    T32_D40=$(date -u -d '40 days ago' +%Y-%m-%d)
fi
printf '%s\n' "${T32_D2}T10:00:00Z [codex] [INFO] prompt_len=100" >> "$T32_ROOT/c5/multi-ai-${T32_D2:0:7}.log"
printf '%s\n' "${T32_D40}T10:00:00Z [codex] [INFO] prompt_len=100" >> "$T32_ROOT/c5/multi-ai-${T32_D40:0:7}.log"

_t32_run "$T32_ROOT/c5" --week; T32_N=$(_t32_calls "$T32_OUT")
if [[ $T32_RC -eq 0 && "$T32_N" == "1" ]]; then
    pass "T32.5 --week counts the 2-days-ago line and not the 40-days-ago line"
else
    fail "T32.5 expected rc=0 and Codex Calls=1 (lines on $T32_D2 and $T32_D40), got rc=$T32_RC calls='$T32_N': $(head -c 300 <<< "$T32_OUT")"
fi

# Case 6: no log files at all.
_t32_run "$T32_ROOT/c6" --all
if [[ $T32_RC -eq 0 ]] && grep -q 'No log files found' <<< "$T32_OUT"; then
    pass "T32.6 empty log dir prints 'No log files found' and exits 0"
else
    fail "T32.6 expected rc=0 and 'No log files found', got rc=$T32_RC: $(head -c 300 <<< "$T32_OUT")"
fi

# Case 7: the footer lists the files actually read (case 1: two monthly files).
if [[ $T32_RC1 -eq 0 ]] && grep -qF 'Log files (2):' <<< "$T32_OUT1"; then
    pass "T32.7 footer reports 'Log files (2):' for the case 1 layout"
else
    fail "T32.7 expected 'Log files (2):' in the case 1 --all output, got rc=$T32_RC1: $(tail -c 300 <<< "$T32_OUT1")"
fi

# ─── Test 33: call-gemini.sh keeps Gemini out of the project by default ───
# agy reads its launch directory, and in Auto mode files outside it, without any
# --add-dir. The default must therefore start agy in an empty directory AND pass
# the deny rules; dropping --add-dir alone changes nothing. A fake agy records
# its arguments and launch directory.
echo ""
echo "33. Gemini repo access is opt-in..."

T33_DIR=$(cd "$(mktemp -d)" && pwd -P); T13_LOGDIRS+=("$T33_DIR")
mkdir -p "$T33_DIR/proj/sub" "$T33_DIR/tmp"
git -C "$T33_DIR/proj" init -q
echo "secret" > "$T33_DIR/proj/sub/marker.txt"
cat > "$T33_DIR/proj/sub/fake-agy" <<'FAKEACCESS'
#!/bin/bash
printf '%s\n' "$@" > "$T33_CAP/args"
pwd -P > "$T33_CAP/cwd"
ls -A > "$T33_CAP/ls"
echo "ok"
FAKEACCESS
chmod +x "$T33_DIR/proj/sub/fake-agy"
T33_DENY='{"permissions":{"deny":["read_file(*)","write_file(*)","command(*)","mcp(*)"]}}'

# Runs the wrapper from proj/sub. $1 = case name, $2 = CLAUDE_PRISM_NO_ADD_DIR
# value, rest = wrapper args. AGY_BIN is relative on purpose: it has to survive
# the directory change.
_t33_run() {
    T33_CAP="$T33_DIR/$1"; local no_add="$2"; shift 2
    mkdir -p "$T33_CAP"
    set +e
    (cd "$T33_DIR/proj/sub" && env HOME="$T33_CAP" TMPDIR="$T33_DIR/tmp" MULTI_AI_LOG_DIR="$T33_CAP" \
        AGY_BIN=./fake-agy T33_CAP="$T33_CAP" CLAUDE_PRISM_NO_ADD_DIR="$no_add" \
        "$SCRIPT_DIR/scripts/call-gemini.sh" "$@" > "$T33_CAP/out" 2> "$T33_CAP/err" < /dev/null)
    T33_RC=$?
    set -e
    T33_CWD=$(cat "$T33_CAP/cwd" 2>/dev/null || true)
}
_t33_closed() {  # agy ran in an empty dir outside the project, denied, no --add-dir
    [[ $T33_RC -eq 0 && -n "$T33_CWD" && "$T33_CWD" != "$T33_DIR/proj"* && ! -s "$T33_CAP/ls" ]] && \
        grep -qxF -- "--settings" "$T33_CAP/args" && grep -qxF -- "$T33_DENY" "$T33_CAP/args" && \
        ! grep -qxF -- "--add-dir" "$T33_CAP/args"
}
_t33_why() { echo "rc=$T33_RC cwd=$T33_CWD args=$(tr '\n' ' ' < "$T33_CAP/args" 2>/dev/null) err=$(head -c 300 "$T33_CAP/err")"; }

_t33_run default "" "q"
if _t33_closed && grep -q "repo_access=none" "$T33_CAP/multi-ai.log"; then
    pass "T33.1 default: empty launch directory, deny rules, no --add-dir"
else
    fail "T33.1 default: $(_t33_why)"
fi
if [[ -n "$T33_CWD" && ! -e "$T33_CWD" ]]; then
    pass "T33.2 the empty launch directory is removed afterwards"
else
    fail "T33.2 launch directory left behind: '$T33_CWD'"
fi

_t33_run notools "" --no-tools "q"
if _t33_closed; then
    pass "T33.3 --no-tools: same closed setup, no --add-dir"
else
    fail "T33.3 --no-tools: $(_t33_why)"
fi

_t33_run readrepo "" --read-repo "q"
if [[ $T33_RC -eq 0 && "$T33_CWD" == "$T33_DIR/proj/sub" ]] && \
   [[ "$(grep -xF -A1 -- "--add-dir" "$T33_CAP/args" | tail -1)" == "$T33_DIR/proj" ]] && \
   ! grep -qxF -- "--settings" "$T33_CAP/args"; then
    pass "T33.4 --read-repo: --add-dir <repo root>, launch directory kept"
else
    fail "T33.4 --read-repo: $(_t33_why)"
fi

_t33_run both "" --no-tools --read-repo "q"
if [[ $T33_RC -eq 1 && ! -e "$T33_CAP/args" ]] && grep -q "cannot be combined" "$T33_CAP/err"; then
    pass "T33.5 --no-tools with --read-repo is refused before agy runs"
else
    fail "T33.5 --no-tools --read-repo: $(_t33_why)"
fi

# The S3 benchmark sets CLAUDE_PRISM_NO_ADD_DIR; its calls must not change.
_t33_run legacy 1 --read-repo "q"
if [[ $T33_RC -eq 0 && "$T33_CWD" == "$T33_DIR/proj/sub" ]] && \
   [[ "$(tr '\n' ' ' < "$T33_CAP/args")" == "--print-timeout 140s -p q " ]]; then
    pass "T33.6 CLAUDE_PRISM_NO_ADD_DIR: arguments and launch directory as before"
else
    fail "T33.6 CLAUDE_PRISM_NO_ADD_DIR: $(_t33_why)"
fi

_t33_run dry "" --dry-run "q"
if [[ $T33_RC -eq 0 ]] && grep -qF "Repo access: none" "$T33_CAP/out"; then
    pass "T33.7 --dry-run reports the access mode"
else
    fail "T33.7 --dry-run: $(_t33_why)"
fi

if ! grep -q -- "--read-repo" "$SCRIPT_DIR"/commands/*.md; then
    pass "T33.8 no bundled command opens the repo to Gemini"
else
    fail "T33.8 a command passes --read-repo; confirm it needs to and update this test"
fi

# ─── Test 34: prompts reach the wrappers by file and stdin (GH #14, #19) ───
# Bash runs backticks and $(...) inside double quotes, so a command template must
# not put the user's question or repository code in a shell command. The wrappers
# never re-parse the prompt, so only a check of the template text catches a
# regression there (T34.1-T34.3); T34.4 covers delivery through the wrappers.
echo ""
echo "34. Prompts by file and stdin..."

T34_DIR=$(mktemp -d); T13_LOGDIRS+=("$T34_DIR")

# Prints "file:line: reason" for every violation in the given files; returns 1 if
# there is any, or if the files contain no wrapper invocation at all.
# A line is an invocation when the script name is followed by a quoted argument, a
# variable, a redirect or a line continuation (flags allowed in between), or when
# it is called by path inside a fenced block. Prose that only names the script is neither.
# Placeholders are allowed in the body of a heredoc with a quoted delimiter, where
# Bash expands nothing; content that holds the delimiter line itself is not caught.
_t34_check() {
    LC_ALL=C awk '
        function bad(why) {
            name = FILENAME; sub(/.*\//, "", name)
            print name ":" FNR ": " why; nbad++
        }
        BEGIN {
            nph = split("$ARGUMENTS|${ARGUMENTS}|$(code|$SPEC_CONTENT|$PROJECT_CONTEXT", ph, "|")
            script = "call-(codex|gemini)[.]sh"
            flags = "([ \t]+--?[a-z][a-z-]*)*"
            opener = "(^|[^<])<<-?[ \t]*(\047[^\047]+\047|\"[^\"]+\"|\\\\[A-Za-z0-9_]+)"
        }
        FNR == 1 { fence = ""; shell = 0; heredoc = "" }
        { sub(/\r$/, "") }
        # A fence closes on the same character, at least as long, with no info string.
        match($0, /^[ \t]*(```+|~~~+)/) {
            mark = substr($0, 1, RLENGTH); info = substr($0, RLENGTH + 1)
            gsub(/[ \t]/, "", mark); sub(/^[ \t]+/, "", info)
            if (fence == "") {
                fence = mark; shell = (info ~ /^(bash|sh|shell|zsh)([^a-z]|$)/); next
            }
            if (substr(mark, 1, 1) == substr(fence, 1, 1) && length(mark) >= length(fence) && info == "") {
                fence = ""; shell = 0; heredoc = ""; next
            }
        }
        shell && heredoc != "" {
            line = $0; sub(/^[ \t]+/, "", line)  # the block itself may be indented
            if (line == heredoc) heredoc = ""
        }
        shell && heredoc == "" {
            for (i = 1; i <= nph; i++)
                if (index($0, ph[i])) bad("content placeholder " ph[i] " in a shell block")
            if (match($0, opener)) {
                heredoc = substr($0, RSTART, RLENGTH)
                sub(/^[^<]?<<-?[ \t]*/, "", heredoc); gsub(/[\\"\047]/, "", heredoc)
            }
        }
        $0 ~ (script flags "[ \t]+[\"$<\\\\\047]") || (fence != "" && $0 ~ ("/" script)) {
            ncall++
            match($0, script); rest = substr($0, RSTART + RLENGTH)
            if (match(rest, "^" flags "[ \t]+\"[^\"$`]+\"") == 0) {
                bad("wrapper argument is not one literal label"); next
            }
            label = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
            sub(/^[^"]*/, "", label)
            if (length(label) > 42) bad("wrapper label is longer than 40 characters")
            if (rest !~ /^[ \t]+<[ \t]*"[^"`(]+"([ \t]+2>&1)?[)]?[ \t]*`?[ \t]*$/)
                bad("wrapper stdin does not come from a quoted path")
        }
        END {
            if (!ncall) { print "no wrapper invocation found"; nbad++ }
            exit (nbad > 0)
        }
    ' "$@"
}

# T34.1 every bundled command
if T34_OUT=$(_t34_check "$SCRIPT_DIR"/commands/pi-*.md 2>&1); then
    pass "T34.1 commands pass a short label plus a prompt file, no content in shell blocks"
else
    fail "T34.1 $T34_OUT"
fi

# T34.2 the check accepts the shapes in use, and prose that names a script
cat > "$T34_DIR/good.md" <<'GOOD'
Call `call-codex.sh` / `call-gemini.sh` in the foreground; replace `~/.claude/scripts/call-codex.sh` with `~/.claude/scripts/call-gemini.sh --no-tools`.
```
Question: $ARGUMENTS
    out=$(CLAUDE_PRISM_CALLER=x ~/.claude/scripts/call-gemini.sh --no-tools "a label" < "<PROMPT_FILE>" 2>&1)
```
   ```bash
   CLAUDE_PRISM_CALLER=x ~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
   ```
GOOD
cat > "$T34_DIR/quoted-heredoc.md" <<'GOOD'
```bash
cat > a.md << 'PLAN_EOF'
$ARGUMENTS
PLAN_EOF
cat <<-"END" > b.md
	$ARGUMENTS
	END
cat <<\EOF > c.md
$ARGUMENTS
EOF
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
GOOD
if T34_OUT=$(_t34_check "$T34_DIR/good.md" 2>&1); then
    pass "T34.2 the check accepts valid invocations and prose"
else
    fail "T34.2 valid shapes rejected: $T34_OUT"
fi
if T34_OUT=$(_t34_check "$T34_DIR/quoted-heredoc.md" 2>&1); then
    pass "T34.2 the check accepts placeholders in a quoted heredoc"
else
    fail "T34.2 quoted heredoc rejected: $T34_OUT"
fi

# T34.3 the check rejects the shapes it is there for. $1 = case, $2 = expected
# line and reason; the fixture is on stdin. Fixtures about shell blocks also hold
# a valid invocation, so they can only be rejected for the block.
_t34_reject() {
    local out f="$T34_DIR/$1.md"
    cat > "$f"
    if out=$(_t34_check "$f" 2>&1); then
        fail "T34.3 $1: accepted"
    elif grep -qF -- "$2" <<< "$out"; then
        pass "T34.3 rejects $1"
    else
        fail "T34.3 $1: expected '$2', got: $out"
    fi
}
_t34_reject old-argument "old-argument.md:2: wrapper argument" <<'BAD'
```bash
CLAUDE_PRISM_CALLER=x ~/.claude/scripts/call-codex.sh "You get exactly one turn.

Question:
$ARGUMENTS"
```
BAD
_t34_reject old-echo-pipe "old-echo-pipe.md:3: wrapper argument" <<'BAD'
```bash
echo "Relevant code:
$(code content)" | call-codex.sh "You get exactly one turn.

Question:
$ARGUMENTS"
```
BAD
_t34_reject variable-argument "variable-argument.md:2: wrapper argument" <<'BAD'
```bash
~/.claude/scripts/call-gemini.sh "$PROMPT" < "$PROMPT_FILE"
```
BAD
_t34_reject no-stdin "no-stdin.md:2: wrapper stdin" <<'BAD'
```bash
~/.claude/scripts/call-gemini.sh "question"
```
BAD
_t34_reject printf-content "printf-content.md:2: content placeholder" <<'BAD'
```bash
printf '%s' "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject echo-content "echo-content.md:2: content placeholder" <<'BAD'
   ```sh
   echo "$ARGUMENTS" > "$PROMPT_FILE"
   ~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
   ```
BAD
_t34_reject heredoc-content "heredoc-content.md:3: content placeholder" <<'BAD'
```bash
cat > "$PROMPT_FILE" <<EOF
$ARGUMENTS
EOF
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject shell-fence "shell-fence.md:2: content placeholder" <<'BAD'
```shell
echo "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject zsh-fence "zsh-fence.md:2: content placeholder" <<'BAD'
```zsh
echo "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject braced-placeholder "braced-placeholder.md:2: content placeholder" <<'BAD'
```bash
echo "${ARGUMENTS}" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject after-heredoc "after-heredoc.md:5: content placeholder" <<'BAD'
```bash
cat > a.md <<'EOF'
$ARGUMENTS
EOF
echo "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject heredoc-opener-line "heredoc-opener-line.md:2: content placeholder" <<'BAD'
```bash
echo "$ARGUMENTS" | cat - /dev/stdin <<'EOF'
EOF
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject here-string "here-string.md:3: content placeholder" <<'BAD'
```bash
cat <<< 'EOF'
echo "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject unterminated-heredoc "unterminated-heredoc.md:6: content placeholder" <<'BAD'
```bash
cat > a.md <<'EOF'
text
```
```bash
echo "$ARGUMENTS" > "$PROMPT_FILE"
~/.claude/scripts/call-codex.sh "question" < "$PROMPT_FILE"
```
BAD
_t34_reject no-invocation "no wrapper invocation found" <<'BAD'
`call-codex.sh` is only mentioned here.
BAD

# T34.4 shell metacharacters reach both providers byte for byte after the label.
# The prompt file has no final newline: the wrappers read stdin with $(cat), which
# drops trailing newlines.
cat > "$T34_DIR/fake-codex" <<'FAKECODEX'
#!/bin/bash
cat > "$T34_CAPTURE"
echo "ok"
FAKECODEX
cat > "$T34_DIR/fake-agy" <<'FAKEAGY'
#!/bin/bash
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-p" ]]; then printf '%s' "$2" > "$T34_CAPTURE"; shift 2; else shift; fi
done
echo "ok"
FAKEAGY
chmod +x "$T34_DIR/fake-codex" "$T34_DIR/fake-agy"
T34_MARKER="$T34_DIR/marker"
{
    # shellcheck disable=SC2016  # literal on purpose: nothing here may expand
    printf '%s\n' 'say "hi"; it'\''s 100%s of $HOME \ \n \\ end'
    # shellcheck disable=SC2016
    printf 'run `touch %s` and $(touch %s)' "$T34_MARKER" "$T34_MARKER"
} > "$T34_DIR/prompt.md"
{ printf 'question\n\n'; cat "$T34_DIR/prompt.md"; } > "$T34_DIR/expected"

for provider in codex gemini; do
    T34_LD="$T34_DIR/$provider"; mkdir -p "$T34_LD"
    set +e
    env HOME="$T34_LD" MULTI_AI_LOG_DIR="$T34_LD" T34_CAPTURE="$T34_LD/received" \
        CODEX_BIN="$T34_DIR/fake-codex" AGY_BIN="$T34_DIR/fake-agy" \
        "$SCRIPT_DIR/scripts/call-$provider.sh" "question" < "$T34_DIR/prompt.md" \
        > "$T34_LD/out" 2> "$T34_LD/err"
    T34_RC=$?
    set -e
    if [[ $T34_RC -eq 0 && ! -e "$T34_MARKER" ]] && cmp -s "$T34_DIR/expected" "$T34_LD/received"; then
        pass "T34.4 $provider receives shell metacharacters unchanged, nothing runs"
    else
        fail "T34.4 $provider: rc=$T34_RC marker=$([[ -e "$T34_MARKER" ]] && echo created || echo none) received=$(head -c 300 "$T34_LD/received" 2>/dev/null) err=$(head -c 300 "$T34_LD/err")"
    fi
done

# ─── Summary ───
echo ""
echo "─────────────────────────────────────────"
TOTAL=$((PASS + FAIL + SKIP))
echo -e "Results: ${GREEN}$PASS passed${NC}, ${RED}$FAIL failed${NC}, ${YELLOW}$SKIP skipped${NC} (total: $TOTAL)"

if [[ $FAIL -gt 0 ]]; then
    echo -e "${RED}Some tests failed!${NC}"
    exit 1
else
    echo -e "${GREEN}All tests passed!${NC}"
    exit 0
fi
