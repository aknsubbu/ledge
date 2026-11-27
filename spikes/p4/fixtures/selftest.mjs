#!/usr/bin/env node
// Drives analyze.mjs with synthetic out/ directories, one per decision branch.
//   node spikes/p4/fixtures/selftest.mjs
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import assert from 'node:assert/strict';
import { load, analyze } from '../analyze.mjs';

const IP = '192.168.1.50';
function scenario(name, { events, server = [], manual = null, preflight = { firewall: 'Firewall is enabled. (State = 1)', mkcert: null, tailscale: null } }) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `p4-${name}-`));
  fs.writeFileSync(path.join(dir, 'client.jsonl'), events.map((e) => JSON.stringify({ ts: e.cts, ip: IP, ...e })).join('\n') + '\n');
  fs.writeFileSync(path.join(dir, 'server.log'), server.join('\n') + '\n');
  fs.writeFileSync(path.join(dir, 'preflight.json'), JSON.stringify(preflight));
  if (manual) fs.writeFileSync(path.join(dir, 'manual.json'), JSON.stringify(manual));
  const r = analyze(load(dir));
  fs.rmSync(dir, { recursive: true, force: true });
  return r;
}
const row = (r, id) => r.rows.find((x) => x.id === id);
const dec = (r, k) => r.decisions.find((d) => d.rule === k).text;

let t = 1_000_000;
const e = (type, o = {}) => ({ type, cts: (t += 1000), ctx: 'safari', sid: 'S1', proto: 'http:', hostKind: 'ip', host: `${IP}:47890`, ...o });
const pen = (pressures) => ({ n: pressures.length, types: { pen: pressures.length }, strokes: 1, pressure: { min: Math.min(...pressures), max: Math.max(...pressures), distinct: new Set(pressures).size }, tiltX: [-20, 30], tiltY: [-5, 5] });
const resume = (label, result, hiddenMs = 61000) => e('sse-resume', { label, result, hiddenMs, msToFirstByte: 120, stream: result === 'same-stream' ? 'a-1' : 'a-2', prevStream: 'a-1', lastNBefore: 40, firstNAfter: result === 'same-stream' ? 101 : 1 });
const envLandscape = e('env', { ctx: 'standalone', orientation: 'landscape', dpr: 2, screen: { w: 1194, h: 834 }, inner: { w: 1194, h: 834 }, vv: { w: 1194, h: 834, scale: 1 }, safe: { top: '24px', right: '0px', bottom: '20px', left: '0px' } });

// ---- all pass ----
{
  const ev = [
    e('load', { hostKind: 'local' }),
    resume('lock', 'same-stream'), resume('background', 'same-stream'),
    e('cookie-set', { ctx: 'safari', ok: true, value: 'safari.aa' }),
    e('load', { ctx: 'standalone', sid: 'S2', cookie: { cookie: true, value: 'safari.aa', origin: 'safari' }, ls: { present: false } }),
    e('cookie-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.bb' }),
    e('ls-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.cc' }),
    e('load', { ctx: 'standalone', sid: 'S3', cookie: { cookie: true, value: 'standalone.bb', origin: 'standalone' }, ls: { present: true, value: 'standalone.cc', origin: 'standalone' } }),
    e('wakelock', { secure: false, has: true, result: 'granted' }),
    e('keepawake-test', { videoResult: 'playing', hiddenCount: 0, videoPaused: false, ms: 120000 }),
    e('pencil', pen([0.1, 0.3, 0.5, 0.9])), envLandscape,
    e('latency', { p50: 3, p95: 8, max: 20, ctx: 'safari', hostKind: 'ip' }),
    e('manual', { key: 'localNetPrompt', value: 'shown' }), e('manual', { key: 'keepawakeScreenOn', value: 'yes' }),
  ];
  const r = scenario('pass', { events: ev, manual: { firewall_unsigned: 'prompt-allow', firewall_signed: 'no-prompt' } });
  assert.equal(row(r, 'P4-1').status, 'pass'); assert.match(dec(r, 'a'), /\.local first/);
  assert.equal(row(r, 'P4-2').status, 'pass'); assert.equal(row(r, 'P4-3').status, 'pass'); assert.match(dec(r, 'b'), /survives/);
  assert.equal(row(r, 'P4-4').status, 'pass'); assert.equal(row(r, 'P4-5').status, 'pass'); assert.equal(row(r, 'P4-6').status, 'pass'); assert.match(dec(r, 'c'), /no change/);
  assert.equal(row(r, 'P4-7').status, 'pass'); assert.match(dec(r, 'd'), /no recommendation/);
  assert.equal(row(r, 'P4-8').status, 'untested'); assert.match(row(r, 'P4-8').obs, /mkcert and tailscale are absent/);
  assert.equal(row(r, 'P4-9').status, 'pass'); assert.equal(row(r, 'P4-10').status, 'pass'); assert.match(dec(r, 'e'), /varies/);
  assert.equal(row(r, 'P4-11').status, 'info'); assert.equal(row(r, 'P4-12').status, 'info'); assert.match(dec(r, 'f'), /no note/);
  assert.equal(r.decisions.some((d) => d.moves), false);
}

