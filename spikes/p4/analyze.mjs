#!/usr/bin/env node
// P4 analyzer: turns out/{client.jsonl,server.log,preflight.json,manual.json} into the answer
// table (P4-1..P4-14) and decision lines for rules (a)-(f) of W5 §P4.
//
//   node analyze.mjs [--out spikes/p4/out] [--manual <file>] [--include-loopback] [--json]
//
// manual.json (optional, Mac-side facts the page cannot know), all values strings:
//   { "firewall_unsigned": "prompt-allow|prompt-deny|no-prompt",
//     "firewall_signed":   "prompt-allow|prompt-deny|no-prompt",
//     "localName": "loaded|failed|not tried", "localNetPrompt": "shown|not shown|unsure",
//     "wifiBand": "2.4 GHz|5 GHz|6 GHz|unknown", "keepawakeScreenOn": "yes|no" }
// Page-side answers (the "Your observations" card) arrive as client events and are overridden
// by manual.json when both exist.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LOOPBACK = (ip) => ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';

function readLines(file) { try { return fs.readFileSync(file, 'utf8').split('\n').map((l, i) => [l, i + 1]).filter(([l]) => l.trim()); } catch { return []; } }
function readJson(file) { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; } }
function parseKv(tokens) {
  const o = {};
  for (const t of tokens) { const i = t.indexOf('='); if (i > 0) { try { o[t.slice(0, i)] = decodeURIComponent(t.slice(i + 1)); } catch { o[t.slice(0, i)] = t.slice(i + 1); } } }
  return o;
}

export function load(outDir, { includeLoopback = false, manualFile } = {}) {
  const rel = (f) => path.join(path.relative(process.cwd(), outDir) || '.', f);
  const keep = (ip) => includeLoopback || !LOOPBACK(ip);
  const events = [];
  for (const [l, n] of readLines(path.join(outDir, 'client.jsonl'))) {
    try { const e = JSON.parse(l); e._line = n; if (keep(e.ip)) events.push(e); } catch { /* skip */ }
  }
  events.sort((a, b) => (a.cts ?? a.ts) - (b.cts ?? b.ts));
  const server = [];
  for (const [l, n] of readLines(path.join(outDir, 'server.log'))) {
    const t = l.split(' ');
    const kind = t[0];
    if (kind === 'req') server.push({ kind, ts: +t[1], method: t[2], path: t[3], ...parseKv(t.slice(4)), _line: n });
    else if (kind === 'sse-open') server.push({ kind, id: t[1], ts: +t[2], ...parseKv(t.slice(3)), _line: n });
    else if (kind === 'sse-close') server.push({ kind, id: t[1], ts: +t[2], reason: t[3], ...parseKv(t.slice(4)), _line: n });
    else server.push({ kind, ts: +t[1], _line: n });
  }
  const devServer = server.filter((s) => !s.ip || keep(s.ip));
  const preflight = readJson(path.join(outDir, 'preflight.json')) || {};
  const manual = {};
  for (const e of events) if (e.type === 'manual' && e.key) manual[e.key] = e.value;
  Object.assign(manual, readJson(manualFile || path.join(outDir, 'manual.json')) || {});
  return { events, server: devServer, preflight, manual, rel };
}

const ev = (L, type) => L.events.filter((e) => e.type === type);
const lines = (rel, file, arr) => arr.length ? `${rel(file)}:${arr.map((x) => x._line).join(',')}` : '-';
const sec = (ms) => (ms == null ? '?' : `${Math.round(ms / 100) / 10}s`);

