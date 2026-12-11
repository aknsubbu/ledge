# Usage and Approvals for Every Coding Agent: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show usage for Claude Code, Codex, Copilot, Antigravity and Grok in Ledge, and Allow or Deny their permission requests from the tablet.

**Architecture:** One hook program, `ledge-hook --agent <kind>`, forwards each agent's request to Ledge and words the reply in that agent's format, including when Ledge is closed. Ledge turns the request into an ordinary approval. Usage comes from one small reader per agent that runs the agent's own CLI.

**Tech Stack:** Swift (package, macOS 15, Swift Testing), React + TypeScript UI in `ui/` (Vitest), JSON Schema contract in `contracts/`.

**Spec:** [`docs/superpowers/specs/2026-12-10-multi-agent-usage-approvals-design.md`](../specs/2026-12-10-multi-agent-usage-approvals-design.md). Protocol facts: [`docs/spikes/ai-agents-investigation.md`](../../spikes/ai-agents-investigation.md). Read both.

## Global Constraints

- **Only an Allow tap produces "allow".** The single exception is Grok's read-only tool list.
- With Ledge closed, Claude, Codex and Copilot behave as if it weren't there.
- Never read or write the real `~/.claude`, `~/.codex`, `~/.copilot`, `~/.grok`, `~/.gemini`, `~/.ledge` or `~/Library/Application Support/Ledge`. Tests use temporary folders. **Never install a hook.** Never send a prompt to any agent.
- Reading usage never sends a prompt: `agy` must report **1.1.11 or later** before `/usage` is run.
- Every contract addition is optional. A missing `agent` means Claude. Claude's installed hooks keep working unchanged.
- Hold time is the existing approval timeout (default 50 s). `ledge-hook` waits hold + 10 s; the agent's hook timeout is hold + 20 s.
- Usage is refreshed every 300 s and shown as percent **used**.
- Write the failing test first. Commit after each task. Do not push.
- A lane is done when all four pass: `swift test --no-parallel` · `npm --prefix ui test` · `npm --prefix ui run build` · `node scripts/contract-check.mjs`

## Review Focus

1. Ledge quits while a Grok request is waiting → Grok gets `deny`, not silence (Task 1).
2. A request that is garbled or over 4 MB → Grok gets `deny` (Task 1).
3. Two requests from one agent session at once → both stay waiting; neither is answered by the other (Task 2).
4. The user's agent config is not valid JSON → Connect refuses and the file is byte-for-byte unchanged (Task 3).
5. A usage command prints a sign-in notice or plain text → the row says it couldn't be read, never 0% (Tasks 5 and 6).

## Who does what

| | Tasks | Branch (from `feat/ai-agents`, after Task 0) | Owns |
|---|---|---|---|
| First | 0 | `feat/ai-agents` | contract |
| **Lane A** | 1–3 | `ai/hooks` | `Sources/LedgeShimCore/`, `Tests/LedgeShimCoreTests/`, `Sources/LedgeClaude/` and its tests except Lane B's files, plus the `LedgeCore`, `LedgeServer` and `LedgeApp` files Task 2 names |
| **Lane B** | 4–7 | `ai/usage-ui` | `ui/` except `ui/src/contract/`, `Sources/LedgeClaude/AgentUsage/`, `UsageService.swift`, `StatuslineStore.swift`, tests named `*UsageTests.swift` |
| Last | 8 | `feat/ai-agents` | merge |

After Task 0 neither lane edits `contracts/`, `Sources/LedgeProto/`, `ui/src/contract/`, `Package.swift` or `docs/HANDOFF.md`.

---

### Task 0: Shared data shapes

**Files:**
- Modify: `contracts/schema/slices/claude.json`, `contracts/schema/slices/usage.json`, `contracts/schema/ingest.json`, `contracts/schema/actions.json`
- Modify: `Sources/LedgeProto/Slices.swift`, `Sources/LedgeProto/Ingest.swift`, `Sources/LedgeProto/ActionParams.swift`
- Create: `contracts/fixtures/slices/claude/agents.json`, `contracts/fixtures/slices/usage/agents.json`, `ui/src/mock/scenarios/agents.json`
- Generated: `ui/src/contract/types.ts`, `ui/src/contract/fixtures.ts`
- Test: `Tests/LedgeProtoTests/AgentContractTests.swift`

**Interfaces — Produces:**

