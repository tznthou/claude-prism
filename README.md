# claude-prism

<p align="center">
  <img src="assets/claude-prism-logo.webp" alt="claude-prism" width="640">
</p>

[![npm](https://img.shields.io/npm/v/claud-prism-aireview.svg)](https://www.npmjs.com/package/claud-prism-aireview)
[![Homebrew](https://img.shields.io/badge/Homebrew-tap-FBB040.svg)](https://github.com/tznthou/homebrew-claude-prism)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](https://opensource.org/licenses/MIT)
[![Bash](https://img.shields.io/badge/Bash-3.2+-4EAA25.svg)](https://www.gnu.org/software/bash/)
[![Claude Code](https://img.shields.io/badge/Claude_Code-Plugin-7C3AED.svg)](https://claude.com/claude-code)
[![ShellCheck](https://img.shields.io/badge/ShellCheck-Passing-4EAA25.svg)](https://www.shellcheck.net/)
[![Contributor Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.1-4baaaa.svg)](CODE_OF_CONDUCT.md)

[繁體中文](README.zh-TW.md)

Cross-provider AI orchestration for Claude Code — see what one model alone never shows you.

---

## Core Concept

### The Problem

AI code review is noisy. Even the best tools on the market only hit around 64% F1 score — a significant fraction of findings are either false positives or missed issues. Most tools try to fix this by having AI self-assess its own confidence ("I'm 90% sure this is a real bug"), but that's grading your own exam.

There's a deeper structural issue: when Claude Code writes your code **and** reviews it, you get **same-source blind spots**. Certain classes of bugs, design flaws, and security issues consistently slip through because the same model has the same knowledge gaps. Even multi-agent review within a single provider doesn't help — four Claude agents still share the same training data and biases. More agents ≠ more perspectives.

### The Solution

**1. Cross-provider juxtaposition** — Claude orchestrates, but dispatches review tasks to **Gemini** and **Codex** via their CLIs. Three providers, three training datasets, three sets of blind spots. The findings are laid side by side rather than merged into one verdict: **what Codex flagged and Claude didn't is the line worth your attention**. The disagreement is the signal — not because one model is right, but because the gap is where your own reading probably went too.

**2. Every finding checked against the code** — A finding isn't trusted because a model said so. Every finding Codex or Gemini raises is checked against the code by a different model, Claude: cited files and symbols are looked up with Glob/Grep, and the finding is labeled Confirmed, Refuted, Unconfirmed, or Out of scope, with the reason. Refuted findings stay in the report with that reason, so you can see what was dropped and disagree.

**3. Local-first** — Your code goes directly to each provider's API. No intermediary server, no relay, no third party touching your code.

### Why claude-prism?

| | claude-prism | Single-provider multi-agent review |
|---|---|---|
| **Provider diversity** | Codex + Gemini + Claude (3 independent models) | Multiple agents, same underlying model |
| **Blind spot coverage** | Cross-training-data: each model catches what others miss | Same training data bias amplified across agents |
| **Cost** | No per-PR fee — runs on your existing Codex CLI / Antigravity CLI plans ([what Google's terms allow for Gemini on a consumer plan](#gemini-on-google-consumer-plans)) | $15–25 per PR (official tools, Team/Enterprise plans) |
| **Speed** | 1–2 min with a single provider; `/pi-multi-review` reports when the first provider returns (usually Codex) and adds Gemini as an addendum | ~20 minutes |
| **Availability** | Anyone with CLI access | Paid team plans only |
| **Finding checks** | Second-party: Claude checks each finding against the code and labels it, with the reason; cited references are verified with Glob/Grep | LLM self-assessment — AI grades its own confidence |
| **Data path** | Local-first: direct to provider APIs, no intermediary server | Varies by service |

### Compared to `/code-review ultra` (ultrareview, released 2026-04-16)

Anthropic shipped [ultrareview](https://code.claude.com/docs/en/ultrareview.md) alongside Claude Opus 4.7 on 2026-04-16 ([announcement](https://www.anthropic.com/news/claude-opus-4-7)). The command is now `/code-review ultra`; `/ultrareview` remains as an alias on accounts that have ultrareview. It is a research preview, so features, pricing and availability may change — the comparison below was checked on 2026-12-01. It is a cloud-hosted review that spins up a fleet of Claude agents in a remote sandbox, with each finding independently verified. It's a genuine upgrade over single-pass `/review`, but it plays a different game than claude-prism:

| | claude-prism `/pi-multi-review` | `/code-review ultra` |
|---|---|---|
| **Model diversity** | Codex + Gemini + Claude (3 independent models) | Many Claude agents, one underlying model |
| **Blind-spot strategy** | Heterogeneous training data — disagreement between providers surfaces gaps | Homogeneous — more passes, same gaps |
| **Review stance** | Adversarial, divided attack surfaces | Verification-focused (lower false-positive rate) |
| **Free tier** | No run limit from claude-prism; each provider plan's quota applies ([Gemini on a consumer plan: what the terms allow](#gemini-on-google-consumer-plans)) | 3 runs per Pro / Max / Ultra account, one-time — does not refresh |
| **After free tier** | No claude-prism fee | Typically $5–$25 per run, billed to usage credits (usage credits must be enabled) |
| **API-key-only Claude Code** | Works | Blocked (Claude.ai login required) |
| **Bedrock / Google Cloud Agent Platform (formerly Vertex) / Microsoft Foundry** | Works (provider-agnostic) | Not supported — runs a local review instead |
| **Zero Data Retention orgs** | Runs, but ZDR covers only the Claude side: code sent to Codex and Gemini falls under their own terms, and a Google consumer plan keeps it and may use it for model development and human review ([details](docs/privacy.md#what-we-dont-control)) | Not available for ZDR, HIPAA-configured, or CMEK organizations |
| **CI/CD** | `ci-review.sh` in GitHub Actions | `claude ultrareview` subcommand runs it from CI or scripts (`claude -p` does not return the result) |

The two tools optimize for different scenarios. `/code-review ultra` is a solid pre-merge confidence boost for Pro/Max/Ultra users working inside the Claude ecosystem. `/pi-multi-review` exists for everything outside that box — setups without a claude.ai login (API-key-only Claude Code, Bedrock, Google Cloud Agent Platform, Microsoft Foundry), and anyone who wants perspectives that don't share Claude's training data. It is not a drop-in fit for ZDR or regulated codebases, though: the review prompts, code included, go to Codex and Gemini under those providers' own terms ([details](docs/privacy.md#what-we-dont-control)).

### Compared to `codex-plugin-cc` (OpenAI official)

Let's be direct about this one. OpenAI ships [`codex-plugin-cc`](https://github.com/openai/codex-plugin-cc) — an official Claude Code plugin (35,580★ as of 2026-12-01, Apache-2.0) that puts Codex review inside Claude Code for free. Its `adversarial-review` prompt and our `/pi-multi-review --codex-only` share the same core instruction, word for word: *"break confidence in the change, not to validate it."* On top of that, recent `codex-cli` builds ship `codex review` as a built-in subcommand.

**If Codex is the only second opinion you want, use theirs.** It's official, better resourced, and architecturally ahead — it talks to the Codex app-server through a persistent broker instead of spawning a CLI per call, which sidesteps an entire class of timeout problems we spent six releases on.

What it won't do is call Gemini.

| | claude-prism | `codex-plugin-cc` |
|---|---|---|
| **Providers** | Codex + Gemini + Claude | Codex only |
| **Cross-provider juxtaposition** | Yes — the point of the tool | N/A (single provider) |
| **Finding checks** | Second-party: Claude checks Codex's findings against the code and Glob/Greps every cited reference to catch hallucinations | Self-reported 0–1 by Codex, no cross-check |
| **Architecture** | Bash wrappers, one CLI invocation per call | Persistent broker over unix socket + JSON-RPC, job files on disk |
| **Write access to your code** | None — read-only by design | `/codex:rescue` delegates fixes to Codex |
| **Background jobs** | No | Yes (`status` / `result` / `cancel`) |
| **Install** | `npm` / Homebrew / `./install.sh` | `/plugin marketplace add openai/codex-plugin-cc` |
| **CI/CD** | `ci-review.sh` in GitHub Actions | Bound to the Claude Code session |
| **Implementation** | ~1,000 lines / ~50 KB of Bash (the two wrappers) | ~297 KB of JavaScript (GitHub languages API, 2026-12-01) plus a `tests/` suite |
| **Maturity** | 10★, one maintainer | 35,580★ (2026-12-01), OpenAI |

The honest summary: on the Codex half, the official plugin is the better tool and we're not going to pretend otherwise. What it structurally cannot offer is a second provider — OpenAI has no incentive to route your review through Gemini. That gap is the only reason this project exists, and whether cross-provider review actually finds things a single provider misses is a claim we're currently testing rather than asserting.

### Why Trust the Findings?

Most AI review tools use a similar approach: have the AI score its own findings on a 0–100 confidence scale, then filter below a threshold. [Anthropic's official code review plugin](https://github.com/anthropics/claude-code/blob/main/plugins/code-review/README.md), for example, uses a ≥80 threshold. The problem is that LLM-generated confidence scores are non-deterministic — run the same review twice, you may get different scores.

claude-prism doesn't ask the reviewer how sure it is. A second model checks the finding instead: in `/pi-multi-review`, Claude reads the code each finding points at and labels it **Confirmed** (the failure scenario holds), **Refuted** (it doesn't — the code is not there, or doesn't behave as claimed), **Unconfirmed** (the code can't settle it, and the report says what would), or **Out of scope** (possibly real, but not this diff's to fix). The label is still a model's judgment, not a formula; what makes it checkable is that every label comes with its reason, and nothing is filtered out of sight. Cited files and symbols are looked up mechanically with Glob/Grep, so a reference to code that isn't there can't pass as Confirmed.

Only the CI review still uses the earlier evidence-based 0–100 score ([Confidence Scoring Framework](spec/confidence-scoring-v1.md)); the slash commands no longer score findings.

---

## Quick Start

### Prerequisites

| Tool | Required | Install |
|------|----------|---------|
| [Claude Code](https://claude.com/claude-code) | Yes | `npm install -g @anthropic-ai/claude-code` |
| [Antigravity CLI (`agy`)](https://github.com/google-antigravity/antigravity-cli) | For Gemini commands | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |
| [Codex CLI](https://github.com/openai/codex) | For Codex commands | `npm install -g @openai/codex` |

> **✅ Antigravity CLI Migration (completed June 2026)**
>
> Google [transitioned Gemini CLI to Antigravity CLI](https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/) at I/O 2026 — `@google/gemini-cli` stopped serving Google AI Pro, Ultra, and free Code Assist users on **June 18, 2026**. claude-prism migrated ahead of the cutoff: `call-gemini.sh` now drives [`agy`](https://github.com/google-antigravity/antigravity-cli) non-interactively via Google AI Pro OAuth.
>
> **What stays the same**: the script name, the `[gemini]` log tag, and the `GEMINI_MODEL` override all keep working — existing logs and commands are unaffected.
>
> **What changed**: authentication is OAuth-only (run `agy` once to log in; `GEMINI_API_KEY` is no longer read by the wrapper), and the binary path override is now `AGY_BIN` (`GEMINI_BIN` is honored as a deprecated alias only if it points to an `agy` binary). If you still have `@google/gemini-cli` installed, it is no longer used — you can uninstall it.

### Gemini on Google consumer plans

> **⚠️ Read this before signing in to `agy` with a personal Google account**
>
> The Gemini commands run the official, unmodified `agy` binary as a subprocess (`agy -p`), signed in with your own Google account; claude-prism never reads or forwards your OAuth tokens. Google's terms now permit this setup, including on consumer plans such as Google AI Pro. Google rewrote both pages below between 2026-11-28 and 2026-12-01; the earlier wording said that wrapping `agy` inside a third-party coding agent was not supported on consumer plans and could get the account suspended or terminated (checked 2026-12-26):
>
> - [Antigravity FAQ](https://antigravity.google/docs/faq#can-i-use-antigravity-cli-headless-mode-from-another-harness-or-share-accounts): *"Yes, running the unmodified Antigravity CLI in headless mode (agy -p)—including calling it as a tool or subagent from another harness—is permitted under our Terms of Service. However, repurposing the Antigravity harness as a raw model proxy for an external agent loop or sharing, pooling, or reselling individual entitlements across multiple users is not permitted."*
> - [Antigravity Additional Terms](https://antigravity.google/terms), section 6, still rules out three things: using Antigravity credentials such as OAuth tokens outside the official runtime; modifying or bypassing the runtime, or *"repurposing the Antigravity harness to act as a raw model proxy for an external agent loop or inference backend"*; and sharing, pooling or reselling entitlements. On enforcement: *"Violations may result in suspension of your Antigravity access with an appeal path for re-enablement. This will have no impact on your broader Google account."*
> - The [FAQ entry that names Claude Code](https://antigravity.google/docs/faq#can-i-use-third-party-software-such-as-hermes-openclaw-opencode-or-claude-code-with-my-antigravity-account) lists the same limits. It also covers Gemini inference in *"participating third-party apps"*, which is separate from the Antigravity login: sign in with Google on a Google AI Ultra plan or, without one, *"connect directly to Gemini models using a Gemini API key from Google AI Studio or the Gemini Platform API"*. It doesn't name claude-prism as one of those apps, and the Gemini commands don't use that route; they run `agy`.
>
> claude-prism doesn't touch your credentials or modify `agy`: each Gemini call hands one prompt to `agy -p`, and agy's own agent produces the answer. The terms don't define "raw model proxy", so whether a given use crosses that line is Google's call; the stated consequence is a suspension of Antigravity access that can be appealed. If you'd rather not take even that risk, don't install `agy`: `/pi-ask-codex` and `/pi-multi-review --codex-only` run on Codex alone. `ci-review.sh` calls the Gemini API with `GEMINI_API_KEY` and doesn't use `agy`.

### Install

**Quick install (recommended)**

```bash
npx claud-prism-aireview
```

This downloads the package and runs the installer in one step — it deploys commands to `~/.claude/commands/` and scripts to `~/.claude/scripts/`. No `postinstall` scripts are used; you explicitly run this command yourself.

**npm global install**

```bash
npm install -g claud-prism-aireview
claud-prism-aireview   # ← Required: deploys commands and scripts to ~/.claude/
```

> **Important:** `npm install -g` only places the binary in your PATH. You must run `claud-prism-aireview` once to actually deploy the commands. This is by design — we intentionally avoid `postinstall` scripts for [supply chain security](docs/supply-chain-security.md).

**Homebrew (macOS)**

```bash
brew tap tznthou/claude-prism
brew install claud-prism-aireview
```

**Manual**

```bash
git clone https://github.com/tznthou/claude-prism.git
cd claude-prism
./install.sh
```

The installer checks prerequisites, verifies file integrity via SHA256 checksums, backs up existing files, then copies commands to `~/.claude/commands/` and scripts to `~/.claude/scripts/`.

### Verify

```bash
./tests/smoke-test.sh
```

### Uninstall

```bash
npx claud-prism-aireview --uninstall
# or manually:
./uninstall.sh
```

---

## Commands

| Command | Provider | Description |
|---------|----------|-------------|
| `/pi-ask-codex` | Codex | Direct Q&A — get OpenAI's perspective |
| `/pi-ask-gemini` | Gemini | Direct Q&A — get Google's perspective |
| `/pi-askall` | Codex + Gemini + Claude | Ask all providers the same question — three perspectives with synthesis |
| `/pi-ui-design` | Gemini | HTML mockup from design spec |
| `/pi-research` | Gemini + WebSearch + Claude | Structured technical research — dual-track search (Gemini + WebSearch parallel) |
| `/pi-multi-review` | Codex + Gemini + Claude | Triple-provider adversarial review with divided attack surfaces (smart routing + every finding checked and labeled); `--codex-only` for a Codex-only review |
| `/pi-plan` | Codex + Gemini + Claude | Multi-provider implementation planning for architectural decisions |
| `/pi-code-review` | Codex + Claude | Alias for `/pi-multi-review --codex-only` |

> `/pi-ui-review` was removed in v0.17.0: ask Claude Code directly for UI/UX review; for a cross-provider second opinion, use `/pi-multi-review <file>` — its Gemini track focuses on design, UX, and accessibility.
>
> `/pi-fact-check` was removed in v0.19.0: ask Claude Code directly to fact-check with web search. Its Gemini track only added a second search engine, and under agy's headless mode it came back empty whenever Gemini tried to open a page.
>
> `/pi-code-review` is an alias for `/pi-multi-review --codex-only` since v0.19.0: it runs that command with whatever arguments you pass. It is the same Codex review with the same attack surface, and its findings are checked and labeled like every other `/pi-multi-review` report instead of scored.

All commands include **graceful degradation** — if a provider is unavailable, Claude continues with the remaining providers instead of failing. Every failure includes a **structured error diagnostic** (TIMEOUT, RATE_LIMIT, AUTH_ERROR, PERMISSION, SANDBOX, NETWORK, EMPTY_OUTPUT, CLI_ERROR, or CLI_NOT_FOUND) and suggests an alternative command.

### `/pi-ask-codex` — Ask OpenAI

Direct Q&A with Codex. Good for getting a second opinion on any technical question.

```
/pi-ask-codex What's the best way to handle optimistic updates in React Query v5?
```

### `/pi-ask-gemini` — Ask Google

Direct Q&A with Gemini. Leverages Google's broad ecosystem knowledge.

```
/pi-ask-gemini Compare Bun vs Deno vs Node.js for a new backend project in 2026
```

### `/pi-askall` — Ask All Providers

Ask Codex and Gemini the same question in parallel and read the answers side by side. Works with **any topic** — not limited to code. Each provider responds independently (no cross-contamination). Claude marks where they agree, and — more usefully — **where they don't**: the divergence tells you which parts of the answer are actually settled and which are one model's guess. A synthesized take follows, but both providers' full answers are printed above it, unedited.

```
/pi-askall Should we use a monorepo or polyrepo for the new microservices?
/pi-askall What's the best approach for real-time sync in a collaborative editor?
```

### `/pi-ui-design` — HTML Mockup from Design Spec

Gemini reads a design specification and generates a self-contained HTML mockup (Tailwind v4 CDN) you can preview in a browser. Confirm the design visually, then let Claude Code implement it into your project.

```
/pi-ui-design design-spec.md              # generate HTML mockup from design spec
/pi-ui-design "a SaaS dashboard"          # no spec → Gemini drafts spec first, then mockup
```

### `/pi-research` — Technical Research

Dual-track search: Gemini (search grounding) and WebSearch run in parallel for structured technical research with comparison tables, recommendations, and source URLs. If one track fails, the other covers the gap. Gemini works from its search results only (headless agy ends its answer if it tries to open a page or a file), and its citations, which arrive as Google grounding redirect links, are resolved to the real URLs before they're checked. If the topic relates to the current project, relevant context (dependencies, existing patterns) is automatically included. Results can optionally be saved to `.claude/pi-research/` for future reference.

```
/pi-research Best authentication libraries for Next.js App Router
/pi-research Monorepo tooling: Turborepo vs Nx vs Moon
```

### `/pi-multi-review` — Triple-Provider Adversarial Review (Divided Attack Surfaces)

The flagship command. Sends the same code to **both** Codex and Gemini for **adversarial review with divided attack surfaces** — Codex attacks security & data integrity (auth, data loss, race conditions, schema drift, etc.), Gemini attacks design, UX & maintainability (edge-case UX, accessibility, abstraction leaks, test coverage, etc.). Claude synthesizes:

1. **Consensus** — issues both providers flagged (fix first)
2. **Divergence** — issues only one found (Claude judges validity)
3. **Guideline compliance** — violations of `CLAUDE.md` / `Agents.md` project rules
4. **Claude supplement** — issues neither caught

**Every finding checked**: Claude checks each finding from every provider against the code and gives it one label — **Confirmed**, **Refuted**, **Unconfirmed** (with what would settle it), or **Out of scope** (real but outside this diff: untouched existing code, or something the project's linter already catches). Cited files and symbols are verified with Glob/Grep; a reference that doesn't exist makes the finding Refuted. Refuted and Out of scope findings are listed at the end with their reasons rather than hidden. `--verbose` and `show scores` are gone along with the scores.

**Smart Routing** (v0.7.0): Automatically detects the domain of changes (frontend/backend/fullstack) from file extensions and paths. During synthesis, the domain-authoritative provider gets higher weight — Gemini for frontend (UI/UX expertise), Codex for backend (security/algorithm expertise). Both providers are called on every first-round review unless you pass `--codex-only`; weighting only affects how Claude resolves disagreements.

**Report on the first result, recheck the fixes**: you don't wait for the slower provider. The report appears as soon as one returns — usually Codex — with the other shown as `pending`, and the late one is appended as an addendum. If you've already started fixing by then, the addendum says it reviewed an earlier version and marks each of its findings Fixed, Still present, or Not verified. After fixing, run it once more with `--recheck`: only Codex is called, and Codex and Claude both go through every finding from the previous report, Gemini's included, marking each Fixed, Still present, or Not verified. That's the last round — whatever is left is marked Fix now or Defer, and no third pass is suggested.

**Codex only**: `--codex-only` skips Gemini and gives Codex the whole attack surface instead of the security half (the security list plus empty-state, null, timeout, and degraded-dependency behavior). The findings are checked and labeled the same way. Use it when you don't have `agy`, or want a review in a minute or two instead of waiting on Gemini. `/pi-code-review` is an alias for it.

```
/pi-multi-review                   # review staged changes
/pi-multi-review --pr              # review entire PR
/pi-multi-review --codex-only      # Codex alone, full attack surface
/pi-multi-review --recheck         # after fixing: Codex only, previous findings checked one by one
```

### `/pi-plan` — Multi-Provider Implementation Planning

For tasks with **multiple viable approaches** — architectural decisions, tech stack selection, migration strategies. Claude first confirms any direction-changing assumptions with you (external calls run minutes — misreads get caught up front), then consults Codex and Gemini for independent architectural analysis and synthesizes into a structured plan file. Provider disagreements resolve by repo-grounded evidence over generic best practice.

Plans are saved to `.claude/pi-plans/` and include: context, scope boundaries, multi-provider analysis, step-by-step implementation, key files, risks, and verification criteria. Plans persist across sessions.

Best for complex decisions; for simple task breakdown, use Claude Code's built-in plan mode instead.

```
/pi-plan Migrate from REST to GraphQL — evaluate Apollo vs Relay vs urql
/pi-plan Refactor the payment module to support multiple providers
```

---

## Architecture

```mermaid
flowchart LR
    User["👤 You"] <--> Claude["🟣 Claude Code\n(Orchestrator)"]
    Claude -->|"/pi-ask-codex\n/pi-askall\n/pi-multi-review\n/pi-plan"| Codex["🟢 Codex CLI"]
    Claude -->|"/pi-ask-gemini\n/pi-askall\n/pi-ui-design\n/pi-research\n/pi-multi-review\n/pi-plan"| Gemini["🔵 agy (Antigravity CLI)"]
    CI["⚙️ GitHub Actions"] -->|"ci-review.sh"| GeminiAPI["🔵 Gemini API"]
    CI -->|"ci-review.sh"| OpenAIAPI["🟢 OpenAI API"]
    CI -->|"synthesis"| ClaudeAPI["🟣 Claude API"]
```

### How It Works

1. User types a slash command in Claude Code (e.g., `/pi-multi-review src/auth.ts`)
2. Claude Code reads the command definition (Markdown with instructions)
3. Claude reads the relevant code, builds a prompt
4. For commands that call two or more providers, Claude fans out via **sub-agents** (see [Empirical Foundation](#empirical-foundation) below)
5. Each sub-agent calls its shell script via Bash tool → script invokes the external CLI
6. External AIs process requests in parallel, return results
7. Claude presents the synthesis, adding its own perspective where relevant

---

## Empirical Foundation

Most AI orchestration tools claim "we call multiple providers in parallel." We ran controlled experiments across three execution layers to verify that claim actually holds inside Claude Code — and found it doesn't, unless you architect specifically for it.

### The question

When Claude Code dispatches two Bash tool calls "in parallel" (same message, `call-codex.sh` + `call-gemini.sh`), are they actually running concurrently? Or is there a hidden queue?

### The experiments (N=36+)

Five groups, three candidate hypotheses (queue / provider contention / capacity):

| Group | Setup | Tests |
|---|---|---|
| **A** | Main conversation, 2 Bash calls (Codex + Gemini) | Queue at main-conversation layer |
| **B** | Main conversation → 2 sub-agents, each runs 1 CLI | Queue at sub-agent layer |
| **B-hold15 / B-sleep / B-swap** | Variable isolation | Rule out CLI / provider / order |
| **F** | 2 sub-agents, both Gemini | Rule out provider heterogeneity |
| **D** | Raw OS shell `&` fork | Baseline (below Claude Code) |

### The result — layered behavior (MECE)

| Layer | Queue Serialize | Long-silence Watchdog | Sleep Guard | Auto-bg |
|---|---|---|---|---|
| OS shell `&` fork | ❌ | ❌ | ❌ | ❌ |
| Sub-agent Bash | ❌ (true parallel) | ❓ untested | ✅ | 🔥 rare |
| **Main-conversation Bash** | ✅ (structural FIFO) | ❌ | ❌ | ❌ |

- **Layer A: N=7 runs, `delta/first_exec` = 1.00 across two capacity windows.** The cleanest signature: Codex executed for 150s, Gemini's invoke timestamp aligned with Codex's end timestamp *to the second*. Zero variance.
- **Layer B: N=13, median dispatch delta 2.8s.** `B-hold15` showed Gemini dispatches while Codex is still in `sleep 15`; `B-sleep` showed Gemini dispatches with no Codex CLI present at all.
- **OS layer: N=6, delta ≈ 0s.** No constraint below Claude Code.

### Visual — same work, different layout

```mermaid
sequenceDiagram
    participant M as Main conversation
    participant S1 as Sub-agent 1
    participant S2 as Sub-agent 2

    Note over M: Anti-pattern (structural FIFO)
    M->>M: Bash: call-codex.sh (10s)
    M->>M: Bash: call-gemini.sh (queued)
    Note over M: Total: 20s

    Note over M,S2: Correct pattern (sub-agent fan-out)
    M->>S1: Agent (codex side)
    M->>S2: Agent (gemini side)
    par
      S1->>S1: Bash: call-codex.sh (10s)
    and
      S2->>S2: Bash: call-gemini.sh (10s)
    end
    Note over M,S2: Total: ~13s (10s exec + 2.8s dispatch)
```

### Why this matters

`pi-askall`, `pi-plan`, `pi-multi-review` — every command that calls 2+ providers — uses **sub-agent fan-out**, not direct parallel Bash. That's not an architectural preference. It's the only layer that delivers real concurrency under Claude Code's structural FIFO.

Summary, per-layer data, and product decision trace: [docs/research/bash-tool-parallelism.md](docs/research/bash-tool-parallelism.md).

---

## Tech Stack

| Technology | Purpose | Notes |
|------------|---------|-------|
| Bash | CLI wrapper scripts | Handles binary detection, logging, stdin piping |
| Markdown | Slash command definitions | Claude Code reads these as instructions |
| Claude Code | Orchestrator | Reads commands, dispatches via sub-agent fan-out |
| Codex CLI | OpenAI access | Code review and Q&A (model configurable) |
| agy (Antigravity CLI) | Google access | Research, UI mockups, Q&A (model configurable) |
| GitHub Actions | CI/CD integration | Automated PR review via REST APIs |

## Project Structure

```
claude-prism/
├── .github/
│   ├── dependabot.yml          # Dependabot version updates (github-actions weekly)
│   └── workflows/
│       ├── ai-review.yml       # Label-triggered CI review
│       ├── release.yml         # npm OIDC publish + GitHub Release
│       ├── shellcheck.yml      # ShellCheck static analysis
│       ├── smoke-test.yml      # Smoke tests on Linux
│       └── traffic-stats.yml   # GitHub traffic data collection (weekly)
├── docs/                       # Deep-dive documentation (see Documentation below)
├── spec/                       # Standalone specifications
│   └── confidence-scoring-v1.md  # Evidence-based scoring (only the CI review still uses it)
├── commands/                   # Slash command definitions (Markdown)
├── scripts/                    # CLI wrappers & utilities (Bash)
│   ├── call-codex.sh           # Codex CLI wrapper (with soft-timeout)
│   ├── call-gemini.sh          # agy (Antigravity CLI) wrapper (with soft-timeout)
│   ├── detect-domain.sh        # Domain detection for smart routing
│   ├── analyze-log.sh          # Invocation lifecycle diagnostics
│   ├── ci-review.sh            # CI/CD review orchestrator (curl APIs)
│   └── usage-summary.sh        # API usage statistics
├── tests/smoke-test.sh
├── checksums.sha256            # SHA256 checksums for integrity verification
├── install.sh / uninstall.sh
├── README.md / README.zh-TW.md
└── CHANGELOG.md
```

Installed to:

```
~/.claude/
├── commands/                   # ← command definitions copied here
├── scripts/                    # ← wrapper scripts copied here
└── logs/
    ├── multi-ai-YYYY-MM.log    # Call logs, monthly rotation (v0.14.4+)
    └── multi-ai.log            # Symlink → current month's log file
```

---

## Configuration

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `GEMINI_MODEL` | (CLI default) | Override Gemini model — uses agy display-name format (e.g. `Gemini 4 Neon (Medium)`); names change, so run `agy models` for the exact names |
| `CODEX_MODEL` | (CLI default) | Override Codex model (e.g. `o3`); run `codex doctor` to see the current default |
| `AGY_BIN` | (auto-detect) | Path to the `agy` binary |
| `GEMINI_BIN` | — | Deprecated alias for `AGY_BIN`; honored with a WARN only if it points to an `agy` binary |
| `CODEX_BIN` | (auto-detect) | Path to codex binary |
| `MULTI_AI_LOG_DIR` | `~/.claude/logs` | Log directory |
| `CLAUDE_PRISM_TIMEOUT` (v0.14.0+) | `110` | Soft-timeout wall-clock limit in seconds, range 1..3600. Invalid values fall back to 110 with a WARN log entry. When exceeded, the wrapper emits rc=124 + stderr sentinel + `soft_timeout` log event instead of being silently SIGKILL'd by the caller (e.g. the Claude Code Bash tool timeout). The 110s default applies to direct wrapper calls; pi-* commands set their own value — `300` for `/pi-ask-codex`, `/pi-ask-gemini`, `/pi-ui-design` and `540` for `/pi-askall`, `/pi-plan`, `/pi-multi-review`, `/pi-research` — leaving headroom under the 600s Claude Code Bash tool limit. Widen per-invocation for known-long runs: `CLAUDE_PRISM_TIMEOUT=180 ./call-codex.sh "40KB review prompt"` |

By default, scripts defer to each CLI's built-in default model — no configuration needed. To pin a specific model:

```bash
# Shell profile (~/.zshrc or ~/.bashrc)
export GEMINI_MODEL="Gemini 4 Neon (Medium)"  # names change; run `agy models` for the exact name
export CODEX_MODEL="o3"

# Or per-invocation via the -m flag
~/.claude/scripts/call-gemini.sh -m "Gemini 4 Neon (Medium)" "your prompt"
```

### Script Features

Both wrapper scripts support:

| Feature | Description |
|---------|-------------|
| **Streaming output** | CLI responses stream directly to stdout via `tee` — no buffering |
| **SIGHUP survival** | Scripts ignore `SIGHUP`, so they survive terminal detach when backgrounded |
| **Background fallback** | Each invocation writes to its own `mktemp` file (v0.14.2+, byte-sync). Sub-agent fan-out skills (`pi-askall` / `pi-plan` / `pi-multi-review`) pass `$CLAUDE_PRISM_OUT_TMP` for caller-owned isolated reads (v0.14.3+, resolves cross-session race); direct skills still read the shared `pi-{codex,gemini}-last.out` symlink on empty stdout (legacy best-effort) |
| **Binary detection** | Searches multiple paths for the CLI binary |
| **Logging** | Every call logged to `~/.claude/logs/multi-ai.log` with timestamps |
| **`--dry-run`** | Test without calling the API (no tokens consumed) |
| **Stdin piping** | `echo "code" \| call-gemini.sh "prompt"` for long inputs. Note: Gemini prompts (including appended stdin) are capped by size in bytes due to agy's command-line delivery: 120,000 bytes on Linux, 480,000 on macOS; Codex has no such limit (stdin pipe) |
| **Model override** | `-m model-name` to use a different model |
| **`--no-tools`** (Gemini only) | Prepends a line telling Gemini to work only from the prompt. agy runs headless, where a tool call that needs permission is auto-denied and the reply comes back empty (`EMPTY_OUTPUT`). Use it when the prompt already holds everything, e.g. a review with the full diff; `/pi-multi-review` passes it |
| **No repo access by default** (Gemini only) | Gemini gets the prompt plus what agy itself adds, such as your global rules in `~/.gemini/GEMINI.md`, and no project files. The wrapper starts agy in an empty directory and denies its file, command and MCP tools for that run; Google search still works. `--read-repo` opens the repo root for one call, and agy's own mode then decides about commands and edits. No bundled command uses it, and it cannot be combined with `--no-tools`. Needs an agy that supports `--settings`. This does not apply to Codex, which can read files beyond the prompt ([details](docs/privacy.md#what-gets-sent-to-external-providers)) |
| **Soft-timeout** (v0.14.0+) | Provider CLI calls capped at `CLAUDE_PRISM_TIMEOUT` seconds (default 110, range 1..3600). On exceed: rc=124, stderr sentinel, `soft_timeout` log event classified as SOFT_TIMEOUT by `analyze-log.sh` — fires *before* the caller (e.g. the Claude Code Bash tool timeout) silently kills the script. pi-* commands set `300` or `540`, under the 600s Bash tool limit |

### Customization

**Adding a new provider:** create `scripts/call-newprovider.sh` and `commands/pi-ask-newprovider.md` following existing patterns, then run `./install.sh`.

**Changing review prompts:** edit the `.md` files in `commands/` — prompt templates are inline.

---

## Documentation

Everything beyond "how to install and use" lives in [`docs/`](docs/):

| Topic | English | 繁體中文 |
|---|---|---|
| Observability — usage stats, invocation diagnostics, cache TTL | [docs/observability.md](docs/observability.md) | [docs/observability.zh-TW.md](docs/observability.zh-TW.md) |
| CI/CD Integration — GitHub Actions workflow, CI env vars, security notes | [docs/ci-cd.md](docs/ci-cd.md) | [docs/ci-cd.zh-TW.md](docs/ci-cd.zh-TW.md) |
| Cost Estimation — per-command token ranges, cost control tools | [docs/cost.md](docs/cost.md) | [docs/cost.zh-TW.md](docs/cost.zh-TW.md) |
| Supply Chain Security — `postinstall`-free design, defense layers, self-verification | [docs/supply-chain-security.md](docs/supply-chain-security.md) | [docs/supply-chain-security.zh-TW.md](docs/supply-chain-security.zh-TW.md) |
| Privacy & Data Flow — what leaves your machine, what stays local, provider terms | [docs/privacy.md](docs/privacy.md) | [docs/privacy.zh-TW.md](docs/privacy.zh-TW.md) |
| Reflections — design notes and lessons learned | [docs/reflections.md](docs/reflections.md) | [docs/reflections.zh-TW.md](docs/reflections.zh-TW.md) |
| Research — Bash tool parallelism study behind the sub-agent fan-out design | [docs/research/bash-tool-parallelism.md](docs/research/bash-tool-parallelism.md) | — |
| [Confidence Scoring Framework](spec/confidence-scoring-v1.md) | spec — retired in the slash commands, still used by the CI review | — |
| [CHANGELOG](CHANGELOG.md) | version history | — |

---

## FAQ

**Q: Does Claude actually call the external CLIs, or does it fake the results?**

With logging enabled (default), check `~/.claude/logs/multi-ai.log` to verify. Each call is timestamped with model name and prompt/response length.

**Q: What if I only have one provider CLI installed?**

That's fine. All commands include graceful degradation with **structured error diagnostics** — if a provider is unavailable, the failure message includes the specific reason (TIMEOUT, RATE_LIMIT, AUTH_ERROR, PERMISSION, SANDBOX, NETWORK, EMPTY_OUTPUT, CLI_ERROR, or CLI_NOT_FOUND) and suggests an alternative command. `/pi-multi-review` and `/pi-askall` will use Claude + the available provider (two perspectives instead of three). With `--codex-only`, if Codex is unavailable, Claude reviews alone and says so. `/pi-research` uses dual-track search (Gemini + WebSearch simultaneously); if both fail, it falls back to Claude's training data.

**Q: What if a provider returns an unexpected format?**

Claude handles it. If Codex or Gemini doesn't follow the requested severity-tag/verdict format, Claude extracts actionable insights from the raw text using semantic matching rather than format parsing. Verdicts show "—" in the comparison table when not provided. A reply that is well-formed but hollow — e.g. a lone `VERDICT: safe`, with no findings and nothing naming the code it checked — is treated as DEGRADED: that provider counts as unavailable for the review, and Claude reviews in its place.

**Q: How much does this cost?**

See [docs/cost.md](docs/cost.md) for per-command token consumption ranges and cost control tools.

**Q: The Gemini provider keeps timing out or responding very slowly?**

If the default model is being rate-limited, pick another model from `agy models` and set it in `GEMINI_MODEL` (e.g. `GEMINI_MODEL="Gemini 4 Neon (Medium)"`; names change, so use the exact name `agy models` prints). If the symptom is empty output rather than slowness, read the error first: the wrapper now relays agy's own explanation. The usual cause is a tool call that headless agy auto-denied because Gemini tried to run a command. Put what Gemini needs into the question instead of asking it to run anything (`/pi-multi-review` already tells it not to), and don't work around it with `--dangerously-skip-permissions`.

**Q: Can I use this with other Claude Code setups?**

Yes. The commands and scripts are standalone — they only depend on `~/.claude/` directory conventions that Claude Code uses.

**Q: Can I run the commands headless — `claude -p`, the Agent SDK, or CI?**

Yes, but set the permission mode yourself. A headless session has no one to approve anything, so in `default` mode the Bash calls that start the Codex and Gemini wrappers get denied. The command keeps going — graceful degradation carries on without those providers — and you end up with a Claude-only answer. Since Claude Code 2.1.302, `claude -p` and Agent SDK sessions with no permission mode start in `default` on third-party providers (Bedrock, Vertex, Foundry), with telemetry off, or on a fresh install. Some of those cases used to start in auto mode, so a setup that worked before can start dropping its providers after an upgrade. Pass `--permission-mode auto`, or set `permissions.defaultMode` in your settings. Auto mode still runs every call past a classifier, so confirm the providers actually ran: each command adds a `⚠️ … unavailable` note when one drops out, and with `--output-format stream-json` the final `result` event lists any `permission_denials`.

**Q: Where's the Privacy / Supply Chain Security info?**

In [docs/privacy.md](docs/privacy.md) and [docs/supply-chain-security.md](docs/supply-chain-security.md).

---

## Contributing

We welcome contributions! Whether it's bug fixes, new provider integrations, prompt improvements, or documentation — check out our [Contributing Guide](CONTRIBUTING.md) to get started.

This project follows the [Contributor Covenant Code of Conduct](CODE_OF_CONDUCT.md). By participating, you are expected to uphold this code.

**Quick links:**

- [Development setup](CONTRIBUTING.md#getting-started)
- [Code standards](CONTRIBUTING.md#code-standards) (Bash 3.2+, ShellCheck, conventional commits)
- [Submitting a PR](CONTRIBUTING.md#submitting-changes)
- [Reporting issues](CONTRIBUTING.md#reporting-issues)

---

## Acknowledgments

`/pi-fact-check` (retired in v0.19.0) started by referencing the `super-fact-checker` methodology from [newtype-os](https://github.com/newtype-01/newtype-os) (whose author is a YouTuber I really enjoy). We later realized borrowing someone else's framework didn't feel right, so we rewrote the whole thing from scratch with our own approach: cross-provider verification, adversarial evidence, and a simplified verdict system. Huge thanks for the starting point.

---

## License

This project is licensed under [MIT](LICENSE).

---

## Author

**tznthou** — [tznthou.com](https://tznthou.com) · [service@tznthou.com](mailto:service@tznthou.com)
