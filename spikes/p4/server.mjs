#!/usr/bin/env node
// P4 probe server: iPad Safari over the LAN. Node >= 22, built-ins only.
//
//   node server.mjs --lan [--iface en0] [--port 47890] [--cert f --key f] [--out dir]
//   node server.mjs --loopback-only            (self-test: 127.0.0.1 only)
//   node server.mjs --bind 192.168.1.20,10.0.0.5
//
// Safety: never binds 0.0.0.0 or ::. Only private addresses (same table as L1's
// InterfaceSelector.isPrivate) plus 127.0.0.1 when --loopback / --loopback-only is given.
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import zlib from 'node:zlib';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));

// ---------- address policy ----------
export function isPrivate(addr) {
  if (typeof addr !== 'string') return false;
  if (net.isIPv4(addr)) {
    const [a, b] = addr.split('.').map(Number);
    if (a === 10) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 169 && b === 254) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
    return false;
  }
  if (net.isIPv6(addr)) {
    if (addr.includes('%') || addr.includes('.')) return false; // zone ids, v4-mapped
    const first = addr.split(':')[0];
    if (!first) return false; // "::", "::1"
    return (parseInt(first, 16) & 0xfe00) === 0xfc00; // fc00::/7
  }
  return false;
}
const isLoopback = (a) => a === '127.0.0.1';
const stripMapped = (a) => (a || '').replace(/^::ffff:/i, '');

export function detectPrivateAddresses(iface) {
  const out = [];
  for (const [name, list] of Object.entries(os.networkInterfaces())) {
    if (/^(lo|awdl|llw)/.test(name)) continue;
    if (iface && name !== iface) continue;
    for (const a of list || []) {
      if (a.internal) continue;
      if (isPrivate(a.address)) out.push({ name, address: a.address, family: net.isIPv6(a.address) ? 6 : 4 });
    }
  }
  return out;
}

// ---------- args ----------
function parseArgs(argv) {
  const o = { port: 47890, bind: [], lan: false, loopback: false, loopbackOnly: false, iface: null, cert: null, key: null, out: path.join(HERE, 'out') };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const val = () => { const v = argv[++i]; if (v === undefined) die(`missing value for ${a}`); return v; };
    if (a === '--port') o.port = Number(val());
    else if (a === '--bind') o.bind.push(...val().split(',').map((s) => s.trim()).filter(Boolean));
    else if (a === '--lan') o.lan = true;
    else if (a === '--iface') o.iface = val();
    else if (a === '--loopback') o.loopback = true;
    else if (a === '--loopback-only') o.loopbackOnly = true;
    else if (a === '--cert') o.cert = val();
    else if (a === '--key') o.key = val();
    else if (a === '--out') o.out = path.resolve(val());
    else if (a === '-h' || a === '--help') { console.log(fs.readFileSync(fileURLToPath(import.meta.url), 'utf8').split('\n').slice(1, 11).join('\n')); process.exit(0); }
    else die(`unknown argument ${a}`);
  }
  return o;
}
function die(msg) { console.error(`p4-server: ${msg}`); process.exit(2); }

export function resolveBinds(o) {
  const hosts = [];
  for (const b of o.bind) {
    if (b === '0.0.0.0' || b === '::' || b === '0:0:0:0:0:0:0:0') die(`refusing to bind wildcard address ${b}`);
    if (isLoopback(b) || b === '::1') die(`${b} is loopback; use --loopback / --loopback-only`);
    if (!isPrivate(b)) die(`refusing to bind non-private address ${b}`);
    hosts.push({ name: 'manual', address: b });
  }
  if (o.lan) {
    const found = detectPrivateAddresses(o.iface);
    if (!found.length) die(`no private LAN address found${o.iface ? ` on ${o.iface}` : ''}. Interfaces: ${Object.keys(os.networkInterfaces()).join(', ')}`);
    hosts.push(...found);
  }
  if (o.loopback || o.loopbackOnly) hosts.push({ name: 'lo0', address: '127.0.0.1' });
  const seen = new Set();
  const uniq = hosts.filter((h) => (seen.has(h.address) ? false : seen.add(h.address)));
  if (!uniq.length) die('nothing to bind: pass --lan, --bind <ip> or --loopback-only');
  if (o.loopbackOnly && uniq.some((h) => !isLoopback(h.address))) die('--loopback-only cannot be combined with LAN addresses');
  return uniq;
}

