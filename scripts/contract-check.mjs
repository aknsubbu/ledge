#!/usr/bin/env node
// Contract validation and TS generation for Ledge.
//
//   node scripts/contract-check.mjs             validate fixtures + completeness + generated files are fresh
//   node scripts/contract-check.mjs --generate  regenerate ui/src/contract/{types,fixtures}.ts
//   node scripts/contract-check.mjs --selftest  mutate a temp copy of contracts/ and assert the checker rejects each mutation
//   LEDGE_CONTRACTS_DIR=<dir>                   check another copy of contracts/ (staleness check is skipped)
//
// ajv and json-schema-to-typescript are resolved from ui/node_modules (single install).
import fs from 'node:fs'
import os from 'node:os'
import { spawnSync } from 'node:child_process'
import path from 'node:path'
import { createRequire } from 'node:module'
import { fileURLToPath, pathToFileURL } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const OVERRIDE = process.env.LEDGE_CONTRACTS_DIR ? path.resolve(process.env.LEDGE_CONTRACTS_DIR) : null
const CONTRACTS = OVERRIDE ?? path.join(ROOT, 'contracts')
const SCHEMA_DIR = path.join(CONTRACTS, 'schema')
const FIXTURE_DIR = path.join(CONTRACTS, 'fixtures')
const NEGATIVE_DIR = path.join(CONTRACTS, 'negative')
const ALLOWED_NON_JSON = new Set(['README.md', '.gitkeep', '.DS_Store'])
const ENVELOPES = { Snapshot: 'slice.json#/$defs/Snapshot', SliceEvent: 'slice.json#/$defs/SliceEvent', ActionFailure: 'actions.json#/$defs/ActionFailure' }
const OUT_DIR = path.join(ROOT, 'ui/src/contract')
const BASE = 'https://ledge.dev/contract/'
const req = createRequire(path.join(ROOT, 'ui/package.json'))

export const SLICES = [
  'system', 'procs', 'servers', 'repos', 'claude', 'usage', 'calendar', 'reminders', 'weather', 'power',
  'media', 'audio', 'display', 'focus', 'windows', 'clipboard', 'camera', 'permissions', 'layout',
  'settings', 'modes', 'note', 'timer', 'lan', 'appinfo',
]
export const ACTIONS = [
  'claude.decide', 'claude.inject', 'claude.injectImage', 'claude.interrupt', 'claude.focusTerminal',
  'claude.newSession', 'claude.install.preview', 'claude.install.apply', 'claude.install.uninstall',
  'proc.terminate', 'server.open', 'server.stop', 'server.restart', 'server.logs', 'repo.open', 'repo.push',
  'calendar.join', 'reminders.toggle', 'media.command', 'audio.setVolume', 'audio.setMuted',
  'audio.setInputMuted', 'audio.setOutput', 'display.setBrightness', 'display.sleep', 'power.keepAwake',
  'power.lock', 'power.sleep', 'focus.set', 'windows.snap', 'app.launch', 'capture.screen', 'capture.ocr',
  'dictate.start', 'dictate.stop', 'note.set', 'timer.start', 'timer.pause', 'timer.reset',
  'lan.pairing.start', 'lan.pairing.cancel', 'lan.device.revoke', 'lan.device.rename', 'lan.https.enable',
  'lan.https.disable', 'lan.https.share', 'clipboard.copy',
  'clipboard.copyImage',
  'canvas.save', 'mode.apply', 'modes.setActive', 'layout.set', 'settings.set', 'permissions.request',
  'permissions.openSettings',
]
export const HOOK_EVENTS = [
  'SessionStart', 'SessionEnd', 'UserPromptSubmit', 'PreToolUse', 'PermissionRequest', 'Notification', 'Stop',
]
const HOOK_REPLIES = ['allow', 'deny', 'none']
const STATUSLINES = ['full', 'no-rate-limits', 'null-context', 'spend-limit']
const REQUIRED_VARIANTS = {
  usage: ['ok', 'none', 'expired-window'],
  lan: ['ok', 'lan-client-view'],
  timer: ['idle', 'running', 'paused', 'done'],
  media: ['ok', 'browser-no-can'],
}
const NON_OK = ['loading', 'denied', 'unavailable', 'error']

const readJSON = (p) => JSON.parse(fs.readFileSync(p, 'utf8'))
const errors = []
const fail = (m) => errors.push(m)

