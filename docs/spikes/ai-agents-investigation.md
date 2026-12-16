# Investigation: one AI tab for all coding agents (2026-12-10)

Goal, in the owner's words: turn the AI tab into a control tab for Antigravity (`agy`), Grok, Codex, Claude Code and
Copilot; generalise the Claude hook across them; read usage by polling their CLIs.

**Owner, later the same day:** "I just want to be able to see the usage for all of them and be able to approve
requests as they come in."

**No design is approved yet and no product code has been written.** This branch holds findings only.

## Short answer

- **Usage can be read for all five** (Claude in use today; the other four read live on this Mac).
- **Requests can be approved for all five**, with a catch for Grok: its hook's "allow" only counts when Grok runs in
  always-approve mode.
- **Codex is nearly free**: its approval hook takes the byte-identical reply `ledge-hook` already prints for Claude.

## Hook strategy

One program, `ledge-hook`, added to each agent's own config with a flag naming the agent. It passes the request to
Ledge, waits for the tap, and prints the answer in that agent's format. Each agent needs only its approval hook.
Usage needs no hooks.

| Agent | Config Ledge adds to | Hook | On Allow it prints | Ledge closed or no answer |
|---|---|---|---|---|
| Claude Code (done) | `~/.claude/settings.json` | `PermissionRequest` | Claude format | prints nothing, terminal asks |
| Codex | `~/.codex/hooks.json` | `PermissionRequest` | Claude format | prints nothing, terminal asks |
| Copilot | `~/.copilot/hooks/ledge.json` | `permissionRequest` | `{"behavior":"allow"}` | prints nothing, terminal asks |
| Antigravity | `~/.gemini/config/hooks.json` | `PreToolUse` | `{"decision":"allow"}` | `{"decision":"ask"}`, terminal asks |
| Grok | `~/.grok/hooks/ledge.json` | `PreToolUse` | `{"decision":"allow"}` | `{"decision":"deny"}` in always-approve mode, otherwise `defer` |

- **Install:** the existing preview, confirm, back up, apply flow, one Connect button per agent.
- **Timeouts:** every hook entry needs one longer than Ledge's hold (as Claude's has today: hold + 20 s). Defaults
  are 30 s for Copilot and Antigravity and only 5 s for Grok.
- **What gets held:** Claude and Codex only call when they would have asked. Copilot, Antigravity and Grok call
  before their own rules, so their entries use a `matcher` limited to shell commands and file writes.
- **Order:** Codex, Copilot, Antigravity, Grok. Usage can be built alongside.

### Grok

`allow` from a hook only declines to deny; Grok's rules and prompt still run. In always-approve mode there is no
prompt, but hooks still run, so Ledge's answer becomes the only gate. The payload's `permissionMode` says which mode
a session is in.

- **(a) Ledge approves, for sessions started with `grok --always-approve` (recommended).** The only option that
  approves from the tablet. Costs:
  - Grok's own safety review is off too. Anything the matcher misses (MCP tools, web fetch, an unlisted write tool)
    runs with no check at all, and if Grok ever fails to load the hook, nothing asks.
  - With Ledge closed, every held command and write is denied.
  - The shim has to print that deny itself. `failClosed: true` covers crashes and timeouts, but Grok counts an empty
    reply with exit 0 as a successful run, which lets the call through.
- **(b) Notify only.** `Notification` with `permission_prompt` shows "needs you"; you answer in the terminal.

## What each hook can do

| | Allow counts | Deny counts | Hook fires |
|---|---|---|---|
| Claude Code | yes | yes | only when you would be asked |
| Codex | yes | yes | only when you would be asked |
| Copilot | yes | yes | before every permission check except reads, including ones your rules would auto-approve |
| Grok | only in always-approve mode | yes | before every tool call |
| Antigravity | yes (documented, not tried) | yes | before every tool call |

## Per tool

