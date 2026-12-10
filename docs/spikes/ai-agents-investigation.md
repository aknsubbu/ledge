# Investigation: one AI tab for all coding agents (2026-12-10)

Goal, in the owner's words: turn the AI tab into a control tab for Antigravity (`agy`), Grok, Codex, Claude Code and
Copilot; generalise the Claude hook across them; read usage by polling their CLIs.

**No design is approved yet and no product code has been written.** This branch holds findings only.

## Short answer

- All five have lifecycle hooks, and all five can block a tool call from a hook.
- **Codex is nearly free**: its approval hook takes the byte-identical reply `ledge-hook` already prints for Claude.
- Usage is confirmed readable for Claude (in use today), Codex and Copilot (both read live on this Mac).

## Per tool

| | Claude Code | Codex 0.174.0 | Copilot CLI 1.0.124 | Grok 2.0.7 | Antigravity 1.5.21 |
|---|---|---|---|---|---|
| Hook file | `~/.claude/settings.json` | `~/.codex/hooks.json` | `~/.copilot/hooks/*.json` | `~/.grok/hooks/*.json` | `hooks.json` (workspace `.agents/`; global path to confirm) |
| Also reads Claude's | – | no mention found | repo `.claude/settings.json` | **`~/.claude/settings.json`** and repo | no mention found |
| Approval event | `PermissionRequest` | `PermissionRequest` | `PermissionRequest` exists; `preToolUse` can deny or ask | `PreToolUse` only | `PreToolUse` only |
| Fires when | agent would prompt you | agent would prompt you | `preToolUse`: every call | every call | every call |
| Payload names | `session_id`, `tool_name` | same as Claude | Claude names if the hook uses Claude event names | Claude-style | camelCase (`hookEventName`) |
| Usage | `claude -p "/usage"` | app-server RPC ✅ live | server RPC ✅ live | `grok usage --json` (not run) | `/usage` panel; one-shot not confirmed |

### Reply formats

- Claude and Codex: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`
  (`deny` takes a `message`). Codex's schema is strict: `updatedInput`, `updatedPermissions` and `interrupt: true`
  make the hook fail closed.
- Grok: `PreToolUse` → `hookSpecificOutput.permissionDecision` = `allow` | `deny` | `ask`.
- Codex `PreToolUse` (not needed if we use `PermissionRequest`): `ask` is unsupported.
- Copilot `preToolUse`: `{"permissionDecision":"deny","permissionDecisionReason":"…"}` or `"ask"`.
  The `PermissionRequest` reply format is **not** in its help; confirm before building.
- Antigravity `PreToolUse`: `{"decision":"allow"|"deny"|"ask"|"force_ask"}`.

### Usage

**Codex** (verified live): run `codex app-server`, newline-delimited JSON-RPC:
`initialize` → `initialized` → `account/rateLimits/read`.
`rateLimits.primary` and `.secondary` each give `usedPercent`, `windowDurationMins` (300 and 10080) and `resetsAt`
(epoch seconds). This maps straight onto `UsageWindow`.

**Copilot** (verified live): run `copilot --headless --stdio --no-auto-update`, JSON-RPC with `Content-Length`
framing, method `account.getQuota`. `quotaSnapshots.premium_interactions` gives `usedRequests`,
`entitlementRequests`, `remainingPercentage`, `resetDate`. Monthly, not 5-hour/weekly.

**Grok**: `grok usage --json`. Its help says it needs Grok's background service, so it was not run.

**Antigravity**: only the interactive `/usage` panel is confirmed. Print mode expands slash commands
(`--disable-slash-commands` exists), so `agy -p /usage` may work. Not tried: if it does not, it sends a real prompt.

## Things that will bite

1. **Possible cross-talk today.** Grok runs hooks from `~/.claude/settings.json` by default (after folder trust). If
   Ledge's Claude hook is installed, Grok sessions may already reach Ledge and show as Claude sessions. Copilot does
   the same for a repository's `.claude/settings.json`. Not confirmed live. `ledge-hook` needs to identify its caller
   (`LedgeShimCore/ProcessTree.swift` already walks parent processes).
2. **Approvals for Grok and Antigravity are noisy.** Their blocking hook runs before *every* tool, including file
   reads. Ledge needs a rule for which calls to hold; the rest must be answered at once.
3. **Copilot fails closed.** A `preToolUse` hook that errors *denies* the call (a timeout lets it run). The shim must
   keep exiting 0 quickly when Ledge is not running. It does today (`testNoSocketExitsZeroEmptyUnder250ms`).
   Grok fails open unless the hook sets `failClosed`.
4. **Trust prompts.** Codex ignores a new user hook until the user trusts it (it stores a hash). Grok needs folder trust.
5. **Contract change.** Sessions need an agent field and usage needs to be per agent. `contract-v1` is frozen, so
   add optional fields, as the weather forecast did.

## Proposed shape (not approved)

One shared core (session registry, approval broker, UI) and one small adapter per agent that knows four things: where
to install the hook, how to read its events, how to word a reply, and how to read usage. Install the hook with an
argument that names the agent (`ledge-hook --agent codex`).

Suggested order: **Codex → Copilot → Grok → Antigravity.** Codex proves the adapter split with the least new code.

## Questions for the owner

1. With several agents running, what do you most want this screen to do for you?
2. For Grok and Antigravity: hold only shell commands for approval, hold everything, or just watch?
3. Should usage for all five be visible at once, or only for the agent you have selected?

## How this was checked

Help text and the documentation built into each program; Codex docs via Context7; two read-only usage requests
against the real accounts (Codex, Copilot). No hook was installed, no prompt was sent, no agent config was edited.
`--help` runs used a throwaway `HOME`.