function walk(dir, stray) {
  const out = []
  if (!fs.existsSync(dir)) return out
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name)
    if (e.isDirectory()) out.push(...walk(p, stray))
    else if (e.name.endsWith('.json')) out.push(p)
    else if (stray && !ALLOWED_NON_JSON.has(e.name)) stray.push(p)
  }
  return out.sort()
}

function loadSchemas() {
  const files = walk(SCHEMA_DIR)
  const schemas = new Map()
  for (const f of files) {
    const rel = path.relative(SCHEMA_DIR, f).split(path.sep).join('/')
    const s = readJSON(f)
    if (s.$id !== BASE + rel) fail(`schema ${rel}: $id must be ${BASE + rel} (got ${s.$id})`)
    schemas.set(rel, s)
  }
  return schemas
}

/** Where a fixture must validate: a schema URI (+ optional JSON pointer), or null when unmapped. */
export function schemaRefFor(rel) {
  const parts = rel.split('/') // relative to contracts/fixtures
  const file = parts[parts.length - 1]
  if (parts[0] === 'slices' && parts.length === 3) return `${BASE}slices/${parts[1]}.json`
  if (parts[0] === 'actions' && parts.length === 2) {
    const m = /^(.+)\.(request|response)\.json$/.exec(file)
    if (m) return `${BASE}actions.json#/properties/${m[1]}/properties/${m[2]}`
  }
  if (parts[0] === 'hooks' && parts.length === 2) {
    return file.includes('.reply.') ? `${BASE}ingest.json#/$defs/HookReply` : `${BASE}ingest.json#/$defs/HookIngest`
  }
  if (parts[0] === 'statusline' && parts.length === 2) return `${BASE}ingest.json#/$defs/StatuslinePayload`
  if (parts[0] === 'envelopes' && parts.length === 2) {
    const t = file.split('.')[0]
    if (ENVELOPES[t]) return BASE + ENVELOPES[t]
  }
  return null
}

/** Negative fixtures live in contracts/negative with the same layout plus a tag: they must FAIL validation. */
export function negativeRefFor(rel) {
  const parts = rel.split('/')
  if (parts[0] === 'slices' && parts.length === 3) return `${BASE}slices/${parts[1]}.json`
  if (parts[0] === 'actions' && parts.length === 2) {
    const m = /^(.+?)\.(request|response)\..+\.json$/.exec(parts[1])
    if (m) return `${BASE}actions.json#/properties/${m[1]}/properties/${m[2]}`
  }
  return null
}

function buildAjv(schemas) {
  const Ajv2020 = req('ajv/dist/2020')
  const addFormats = req('ajv-formats')
  const ajv = new (Ajv2020.default ?? Ajv2020)({ strict: true, allErrors: true })
  ;(addFormats.default ?? addFormats)(ajv)
  for (const s of schemas.values()) ajv.addSchema(s)
  return ajv
}

function validateFixtures(ajv) {
  const cache = new Map()
  const stray = []
  const files = walk(FIXTURE_DIR, stray)
  for (const f of stray) fail(`non-JSON file under contracts/fixtures: ${path.relative(CONTRACTS, f)}`)
  const byDir = { slices: {}, actions: new Set(), hooks: new Set(), statusline: new Set(), envelopes: new Set() }
  for (const f of files) {
    const rel = path.relative(FIXTURE_DIR, f).split(path.sep).join('/')
    const ref = schemaRefFor(rel)
    if (!ref) { fail(`fixture ${rel}: no schema maps to it`); continue }
    let validate = cache.get(ref)
    if (!validate) {
      try { validate = ajv.compile({ $ref: ref }) } catch (e) { fail(`fixture ${rel}: schema ${ref} unusable: ${e.message}`); continue }
      cache.set(ref, validate)
    }
    let data
    try { data = readJSON(f) } catch (e) { fail(`fixture ${rel}: invalid JSON (${e.message})`); continue }
    if (!validate(data)) {
      fail(`fixture ${rel}: ${ajv.errorsText(validate.errors, { separator: '; ', dataVar: '$' })}`)
    }
    const parts = rel.split('/')
    const base = parts[parts.length - 1].replace(/\.json$/, '')
    if (parts[0] === 'slices') {
      ;(byDir.slices[parts[1]] ??= new Set()).add(base)
      if (data.status === 'ok' && data.data === undefined) fail(`fixture ${rel}: status ok requires data`)
      if (NON_OK.includes(data.status) && data.data !== undefined) fail(`fixture ${rel}: non-ok status must omit data`)
      if (NON_OK.includes(base) && data.status !== base) fail(`fixture ${rel}: status "${data.status}" must equal the file name "${base}"`)
    } else if (parts[0] === 'actions') byDir.actions.add(base)
    else if (parts[0] === 'hooks') {
      byDir.hooks.add(base)
      if (!base.includes('.reply.')) {
        if (data.event !== base.split('.')[0]) fail(`fixture ${rel}: event "${data.event}" must equal file name`)
        if (data.payload?.hook_event_name !== data.event) fail(`fixture ${rel}: payload.hook_event_name must equal event`)
      }
    } else if (parts[0] === 'statusline') byDir.statusline.add(base)
    else if (parts[0] === 'envelopes') byDir.envelopes.add(base.split('.')[0])
  }
  return byDir
}

