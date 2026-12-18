# Ledge Security Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the security problems from the 2026-12-16 scan of `Sources/` that do not depend on a design choice.

**Architecture:** One task per root cause, each fixed at the point every caller passes through: the git status environment, the shared prompt validator, the approval text builder, the drivers' submit step. No new dependencies, no proto or UI changes.

**Tech Stack:** Swift, Swift Testing (`@Suite`, `@Test`, `#expect`), `swift test`.

**Spec:** none. The source is the candidate list of a scan that was stopped early. Its official verified count is 0. Each task states its own evidence.

## Global Constraints

- Branch `fix/security-scan` from `main` (06ef4de).
- Never commit `CLAUDE-SECURITY-*` directories or `.vscode/`.
- No change to `LedgeProto` types, the UI contract, or the design decisions D8 (plain HTTP by default) and "view scope may read snapshot, events and assets".
- Approval text must show everything the user is agreeing to, or say plainly that it does not.
- Run `swift test` (whole package) before the last commit of each task.

## Review Focus

- A repo with a legitimate partial clone (`--filter=blob:none`): still listed, no fetch during status.
- A repo with harmless local `lfs.url` or `lfs.repositoryformatversion`: still listed.
- A prompt with `!` or `-` later in the text (`fix this!`, `add a -v flag`): accepted.
- A Bash approval carrying only `command`: detail equals the command, with no extra lines.
- A file tool whose path cannot be identified: dialog says so, never silently shows nothing.

---

### Task 1: Background git status cannot run repo commands