// ---------- helpers ----------
function which(cmd) {
  for (const d of (process.env.PATH || '').split(':')) {
    const p = path.join(d, cmd);
    try { fs.accessSync(p, fs.constants.X_OK); return p; } catch { /* next */ }
  }
  return null;
}
function tryExec(cmd, args) {
  try { return execFileSync(cmd, args, { encoding: 'utf8', timeout: 4000, stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return null; }
}
const crcTable = (() => { const t = []; for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
const crc32 = (buf) => { let c = 0xffffffff; for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
function pngIcon(size) {
  const chunk = (type, data) => {
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const td = Buffer.concat([Buffer.from(type), data]);
    const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td));
    return Buffer.concat([len, td, crc]);
  };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(size, 0); ihdr.writeUInt32BE(size, 4); ihdr[8] = 8; ihdr[9] = 2;
  const row = Buffer.alloc(1 + size * 3);
  const raw = Buffer.alloc(row.length * size);
  for (let y = 0; y < size; y++) {
    raw[y * row.length] = 0;
    for (let x = 0; x < size; x++) {
      const o = y * row.length + 1 + x * 3;
      const ring = Math.hypot(x - size / 2, y - size / 2) < size * 0.32;
      raw[o] = ring ? 255 : 30; raw[o + 1] = ring ? 190 : 60; raw[o + 2] = ring ? 60 : 110;
    }
  }
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

// ---------- main ----------
export function start(opts) {
  const hosts = resolveBinds(opts);
  const tls = !!(opts.cert && opts.key);
  if ((opts.cert || opts.key) && !tls) die('--cert and --key go together');
  fs.mkdirSync(opts.out, { recursive: true });
  const serverLog = path.join(opts.out, 'server.log');
  const clientLog = path.join(opts.out, 'client.jsonl');
  const slog = (line) => fs.appendFileSync(serverLog, line + '\n');
  const kv = (o) => Object.entries(o).filter(([, v]) => v !== undefined && v !== null && v !== '').map(([k, v]) => `${k}=${encodeURIComponent(String(v))}`).join(' ');

  const localHostName = tryExec('scutil', ['--get', 'LocalHostName']) || os.hostname().replace(/\.local$/, '');
  const fwState = tryExec('/usr/libexec/ApplicationFirewall/socketfilterfw', ['--getglobalstate']);
  const preflight = {
    ts: Date.now(), node: process.version, localHostName, firewall: fwState,
    mkcert: which('mkcert'), tailscale: which('tailscale'), tls,
    binds: hosts, port: opts.port,
  };
  fs.writeFileSync(path.join(opts.out, 'preflight.json'), JSON.stringify(preflight, null, 2));

  const scheme = tls ? 'https' : 'http';
  const urlHost = (a) => (net.isIPv6(a) ? `[${a}]` : a);
  const urls = hosts.filter((h) => !isLoopback(h.address)).map((h) => `${scheme}://${urlHost(h.address)}:${opts.port}`);
  if (hosts.some((h) => !isLoopback(h.address))) urls.push(`${scheme}://${localHostName}.local:${opts.port}`);
  const info = { localHostName, port: opts.port, scheme, urls, addresses: hosts.map((h) => h.address) };

  const icons = { '/icon-180.png': pngIcon(180), '/icon-512.png': pngIcon(512) };
  const streams = new Map();
  let streamSeq = 0;

  const send = (res, code, type, body, extra = {}) => {
    res.writeHead(code, { 'content-type': type, 'cache-control': 'no-store', ...extra });
    res.end(body);
  };
  const readBody = (req, limit = 65536) => new Promise((resolve, reject) => {
    let n = 0; const chunks = [];
    req.on('data', (c) => { n += c.length; if (n > limit) { reject(new Error('too large')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
  const cookieValue = (req) => {
    const m = /(?:^|;\s*)p4=([^;]+)/.exec(req.headers.cookie || '');
    return m ? m[1] : null;
  };

  const handler = async (req, res) => {
    const remote = stripMapped(req.socket.remoteAddress);
    const family = net.isIPv6(remote) ? 6 : 4;
    const u = new URL(req.url, 'http://x');
    const host = req.headers.host || '';
    if (!(isPrivate(remote) || isLoopback(remote))) {
      slog(`reject ${Date.now()} ${req.method} ${u.pathname} ${kv({ ip: remote, host })}`);
      return send(res, 403, 'text/plain', 'forbidden');
    }
    const quiet = u.pathname === '/ping' || u.pathname === '/log';
    if (!quiet) slog(`req ${Date.now()} ${req.method} ${u.pathname} ${kv({ ip: remote, family, host, cookie: cookieValue(req) ? 1 : 0 })}`);
    const ctx = (u.searchParams.get('ctx') || 'unknown').replace(/[^a-z0-9-]/gi, '').slice(0, 20) || 'unknown';

    if (req.method === 'GET' && u.pathname === '/') {
      const page = fs.readFileSync(path.join(HERE, 'public', 'probe.html'), 'utf8')
        .replace('/*BOOT*/null', JSON.stringify(info).replace(/</g, '\\u003c'));
      return send(res, 200, 'text/html; charset=utf-8', page);
    }
    if (req.method === 'GET' && u.pathname === '/probe.js') return send(res, 200, 'text/javascript; charset=utf-8', fs.readFileSync(path.join(HERE, 'public', 'probe.js')));
    if (req.method === 'GET' && u.pathname === '/manifest.webmanifest') return send(res, 200, 'application/manifest+json', fs.readFileSync(path.join(HERE, 'public', 'manifest.webmanifest')));
    if (req.method === 'GET' && icons[u.pathname]) return send(res, 200, 'image/png', icons[u.pathname]);
    if (req.method === 'GET' && u.pathname === '/info') return send(res, 200, 'application/json', JSON.stringify(info));
    if (u.pathname === '/ping') return send(res, 204, 'text/plain', '');
    if (req.method === 'GET' && u.pathname === '/set-cookie') {
      const v = `${ctx}.${crypto.randomBytes(6).toString('hex')}`;
      return send(res, 200, 'application/json', JSON.stringify({ set: true, value: v }), {
        'set-cookie': `p4=${v}; Path=/; SameSite=Lax; HttpOnly; Max-Age=31536000${tls ? '; Secure' : ''}`,
      });
    }
    if (req.method === 'GET' && u.pathname === '/whoami') {
      const v = cookieValue(req);
      return send(res, 200, 'application/json', JSON.stringify({ cookie: !!v, value: v, origin: v ? v.split('.')[0] : null }));
    }
    if (req.method === 'POST' && u.pathname === '/log') {
      try {
        const body = JSON.parse(await readBody(req));
        fs.appendFileSync(clientLog, JSON.stringify({ ts: Date.now(), ip: remote, family, srvHost: host, ...body }) + '\n');
        return send(res, 204, 'text/plain', '');
      } catch (e) { return send(res, 400, 'text/plain', String(e.message)); }
    }
    if (req.method === 'GET' && u.pathname === '/sse') {
      const id = `s${++streamSeq}-${crypto.randomBytes(2).toString('hex')}`;
      const meta = { cid: u.searchParams.get('cid'), sid: u.searchParams.get('sid'), stream: u.searchParams.get('stream'), ctx, ip: remote, host };
      res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', connection: 'keep-alive', 'x-accel-buffering': 'no' });
      res.socket.setNoDelay(true);
      let n = 0; let closed = false;
      const st = { res, close: null };
      const finish = (reason) => {
        if (closed) return; closed = true; clearInterval(timer); streams.delete(id);
        slog(`sse-close ${id} ${Date.now()} ${reason} ${kv({ sent: n, ...meta })}`);
        try { res.end(); } catch { /* gone */ }
      };
      st.close = finish;
      streams.set(id, st);
      slog(`sse-open ${id} ${Date.now()} ${kv(meta)}`);
      res.write(': open\n\n');
      const timer = setInterval(() => {
        n++;
        const ok = res.write(`data: ${JSON.stringify({ n, ts: Date.now() })}\n\n`);
        if (n % 5 === 0) res.write(': ping\n\n');
        if (!ok && res.writableLength > 1 << 20) finish('backpressure');
      }, 1000);
      res.on('close', () => finish('client-close'));
      res.on('error', () => finish('write-error'));
      return undefined;
    }
    return send(res, 404, 'text/plain', 'not found');
  };

  const servers = [];
  for (const h of hosts) {
    const srv = tls
      ? https.createServer({ cert: fs.readFileSync(opts.cert), key: fs.readFileSync(opts.key) }, handler)
      : http.createServer(handler);
    srv.requestTimeout = 0; srv.keepAliveTimeout = 65000;
    srv.on('error', (e) => die(`listen ${h.address}:${opts.port} failed: ${e.message}`));
    srv.listen(opts.port, h.address, () => {
      console.log(`listening ${scheme}://${urlHost(h.address)}:${opts.port}  (${h.name})`);
    });
    servers.push(srv);
  }
  slog(`server-start ${Date.now()} ${kv({ binds: hosts.map((h) => h.address).join(','), port: opts.port, tls: tls ? 1 : 0 })}`);

  const stop = () => {
    for (const s of [...streams.values()]) s.close('server-stop');
    slog(`server-stop ${Date.now()}`);
    for (const s of servers) s.close();
    setTimeout(() => process.exit(0), 200);
  };
  process.on('SIGINT', stop); process.on('SIGTERM', stop);
  return { servers, info, preflight, stop };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const opts = parseArgs(process.argv.slice(2));
  const { info, preflight } = start(opts);
  console.log('\nType one of these in iPad Safari:');
  for (const u of info.urls) console.log('  ' + u);
  if (!info.urls.length) console.log('  (loopback self-test only)');
  console.log(`\nout dir: ${opts.out}\nfirewall: ${preflight.firewall || 'unknown'}   mkcert: ${preflight.mkcert || 'absent'}   tailscale: ${preflight.tailscale || 'absent'}`);
  console.log('Ctrl-C to stop.');
}
