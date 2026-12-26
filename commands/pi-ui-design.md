---
command: pi-ui-design
description: HTML mockup generation via Gemini — from design spec to previewable prototype
---

# UI/UX Mockup via Gemini

Use Gemini (via agy, the Antigravity CLI) to generate a previewable HTML mockup from a design specification document. The mockup is a single self-contained HTML file (Tailwind CDN) that can be opened in a browser for visual confirmation before implementation.

**Workflow**: `Design spec → /pi-ui-design → Browser preview → Confirm → Claude Code implements`

## Execution

> **Bash invocation rules (v0.12.3+)**: Call `call-codex.sh` / `call-gemini.sh` in **foreground synchronous mode** with `timeout: 600000` (Bash tool's 10-minute ceiling). **Do not** use `&`, **do not** set `run_in_background: true`, **do not** use `nohup` — Claude Code 2026-04+ has an auto-background child-lifecycle regression that silently kills the process (output file stays 0 bytes). Use `run_in_background: true` + BashOutput polling only as an exception when the call is genuinely expected to exceed 10 minutes.

### 1. Parse input

Based on `$ARGUMENTS`:
- **File path** (`.md`, `.txt`): read the file as a design specification → Gemini generates HTML mockup
- **Text description** (no file): treat as requirements → Gemini generates a design spec first, then ask user if they want to proceed to mockup
- **No args**: use AskUserQuestion to ask what to design

### 2. Read the design spec

Read the design specification file using the Read tool. Identify the key sections that inform the mockup:
- Information Architecture (routes, page structure)
- Layout Specification (grid, spacing, responsive breakpoints)
- Component Breakdown (component tree, key elements)
- Visual Direction (colors, typography, spacing scale)
- Interaction Design (hover states, transitions)

### 3. Call Gemini — Generate HTML mockup

**Step 3a — Persist the full prompt (framing + spec) to a temp file:**

1. Bash: `PROMPT_FILE=$(mktemp -t prism-ui-design-XXXXXX.md) && echo "$PROMPT_FILE"` — capture the path.
2. Use the Write tool to write the following prompt to that path, with the spec content from Step 2 appended at the end:

```
You get exactly one turn. If the spec is incomplete, do not ask — make reasonable design decisions and mark each with an HTML comment: <!-- ASSUMPTION: ... -->

You are a senior frontend engineer. Generate a single self-contained HTML file that serves as a high-fidelity visual mockup based on the design specification below.

Requirements:
- Use Tailwind CSS v4 via CDN: <script src="https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4"></script>
- Configure custom colors, fonts, and spacing from the spec via a <style type="text/tailwindcss"> block using @theme variables, e.g. @theme { --color-primary: #0ea5e9; --font-display: "Inter", sans-serif; } — Tailwind v4 has no JS config object
- Import any Google Fonts specified in the design via <link> tags
- Responsive: implement all breakpoints from the spec (mobile-first)
- Meet WCAG 2.2 AA basics: alt text on images, labels on form controls, visible focus states, sufficient color contrast
- Include realistic placeholder content (not lorem ipsum — use contextually appropriate text)
- Implement hover states and CSS transitions as specified
- All styles via Tailwind classes or inline <style> for effects Tailwind can't handle (gradients, overlays, etc.)
- No external dependencies beyond the Tailwind CDN and Google Fonts
- Add HTML comments marking each major section for easy reference
- If the spec defines multiple pages, implement the HOME PAGE only. Add navigation links as anchors that scroll to section placeholders.

Structure the HTML as:
1. <head> — meta viewport tag, Tailwind CDN, Google Fonts, @theme config, any CSS overrides
2. <body> — Semantic HTML5 with proper landmarks (header, main, nav, footer)
3. Sections matching the spec's page structure

Output ONLY the HTML file content, starting with <!DOCTYPE html> — no explanation before or after, no markdown code fences.

Design specification:
$SPEC_CONTENT
```

If the spec exceeds 4000 chars, extract the sections most relevant to visual implementation (Layout, Visual Direction, Component Breakdown) and summarize the rest.

**Step 3b — Call Gemini with the prompt file on stdin:**

```bash
CLAUDE_PRISM_TIMEOUT=300 CLAUDE_PRISM_CALLER=pi-ui-design ~/.claude/scripts/call-gemini.sh "HTML mockup" < "$PROMPT_FILE"
```

### 3-alt. Alternative: text description (no spec file)

If the user provided a text description instead of a file, first call Gemini to generate a design spec. The description never goes into the Bash command itself: Bash runs backticks and `$(...)` even inside double quotes, so quoted text could be altered or executed.

1. Bash: `PROMPT_FILE="$(mktemp -d "${TMPDIR:-/tmp}/prism-ui-spec-XXXXXX")/prompt.md" && echo "$PROMPT_FILE"` — capture the path (the file does not exist yet).
2. Use the Write tool to write the following prompt to that path:

```
You get exactly one turn: do not ask clarifying questions. If requirements are ambiguous, make reasonable design decisions and note them.

You are a senior UX/UI designer. Generate a concise design specification for:

$ARGUMENTS

Include: Information Architecture, Layout (ASCII wireframe), Component Breakdown, Visual Direction (hex colors, font suggestions, spacing), and Interaction Design.
Use tables where appropriate. Be specific — provide actual values.
Keep it under one page — this spec feeds a mockup generator, not a design system.
```

3. Call Gemini with the file on stdin. A shell variable does not survive into the next Bash call, so put the captured path in place of `$PROMPT_FILE`. The quoted label is fixed text: copy it as is, because the description is already in the file.

```bash
CLAUDE_PRISM_TIMEOUT=300 CLAUDE_PRISM_CALLER=pi-ui-design ~/.claude/scripts/call-gemini.sh "design spec" < "$PROMPT_FILE"
```

Present the spec to the user and ask: **"Generate an HTML mockup from this spec?"** If yes, proceed to Step 3.

### 4. Handle failures

If Gemini fails (script exits non-zero or CLI not found):
- Claude generates the HTML mockup directly using the same requirements (Tailwind CDN, responsive, semantic HTML5, realistic content).
- Include the specific failure reason from stderr (TIMEOUT, RATE_LIMIT, AUTH_ERROR, PERMISSION, NETWORK, EMPTY_OUTPUT, CLI_ERROR, or CLI_NOT_FOUND).
- Note in output: "⚠️ Gemini unavailable ([reason]) — mockup generated by Claude only."

If the Bash tool was backgrounded or returned empty output, read the result from `~/.claude/logs/pi-gemini-last.out` (persisted by the script's `tee` safety net).

### 5. Claude post-processing

After Gemini responds with HTML, Claude reviews:

- **Spec fidelity**: verify colors, fonts, spacing match the design spec
- **Accessibility**: check semantic HTML, contrast, alt texts
- **Responsiveness**: confirm mobile/tablet/desktop breakpoints are implemented
- **Practical fixes**: fix broken Tailwind classes (including v3-era class names renamed in v4), missing CDN links, incorrect color values
- **Assumption audit**: collect all `<!-- ASSUMPTION: ... -->` comments and list them in the Claude Review section so the user can confirm or correct each one

If Claude finds issues, **fix them inline** before saving.

### 6. Save and present

Save the HTML file next to the design spec (or in a user-specified location). Then:

```
## HTML Mockup

> Generated by **Gemini** | Reviewed by **Claude**
> Design spec: [file path]
> Mockup: [saved file path]

### Claude Review
[Issues found and fixed, or "No corrections needed"]

### Next Steps
Open the HTML file in a browser to preview. When you're happy with the design:
1. **Adjust** — Tell me what to change in the mockup
2. **Implement** — I can implement this design into your project (Next.js / React / etc.)
3. **Review** — I can audit the mockup for accessibility and UX; for a cross-provider second opinion, run `/pi-multi-review <file>`
```
