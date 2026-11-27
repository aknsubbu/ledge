import Ajv2020 from 'ajv/dist/2020.js'
import addFormats from 'ajv-formats'
import { describe, expect, it } from 'vitest'
import { fixtures } from './fixtures.ts'
import type { SystemSliceEnvelope, HookReply, SliceStatus } from './types.ts'

const BASE = 'https://ledge.dev/contract/'
const schemaFiles = import.meta.glob('../../../contracts/schema/**/*.json', { eager: true, import: 'default' }) as Record<string, object>
const fixtureFiles = import.meta.glob('../../../contracts/fixtures/**/*.json', { eager: true, import: 'default' }) as Record<string, unknown>
const negativeFiles = import.meta.glob('../../../contracts/negative/**/*.json', { eager: true, import: 'default' }) as Record<string, unknown>
const ENVELOPES: Record<string, string> = { Snapshot: 'slice.json#/$defs/Snapshot', SliceEvent: 'slice.json#/$defs/SliceEvent', ActionFailure: 'actions.json#/$defs/ActionFailure' }

function makeAjv() {
  const ajv = new Ajv2020({ strict: true, allErrors: true })
  ;addFormats(ajv)
  for (const s of Object.values(schemaFiles)) ajv.addSchema(s)
  return ajv
}

const rel = (p: string) => p.replace(/^.*\/contracts\/(fixtures|negative)\//, '')
function refFor(r: string, negative = false): string | null {
  const parts = r.split('/')
  const file = parts[parts.length - 1]!
  if (parts[0] === 'slices' && parts.length === 3) return `${BASE}slices/${parts[1]}.json`
  if (parts[0] === 'actions') {
    const m = (negative ? /^(.+?)\.(request|response)\..+\.json$/ : /^(.+)\.(request|response)\.json$/).exec(file)
    if (m) return `${BASE}actions.json#/properties/${m[1]}/properties/${m[2]}`
  }
  if (parts[0] === 'hooks') return file.includes('.reply.') ? `${BASE}ingest.json#/$defs/HookReply` : `${BASE}ingest.json#/$defs/HookIngest`
  if (parts[0] === 'statusline') return `${BASE}ingest.json#/$defs/StatuslinePayload`
  if (parts[0] === 'envelopes') { const t = ENVELOPES[file.split('.')[0]!]; if (t) return BASE + t }
  return null
}

describe('contract fixtures', () => {
  const ajv = makeAjv()
  const entries = Object.entries(fixtureFiles)

  it('finds schemas and fixtures', () => {
    expect(Object.keys(schemaFiles).length).toBeGreaterThanOrEqual(30)
    expect(entries.length).toBeGreaterThanOrEqual(200)
  })

  it('every fixture validates against its schema (ajv, runtime)', () => {
    const problems: string[] = []
    for (const [p, data] of entries) {
      const ref = refFor(rel(p))
      if (!ref) { problems.push(`${rel(p)}: no schema`); continue }
      const validate = ajv.compile({ $ref: ref })
      if (!validate(data)) problems.push(`${rel(p)}: ${ajv.errorsText(validate.errors)}`)
    }
    expect(problems).toEqual([])
  })

  it('fixtures.ts embeds exactly the JSON files (not stale)', () => {
    const embedded: Record<string, unknown> = {}
    for (const [n, variants] of Object.entries(fixtures.slices)) for (const [v, d] of Object.entries(variants)) embedded[`slices/${n}/${v}.json`] = d
    for (const [n, rr] of Object.entries(fixtures.actions)) { embedded[`actions/${n}.request.json`] = rr.request; embedded[`actions/${n}.response.json`] = rr.response }
    for (const [n, d] of Object.entries(fixtures.hooks)) embedded[`hooks/${n}.json`] = d
    for (const [n, d] of Object.entries(fixtures.hookReplies)) embedded[`hooks/PermissionRequest.reply.${n}.json`] = d
    for (const [n, d] of Object.entries(fixtures.statusline)) embedded[`statusline/${n}.json`] = d
    for (const [n, d] of Object.entries(fixtures.envelopes)) embedded[`envelopes/${n}.json`] = d
    const onDisk = Object.fromEntries(entries.map(([p, d]) => [rel(p), d]))
    expect(embedded).toEqual(onDisk)
  })

  it('every negative fixture is rejected by its schema', () => {
    const accepted: string[] = []
    const nonEmpty = Object.entries(negativeFiles)
    expect(nonEmpty.length).toBeGreaterThanOrEqual(15)
    for (const [p, data] of nonEmpty) {
      const ref = refFor(rel(p), true)
      expect(ref, rel(p)).not.toBeNull()
      if (ajv.compile({ $ref: ref! })(data)) accepted.push(rel(p))
    }
    expect(accepted).toEqual([])
    // settings.set must fail without lan (LAN deny-list wipe guard)
    const noLan = negativeFiles['../../../contracts/negative/actions/settings.set.request.no-lan.json']
    expect(noLan).toBeDefined()
  })

  it('exposes the documented fixture access paths with usable types', () => {
    const sys: SystemSliceEnvelope = fixtures.slices.system.ok
    const status: SliceStatus = fixtures.slices.system.loading.status
    const reply: HookReply = fixtures.hookReplies.deny
    expect(sys.status).toBe('ok')
    expect(status).toBe('loading')
    expect(reply.decision).toBe('deny')
    expect(fixtures.actions['claude.decide'].request.decision).toBe('allow')
    expect(fixtures.hooks.PermissionRequest.event).toBe('PermissionRequest')
    expect(fixtures.slices.media['browser-no-can'].data?.can).toEqual({ next: false, prev: false, shuffle: false, repeat: false })
  })
})
