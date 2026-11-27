# Ledge contract (v1 draft)

Source of truth for every shape that crosses a process boundary: slices, actions, settings, the install plan and the shim ingest protocol (plan index section 3).

```
contracts/
  schema/            JSON Schema 2020-12. Edited by hand. $id = https://ledge.dev/contract/<path>
    slice.json         SliceStatus, SliceName, generic envelope, Snapshot, SliceEvent
    slices/<name>.json one envelope schema per slice (25); data uses additionalProperties:false at every level
    settings.json      settings slice data = on-disk settings file (version 1)
    installplan.json   InstallPlan
    actions.json       properties["<action>"].{request,response} for the 51 actions, plus shared $defs and ActionFailure
    ingest.json        HookIngest, HookReply, StatuslineIngest, HookPayload / StatuslinePayload (additionalProperties:true)
  fixtures/
    slices/<name>/<variant>.json          validates against slices/<name>.json
    actions/<action>.{request,response}.json
    hooks/<Event>.json                    HookIngest body (see decisions)
    hooks/PermissionRequest.reply.{allow,deny,none}.json    HookReply
    statusline/{full,no-rate-limits,null-context,spend-limit}.json   raw statusline stdin
    envelopes/{Snapshot,SliceEvent,ActionFailure.<code>}.json        GET /api/snapshot, SSE slice event, failed action
  negative/            same layout as fixtures/ plus a tag (e.g. actions/settings.set.request.no-lan.json): each file MUST be rejected by its schema
Sources/LedgeProto/  Swift Codable types      Tests/LedgeProtoTests/  fixtures decode, re-encode, canonical compare
ui/src/contract/     types.ts + fixtures.ts (both GENERATED), index.ts, contract.test.ts
scripts/contract-check.mjs   validation + completeness + staleness check, and the generator
```

## Commands

| command | does |
|---|---|
| `npm run contract:check` | runs the checks below, then `tsc -b --noEmit` in `ui/` (this is what type-checks every `satisfies` fixture, so it is part of the done-gate). ajv-validates every fixture against its schema (a fixture with no schema fails), checks completeness (25 slices, ok + non-ok each, required variants, 51 actions with request and response, 7 hook events + 3 replies, 4 statusline files), checks hook `event` equals `payload.hook_event_name`, and fails if `ui/src/contract/{types,fixtures}.ts` are stale. It also fails on any non-JSON file under `fixtures/` or `negative/` (allow-list: `README.md`, `.gitkeep`, `.DS_Store`), requires every `negative/` file to be rejected, and requires a non-ok fixture's `status` to equal its file name |
| `npm run contract:types` | regenerates `ui/src/contract/types.ts` (json-schema-to-typescript, one bundle) and `fixtures.ts` (fixtures embedded as literals with `satisfies <GeneratedType>`, so `npm --prefix ui run build` type-checks every fixture) |
| `swift test --filter LedgeProtoTests` | every fixture decodes into its Swift type and re-encodes to the same canonical JSON |
| `npm test` (root) | `npm --prefix ui test`, then `scripts/contract-check.mjs --selftest`: mutates temp copies of `contracts/` (stray file, bad enum, missing fixture, status/name mismatch, a negative that validates) and asserts the checker rejects each |
| `npm --prefix ui test` | ajv re-validates all fixtures in the browser test env and checks `fixtures.ts` equals the JSON on disk |

The script resolves `ajv`, `ajv-formats` and `json-schema-to-typescript` from `ui/node_modules` (`npm --prefix ui install` once).

## Change protocol (plan index section 6.4)

No agent edits `contracts/**` after T0.2. An agent that needs a change stops, writes `docs/spikes/CHANGE-<id>.md` (what, why, proposed schema diff, fixtures) and reports `BLOCKED <id>`. The orchestrator edits, in one commit: schema, fixtures, `Sources/LedgeProto`, then runs `npm run contract:types`, and re-dispatches. Never edit `types.ts` / `fixtures.ts` by hand.

## Conventions

