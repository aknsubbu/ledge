# One AI tab for every coding agent: task plan

> **Superseded. Do not build from this, and do not paste its brief into another agent.** See the
> [new design](../specs/2026-12-10-multi-agent-usage-approvals-design.md). A new plan follows its approval.

Turn the Claude tab into one place to see and control Claude Code, Codex, Copilot, Grok and Antigravity.
Protocol facts (hook files, event names, reply formats, usage requests) are in
[`docs/spikes/ai-agents-investigation.md`](../../spikes/ai-agents-investigation.md). Read it first.

**Status: waiting for the owner's approval. No product code yet.**

## Defaults (change any of these before Task 0 starts)

1. The tab shows every agent's sessions together, "needs you" first, with approvals answered in one place.
2. Grok and Antigravity call their hook before *every* tool. Ledge holds only shell commands and file writes, and
   answers everything else at once with no decision.
3. Typing prompts into a session and interrupting it stay Claude-only for now.
4. Usage is shown for Claude, Codex and Copilot. Grok and Antigravity show nothing until reading theirs is proven safe.

## Order

| Step | Who | What | Starts after |
|---|---|---|---|
| **T0** | Claude | Shared data shapes | approval |
| **Lane A** (A1–A4) | Claude | Agents talk to Ledge: hook, events, approvals, connect/disconnect | T0 |
| **Lane B** (B1–B5) | Other agent | Usage readers and everything on screen | T0 |
| **M** | Claude | Merge both, test together | A and B |

A and B never edit the same file.

## Rules for everyone

- Integration branch: `feat/ai-agents`. Work in your own worktree and branch, cut from it **after T0**:
  - Lane A: `git worktree add ../ledge-ai-hooks -b ai/hooks feat/ai-agents`
  - Lane B: `git worktree add ../ledge-ai-usage-ui -b ai/usage-ui feat/ai-agents`
- Edit only the paths your lane owns. If you need a change elsewhere, stop and say so.
- **Frozen after T0:** `contracts/`, `Sources/LedgeProto/`, `ui/src/contract/`, `Package.swift`,
  `Sources/LedgeApp/Composition.swift`, `Sources/LedgeServer/Routes.swift`, `ui/src/screens/index.ts`,
  `ui/src/widgets/registry.ts`, `docs/HANDOFF.md`.
- Never read or write the real `~/.claude`, `~/.codex`, `~/.copilot`, `~/.grok`, `~/.gemini`, `~/.ledge` or
  `~/Library/Application Support/Ledge`. Tests use temporary folders. **Never install a hook.**
- Never send a prompt to any agent (it spends quota). Run `--help` with a throwaway `HOME`. Tests that touch a real
  account stay off unless `LEDGE_LIVE_TESTS=1`.
- Write the failing test first. Commit after each task. Do not push.
- Done means all four pass:
  `swift test --no-parallel` · `npm --prefix ui test` (run `npm --prefix ui ci` once) ·
  `npm --prefix ui run build` · `node scripts/contract-check.mjs`

## T0: shared data shapes (Claude)

Every field is optional, so a missing value means "Claude" and today's data stays valid.

| Where | Addition |
|---|---|
| new type `AgentKind` | `claude` \| `codex` \| `copilot` \| `grok` \| `antigravity` |
| `Session.agent` | `AgentKind?` (missing = `claude`) |
| `HookIngest.agent` | `AgentKind?` (missing = `claude`) |
| `UsageSlice.agents` | `AgentUsage[]?`, never contains `claude` (Claude stays in `fiveHour` / `sevenDay`) |
| `AgentUsage` | `{ agent: AgentKind, windows: AgentUsageWindow[], asOf: unix seconds }` |
| `AgentUsageWindow` | `{ label: string, usedPct: 0–100, resetsAt: unix seconds, used?: int, limit?: int }` |
| `claude.install.preview` / `.apply` / `.uninstall` requests | `agent?: AgentKind` |

Also: `AgentKind` in Swift as `public enum AgentKind: String, Codable, Sendable, CaseIterable`; fixtures
`contracts/fixtures/slices/claude/agents.json` (one session per agent, one pending Codex approval) and
`contracts/fixtures/slices/usage/agents.json` (Claude, Codex with two windows, Copilot with one); mock scenario
`ui/src/mock/scenarios/agents.json`; regenerated TypeScript types.

See it: `node scripts/mock-server.mjs --scenario=agents`.

## Lane A: agents talk to Ledge (Claude)

Owns `Sources/LedgeShimCore/`, `Sources/ledge-hook/`, `Tests/LedgeShimCoreTests/`, and everything in
`Sources/LedgeClaude/` and `Tests/LedgeClaudeTests/` **except** the Lane B files listed below.

