# W1 — UI (Vite + React 19 + TS strict + Zustand + Vitest)

Index: `../2026-11-26-ledge-mac-app.md` (read first; constraints, contract §3 and Review Focus apply to every task). Tasks: **U1 → {U2…U10}** (U2–U10 parallel, each only after U1 is merged).

**How these tasks run**
1. All UI work runs against `npm run dev:mock -- --scenario=default --port=47822` (T0.4) and Vitest; no Swift, no real backend, no Xcode needed.
2. Tests import fixtures only through `ui/src/contract/fixtures.ts` and render through the U1 harness (`ui/src/test/harness.tsx`); no test opens a socket or `fetch`es a live server.
3. Port the wireframe by reusing its class names and ids (`#home #claude #dev #mac .w .l .m .mid .bar .chip …`); no CSS-in-JS. Rules for additions go in the owning task's own `*.css` inside its folder, never in `ui/src/styles/**`.
4. Screen modules default-export a component that renders its own `<section id="<name>" className="on">`; widget modules named-export `{Component, defaultRect, minSize, go?}` and render only the inner content (the frame, remove and resize handles belong to U2).
5. Per task: branch `task/<id>`, commit per step group (`feat(ui): …`), report `DONE <id>` with the tail of `npm --prefix ui test -- --run` and `npm --prefix ui run build`. Frozen after U1: `ui/src/widgets/{registry.ts,types.ts}`, `ui/src/screens/index.ts`.
6. Missing data renders `—` and never `0`; every slice read goes through `useSlice` + `StatusGate`; every click that mutates goes through `act`.

---

## U1 — UI foundation (tokens, shell, nav, fit, store, gate, registries)