- Time: every `*At`, `start`, `end`, `due`, `resetsAt`, `at` is unix seconds (`Int`); hook ingest `ts` is unix nanoseconds.
- Slice envelope: `data` is present when `status` is `ok` and absent otherwise (checked by `contract:check`).
- `GET /api/snapshot` = `Snapshot`, SSE `slice` event data = `SliceEvent`.
- Failed actions are always `ActionFailure` `{ok:false,error:{code,message}}`; codes `notFound, invalidState, denied, unavailable, unsupported, badRequest, internal`.
- `POST /api/session` (index 3.7): bearer token from the URL fragment, empty body, `204` plus `Set-Cookie: ledge_token=<token>; HttpOnly; SameSite=Strict; Path=/`. It carries no JSON, so it has no schema.
- Unknown enum values: Swift decodes `terminal` and `notification_type` to `.unknown`.
- **Real captures** (2026-11-26, spikes S1 `docs/spikes/S1-permission-request.md` and S3 `docs/spikes/S3-statusline-rate-limits.md`, Claude Code 2.1.332): `hooks/{SessionStart,UserPromptSubmit,PreToolUse,PermissionRequest,Notification,Stop,SessionEnd}.json` wrap the scrubbed S1 stdin payloads as `HookIngest` bodies (`Notification` is the real `permission_prompt`; `claudePid`, `tty`, `termProgram`, `ts` are plausible, not captured: S1 ran under a pty launcher). `statusline/{full,first-render,null-context,shape2-*,shape3-*,shape4-*}.json` are scrubbed S3 captures (raw stdin, not wrapped); `no-rate-limits`, `spend-limit` and `seven-day-only` are synthetic, derived from `full` by deleting/adding a key. Scrub: home to `/Users/me`, prompts to `<prompt>`, session and prompt ids to fixed fake UUIDs. Still synthetic or missing: `permission_suggestions`, `idle_prompt`/`elicitation_dialog` Notification, `agent_id` subagent payloads, `spend_limit` (never observed). Hook `ts` is a multiple of 256 ns so it is exact as a double.

## Decisions made while drafting