- **A1. The hook knows who called it.** `ledge-hook <Event> [--agent <kind>]`; the kind goes into `HookIngest.agent`.
  With no flag, if the nearest agent among parent processes is Grok (it runs Claude's hooks too), exit quietly.
  *Tests:* the envelope carries the agent; for every agent the hook exits 0 with no output when Ledge is not running
  (Copilot blocks the tool call if its hook errors).
- **A2. Ledge understands each agent's events.** Translate each one's event and field names into the existing
  internal event; set `Session.agent`; `canInject` is false for non-Claude sessions; approval summaries show the
  full command for each agent's shell and write tools.
  *Tests:* one recorded payload per agent becomes the right session and status.
- **A3. Approvals.** Codex uses Claude's reply unchanged. Copilot: first confirm the `PermissionRequest` reply
  format, fall back to `preToolUse`. Grok and Antigravity: hold shell and write tools only (default 2).
  A timeout or error never produces "allow".
  *Tests:* exact reply bytes per agent for allow, deny and no decision.
- **A4. Connect and disconnect.** The existing preview → confirm → apply flow with backup, per agent:
  `~/.codex/hooks.json`, `~/.copilot/hooks/ledge.json`, `~/.grok/hooks/ledge.json`, Antigravity's global
  `hooks.json` (confirm its path first).
  *Tests:* in a temporary home, apply then uninstall leaves the user's own entries byte-for-byte.

## Lane B: usage and the screen (other agent)

Owns `ui/` (except `ui/src/contract/` and the other frozen files), plus
`Sources/LedgeClaude/AgentUsage/` (new), `Sources/LedgeClaude/UsageService.swift`,
`Sources/LedgeClaude/UsagePoller.swift`, `Sources/LedgeClaude/StatuslineStore.swift`,
`Tests/LedgeClaudeTests/{UsageServiceTests,UsagePollerTests,StatuslineStoreTests}.swift`, and new test files
named `*UsageTests.swift`.

Put this protocol in `Sources/LedgeClaude/AgentUsage/AgentUsageReading.swift`:

```swift
protocol AgentUsageReading: Sendable {
    var agent: AgentKind { get }
    func read() async throws -> AgentUsage
}
```

- **B1. Codex usage** (`CodexUsage.swift`). Start `codex app-server`; newline-delimited JSON-RPC:
  `{"method":"initialize","id":1,"params":{"clientInfo":{"name":"ledge","version":"1"}}}`, then
  `{"method":"initialized"}`, then `{"method":"account/rateLimits/read","id":2}`. From `result.rateLimits.primary`
  and `.secondary`: `usedPercent`, `resetsAt` (unix seconds), `windowDurationMins` (300 → label `5-hour`,
  10080 → `Weekly`). Always stop the process, with a 25 s limit.
  *Tests:* against a fake process: good reply; a missing window is left out, never shown as 0%; error reply; timeout.
- **B2. Copilot usage** (`CopilotUsage.swift`). Start `copilot --headless --stdio --no-auto-update`; JSON-RPC with
  `Content-Length` framing; `{"jsonrpc":"2.0","id":1,"method":"account.getQuota","params":{}}`. Use
  `result.quotaSnapshots.premium_interactions`: label `Monthly`, `usedPct = 100 - remainingPercentage`,
  `used = usedRequests`, `limit = entitlementRequests`, `resetsAt` from the ISO-8601 `resetDate`.
  *Tests:* as B1, plus a reply split across several reads.
- **B3. Publish it** into `usage.agents` from `UsageService`, every 300 s; keep the last good value with its `asOf`.
  Find programs via `LEDGE_CODEX_BIN` / `LEDGE_COPILOT_BIN`, then `~/.local/bin`, `/opt/homebrew/bin`,
  `/usr/local/bin`; not installed means the agent is simply absent. `LEDGE_USAGE_POLL=0` turns it off, and
  `UsageService(poller: .off)` or `.custom` must start no real program.
- **B4. The AI screen.** Nav label becomes "AI" (the screen id stays `claude`). Each session card and the approval
  popup name the agent; no prompt or interrupt controls on non-Claude cards; usage shows one row per agent; empty
  state "No active AI sessions"; the Home widget counts all agents.
- **B5. Settings.** The "Claude Code" card becomes "AI tools": Connect and Disconnect for each agent, calling
  `claude.install.*` with `agent`, showing the change preview before applying, as it does today.

## M: merge (Claude)

Merge `ai/hooks` and `ai/usage-ui` into `feat/ai-agents`, run the four checks, try the whole screen against the
`agents` mock scenario, update `docs/HANDOFF.md`. Merging into `main` and pushing wait for the owner.

**Owner only, afterwards:** press Connect for each agent in Settings, approve Codex's "trust this hook" prompt, and
check one real approval per agent.

## Brief to paste into the other agent

> You are building "Lane B" of a feature in the Ledge repository (a macOS app: Swift, plus a React UI in `ui/`).
> Read `docs/superpowers/plans/2026-12-10-multi-agent-tab.md` on branch `feat/ai-agents`, then
> `docs/spikes/ai-agents-investigation.md`. Follow "Rules for everyone" exactly. Create your worktree with
> `git worktree add ../ledge-ai-usage-ui -b ai/usage-ui feat/ai-agents` and do tasks B1 to B5 in order, committing
> after each. Do not edit anything outside Lane B's paths. Do not push. When all four checks pass, report what you
> built and anything you could not verify.
