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

[English](README.md)

Claude Code 的跨 Provider AI 調度工具 — 看見單一模型永遠不會給你看的那一面。

---

## 核心概念

### 問題

AI code review 很吵。市場上最好的工具 F1 score 大概也才 64%——有相當比例的發現不是假警報就是漏網之魚。多數工具的解法是讓 AI 自己評估信心度（「我 90% 確定這是 bug」），但這就是自己改自己的考卷。

還有一個更深層的結構性問題：當 Claude Code 寫你的程式碼**同時也** review 它時，你會得到**同源盲點**。同一個模型有相同的知識缺口，某些類型的 bug、設計缺陷和安全問題會持續漏掉。就算開四個 Claude agent 來 review 也一樣，因為底層訓練資料和偏好都相同。更多 agent ≠ 更多觀點。

### 解法

**1. 跨 Provider 對照**：Claude 負責調度，review 任務分派給 **Gemini** 和 **Codex**。三個 provider、三組訓練資料、三組盲點。這些發現是**並排攤開**給你看，不是合成一個結論——**Codex 提了而 Claude 沒提的那條，才是你最該看的**。差異本身就是訊號：不是因為誰對誰錯，而是因為那個 gap 很可能也正是你自己讀漏的地方。

**2. 每一條發現都對照程式碼檢查**：模型說有問題，不代表就有問題。Codex、Gemini 提出的每一條發現，都由另一個模型 Claude 對照程式碼檢查：引用的檔案和符號用 Glob/Grep 查是否真的存在，再標上「成立」（Confirmed）、「不成立」（Refuted）、「判斷不了」（Unconfirmed）或「不在這次範圍」（Out of scope），並附上理由。判定不成立的也留在報告裡、寫明原因，你看得到哪些被排除，覺得判錯可以自己再看。

**3. Local-first**：程式碼直接送到各家 provider 的 API，中間沒有任何中繼伺服器、沒有第三方經手你的 code。

### 為什麼選 claude-prism？

