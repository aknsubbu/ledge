# KICKOFF PROMPTS — how to start the agents

Index: `../2026-11-26-ledge-mac-app.md`. Run everything from `/Users/anandkumarnuranisubramanian/Dev/ledge` in the **orchestrator session** (the main Claude session you talk to). Agents are launched with the `Agent` tool.

## 0. Dispatch recipe (same for every task)

```
Agent(
  description: "<ID> <short title>",
  subagent_type: "general-purpose",        # reviewers/QA use the types named in the table below
  model: "sonnet" | "haiku",                # from the assignment table (index §4.2)
  isolation: "worktree",                    # every task EXCEPT T0.1 (repo does not exist yet) and the human-gated spikes
  prompt: <TASK PREAMBLE below with <ID>, <TRACK> filled in>
)
```
`<TRACK>` file for each id: `T0.* S* P*` → `W0-foundation-contract-spikes.md`; `U*` → `W1-ui-web.md`; `B* C*` → `W2-backend-system-and-claude.md`; `N*` → `W3-native-mac-services.md`; `I1–I5 Q*` → `W4-integration-polish-release.md`; `P4 L* I6` → `W5-ipad-network-access.md`.

### TASK PREAMBLE (paste, replace `<ID>` and `<TRACK>`)
```
You are implementing task <ID> of the Ledge plan (a native macOS app; wireframe at docs/design/command-centre-v5.html).

1. Read IN FULL: docs/superpowers/plans/2026-11-26-ledge-mac-app.md (the index: global constraints, contract, review focus), the "## <ID>" section of docs/superpowers/plans/2026-11-26-ledge/<TRACK>, AND that track file's final "## Resolutions" section (if any). Precedence when they disagree: index §3 > Resolutions > task body (task bodies may carry an "AMENDED" note; follow it). Ignore all other tasks.
2. Work in your worktree on branch task/<ID>. Edit ONLY the paths in your task's "Owns". Frozen files (Composition.swift, Routes.swift, ui/src/widgets/registry.ts, ui/src/screens/index.ts, Package.swift, anything under contracts/) are off limits.
3. NEVER read or write the real ~/.claude, ~/.ledge, or ~/Library/Application Support/Ledge. Tests use a temp dir via LEDGE_HOME and temp settings files. Do not install any hook anywhere.
4. Follow the task's Steps in order, TDD: write the failing test, RUN it and see it fail, implement, RUN it and see it pass, commit. Run the exact commands given. Do not skip the failing-test step. Do not write more code than the signatures + tests require (YAGNI, DRY).
5. If you need a contract change, a new dependency, or a path outside Owns: STOP. Write docs/spikes/CHANGE-<ID>.md (what, why, proposed schema/diff) and reply "BLOCKED <ID>: <one line>".
6. Commit with conventional commits on your branch only. Do not merge, rebase onto other branches, push, or touch other worktrees.
7. Final reply, max 15 lines: "DONE <ID>" or "BLOCKED <ID>"; files changed; the last 10 lines of each acceptance command's output; any deviation from the plan; contract gaps noticed.
```
**Haiku addendum (append for every haiku task):** `Do exactly what the steps say. If any step is ambiguous or a command fails twice for a reason you can't fix inside Owns, reply BLOCKED instead of guessing.`
**Retry rule:** a haiku task that returns BLOCKED or fails acceptance twice is re-dispatched once as sonnet; a sonnet task that fails twice goes back to the orchestrator.

## 1. Concurrency schedule (max 6 agents at once)

A round starts when the previous round's tasks are **merged and green** (`swift build && swift test && (cd ui && npm test && npm run build) && npm run contract:check`). Tasks within a round touch disjoint files.

