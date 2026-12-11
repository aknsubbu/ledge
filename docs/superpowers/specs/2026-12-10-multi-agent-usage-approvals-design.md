# Usage and approvals for every coding agent

Status: **waiting for the owner's approval.** No product code yet.
Protocol facts (file formats, payloads, usage requests, what is untested) are in
[the investigation](../../spikes/ai-agents-investigation.md). Read it alongside this.

## Why

> "I just want to be able to see the usage for all of them and be able to approve requests as they come in."

"All of them" is Claude Code, Codex, Copilot, Antigravity (`agy`) and Grok.

## What you get

The Claude tab becomes the **AI** tab. A request from any agent pops up the way Claude's do today, naming the agent.

```
 AI
 ┌─ Waiting for you ──────────────────────────────┐
 │  Codex · ledge                            0:42 │
 │  npm test                     [ Deny ] [ Allow ]│
 └────────────────────────────────────────────────┘
  Usage
   Claude        5-hour  41%     Weekly  23%
   Codex         5-hour  12%     Weekly   8%
   Antigravity   5-hour   0%     Weekly   0%
   Copilot       Monthly 30%
   Grok          Plan    51%

  Claude sessions   (as today)
```

## Goals

1. Usage for all five, visible at once.
2. Allow or Deny a request from any of the five, from the tablet.

## Not doing

- Session cards or status for the four new agents. Claude's stay as they are.
- Typing prompts into, or interrupting, the new agents.
- Agents handing work to each other.
- Anything for Grok sessions that were *not* started with `--always-approve`. Grok behaves as if Ledge weren't there.

## This has failed if

- A request Ledge was supposed to hold runs without an Allow tap.
- Closing Ledge changes how Claude, Codex or Copilot behave. (Antigravity can't avoid it; see Costs.)
- Connecting an agent damages the user's existing config.
- The tablet fills with requests to read files.

## Costs

- **More waiting.** Copilot, Antigravity and Grok call the hook before their own rules, so a command they would run
  unprompted today (`git status` included) now pauses until you tap or the hold runs out.
- **Antigravity with Ledge closed.** It has no "no opinion" reply, so once connected, a shell command or file write
  asks in the terminal unless you've already chosen "Always Allow" for it. Disconnect removes this.
- **Grok with Ledge closed.** Everything but reads is denied.

**Proposed, needs the owner's yes:** for those three agents, hold only while a Ledge screen is connected (Ledge
already counts them). With none connected, answer at once with the no-tap reply, so nothing waits 50 s for a tap that
can't come.

## Approaches

**Wiring the hooks**

| | Trade-off |
|---|---|
| **One hook program for all five, told which agent called it (chosen)** | One place for the connection, timeout and safety logic. Each agent adds only its own wording. |
| A separate script per agent | Quicker for the first one; then five copies of the safety logic. |
| Rely on agents that already read Claude's config | Only Grok and (per repository) Copilot do, and it can't approve anything. |

**Grok**, which ignores a hook's "allow" unless it is in always-approve mode:

| | Trade-off |
|---|---|
| **A. Ledge is the gate for `grok --always-approve` sessions (owner chose this)** | Real approval from the tablet. Grok's own prompts and safety review are off, so if Ledge's hook fails to load, nothing asks. |
| B. Notify only | Grok's protections stay on; you answer in the terminal. |

## Design

### How a request travels

1. The agent runs its hook: `ledge-hook <Event> --agent <name>`.
2. `ledge-hook` forwards the request to Ledge and waits.
3. Ledge turns it into an approval (agent, command or file, folder) and shows it.
4. The tap goes back to `ledge-hook`, which prints it in that agent's format.

Ledge reads each agent's request. `ledge-hook` words the reply, because it must still answer when Ledge is closed.
Claude's existing hook (no `--agent`) keeps working unchanged.

### Per agent