> **AMENDED — (iPad/LAN, second amendment) also: add `@resvg/resvg-js` to `ui/package.json` devDependencies (L3's icon script); store exposes `resync()` (snapshot refetch + SSE reopen) used by L3's `<PwaRuntime/>`, which `App.tsx` mounts; `Fit.tsx` uses `useStageViewport()` from `ui/src/lib/pwa/viewport.ts` (stub returning `{width: innerWidth, height: innerHeight}` until L3); `main.tsx` has the `/pair` branch; U10's `settings/index.tsx` renders `<IPadAccess/>`.**

> **AMENDED — (iPad/LAN) `ui/index.html` includes `viewport-fit=cover`, `apple-mobile-web-app-capable`, `apple-mobile-web-app-status-bar-style=black`, manifest and apple-touch-icon links (assets come from L3); `App.tsx` renders `screens/pair/Pair` (lazy) when `location.pathname === '/pair'` BEFORE initialising the store/auth; create stub files `ui/src/screens/settings/ipad/IPadAccess.tsx` and `ui/src/screens/pair/Pair.tsx` (L2 overwrites them); stage viewport comes from `visualViewport` (hook `useStageViewport`, L3 refines); export `refreshSnapshot()` from the store (L3's resume hook calls it before reopening SSE); `useClient()` from `appinfo.client` and `useCanAct()` (false when scope is `view`); `act()` maps 403 `denied` to the toast "View-only device".**
**Wave** 1 · **Depends** T0.3, T0.4 · **Model** haiku · **Owns** `ui/src/styles/**`, `ui/src/app/**`, `ui/src/store/**`, `ui/src/lib/{format,throttle,keys}*`, `ui/src/components/{StatusGate,PermissionPrompt,Toast,ConfirmDialog}*`, `ui/src/test/**`, `ui/src/widgets/{registry.ts,types.ts}` and placeholder `ui/src/widgets/<key>/index.tsx`, `ui/src/screens/index.ts` and placeholder `ui/src/screens/<name>/index.tsx`, placeholders `ui/src/components/{approval/ApprovalModal,media/MiniBar,media/Sheet}.tsx`, `ui/src/main.tsx`, `ui/package.json` (dev deps only), `ui/vite.config.ts`

**Files — Create:** `styles/{wireframe.css,tokens.css,tokens.ts,app.css,wireframe.css.test.ts}`; `app/{App,Nav,Fit}.tsx`, `app/fit.ts`; `store/{store,api,sse,types,ui}.ts`; `lib/{format,throttle,keys}.ts`; `components/*` above; `test/{setup.ts,harness.tsx}`; registries; placeholders (each placeholder exports the minimal valid shape, e.g. `Component = () => null`, so the lazy imports resolve; the owning task overwrites it).

**Interfaces — Consumes:** generated types `ui/src/contract/types.ts`, `fixtures.ts`, HTTP surface index §3.1/§3.3, `#token=` hand-off (T0.3 step 4). **Produces:**
```ts
// store/types.ts — the only file that imports generated type names
export type SliceName = 'system'|'procs'|'servers'|'repos'|'claude'|'usage'|'calendar'|'reminders'|'weather'|'power'|'media'|'audio'|'display'|'focus'|'windows'|'clipboard'|'camera'|'permissions'|'layout'|'settings'|'modes'|'note'|'appinfo'
export type SliceData<K extends SliceName>   // maps to the generated data type
export type SliceState<K extends SliceName> = { status:'ok'|'loading'|'denied'|'unavailable'|'error'; message?:string; data?:SliceData<K>; stale:boolean; updatedAt?:number }
export type ActionResult = { ok:true; data?:unknown } | { ok:false; error:{ code:string; message:string } }
// store/store.ts
export function useSlice<K extends SliceName>(name:K): SliceState<K>        // absent from snapshot => status 'loading'
export function act(name:string, params?:unknown, opts?:{silent?:boolean}): Promise<ActionResult>   // !ok => toast(error.message) unless silent; network failure => {ok:false,error:{code:'unavailable',message:"Can't reach Ledge"}}
export function toast(msg:string): void                                      // shows #toast for 1300 ms
// store/ui.ts: useUi(): { screen:ScreenName; go(s:ScreenName):void; editing:boolean; setEditing(b:boolean):void }   // go() also sets editing=false
// app/fit.ts: export function fitScale(innerWidth:number, innerHeight:number, designW=1152, designH=792): number   // min(iw/dw, ih/dh, 1.5)
// lib/format.ts: fmtBytes(n?:number):string  fmtDuration(sec?:number):string  fmtResetsIn(resetsAt:number, now:number):string  fmtPct(p?:number|null):string  fmtClock(epochSec:number):string  // all return '—' for null/undefined
// lib/throttle.ts: throttle(fn,ms) (leading+trailing) and debounce(fn,ms), both returning fn & {flush():void; cancel():void}
// lib/keys.ts: export const FOCUS_KEY='ledge.focus.v1'
// components/StatusGate.tsx: <StatusGate slice={SliceState<K>} kind?:PermissionKind label?:string>{(data:SliceData<K>)=>ReactNode}</StatusGate>; SLICE_PERMISSION = {calendar:'calendars', reminders:'reminders', windows:'accessibility'}
// components/PermissionPrompt.tsx: <PermissionPrompt kind message?/> ; PERMISSION_COPY[kind] e.g. accessibility 'Grant Accessibility access', calendars 'Grant Calendar access', screenRecording 'Grant Screen Recording access'
// components/ConfirmDialog.tsx: useConfirm(): (o:{title:string; body?:string; confirmLabel:string}) => Promise<boolean>   // modal reuses #ap/.w styling
// widgets/types.ts: WidgetProps={rect:Rect; editing:boolean}; WidgetModule={Component:ComponentType<WidgetProps>; defaultRect:Rect; minSize:[number,number]; go?:ScreenName}; Rect=[number,number,number,number]
// widgets/registry.ts: export const widgets: Record<WidgetKey,{name:string; load:()=>Promise<WidgetModule>}>  // clock 'Clock', next 'Up next', claude 'Claude', weather 'Weather', tasks 'Tasks', focus 'Focus', battery 'Battery', system 'System', countdown 'Countdown', note 'Note' (commute is cut)
// screens/index.ts: export type ScreenName='home'|'claude'|'dev'|'canvas'|'day'|'mac'|'settings'; export const screens: Record<ScreenName,{load:()=>Promise<{default:ComponentType}>}>
// test/harness.tsx: renderScreen(ui, {slices?:{[K in SliceName]?:SliceState<K>|Slice<K>}; respond?:(name:string,params:unknown)=>ActionResult|Promise<ActionResult>; now?:number}) => RenderResult & {actCalls:{name:string;params:unknown}[]}; fx(name:SliceName, variant='ok') => deep-cloned fixture envelope
```
CSS port rule: `styles/wireframe.css` is the wireframe `<style>` verbatim **except exactly three edits**: (1) drop the `p.cap{…}` rule; (2) in `#pad{…}` drop `border:14px solid #2c2c2e;border-radius:40px;`; (3) in `body{…}` drop `padding:16px`. Window-level additions live in `app.css`: `body{height:100vh;overflow:hidden;display:grid;place-items:center}`. Removing the bezel enlarges `#pad` content by 14 px per side; accepted. Nav is `wireframe` markup plus a gear button (`data-s="settings"`, aria-label "Settings") appended after Mac — a deliberate addition (U10 cannot edit `Nav.tsx`); the wireframe `<img src="claude-logo.svg">` is dropped (asset does not exist), only its fallback svg stays.

- [ ] **Step 1: Failing tests.**
  - `styles/wireframe.css.test.ts::equalsWireframeMinusDropped` (reads `docs/design/command-centre-v5.html`, extracts `<style>`, applies the three edits, whitespace-normalised equals `wireframe.css`);
  - `app/fit.test.ts::fitScale` — `(1152,792)→1`, `(576,792)→0.5`, `(1152,396)→0.5`, `(3000,2000)→1.5`, `(1000,2000)→1000/1152`;
  - `lib/format.test.ts` — `fmtBytes(11.2*1024**3)→"11.2 GB"`, `fmtBytes(620*1024**2)→"620 MB"`, `fmtDuration(7200)→"2h"`, `fmtDuration(259200)→"3d"`, `fmtDuration(840)→"14m"`, `fmtResetsIn(now+8040,now)→"2h 14m"`, `fmtResetsIn(now+840,now)→"14m"`, `fmtResetsIn(now-1,now)→"—"`, `fmtPct(null)→"—"`, `fmtPct(38.4)→"38%"`, `fmtClock` is 24 h local `HH:MM` (TZ pinned to UTC in `setup.ts`);
  - `lib/throttle.test.ts` (leading call immediate, trailing call carries last args, `flush`, `cancel`; debounce fires once after quiet period);
  - `store/store.test.ts` (names below); `components/StatusGate.test.tsx`; `app/Nav.test.tsx`; `widgets/registry.test.ts::keysAreExactlyTheTen`;
  - **Run** `npm --prefix ui test -- --run` → FAIL.
- [ ] **Step 2: `store.test.ts` cases (fake `fetch` + fake stream):** `snapshotLoadPopulatesSlices`; `sliceEventAppliedOnlyWhenRevNewer` (event with `rev` ≤ current ignored); `reconnectBackoffIs500_1000_2000_4000_8000_8000` and reload of `/api/snapshot` after each reconnect; `staleTrueAfter20sWithoutBytesAndClearedByPing`; `firstLoadExchangesHashToken` (hash `#token=abc` → one `POST /api/session` with header `Authorization: Bearer abc`, then `history.replaceState` leaves no hash; no hash → no session call); `everyRequestSendsXLedgeAndSameOriginCredentials`; `actPostsJsonToActionsPath`; `actErrorToastsMessage`; `actSilentSuppressesToast`; `actNetworkFailureResolvesUnavailable`. SSE is read with `fetch` + `ReadableStream` line parsing, **not** `EventSource` (EventSource hides `: ping` comments, which are the liveness signal).
- [ ] **Step 3: `StatusGate` cases:** `loading` renders `data-testid="gate-loading"`; `denied` renders `PERMISSION_COPY[kind]` and a "Grant access" button → `act('permissions.request',{kind})`; `unavailable` and `error` render `message` (fallback "Unavailable"); `ok` with `data` calls children; `ok` with `data` undefined renders `—`. `Nav` cases: 7 buttons (6 wireframe + settings), click calls `go`, `#pad` gets class `onhome` only on Home.
- [ ] **Step 4: Implement** in this order: CSS files + test, `fit.ts`/`Fit.tsx` (`#fit` width/height = design × scale, `#pad` `transform:scale()`), `format.ts`, `throttle.ts`, store, gate/prompt/toast/confirm, registries + placeholders, `Nav`, `App` (mounts active screen via Suspense, `Fit`, Nav, `MiniBar`, `Sheet`, `ApprovalModal`, toast host, `#gal` host), `main.tsx`, harness. **Run** `npm --prefix ui test -- --run && npm --prefix ui run build` → PASS.
- [ ] **Step 5: Commit** `feat(ui): foundation — wireframe css, shell, store, gate, registries`.

**Acceptance:** all tests green; `npm run dev:mock` + opening `http://127.0.0.1:47822` shows the nav, an empty Home section and no console errors; `registry.ts`/`screens/index.ts` contain every key listed above.

---

## U2 — Grid engine + Home edit mode

> **AMENDED (B7 finding, orchestrator decision) — the widget ids stored in the `layout` slice (`placed` keys) are owned by the UI, NOT by the contract: the schema accepts any string key and `contracts/fixtures/slices/layout/ok.json` (limits, system, upnext, media, tasks, servers) is only an example. U2's registry ids and the default layout (`DEF`) MUST use the wireframe's own widget keys from docs/design/command-centre-v5.html; the server persists whatever it is given. Unknown ids in a stored layout are ignored on load (never crash) and widgets missing from a stored layout are appended at their default position. Add tests `layoutMerge.test.ts::unknownIdsIgnored`, `::missingWidgetsAppended`.**
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** sonnet · **Owns** `ui/src/lib/grid/**`, `ui/src/screens/home/**`

**Files — Create:** `lib/grid/{engine.ts,engine.test.ts,useEditMode.ts,useEditMode.test.tsx}`, `screens/home/{index.tsx (default Home),Frame.tsx,Gallery.tsx,home.css}`.

**Interfaces — Consumes:** `useSlice('layout')`, `act`, `toast`, `useUi`, `debounce`, `widgets` registry/`WidgetModule`. **Produces:**
```ts
export type Rect=[number,number,number,number]; export type Placed=Record<string,Rect>
export const DEF: Placed  // {clock:[0,0,3,2],next:[3,0,3,1],claude:[3,1,3,1],weather:[0,2,2,1],tasks:[2,2,2,1],focus:[4,2,2,1],battery:[0,3,2,1]}
export const hit=(a:Rect,b:Rect)=>boolean; export const inside=(r:Rect,cols=6,rows=4)=>boolean
export function firstFreeSpot(placed:Placed,w:number,h:number):Rect|null           // row-major scan like wireframe spot()
export function dragRect(start:Rect,dCols:number,dRows:number,mode:'move'|'resize',cols=6,rows=4):Rect   // wireframe clamps
export function moveOrSwap(placed:Placed,key:string,next:Rect):{ok:true;placed:Placed;swappedWith?:string}|{ok:false;reason:'taken'|'outside'}
export function resize(placed:Placed,key:string,next:Rect,min:[number,number]=[1,1]):{ok:true;placed:Placed}|{ok:false;reason:'taken'|'outside'|'tooSmall'}
export function validateLayout(raw:unknown,knownKeys:string[]):Placed      // raw = layout slice data {version:1,placed}; any overlap/out-of-bounds/unknown key/non-object => DEF
export function useEditMode(o:{placed:Placed;known:Record<string,{minSize:[number,number];defaultRect:Rect}>;cell:()=>{cw:number;ch:number;k:number}}): {editing:boolean;ghost:{rect:Rect;ok:boolean}|null;dragKey:string|null;pointerDown(key:string,e:PointerEvent,mode:'move'|'resize'):void;backgroundPointerDown():void;remove(key:string):void;add(key:string):void;shelf:string[]}
```
Swap rule (wireframe): a move is valid if it overlaps nothing, **or** overlaps exactly one other widget of identical size and does not overlap its own origin; then the other widget takes the origin rect. Resize never swaps. `layout.set` is sent as `{version:1,placed}` debounced 300 ms (last value wins).

- [ ] **Step 1: Failing engine tests** (`engine.test.ts`), then **Run** `npm --prefix ui test -- --run src/lib/grid` → FAIL:
  - `hit`: `[0,0,2,2]` vs `[2,0,1,1]` false (touching edges), vs `[1,1,2,2]` true.
  - `inside`: `[4,3,2,1]` true, `[5,3,2,1]` false, `[0,0,6,4]` true, `[-1,0,1,1]` false.
  - `firstFreeSpot`: `(DEF,1,1)→[2,3,1,1]`, `(DEF,2,1)→[2,3,2,1]`, `(DEF,4,1)→null`.
  - `dragRect`: `([3,0,3,1],5,-4,'move')→[3,0,3,1]`; `([0,3,2,1],9,9,'resize')→[0,3,6,1]`; `([0,3,2,1],-5,0,'resize')→[0,3,1,1]`.
  - `moveOrSwap`: `(DEF,'weather',[2,2,2,1])` → ok, weather `[2,2,2,1]`, tasks `[0,2,2,1]`, `swappedWith:'tasks'`; `(DEF,'weather',[1,2,2,1])` → `taken` (same size but overlaps origin); `(DEF,'clock',[3,0,3,2])` → `taken` (hits two); `(DEF,'battery',[4,3,2,1])` → ok plain move; rect outside the grid → `outside`.
  - `resize`: `(DEF,'battery',[0,3,3,1])` ok; `(DEF,'weather',[0,2,3,1])` `taken` (never swaps); `(DEF,'focus',[4,2,3,1])` `outside`; `(DEF,'battery',[0,3,1,1],[2,1])` `tooSmall`.
  - `validateLayout`: `{version:1,placed:DEF}` → DEF; overlapping rects, out-of-bounds `[5,0,2,1]`, unknown key `commute`, `null`, `"x"` → DEF; `{version:1,placed:{}}` → `{}` (the user may empty Home).
- [ ] **Step 2: Failing hook/screen tests** (fake timers, injected `cell → {cw:100,ch:100,k:1}`): `longPress550OnWidgetEntersEditing`; `release549NoEdit`; `moveOver8pxCancelsLongPress`; `longPressOnEmptyBackgroundEntersEditing`; `tapWithDataGoNavigates` (tasks → `useUi.screen==='day'`); `dragIntoFreeSpaceShowsGreenGhostThenSaves`; `dragOntoTwoWidgetsShowsBadGhostAndToastsThatSpaceIsTaken` (no `layout.set`); `dragOntoSameSizeSwapsAndSavesOnce`; `twoChangesWithin300msSendOneLayoutSet`; `resizeHandleRespectsMinSize`; `removeSendsWidgetToShelfAndGalleryListsIt`; `addUsesDefaultRectThenMinSize`; `addWithNoRoomToastsNoRoomRemoveOrShrink` (exact text "No room. Remove or shrink a widget."); `galleryEmptyShowsAllWidgetsAreOnHome` ("All widgets are on Home"); `layoutSliceMissingRendersDEF`. **Run** → FAIL.
- [ ] **Step 3: Implement** `engine.ts` (pure, no DOM), then `useEditMode` (pointer listeners on `window`, ghost via `dragRect`+`moveOrSwap`/`resize`), then `Home` (frame = `<div class="w h" data-k data-n style="grid-area">` + `.rm` + `.rz`, `#ghost`, `#etools` with `#addw` ＋ and `#editw` ✎/✓, `#gal`; widgets rendered through `load()` with Suspense; `useUi.setEditing` mirrors state so `#pad.editing` toggles). **Run** → PASS.
- [ ] **Step 4: Commit** `feat(ui): grid engine, edit mode, home screen`.

**Acceptance:** tests green; on the mock, long-press Home, drag and resize work and `GET /__log` shows `layout.set`.

---

## U3 — Claude screen + approval modal
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** sonnet · **Owns** `ui/src/screens/claude/**`, `ui/src/components/approval/**`

**Files — Create:** `screens/claude/{index.tsx (default),LimitCard.tsx,SessionCard.tsx,PromptStrip.tsx,logic.ts,logic.test.ts,claude.css}`, `components/approval/{ApprovalModal.tsx,useApprovalModal.ts,approval.css}`, tests beside each.

**Interfaces — Consumes:** slices `claude`, `usage`, `settings`; actions `claude.inject|interrupt|decide`; `useConfirm`, `toast`, `fmtResetsIn`, `fmtClock`, `fmtPct`. **Produces:**
```ts
// logic.ts (pure)
export function limitView(usage:UsageSlice|undefined, now:number): {pct:number|null; resetsIn:string|null; at:string|null; weeklyPct:number|null; hint:string|null; asOf:string|null}
export function selectSession(sessions:Session[], explicitId?:string): Session|undefined   // explicit, else first needsYou, else greatest lastEventAt
export const CHIP: Record<Session['status'],{text:string;bg:string|null}>  // needsYou "Needs you" #c93400, working "Working" #0060df, done "Done" #1d7a35, idle "Idle" null(neutral)
export const BUTTONS: Record<Session['status'],string[]>  // needsYou ['Review request'(primary)], working ['Diff','Interrupt'], done ['Summary','Commit'], idle []
// useApprovalModal.ts: zustand {openId?:string; open(id):void; close():void}
```
Copy and rules: ring uses `style="--p:<usedPct>"`; title "5-hour limit", "Resets in 2h 14m", `at HH:MM` (local), "Weekly limit" bar `#bf5af2`. `usage.fiveHour` missing or `now > resetsAt` → pct `—` and hint "Not reported by Claude Code on this plan/version" (missing only). `now − asOf > 120` → "as of HH:MM". Prompt strip labels: Run tests, Summarize, Review diff, Commit (from `settings.promptTemplates` by label), "+ New session", "Dictate" (hidden: `const DICTATE_SUPPORTED=false`). A template click calls `claude.inject {sessionId, text}` for the selected session; session `working`/`needsYou` first requires `confirm` and then adds `force:true`; result `via:'clipboard'` toasts "Copied — paste into your terminal"; `Interrupt` → `claude.interrupt {sessionId}`. Selected card has class `sel` (visible outline). Approval modal markup = wireframe `#ap`: title `<project> wants to run a command`, `<pre>` of `approval.summary` + `cwd: <cwd>`, countdown text "falls back to your terminal in 38s" (when `settings.onApprovalTimeout==='deny'`: "auto-deny in 38s"), buttons Deny / Allow once (primary) → `claude.decide {approvalId, decision}`.

- [ ] **Step 1: Failing tests (named).**
  - `limitView.ringAndResetsInFromFixture` (now fixed so `resetsAt-now=8040` → "2h 14m", at "15:15"); `limitView.missingFiveHourShowsDashAndHint`;
  - `limitView.expiredWindowShowsDashNeverZero`; `limitView.asOfOlderThan2MinShowsAsOf`; `selectSession.explicitBeatsNeedsYouBeatsRecent`;
  - `SessionCard.chipAndButtonsPerStatus` (table over 4 statuses incl. colours); `SessionCard.nullContextPctRendersDash`; `SessionCard.bodyTextIsActivity`;
  - `PromptStrip.injectsTemplateToSelectedIdleSession`; `PromptStrip.workingSessionNeedsConfirmThenForceTrue`; `PromptStrip.cancelConfirmSendsNothing`;
  - `PromptStrip.clipboardResultToastsCopied`; `PromptStrip.dictateHidden`; `SessionCard.interruptCallsClaudeInterrupt`;
  - `Approval.showsSummaryCwdAndCountdown` (deadlineAt=now+38); `Approval.denyCopyWhenOnApprovalTimeoutDeny`;
  - `Approval.allowOnceCallsDecideWithApprovalId`; `Approval.denyCallsDecide`; `Approval.closesWithAnsweredElsewhereToastWhenStateLeavesPending`;
  - `Approval.clickIgnoredWhenApprovalNoLongerPending` (no `act` call — **Review Focus 2**); `Approval.invalidStateErrorClosesModal`;
  - `Claude.deniedStatusRendersGate`;
  - **Run** `npm --prefix ui test -- --run src/screens/claude src/components/approval` → FAIL.
- [ ] **Step 2: Implement** `logic.ts`, cards, strip, modal (mounted by `App` from U1's placeholder path, so only overwrite the placeholder file). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): claude screen, prompt strip, approval modal`.

**Review Focus pins:** 2 (stale click: `Approval.clickIgnoredWhenApprovalNoLongerPending`), 4 (busy-session confirm + `force:true`: `workingSessionNeedsConfirmThenForceTrue`).
**Acceptance:** tests green; with `--scenario=needsYou` the modal opens from "Review request" and Allow once flips the mock approval to `allowed`.

---

## U4 — Dev screen
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** haiku · **Owns** `ui/src/screens/dev/**`

**Files — Create:** `screens/dev/{index.tsx,Stats.tsx,Procs.tsx,Servers.tsx,Repos.tsx,LogsModal.tsx,logic.ts,logic.test.ts,dev.test.tsx}`.

**Interfaces — Consumes:** slices `system, procs, servers, repos`; actions `proc.terminate {pid,startedAt,force}`, `server.open|stop|restart|logs {key}`, `repo.open|push {path}`; `useConfirm`, `fmtBytes`, `fmtDuration`, `fmtPct`. **Produces:** `logic.ts`: `pressureLabel(p)` (normal→"normal", warn→"medium", critical→"high"), `netBarPct(downBps)` (= min(100, downBps/100 MB/s×100)), `quitLabel(clickedAt:number|null, now:number)` ("Quit", then "Force" once `now−clickedAt ≥ 3000`).

- [ ] **Step 1: Failing tests.**
  - `statTilesFromFixture` (CPU `34%` + "8 cores"; Memory `fmtBytes(used)` + "of 16 · pressure medium"; Disk free + "free of 512"; Network "4.1 MB/s" + "down · 0.3 up");
  - `deniedOrUnavailableSliceRendersDashNotZero` (each tile); `quitAsksConfirmThenTerminatesWithPidAndStartedAt`; `quitCancelSendsNothing`;
  - `secondPressAfter3sLabelsForceAndSendsForceTrue` (fake timers; before 3 s label stays "Quit"); `nonKillableRowButtonDisabled`;
  - `serversOpenStopAlwaysShown`; `logsAndRestartOnlyWhenCanFlags`; `logsOpensModalWithLines`; `downServerShowsDownNotUptime`; `reposOpenAlways`;
  - `pushOnlyWhenAhead`; `pushConfirmShowsBranchAndAheadCount` (e.g. "Push main (2 commits ahead)?"); `repoSubtitleCleanUncommittedUnpushed`;
  - **Run** `npm --prefix ui test -- --run src/screens/dev` → FAIL.
- [ ] **Step 2: Implement** per wireframe `#dev` markup (`.four .st`, `.two`, `.li .grow0`); each list inside its own `StatusGate`. **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): dev screen`.

**Acceptance:** tests green; `build` exit 0.

---

## U5 — Day screen + focus timer

> **AMENDED — the focus timer is SERVER-SIDE (index §3.2 `timer` slice, actions `timer.start|pause|reset`) so every client agrees; replace the localStorage `endsAt` design: display `remaining = max(0, endsAt - now)` computed from the slice, buttons call `timer.*`, toast "Focus session done" when the slice transitions to `done`; `timerReducer` becomes `remainingFrom(slice, now)` with tests for idle/running/paused/done.**
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** haiku · **Owns** `ui/src/screens/day/**`

**Files — Create:** `screens/day/{index.tsx,Schedule.tsx,Tasks.tsx,FocusTimer.tsx,timer.ts,timer.test.ts,day.test.tsx}`.

**Interfaces — Consumes:** `calendar`, `reminders`, `reminders.toggle {id,done}`, `FOCUS_KEY`, `toast`. **Produces:**
```ts
export type TimerState={status:'idle'|'running'|'paused'|'done'; durationSec:number /*1500*/; endsAt:number|null /*ms*/; remainingSec:number}
export type TimerAction={type:'start';now:number}|{type:'pause';now:number}|{type:'reset'}|{type:'tick';now:number}
export function timerReducer(s:TimerState,a:TimerAction):TimerState
export function loadTimer(raw:string|null, now:number):TimerState   // persisted under FOCUS_KEY; corrupt/null => idle 1500
export function fmtTimer(sec:number):string                          // "25:00"
```
Rules: `start` at `now` sets `endsAt=now+remainingSec*1000`; `tick` recomputes `remainingSec=ceil((endsAt-now)/1000)` and moves to `done` at ≤0 (remaining 0); `pause` stores remaining; `reset` → idle 1500. Every state change writes `FOCUS_KEY`. Toast "Focus session done" once on transition to `done` (also when `loadTimer` finds an expired `running` state). Schedule: events from `calendar.today` sorted by `start`; events with `end < now` are hidden behind a "Show earlier (N)" toggle and dimmed when shown. Tasks: checkbox flips immediately (local override keyed by id), `reminders.toggle`, rollback to slice value on `ok:false`.

- [ ] **Step 1: Failing tests.**
  - `timer.test.ts`: `startSetsEndsAt` (now=1000 → `endsAt===1_501_000`), `tickAtEndsAtMinus1sRemaining1`, `tickAtEndsAtIsDoneRemaining0`, `pauseThenStartResumesFromRemaining`, `resetGoesIdle1500`, `loadFutureEndsAtIsRunning`, `loadExpiredIsDone`, `loadCorruptJsonIsIdle`, `fmtTimerPadsMinutesAndSeconds`. `day.test.tsx`: `scheduleListsTodayEventsPastHiddenBehindToggle`, `pastEventsDimmedWhenShown`, `tasksFromRemindersToday`, `checkboxFlipsOptimisticallyThenRollsBackOnError` (assert checked state before the promise resolves and unchecked after an `ok:false`), `checkboxCallsToggleWithIdAndDone`, `timerSurvivesRemount` (unmount/mount with storage → same remaining), `completionToastsFocusSessionDone`, `deniedCalendarRendersGrantAccess`;
  - **Run** → FAIL.
- [ ] **Step 2: Implement** per `#day` markup (`.tall`, `.w.c`, `.big#tm`, buttons Start/Pause and Reset). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): day screen and focus timer`.

**Acceptance:** tests green; `build` exit 0.

---

## U6 — Mac screen
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** sonnet · **Owns** `ui/src/screens/mac/**`

**Files — Create:** `screens/mac/{index.tsx,Modes.tsx,Tiles.tsx,VSlider.tsx,WindowMap.tsx,Dock.tsx,Actions.tsx,HoldButton.tsx,logic.ts,logic.test.ts,mac.test.tsx,mac.css}`.

**Interfaces — Consumes:** slices `modes, audio, display, focus, camera, windows, settings, clipboard`; actions `mode.apply, audio.setInputMuted, focus.set, power.keepAwake, audio.setVolume, display.setBrightness, windows.snap, app.launch, capture.screen, capture.ocr, clipboard.copy, power.lock, display.sleep, power.sleep`; `throttle`; `/api/assets/icon/<bundleId>`. **Produces:**
```ts
// logic.ts
export function valueFromPointer(clientY:number, rect:{top:number;height:number}):number   // 0..1 rounded to 0.01, clamped
export function rectToStyle(w:{x:number;y:number;w:number;h:number}, screen:{w:number;h:number}):{left:string;top:string;width:string;height:string}  // percentages
export const SNAPS: {label:'Left'|'Right'|'Top'|'Bottom'|'Full'; rect:{x:number;y:number;w:number;h:number}}[]  // wireframe data-r / 100
export function appLabel(bundleId:string):string   // last dotted segment, "com.apple.Terminal" -> "Terminal"
// <VSlider label value:number onCommit(v:number):void/> role=slider aria-valuenow=int percent; <HoldButton ms=800 onComplete/> with progress ring
```
Rules: slider uses pointer capture; local value is authoritative while dragging and `onCommit` is throttled to 20 calls/s (trailing call always carries the final value); on `ok:false` the slider returns to the slice value. Brightness slider hidden when `display.data.brightness===undefined`. Tiles: Mute mic on = `audio.inputMuted` (disabled with title "Not supported by this input" when undefined); **Camera is a read-only `div role="status"`** ("Camera in use" / "Camera idle", `.on` when `inUse`), never a button; Focus disabled when `focus.supported===false`; Keep awake = `display.keepAwake`. Windows: default selection = `frontmost`; snap buttons disabled until a window is selected; `windows.snap {id, rect}`; the `windows` slice `denied` renders the text "Grant Accessibility access" via `StatusGate`. Dock: first 8 of `settings.dock` (bundle ids), `<img src="/api/assets/icon/<id>" alt="">` + `appLabel`, click → `app.launch {bundleId}`. "Record" is hidden (`RECORD_SUPPORTED=false`). Clipboard button opens a popover listing `items[].preview`; click → `clipboard.copy {id}`, close, toast "Copied". Mode apply result with any `ok:false` → toast "<n> of <m> actions failed".

- [ ] **Step 1: Failing tests.**
  - `valueFromPointer` (top 100, height 200: y=300→0, y=100→1, y=200→0.5, y=50→1);
  - `rectToStyle({x:100,y:50,w:500,h:400},{w:1000,h:800})→10%/6.25%/50%/50%`; `SNAPS` Left = `{0,0,.5,1}`, Full = `{0,0,1,1}`;
  - `appLabel`. `mac.test.tsx`: `modeClickAppliesPresetId`; `modeFailureToasts`; `micTileCallsSetInputMuted`; `cameraIsStatusNotButton`;
  - `focusTileCallsFocusSet`; `keepAwakeTile`;
  - `sliderThrottlesTo20PerSecondAndSendsFinalValue` (40 moves in 1 s with fake timers → ≤ 21 calls, last = final); `sliderAriaValuenowUpdatesImmediately`;
  - `sliderRollsBackOnError`; `brightnessHiddenWhenUndefined`; `windowMapScalesIntoScreenBox`; `snapDisabledUntilWindowSelected`;
  - `tapWindowThenSnapSendsFractions`; `windowsDeniedShowsGrantAccessibility`; `dockRendersEightWithIconUrls`; `dockClickLaunches`;
  - `screenshotAndOcrActions`; `recordHidden`; `clipboardPopoverCopiesItem`; `lockAndDisplayOff`; `holdToSleep799msDoesNothing`;
  - `holdToSleep800msCallsPowerSleepOnce`; `releaseEarlyCancelsProgress`;
  - **Run** `npm --prefix ui test -- --run src/screens/mac` → FAIL.
- [ ] **Step 2: Implement** per `#mac` markup (`.seg`, `.mrow`, `.tiles`, `.vs`, `.win .screen .wn`, `.dock`, `.acts`). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): mac screen`.

**Acceptance:** tests green; `build` exit 0.

---

## U7 — Canvas
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** sonnet · **Owns** `ui/src/screens/canvas/**`

**Files — Create:** `screens/canvas/{index.tsx (default, re-exports Canvas),Canvas.tsx,geometry.ts,geometry.test.ts,SnapshotStack.ts,canvas.test.tsx}`.

**Interfaces — Consumes:** slices `claude`; actions `capture.screen → {path,url}`, `canvas.save {pngBase64} → {path}`, `claude.injectImage {sessionId,path,caption,force?}`; `useConfirm`. **Produces:**
```ts
export function pressureToWidth(e:{pointerType:string;pressure:number}):number   // pen && pressure>0 ? 1+pressure*4 : 2.5
export function fitImage(imgW:number,imgH:number,boxW:number,boxH:number):{x:number;y:number;w:number;h:number}  // contain, centred
export class SnapshotStack<T>{ constructor(max=20); push(t:T):void; pop():T|undefined; size:number }
```
Canvas is 1004×570 (wireframe). Undo pushes an `ImageData` before each stroke, before Clear and before Grab. "Grab Mac screen" → `capture.screen` → load `url` as `Image` → `drawImage` per `fitImage` (clears the canvas first, so it replaces strokes and is undoable). "Send to <project>" per session: enabled only when `canInject`; otherwise `disabled` with `title` = "VS Code sessions are monitor-only" (`terminal==='vscode'`) or "This terminal does not support injection"; click → (confirm + `force:true` if status working/needsYou, as U3) → `toDataURL('image/png')` base64 → `canvas.save` → `claude.injectImage {sessionId,path,caption:'Annotated screenshot'}`.

- [ ] **Step 1: Failing tests.**
  - `pressureToWidth`: pen 0.5→3, pen 0→2.5, mouse 0.5→2.5, touch 1→2.5. `fitImage(2000,1000,1004,570)→{x:0,y:34,w:1004,h:502}`; `fitImage(500,1000,1004,570)` → h 570, centred x. `SnapshotStack`: 25 pushes → size 20, pop returns last pushed; pop on empty → undefined
  - `canvas.test.tsx` (uses `vitest-canvas-mock`, set up in U1 `test/setup.ts`): `pointerDragStrokesAndUsesPenPressure` (assert `lineWidth` and `lineTo` calls);
  - `clearEmptiesCanvasAndIsUndoable`; `undoRestoresPreviousImageData`; `grabCallsCaptureThenDrawsImage`; `sendDisabledWithReasonWhenNoCanInject`;
  - `sendSavesThenInjectsWithCaption`; `sendToWorkingSessionConfirmsThenForce`; `saveFailureDoesNotInject`;
  - **Run** → FAIL.
- [ ] **Step 2: Implement** `geometry.ts`, `SnapshotStack`, `Canvas.tsx` (pointer capture, `touch-action:none` from wireframe CSS). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): canvas screen`.

**Review Focus pins:** 4 (injecting an image into a busy session: `sendToWorkingSessionConfirmsThenForce`).
**Acceptance:** tests green; `build` exit 0.

---

## U8 — Home widgets + permission-state UI
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** haiku · **Owns** `ui/src/widgets/<key>/**` for the ten keys, `ui/src/components/PermissionPrompt.tsx` (overwrites U1's version)

**Files — Create:** `widgets/{clock,next,claude,weather,tasks,focus,battery,system,countdown,note}/{index.tsx,<key>.css (container queries, as wireframe),<key>.test.tsx}`, `components/PermissionPrompt.test.tsx`.

**Interfaces — Consumes:** `WidgetModule` (U1), `useSlice`, `StatusGate`, `act`, `useUi`, `debounce`, `FOCUS_KEY`. **Produces:** per widget `{Component, defaultRect, minSize, go?}`: clock `[0,0,3,2]` min `[2,1]`; next `[3,0,3,1]` `[2,1]`; claude `[3,1,3,1]` `[2,1]` go claude; weather `[0,2,2,1]` `[1,1]`; tasks `[2,2,2,1]` `[1,1]` go day; focus `[4,2,2,1]` `[1,1]` go day; battery `[0,3,2,1]` `[1,1]`; system `[0,0,2,1]` `[1,1]` go dev; countdown `[0,0,2,1]` `[1,1]`; note `[0,0,2,1]` `[2,1]`. Behaviour: **clock** `H:MM` unpadded hour like the wireframe (09:05 → "9:05") plus long date; **next** title, `HH:MM`, "Join" only when `joinUrl` → `calendar.join {eventId}`, none → "No more events today"; **claude** "N waiting" (colour `#ff9f0a`, N = sessions `needsYou`) or "All quiet", sub "5-hour limit 38% used" (`fmtPct`, missing → "5-hour limit —"); **weather** temp by `settings.units` (see gaps) + `condition`; **tasks** `openCount` + "left today"; **focus** remaining time from `FOCUS_KEY` (live via `storage` event + 1 s tick) else "25:00" / "tap to start"; **battery** `percent` + subtitle "AC · 1:20 left" (`source` AC/Battery, `minutesRemaining` 80 → "1:20", omitted when undefined; `percent` undefined → "—"; no iPad line); **system** CPU % + "CPU"; **countdown** days to `settings.countdown.date` ("12 days", "1 day", "Today", past → "—") + label; **note** textarea, `note.set {text}` debounced 500 ms, slice echo never overwrites text while focused.

- [ ] **Step 1: Failing tests (one file per widget, fixtures + fake timers).**
  - `clock.formatsUnpaddedHour`; `next.joinOnlyWithJoinUrl`, `next.joinCallsCalendarJoin`, `next.emptyState`;
  - `claude.waitingCountAndAllQuiet`, `claude.limitDashWhenMissing`; `weather.unitsFromSettings`; `tasks.openCount`;
  - `focus.showsRemainingFromStorage`, `focus.idleShowsTapToStart`; `battery.subtitleAcWithTimeLeft`, `battery.noPercentRendersDash`; `system.cpuPercent`;
  - `countdown.daysAndEdgeCases` (12, 1, 0→"Today", past→"—"); `note.debouncesSetBy500ms`, `note.doesNotClobberWhileFocused`;
  - for every widget `deniedAndUnavailableRenderGate` (calendar-backed ones show "Grant Calendar access" and the button sends `permissions.request {kind:'calendars'}`; loading shows `gate-loading`);
  - `PermissionPrompt.test.tsx`: `notDeterminedShowsGrantAccessCallsRequest`, `deniedShowsOpenSettingsCallsOpenSettings` (reads `permissions` slice state for `kind`), `unknownFallsBackToRequest`. **Run** `npm --prefix ui test -- --run src/widgets src/components/PermissionPrompt` → FAIL.
- [ ] **Step 2: Implement** the ten modules and the prompt; delete nothing of U1's registry. **Run** → PASS; `registry.test.ts` from U1 still green.
- [ ] **Step 3: Commit** `feat(ui): home widgets and permission prompt`.

**Review Focus pins:** 5 (denied/unavailable states: `deniedAndUnavailableRenderGate` per widget, and `Mac`/`Day`/`Claude` screens' denied tests in U3/U5/U6).
**Acceptance:** tests green; with `--scenario=denied` every calendar/reminder widget shows a Grant access state, not blanks.

---

## U9 — Media mini-player + sheet
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** haiku · **Owns** `ui/src/components/media/**`

**Files — Create:** `components/media/{MiniBar.tsx,Sheet.tsx,mediaStore.ts,logic.ts,logic.test.ts,media.test.tsx,media.css}` (overwrite U1 placeholders).

**Interfaces — Consumes:** slices `media`, `audio`; actions `media.command {cmd}`, `audio.setVolume {value}`, `audio.setOutput {id}`; `throttle`, `useUi`; `/api/assets/artwork/<artworkRev>`. **Produces:**
```ts
export function interpolateElapsed(m:{state:string;elapsed?:number;duration?:number}, updatedAt:number, nowSec:number):number|undefined  // playing: min(duration, elapsed+(now-updatedAt)); else elapsed
export function classifyGesture(kind:'mini'|'sheet', dy:number):'open'|'close'|'none'   // mini: dy<10 -> open; sheet: dy>40 -> close
// mediaStore.ts: zustand {up:boolean; set(b:boolean):void}   // Sheet also closes on useUi.screen change
```
Rules: mini pointerdown on non-`button,input` target starts a gesture (pointer capture), pointerup classifies via `dy = clientY - startY`; scrim click and `Esc` close; time labels `m:ss`; progress `width = elapsed/duration` (hidden when undefined → "—"); artwork `<img>` when `artworkRev` defined else wireframe gradient `.art`; `state==='stopped' && !title` → "No supported player" with transport buttons disabled; Shuffle/Repeat/⏮/⏯/⏭ → `media.command {cmd:'shuffle'|'repeat'|'prev'|'toggle'|'next'}`; volume range 0–100 → `audio.setVolume {value:v/100}` throttled 50 ms; outputs from `audio.outputs`, active gets `.on`, click → `audio.setOutput {id}`.

- [ ] **Step 1: Failing tests.**
  - `interpolate`: playing elapsed 84 at updatedAt 1000, now 1010 → 94; paused → 84; playing beyond duration clamps; undefined elapsed → undefined. `classifyGesture`: mini −30→open, 5→open, 10→none, 40→none; sheet 41→close, 40→none, −50→none
  - `media.test.tsx`: `miniTapOpensSheet`, `miniSwipeUpOpensSheet`, `sheetDragDown41Closes`, `scrimClickCloses`, `escCloses`, `screenChangeCloses`, `elapsedAdvancesWhilePlayingFakeTimers`, `elapsedFrozenWhenPaused`, `buttonsSendMediaCommand` (all five), `volumeRangeThrottledAndScaled`, `outputsListAndSelect`, `stoppedWithoutTitleShowsNoSupportedPlayer`, `artworkUsesRevUrl`. **Run** → FAIL.
- [ ] **Step 2: Implement** per `#mini`, `#media`, `#scrim` markup/CSS (already in `wireframe.css`; add nothing there). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(ui): media mini-player and sheet`.

**Acceptance:** tests green; `build` exit 0.

---

## U10 — Settings screen

> **AMENDED — hosts the iPad card: render `<IPadAccess/>` (stub from U1, implemented by L2) as a section in `settings/sections.ts`; when `useClient().kind === 'lan'` render all Settings sections read-only with the note "Change settings on the Mac" (settings are loopback-only).**
**Wave** 1 · **Depends** T0.3, T0.4, U1 · **Model** sonnet · **Owns** `ui/src/screens/settings/**`

**Files — Create:** `screens/settings/{index.tsx (default),validate.ts,validate.test.ts,draft.ts,settings.test.tsx,settings.css}`, `screens/settings/sections/{ClaudeSection,PermissionsSection,ScanRoots,PinnedServers,City,Shortcuts,Dock,Display,Approval,Templates}.tsx`.

**Interfaces — Consumes:** slices `settings, permissions`; actions `settings.set`, `claude.install.preview → InstallPlan`, `claude.install.apply → {backupPath}`, `claude.install.uninstall`, `permissions.request|openSettings {kind}`; schema `contracts/schema/settings.json` (via ajv 2020 + ajv-formats). **Produces:** `validateSettings(v:unknown):{ok:true}|{ok:false;errors:{path:string;message:string}[]}`; `draft.ts`: `useSettingsDraft()` → `{draft, set(path,value), errors, dirty, save():Promise<ActionResult>}` (save sends the **full** value, merged onto the current slice data; disabled while invalid or clean).

Sections and rules: **Claude** — on mount calls `claude.install.preview` (read-only) to show status (assumption in gaps), "Connect to Claude Code" shows the preview's diff text verbatim in a `<pre>` with "Apply" and "Cancel"; nothing is written until "Apply" → `claude.install.apply` → toast "Backup saved to <backupPath>"; "Disconnect" confirms then `claude.install.uninstall`. **Permissions** — one row per `permissions.items` kind: state badge, "Request" when `notDetermined`, "Open Settings" when `denied`, nothing when `granted`. **Scan roots** and **Dock apps** (max 8 bundle ids) list editors; **Pinned servers** row editor; **City** lat (−90…90), lon (−180…180), label, and units; **Focus shortcut names**; **Display target**; **Approval timeout** number 10–120 (default 50) plus `onApprovalTimeout` select (`fallthrough` "Fall back to terminal" / `deny` "Auto-deny"); **Prompt templates** `{label,text}` rows (single line, ≤ 2000 chars, no newline). Key names are read from `contracts/schema/settings.json`; assumed ones are listed in gaps.

- [ ] **Step 1: Failing tests.**
  - `validate.test.ts` (against the real schema and `fixtures slices/settings/ok`): `okFixtureValidates`;
  - `approvalTimeout9Fails` (path `/approvalTimeoutSec`); `approvalTimeout121Fails`; `approvalTimeout10And120Pass`; `onApprovalTimeoutOtherValueFails`;
  - `latitude91Fails`; `longitude181Fails`; `ninthDockAppFails`; `unknownTopLevelKeyFails`;
  - `templateWithNewlineFails`. `settings.test.tsx`: `sectionsRenderFromFixture`; `invalidFieldShowsInlineAlertAndDisablesSave`;
  - `saveSendsFullMergedValue`; `claudePreviewShowsDiffVerbatimAndApplyNotCalledUntilClick`; `applyCallsInstallApplyThenToastsBackupPath`;
  - `cancelDiscardsPreview`; `disconnectConfirmsThenUninstalls`; `permissionRowsButtonsPerState`; `deniedSettingsSliceRendersGate`;
  - **Run** → FAIL.
- [ ] **Step 2: Implement** `validate.ts` (Ajv2020 compiled once; map `instancePath` to `path`), `draft.ts`, sections, screen. **Run** `npm --prefix ui test -- --run src/screens/settings` → PASS.
- [ ] **Step 3: Commit** `feat(ui): settings screen`.

**Review Focus pins:** Global Constraint "Dev safety" (the UI never writes Claude settings without an explicit second click: `claudePreviewShowsDiffVerbatimAndApplyNotCalledUntilClick`, `cancelDiscardsPreview`).
**Acceptance:** tests green; `build` exit 0; on the mock, Connect → diff → Apply logs `claude.install.apply` in `GET /__log`.

---

## Contract gaps found

1. **`ui/src/contract/fixtures.ts` export shape is unspecified (T0.2).** Assumed `fixtures.slices[name][variant]` as full `Slice` envelopes; `test/harness.tsx#fx` is the only reader, so a different shape is a one-file fix.
2. **`POST /api/session` request/response is not specified** (T0.3 only says "exchange the fragment"). Assumed `Authorization: Bearer <token>`, empty body, `204` + `Set-Cookie`. The mock (no auth) needs no endpoint because the UI skips the call when there is no `#token=`; T0.3 must match or U1 changes one function.
3. **`InstallPlan` shape (installplan.json) is not in the index.** U10 needs `diff:string` (text shown verbatim) and `alreadyInstalled:boolean`; there is no other source for "status of hooks install".
4. **settings.json key names and shapes are not in the index** beyond a prose list. U3/U8/U10 assume `promptTemplates:{label,text}[]`, `dock:string[]` (max 8), `units`, `countdown:{date,label}`, `city:{lat,lon,label}`, `scanRoots`, `pinnedServers`, `focusShortcuts`, `displayTarget`, `approvalTimeoutSec` (10–120), `onApprovalTimeout`. **`units` and `countdown` are not named in index §3.2 at all; default `promptTemplates` (Run tests, Summarize, Review diff, Commit) must come from B7's defaults.** T0.2 should confirm or rename; U10's schema tests also require the 10–120, `maxItems:8`, lat/lon range and `additionalProperties:false` constraints to exist in the schema.
5. **File ownership gaps in index §5:** no owner for `ui/src/screens/home/**` (given to U2), `ui/src/screens/settings/**` (U10), `ui/src/lib/{format,throttle,keys}*`, `ui/src/components/{StatusGate,PermissionPrompt,Toast,ConfirmDialog}`, `ui/src/test/**`, `ui/package.json`/`vite.config.ts` (U1 may add dev deps such as `vitest-canvas-mock` and the `fs.allow` for `contracts/`).
6. **Wireframe deviation beyond the two you named:** `body{padding:16px}` is dropped too (it would offset scale-to-fit in a window). The 14 px bezel removal also grows the logical content area.
7. **Dictate** has no capability flag in any slice; hidden behind a UI constant `DICTATE_SUPPORTED=false` until N6/P2 provides one. Same for Record (`RECORD_SUPPORTED=false`).
8. **Dock display names** are not in `settings.dock` (bundle ids only); U6 derives the label from the last dotted id segment. **Slice `updatedAt` is whole seconds**, so media elapsed interpolation can be off by up to 1 s.
9. **SSE liveness:** `: ping` comments are invisible to `EventSource`; U1 reads the stream with `fetch` instead. No contract change, but the mock `GET /api/events` must send the ping comment (T0.4 `--tick` scenario) for the stale test's manual check.
10. **"Hide past events dimmed" (U5)** was ambiguous; implemented as hidden behind "Show earlier (N)" and dimmed when shown.