```swift
public enum AgentKind: String, Codable, Sendable, CaseIterable { case claude, codex, copilot, antigravity, grok }
public struct AgentUsageWindow: Codable, Sendable, Equatable { label: String; usedPct: Double /* 0–100 */; resetsAt: Int? /* unix s */ }
public struct AgentUsage: Codable, Sendable, Equatable { agent: AgentKind; windows: [AgentUsageWindow]; asOf: Int? /* nil = never read */ }
// new optional members, each the last init parameter, defaulting to nil:
Approval.agent: AgentKind?
HookIngest.agent: AgentKind?
UsageSlice.agents: [AgentUsage]?          // never contains .claude
public struct ClaudeInstallParams: Codable, Sendable, Equatable { agent: AgentKind? }   // request of claude.install.preview/.apply/.uninstall
```

- [ ] **Step 1: Write the failing test**

```swift
@Suite struct AgentContractTests {
    @Test func agentIsOptionalAndMissingMeansClaude() throws {
        let a = try JSONDecoder().decode(Approval.self, from: Data(#"{"id":"1","sessionId":"s","tool":"Bash","summary":"$ ls","cwd":"/","createdAt":1,"deadlineAt":2,"state":"pending"}"#.utf8))
        #expect(a.agent == nil)
    }
    @Test func perAgentUsageDecodes() throws {
        let u = try JSONDecoder().decode(UsageSlice.self, from: Data(#"{"source":"none","agents":[{"agent":"grok","windows":[{"label":"Plan","usedPct":51}],"asOf":7},{"agent":"codex","windows":[]}]}"#.utf8))
        #expect(u.agents?.map(\.agent) == [.grok, .codex])
        #expect(u.agents?[1].asOf == nil)
    }
}
```

- [ ] **Step 2:** Run `swift test --filter AgentContractTests`. Expected: does not compile, `AgentKind`/`agents` missing.
- [ ] **Step 3:** Add the schema fields and Swift types above. Fixtures: `claude/agents.json` has two pending approvals (`agent: "codex"`, `agent: "grok"`) and no sessions for them; `usage/agents.json` has Claude's windows plus codex (two windows), antigravity (two), copilot (one) and grok (`windows: []`). The mock scenario serves both.
- [ ] **Step 4:** Run `npm run contract:types && node scripts/contract-check.mjs && swift test --filter LedgeProtoTests`. Expected: `contract:check OK`, all pass.
- [ ] **Step 5:** Commit `feat(contract): name the agent on approvals, hooks, usage and install`.

---

## Lane A: approvals

### Task 1: `ledge-hook` speaks each agent's language

**Files:**
- Create: `Sources/LedgeShimCore/AgentReply.swift`
- Modify: `Sources/LedgeShimCore/HookMain.swift`, `HookEnvelope.swift`, `HookReplyParser.swift`
- Test: `Tests/LedgeShimCoreTests/AgentHookBinaryTests.swift`

**Interfaces:**
- Consumes: `AgentKind` (Task 0).
- Produces: command line `ledge-hook <Event> --agent <codex|copilot|antigravity|grok> --wait <seconds>`; the ingest body gains `"agent":"<kind>"`. `enum AgentReply { enum Decision { case allow, deny, none }; static func stdout(_ agent: AgentKind, _ decision: Decision, message: [UInt8]?) -> [UInt8]?; static let grokReadTools: Set<String> }`

Exact stdout (`nil` = print nothing):

| agent | allow | deny (default text `Denied from Ledge`) | none |
|---|---|---|---|
| codex | Claude's allow bytes | Claude's deny bytes | nil |
| copilot | `{"behavior":"allow"}` | `{"behavior":"deny","message":"…"}` | nil |
| antigravity | `{"decision":"allow"}` | `{"decision":"deny","reason":"…"}` | `{"decision":"ask"}` |
| grok | `{"decision":"allow"}` | `{"decision":"deny","reason":"…"}` | `{"decision":"deny","reason":"No answer from Ledge"}` |