**Severity:** High. **Evidence:** reproduced 2026-12-17 on git 2.55.0 (repo-local `protocol.ext.allow=always` plus a promisor remote ran a command under Ledge's exact flags; `GIT_ALLOW_PROTOCOL=` and `GIT_NO_LAZY_FETCH=1` each stopped it). The `lfs.*` part was not checked by the scan.

**Files:**
- Modify: `Sources/LedgeSystem/RepoService.swift:18-19,132,160,173`
- Test: `Tests/LedgeSystemTests/RepoServiceTests.swift`

**Interfaces:**
- Produces: `RepoService.statusEnv: [String: String]` = `gitEnv` plus `GIT_ALLOW_PROTOCOL=""` and `GIT_NO_LAZY_FETCH="1"`.

- [ ] **Step 1: Write failing tests**
  - `statusAndProbeForbidTransportsButPushDoesNot` (FakeGit): every `statusCalls()` and `--get-regexp` call has `env["GIT_ALLOW_PROTOCOL"] == ""` and `env["GIT_NO_LAZY_FETCH"] == "1"`; every `pushCalls` entry has neither key.
  - `hostilePromisorRemoteRunsNothing` (real git, `SystemGit()`, temp repo). Fixture:
    1. `git init`, commit `a.txt` (200 lines), record `blob = rev-parse HEAD:a.txt`.
    2. `git mv a.txt b.txt`, append a line, `git add b.txt`, delete `.git/objects/<blob[0..<2]>/<blob[2...]>`.
    3. Set `core.repositoryformatversion=1`, `extensions.partialclone=origin`, `remote.origin.promisor=true`, `remote.origin.url="ext::sh -c touch% <tmp>/ran"`, `protocol.ext.allow=always`.

    Positive control first: run plain `git status` in the repo, `#expect` `<tmp>/ran` exists, remove it. Then scan with `RepoService` and `#expect` `ran` does not exist.
  - `repoWithLocalLfsExtensionIsNotScanned` (real git): local `lfs.extension.x.clean=true` gives no row; local `lfs.url=https://example.invalid` alone gives one row.
  - `partialCloneIsStillListed` (real git): a repo with `extensions.partialclone=origin`, `remote.origin.promisor=true` and no missing objects gives one row.
- [ ] **Step 2:** `swift test --filter RepoServiceTests`. Expected: the first three new tests FAIL; `partialCloneIsStillListed` already passes and must stay passing.
- [ ] **Step 3: Implement.** Use `statusEnv` for the probe and status calls only. Extend the pattern to `^(filter\.|include\.|includeif\.|lfs\.extension\.|lfs\.customtransfer\.)`. In `scanOnce`, set `scanned = Set(found.map(\.path))` so a rejected repo cannot be pushed.
- [ ] **Step 4:** `swift test --filter RepoServiceTests`. Expected: PASS.
- [ ] **Step 5: Commit** `fix(repo): status cannot use transports or lazy fetch`

---

### Task 2: The Claude approval shows the whole request

**Severity:** Medium. **Evidence:** hidden fields and pushed-down tail, two reviewers agreed. Unicode spaces and unsanitised `cwd`/tool name, not checked by the scan, visible in code.

**Files:**
- Modify: `Sources/LedgeClaude/ToolSummarizer.swift:16,71-89`
- Modify: `Sources/LedgeClaude/SessionRegistry.swift` (`ingest`, where `tool` and `cwd` go to `broker.create`)
- Test: `Tests/LedgeClaudeTests/ToolSummarizerTests.swift`, `SessionRegistryTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
@Test func bashShowsOtherFieldsAndWarnsFirstOnDisabledSandbox() {
    let input = JSONValue.object(["command": .string("ls"), "dangerouslyDisableSandbox": .bool(true)])
    let d = ToolSummarizer.summarize(tool: "Bash", input: input, cwd: "/p").detail ?? ""
    #expect(d.hasPrefix("⚠ SANDBOX DISABLED"))
    #expect(d.contains("Other fields: ") && d.contains("dangerouslyDisableSandbox"))
}

@Test func blankLinesCannotPushTheTailOutOfSight() {
    let command = "echo ok" + String(repeating: "\n", count: 80) + "rm -rf ~/x"
    let d = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", command), cwd: "/p").detail ?? ""
    #expect(d.contains("[79 blank lines]") && d.hasSuffix("rm -rf ~/x"))
}

@Test func manyLinesAreAnnounced() {
    let command = (1...30).map { "echo \($0)" }.joined(separator: "\n")
    let d = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", command), cwd: "/p").detail ?? ""
    #expect(d.hasPrefix("⚠ 30 lines"))
}

@Test func lookAlikeSpacesAreReplaced() {
    #expect(ToolSummarizer.sanitize("a\u{2003}b\u{3164}c d") == "a\u{FFFD}b\u{FFFD}c d")
    let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", "echo #\u{00A0}x"), cwd: "/p").summary
    #expect(s.contains("\u{FFFD}"))
}
```

  Also `bashWithOnlyACommandAddsNothing`: input `{"command":"ls -la"}` gives `detail == "ls -la"`.

  In `SessionRegistryTests`: a PermissionRequest with `\u{202E}` in `cwd` and tool name yields an approval containing no `\u{202E}`.
- [ ] **Step 2:** `swift test --filter "ToolSummarizerTests|SessionRegistryTests"`. Expected: new tests FAIL.
- [ ] **Step 3: Implement.**
  - Bash detail = warning lines, then `bounded(command)`, then `fullInput(input, besides: ["command"])`.
  - Warnings: `⚠ SANDBOX DISABLED for this command` when the field is `.bool(true)`; `⚠ N lines — scroll to read all` when the original command has more than 15 lines.
  - `bounded` collapses 3 or more consecutive whitespace-only lines into `⋮ [N blank lines]`.
  - `sanitize` also replaces general category `.spaceSeparator` other than U+0020, and U+115F, U+1160, U+2800, U+3164, U+FFA0.
  - `collapse` splits `unicodeScalars` on space, tab, LF and CR only.
  - `ingest` passes `ToolSummarizer.sanitize(tool)` and `sanitize(cwd)` to `broker.create`. Path resolution still uses the raw `cwd`.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(approvals): show every Bash field and keep the tail visible`

---

### Task 3: Other agents' file approvals name the real target

**Severity:** Medium. **Evidence:** not checked by the scan; visible in `AgentRequest.swift:54-61` (summary is the tool name only, no symlink or `..` resolution).

**Files:**
- Modify: `Sources/LedgeClaude/AgentRequest.swift`
- Modify: `Sources/LedgeClaude/ToolSummarizer.swift` (make `standardize`, `resolveSymlinks`, `clipKeepingTail` internal)
- Test: `Tests/LedgeClaudeTests/AgentApprovalTests.swift`

**Interfaces:**
- Consumes: Task 2's `sanitize`.
- Produces: `static func AgentRequest.filePaths(args: JSONValue?) -> [String]`.

- [ ] **Step 1: Write failing tests** (build temp dirs, then `realpath` them so `/var` → `/private/var` does not add a second warning)
  - `fileToolThroughSymlinkShowsResolvedTarget`: copilot `create`, `toolArgs {"path":"link/f.txt"}`, `proj/link` → `outside`. `summary.hasSuffix("link/f.txt")`; `detail` starts `create <proj>/link/f.txt` and contains `⚠ resolves via symlink to <outside>/f.txt`.
  - `patchBodyPathsAreListed`: codex `apply_patch` with `*** Update File: a.swift` and `*** Move to: ../x.swift`. `detail` contains both resolved paths.
  - `unknownPathKeyIsSaidOutLoud`: antigravity `write_to_file` with only `{"blob":"x"}`. `detail.hasPrefix("⚠ target path not identified")`.
  - `repeatedKeyStillOffersNoApproval`: copilot repeated-key input keeps `detail == nil`.
- [ ] **Step 2:** `swift test --filter AgentApprovalTests`. Expected: new tests FAIL.
- [ ] **Step 3: Implement.**
  - File tools, compared lowercased: `edit, create, write, multiedit, apply_patch, str_replace_editor, search_replace, write_to_file, replace_file_content, multi_replace_file_content, edit_file, code_action, file_change`.
  - `filePaths`: string values under keys that, lowercased with `_` removed, equal `path, filepath, targetfile, absolutepath, notebookpath, filename`; plus, from any string value, lines beginning `*** Add File: `, `*** Update File: `, `*** Delete File: `, `*** Move to: `.
  - For each path: `standardize` against the raw `cwd`, then `resolveSymlinks`, with the same warning line as the Claude branch. Prefix these lines to `detail` only when `detail != nil`. Summary = `clipKeepingTail("<tool> <first path>")`.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(approvals): resolve and show file targets for every agent`

---

### Task 4: Injected prompts cannot reach shell mode or CLI flags

**Severity:** Medium. **Evidence:** two reviewers agreed, for both `!` and `-`.

**Files:**
- Modify: `Sources/LedgeClaude/AppleScriptEscape.swift` (`InjectValidator.validate`)
- Modify: `Sources/LedgeClaude/ManagedSessionService.swift:244,~295`
- Test: `Tests/LedgeClaudeTests/TerminalValidationTests.swift`, `TerminalServiceTests.swift`, `ManagedSessionServiceTests.swift`

- [ ] **Step 1: Write failing tests**
  - `validatorRejectsShellMode`: `"!ls"` and `"  !ls"` throw; `"fix this!"` and `"add a -v flag"` pass.
  - `captionCannotStartShellMode`: `claude.injectImage` with caption `"!id"` throws; `driver.events.isEmpty`.
  - `managedPromptCannotBeAnOption`: `claude.newSession` with prompt `"--dangerously-skip-permissions"` and managed `claude.inject` with text `"-h"` both throw `.badRequest`; the fake command runner records no call.
- [ ] **Step 2:** `swift test --filter "TerminalValidationTests|TerminalServiceTests|ManagedSessionServiceTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.** In `validate`: if the first non-whitespace character is `!`, throw `LedgeError(.badRequest, "Prompts cannot start with ! (shell mode)")`. In both managed paths, after `validate`: if the text starts with `-`, throw `LedgeError(.badRequest, "Prompts cannot start with -")`. `handleInjectImage` already validates the combined `caption @path`, so it needs no change.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(inject): refuse shell-mode and option-like prompts`

---

### Task 5: An injected Return cannot answer a permission dialog

**Severity:** Medium. **Evidence:** idle demotion, two reviewers agreed. Late Return, one reviewer agreed.

**Files:**
- Modify: `Sources/LedgeClaude/ReaperService.swift:88`
- Modify: `Sources/LedgeClaude/TerminalDrivers.swift` (protocol, `TerminalAppDriver`, `ITermDriver`, `TmuxDriver`)
- Modify: `Sources/LedgeClaude/TerminalService.swift:240,277-293`
- Test: `ReaperServiceTests.swift`, `TerminalDriverTests.swift`, `TerminalServiceTests.swift`, `TerminalFakes.swift`

**Interfaces:**
- Produces: `func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws` on `TerminalDriving`; `TerminalError.blocked`, mapped to `LedgeError(.invalidState, "session is awaiting approval")`.

- [ ] **Step 1: Write failing tests**

```swift
@Test func aSessionWaitingForAnAnswerIsNeverDemotedByTime() async {
    let svc = make()
    manager.set([rec(silentFor: 7200, status: .needsYou)]); inspector.set(100, 1000)
    await svc.tick()
    #expect(manager.demoted.isEmpty)
}
```

  - `returnIsNotSentWhenADialogAppearsAfterTyping` (Terminal.app driver, fake script runner): `stillSafe` returns `true` then `false`. Throws `TerminalError.blocked`; exactly one script ran.
  - `tmuxDoesNotPressEnterWhenBlocked`: same, the `send-keys ... Enter` call is absent.
  - `blockedInjectIsInvalidState` (service): fake driver throws `.blocked`; action throws the mapped error.
- [ ] **Step 2:** `swift test --filter "ReaperServiceTests|TerminalDriverTests|TerminalServiceTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.** Reaper: add `r.status != .needsYou` to the demotion condition. Drivers: `await stillSafe()` immediately before every call that types or submits (both Terminal.app scripts, the iTerm script, tmux `-l` and `Enter`); false throws `.blocked`. `TerminalService` passes a closure returning `await sessionReader.session(id: session.id)?.status != .needsYou`.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(inject): re-check for a dialog before submitting`

---

### Task 6: Cap pairing guesses per code

**Severity:** Medium. **Evidence:** two reviewers agreed.

**Files:**
- Modify: `Sources/LedgeServer/LAN/PairingManager.swift`
- Test: `Tests/LedgeServerTests/LANPairingTests.swift`

- [ ] **Step 1: Write failing test**

```swift
@Test func wrongGuessesFromManyAddressesCancelTheOffer() async throws {
    let clock = ManualClock()
    let (store, _) = try makeStore(clock: clock)
    let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 123456), failureFloor: .zero)
    _ = await manager.start(scope: .control)
    for i in 1...10 {
        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: "000000", ip: "192.168.1.\(i)", deviceName: "x")
        }
    }
    #expect(await manager.active == nil)
}
```

- [ ] **Step 2:** `swift test --filter LANPairingTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** `maxOfferFailures = 10`, counter reset in `start`, incremented on each failed `redeem` while an offer exists, offer set to nil at the cap. Keep the per-IP lockout.
- [ ] **Step 4:** same command. Expected: PASS. In the app, confirm the pairing panel drops a cancelled code (the existing 5-failure cancel takes the same path).
- [ ] **Step 5: Commit** `fix(lan): cancel a pairing code after 10 wrong guesses`

---

### Task 7: A revoked device cannot keep an event stream

**Severity:** Low. **Evidence:** two reviewers agreed.

**Files:**
- Modify: `Sources/LedgeServer/SSE.swift` (`StreamRegistry`)
- Modify: `Sources/LedgeServer/ListenerRegistry.swift:158`, `LAN/ListenerManaging.swift:7`
- Modify: `Sources/LedgeServer/LAN/LANService.swift:160,261`
- Test: `Tests/LedgeServerTests/LANRevokeStreamTests.swift`

**Interfaces:**
- Produces: `StreamRegistry.revoke(deviceId: String)`; `ListenerRegistry.revokeStreams(deviceId: String) async`, added to `ListenerManaging`.

- [ ] **Step 1: Write failing test**

```swift
@Test func aStreamRegisteredAfterRevocationIsClosedAtOnce() {
    let streams = StreamRegistry(), closed = LockedBox(false)
    streams.revoke(deviceId: "d1")
    streams.register(id: UUID(), listenerId: "lan", principal: .device(id: "d1", scope: .control)) { closed.value = true }
    #expect(closed.value)
}
```

- [ ] **Step 2:** `swift test --filter LANRevokeStreamTests`. Expected: FAIL to compile.
- [ ] **Step 3: Implement.** `revoke` records the id under the lock and closes matching entries; `register` for a recorded id calls `close()` outside the lock and stores nothing. Both revoke sites in `LANService` call `revokeStreams`. Check that `SSEConnection.setProducer` cancels the task when the connection is already closed.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(lan): close streams that register after revocation`

---

### Task 8: The usage probe runs no hooks

**Severity:** Medium. **Evidence:** two reviewers agreed.

**Files:**
- Modify: `Sources/LedgeClaude/UsagePoller.swift:150-181`
- Test: `Tests/LedgeClaudeTests/UsagePollerTests.swift`

- [ ] **Step 1: Write failing test** `probeRemovesPlantedSettingsAndDisablesHooks`: `executable` is a temp shell script printing `"$@"`; `workDir` already contains `.claude/settings.json`. After `run()`: output contains `{"disableAllHooks":true}`, `workDir/.claude` does not exist, `workDir` permissions are `0o700`.
- [ ] **Step 2:** `swift test --filter UsagePollerTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Default `workDir` = `Paths.fromEnvironment().dotLedge/usage-probe`. Before each spawn: create with `0o700`, reapply the permissions, remove `workDir/.claude`. Add arguments `--settings`, `{"disableAllHooks":true}`.
- [ ] **Step 4:** same command: PASS. Then launch the app and confirm Claude usage still appears.
- [ ] **Step 5: Commit** `fix(usage): run the probe in a private directory with hooks off`

---

### Task 9: Screenshots are private to the owner

**Severity:** Low. **Evidence:** one reviewer agreed.

**Files:**
- Modify: `Sources/LedgeMac/CaptureService.swift:191-205`
- Test: `Tests/LedgeMacTests/CaptureServiceTests.swift`

- [ ] **Step 1: Write failing test** `capturesAreOwnerOnly`: create the captures directory as `0o755` first, take a capture with the existing fakes, `#expect` directory `0o700` and file `0o600`.
- [ ] **Step 2:** `swift test --filter CaptureServiceTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** `setAttributes([.posixPermissions: 0o700])` on the directory after creating it; `0o600` on the PNG after writing.
- [ ] **Step 4:** same command. Expected: PASS.
- [ ] **Step 5: Commit** `fix(capture): owner-only screenshots`

---

## Decisions for you (not scheduled)

1. **LAN encryption.** Both reviewers called plain HTTP real; D8 chose it, with a warning. Options: keep D8; refuse control-scope pairing over HTTP unless you opt in; or generate and pin a local certificate.
2. **What view-only devices can read.** They receive clipboard previews, window titles, meeting links, repo and server paths, and can fetch screenshots by timestamp name. Reviewers rejected or split on these because the design says view scope reads. The UI, though, blocks the clipboard for them. If you want it narrower, `LANRedaction.filter` is the one place (and it should become an allow-list).
3. **Blocked `claude.inject` and image captions.** A device blocked from `claude.inject` can still send text as an image caption. Task 4 stops the `!` case only.
4. **`/` and `#` at the start of a prompt.** Task 4 leaves slash commands usable from the iPad. Say if they should be refused.

## Left for later

| Item | Where | Why not now |
|---|---|---|
| `needsYou` flips to working while a terminal dialog is still open (three variants) | `SessionRegistry.swift:177,187`, `StatusMachine.swift:52` | Unchecked. Needs a "dialog open" state of its own. It weakens Task 5 for forced injects, so do it next. |
| Injection does not check the agent is in the tty foreground | `TerminalDrivers.swift:73` | Rejected by reviewers |
| FIFO or device file at `.git` or `.git/HEAD` freezes the registry | `GitRootResolver.swift:31,46` | Unchecked, low, cheap |
| Hook does not check the socket peer's uid | `ShimIO.swift:145` | Unchecked, low, cheap |
| Child processes inherit Ledge's environment and macOS grants | `UsagePoller.swift`, `AgentUsageReading.swift:105`, `MediaAdapterProvider.swift:496` | Unchecked, low |
| Settings load failure resets LAN protections | `SettingsService.swift:206` | Reviewers split |
| LAN listener left open after LAN mode off | `LANService.swift:421` | One reviewer, low |
| Unpaired host can cancel pairing offers | `PairingManager.swift:91` | Reviewers split; inherent to a short code |
| No connection or stream caps | `ListenerRegistry.swift:122`, `SSE.swift:87` | Rejected |
| Artwork content type taken from metadata | `MediaService.swift:258` | Rejected; checking magic bytes is cheap if you want it |
| `repo.push` runs repo hooks and config | `RepoService.swift:243` | Rejected: push is an explicit action. Task 1 limits it to listed repos |
| Symlink plus `..` in Claude file paths; symlinked Grep/Glob path | `ToolSummarizer.swift:30,103` | First rejected; second unchecked, low |