| Round | Tasks (model) | Notes |
|---|---|---|
| R1 | **T0.1** (sonnet, no worktree) | Creates the git repo; human clicks the keychain prompts for the dev cert |
| R2 | **T0.2** (you, in the main session) ∥ **S1-prep**, **S3-prep**, **S4**, **S5**, **P2** (sonnet, no worktree, own `spikes/<id>/`) | You review every schema; S1/S3 agents only prepare probes + runbooks |
| ⏸ | **Human**: run S1 runbook (~10 min), S3 runbook (~10 min), S4 grants (~5 clicks), P1 on iPad (~10 min) | Agents tell you the exact commands. Orchestrator then promotes scrubbed fixtures into `contracts/fixtures/` and applies spike decision rules via CHANGE notes |
| R3 | **T0.3** (sonnet), **T0.4** (haiku), **S2** (sonnet, after S1 evidence), **P3** (sonnet), **P1-prep**, **P4-prep** (sonnet; the iPad LAN probe — human runs it with the iPad alongside P1) | T0.3/T0.4 need contract tag `contract-v1` |
| R4 | **U1** (haiku), **B1**, **B2**, **B7** (haiku), **C1**, **L1** (replaces N1 this round; N1 moves to R5) | After T0.3 + T0.4; L1 also needs P4 decisions |
| R5 | **U2**, **U3**, **B3**, **B4**, **C2**, **N1** (N2 moves to R6) | C2 needs C1 + S1; U-tasks need U1 |
| R6 | **U4**, **U5**, **U8** (haiku ×3), **B5**, **B6** (haiku ×2) — then **C3**, **N2** as slots free (cap 6) | C3 needs C2 + S3 |
| R7 | **U6**, **U7**, **U9** (haiku), **U10**, **C4**, **C6**, then **L2**, **L3** (need U1, U10, L1; cap 6) | C4 needs C1 + S3 |
| R8 | **C5**, **C7**, **N3**, **N4**, **N5**, **N6** | C5 needs S2; N5 needs P2 |
| R9 | **I1**, **I2**, **I3**, **I4**, **I5**, **I6** (iPad/LAN e2e + human iPad checklist; needs L1–L3) | Only I1 may edit a frozen file (Composition.swift, constructor injection only) |
| R10 | **Q1** (`gem-browser-tester`), **Q2** (`feature-dev:code-reviewer`), **Q3** (sonnet) | Findings → BLOCKED notes → fix tasks to the owner task's files |
| R11 | **Q4** (haiku → you gate), **Q5** (`gem-documentation-writer`) | **Real hook install = you, in Settings, with the diff preview** |

If you want to go faster, R4–R8 can overlap whenever a task's *Depends* are merged; just keep ≤ 6 live agents and never two live tasks with overlapping Owns.

## 2. Orchestrator checklist per round
1. Dispatch the round's agents in **one message** (parallel `Agent` calls).
2. As each returns `DONE`: `git merge --no-ff task/<ID>` in dependency order; on conflict (should not happen — Owns are disjoint) abort and re-dispatch.
3. Run the full gate command above. Red → fix via the owner task (never patch in the orchestrator unless it is a one-line merge artefact).
4. After each **wave** (not each task): one reviewer pass — `Agent(subagent_type:"feature-dev:code-reviewer", model:"sonnet", prompt: "Review the diff main~N..main for correctness bugs and violations of docs/superpowers/plans/2026-11-26-ledge-mac-app.md Global Constraints and Review Focus. Report only high-confidence findings with file:line.")`.
5. Update the task checklist in each track file (`- [x]`) and tag (`wave-1-done`, …).

## 3. Special prompts

### T0.1 (no worktree; repo does not exist yet)
Use the TASK PREAMBLE but replace step 2 with: `Work directly in /Users/anandkumarnuranisubramanian/Dev/ledge (there is no git repo yet; Step 1 creates it). You own everything you create.` Remind the user at the end: run `scripts/make-dev-cert.sh` yourself if it needs keychain clicks.

### Spikes S1 and S3 (prepare, then hand to the human)
```
You are doing spike <S1|S3> of the Ledge plan. Read docs/superpowers/plans/2026-11-26-ledge-mac-app.md §1.3 and the "## <S1|S3>" section of docs/superpowers/plans/2026-11-26-ledge/W0-foundation-contract-spikes.md.
Do NOT touch the real ~/.claude. Use only spikes/sandbox/ with project-scoped settings.
Phase A (you): build every probe script, the sandbox settings, RUNBOOK.md (copy-paste commands, expected observations, exactly what the human must type into claude) and analyze.py. Test the scripts with synthetic stdin so you know they work before the human runs them.
Phase B: reply "READY-FOR-HUMAN <id>" with the 5-line runbook summary. When the user (via the orchestrator) tells you the runbook has been run, execute analyze.py, write docs/spikes/<id>-*.md (Question → Procedure → Evidence → Answer table → Decision per the plan's decision rule), and place scrubbed fixtures in docs/spikes/<id>-fixtures/ (replace the home dir with /Users/me and prompt text with <prompt>).
Final reply: the decision, in ≤ 10 lines, and whether any CHANGE note is needed.
```
Dispatch S1/S3 with `isolation` **off** (they write only inside `spikes/<id>/`, `docs/spikes/`, and their own settings copy) and **do not run them concurrently with each other's human runbooks**.