| | claude-prism | 單一 Provider 多 Agent 審查 |
|---|---|---|
| **Provider 多樣性** | Codex + Gemini + Claude（3 個獨立模型） | 多個 agent，同一底層模型 |
| **盲點覆蓋** | 跨訓練資料：每個模型抓到其他模型漏掉的 | 同一訓練資料偏差在 agent 間放大 |
| **成本** | 不按 PR 收費，用你現有的 Codex CLI / Antigravity CLI 方案（[Gemini 走 Google 個人方案：條款允許什麼](#在-google-個人方案上使用-gemini)） | 每 PR $15–25（官方工具，Team/Enterprise 方案） |
| **速度** | 只叫一家約 1–2 分鐘；`/pi-multi-review` 先回來的那家（通常是 Codex）一到就出報告，Gemini 之後補一段 | ~20 分鐘 |
| **可用性** | 任何有 CLI 的人 | 僅限付費團隊方案 |
| **發現怎麼把關** | 第二方檢查：Claude 對照程式碼逐條判定並附理由，引用的檔案與符號用 Glob/Grep 實查 | LLM 自評，AI 給自己打信心分數 |
| **資料路徑** | Local-first：直連 provider API，無中繼伺服器 | 依服務而異 |

### 與 `/code-review ultra`（ultrareview）的比較（2026-04-16 發布）

Anthropic 在 2026-04-16 隨 Claude Opus 4.7 一起推出 [ultrareview](https://code.claude.com/docs/en/ultrareview.md)（[公告](https://www.anthropic.com/news/claude-opus-4-7)）。指令現在叫 `/code-review ultra`，帳號可用 ultrareview 時 `/ultrareview` 仍是 alias。它是 research preview，功能、價格、可用性都可能變，以下為 2026-12-01 查證。它是雲端 review，在遠端 sandbox 啟動一整批 Claude agent，每個發現都獨立驗證。相較單次 `/review` 是實質升級，但和 claude-prism 打的是不同的戰場：

| | claude-prism `/pi-multi-review` | `/code-review ultra` |
|---|---|---|
| **模型多樣性** | Codex + Gemini + Claude（3 個獨立模型） | 多個 Claude agent，同一底層模型 |
| **盲點策略** | 異質訓練資料——provider 之間的分歧把盲區浮出來 | 同源——多跑幾次，盲區一樣 |
| **審查立場** | 對抗式，攻擊面分工 | 驗證導向（降低誤報率） |
| **免費額度** | claude-prism 不限次數，額度看各家方案（[Gemini 走個人方案的條款說明](#在-google-個人方案上使用-gemini)） | Pro／Max／Ultra 每個帳號 3 次，一次性，**用完不補** |
| **超過免費額度後** | claude-prism 不另收費 | 每次通常 $5–$25，從 usage credits 扣（要先開啟 usage credits） |
| **僅用 API key 的 Claude Code** | 可用 | 被擋（必須 Claude.ai 登入） |
| **Bedrock / Google Cloud Agent Platform（原 Vertex）/ Microsoft Foundry** | 可用（provider-agnostic） | 不支援，在這些環境會改跑本機 review |
| **Zero Data Retention 組織** | 能跑，但 ZDR 只涵蓋 Claude 這一端：送到 Codex 與 Gemini 的程式碼適用它們自己的條款，Google 個人方案還會保留，並可能用於模型開發與人工審閱（[詳見](docs/privacy.zh-TW.md#我們無法控制的部分)） | ZDR、HIPAA 設定、CMEK 組織都不能用 |
| **CI/CD** | `ci-review.sh` 跑在 GitHub Actions | 有 `claude ultrareview` 子指令可以在 CI／script 跑（`claude -p` 拿不到結果） |

兩個工具優化的場景不同。`/code-review ultra` 適合 Pro／Max／Ultra 用戶在 Claude 生態內做 pre-merge 信心確認。`/pi-multi-review` 則是為那個圈子外的一切而生——不用 claude.ai 登入的環境（僅用 API key 的 Claude Code、Bedrock、Google Cloud Agent Platform、Microsoft Foundry），以及任何想要「不共享 Claude 訓練資料的第三方觀點」的人。但它不能直接拿來處理受 ZDR 或法規管制的程式碼：review prompt（含程式碼）會送到 Codex 與 Gemini，適用的是這兩家自己的條款（[詳見](docs/privacy.zh-TW.md#我們無法控制的部分)）。

### 與 `codex-plugin-cc`（OpenAI 官方）的比較

這一段我們直說。OpenAI 自己出了 [`codex-plugin-cc`](https://github.com/openai/codex-plugin-cc)——官方的 Claude Code plugin（截至 2026-12-01 有 35,580★，Apache-2.0），免費把 Codex review 送進 Claude Code。它的 `adversarial-review` 和我們的 `/pi-multi-review --codex-only` 核心指令逐字相同：*"break confidence in the change, not to validate it."* 除此之外，較新的 `codex-cli` 還內建了 `codex review` 這個 subcommand。

**如果你要的第二意見只有 Codex，那就用官方的。** 它是官方出品、資源更多，架構上也更前面——它透過常駐 broker 連 Codex app-server，不是每次呼叫都開一支 CLI，直接繞開了我們花六個版本在處理的那一整類 timeout 問題。

它不會做的事情是：叫 Gemini。

| | claude-prism | `codex-plugin-cc` |
|---|---|---|
| **Provider** | Codex + Gemini + Claude | 僅 Codex |
| **跨 Provider 對照** | 有——這就是這個工具的存在理由 | 不適用（單一 provider） |
| **發現怎麼把關** | 第二方檢查：Claude 對照程式碼檢查 Codex 的發現，並用 Glob/Grep 實查每一條引用是否存在，抓幻覺 | Codex 自報 0–1，無交叉驗證 |
| **架構** | Bash wrapper，每次呼叫開一支 CLI | 常駐 broker over unix socket + JSON-RPC，job file 落盤 |
| **對你的程式碼有寫入權嗎** | 沒有——設計上全 read-only | 有，`/codex:rescue` 委派 Codex 直接改 |
| **背景工作管理** | 無 | 有（`status` / `result` / `cancel`） |
| **安裝** | `npm` / Homebrew / `./install.sh` | `/plugin marketplace add openai/codex-plugin-cc` |
| **CI/CD** | `ci-review.sh` 跑在 GitHub Actions | 綁在 Claude Code session 內 |
| **實作規模** | ~1,000 行／~50 KB Bash（兩支 wrapper） | ~297 KB JavaScript（GitHub languages API，2026-12-01），另有 `tests/` 測試 |
| **成熟度** | 10★，一個維護者 | 35,580★（2026-12-01），OpenAI |

誠實的總結：在 Codex 這一半，官方 plugin 是更好的工具，我們不會假裝不是。它結構上做不到的是第二個 provider——OpenAI 沒有任何理由幫你把 review 送去 Gemini。那個缺口是這個專案唯一的存在理由，而「跨 provider 審查是否真的找得到單一 provider 漏掉的東西」，是我們目前正在驗證的主張，不是我們宣稱的結論。

### 為什麼信任這些發現？

多數 AI review 工具都用類似做法：讓 AI 對自己的發現打 0–100 信心分數，低於門檻就過濾。[Anthropic 官方 code review plugin](https://github.com/anthropics/claude-code/blob/main/plugins/code-review/README.md) 也使用 ≥80 門檻。問題是 LLM 產生的信心分數不穩定——同一份 review 跑兩次可能得到不同分數。

claude-prism 不問 reviewer 有多確定，而是換另一個模型來查。在 `/pi-multi-review` 裡，Claude 會讀每一條發現指到的程式碼，標上 **Confirmed**（失敗情境確實會發生）、**Refuted**（不會：程式碼根本不在，或行為跟它說的不一樣）、**Unconfirmed**（光看程式碼判斷不了，報告會寫要知道什麼才能判斷），或 **Out of scope**（可能是真的，但不是這次 diff 該修的）。標籤仍然是模型的判斷，不是公式算出來的；能讓人檢查的地方在於每個標籤都附理由，而且沒有任何一條被藏起來。引用的檔案和符號用 Glob/Grep 機械式查證，指向不存在程式碼的發現不可能被標成 Confirmed。

只剩 CI review 還在用先前的證據導向 0–100 分（[Confidence Scoring Framework](spec/confidence-scoring-v1.md)），slash command 都不再打分數。

---

## 快速開始

### 前置需求

| 工具 | 必要性 | 安裝方式 |
|------|--------|----------|
| [Claude Code](https://claude.com/claude-code) | 必要 | `npm install -g @anthropic-ai/claude-code` |
| [Antigravity CLI（`agy`）](https://github.com/google-antigravity/antigravity-cli) | Gemini 相關指令需要 | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |
| [Codex CLI](https://github.com/openai/codex) | Codex 相關指令需要 | `npm install -g @openai/codex` |

> **✅ Antigravity CLI 遷移（2026 年 6 月完成）**
>
> Google 在 I/O 2026 [宣布 Gemini CLI 由 Antigravity CLI 取代](https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)——`@google/gemini-cli` 已於 **2026-06-18** 停止服務 Google AI Pro、Ultra 與免費版 Code Assist 用戶。claude-prism 已在期限前完成遷移：`call-gemini.sh` 現在以非互動模式驅動 [`agy`](https://github.com/google-antigravity/antigravity-cli)，認證走 Google AI Pro OAuth。
>
> **不變的部分**：腳本檔名、`[gemini]` log tag、`GEMINI_MODEL` 模型覆蓋全部照舊——既有的 log 與指令不受影響。
>
> **改變的部分**：認證只走 OAuth（先執行一次 `agy` 完成登入；wrapper 不再讀取 `GEMINI_API_KEY`），執行檔路徑覆蓋改用 `AGY_BIN`（`GEMINI_BIN` 僅在指向 `agy` 執行檔時作為過渡別名接受）。如果機器上還裝著 `@google/gemini-cli`，它已不再被使用，可以解除安裝。

### 在 Google 個人方案上使用 Gemini

> **⚠️ 用個人 Google 帳號登入 `agy` 之前，請先看這段**
>
> Gemini 相關指令是以 subprocess 執行官方、未修改的 `agy`（`agy -p`），用你自己的 Google 帳號登入；claude-prism 不讀取、也不轉送你的 OAuth token。Google 現行條款允許這種用法，個人方案（例如 Google AI Pro）也包含在內。下面兩個頁面是 Google 在 2026-11-28 到 2026-12-01 之間改寫的；改寫前的版本寫的是：在個人方案上把 `agy` 包進第三方 coding agent 不在支援範圍內，帳號可能被停權或終止（2026-12-26 查證）：
>
> - [Antigravity FAQ](https://antigravity.google/docs/faq#can-i-use-antigravity-cli-headless-mode-from-another-harness-or-share-accounts)：*"Yes, running the unmodified Antigravity CLI in headless mode (agy -p)—including calling it as a tool or subagent from another harness—is permitted under our Terms of Service. However, repurposing the Antigravity harness as a raw model proxy for an external agent loop or sharing, pooling, or reselling individual entitlements across multiple users is not permitted."*
> - [Antigravity 附加服務條款](https://antigravity.google/terms)第 6 條仍禁止三件事：把 OAuth token 這類 Antigravity 憑證拿到官方 runtime 以外使用；修改或繞過 runtime，或 *"repurposing the Antigravity harness to act as a raw model proxy for an external agent loop or inference backend"*；多人共用、合併或轉售額度。違反的後果是：*"Violations may result in suspension of your Antigravity access with an appeal path for re-enablement. This will have no impact on your broader Google account."*
> - FAQ [點名 Claude Code 的那一條](https://antigravity.google/docs/faq#can-i-use-third-party-software-such-as-hermes-openclaw-opencode-or-claude-code-with-my-antigravity-account)列的是同樣的限制。它另外說明在 *"participating third-party apps"*（參與的第三方 app）裡使用 Gemini 推論的方式，這和 Antigravity 登入是分開的：有 Google AI Ultra 方案就用 Google 帳號登入，沒有的話可以 *"connect directly to Gemini models using a Gemini API key from Google AI Studio or the Gemini Platform API"*。頁面沒有把 claude-prism 列為這類 app，Gemini 相關指令也不走這條路，跑的是 `agy`。
>
> claude-prism 不碰你的憑證，也不修改 `agy`：每次呼叫 Gemini，都是把一個 prompt 交給 `agy -p`，由 agy 自己的 agent 產生回答。條款沒有定義什麼叫「raw model proxy」，某種用法有沒有越線由 Google 判斷；條款寫的後果是暫停 Antigravity 存取，可以申訴恢復。連這點風險都不想承擔，就不要安裝 `agy`：`/pi-ask-codex` 和 `/pi-multi-review --codex-only` 只靠 Codex 就能跑。`ci-review.sh` 是用 `GEMINI_API_KEY` 直接呼叫 Gemini API，不經過 `agy`。

### 安裝

**快速安裝（推薦）**

```bash
npx claud-prism-aireview
```

一行完成下載與安裝——自動將 commands 部署到 `~/.claude/commands/`、scripts 到 `~/.claude/scripts/`。不使用 `postinstall` scripts，由你明確執行此指令。

**npm 全域安裝**

```bash
npm install -g claud-prism-aireview
claud-prism-aireview   # ← 必要步驟：將 commands 和 scripts 部署到 ~/.claude/
```

> **注意：** `npm install -g` 只會將執行檔放入 PATH，不會自動部署指令檔案。你必須手動執行一次 `claud-prism-aireview` 才能完成安裝。這是刻意的設計——我們不使用 `postinstall` scripts 以確保[供應鏈安全](docs/supply-chain-security.zh-TW.md)。

**Homebrew (macOS)**

```bash
brew tap tznthou/claude-prism
brew install claud-prism-aireview
```

**手動安裝**

```bash
git clone https://github.com/tznthou/claude-prism.git
cd claude-prism
./install.sh
```

安裝程式會檢查前置需求、透過 SHA256 checksum 驗證檔案完整性、覆寫前自動備份、然後將 commands 複製到 `~/.claude/commands/`、scripts 到 `~/.claude/scripts/`。

### 驗證安裝

```bash
./tests/smoke-test.sh
```

### 移除

```bash
npx claud-prism-aireview --uninstall
# 或手動：
./uninstall.sh
```

---

## 指令一覽

| 指令 | Provider | 說明 |
|------|----------|------|
| `/pi-ask-codex` | Codex | 直接提問 — 取得 OpenAI 觀點 |
| `/pi-ask-gemini` | Gemini | 直接提問 — 取得 Google 觀點 |
| `/pi-askall` | Codex + Gemini + Claude | 同時詢問所有 provider — 三方觀點 + 綜合分析 |
| `/pi-ui-design` | Gemini | 從設計規格產生 HTML mockup |
| `/pi-research` | Gemini + WebSearch + Claude | 結構化技術研究 — 雙軌搜尋（Gemini + WebSearch 同步） |
| `/pi-multi-review` | Codex + Gemini + Claude | 三方對抗式審查 — 分工攻擊面（智慧路由 + 每條發現逐一查證標註）；`--codex-only` 只送 Codex |
| `/pi-plan` | Codex + Gemini + Claude | 多方觀點實作規劃，適用於架構決策 |
| `/pi-code-review` | Codex + Claude | `/pi-multi-review --codex-only` 的別名 |

> `/pi-ui-review` 已在 v0.17.0 移除：UI/UX 審查直接請 Claude Code 做；想要跨 provider 的第二意見，用 `/pi-multi-review <file>`，它的 Gemini 那一路專審設計、UX 和無障礙。
>
> `/pi-fact-check` 已在 v0.19.0 移除：事實查核直接請 Claude Code 用網路搜尋做。它的 Gemini 那一路只是多一個搜尋引擎，而且在 agy 的 headless 模式下，Gemini 只要想打開網頁，整次就沒有輸出。
>
> `/pi-code-review` 從 v0.19.0 起是 `/pi-multi-review --codex-only` 的別名：帶什麼參數就原樣轉給那個指令。同樣是 Codex 審查、同樣的攻擊面，發現改成跟其他 `/pi-multi-review` 報告一樣逐條查證標註，不再打分數。

所有指令皆內建 **graceful degradation** — 若某個 provider 不可用，Claude 會用剩餘的 provider 繼續執行，而非直接失敗。每次失敗都附帶**結構化錯誤診斷**（TIMEOUT、RATE_LIMIT、AUTH_ERROR、PERMISSION、SANDBOX、NETWORK、EMPTY_OUTPUT、CLI_ERROR 或 CLI_NOT_FOUND）並建議替代指令。

### `/pi-ask-codex` — 詢問 OpenAI

直接向 Codex 提問，取得 OpenAI 的觀點。

```
/pi-ask-codex React Query v5 中處理 optimistic updates 的最佳做法？
```

### `/pi-ask-gemini` — 詢問 Google

直接向 Gemini 提問，利用 Google 的生態廣度。

```
/pi-ask-gemini 比較 Bun vs Deno vs Node.js 作為 2026 年新後端專案的選擇
```

### `/pi-askall` — 詢問所有 Provider

同時向 Codex 和 Gemini 發送相同問題，答案並排讀。適用於**任何議題**——不限於程式碼。每個 provider 獨立回應（無交叉污染），Claude 標出他們一致的地方，以及更有用的——**不一致的地方**：分歧會告訴你答案中哪些部分是真的定論、哪些只是某個模型的猜測。整合結論在後面，但兩家的完整原文會原封不動印在它上面。

```
/pi-askall 新的微服務該用 monorepo 還是 polyrepo？
/pi-askall 協作編輯器的即時同步最佳方案？
```

### `/pi-ui-design` — 從設計規格產生 HTML Mockup

Gemini 讀取設計規格文件，產出可在瀏覽器預覽的自包含 HTML mockup（Tailwind v4 CDN）。確認設計後再讓 Claude Code 實作到專案。

```
/pi-ui-design design-spec.md              # 從設計規格產生 HTML mockup
/pi-ui-design "一個 SaaS dashboard"        # 沒有設計檔 → Gemini 先產規格再產 mockup
```

### `/pi-research` — 技術研究

雙軌搜尋：Gemini（search grounding）和 WebSearch 同步執行，產出結構化技術研究報告，含比較表、推薦方案和來源 URL。任一軌道失敗時另一軌道自動補位。Gemini 只用搜尋結果作答（headless 的 agy 下，它一想打開網頁或檔案，整個回答就沒了）；它的出處是 Google grounding 的轉址連結，查證前會先解成真實網址。若研究主題與當前專案相關，會自動帶入相關 context（依賴、既有模式）。研究結果可選擇存到 `.claude/pi-research/` 供日後參考。

```
/pi-research Next.js App Router 最佳認證方案
/pi-research Monorepo 工具比較：Turborepo vs Nx vs Moon
```

### `/pi-multi-review` — 三方對抗式 Review（分工攻擊面）

旗艦指令。同一份程式碼**同時**送給 Codex 和 Gemini 進行**分工 adversarial review**——Codex 攻擊 security 與 data integrity（auth、data loss、race condition、schema drift 等 7 類），Gemini 攻擊 design、UX 與 maintainability（edge case UX、accessibility、abstraction leak、test coverage 等 7 類）。Claude 整合分析：

1. **共識區** — 雙方都指出的問題（優先修復）
2. **分歧區** — 只有一方發現的問題（Claude 判斷有效性）
3. **規範合規** — 違反 `CLAUDE.md` / `Agents.md` 專案規則的問題
4. **Claude 補充** — 雙方都沒抓到但值得注意的問題

**每一條發現都查證**：Claude 對照程式碼檢查每一家提出的每一條發現，標上一個標籤：**Confirmed**、**Refuted**、**Unconfirmed**（附上要知道什麼才能判斷），或 **Out of scope**（問題可能是真的，但不在這次 diff 的範圍：沒被動到的既有程式碼，或專案的 linter 本來就會抓）。引用的檔案和符號用 Glob/Grep 查證，引用了不存在的東西就判 Refuted。Refuted 和 Out of scope 的發現列在報告最後並附理由，不會被藏起來。分數拿掉之後，`--verbose` 和 `show scores` 也一起拿掉了。

**智慧路由**（v0.7.0）：自動從檔案副檔名和路徑偵測改動的 domain（frontend/backend/fullstack）。合成時，domain 權威的 provider 享有更高權重——前端由 Gemini 主導（UI/UX 專長），後端由 Codex 主導（安全/演算法專長）。除非帶 `--codex-only`，第一輪審查兩方 provider 都會呼叫，權重只影響 Claude 如何處理分歧。

**先到先出報告、修完再複審**：不用等比較慢的那一家。哪家先回來（通常是 Codex）就先出完整報告，另一家標 `pending`，晚到的結果補在報告後面。如果那時你已經開始修了，補充段會註明它審的是舊版，每一條標上「已修」「仍存在」或「沒驗到」。修完再跑一次 `--recheck`：這次只叫 Codex，Codex 和 Claude 會把上一份報告的每一條（包括 Gemini 提的）逐條對照現在的程式碼，標「已修」「仍存在」或「沒驗到」。複審就是最後一輪，剩下的問題只分「現在修」和「記成待辦」，不會再建議審第三輪。

**只送 Codex**：`--codex-only` 不叫 Gemini，改讓 Codex 看完整的攻擊面，而不是只看安全那一半（安全那份清單，再加上空狀態、null、逾時、依賴降級）。發現一樣逐條查證標註。沒裝 `agy`，或不想等 Gemini、一兩分鐘就要結果時用它。`/pi-code-review` 是它的別名。

```
/pi-multi-review                   # review staged changes
/pi-multi-review --pr              # review 整個 PR
/pi-multi-review --codex-only      # 只送 Codex，完整攻擊面
/pi-multi-review --recheck         # 修完之後：只送 Codex，逐條核對上一輪的問題
```

### `/pi-plan` — 多方觀點實作規劃

適用於**有多條可行路徑**的任務——架構決策、技術選型、遷移策略。Claude 會先跟你確認可能改變方向的推斷（外部呼叫動輒數分鐘——理解偏差在前端攔截），再諮詢 Codex 和 Gemini 取得獨立架構分析，綜合成結構化計畫檔。Provider 意見分歧時，以 repo 實證優先於通用建議。

計畫存到 `.claude/pi-plans/`，包含：背景、範圍邊界、多方分析、逐步實作步驟、關鍵檔案、風險和驗證標準。計畫檔跨 session 持久化。

適合複雜決策；簡單的任務拆解請直接用 Claude Code 內建的 plan mode。

```
/pi-plan 從 REST 遷移到 GraphQL — 評估 Apollo vs Relay vs urql
/pi-plan 重構支付模組以支援多個支付商
```

---

## 系統架構

```mermaid
flowchart LR
    User["👤 使用者"] <--> Claude["🟣 Claude Code\n(調度者)"]
    Claude -->|"/pi-ask-codex\n/pi-askall\n/pi-multi-review\n/pi-plan"| Codex["🟢 Codex CLI"]
    Claude -->|"/pi-ask-gemini\n/pi-askall\n/pi-ui-design\n/pi-research\n/pi-multi-review\n/pi-plan"| Gemini["🔵 agy (Antigravity CLI)"]
    CI["⚙️ GitHub Actions"] -->|"ci-review.sh"| GeminiAPI["🔵 Gemini API"]
    CI -->|"ci-review.sh"| OpenAIAPI["🟢 OpenAI API"]
    CI -->|"synthesis"| ClaudeAPI["🟣 Claude API"]
```

### 運作原理

1. 使用者在 Claude Code 輸入 slash command（如 `/pi-multi-review src/auth.ts`）
2. Claude Code 讀取 command 定義（含指示的 Markdown）
3. Claude 讀取相關程式碼，組裝 prompt
4. 若指令需要同時呼叫兩個以上 provider，Claude 透過 **sub-agent fan-out** 分派（詳見下方[實證基礎](#實證基礎)）
5. 各 sub-agent 透過 Bash tool 呼叫 shell script → script 調用外部 CLI
6. 外部 AI 並行處理請求並回傳結果
7. Claude 呈現綜合結果，適時加入自己的觀點

---

## 實證基礎

多數 AI 調度工具都宣稱「我們並行呼叫多個 provider」。我們用跨三層執行 context 的對照實驗驗證了這個宣稱在 Claude Code 裡是否真的成立——結果發現：**除非你為並行而設計，否則它不會自然發生**。

### 問題

當 Claude Code 在同一 message 裡發兩個 Bash tool call（`call-codex.sh` + `call-gemini.sh`），它們真的同時跑嗎？還是某一層其實有 queue？

### 對照實驗（N=36+）

五個實驗組對應三個候選假說（queue / provider contention / capacity）：

| 組 | 設定 | 驗證層級 |
|---|---|---|
| **A** | 主對話、同 message、2 個 Bash（Codex + Gemini） | 主對話層 queue |
| **B** | 主對話 → 2 個 sub-agent，各跑 1 個 CLI | sub-agent 層 queue |
| **B-hold15 / B-sleep / B-swap** | 變量隔離 | 拆掉 CLI / provider / 順序干擾 |
| **F** | 2 個 sub-agent，都跑 Gemini | 排除 provider 異質性 |
| **D** | 純 OS shell `&` fork | Claude Code 之下的 baseline |

### 結果 — 分層行為（MECE）

| 層級 | Queue 序列化 | Silence watchdog | Sleep guard | Auto-background |
|---|---|---|---|---|
| OS shell `&` fork | ❌ | ❌ | ❌ | ❌ |
| Sub-agent Bash | ❌（真並行） | ❓ 未測 | ✅ | 🔥 偶發 |
| **主對話 Bash** | ✅（同 message 內 FIFO） | ❌ | ❌ | ❌ |

- **A 層：N=7，`delta/first_exec` = 1.00 跨兩個 capacity window，每一次都精準吻合。** 最極端的一次：Codex 跑 150 秒，Gemini 的 invoke 時間戳跟 Codex 結束時間戳**精確到秒**地重合。零 variance。
- **B 層：N=13，dispatch delta 中位數 2.8 秒。** B-hold15 證實 Gemini 在 Codex 還在 `sleep 15` 時就正常 dispatch；B-sleep 證實 Codex 側完全沒跑 CLI，Gemini 照樣並行。
- **OS 層：N=6，delta ≈ 0 秒。** Claude Code 之下沒有任何限制。

### 對比圖 — 同樣的工作、不同的佈局

```mermaid
sequenceDiagram
    participant M as 主對話
    participant S1 as Sub-agent 1
    participant S2 as Sub-agent 2

    Note over M: 反模式（structural FIFO）
    M->>M: Bash: call-codex.sh（10s）
    M->>M: Bash: call-gemini.sh（排隊中）
    Note over M: 總計：20s

    Note over M,S2: 正確模式（sub-agent fan-out）
    M->>S1: Agent（codex 側）
    M->>S2: Agent（gemini 側）
    par
      S1->>S1: Bash: call-codex.sh（10s）
    and
      S2->>S2: Bash: call-gemini.sh（10s）
    end
    Note over M,S2: 總計：~13s（10s exec + 2.8s dispatch）
```

### 這為什麼重要

`pi-askall`、`pi-plan`、`pi-multi-review`——凡是會呼叫兩個以上 provider 的指令，都走 **sub-agent fan-out**，不在主對話直接發並行 Bash。這不是架構偏好，是**唯一能在 Claude Code 的 structural FIFO 下拿到真並行的執行層**。

完整摘要、分層資料、產品決策 trace：[docs/research/bash-tool-parallelism.md](docs/research/bash-tool-parallelism.md)（英文）。

---

## 技術棧

| 技術 | 用途 | 備註 |
|------|------|------|
| Bash | CLI 包裝腳本 | 負責 binary 偵測、logging、stdin 管線 |
| Markdown | Slash command 定義 | Claude Code 讀取這些檔案作為指令 |
| Claude Code | 調度者 | 讀取 command，透過 sub-agent fan-out 分派 |
| Codex CLI | OpenAI 存取 | Code review 與 Q&A（模型可設定） |
| agy（Antigravity CLI） | Google 存取 | 研究、UI mockup、Q&A（模型可設定） |
| GitHub Actions | CI/CD 整合 | 自動化 PR review，透過 REST API |

## 專案結構

```
claude-prism/
├── .github/
│   ├── dependabot.yml          # Dependabot 版本更新（github-actions 每週）
│   └── workflows/
│       ├── ai-review.yml       # Label 觸發 CI review
│       ├── release.yml         # npm OIDC 發布 + GitHub Release
│       ├── shellcheck.yml      # ShellCheck 靜態分析
│       ├── smoke-test.yml      # Linux 上跑 smoke test
│       └── traffic-stats.yml   # GitHub traffic 資料收集（每週）
├── docs/                       # 深度文件（見下方延伸閱讀）
├── spec/                       # 獨立規格文件
│   └── confidence-scoring-v1.md  # 證據導向評分（只剩 CI review 在用）
├── commands/                   # Slash command 定義（Markdown）
├── scripts/                    # CLI 包裝腳本與工具（Bash）
│   ├── call-codex.sh           # Codex CLI 包裝（含 soft-timeout）
│   ├── call-gemini.sh          # agy（Antigravity CLI）包裝（含 soft-timeout）
│   ├── detect-domain.sh        # 智慧路由 domain 偵測
│   ├── analyze-log.sh          # 呼叫生命週期診斷
│   ├── ci-review.sh            # CI/CD review 調度器（curl API）
│   └── usage-summary.sh        # API 使用量統計
├── tests/smoke-test.sh
├── checksums.sha256            # SHA256 checksum 完整性驗證
├── install.sh / uninstall.sh
├── README.md / README.zh-TW.md
└── CHANGELOG.md
```

安裝後的位置：

```
~/.claude/
├── commands/                   # ← command 定義複製到此
├── scripts/                    # ← 包裝腳本複製到此
└── logs/
    ├── multi-ai-YYYY-MM.log    # 呼叫紀錄，月度輪替（v0.14.4+）
    └── multi-ai.log            # Symlink → 當月 log 檔
```

---

## 設定

### 環境變數

| 變數 | 預設值 | 說明 |
|------|--------|------|
| `GEMINI_MODEL` | （CLI 預設） | 覆蓋 Gemini 模型——使用 agy display-name 格式（如 `Gemini 4 Neon (Medium)`）；名稱會變，以 `agy models` 為準 |
| `CODEX_MODEL` | （CLI 預設） | 覆蓋 Codex 模型（如 `o3`）；執行 `codex doctor` 查看目前預設 |
| `AGY_BIN` | （自動偵測） | `agy` 執行檔路徑 |
| `GEMINI_BIN` | — | `AGY_BIN` 的過渡別名（已棄用）；僅在指向 `agy` 執行檔時接受，並寫入 WARN log |
| `CODEX_BIN` | （自動偵測） | Codex 執行檔路徑 |
| `MULTI_AI_LOG_DIR` | `~/.claude/logs` | 紀錄檔目錄 |
| `CLAUDE_PRISM_TIMEOUT`（v0.14.0+） | `110` | Soft-timeout 掛鐘時限（整數秒，範圍 1..3600）。無效值自動 fallback 到 110 並寫入 WARN log。超時時 wrapper 會發出 rc=124 + stderr sentinel + `soft_timeout` log event，取代原本被呼叫端（例如 Claude Code Bash tool 的逾時）悄悄 SIGKILL 的黑洞。預設 110 秒用於直接呼叫 wrapper；pi-* 指令會自己設定：`/pi-ask-codex`、`/pi-ask-gemini`、`/pi-ui-design` 設 `300`，`/pi-askall`、`/pi-plan`、`/pi-multi-review`、`/pi-research` 設 `540`，在 Claude Code Bash tool 600 秒上限底下留緩衝。已知會跑比較久的任務可以 per-invocation 調寬：`CLAUDE_PRISM_TIMEOUT=180 ./call-codex.sh "40KB review prompt"` |

預設不指定模型，由各 CLI 使用內建預設值——零設定即可用。如需指定模型：

```bash
# Shell 設定檔（~/.zshrc 或 ~/.bashrc）
export GEMINI_MODEL="Gemini 4 Neon (Medium)"  # 名稱會變，以 `agy models` 為準
export CODEX_MODEL="o3"

# 或單次呼叫時用 -m flag
~/.claude/scripts/call-gemini.sh -m "Gemini 4 Neon (Medium)" "your prompt"
```

### Script 功能

兩個包裝腳本都支援：

| 功能 | 說明 |
|------|------|
| **Streaming 輸出** | CLI 回應透過 `tee` 即時串流到 stdout，不做 buffering |
| **SIGHUP 防禦** | Script 忽略 `SIGHUP`，背景化時不會被終止 |
| **背景化 Fallback** | 每次呼叫的輸出各自寫到 `mktemp` 檔（v0.14.2+，byte-sync）。Sub-agent fan-out skills（`pi-askall` / `pi-plan` / `pi-multi-review`）傳 `$CLAUDE_PRISM_OUT_TMP` 取得 caller-owned 隔離 OUT_TMP（v0.14.3+，解 cross-session race）；direct skills 仍讀 shared `pi-{codex,gemini}-last.out` symlink 做 empty-stdout fallback（legacy best-effort） |
| **Binary 偵測** | 自動搜尋多個路徑找 CLI 執行檔 |
| **Logging** | 每次呼叫記錄到 `~/.claude/logs/multi-ai.log`（含時間戳） |
| **`--dry-run`** | 測試模式，不呼叫 API（不消耗 token） |
| **Stdin 管線** | `echo "code" \| call-gemini.sh "prompt"` 處理長輸入。注意：Gemini prompt（含附加的 stdin）受 agy 命令列傳遞限制，依 bytes 計算上限：Linux 120,000 bytes、macOS 480,000 bytes；Codex 無此限制（stdin pipe） |
| **Model 切換** | `-m model-name` 指定不同模型 |
| **`--no-tools`**（僅 Gemini） | 在 prompt 開頭加一句，要 Gemini 只根據 prompt 回答。agy 在 headless 模式下，需要核准的工具呼叫會被自動拒絕，回答變成空的（`EMPTY_OUTPUT`）。prompt 已經附齊內容時使用，例如附完整 diff 的審查；`/pi-multi-review` 會帶這個旗標 |
| **預設讀不到專案**（僅 Gemini） | Gemini 會收到 prompt，加上 agy 自己帶入的內容（例如你放在 `~/.gemini/GEMINI.md` 的全域規則），不包含專案檔案。wrapper 讓 agy 在空資料夾裡啟動，並在該次呼叫封鎖它的讀寫檔、指令與 MCP 工具；Google 搜尋照常可用。要讓它讀 repo，單次加上 `--read-repo`，此時能不能跑指令、改檔由 agy 自己的模式決定。內建指令都沒有使用這個旗標，也不能和 `--no-tools` 併用。需要支援 `--settings` 的 agy。Codex 不受這個限制，它讀得到 prompt 以外的檔案（[詳見](docs/privacy.zh-TW.md#送出到外部-provider-的內容)） |
| **Soft-timeout**（v0.14.0+） | Provider CLI 呼叫被 `CLAUDE_PRISM_TIMEOUT` 掛鐘限制（預設 110 秒，範圍 1..3600）。超時時結構化退出：rc=124、stderr sentinel、`soft_timeout` log event 讓 `analyze-log.sh` 歸類為 SOFT_TIMEOUT——在呼叫端（例如 Claude Code Bash tool 的逾時）悄悄砍掉之前先觸發。pi-* 指令設 `300` 或 `540`，在 Bash tool 600 秒上限之下 |

### 自訂

**新增 Provider：** 建立 `scripts/call-newprovider.sh` 和 `commands/pi-ask-newprovider.md`（參考現有格式），執行 `./install.sh` 部署。

**修改 Review Prompt：** 編輯 `commands/` 下的 `.md` 檔案，prompt 模板內嵌其中。

---

## 延伸閱讀

所有「安裝與使用」之外的細節都放在 [`docs/`](docs/)：

| 主題 | English | 繁體中文 |
|---|---|---|
| 可觀測性 — 使用量統計、呼叫生命週期診斷、快取 TTL | [docs/observability.md](docs/observability.md) | [docs/observability.zh-TW.md](docs/observability.zh-TW.md) |
| CI/CD 整合 — GitHub Actions workflow、CI 環境變數、安全注意事項 | [docs/ci-cd.md](docs/ci-cd.md) | [docs/ci-cd.zh-TW.md](docs/ci-cd.zh-TW.md) |
| 成本估算 — 各指令 token 範圍、成本控制工具 | [docs/cost.md](docs/cost.md) | [docs/cost.zh-TW.md](docs/cost.zh-TW.md) |
| 供應鏈安全 — 免 `postinstall` 設計、防禦層級、自行驗證 | [docs/supply-chain-security.md](docs/supply-chain-security.md) | [docs/supply-chain-security.zh-TW.md](docs/supply-chain-security.zh-TW.md) |
| 隱私與資料流向 — 送出什麼、留在本地什麼、Provider 條款 | [docs/privacy.md](docs/privacy.md) | [docs/privacy.zh-TW.md](docs/privacy.zh-TW.md) |
| 隨想 — 設計筆記與心得 | [docs/reflections.md](docs/reflections.md) | [docs/reflections.zh-TW.md](docs/reflections.zh-TW.md) |
| 研究 — sub-agent fan-out 設計背後的 Bash tool 分層研究 | [docs/research/bash-tool-parallelism.md](docs/research/bash-tool-parallelism.md) | — |
| [Confidence Scoring Framework](spec/confidence-scoring-v1.md) | spec：slash command 已停用，只剩 CI review 在用 | — |
| [CHANGELOG](CHANGELOG.md) | 版本歷史 | — |

---

## FAQ

**Q: Claude 真的有呼叫外部 CLI 嗎？還是自編自導？**

Logging 預設開啟，檢查 `~/.claude/logs/multi-ai.log` 即可驗證。每次呼叫都有時間戳、模型名稱和 prompt/response 長度。

**Q: 如果我只裝了其中一個 provider 的 CLI？**

沒問題。所有指令都內建 graceful degradation 和**結構化錯誤診斷**——若 provider 不可用，失敗訊息會包含具體原因（TIMEOUT、RATE_LIMIT、AUTH_ERROR、PERMISSION、SANDBOX、NETWORK、EMPTY_OUTPUT、CLI_ERROR 或 CLI_NOT_FOUND）並建議替代指令。`/pi-multi-review` 和 `/pi-askall` 會使用 Claude + 可用的 provider（兩方觀點取代三方）。帶 `--codex-only` 時若 Codex 不可用，Claude 會自己審並註明。`/pi-research` 採用雙軌搜尋（Gemini + WebSearch 同步）；若兩者皆失敗才退至 Claude 訓練資料。

**Q: 如果 provider 回傳格式不符預期？**

Claude 會處理。若 Codex 或 Gemini 沒有按照要求的 severity 標記／verdict 格式回覆，Claude 會用語意比對從原始文字中提取可行動的問題。verdict 欄位在未提供時顯示「—」。格式正確但內容空洞的回覆（例如只有一行 `VERDICT: safe`，沒有 finding，也沒點名檢查過哪些程式碼）會被判為 DEGRADED：該 provider 在這次審查中視同不可用，由 Claude 補審。

**Q: 費用多少？**

參閱 [docs/cost.zh-TW.md](docs/cost.zh-TW.md) 了解各指令的 token 消耗範圍和成本控制工具。

**Q: Gemini provider 一直 timeout 或回應很慢？**

如果是預設模型被限流，從 `agy models` 挑另一個模型設進 `GEMINI_MODEL`（例如 `GEMINI_MODEL="Gemini 4 Neon (Medium)"`；名稱會變，以 `agy models` 印出的為準）。如果症狀是空輸出而不是慢，先看錯誤訊息：wrapper 現在會直接轉述 agy 自己的說明。最常見的原因是 Gemini 想跑指令，被 headless 模式自動拒絕。把 Gemini 需要的內容直接放進問題裡，不要叫它自己去跑（`/pi-multi-review` 已經在 prompt 裡交代了），也別用 `--dangerously-skip-permissions` 硬繞過去。

**Q: 可以搭配其他 Claude Code 設定使用嗎？**

可以。Commands 和 scripts 是獨立的，只依賴 Claude Code 的 `~/.claude/` 目錄慣例。

**Q: 可以用 headless 方式跑嗎？像是 `claude -p`、Agent SDK 或 CI？**

可以，但權限模式要自己指定。headless 模式下沒有人能按核准，如果跑在 `default` 模式，用來啟動 Codex、Gemini wrapper 的 Bash 呼叫就會被拒絕。指令不會因此停下來，graceful degradation 會在少了這些 provider 的情況下照樣跑完，最後拿到的只有 Claude 的結果。Claude Code 2.1.302 起，`claude -p` 和 Agent SDK 的 session 若沒設定權限模式，在第三方 provider（Bedrock、Vertex、Foundry）、關閉 telemetry 或全新安裝的環境下，一律從 `default` 起跑。其中有些情況以前是從 auto 模式起跑，所以原本好好的設定，升級後可能就開始少掉 provider。請加上 `--permission-mode auto`，或在 settings 裡設定 `permissions.defaultMode`。auto 模式下每個呼叫還是要過分類器這一關，所以記得確認 provider 真的有跑：只要有 provider 沒跑成，每個指令都會在輸出裡加註 `⚠️ … unavailable`；用 `--output-format stream-json` 的話，最後的 `result` 事件也會列出 `permission_denials`。

**Q: 隱私政策 / 供應鏈安全細節在哪？**

[docs/privacy.zh-TW.md](docs/privacy.zh-TW.md) 與 [docs/supply-chain-security.zh-TW.md](docs/supply-chain-security.zh-TW.md)。

---

## 貢獻指南

歡迎貢獻！不論是 bug 修復、新 provider 整合、prompt 改善，還是文件修正——請參閱我們的[貢獻指南](CONTRIBUTING.md)開始。

本專案遵循 [Contributor Covenant 行為準則](CODE_OF_CONDUCT.md)，參與即代表你同意遵守。

**快速連結：**

- [開發環境設定](CONTRIBUTING.md#getting-started)
- [程式碼標準](CONTRIBUTING.md#code-standards)（Bash 3.2+、ShellCheck、conventional commits）
- [提交 PR](CONTRIBUTING.md#submitting-changes)
- [回報問題](CONTRIBUTING.md#reporting-issues)

---

## 致謝

`/pi-fact-check`（已在 v0.19.0 移除）一開始有參考 [newtype-os](https://github.com/newtype-01/newtype-os) 的 `super-fact-checker` 方法論（作者是我很喜歡的 YouTuber）。後來覺得直接搬別人的框架不太對，就整個砍掉重寫了，加入跨 provider 驗證、對抗性證據這些我們自己的東西。但起點的功勞還是值得大書特書的。

---

## 授權

本專案採用 [MIT](LICENSE) 授權。

---

## 作者

**tznthou** — [tznthou.com](https://tznthou.com) · [service@tznthou.com](mailto:service@tznthou.com)
