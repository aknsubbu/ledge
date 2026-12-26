#!/usr/bin/env node
// Scenario-driven mock of the Ledge UI server (plan T0.4). Node built-ins only.
// Usage: node scripts/mock-server.mjs [--scenario=default] [--port=47822] [--tick]
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const fixturesDir = path.join(repoRoot, 'contracts/fixtures')
const scenariosDir = path.join(repoRoot, 'ui/src/mock/scenarios')
const uiDist = path.join(repoRoot, 'ui/dist')

const args = Object.fromEntries(
  process.argv.slice(2).map((a) => {
    const m = a.match(/^--([^=]+)(?:=(.*))?$/)
    return m ? [m[1], m[2] ?? true] : [a, true]
  }),
)
const scenarioName = typeof args.scenario === 'string' ? args.scenario : 'default'
const port = args.port === undefined ? 47822 : Number(args.port)
const tick = args.tick === true

const readJSON = (p) => JSON.parse(fs.readFileSync(p, 'utf8'))
const fail = (msg) => {
  console.error(`mock-server: ${msg}`)
  process.exit(2)
}

// ---- load scenario and fixtures ----
const scenarioPath = path.join(scenariosDir, `${scenarioName}.json`)
if (!fs.existsSync(scenarioPath)) fail(`unknown scenario "${scenarioName}"`)
const scenario = readJSON(scenarioPath)

const sliceNames = fs.readdirSync(path.join(fixturesDir, 'slices')).sort()
if (sliceNames.length !== 25) fail(`expected 25 slices, found ${sliceNames.length}`)

const variantChoice = { ...scenario.variants }
for (const name of Object.keys(variantChoice)) {
  if (!sliceNames.includes(name)) fail(`scenario "${scenarioName}" names unknown slice "${name}"`)
}

const slices = {}
for (const name of sliceNames) {
  const variant = variantChoice[name] ?? 'ok'
  const file = path.join(fixturesDir, 'slices', name, `${variant}.json`)
  if (!fs.existsSync(file)) fail(`scenario "${scenarioName}": no fixture ${name}/${variant}`)
  slices[name] = readJSON(file)
}

// Keep elapsed times and the approval countdown meaningful when replaying the Codex demo.
if (variantChoice.claude === 'codex') {
  const now = Math.floor(Date.now() / 1000)
  const offset = now - slices.claude.updatedAt
  slices.claude.updatedAt = now
  for (const session of slices.claude.data.sessions) {
    session.startedAt += offset
    session.lastEventAt += offset
  }
  for (const approval of slices.claude.data.approvals) {
    approval.createdAt += offset
    approval.deadlineAt += offset
  }
}

// The weather fixture has fixed dates; move it to the present so the forecast is not all in the past.
// Hours shift by whole hours, days (and sunrise/sunset) by whole days.
const wx = slices.weather.data
if (wx?.fetchedAt) {
  const since = Math.floor(Date.now() / 1000) - wx.fetchedAt
  const hours = Math.floor(since / 3600) * 3600
  const days = Math.floor(since / 86400) * 86400
  wx.fetchedAt += hours
  for (const h of wx.hourly ?? []) h.time += hours
  for (const d of wx.daily ?? []) d.day += days
  if (wx.sunrise) wx.sunrise += days
  if (wx.sunset) wx.sunset += days
}

const actionFixtures = new Map()
for (const f of fs.readdirSync(path.join(fixturesDir, 'actions'))) {
  if (!f.endsWith('.request.json')) continue
  const name = f.slice(0, -'.request.json'.length)
  actionFixtures.set(name, path.join(fixturesDir, 'actions', `${name}.response.json`))
}

// ---- state + SSE ----
const clients = new Set()
const log = []

function publish(name, data) {
  const env = slices[name]
  env.rev += 1
  env.updatedAt = Math.floor(Date.now() / 1000)
  if (data !== undefined) env.data = data
  const chunk = `event: slice\ndata: ${JSON.stringify({ name, slice: env })}\n\n`
  for (const res of clients) res.write(chunk)
}

const send = (res, status, body) => {
  res.writeHead(status, { 'content-type': 'application/json' })
  res.end(JSON.stringify(body))
}

const readBody = (req) =>
  new Promise((resolve, reject) => {
    let s = ''
    req.on('data', (c) => (s += c))
    req.on('end', () => {
      try {
        resolve(s ? JSON.parse(s) : {})
      } catch (e) {
        reject(e)
      }
    })
    req.on('error', reject)
  })