| Agent | Config | Hook | Holds | No tap (timed out, Ledge closed, any error) |
|---|---|---|---|---|
| Claude | `~/.claude/settings.json` | `PermissionRequest` | what it asks about | prints nothing → terminal asks |
| Codex | `~/.codex/hooks.json` | `PermissionRequest` | what it asks about | prints nothing → terminal asks |
| Copilot | `~/.copilot/hooks/ledge.json` | `permissionRequest` | shell, file writes | prints nothing → terminal asks |
| Antigravity | `~/.gemini/config/hooks.json` | `PreToolUse` | shell, file writes | prints `ask` → terminal asks |
| Grok | `~/.grok/hooks/ledge.json` | `PreToolUse` | everything but reads | prints `deny` |

**The one rule:** only an Allow tap produces "allow". The single exception is Grok's read list, below.

Copilot and Antigravity hold through a `matcher` in their config; everything else follows their own rules.

The hold time is the existing approval timeout (50 s by default), and the existing "deny on timeout" setting applies to
every agent. Each installed hook's timeout, and `ledge-hook`'s own wait, are longer than the hold.

### Grok

- The hook matches **every** tool. A short list of read-only tools (nothing that can change anything or send data
  anywhere) is allowed at once, even with Ledge closed.
  Everything else is held, including web fetches, MCP tools and tools Ledge has never heard of. (This closes most of
  the "unlisted tool runs unchecked" gap, at the price of more taps.)
- Only sessions whose request says `permissionMode: bypassPermissions` are gated. Others get `defer` at once. If the
  mode can't be read, treat it as gated.
- Every way `ledge-hook` can exit prints a decision, including bad input and signals: to Grok, silence means yes.
  The config sets `failClosed: true` to cover crashes and timeouts.
- Grok also runs Claude's hooks. When `ledge-hook` has no `--agent` and `GROK_HOOK_EVENT` is set, it exits quietly,
  so Grok never shows up as Claude.

### Several requests at once

Today a new request from a session replaces the older one. For the four new agents, each request stays until it is
answered or times out; otherwise two parallel Grok calls would deny the first.

### Usage

| Agent | Read with | Shows |
|---|---|---|
| Claude | as today | 5-hour, weekly |
| Codex | `codex app-server` | 5-hour, weekly |
| Antigravity | `agy -p /usage --output-format json` | 5-hour, weekly |
| Copilot | `copilot --headless --stdio` | monthly |
| Grok | `grok usage --json` | one plan limit |

All shown as percent *used*. Read every 5 minutes. A failed read keeps the last value and shows its age. An agent that isn't installed has no row.
Reading usage must never send a prompt: **check `agy` is 1.1.11 or later first**, because older versions treat
`/usage` as a prompt.

### Connecting

The Settings card "Claude Code" becomes "AI tools", with Connect and Disconnect per agent, using today's flow:
preview the change, confirm, back up, apply. Only Ledge's own entry is added or removed.

Grok's row says plainly: tablet approval needs `grok --always-approve`, and in that mode Ledge is the only thing
asking. Codex asks you to trust the new hook once.

### Shared data

`contract-v1` is frozen, so every addition is optional and a missing value means Claude: the agent's name on an
approval and on an incoming hook, per-agent usage, and an agent choice on connect/disconnect.

## Before building

`audit-10dec-fixes` is not merged and changes the hook installer and the Claude screen, which this work also changes.
**Owner's call:** merge it first (recommended), or build without it and resolve the conflicts later.

## Order, and proving it

1. Usage and the screen (no hooks, nothing risky).
2. Approvals, one agent at a time: Codex, Copilot, Antigravity, Grok.

Tests never touch real agent config and never send a prompt. None of the new hooks has run for real, so each needs
one live check by the owner: Allow runs it, Deny stops it, and with Ledge closed it behaves as the table says.
**If Grok's Allow still shows a terminal prompt or fails to run the call, Grok drops to option B.**

## Left to the builder

Each agent's tool names and payload fields (including Grok's read list), the screen's exact layout, how adapters are
organised in code, and whether the new agents get hidden session records internally.