// ---- all fail ----
{
  const ev = [
    e('load'), resume('lock', 'reconnected'), resume('background', 'reconnected'),
    e('cookie-set', { ctx: 'safari', ok: true, value: 'safari.aa' }),
    e('load', { ctx: 'standalone', sid: 'S2', cookie: { cookie: false }, ls: { present: false } }),
    e('cookie-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.bb' }),
    e('ls-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.cc' }),
    e('load', { ctx: 'standalone', sid: 'S3', cookie: { cookie: false }, ls: { present: false } }),
    e('wakelock', { secure: false, has: false, result: 'absent' }),
    e('keepawake-test', { videoResult: 'playing', hiddenCount: 1, videoPaused: false, ms: 120000 }),
    e('pencil', pen([0.5, 0.5, 0.5])),
    e('latency', { p50: 60, p95: 150, max: 300, ctx: 'safari', hostKind: 'ip' }),
  ];
  const server = ['sse-close s1-aa 1000100 client-close sent=40 stream=a-1', 'sse-open s2-bb 1060000 stream=a-2'];
  const r = scenario('fail', { events: ev, server, manual: { localName: 'failed' } });
  assert.equal(row(r, 'P4-1').status, 'fail'); assert.match(dec(r, 'a'), /raw IP/);
  assert.equal(row(r, 'P4-2').status, 'fail'); assert.match(row(r, 'P4-2').obs, /close client-close@1000100/);
  assert.match(dec(r, 'b'), /MANDATORY/);
  assert.equal(row(r, 'P4-4').status, 'fail'); assert.equal(row(r, 'P4-5').status, 'fail'); assert.equal(row(r, 'P4-6').status, 'fail');
  assert.match(dec(r, 'c'), /Bearer/); assert.match(dec(r, 'c'), /P4-6 shows localStorage also fails/);
  assert.equal(row(r, 'P4-7').status, 'fail'); assert.match(dec(r, 'd'), /keepawake\.mp4/); assert.match(dec(r, 'd'), /recommends TLS/);
  assert.equal(row(r, 'P4-9').status, 'fail'); assert.equal(row(r, 'P4-10').status, 'fail'); assert.match(dec(r, 'e'), /Pencil width fixed/);
  assert.match(dec(r, 'f'), /> 100 ms/);
  assert.deepEqual(r.decisions.filter((d) => d.moves).map((d) => d.rule), ['a', 'c', 'd']);
}

// ---- only P4-4 fails: keep cookie, install-first copy ----
{
  const ev = [
    e('cookie-set', { ctx: 'safari', ok: true, value: 'safari.aa' }),
    e('load', { ctx: 'standalone', sid: 'S2', cookie: { cookie: false }, ls: { present: false } }),
    e('cookie-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.bb' }),
    e('load', { ctx: 'standalone', sid: 'S3', cookie: { cookie: true, value: 'standalone.bb', origin: 'standalone' }, ls: { present: false } }),
  ];
  const r = scenario('p4only', { events: ev });
  assert.equal(row(r, 'P4-4').status, 'fail'); assert.equal(row(r, 'P4-5').status, 'pass');
  assert.match(dec(r, 'c'), /Only P4-4 fails/); assert.match(dec(r, 'c'), /Add to Home Screen first/);
  assert.equal(r.decisions.find((d) => d.rule === 'c').moves, false);
}

// ---- only P4-5 fails: bearer ----
{
  const ev = [
    e('cookie-set', { ctx: 'safari', ok: true, value: 'safari.aa' }),
    e('load', { ctx: 'standalone', sid: 'S2', cookie: { cookie: true, value: 'safari.aa', origin: 'safari' }, ls: { present: false } }),
    e('cookie-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.bb' }),
    e('ls-set', { ctx: 'standalone', sid: 'S2', ok: true, value: 'standalone.cc' }),
    e('load', { ctx: 'standalone', sid: 'S3', cookie: { cookie: false }, ls: { present: true, value: 'standalone.cc' } }),
  ];
  const r = scenario('p5only', { events: ev });
  assert.equal(row(r, 'P4-4').status, 'pass'); assert.equal(row(r, 'P4-5').status, 'fail'); assert.equal(row(r, 'P4-6').status, 'pass');
  assert.match(dec(r, 'c'), /acceptBearerDeviceToken = true/); assert.doesNotMatch(dec(r, 'c'), /WARNING/);
}

// ---- short hidden episode, unlabeled episodes, no data ----
{
  const r = scenario('short', { events: [resume(undefined, 'same-stream', 20000), resume(undefined, 'same-stream', 61000)] });
  assert.equal(row(r, 'P4-2').status, 'untested'); assert.match(row(r, 'P4-2').obs, /repeat/);
  assert.equal(row(r, 'P4-3').status, 'pass'); assert.match(row(r, 'P4-3').obs, /assumed second = background/);
  assert.match(dec(r, 'b'), /UNDECIDED/);
  const empty = scenario('empty', { events: [] });
  assert.equal(empty.noTraffic, true); assert.ok(empty.decisions.every((d) => /UNDECIDED/.test(d.text) || d.rule === 'c'));
  const fwOff = scenario('fwoff', { events: [], preflight: { firewall: 'Firewall is disabled. (State = 0)' } });
  assert.match(row(fwOff, 'P4-12').obs, /firewall disabled/);
}
console.log('p4 analyze selftest: all scenarios ok');
