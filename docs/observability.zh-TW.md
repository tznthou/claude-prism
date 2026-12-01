# 可觀測性

claude-prism 在本地留下的紀錄與診斷——使用量、呼叫生命週期、以及 Claude Code 快取 TTL 行為的注意事項。

[English](observability.md) · [← 返回 README](../README.zh-TW.md)

---

## 使用量統計

追蹤 API 呼叫量和估算 token 消耗：

```bash
~/.claude/scripts/usage-summary.sh            # 今天
~/.claude/scripts/usage-summary.sh --week      # 過去 7 天
~/.claude/scripts/usage-summary.sh --all       # 全部
~/.claude/scripts/usage-summary.sh --date 2026-02-24  # 指定日期
```

輸出包含各 provider 呼叫次數、成功/失敗/dry-run 分佈、粗估 token 量（~4 字元/token）。

## Review 趨勢分析（v0.19.0 移除）

`review-insights.sh` 和它讀的 `review-insights.jsonl` 紀錄已在 v0.19.0 移除：最後一個寫入紀錄的 `/pi-code-review` 已併成 `/pi-multi-review --codex-only`，現在沒有任何指令會寫入。既有的 `~/.claude/logs/review-insights.jsonl` 不會被動到，不需要的話可以自己刪掉。

## 呼叫生命週期診斷

遇到狀況時——`/pi-*` 指令卡住、回傳空輸出、或 log 檔意外是 0 bytes——`analyze-log.sh` 會把 `multi-ai.log` 的事件依 pid 分組，告訴你每次呼叫是怎麼結束的：

```bash
~/.claude/scripts/analyze-log.sh              # 分析預設 log 檔
~/.claude/scripts/analyze-log.sh /path/to/log  # 指定 log 檔
```

預設 log 檔是 `MULTI_AI_LOG_DIR` 底下的 `multi-ai.log`；沒設這個變數時改讀 `~/.claude/logs/multi-ai.log`，跟 wrapper 寫入的是同一個檔。

每次呼叫會被歸類為五種結局之一：

- **SUCCESS** — 正常完成
- **ERROR** — CLI 回非零 exit code（會標示錯誤分類：`TIMEOUT`、`RATE_LIMIT`、`AUTH_ERROR`、`PERMISSION`、`SANDBOX`、`NETWORK`、`CLI_ERROR`、`CLI_NOT_FOUND`）
- **SIGNAL** — 執行中收到 `HUP` / `INT` / `TERM`（會附上當下卡在哪個執行階段）
- **SOFT_TIMEOUT**（v0.14.0+）— wrapper 的 `CLAUDE_PRISM_TIMEOUT` 掛鐘時限觸發；CLI 是被我們主動殺掉並留下結構化訊號，和下面 SILENT 的被動死亡可以明確區分
- **SILENT** — 有啟動但沒有任何完成事件——這是 `SIGKILL` 的特徵，通常發生在 Claude Code 的 Bash tool 把某次呼叫 auto-background 後直接把 child process 殺掉

SILENT death 是最有用的診斷訊號：看到就表示你的指令被提前終止。v0.12.3+ 的 `pi-*` commands 都在 preamble 指示 Claude 用前台同步方式呼叫 script，從源頭繞過這個 regression。完整背景見 [CHANGELOG.md](../CHANGELOG.md)，現行設計背後的分層實驗見 [Bash Tool Parallelism Research](research/bash-tool-parallelism.md)。

## 快取 TTL 行為

Claude Code 的 prompt cache TTL 不是每個人都一樣。依 [Claude Code 官方 prompt caching 文件](https://code.claude.com/docs/en/prompt-caching.md)（2026-12-01 查證）：用 Claude 訂閱方案時，在方案內含用量之內，主對話用 1 小時 TTL；改用 usage credits（超量計費）之後，主對話降為 5 分鐘。subagent 預設 5 分鐘，訂閱方案也一樣，除非自己另外設定。用 API key 或雲端供應商時，預設是 5 分鐘。文件原文：「Claude Code requests the one-hour TTL only on a Claude subscription within your plan's included usage.」

對 claude-prism 來說：`/pi-*` 指令等待的時間一旦超過「當下這個請求的 TTL」（Codex、Gemini 跑大型任務時偶爾會跑很久），下一輪就吃不到 cache read 的 10 倍折扣，等於原價重算一次。fan-out 指令（`/pi-askall`、`/pi-multi-review`、`/pi-plan`）的 provider 呼叫跑在 subagent 裡，而 subagent 預設是 5 分鐘。Claude Code v2.1.242 以上可以把 TTL 設成 `5m` 或 `1h`：主對話用 `promptCacheTtl` 或 `CLAUDE_CODE_PROMPT_CACHE_TTL`，subagent 等其他請求用 `subagentPromptCacheTtl` 或 `CLAUDE_CODE_SUBAGENT_PROMPT_CACHE_TTL`。

這是 Claude Code 自己的快取行為，不是 claude-prism 的 bug。[GitHub issue #46829](https://github.com/anthropics/claude-code/issues/46829) 是社群回報 2026 年 3 月初 TTL 從 1 小時退回 5 分鐘；維護者回覆這是 3 月 6 日做的刻意變更，並說「there is no single global default, by design.」這個 issue 已用 not planned 關閉。

實測至今，這個 overhead 對 claude-prism 使用者沒造成明顯成本飆升。如果你遇到 token 消耗異常，歡迎開 issue 告訴我們。

*2026-12-01 更正：這段原本寫所有訂閱者都是 5 分鐘 TTL，變更日期寫成 3 月 8 日，已依官方文件改正。*