function validateNegatives(ajv) {
  const stray = []
  for (const f of walk(NEGATIVE_DIR, stray)) {
    const rel = path.relative(NEGATIVE_DIR, f).split(path.sep).join('/')
    const ref = negativeRefFor(rel)
    if (!ref) { fail(`negative ${rel}: no schema maps to it`); continue }
    const validate = ajv.compile({ $ref: ref })
    if (validate(readJSON(f))) fail(`negative ${rel}: must be REJECTED by ${ref} but validated`)
  }
  for (const f of stray) fail(`non-JSON file under contracts/negative: ${path.relative(CONTRACTS, f)}`)
}

function checkCompleteness(schemas, byDir) {
  const sliceSchemas = [...schemas.keys()].filter((k) => k.startsWith('slices/')).map((k) => k.slice(7, -5)).sort()
  if (JSON.stringify(sliceSchemas) !== JSON.stringify([...SLICES].sort())) {
    fail(`slice schemas must be exactly the 25 contract slices; found ${sliceSchemas.length}: ${sliceSchemas.join(',')}`)
  }
  for (const name of SLICES) {
    const v = byDir.slices[name]
    if (!v) { fail(`slice ${name}: no fixtures`); continue }
    if (!v.has('ok')) fail(`slice ${name}: missing ok fixture`)
    if (!NON_OK.some((n) => v.has(n))) fail(`slice ${name}: needs at least one non-ok fixture (${NON_OK.join('|')})`)
    for (const need of REQUIRED_VARIANTS[name] ?? []) if (!v.has(need)) fail(`slice ${name}: missing required variant ${need}`)
  }
  for (const dir of Object.keys(byDir.slices)) if (!SLICES.includes(dir)) fail(`fixtures/slices/${dir}: not a contract slice`)
  for (const a of ACTIONS) {
    for (const k of ['request', 'response']) if (!byDir.actions.has(`${a}.${k}`)) fail(`action ${a}: missing ${k} fixture`)
  }
  const actionsSchema = schemas.get('actions.json')
  const declared = Object.keys(actionsSchema?.properties ?? {}).sort()
  if (JSON.stringify(declared) !== JSON.stringify([...ACTIONS].sort())) {
    fail(`actions.json must declare exactly the ${ACTIONS.length} contract actions (declared ${declared.length})`)
  }
  for (const e of HOOK_EVENTS) if (!byDir.hooks.has(e)) fail(`hooks: missing ${e} fixture`)
  for (const r of HOOK_REPLIES) if (!byDir.hooks.has(`PermissionRequest.reply.${r}`)) fail(`hooks: missing PermissionRequest.reply.${r}`)
  for (const t of Object.keys(ENVELOPES)) if (!byDir.envelopes.has(t)) fail(`envelopes: missing ${t} fixture`)
  for (const s of STATUSLINES) if (!byDir.statusline.has(s)) fail(`statusline: missing ${s} fixture`)
  const media = readJSON(path.join(FIXTURE_DIR, 'slices/media/browser-no-can.json'))
  const can = media.data?.can
  if (!can || ['next', 'prev', 'shuffle', 'repeat'].some((k) => can[k] !== false)) {
    fail('media/browser-no-can: data.can must be {next,prev,shuffle,repeat} all false')
  }
}

// ---------- generation ----------
const HEADER = '// GENERATED by `npm run contract:types` (scripts/contract-check.mjs --generate). DO NOT EDIT.\n'