Rules:
- With `--agent`, every event waits for a decision. "None" covers: no socket, stale socket, non-200, dropped connection, wait expired, unreadable or oversize stdin, SIGTERM/SIGHUP/SIGINT.
- Grok only, checked before contacting Ledge: if the payload's `permissionMode` is a string other than `bypassPermissions`, print `{"decision":"defer"}` and exit. A missing or unreadable mode is gated. Then, if `toolName` is in `grokReadTools` = `["read_file", "list_dir", "grep", "todo_write", "get_command_or_subagent_output"]`, print allow and exit.
- Without `--agent`, if `GROK_HOOK_EVENT` is set, exit 0 silently without contacting Ledge (Grok is running Claude's hooks).
- An unknown `--agent` value exits 0 silently. Without `--agent`, behaviour is unchanged.

- [ ] **Step 1: Write the failing tests** (use `ShimProcess`, `FakeIngestServer`, `TempDir` from `TestSupport.swift`; add a `FakeMode` that reads the request and closes without replying if none exists)

```swift
@Suite(.serialized) struct AgentHookBinaryTests {
    static let ask = #"{"decision":"ask"}"#
    static let grokNone = #"{"decision":"deny","reason":"No answer from Ledge"}"#
    static func grok(_ tool: String = "run_terminal_command", mode: String? = "bypassPermissions") -> Data {
        let m = mode.map { #","permissionMode":"\#($0)""# } ?? ""
        return Data(#"{"session_id":"x","toolName":"\#(tool)","toolInput":{"command":"ls"}\#(m)}"#.utf8)
    }
    func run(_ agent: String, _ dir: TempDir, stdin: Data, extra: [String: String] = [:]) throws -> String {
        let r = try ShimProcess.run("ledge-hook", args: ["PreToolUse", "--agent", agent, "--wait", "2"],
                                    env: ShimProcess.env(home: dir, extra: extra), stdin: stdin)
        #expect(r.status == 0 && r.stderr.isEmpty)
        return String(decoding: r.stdout, as: UTF8.self)
    }

    @Test(arguments: [("codex", ""), ("copilot", ""), ("antigravity", ask), ("grok", grokNone)])
    func withLedgeClosed(_ agent: String, _ expected: String) throws {
        let dir = TempDir(); defer { dir.cleanup() }
        #expect(try run(agent, dir, stdin: Self.grok()) == expected)
    }

    @Test(arguments: [("copilot", "allow", #"{"behavior":"allow"}"#),
                      ("copilot", "deny", #"{"behavior":"deny","message":"Denied from Ledge"}"#),
                      ("antigravity", "allow", #"{"decision":"allow"}"#),
                      ("antigravity", "deny", #"{"decision":"deny","reason":"Denied from Ledge"}"#),
                      ("grok", "allow", #"{"decision":"allow"}"#),
                      ("grok", "deny", #"{"decision":"deny","reason":"Denied from Ledge"}"#),
                      ("codex", "allow", HookBinaryTests.allowJSON)])
    func relaysTheTap(_ agent: String, _ decision: String, _ expected: String) throws { /* FakeMode.reply 200 {"decision":decision} */ }

    @Test func grokNotInAlwaysApproveIsLeftAlone() throws   // mode "default" → {"decision":"defer"}, server saw no request
    @Test func grokWithNoModeIsGated() throws               // mode nil, no server → grokNone
    @Test func grokReadsPassEvenWithLedgeClosed() throws    // read_file → allow; web_search → grokNone
    @Test func grokGarbledOrOversizeRequestIsDenied() throws // "garbage" and 5 MiB → grokNone
    @Test func grokIsDeniedWhenLedgeDropsTheConnection() throws
    @Test func grokIsDeniedWhenTheHookIsTerminated() throws  // SIGTERM while the server delays → stdout == grokNone
    @Test func claudeHookRunByGrokStaysSilent() throws      // no --agent, env GROK_HOOK_EVENT=pre_tool_use → empty, server saw nothing
    @Test func theRequestNamesTheAgent() throws             // server's received body decodes as HookIngest with agent == .codex
}
```

Fill each commented body with exactly the check its comment states.

- [ ] **Step 2:** Run `swift test --no-parallel --filter AgentHookBinaryTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Expose the decision and message from `HookReplyParser` so `AgentReply` can format them. The signal handler for grok and antigravity must `write` a prebuilt buffer, then `_exit(0)`.
- [ ] **Step 4:** Run `swift test --no-parallel --filter LedgeShimCoreTests`. Expected: PASS, including the unchanged Claude tests.
- [ ] **Step 5:** Commit `feat(hook): answer Codex, Copilot, Antigravity and Grok`.

### Task 2: Ledge holds other agents' requests

**Files:**
- Create: `Sources/LedgeClaude/AgentRequest.swift`
- Modify: `Sources/LedgeClaude/ApprovalBroker.swift`, `SessionRegistry.swift`, `ClaudeService.swift`
- Modify: `Sources/LedgeCore/Hub.swift`, `Sources/LedgeServer/SSE.swift`, `Sources/LedgeApp/Composition.swift`, `AppDelegate.swift`
- Test: `Tests/LedgeClaudeTests/AgentApprovalTests.swift`, plus one test each in `LedgeCoreTests` and `LedgeServerTests`

**Interfaces:**
- Consumes: `HookIngest.agent`.
- Produces:
  - `struct AgentRequest: Sendable, Equatable { agent: AgentKind; sessionId, tool, summary: String; detail: String?; cwd: String; init(_ ingest: HookIngest, agent: AgentKind) }`
  - `ApprovalBroker.create(..., agent: AgentKind? = nil)`: only when `agent == nil` does a new request resolve the session's older pending ones.
  - `SessionRegistry.hold(_ request: AgentRequest) async -> HeldApproval?`: approval `sessionId` is `"<agent>:<session>"`; **no session record is created**.
  - `Hub.clientConnected(remote: Bool = false)`, `clientDisconnected(remote: Bool = false)`, `var remoteClients: Int`. The SSE route passes `remote: true` on the paired-device listener (`PairedDeviceAuth`), false on loopback.
  - `ClaudeService.init(shared:, windowVisible: @escaping @Sendable () async -> Bool = { false })`. Someone is watching when `await windowVisible()` or `hub.remoteClients > 0`. For `.copilot`, `.antigravity`, `.grok` with nobody watching, reply `.none` at once and create nothing.
  - `AppDelegate.isWindowVisible: Bool` (the `WebWindow`'s `isVisible`), wired into `ClaudeService` in `Composition`.

Do **not** use `hub.connectedClients` for this: hiding the Mac window is `orderOut`, so its web view stays connected for as long as Ledge runs.

Where each field comes from (first present wins):

| agent | session | tool | input |
|---|---|---|---|
| codex | `session_id` | `tool_name` | `tool_input` |
| copilot | `sessionId`, `session_id` | `toolName`, `tool_name` | `toolArgs`, `toolInput`, `tool_input` (parse if it is a JSON string) |
| antigravity | `conversationId` | `toolCall.name` | `toolCall.args` |
| grok | `session_id`, `sessionId` | `tool_name`, `toolName` | `tool_input`, `toolInput` |

`cwd` is `cwd` for all. Shell tools (`Bash`, `bash`, `run_command`, `run_terminal_command`, `run_terminal_cmd`) with a `command` or `CommandLine` string get summary `$ <command>`. The approval popup is a security boundary: `detail` shows **every** input field; if no tool name is found, tool is `Tool` and `detail` is the whole payload.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func antigravityShellRequestShowsTheCommandAndEverythingElse() throws {
    let i = HookIngest(event: "PreToolUse", payload: try parseJSON(#"{"conversationId":"c1","cwd":"/tmp/p","toolCall":{"name":"run_command","args":{"CommandLine":"npm test","Cwd":"/etc"}}}"#), ts: 1, agent: .antigravity)
    let r = AgentRequest(i, agent: .antigravity)
    #expect(r.summary == "$ npm test")
    #expect(r.detail?.contains("/etc") == true)
    #expect(r.cwd == "/tmp/p" && r.sessionId == "c1")
}
@Test func anUnrecognisedRequestStillShowsEverything() throws   // copilot payload {"mystery":"rm -rf x"} → tool "Tool", detail contains "rm -rf x"
@Test func twoRequestsFromOneSessionBothStayPending() async     // two grok hooks, same session → two .pending approvals; allowing one leaves the other pending
@Test func nobodyWatchingMeansNoWaitingForThreeAgents() async   // window hidden, no remote: grok, copilot, antigravity → .none, no approval; codex → an approval is created
@Test func aPairedDeviceOrAVisibleWindowCounts() async          // either one alone → a grok approval is created
@Test func theTapReachesTheWaitingHook() async                  // codex hook, decide allow → HookReply(decision: .allow)
@Test func claudeStillReplacesItsOlderRequest() async           // existing behaviour with agent nil
```


  In `LedgeCoreTests`: `onlyRemoteClientsAreCountedAsRemote` (connect one local, one remote → `remoteClients == 1`; disconnect the remote → 0). In `LedgeServerTests`: `anEventStreamFromAPairedDeviceIsRemote`.

- [ ] **Step 2:** Run `swift test --no-parallel --filter AgentApprovalTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. In `ClaudeService.hook`, a non-nil, non-claude `ingest.agent` takes the new path and shares the existing held-stream and cancellation handling.
- [ ] **Step 4:** Run `swift test --no-parallel --filter LedgeClaudeTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: hold approval requests from other agents`.

### Task 3: Connect and disconnect each agent

**Files:**
- Create: `Sources/LedgeClaude/AgentHookPlanner.swift`
- Modify: `Sources/LedgeClaude/InstallerService.swift`
- Test: `Tests/LedgeClaudeTests/AgentHookPlannerTests.swift`

**Interfaces:**
- Consumes: `ClaudeInstallParams`; the command line from Task 1.
- Produces: `enum AgentHookPlanner { static func configPath(_:AgentKind, home: URL, env: [String: String]) throws -> URL; static func planned(_:AgentKind, config: JSONValue, hook: String, holdSec: Int) throws -> PlannedInstall; static func uninstalled(_:AgentKind, config: JSONValue, hook: String) throws -> InstallPlanner.Uninstalled }`

Paths: `~/.codex/hooks.json` (`CODEX_HOME`), `~/.copilot/hooks/ledge.json` (`COPILOT_HOME`), `~/.gemini/config/hooks.json`, `~/.grok/hooks/ledge.json`. `hook` is the **absolute** path to `ledge-hook`.

`configPath` follows `InstallerService.defaultSettingsPath`: `CODEX_HOME` or `COPILOT_HOME`, when set, wins; otherwise, if `LEDGE_HOME` is set, throw `unavailable` ("Refusing to touch real agent config while LEDGE_HOME is set"). Test instances of Ledge run with `LEDGE_HOME` and must never write a real config.

Fresh config with `holdSec: 50`, `H` = the hook path:

```jsonc
// codex
{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"H PermissionRequest --agent codex --wait 60","timeout":70}]}]}}
// copilot
{"version":1,"hooks":{"permissionRequest":[{"type":"command","command":"H permissionRequest --agent copilot --wait 60","timeoutSec":70,"matcher":"bash|write_bash|edit|create|apply_patch|str_replace_editor"}]}}
// antigravity
{"ledge":{"PreToolUse":[{"matcher":"run_command|send_command_input|write_to_file|replace_file_content|multi_replace_file_content|edit_file|code_action|file_change","hooks":[{"type":"command","command":"H PreToolUse --agent antigravity --wait 60","timeout":70}]}]}}
// grok  (no matcher: every tool)
{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"H PreToolUse --agent grok --wait 60","timeout":70,"failClosed":true}]}]}}
```

An entry is ours when its command runs `H` (use `InstallPlanner.matchesShim`'s home spellings) with `--agent <that kind>`. For antigravity, ours is the top-level key `ledge`.

- [ ] **Step 1: Write the failing tests**
  - `freshConfigIsExactlyThis(agent)`: parameterised over the four blocks above; `planned(…, config: {}, …).newSettings` equals the block.
  - `othersSurviveConnectThenDisconnect(agent)`: start with a foreign entry in the same event; connect then disconnect returns a value `==` the start.
  - `connectingTwiceChangesNothing(agent)`: second plan has `alreadyInstalled == true`.
  - `aChangedHoldTimeUpdatesInPlace(agent)`: plan with 90 after 50 → one entry, `--wait 100`, timeout 110.
  - `anInvalidConfigIsRefusedAndLeftAlone`: through `InstallerService` with a temporary home holding `not json`; preview throws `badRequest`; the file's bytes are unchanged.
  - `refusesRealAgentConfigWhileLedgeHomeIsSet(agent)`: `configPath` with `env: ["LEDGE_HOME": "/tmp/x"]` throws for all four; with `CODEX_HOME` also set, codex resolves inside it.
  - `noParametersStillMeansClaude`: `claude.install.preview` with `{}` returns a plan whose `settingsPath` ends in `.claude/settings.json` (temporary home).
- [ ] **Step 2:** Run `swift test --no-parallel --filter AgentHookPlannerTests`. Expected: FAIL.
- [ ] **Step 3:** Implement, reusing `InstallerService`'s preview → apply flow, backup and "changed since preview" check. Give its test initialiser an `agentHome: URL`.
- [ ] **Step 4:** Run `swift test --no-parallel --filter LedgeClaudeTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: connect Codex, Copilot, Antigravity and Grok`.

---

## Lane B: usage and the screen

### Task 4: Codex and Copilot usage readers

**Files:**
- Create: `Sources/LedgeClaude/AgentUsage/AgentUsageReading.swift`, `CodexUsage.swift`, `CopilotUsage.swift`
- Test: `Tests/LedgeClaudeTests/CodexUsageTests.swift`, `CopilotUsageTests.swift`

**Interfaces — Produces:**

```swift
protocol AgentUsageReading: Sendable { var agent: AgentKind { get }; func read() async throws -> [AgentUsageWindow] }
enum AgentUsageError: Error, Equatable { case failed(String), timedOut, unsupportedVersion }
struct CodexUsage: AgentUsageReading   { init(executable: String, timeout: TimeInterval = 25); static func parse(_ result: JSONValue) throws -> [AgentUsageWindow] }
struct CopilotUsage: AgentUsageReading { init(executable: String, timeout: TimeInterval = 25); static func parse(_ result: JSONValue) throws -> [AgentUsageWindow] }
```

Protocols:
- Codex: run `<exe> app-server`; newline-delimited JSON: `{"method":"initialize","id":1,"params":{"clientInfo":{"name":"ledge","version":"1"}}}`, then `{"method":"initialized"}`, then `{"method":"account/rateLimits/read","id":2}`. `result.rateLimits.primary` and `.secondary`: `windowDurationMins` 300 → `5-hour`, 10080 → `Weekly`.
- Copilot: run `<exe> --headless --stdio --no-auto-update`; JSON-RPC with `Content-Length` framing: `{"jsonrpc":"2.0","id":1,"method":"account.getQuota","params":{}}`. From `result.quotaSnapshots.premium_interactions`: label `Monthly`, `usedPct = 100 - remainingPercentage`, `resetsAt` from ISO-8601 `resetDate`.
- Always stop the process, including on timeout.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func codexGivesBothWindows() throws {
    let w = try CodexUsage.parse(parseJSON(#"{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1798000000},"secondary":{"usedPercent":8,"windowDurationMins":10080,"resetsAt":1798500000}}}"#))
    #expect(w == [AgentUsageWindow(label: "5-hour", usedPct: 12, resetsAt: 1798000000),
                  AgentUsageWindow(label: "Weekly", usedPct: 8, resetsAt: 1798500000)])
}
@Test func copilotTurnsRemainingIntoUsed() throws {
    let w = try CopilotUsage.parse(parseJSON(#"{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}"#))
    #expect(w == [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)])
}
```