export function analyze(L) {
  const { events, server, preflight, manual, rel } = L;
  const rows = [];
  const add = (id, probe, status, obs, evidence, rule = '-') => rows.push({ id, probe, status, obs, evidence, rule });
  const noTraffic = !events.length && !server.length;

  // P4-1 names
  {
    const reqs = server.filter((s) => s.kind === 'req' && s.path === '/');
    const isLocal = (h) => /\.local(:\d+)?$/i.test(h || '');
    const srvLocal = reqs.filter((s) => isLocal(s.host));
    const srvIp = reqs.filter((s) => /^(\[|\d+\.\d+\.\d+\.\d+)/.test(s.host || ''));
    const cliLocal = events.filter((e) => e.type === 'load' && e.hostKind === 'local');
    const works = srvLocal.length || cliLocal.length || manual.localName === 'loaded';
    const fails = !works && manual.localName === 'failed';
    const status = works ? 'pass' : fails ? 'fail' : 'untested';
    add('P4-1', '.local vs raw IP', status,
      `.local: ${works ? 'works' : fails ? 'fails (Safari could not load it)' : 'untested (no request with a .local Host reached the server, no answer given)'}; raw IP: ${srvIp.length ? 'works' : 'no request seen'}`,
      `${lines(rel, 'server.log', [...srvLocal, ...srvIp.slice(0, 1)])}; manual.localName=${manual.localName ?? '-'}`,
      status === 'pass' ? '(a) .local first, IP second' : status === 'fail' ? '(a) pairingHost = .ip' : '(a) undecided');
  }

  // P4-2 / P4-3 SSE
  {
    const resumes = ev(L, 'sse-resume');
    const vis = events.filter((e) => e.type === 'visibility');
    const by = { lock: null, background: null };
    const unl = [];
    for (const r of resumes) { if (r.label === 'lock' || r.label === 'background') by[r.label] = r; else unl.push(r); }
    const notes = { lock: '', background: '' };
    if (!by.lock && unl.length) { by.lock = unl.shift(); notes.lock = ' (unlabeled episode: assumed first = lock)'; }
    if (!by.background && unl.length) { by.background = unl.shift(); notes.background = ' (unlabeled episode: assumed second = background)'; }
    for (const [label, id, name] of [['lock', 'P4-2', 'SSE after lock'], ['background', 'P4-3', 'SSE after backgrounding']]) {
      const r = by[label];
      const n = notes[label];
      if (!r) {
        const returned = vis.find((v) => v.state === 'visible' && v.label === label);
        add(id, name, returned ? 'fail' : 'untested',
          returned ? `returned after ${sec(returned.hiddenMs)} but no SSE bytes were seen afterwards` : 'untested (no hidden/visible episode with a running stream)',
          returned ? lines(rel, 'client.jsonl', [returned]) : '-', returned ? '(b) mandatory onResume reconnect' : '(b) undecided');
        continue;
      }
      const same = r.result === 'same-stream';
      const short = r.hiddenMs != null && r.hiddenMs < 45000;
      const sClose = server.filter((s) => s.kind === 'sse-close' && (s.stream === r.prevStream || s.stream === r.stream));
      const sOpen = server.filter((s) => s.kind === 'sse-open' && s.stream === r.stream);
      const srvTxt = same ? (sClose.some((s) => s.stream === r.stream && s.ts < (r.cts ?? 0) ? true : false) ? 'server logged a close' : 'server saw no close of that stream') : `server: ${sClose.map((s) => `close ${s.reason}@${s.ts}`).join(',') || 'no close seen'}; reopen@${sOpen.map((s) => s.ts).join(',') || '?'}`;
      add(id, name, short ? 'untested' : same ? 'pass' : 'fail',
        `hidden ${sec(r.hiddenMs)}; ${same ? 'bytes resumed on the SAME stream without reload' : 'stream was dropped, client reconnected'}; first byte ${sec(r.msToFirstByte)} after return; n ${r.lastNBefore}->${r.firstNAfter}; ${srvTxt}${short ? ' [hidden <45 s: repeat with a full 60 s]' : ''}${n}`,
        `${lines(rel, 'client.jsonl', [r])}; ${lines(rel, 'server.log', [...sClose, ...sOpen])}`,
        short ? '(b) undecided' : same ? '(b) survives' : '(b) mandatory onResume reconnect');
    }
  }

  // P4-4 / P4-5 / P4-6 cookie + localStorage
  const loads = ev(L, 'load');
  const csets = ev(L, 'cookie-set').filter((e) => e.ok);
  const lsets = ev(L, 'ls-set');
  let p4 = 'untested'; let p5 = 'untested'; let p6 = 'untested';
  {
    const setS = csets.filter((e) => e.ctx === 'safari').at(-1);
    const stLoad = setS && loads.find((e) => e.ctx === 'standalone' && e.cts > setS.cts);
    if (setS && stLoad) {
      const ok = stLoad.cookie?.cookie && stLoad.cookie.value === setS.value;
      p4 = ok ? 'pass' : 'fail';
      add('P4-4', 'Cookie set in Safari present in standalone', p4,
        ok ? `standalone launch saw the Safari cookie (${setS.value}); SameSite=Lax cookie copied at install` : `standalone launch cookie=${JSON.stringify(stLoad.cookie)} expected ${setS.value}: NOT copied`,
        lines(rel, 'client.jsonl', [setS, stLoad]), ok ? '(c) no change' : '(c) install-first copy');
    } else add('P4-4', 'Cookie set in Safari present in standalone', 'untested', `untested (${setS ? 'no standalone launch after the Safari cookie-set' : 'no cookie set in Safari yet'}; set it BEFORE Add to Home Screen)`, '-', '(c) undecided');

    const setSt = csets.filter((e) => e.ctx === 'standalone').at(-1);
    const reload = setSt && loads.find((e) => e.ctx === 'standalone' && e.cts > setSt.cts && e.sid !== setSt.sid);
    if (setSt && reload) {
      const ok = reload.cookie?.cookie && reload.cookie.value === setSt.value;
      p5 = ok ? 'pass' : 'fail';
      add('P4-5', 'Cookie set in standalone persists across force-quit', p5,
        ok ? `relaunch saw the standalone cookie (${setSt.value})` : `relaunch cookie=${JSON.stringify(reload.cookie)} expected ${setSt.value}: LOST`,
        lines(rel, 'client.jsonl', [setSt, reload]), ok ? '(c) no change' : '(c) bearer fallback');
    } else add('P4-5', 'Cookie set in standalone persists across force-quit', 'untested', `untested (${setSt ? 'no later standalone launch (force-quit and relaunch)' : 'no cookie set inside standalone'})`, '-', '(c) undecided');

    const lsS = lsets.filter((e) => e.ctx === 'standalone').at(-1);
    if (lsS && lsS.ok === false) { p6 = 'fail'; add('P4-6', 'localStorage persistence in standalone', 'fail', 'localStorage write failed in standalone', lines(rel, 'client.jsonl', [lsS]), '(c) bearer in localStorage would not work'); }
    else {
      const lsReload = lsS && loads.find((e) => e.ctx === 'standalone' && e.cts > lsS.cts && e.sid !== lsS.sid);
      if (lsS && lsReload) {
        const ok = lsReload.ls?.value === lsS.value;
        p6 = ok ? 'pass' : 'fail';
        const firstSt = loads.find((e) => e.ctx === 'standalone');
        add('P4-6', 'localStorage persistence in standalone', p6,
          `${ok ? 'value survived relaunch' : `value lost (saw ${JSON.stringify(lsReload.ls?.value)})`}; first standalone launch saw ls origin=${firstSt?.ls?.origin ?? 'none'} (storage ${firstSt?.ls?.origin === 'safari' ? 'shared with' : 'separate from'} Safari)`,
          lines(rel, 'client.jsonl', [lsS, lsReload]), ok ? 'bearer-in-localStorage viable' : 'bearer-in-localStorage NOT viable');
      } else add('P4-6', 'localStorage persistence in standalone', 'untested', `untested (${lsS ? 'no later standalone launch' : 'no localStorage set inside standalone'})`, '-');
    }
  }

  // P4-7 / P4-8 wake lock
  {
    const wl = ev(L, 'wakelock');
    const http = wl.filter((e) => e.proto === 'http:' && e.secure === false);
    const https = wl.filter((e) => e.proto === 'https:');
    const sum = (a) => [...new Set(a.map((e) => `${e.ctx}:${e.result}`))].join(', ');
    const ok7 = http.some((e) => e.result === 'granted');
    add('P4-7', 'Wake Lock on HTTP', http.length ? (ok7 ? 'pass' : 'fail') : 'untested',
      http.length ? `${ok7 ? 'granted' : 'absent (API missing or request() rejected)'} over insecure HTTP [${sum(http)}]` : 'untested (no wakelock event from an insecure HTTP origin)',
      lines(rel, 'client.jsonl', http), http.length ? (ok7 ? '(d) no recommendation' : '(d) video fallback + recommend TLS') : '(d) undecided');
    if (https.length) {
      const ok8 = https.some((e) => e.result === 'granted');
      add('P4-8', 'Wake Lock on HTTPS', ok8 ? 'pass' : 'fail', `${ok8 ? 'granted' : 'not granted'} over HTTPS, isSecureContext=${https[0].secure} [${sum(https)}]`, lines(rel, 'client.jsonl', https), '-');
    } else {
      const why = !preflight.mkcert && !preflight.tailscale ? 'HTTPS not possible: mkcert and tailscale are absent' : 'HTTPS run not performed';
      add('P4-8', 'Wake Lock on HTTPS', 'untested', `untested (${why})`, rel('preflight.json'), '-');
    }
  }

  // P4-9 keep-awake fallback
  {
    const t = ev(L, 'keepawake-test').at(-1);
    const ans = manual.keepawakeScreenOn;
    if (!t) add('P4-9', 'Video fallback keeps screen awake', 'untested', 'untested (2-minute keep-awake test not run)', '-', '(d) technique undecided');
    else {
      const bad = t.videoResult !== 'playing' || t.hiddenCount > 0 || t.videoPaused || ans === 'no';
      const status = bad ? 'fail' : ans === 'yes' ? 'pass' : 'untested';
      add('P4-9', 'Video fallback keeps screen awake', status,
        `captureStream video: ${t.videoResult}; page hidden ${t.hiddenCount}x during ${sec(t.ms)}; video paused at end: ${t.videoPaused}; screen stayed on (your answer): ${ans ?? 'not answered'}`,
        `${lines(rel, 'client.jsonl', [t])}; manual.keepawakeScreenOn`,
        status === 'pass' ? '(d) technique = captureStream' : status === 'fail' ? '(d) technique = bundled ui/public/keepawake.mp4' : '(d) technique undecided');
    }
  }

  // P4-10 pencil
  let p10 = 'untested';
  {
    const ps = ev(L, 'pencil');
    let pen = 0; let min = null; let max = null; let distinct = 0; let tx = [null, null]; let ty = [null, null]; const other = {};
    for (const e of ps) {
      for (const [k, v] of Object.entries(e.types || {})) { if (k === 'pen') pen += v; else other[k] = (other[k] || 0) + v; }
      if (e.pressure && e.pressure.min != null) {
        min = min == null ? e.pressure.min : Math.min(min, e.pressure.min); max = max == null ? e.pressure.max : Math.max(max, e.pressure.max);
        distinct = Math.max(distinct, e.pressure.distinct || 0);
      }
      for (const [dst, src] of [[tx, e.tiltX], [ty, e.tiltY]]) if (src && src[0] != null) { dst[0] = dst[0] == null ? src[0] : Math.min(dst[0], src[0]); dst[1] = dst[1] == null ? src[1] : Math.max(dst[1], src[1]); }
    }
    const touches = ev(L, 'touch');
    const touchTxt = touches.length ? `; touch events start/end ${touches.reduce((a, e) => a + e.touchstart, 0)}/${touches.reduce((a, e) => a + e.touchend, 0)}, touchType ${JSON.stringify(touches.at(-1).types)}` : '';
    if (!pen) add('P4-10', 'Pencil pressure and tilt', 'untested', `untested (no pointerType=pen events; saw ${JSON.stringify(other)})${touchTxt}`, lines(rel, 'client.jsonl', ps), '(e) undecided');
    else {
      const varies = max > 0 && distinct >= 3 && max > min;
      p10 = varies ? 'pass' : 'fail';
      add('P4-10', 'Pencil pressure and tilt', p10,
        `${pen} pen samples; pressure min ${min} max ${max}, ${distinct} distinct values; tiltX ${tx[0]}..${tx[1]}, tiltY ${ty[0]}..${ty[1]}${touchTxt}`,
        lines(rel, 'client.jsonl', ps), varies ? '(e) pressure ok' : '(e) Pencil width fixed note');
    }
  }

  // P4-11 layout
  {
    const envs = ev(L, 'env');
    const st = envs.filter((e) => e.ctx === 'standalone' && e.orientation === 'landscape').at(-1);
    const any = envs.filter((e) => e.ctx === 'standalone').at(-1) || envs.at(-1);
    const fmt = (e) => `vv ${Math.round(e.vv.w)}x${Math.round(e.vv.h)} scale ${e.vv.scale}, dpr ${e.dpr}, inner ${e.inner.w}x${e.inner.h}, screen ${e.screen.w}x${e.screen.h}, safe-area T/R/B/L ${e.safe.top}/${e.safe.right}/${e.safe.bottom}/${e.safe.left}, ${e.orientation}, ctx ${e.ctx}`;
    if (st) add('P4-11', 'Safe-area insets and visualViewport (landscape standalone)', 'info', fmt(st), lines(rel, 'client.jsonl', [st]));
    else add('P4-11', 'Safe-area insets and visualViewport (landscape standalone)', 'untested', `untested (no landscape standalone env event)${any ? '; last seen: ' + fmt(any) : ''}`, lines(rel, 'client.jsonl', any ? [any] : []));
  }

  // P4-12 firewall
  {
    const fw = String(preflight.firewall || '');
    const off = /State = 0/.test(fw) || /disabled/i.test(fw);
    if (off) add('P4-12', 'Firewall prompt unsigned vs signed', 'untested', 'untested - firewall disabled', rel('preflight.json'));
    else if (manual.firewall_unsigned || manual.firewall_signed) add('P4-12', 'Firewall prompt unsigned vs signed', 'info', `ad-hoc fwprobe: ${manual.firewall_unsigned ?? 'not run'}; Ledge Dev Local signed fwprobe: ${manual.firewall_signed ?? 'not run'}`, 'manual.json');
    else add('P4-12', 'Firewall prompt unsigned vs signed', 'untested', `untested (fwprobe runs not reported; firewall: ${fw || 'unknown'})`, '-');
  }

  // P4-13 latency
  let p95 = null;
  {
    const lat = ev(L, 'latency');
    if (!lat.length) add('P4-13', 'Latency (50 pings)', 'untested', 'untested (no latency run)', '-', '(f) undecided');
    else {
      const last = lat.at(-1); p95 = Math.max(...lat.map((e) => e.p95));
      add('P4-13', 'Latency (50 pings)', 'info',
        `p50 ${last.p50} ms, p95 ${last.p95} ms, max ${last.max} ms (${last.ctx}, ${last.hostKind}); runs: ${lat.map((e) => `${e.ctx}/${e.hostKind} p95=${e.p95}`).join(', ')}; Wi-Fi band: ${manual.wifiBand ?? 'not noted'}`,
        lines(rel, 'client.jsonl', lat), p95 > 100 ? '(f) informational note for I6' : '(f) none');
    }
  }

  // P4-14 local network prompt
  add('P4-14', 'iPadOS "Local Network" prompt', manual.localNetPrompt ? 'info' : 'untested',
    manual.localNetPrompt ? `prompt ${manual.localNetPrompt}` : 'untested (answer not given in the page form)', 'manual', '-');

  // ---- decisions ----
  const st = (id) => rows.find((r) => r.id === id)?.status;
  const decisions = [];
  const a = st('P4-1');
  decisions.push(['a', a === 'pass' ? '.local works: pairing URL and QR use .local first, IP second (LANPolicy.pairingHost = .hostnameThenIP, default).' : a === 'fail' ? '.local fails: pairing URL and QR use the raw IP (LANPolicy.pairingHost = .ip); L2 Settings card shows both URLs with the IP first.' : 'UNDECIDED: P4-1 untested.', a === 'fail']);
  const b2 = st('P4-2'); const b3 = st('P4-3');
  const bBad = b2 === 'fail' || b3 === 'fail'; const bUnt = [b2, b3].includes('untested');
  decisions.push(['b', bBad ? 'SSE does not survive lock and/or backgrounding: L3 onResume reconnect is MANDATORY; fixed order: snapshot refetch first, SSE reopen second.' : bUnt ? `UNDECIDED: ${[b2 === 'untested' && 'P4-2', b3 === 'untested' && 'P4-3'].filter(Boolean).join(', ')} untested${b2 === 'pass' || b3 === 'pass' ? ' (the tested one survived)' : ''}.` : 'SSE survives lock and backgrounding: keep the same code path (cheap) and keep the banner delay at 3 s unchanged.', false]);
  let c; let cMoves = false;
  if (p5 === 'fail') { c = `Cookie lost in standalone (P4-5 fail${p4 === 'fail' ? ', P4-4 fail' : ''}): fallback credential. L1: LANPolicy.acceptBearerDeviceToken = true; PairedDeviceAuth.authorize accepts Authorization: Bearer <deviceToken> only together with X-Ledge: 1; POST /lan/pair returns data.token when X-Ledge-Bearer: 1. L3: PWA_BEARER_FALLBACK = true, token in localStorage['ledge.device.v1'], installBearerFetch() on same-origin /api/* and /lan/*.${p6 === 'fail' ? ' WARNING: P4-6 shows localStorage also fails in standalone, so the bearer fallback is not viable either; escalate.' : ''}`; cMoves = true; }
  else if (p4 === 'fail') { c = `Only P4-4 fails (pre-install cookie not copied${p5 === 'untested' ? '; P4-5 untested, rerun it to rule out the bearer branch' : ''}): keep the cookie; L2 Settings copy and docs/qa/ipad-checklist.md say "Add to Home Screen first, then pair inside the installed app".`; }
  else if (p4 === 'pass' && p5 === 'pass') c = 'Cookie survives install and force-quit in standalone: no change (cookie only, acceptBearerDeviceToken = false).';
  else c = `UNDECIDED: P4-4 ${p4}, P4-5 ${p5}.`;
  decisions.push(['c', c, cMoves]);
  const d = st('P4-7'); const d9 = st('P4-9');
  const tech = d9 === 'pass' ? 'captureStream' : d9 === 'fail' ? 'bundled ui/public/keepawake.mp4' : 'undecided (P4-9 untested)';
  decisions.push(['d', d === 'fail' ? `Wake Lock absent over HTTP (absent = API missing or request() rejected): L3 ships the video keep-awake fallback, technique ${tech}; L2 "This device" panel recommends TLS.` : d === 'pass' ? 'Wake Lock present over HTTP: no recommendation.' : 'UNDECIDED: P4-7 untested.', d === 'fail']);
  decisions.push(['e', p10 === 'fail' ? 'Pencil pressure absent or constant: L2 shows nothing extra; one-line note to U7 owner (pressureToWidth already falls back to 2.5 px); record "Pencil width fixed" in ipad-checklist.md.' : p10 === 'pass' ? 'Pencil pressure varies (tilt as measured): no action.' : 'UNDECIDED: P4-10 untested (needs pointerType=pen).', false]);
  decisions.push(['f', p95 == null ? 'UNDECIDED: P4-13 untested.' : p95 > 100 ? `p95 ${p95} ms > 100 ms: informational note for I6 (stroke drawing is local, no change).` : `p95 ${p95} ms <= 100 ms: no note needed.`, false]);

  return { rows, decisions: decisions.map(([rule, text, moves]) => ({ rule, text, moves })), noTraffic, preflight, manual };
}

export function render(r) {
  const out = [];
  out.push('| Probe | Observation | Evidence path | Rule hit |', '|---|---|---|---|');
  const cell = (s) => String(s).replace(/\|/g, '/').replace(/\n/g, ' ');
  for (const x of r.rows) out.push(`| ${x.id} ${x.probe} | ${x.status === 'untested' ? '' : `**${x.status}** `}${cell(x.obs)} | ${cell(x.evidence)} | ${cell(x.rule)} |`);
  out.push('', '### Decisions');
  for (const d of r.decisions) out.push(`- **(${d.rule})** ${d.text}`);
  const moves = r.decisions.filter((d) => d.moves).map((d) => d.rule);
  out.push('', moves.length ? `Contract lines move for rule(s) ${moves.join(', ')}: write docs/spikes/CHANGE-P4.md.` : 'No contract line moves: no CHANGE-P4.md needed (unless a row is still untested).');
  return out.join('\n');
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const a = process.argv.slice(2); const o = { out: path.join(HERE, 'out'), json: false, includeLoopback: false, manual: undefined };
  for (let i = 0; i < a.length; i++) {
    if (a[i] === '--out') o.out = path.resolve(a[++i]);
    else if (a[i] === '--manual') o.manual = path.resolve(a[++i]);
    else if (a[i] === '--json') o.json = true;
    else if (a[i] === '--include-loopback') o.includeLoopback = true;
    else { console.error(`unknown argument ${a[i]}`); process.exit(2); }
  }
  const L = load(o.out, { includeLoopback: o.includeLoopback, manualFile: o.manual });
  const res = analyze(L);
  if (res.noTraffic) console.error('note: no device traffic found in ' + o.out + (o.includeLoopback ? '' : ' (loopback traffic is ignored; use --include-loopback for self-tests)'));
  console.log(o.json ? JSON.stringify(res, null, 2) : render(res));
}