function resolveTitle(schemas, fileRel, node) {
  // follow a local or cross-file $ref until a titled schema is found
  let cur = node, file = fileRel
  for (let i = 0; i < 8 && cur; i++) {
    if (cur.title) return cur.title
    if (!cur.$ref) return null
    const [f, ptr = ''] = cur.$ref.split('#')
    if (f) file = path.posix.normalize(path.posix.join(path.posix.dirname(file), f))
    let next = schemas.get(file)
    for (const seg of ptr.split('/').filter(Boolean)) next = next?.[seg.replace(/~1/g, '/').replace(/~0/g, '~')]
    cur = next
  }
  return null
}

async function generate(schemas) {
  const j2t = await import(pathToFileURL(req.resolve('json-schema-to-typescript')).href)
  const slicesProps = Object.fromEntries(SLICES.map((n) => [n, { $ref: `slices/${n}.json` }]))
  const actionProps = {}
  for (const a of ACTIONS) {
    actionProps[a] = {
      type: 'object',
      properties: { request: { $ref: `actions.json#/properties/${a}/properties/request` }, response: { $ref: `actions.json#/properties/${a}/properties/response` } },
    }
  }
  const root = {
    title: 'LedgeContract', type: 'object', additionalProperties: false,
    properties: {
      slices: { type: 'object', properties: slicesProps },
      actions: { type: 'object', properties: actionProps },
      snapshot: { $ref: 'slice.json#/$defs/Snapshot' },
      sliceEvent: { $ref: 'slice.json#/$defs/SliceEvent' },
      actionFailure: { $ref: 'actions.json#/$defs/ActionFailure' },
      settings: { $ref: 'settings.json' },
      installPlan: { $ref: 'installplan.json' },
      hookIngest: { $ref: 'ingest.json#/$defs/HookIngest' },
      hookReply: { $ref: 'ingest.json#/$defs/HookReply' },
      statuslineIngest: { $ref: 'ingest.json#/$defs/StatuslineIngest' },
      statuslinePayload: { $ref: 'ingest.json#/$defs/StatuslinePayload' },
    },
  }
  const types = await j2t.compile(root, 'LedgeContract', {
    cwd: SCHEMA_DIR + '/', additionalProperties: false, unreachableDefinitions: true,
    bannerComment: HEADER, format: true, strictIndexSignatures: false,
  })

  // fixtures.ts: embedded literals + `satisfies` => real compile-time check under `tsc -b`.
  const typeNames = new Set()
  const fx = (rel) => JSON.stringify(readJSON(path.join(FIXTURE_DIR, rel)), null, 2).replace(/\n/g, '\n  ')
  const body = []
  const q = (k) => (/^[A-Za-z_$][\w$]*$/.test(k) ? k : JSON.stringify(k))
  const entry = (rel, type) => { typeNames.add(type); return `${fx(rel)} satisfies ${type}` }
  const listDir = (d) => fs.readdirSync(path.join(FIXTURE_DIR, d)).filter((f) => f.endsWith('.json')).sort()

  const sliceBlocks = SLICES.map((n) => {
    const t = schemas.get(`slices/${n}.json`).title
    const vs = listDir(`slices/${n}`).map((f) => `    ${q(f.slice(0, -5))}: ${entry(`slices/${n}/${f}`, t)},`)
    return `  ${q(n)}: {\n${vs.join('\n')}\n  },`
  })
  const actionsSchema = schemas.get('actions.json')
  const actionBlocks = ACTIONS.map((a) => {
    const p = actionsSchema.properties[a].properties
    const reqT = resolveTitle(schemas, 'actions.json', p.request) ?? 'unknown'
    const resT = resolveTitle(schemas, 'actions.json', p.response) ?? 'unknown'
    return `  ${q(a)}: {\n    request: ${entry(`actions/${a}.request.json`, reqT)},\n    response: ${entry(`actions/${a}.response.json`, resT)},\n  },`
  })
  const hookEvents = listDir('hooks').filter((f) => !f.includes('.reply.'))
  const hookBlocks = hookEvents.map((f) => `  ${q(f.slice(0, -5))}: ${entry(`hooks/${f}`, 'HookIngest')},`)
  const replyBlocks = HOOK_REPLIES.map((r) => `  ${r}: ${entry(`hooks/PermissionRequest.reply.${r}.json`, 'HookReply')},`)
  const slBlocks = listDir('statusline').map((f) => `  ${q(f.slice(0, -5))}: ${entry(`statusline/${f}`, 'StatuslinePayload')},`)
  body.push(`export const slices = {\n${sliceBlocks.join('\n')}\n}`)
  body.push(`export const actions = {\n${actionBlocks.join('\n')}\n}`)
  body.push(`export const hooks = {\n${hookBlocks.join('\n')}\n}`)
  body.push(`export const hookReplies = {\n${replyBlocks.join('\n')}\n}`)
  body.push(`export const statusline = {\n${slBlocks.join('\n')}\n}`)
  const envBlocks = listDir('envelopes').map((f) => `  ${q(f.slice(0, -5))}: ${entry(`envelopes/${f}`, f.split('.')[0])},`)
  body.push(`export const envelopes = {\n${envBlocks.join('\n')}\n}`)
  body.push('export const fixtures = { slices, actions, hooks, hookReplies, statusline, envelopes }')
  const imports = `import type {\n${[...typeNames].sort().map((t) => `  ${t},`).join('\n')}\n} from './types.ts'\n`
  return { 'types.ts': types, 'fixtures.ts': `${HEADER}${imports}\n${body.join('\n\n')}\n` }
}