| | Claude Code | Codex 0.174.0 | Copilot CLI 1.0.124 | Grok 2.0.7 | Antigravity 1.5.21 |
|---|---|---|---|---|---|
| Hook file | `~/.claude/settings.json` | `~/.codex/hooks.json` | `~/.copilot/hooks/*.json` | `~/.grok/hooks/*.json` | `~/.gemini/config/hooks.json` (pieced together from its built-in docs) or workspace `.agents/` |
| Also runs Claude's hooks | – | no mention found | repo `.claude/settings.json` | **`~/.claude/settings.json`** (on by default) and repo | not found; its migration guide says Claude hooks don't carry over |
| Approval event | `PermissionRequest` | `PermissionRequest` | `permissionRequest` | `PreToolUse` only | `PreToolUse` only |
| Payload names | `session_id`, `tool_name` | same as Claude | Claude names if the hook uses Claude event names (not confirmed for `PermissionRequest`) | camelCase, **plus** Claude's `session_id`, `tool_name`, `tool_input`, `hook_event_name` | camelCase only: `conversationId`, `toolCall.name`, `toolCall.args` |
| Usage | `claude -p "/usage"` | app-server RPC ✅ live | server RPC ✅ live | `grok usage --json` ✅ live | `agy -p /usage --output-format json` ✅ live |

### Reply formats

- **Claude and Codex:** `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`
  (`deny` takes a `message`). Codex's schema is strict: `updatedInput`, `updatedPermissions` and `interrupt: true`
  make the hook fail closed.