### Spikes S2, S4, S5, P2, P3 (autonomous; S2/S4 need one consent click)
```
You are doing spike <ID> of the Ledge plan. Read docs/superpowers/plans/2026-11-26-ledge-mac-app.md and the "## <ID>" section of docs/superpowers/plans/2026-11-26-ledge/W0-foundation-contract-spikes.md.
Never touch the real ~/.claude, never create/modify Shortcuts, never leave state changed (restore volume, brightness, assertions, clipboard). Write code only under spikes/<id>/ and docs/spikes/.
If a step needs a macOS consent prompt (Automation, Accessibility, Screen Recording), run the step, tell the orchestrator exactly which prompt to accept, and wait for confirmation.
Deliverable: docs/spikes/<ID>-*.md with Question → Procedure → Evidence → Answer table → Decision (using the plan's decision rule) plus raw evidence under spikes/<id>/out/. Final reply ≤ 10 lines: the decision and any CHANGE note needed.
```

### T0.2 (you, main session)
Open `W0-…md` § T0.2 and do it yourself; use a sonnet agent only to draft schema files if you want, but review each schema against index §3. Tag `contract-v1` when `swift test --filter LedgeProtoTests && npm run contract:check && npm --prefix ui test` is green. After S1/S3 land, replace the hook/statusline fixtures with the scrubbed real captures and re-run the same three commands.

### Q1 (visual parity)
`subagent_type: "gem-browser-tester"`
```
Task Q1 of the Ledge plan. Read the "## Q1" section of docs/superpowers/plans/2026-11-26-ledge/W4-integration-polish-release.md and docs/design/command-centre-v5.html. Start `npm run dev:mock -- --scenario=default --port=47822` (background) and serve docs/design/command-centre-v5.html on another port. Capture each screen at viewport 1180x820, compare, write docs/qa/visual/** and docs/qa/visual-report.md. Do not edit product code; list each failing screen with the owning U-task and the CSS/markup difference observed.
```

### Q2 (security)
`subagent_type: "feature-dev:code-reviewer"`, model sonnet; prompt = the "## Q2" section text from the track file plus: `Write findings to docs/qa/security-report.md; do not fix code; each finding names severity, file:line, and the owning task id.` Run `gem-reviewer` as a second pass on the installer (C4), shims (C1), approval broker (C2), and auth middleware (T0.3).

## 4. Paste-ready first dispatches (today)

**Message 1 (orchestrator):** dispatch T0.1 alone (no worktree) with the TASK PREAMBLE variant above. Wait for DONE, run the gate command, then `git tag skeleton`.

**Message 2 (orchestrator):** in ONE message launch five agents in parallel — S1-prep, S3-prep, S4, S5, P2 — using the spike prompts above (`model: "sonnet"`, no worktree) — and meanwhile do T0.2 yourself in the main session.

**Message 3 (you, the human):** (iPad: have it on the same Wi-Fi/Sidecar ready for P1 and P4.) When S1-prep and S3-prep report `READY-FOR-HUMAN`, run their runbooks in a **terminal in `spikes/sandbox/`** (about 10 minutes each), accept the S4 permission prompts, and tell the orchestrator "S1 run done", "S3 run done", "S4 granted".

**Message 4 (orchestrator):** apply spike decisions (CHANGE notes), tag `contract-v1`, launch R3.

## 5. What each agent may assume
- The contract (index §3) is true and frozen; fixtures in `contracts/fixtures` are the examples of record.
- `LedgeService` stubs exist for the service they own; `Composition.swift` already lists it.
- `LEDGE_HOME`, `LEDGE_UI_DIR`, `LEDGE_PORT`, `LEDGE_LIVE_TESTS` are the only environment switches.
- Haiku agents are given fixture-driven, permission-free work only; if a haiku task seems to need a TCC prompt or concurrency, that is a plan bug → BLOCKED.