async function main() {
  if (process.argv.includes('--selftest')) return selftest()
  const schemas = loadSchemas()
  if (schemas.size === 0) { console.error('contract-check: no schemas under contracts/schema'); process.exit(1) }
  const ajv = buildAjv(schemas)
  const byDir = validateFixtures(ajv)
  validateNegatives(ajv)
  checkCompleteness(schemas, byDir)
  if (errors.length === 0 && !OVERRIDE) {
    const gen = await generate(schemas)
    if (process.argv.includes('--generate')) {
      fs.mkdirSync(OUT_DIR, { recursive: true })
      for (const [name, text] of Object.entries(gen)) fs.writeFileSync(path.join(OUT_DIR, name), text)
      console.log(`contract:types wrote ${Object.keys(gen).join(', ')} in ui/src/contract/`)
      return
    }
    for (const [name, text] of Object.entries(gen)) {
      const p = path.join(OUT_DIR, name)
      if (!fs.existsSync(p) || fs.readFileSync(p, 'utf8') !== text) fail(`ui/src/contract/${name} is stale: run npm run contract:types`)
    }
  }
  if (errors.length) {
    console.error(`contract:check FAILED (${errors.length})`)
    for (const e of errors) console.error(`  - ${e}`)
    process.exit(1)
  }
  const nFix = walk(FIXTURE_DIR).length, nNeg = walk(NEGATIVE_DIR).length
  console.log(`contract:check OK: ${schemas.size} schemas, ${nFix} fixtures, ${nNeg} negative fixtures, ${SLICES.length} slices, ${ACTIONS.length} actions`)
}

function selftest() {
  const run = (dir) => spawnSync(process.execPath, [fileURLToPath(import.meta.url)], { env: { ...process.env, LEDGE_CONTRACTS_DIR: dir }, encoding: 'utf8' })
  const cases = [
    ['baseline copy passes', () => {}, 0, 'contract:check OK'],
    ['stray non-JSON file', (d) => fs.writeFileSync(path.join(d, 'fixtures/slices/note/notes.txt'), 'x'), 1, 'non-JSON file'],
    ['invalid enum value', (d) => { const f = path.join(d, 'fixtures/slices/timer/done.json'); fs.writeFileSync(f, fs.readFileSync(f, 'utf8').replace('"done"', '"bogus"')) }, 1, 'allowed values'],
    ['missing hook fixture', (d) => fs.rmSync(path.join(d, 'fixtures/hooks/Stop.json')), 1, 'missing Stop'],
    ['status != file name', (d) => { const f = path.join(d, 'fixtures/slices/media/loading.json'); fs.writeFileSync(f, fs.readFileSync(f, 'utf8').replace('"loading"', '"unavailable"')) }, 1, 'must equal the file name'],
    ['negative that validates', (d) => fs.writeFileSync(path.join(d, 'negative/actions/claude.decide.response.empty-data.json'), '{"ok":true}'), 1, 'must be REJECTED'],
  ]
  let bad = 0
  for (const [name, mutate, code, msg] of cases) {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ledge-contract-'))
    fs.cpSync(CONTRACTS, tmp, { recursive: true })
    mutate(tmp)
    const r = run(tmp)
    const ok = r.status === code && (r.stdout + r.stderr).includes(msg)
    if (!ok) { bad++; console.error(`selftest FAIL: ${name} (exit ${r.status}) ${r.stderr.slice(0, 300)}`) }
    fs.rmSync(tmp, { recursive: true, force: true })
  }
  if (bad) process.exit(1)
  console.log(`contract-check selftest OK (${cases.length} cases)`)
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main()
