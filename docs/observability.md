# Observability

Everything claude-prism records locally about what it did — usage, invocation diagnostics, and a note on Claude Code's cache TTL behavior.

[繁體中文](observability.zh-TW.md) · [← Back to README](../README.md)

---

## Usage Summary

Track API call volume and estimated token consumption:

```bash
~/.claude/scripts/usage-summary.sh            # today
~/.claude/scripts/usage-summary.sh --week      # last 7 days
~/.claude/scripts/usage-summary.sh --all       # all time
~/.claude/scripts/usage-summary.sh --date 2026-02-24  # specific date
```

Output includes per-provider call counts, success/error/dry-run breakdown, and a rough token estimate (~4 chars/token).

## Review Insights (removed in v0.19.0)

`review-insights.sh` and the `review-insights.jsonl` record it read were removed in v0.19.0: `/pi-code-review`, the last command that wrote the record, was folded into `/pi-multi-review --codex-only`, and no command writes it anymore. An existing `~/.claude/logs/review-insights.jsonl` is left where it is; delete it if you don't need it.

## Invocation Diagnostics

When something goes wrong — a `/pi-*` command hangs, returns empty output, or a log file is unexpectedly 0 bytes — `analyze-log.sh` groups `multi-ai.log` events by pid and classifies each invocation's outcome:

```bash
~/.claude/scripts/analyze-log.sh              # analyze the default log
~/.claude/scripts/analyze-log.sh /path/to/log  # inspect a specific log file
```

The default log is `multi-ai.log` in `MULTI_AI_LOG_DIR`, or in `~/.claude/logs` when that variable is unset, the same file the wrappers write to.

Each invocation falls into one of five categories:

- **SUCCESS** — completed normally
- **ERROR** — the CLI returned non-zero (error class shown: `TIMEOUT`, `RATE_LIMIT`, `AUTH_ERROR`, `PERMISSION`, `SANDBOX`, `NETWORK`, `CLI_ERROR`, `CLI_NOT_FOUND`)
- **SIGNAL** — the script caught `HUP` / `INT` / `TERM` mid-run (the stage the script died at is recorded)
- **SOFT_TIMEOUT** (v0.14.0+) — the wrapper's `CLAUDE_PRISM_TIMEOUT` wall-clock guard fired; we killed the CLI with a structured marker, so this is distinguishable from the silent-death pattern below
- **SILENT** — invoked but produced no completion event — the signature of `SIGKILL`, commonly caused by Claude Code's Bash tool auto-backgrounding a call and killing its child

Silent deaths are the most actionable diagnostic signal: if you see one, your command was terminated before it could finish. The `pi-*` commands shipped in v0.12.3+ include a "Bash invocation rules" preamble that tells Claude to call scripts in foreground synchronous mode, bypassing this failure mode. See [CHANGELOG.md](../CHANGELOG.md) for the full regression writeup, and [Bash Tool Parallelism Research](research/bash-tool-parallelism.md) for the layered experiments behind the current design.

## Cache TTL Behavior

Claude Code doesn't use the same prompt cache TTL for everyone. Per the official [Claude Code prompt caching documentation](https://code.claude.com/docs/en/prompt-caching.md) (checked 2026-12-01): on a Claude subscription, the main conversation uses a 1-hour TTL while you're within your plan's included usage, and drops to 5 minutes once you move to usage credits. Subagents default to 5 minutes, on a subscription too, unless you configure them otherwise. With an API key or a cloud provider, the default is 5 minutes. In the docs' words: "Claude Code requests the one-hour TTL only on a Claude subscription within your plan's included usage."

What this means for claude-prism: when a `/pi-*` command waits longer than the TTL of the request that's waiting on it (Codex or Gemini occasionally runs long on complex tasks), the next turn pays full input price instead of reading from cache at the usual 10x discount. The fan-out commands (`/pi-askall`, `/pi-multi-review`, `/pi-plan`) run their provider calls inside subagents, and subagents default to 5 minutes. On Claude Code v2.1.242 or later you can set either TTL to `5m` or `1h`: `promptCacheTtl` or `CLAUDE_CODE_PROMPT_CACHE_TTL` for the main conversation, `subagentPromptCacheTtl` or `CLAUDE_CODE_SUBAGENT_PROMPT_CACHE_TTL` for subagents and other requests.

This isn't a claude-prism bug — it's Claude Code's own caching behavior. [GitHub issue #46829](https://github.com/anthropics/claude-code/issues/46829) reported a drop from 1 hour to 5 minutes in early March 2026; a maintainer replied that the change, made on March 6, was intentional and that "there is no single global default, by design." The issue was closed as not planned.

In practice, this overhead hasn't produced noticeable cost spikes for claude-prism users so far. If your usage pattern changes that, file an issue.

*Corrected 2026-12-01: this section originally said Claude Code uses a 5-minute TTL for all subscribers and dated the change to March 8. Both have been corrected against the official documentation.*