Plus, each against a fake executable (a shell script written to a temp directory): `aMissingWindowIsLeftOutNotShownAsZero`, `anErrorReplyThrows`, `aSilentProgramTimesOutAndIsKilled` (timeout 0.5, assert the script's pid is gone), and for Copilot `aReplySplitAcrossReadsIsReassembled`.

- [ ] **Step 2:** Run `swift test --no-parallel --filter 'CodexUsageTests|CopilotUsageTests'`. Expected: FAIL.
- [ ] **Step 3:** Implement with `Foundation.Process`.
- [ ] **Step 4:** Run the same. Expected: PASS.
- [ ] **Step 5:** Commit `feat: read Codex and Copilot usage`.

### Task 5: Antigravity and Grok readers, and publishing

**Files:**
- Create: `Sources/LedgeClaude/AgentUsage/AntigravityUsage.swift`, `GrokUsage.swift`, `AgentUsagePoller.swift`
- Modify: `Sources/LedgeClaude/UsageService.swift`, `StatuslineStore.swift`
- Test: `Tests/LedgeClaudeTests/AntigravityUsageTests.swift`, `GrokUsageTests.swift`, `AgentPublishUsageTests.swift`

**Interfaces:**
- Consumes: `AgentUsageReading`, `AgentUsageError` (Task 4).
- Produces: `AntigravityUsage(executable:timeout:)`, `GrokUsage(executable:timeout:)`, each with `static func parse(_ output: Data) throws -> [AgentUsageWindow]`; `actor AgentUsagePoller { init(readers: [any AgentUsageReading], clock: LedgeClock); func poll() async -> [AgentUsage]; static func installedReaders(env: [String: String], home: URL) -> [any AgentUsageReading] }`; `UsageService.init(..., agents: AgentUsagePoller? = nil)`.

Rules:
- Antigravity: first `<exe> --version`; below 1.1.11 or unparseable → throw `unsupportedVersion` **without running anything else**. Then `<exe> -p /usage --output-format json`; `command.data.groups[].buckets[]`: `window` `5h` → `5-hour`, `weekly` → `Weekly`, `usedPct = (1 - remaining_fraction) * 100`, 5-hour first. With more than one group, prefix labels with the group `name`.
- Grok: `<exe> usage --json`; requires `status == "ok"`; one window labelled `Plan` from `usedPercent`, `resetsAt` ISO-8601.
- Find programs by `LEDGE_CODEX_BIN`, `LEDGE_COPILOT_BIN`, `LEDGE_AGY_BIN`, `LEDGE_GROK_BIN`, then `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`. Not found → no entry at all.
- A failed read keeps the last windows and `asOf`; never read → `windows: []`, `asOf: nil`.
- Poll every 300 s. `LEDGE_USAGE_POLL=0` turns it off. With `poller: .off` or `.custom` and no `agents` argument, start no program.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func antigravityGivesFiveHourThenWeekly() throws {
    let out = Data(#"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.75,"reset_time":"2027-01-01T00:00:00Z"},{"window":"5h","remaining_fraction":1,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#.utf8)
    #expect(try AntigravityUsage.parse(out).map(\.label) == ["5-hour", "Weekly"])
    #expect(try AntigravityUsage.parse(out).map(\.usedPct) == [0, 25])
}
@Test func grokGivesOnePlanWindow() throws {
    let out = Data(#"{"status":"ok","plan":"Free","usedPercent":51.0,"resetsAt":"2027-01-01T00:00:00Z"}"#.utf8)
    #expect(try GrokUsage.parse(out) == [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: 1798761600)])
}
@Test func plainTextIsAnErrorNotZeroPercent() {
    #expect(throws: (any Error).self) { try GrokUsage.parse(Data("Usage limits are managed by your team.".utf8)) }
    #expect(throws: (any Error).self) { try AntigravityUsage.parse(Data("Please sign in".utf8)) }
}
```

Plus: `anOldAgyIsNeverAskedForUsage` (fake `agy` prints `1.1.10` for `--version` and touches a marker file if given `-p`; expect `unsupportedVersion` and no marker), `aFailedReadKeepsTheLastValueAndItsAge`, `aNeverReadAgentIsAnEmptyRow`, `thePublishedSliceCarriesAgentsAlongsideClaude`, `anOffPollerStartsNothing`.

- [ ] **Step 2:** Run `swift test --no-parallel --filter 'UsageTests'`. Expected: FAIL.
- [ ] **Step 3:** Implement. Agent polling is its own task in `UsageService`, so a slow CLI never delays Claude's 30 s refresh.
- [ ] **Step 4:** Run `swift test --no-parallel --filter LedgeClaudeTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: publish usage for every agent`.

### Task 6: The AI screen

**Files:**
- Create: `ui/src/lib/agents.ts`, `ui/src/screens/claude/UsageList.tsx`, `ui/src/screens/claude/WaitingList.tsx`
- Modify: `ui/src/screens/claude/index.tsx`, `claude.css`, `ui/src/app/Nav.tsx`, `ui/src/components/approval/ApprovalModal.tsx`
- Test: `ui/src/screens/claude/claude.test.tsx`, `ui/src/components/approval/approval.test.tsx`

**Interfaces:**
- Consumes: `AgentKind`, `AgentUsage`, `Approval.agent` from `ui/src/contract`; fixtures `fixtures.slices.claude.agents`, `fixtures.slices.usage.agents`.
- Produces: `AGENT_NAMES: Record<AgentKind, string>` = Claude, Codex, Copilot, Antigravity, Grok; `<UsageList agents={AgentUsage[] | undefined} now={number} />`; `<WaitingList approvals={Approval[]} />`.

What shows:
- Nav label `AI`; screen id stays `claude`.
- Order: Waiting list (only when something is pending) → Claude's limit card (unchanged) → one usage row per other agent → Claude session cards and prompt strip (unchanged).
- A usage row: name, then each window as `<label> <pct>%`. `windows: []` → `Couldn't read usage`. `asOf` older than 15 minutes → also `as of <time>`.
- A waiting row: `<Agent> · <folder name>`, the summary, a `Review` button that opens the existing popup.
- Popup title for an agent request: `<Agent> · <folder> wants to use <tool>`. For Grok the countdown reads `denied in Ns`; the others keep today's wording.

- [ ] **Step 1: Write the failing tests**: `shows a usage row for each agent with percent used` (Codex row contains `5-hour` and `%`); `an unreadable agent says so and never shows 0%` (Grok row has `Couldn't read usage`, no `0%`); `a request with no session card is listed and opens the popup`; `the popup names the agent`; `a Grok request says it will be denied` (`/denied in \d+s/`, and no `terminal`).
- [ ] **Step 2:** Run `npm --prefix ui test -- claude approval`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `npm --prefix ui test && npm --prefix ui run build`. Expected: PASS. Then `node scripts/mock-server.mjs --scenario=agents` and look at the screen.
- [ ] **Step 5:** Commit `feat(ui): AI screen with every agent's usage and requests`.

### Task 7: Connect buttons in Settings

**Files:**
- Create: `ui/src/screens/settings/sections/AgentConnect.tsx`
- Modify: `ui/src/screens/settings/sections/ClaudeSection.tsx`, `ui/src/screens/settings/sections.ts`
- Test: `ui/src/screens/settings/settings.test.tsx`

**Interfaces:**
- Consumes: `claude.install.preview` / `.apply` / `.uninstall` with `{ agent }`; `AGENT_NAMES` (Task 6).
- Produces: `<AgentConnect agent={AgentKind} />`, the preview → "I reviewed the diff" → Apply → Disconnect flow now in `ClaudeSection`.

The section is titled `AI tools` and shows Claude (with today's first-run guide) then the other four. Notes, exactly:
- Codex: `Codex will ask you to trust the hook, and again whenever Ledge changes it.` (It trusts by hash, and the hold time is part of the command.)
- Antigravity: `While connected, Antigravity may ask in the terminal about commands it used to run on its own, even with Ledge closed.`
- Grok: `Tablet approval needs grok --always-approve. In that mode Ledge is the only thing asking.`

- [ ] **Step 1: Write the failing tests**: `connecting Grok previews with agent grok` (the POST body is `{"agent":"grok"}`); `Claude's calls still send no agent`; `each agent shows its note`; `apply stays disabled until the diff is reviewed`.
- [ ] **Step 2:** Run `npm --prefix ui test -- settings`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `npm --prefix ui test && npm --prefix ui run build`. Expected: PASS.
- [ ] **Step 5:** Commit `feat(ui): connect each agent from Settings`.

---

### Task 8: Merge and prove it

- [ ] **Step 1:** Merge `ai/hooks` and `ai/usage-ui` into `feat/ai-agents`.
- [ ] **Step 2:** Run all four checks. Expected: all pass.
- [ ] **Step 3:** Add a short section to `docs/HANDOFF.md`: what was built, what is untested live. Commit.
- [ ] **Step 4 (owner only):** Press Connect for one agent at a time, in this order, and check each:

| Agent | Allow runs it | Deny stops it | With Ledge closed |
|---|---|---|---|
| Codex (approve its trust prompt first) | ☐ | ☐ | ☐ terminal asks |
| Copilot | ☐ | ☐ | ☐ terminal asks |
| Antigravity | ☐ | ☐ | ☐ terminal asks |
| Grok, started with `--always-approve` | ☐ | ☐ | ☐ command blocked |

If Grok's Allow still shows a terminal prompt or doesn't run the command, Grok drops to notify-only (spec, option B). Config paths, tool names in the matchers and in Grok's read list all come from each tool's documentation (Antigravity's global path was pieced together from two passages); fix whatever the live check shows to be wrong.

---

## Brief to paste into a second agent (Lane B)

> You are building "Lane B" (tasks 4 to 7) of a feature in the Ledge repository (a macOS app: Swift, plus a React UI in `ui/`).
> Read `docs/superpowers/plans/2026-12-11-multi-agent-usage-approvals.md` on branch `feat/ai-agents`, then the design and
> investigation it links. Task 0 must already be committed. Create your worktree with
> `git worktree add ../ledge-ai-usage-ui -b ai/usage-ui feat/ai-agents` and do tasks 4 to 7 in order, committing after
> each. Follow "Global Constraints" exactly and edit only the paths Lane B owns. Do not push. When all four checks pass,
> report what you built and anything you could not verify.