- **Copilot `permissionRequest`** (from GitHub's field table; no example there, not seen live): `{"behavior":"allow"}` or `{"behavior":"deny","message":"…"}`. `interrupt: true`
  with `deny` stops the agent. No output or `{}` falls through to the normal prompt. Exit code 2 means deny.
  A sandbox-bypass request still prompts even after `allow`.
- **Grok `PreToolUse`:** `{"decision":"allow"|"deny"|"ask"|"defer","reason":"…"}`. `defer` means no opinion.
  `allow` only declines to deny; permission rules and the prompt still apply.
- **Antigravity `PreToolUse`:** `{"decision":"allow"|"deny"|"ask"|"force_ask","reason":"…"}`. `decision` is listed
  as required and there is no "no opinion" value. `ask` prompts unless you already chose "Always Allow".

### Hook file shapes

- **Copilot:** `{"version":1,"hooks":{"permissionRequest":[{"type":"command","command":"…","timeoutSec":…}]}}`.
  The default timeout is 30 s and a timed-out hook is ignored, so set it longer than Ledge holds an approval.
- **Antigravity:** top-level keys are hook *names*, not `"hooks"`:
  `{"ledge":{"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"…"}]}]}}`.
  Events: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`. No session-end or
  notification event.
- **Grok:** same shape as Claude's. It has no `PermissionRequest` event; `Notification` with `permission_prompt`
  fires when its prompt is actually waiting, which is enough to show "needs you".

### Usage

**Codex** (verified live): run `codex app-server`, newline-delimited JSON-RPC:
`initialize` → `initialized` → `account/rateLimits/read`.
`rateLimits.primary` and `.secondary` each give `usedPercent`, `windowDurationMins` (300 and 10080) and `resetsAt`
(epoch seconds). This maps straight onto `UsageWindow`.

**Copilot** (verified live): run `copilot --headless --stdio --no-auto-update`, JSON-RPC with `Content-Length`
framing, method `account.getQuota`. `quotaSnapshots.premium_interactions` gives `usedRequests`,
`entitlementRequests`, `remainingPercentage`, `resetDate`. Monthly, not 5-hour/weekly.

**Grok** (verified live): `grok usage --json` prints `status`, `plan`, `usedPercent`, `resetsAt` (ISO-8601),
`payAsYouGo`. One window. Its docs say it needs Grok's background service and a login, and exits 1 otherwise.

**Antigravity** (verified live): `agy -p /usage --output-format json`. `command.data.groups[].buckets[]` each give
`window` (`5h`, `weekly`), `remaining_fraction` and `reset_time` (ISO-8601). `num_turns` is 0 and no tokens are
used. Needs 1.1.11 or later: **older versions send `/usage` to the model as a prompt**, so check the version first.

## Things that will bite

1. **Cross-talk.** Grok runs hooks from `~/.claude/settings.json` by default and sends Claude's field names, so with
   Ledge's Claude hook installed, Grok sessions should show up as Claude sessions. Not seen live. The fix is small:
   Grok sets `GROK_HOOK_EVENT` on every hook process, so `ledge-hook` run without `--agent` can exit quietly when it
   is present. Copilot also runs a repository's `.claude/settings.json`; how to recognise it there is still open.
2. **Noise.** Copilot, Grok and Antigravity call the hook for calls you would never have been asked about. Their
   hooks run before your own allow rules, so for any tool Ledge holds, you get asked even if you already allowed it.
   There is no way to catch only the calls that would have prompted.
3. **"Ledge is closed" differs per agent.** For Claude, Codex and Copilot the shim exits 0 with no output, as it
   does today (`testNoSocketExitsZeroEmptyUnder250ms`). Antigravity needs it to print `{"decision":"ask"}`, and Grok
   in always-approve mode needs `{"decision":"deny"}`, so that test becomes one per agent. Copilot's `preToolUse`
   fails closed on error, which is another reason to use `permissionRequest`.
4. **Trust prompts.** Codex ignores a new user hook until the user trusts it (it stores a hash). Grok needs folder trust.
5. **Contract change.** Sessions need an agent field and usage needs to be per agent. `contract-v1` is frozen, so
   add optional fields, as the weather forecast did.

## Proposed shape (not approved)

One shared core (approval broker, usage, UI) and one small adapter per agent that knows four things: where to install
the hook, how to read its request, how to word a reply, and how to read usage.

### Where the [task plan](../superpowers/plans/2026-12-10-multi-agent-tab.md) is now out of date

Not yet edited.

- **T0:** whether Allow works depends on the session's mode, not just the agent, so each approval has to list the
  answers it accepts. Settle this before the contract freezes.
- **Scope:** the owner asked for usage and approvals only. Session cards and status for the other four can be
  dropped. A2's translation stays: each agent's request still has to become a command summary, folder and agent name.
- **Usage:** Grok and Antigravity are readable, so default 4 should cover all five.
- **Default 2 and A3, Grok:** see the Grok choice above.
- **A1:** detect Grok by `GROK_HOOK_EVENT`, not by walking parent processes.
- **A3, Copilot:** the reply format is documented, so build on `permissionRequest`; drop the `preToolUse` fallback
  unless a live test disagrees.
- **A4:** Antigravity's global file is `~/.gemini/config/hooks.json` (from its built-in docs).

## Still unconfirmed

All need a hook installed and a real prompt, so they need the owner.

| What | How to settle it |
|---|---|
| Grok's hook `allow` runs a call without a prompt in always-approve mode | one test session |
| What Antigravity does with each reply | one test session |
| Copilot's `permissionRequest` input fields and reply | log one real payload |
| Grok cross-talk, seen live | open one Grok session with Ledge running |

## Decided

The owner chose **(a)** for Grok. Design:
[usage and approvals for every agent](../superpowers/specs/2026-12-10-multi-agent-usage-approvals-design.md).

## How this was checked

First pass: help text and the documentation built into each program; Codex docs via Context7; two read-only usage
requests against the real accounts (Codex, Copilot).

Second pass: the documentation and code shipped inside the installed Copilot, Grok and Antigravity programs,
GitHub's [hooks reference](https://docs.github.com/en/copilot/reference/hooks-configuration) for Copilot, and one
read-only usage request each to Grok and Antigravity.

Neither pass installed a hook, sent a prompt or edited an agent's config. Everything not marked "verified live" is
from documentation.