1. **Hook fixtures are `HookIngest` bodies**, not raw stdin: `{v,event,payload,claudePid,tty,termProgram,tmux,ts}`. When promoting S1 captures, wrap the raw stdin as `payload`. `hooks/PermissionRequest.reply.*` are `HookReply`. TS access: `fixtures.hooks[<Event>]` and `fixtures.hookReplies.{allow,deny,none}`. `HookIngest.event` is a free string (new hook events must not break the shim); `payload` requires only `session_id` and `hook_event_name`.
2. **Statusline fixtures are the raw stdin JSON** (`StatuslinePayload`). `spend_limit` has no documented shape; it reuses the window shape `{used_percentage, resets_at}`. Every statusline number may be `null`. Swift keeps the raw JSON as `JSONValue` and offers `StatuslineIngest.decodedPayload()` for the typed view.
3. **`appinfo.client` is required in the schema but optional in Swift** (`AppInfoSlice.client`): `AuthPolicy.filter` injects it per listener (`LoopbackAuth.filter` injects `{kind:"window"}`, `PairedDeviceAuth.filter` the lan kind and scope); the producing service leaves it nil.
4. **`settings`: `scanRoots`, `repoOpener`, `lan` are optional in the schema** so LAN-redacted views (index 3.8) validate; `SettingsSlice` decodes those three leniently (defaults) and stays non-optional for services. Everything else is required. `SettingsSlice.defaults` holds the 3.7 defaults. **`settings.set` is stricter:** its request schema (`allOf` settings + `required:[scanRoots,repoOpener,lan]`) and Swift `SettingsSetParams` require all three, because a redacted view echoed back must never wipe `lan.blockedActions`. **B7 MUST reject `settings.set` with `badRequest` when any of the three is absent** (decoding `SettingsSetParams` throws `keyNotFound`). Negative fixtures `negative/actions/settings.set.request.no-{lan,scanRoots,repoOpener}.json` pin this.
5. **`lan` slice: only `enabled` is required**, because LAN clients receive just `{enabled}`.
6. **media:** `repeat` is `"off"|"all"|"one"`; `artworkRev` is a string matching the asset id pattern; `elapsed`/`duration` are seconds as doubles. CHANGE-P2 applied: optional `can:{next,prev,shuffle,repeat}`, fixture `media/browser-no-can`.
7. **`layout.set` / `settings.set` request = the slice data value** (not an envelope). `layout.placed` values are `[x,y,w,h]` integer arrays; widget keys are not enumerated.
8. **`mode.apply` result items carry `error?: {code,message}`** (an `ActionErrorBody`), not a bare string, so no information is lost.
9. **Action requests use `additionalProperties:false`** (typos fail validation); responses are `{ok:true}` (shared `OkResponse`, `data` forbidden) or `{ok:true,data:<Result>}` where `data` is REQUIRED for every result-bearing action except `claude.newSession`. `ActionRouter` omits `data` when a handler returns `{}` (`Data("{}")` means success without result). Swift `ActionSuccess<R>`: `EmptyResult` never encodes or accepts `data`; other results require it (marker `ActionResultOptionalData` for `ClaudeNewSessionResult`). Swift: `ActionSuccess<R>`, `ActionFailure`, `ActionErrorCode` (not `ErrorCode`, so T0.3's `LedgeError` can keep that name). `claude.interrupt` and `claude.focusTerminal` share `SessionIdParams`; per-action Swift typealiases exist for all shared shapes.
10. **`claude.inject.text`** is `minLength 1`, `maxLength 2000`, no CR/LF. `settings.promptTemplates[].text` has the same single-line pattern.
11. **Number types:** percentages (`cpu.pct`, `contextPct`, `usedPct`) are doubles 0 to 100; `power.percent` is an integer; window geometry and `screen` are doubles; ids and pids are integers. `windows.snap.rect` and `audio`/`display` values are 0 to 1.
12. **`timer/ok` duplicates `timer/running`** so every slice has an `ok` fixture; `idle`, `running`, `paused`, `done` are the semantic ones. Extra variants beyond the required set exist for UI states (`empty`, `no-battery`, `external`, `unsupported`, `lan-view`, `pressured`, ...).
13. **Fixture JSON numbers stay below 2^53 except hook `ts` (unix ns)**: real captures are not whole seconds, so the fixture values are multiples of 256 ns (exact as doubles) and the UI must still not do arithmetic on `ts`.
14. **`usage` has two "no data" forms.** `usage/none` (status ok, `source:"none"`) is what C3 publishes for "no statusline seen yet"; `usage/unavailable` is only for read/IO errors.
15. **Ownership pins:** `AnySliceEnvelope` is owned by LedgeCore (T0.3), not LedgeProto. T0.3 pins `typealias ErrorCode = ActionErrorCode` in LedgeCore (LedgeProto deliberately has no `ErrorCode`).
16. **The `data` presence rule** (ok has `data`, non-ok omits it) is enforced by `contract:check` only; it is not in the schemas and consumers must not rely on it (a non-ok slice may in future carry last-known data).
17. **TS generation:** one bundled `types.ts` (type names are the schema `title`s, e.g. `SystemSliceEnvelope`, `ClaudeDecideParams`); a repo-root `contract:types` script lives inside `scripts/contract-check.mjs --generate` so the owned-file list stays unchanged.

## Known gaps (for the orchestrator)

- Redaction rules of index 3.8 beyond `settings` and `lan` (`Session.cwd` and `Approval.cwd` as basename for LAN clients, `permissions`) cannot be expressed in the schemas; there is no fixture for a redacted `claude` or `settings` slice.
- `POST /lan/pair` request/response bodies and the `X-Ledge-Bearer` fallback are pinned by L1 and not in this contract.
- Per-event hook payload fields are listed as optional hints only (S1 captures now exist, so required fields per event could be pinned).
- `modes[].actions[].params` is a JSON object (Swift `JSONValue`); its keys are not validated against the target action's request schema.
