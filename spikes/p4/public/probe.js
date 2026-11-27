'use strict';
// P4 probe page logic. Every event is POSTed to /log with the client clock (cts); gaps are
// always computed on the client clock only. Events are buffered while the iPad is locked.
(() => {
  const $ = (id) => document.getElementById(id);
  const rnd = () => Math.random().toString(16).slice(2, 10);
  const sid = rnd(); // one per page load
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); return true; } catch { return false; } },
  };
  let cidFresh = false;
  let cid = store.get('p4.cid');
  if (!cid) { cid = rnd(); cidFresh = true; store.set('p4.cid', cid); }
  const standalone = !!(navigator.standalone || (window.matchMedia && matchMedia('(display-mode: standalone)').matches));
  const ctx = standalone ? 'standalone' : 'safari';
  const hostKind = /\.local(:\d+)?$/i.test(location.host) ? 'local' : /^(\[|\d+\.\d+\.\d+\.\d+)/.test(location.host) ? 'ip' : 'other';
  const BOOT = window.BOOT || {};

  // ---------- logging ----------
  const queue = []; let flushing = false;
  const logEl = $('log');
  function show(ev) {
    const d = document.createElement('div');
    const { type, cts, sid: _s, cid: _c, ctx: _x, host: _h, proto: _p, vis: _v, ...rest } = ev;
    const s = JSON.stringify(rest);
    d.textContent = `${new Date(cts).toISOString().slice(11, 23)} ${type} ${s.length > 220 ? s.slice(0, 220) + '...' : s}`;
    logEl.prepend(d);
    while (logEl.childNodes.length > 60) logEl.removeChild(logEl.lastChild);
  }
  async function flush() {
    if (flushing) return; flushing = true;
    try {
      while (queue.length) {
        const r = await fetch('/log', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(queue[0]), keepalive: true });
        if (!r.ok) throw new Error('log ' + r.status);
        queue.shift();
      }
    } catch { setTimeout(flush, 2000); }
    flushing = false;
  }
  function log(type, data = {}) {
    const ev = { type, cts: Date.now(), sid, cid, ctx, host: location.host, proto: location.protocol, hostKind, vis: document.visibilityState, ...data };
    show(ev); queue.push(ev); flush(); return ev;
  }

  // ---------- environment ----------
  function insets() {
    const cs = getComputedStyle($('safe'));
    return { top: cs.paddingTop, right: cs.paddingRight, bottom: cs.paddingBottom, left: cs.paddingLeft };
  }
  function logEnv(reason) {
    const vv = window.visualViewport || {};
    log('env', {
      reason, secure: window.isSecureContext, ua: navigator.userAgent, dpr: window.devicePixelRatio,
      screen: { w: screen.width, h: screen.height }, inner: { w: innerWidth, h: innerHeight },
      vv: { w: vv.width, h: vv.height, scale: vv.scale, offsetLeft: vv.offsetLeft, offsetTop: vv.offsetTop },
      orientation: (vv.width || innerWidth) > (vv.height || innerHeight) ? 'landscape' : 'portrait',
      safe: insets(), navStandalone: navigator.standalone, displayModeStandalone: !!(window.matchMedia && matchMedia('(display-mode: standalone)').matches),
      wakeLockApi: 'wakeLock' in navigator, maxTouchPoints: navigator.maxTouchPoints, pointerEvents: 'PointerEvent' in window,
    });
  }
  let envT; const envDebounced = (r) => { clearTimeout(envT); envT = setTimeout(() => logEnv(r), 600); };
  window.addEventListener('resize', () => envDebounced('resize'));
  window.addEventListener('orientationchange', () => envDebounced('orientationchange'));

  $('badges').textContent = `ctx=${ctx}  host=${location.host}  kind=${hostKind}  secure=${window.isSecureContext}  proto=${location.protocol}`;
  for (const u of BOOT.urls || []) {
    const d = document.createElement('div'); const a = document.createElement('a');
    a.href = u + '/'; a.textContent = u; d.append(u === location.origin ? '* ' : '', a); $('urls').append(d);
  }

  // ---------- storage / cookie ----------
  const whoami = async () => (await fetch('/whoami?ctx=' + ctx, { cache: 'no-store', credentials: 'same-origin' })).json();
  const lsRead = () => { const v = store.get('p4'); return { present: !!v, value: v, origin: v ? v.split('.')[0] : null }; };
  function out(id, obj) { $(id).textContent = JSON.stringify(obj); }
  async function cookieSet() {
    const r = await (await fetch('/set-cookie?ctx=' + ctx, { cache: 'no-store', credentials: 'same-origin' })).json();
    log('cookie-set', { ok: !!r.set, value: r.value }); out('state-out', r); return r;
  }
  async function cookieGet(trigger) { const j = await whoami(); log('cookie-check', { trigger, cookie: j }); out('state-out', j); return j; }
  function lsSet() { const v = `${ctx}.${rnd()}`; const ok = store.set('p4', v); log('ls-set', { ok, value: v }); out('state-out', { ls: v, ok }); }
  function lsGet() { const r = lsRead(); log('ls-check', { ls: r }); out('state-out', r); }

  // ---------- wake lock / keep-awake ----------
  let sentinel = null;
  async function tryWake(trigger) {
    const has = 'wakeLock' in navigator; let result;
    if (!has) result = 'absent';
    else {
      try {
        sentinel = await navigator.wakeLock.request('screen'); result = 'granted';
        sentinel.addEventListener('release', () => log('wakelock-release'));
      } catch (e) { result = `error:${e.name}:${e.message}`; }
    }
    const ev = log('wakelock', { trigger, has, secure: window.isSecureContext, result });
    $('wl-out').textContent = `wake lock: ${result}`; return ev;
  }
  let kvStarted = false;
  async function startVideo() {
    const c = document.createElement('canvas'); c.width = c.height = 16;
    const hasCapture = typeof c.captureStream === 'function';
    let result;
    if (!hasCapture) result = 'absent';
    else {
      try {
        const g = c.getContext('2d'); let t = 0;
        if (!kvStarted) { setInterval(() => { g.fillStyle = `hsl(${(t += 37) % 360},60%,50%)`; g.fillRect(0, 0, 16, 16); }, 400); }
        const v = $('kv'); v.muted = true; v.loop = true; v.setAttribute('playsinline', ''); v.srcObject = c.captureStream(5);
        await v.play(); result = 'playing'; kvStarted = true;
      } catch (e) { result = `error:${e.name}:${e.message}`; }
    }
    log('video-fallback', { hasCapture, result }); $('wl-out').textContent += ` | video: ${result}`; return result;
  }
  let ka = null;
  async function keepAwakeTest() {
    if (ka) return;
    const result = await startVideo();
    ka = { start: Date.now(), hidden: 0, hiddenAt: null, result };
    log('keepawake-start', { videoResult: result });
    const tick = setInterval(() => {
      const left = Math.max(0, 120 - Math.round((Date.now() - ka.start) / 1000));
      $('ka-clock').textContent = `${left}s`;
      log('heartbeat', { src: 'keepawake', left });
      if (left === 0) {
        clearInterval(tick);
        const v = $('kv');
        log('keepawake-test', { videoResult: ka.result, hiddenCount: ka.hidden, videoPaused: v.paused, ms: Date.now() - ka.start });
        $('ka-answer').hidden = false; ka.done = true;
      }
    }, 5000);
  }

  // ---------- visibility / lifecycle ----------
  let armed = null; let hiddenAt = null; let hiddenLabel = null; let probe = null;
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') {
      hiddenAt = Date.now(); hiddenLabel = armed; armed = null;
      if (ka && !ka.done) ka.hidden++;
      log('visibility', { state: 'hidden', label: hiddenLabel, lastN: sse.lastN, stream: sse.id });
    } else {
      const hiddenMs = hiddenAt ? Date.now() - hiddenAt : null;
      log('visibility', { state: 'visible', hiddenMs, label: hiddenLabel, stream: sse.id, lastN: sse.lastN });
      if (sse.running) {
        probe = { tv: Date.now(), streamId: sse.id, hiddenMs, label: hiddenLabel, lastNBefore: sse.lastN, done: false };
        const p = probe;
        setTimeout(() => { if (!p.done && probe === p && sse.running) { log('sse-resume-stall', { stream: sse.id }); openSse('stall-after-visible'); } }, 6000);
      }
      flush();
    }
  });
  window.addEventListener('pagehide', (e) => log('pagehide', { persisted: e.persisted }));
  window.addEventListener('pageshow', (e) => log('pageshow', { persisted: e.persisted }));
  document.addEventListener('freeze', () => log('freeze'));
  document.addEventListener('resume', () => log('resume'));
  window.addEventListener('online', () => log('online'));
  window.addEventListener('offline', () => log('offline'));

  // ---------- SSE via fetch + ReadableStream ----------
  const sse = { id: null, ctrl: null, running: false, lastN: null, lastMsgAt: 0, seq: 0, openedAt: 0 };
  let sseTimer = null;
  async function openSse(reason) {
    if (sse.ctrl) { const old = sse.ctrl; sse.ctrl = null; old.abort(); }
    const ctrl = new AbortController(); const prev = sse.id;
    const id = `${sid}-${++sse.seq}`;
    Object.assign(sse, { id, ctrl, running: true, openedAt: Date.now() });
    log('sse-open-req', { stream: id, prevStream: prev, reason });
    try {
      const r = await fetch(`/sse?cid=${cid}&sid=${sid}&stream=${id}&ctx=${ctx}`, { signal: ctrl.signal, cache: 'no-store' });
      const rd = r.body.getReader(); const dec = new TextDecoder(); let buf = '';
      for (;;) {
        const { done, value } = await rd.read();
        if (done) throw new Error('eof');
        buf += dec.decode(value, { stream: true });
        let i;
        while ((i = buf.indexOf('\n\n')) >= 0) { const block = buf.slice(0, i); buf = buf.slice(i + 2); onBlock(block, id); }
      }
    } catch (e) {
      if (sse.ctrl !== ctrl) return; // replaced or stopped by us
      log('sse-error', { stream: id, err: String(e), lastN: sse.lastN });
      if (sse.running) setTimeout(() => { if (sse.running && sse.ctrl === ctrl) openSse('error'); }, 1000);
    }
  }
  function onBlock(block, id) {
    const now = Date.now();
    if (probe && !probe.done) {
      probe.done = true;
      let first = null; const m = /^data: (.*)$/m.exec(block); if (m) { try { first = JSON.parse(m[1]).n; } catch { /* ping */ } }
      log('sse-resume', { result: id === probe.streamId ? 'same-stream' : 'reconnected', stream: id, prevStream: probe.streamId,
        msToFirstByte: now - probe.tv, hiddenMs: probe.hiddenMs, label: probe.label, lastNBefore: probe.lastNBefore, firstNAfter: first });
    }
    const m = /^data: (.*)$/m.exec(block);
    if (!m) return;
    let msg; try { msg = JSON.parse(m[1]); } catch { return; }
    if (sse.lastMsgAt && now - sse.lastMsgAt > 3000) log('sse-gap', { stream: id, gapMs: now - sse.lastMsgAt, fromN: sse.lastN, toN: msg.n });
    sse.lastN = msg.n; sse.lastMsgAt = now;
  }
  function sseUi() {
    if (!sse.running) { $('sse-clock').textContent = '-'; return; }
    const age = Math.round((Date.now() - sse.openedAt) / 1000);
    $('sse-clock').textContent = `${age}s  n=${sse.lastN}`;
    $('sse-state').textContent = `stream=${sse.id} lastN=${sse.lastN} armed=${armed || '-'}`;
    $('sse-step').textContent = age < 30 ? `Hold 30 s (${30 - age} left), then tap Arm: LOCK and press the side button for 60 s.`
      : `Held ${age}s. Arm LOCK, lock 60 s, unlock. Then arm SWITCH APP, go to another app 60 s, come back.`;
  }
  function startSse() { if (sseTimer) clearInterval(sseTimer); sseTimer = setInterval(sseUi, 1000); openSse('start'); }
  function stopSse() { sse.running = false; if (sse.ctrl) { const c = sse.ctrl; sse.ctrl = null; c.abort(); } log('sse-stop', { stream: sse.id }); sseUi(); }

  // ---------- Pencil / touch ----------
  const pad = $('pad'); const g = pad.getContext('2d');
  function sizePad() { pad.width = pad.clientWidth * 2; pad.height = pad.clientHeight * 2; g.fillStyle = '#0b0f14'; g.fillRect(0, 0, pad.width, pad.height); }
  sizePad(); window.addEventListener('resize', sizePad);
  const newStats = () => ({ n: 0, types: {}, pMin: null, pMax: null, pSet: new Set(), tiltX: [null, null], tiltY: [null, null], strokes: 0 });
  let stats = newStats(); let flushT = null; let last = null;
  const mm = (arr, v) => { arr[0] = arr[0] === null ? v : Math.min(arr[0], v); arr[1] = arr[1] === null ? v : Math.max(arr[1], v); };
  function pointerEv(e) {
    const t = e.pointerType; stats.n++; stats.types[t] = (stats.types[t] || 0) + 1;
    if (t === 'pen' || t === 'mouse' || t === 'touch') {
      if (t === 'pen') {
        stats.pMin = stats.pMin === null ? e.pressure : Math.min(stats.pMin, e.pressure);
        stats.pMax = stats.pMax === null ? e.pressure : Math.max(stats.pMax, e.pressure);
        if (stats.pSet.size < 200) stats.pSet.add(Math.round(e.pressure * 1000));
        mm(stats.tiltX, e.tiltX); mm(stats.tiltY, e.tiltY);
      }
    }
    $('pencil-state').textContent = `${t} pressure=${e.pressure.toFixed(3)} tiltX=${e.tiltX} tiltY=${e.tiltY}`;
  }
  function schedulePencilLog() { clearTimeout(flushT); flushT = setTimeout(() => { if (stats.n) { log('pencil', { n: stats.n, types: stats.types, strokes: stats.strokes, pressure: { min: stats.pMin, max: stats.pMax, distinct: stats.pSet.size }, tiltX: stats.tiltX, tiltY: stats.tiltY }); stats = newStats(); } }, 1200); }
  pad.addEventListener('pointerdown', (e) => { pad.setPointerCapture(e.pointerId); stats.strokes++; last = [e.offsetX * 2, e.offsetY * 2]; pointerEv(e); e.preventDefault(); });
  pad.addEventListener('pointermove', (e) => {
    if (e.buttons === 0 && e.pointerType !== 'pen') return;
    pointerEv(e);
    if (last) { g.strokeStyle = '#ffbe3c'; g.lineCap = 'round'; g.lineWidth = 2 + e.pressure * 14; g.beginPath(); g.moveTo(last[0], last[1]); last = [e.offsetX * 2, e.offsetY * 2]; g.lineTo(last[0], last[1]); g.stroke(); }
  });
  const up = (e) => { pointerEv(e); last = null; schedulePencilLog(); };
  pad.addEventListener('pointerup', up); pad.addEventListener('pointercancel', up);
  let tc = { touchstart: 0, touchend: 0, touchcancel: 0, maxTouches: 0, types: {}, force: [null, null] }; let tT = null;
  function touchEv(e) {
    tc[e.type]++; tc.maxTouches = Math.max(tc.maxTouches, e.touches.length);
    for (const t of e.changedTouches) { tc.types[t.touchType || 'n/a'] = (tc.types[t.touchType || 'n/a'] || 0) + 1; if (typeof t.force === 'number') mm(tc.force, t.force); }
    clearTimeout(tT); tT = setTimeout(() => { log('touch', tc); tc = { touchstart: 0, touchend: 0, touchcancel: 0, maxTouches: 0, types: {}, force: [null, null] }; }, 1200);
  }
  for (const n of ['touchstart', 'touchend', 'touchcancel']) pad.addEventListener(n, touchEv, { passive: true });

  // ---------- latency ----------
  async function pings() {
    const t = [];
    for (let i = 0; i < 50; i++) { const t0 = performance.now(); await fetch('/ping?i=' + i, { cache: 'no-store' }); t.push(performance.now() - t0); }
    const s = [...t].sort((a, b) => a - b); const pct = (p) => s[Math.max(0, Math.ceil(p * s.length) - 1)];
    const r = { n: t.length, p50: pct(0.5), p95: pct(0.95), max: s[s.length - 1], min: s[0], mean: t.reduce((a, b) => a + b, 0) / t.length };
    for (const k of Object.keys(r)) if (k !== 'n') r[k] = Math.round(r[k] * 10) / 10;
    log('latency', { ...r, times: t.map((x) => Math.round(x * 10) / 10) }); out('ping-out', r); return r;
  }

  // ---------- manual answers ----------
  for (const k of ['localName', 'localNetPrompt', 'wifiBand']) {
    const el = $('m-' + k); const saved = store.get('p4.m.' + k); if (saved) el.value = saved;
    el.addEventListener('change', () => { store.set('p4.m.' + k, el.value); log('manual', { key: k, value: el.value }); });
  }
  $('b-ka-yes').onclick = () => { log('manual', { key: 'keepawakeScreenOn', value: 'yes' }); $('ka-answer').hidden = true; ka = null; };
  $('b-ka-no').onclick = () => { log('manual', { key: 'keepawakeScreenOn', value: 'no' }); $('ka-answer').hidden = true; ka = null; };

  // ---------- wiring ----------
  $('b-env').onclick = () => logEnv('button');
  $('b-sse').onclick = startSse; $('b-sse-stop').onclick = stopSse;
  $('b-arm-lock').onclick = () => { armed = 'lock'; log('arm', { label: 'lock' }); };
  $('b-arm-bg').onclick = () => { armed = 'background'; log('arm', { label: 'background' }); };
  $('b-cset').onclick = cookieSet; $('b-cget').onclick = () => cookieGet('button');
  $('b-lset').onclick = lsSet; $('b-lget').onclick = lsGet;
  $('b-wl').onclick = () => tryWake('button'); $('b-video').onclick = startVideo;
  $('b-ka').onclick = keepAwakeTest; $('b-ping').onclick = pings;
  $('b-quick').onclick = async () => { logEnv('quick'); await tryWake('quick'); await cookieGet('quick'); lsGet(); await pings(); };

  // ---------- on every load: zero taps ----------
  (async () => {
    logEnv('load');
    let cookie = null; try { cookie = await whoami(); } catch (e) { cookie = { error: String(e) }; }
    log('load', { cookie, ls: lsRead(), cidFresh, navStandalone: navigator.standalone, secure: window.isSecureContext, insets: insets(), referrer: document.referrer });
    out('state-out', { cookie, ls: lsRead() });
    tryWake('load');
  })();
})();