// Returns the action response, or null when the action is unknown.
async function runAction(name, params) {
  if (!actionFixtures.has(name)) return { ok: false, error: { code: 'notFound', message: `no action ${name}` } }
  log.push({ action: name, params })
  const now = Math.floor(Date.now() / 1000)

  if (name.startsWith('timer.') && slices.appinfo.data?.client?.scope === 'view') {
    return { ok: false, error: { code: 'denied', message: 'View-only device' } }
  }
  if (name === 'claude.decide') {
    const claude = slices.claude.data
    const appr = claude.approvals.find((a) => a.id === params.approvalId)
    if (!appr || appr.state !== 'pending') {
      return { ok: false, error: { code: 'invalidState', message: 'approval is not pending' } }
    }
    if (params.decision === 'allowSession' && !appr.sessionScope) {
      return { ok: false, error: { code: 'badRequest', message: 'not offered for this request' } }
    }
    if (params.note && (params.decision !== 'deny' || params.note.length > 500)) {
      return { ok: false, error: { code: 'badRequest', message: 'a note goes with deny, and is at most 500 characters' } }
    }
    appr.state = params.decision === 'deny' ? 'denied' : 'allowed'
    const sess = claude.sessions.find((s) => s.id === appr.sessionId)
    if (sess) sess.status = 'working'
    publish('claude', claude)
    return JSON.parse(fs.readFileSync(actionFixtures.get(name), 'utf8'))
  }
  if (name === 'reminders.toggle') {
    const r = slices.reminders.data
    const item = r.today.find((x) => x.id === params.id)
    if (item) item.done = params.done
    publish('reminders', r)
  } else if (name === 'audio.setVolume') {
    const a = slices.audio.data
    if (a) a.outputVolume = params.value
    publish('audio', a)
  } else if (name === 'layout.set') {
    publish('layout', { version: 1, placed: params.placed })
  } else if (name === 'settings.set') {
    if (slices.appinfo.data?.client?.kind === 'lan') {
      return { ok: false, error: { code: 'denied', message: 'Change settings on the Mac' } }
    }
    publish('settings', params)
  } else if (name === 'timer.start') {
    const t = slices.timer.data
    if (t.state === 'running') {
      return { ok: false, error: { code: 'invalidState', message: 'timer is already running' } }
    }
    const durationSec = t.state === 'paused' ? t.durationSec : params.durationSec ?? t.durationSec
    const remaining = t.state === 'paused' ? t.pausedRemainingSec : durationSec
    publish('timer', { durationSec, state: 'running', endsAt: now + remaining })
  } else if (name === 'timer.pause') {
    const t = slices.timer.data
    if (t.state === 'running') {
      publish('timer', { durationSec: t.durationSec, state: 'paused', pausedRemainingSec: Math.max(0, t.endsAt - now) })
    }
  } else if (name === 'timer.reset') {
    const t = slices.timer.data
    const duration = params.durationSec
    if (duration !== undefined) {
      if (!Number.isInteger(duration) || duration < 60 || duration > 10800 || duration % 60 !== 0) {
        return { ok: false, error: { code: 'badRequest', message: 'durationSec must be 1 to 180 whole minutes' } }
      }
      if (t.state !== 'idle' && t.state !== 'done') {
        return { ok: false, error: { code: 'invalidState', message: 'Reset the timer before changing its length' } }
      }
    }
    publish('timer', { durationSec: duration ?? t.durationSec, state: 'idle' })
  }
  return JSON.parse(fs.readFileSync(actionFixtures.get(name), 'utf8'))
}

// ---- HTTP ----
const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png' }

function serveStatic(req, res) {
  if (!fs.existsSync(uiDist)) return send(res, 404, { ok: false, error: { code: 'notFound', message: 'ui/dist not built' } })
  const rel = req.url.split('?')[0] === '/' ? 'index.html' : decodeURIComponent(req.url.split('?')[0]).slice(1)
  const file = path.resolve(uiDist, rel)
  if (!file.startsWith(uiDist + path.sep) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
    return send(res, 404, { ok: false, error: { code: 'notFound', message: 'not found' } })
  }
  res.writeHead(200, { 'content-type': MIME[path.extname(file)] ?? 'application/octet-stream' })
  fs.createReadStream(file).pipe(res)
}

const server = http.createServer(async (req, res) => {
  const url = req.url.split('?')[0]
  if (url === '/api/snapshot' && req.method === 'GET') {
    return send(res, 200, { slices })
  }
  if (url === '/api/events' && req.method === 'GET') {
    res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', connection: 'keep-alive' })
    res.flushHeaders()
    clients.add(res)
    req.on('close', () => clients.delete(res))
    return
  }
  if (url === '/__log' && req.method === 'GET') {
    return send(res, 200, log)
  }
  const m = url.match(/^\/api\/actions\/(.+)$/)
  if (m && req.method === 'POST') {
    let params
    try {
      params = await readBody(req)
    } catch {
      return send(res, 400, { ok: false, error: { code: 'badRequest', message: 'invalid JSON' } })
    }
    if (params === null || typeof params !== 'object' || Array.isArray(params)) {
      return send(res, 200, { ok: false, error: { code: 'badRequest', message: 'Expected a JSON object' } })
    }
    const result = await runAction(m[1], params)
    return send(res, result.error?.code === 'denied' ? 403 : 200, result)
  }
  if (url.startsWith('/api/')) {
    return send(res, 404, { ok: false, error: { code: 'notFound', message: 'no such route' } })
  }
  return serveStatic(req, res)
})

// SSE keep-alive comment every 15 s
setInterval(() => {
  for (const res of clients) res.write(': ping\n\n')
}, 15000).unref()

// ---- --tick: random-walk CPU/net and cycle the first Claude session ----
if (tick) {
  const cycle = ['working', 'needsYou', 'done']
  let step = 0
  setInterval(() => {
    const sys = slices.system.data
    if (sys) {
      const walk = (v) => Math.min(100, Math.max(0, v + (Math.random() - 0.5) * 10))
      sys.cpu.pct = walk(sys.cpu.pct)
      sys.cpu.perCore = sys.cpu.perCore.map(walk)
      publish('system', sys)
    }
    if (step % 20 === 0 && slices.claude.data?.sessions?.length) {
      const claude = slices.claude.data
      claude.sessions[0].status = cycle[(step / 20) % cycle.length]
      publish('claude', claude)
    }
    step += 1
  }, 1000).unref()
}

server.listen(port, '127.0.0.1', () => {
  const addr = server.address()
  console.log(`MOCK_LISTENING http://127.0.0.1:${addr.port}`)
})
