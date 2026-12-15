/// <reference types="node" />
// @vitest-environment node
import { spawn, type ChildProcess } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import Ajv2020 from 'ajv/dist/2020.js'
import addFormats from 'ajv-formats'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(here, '../../..')
const schemaDir = path.join(repoRoot, 'contracts/schema')
const serverFile = path.join(repoRoot, 'scripts/mock-server.mjs')

let child: ChildProcess
let base = ''
const exited = new Promise<never>((_, reject) => {
  // resolved below once the child is spawned
  void reject
})

function startServer(args: string[]): Promise<string> {
  return new Promise((resolve, reject) => {
    child = spawn(process.execPath, [serverFile, '--port=0', ...args], { stdio: ['ignore', 'pipe', 'pipe'] })
    let out = ''
    child.stdout!.on('data', (d: Buffer) => {
      out += d.toString()
      const m = out.match(/^MOCK_LISTENING (http:\/\/127\.0\.0\.1:\d+)$/m)
      if (m) resolve(m[1])
    })
    child.stderr!.on('data', (d: Buffer) => { out += d.toString() })
    child.on('exit', (code: number | null) => reject(new Error(`mock server exited early (${code}): ${out}`)))
  })
}

function readJSON(p: string) {
  return JSON.parse(fs.readFileSync(p, 'utf8'))
}

function allSchemas(): object[] {
  const out: object[] = []
  const walk = (d: string) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name)
      if (e.isDirectory()) walk(p)
      else if (e.name.endsWith('.json')) out.push(readJSON(p))
    }
  }
  walk(schemaDir)
  return out
}

describe('mock backend', () => {
  beforeAll(async () => {
    base = await startServer([])
  }, 15000)

  afterAll(() => {
    child?.kill()
    void exited
  })

  it('serves all 25 slices, each valid against its schema', async () => {
    const ajv = new Ajv2020({ strict: true, allErrors: true })
    addFormats(ajv)
    for (const s of allSchemas()) ajv.addSchema(s as object)
    const snap = (await (await fetch(`${base}/api/snapshot`)).json()) as { slices: Record<string, unknown> }
    expect(Object.keys(snap.slices)).toHaveLength(25)
    for (const [name, env] of Object.entries(snap.slices)) {
      const schemaId = `https://ledge.dev/contract/slices/${name}.json`
      const validate = ajv.getSchema(schemaId)
      expect(validate, name).toBeDefined()
      expect(validate!(env), `${name}: ${ajv.errorsText(validate!.errors)}`).toBe(true)
    }
  })

  it('claude.decide flips the approval, second identical call is invalidState', async () => {
    const body = JSON.stringify({ approvalId: 'appr-7d1c4e', decision: 'allow' })
    const headers = { 'content-type': 'application/json' }
    const first = await fetch(`${base}/api/actions/claude.decide`, { method: 'POST', headers, body })
    expect(await first.json()).toEqual({ ok: true })
    const snap = (await (await fetch(`${base}/api/snapshot`)).json()) as {
      slices: { claude: { data: { approvals: { id: string; state: string }[] } } }
    }
    const appr = snap.slices.claude.data.approvals.find((a) => a.id === 'appr-7d1c4e')
    expect(appr?.state).toBe('allowed')
    const second = await fetch(`${base}/api/actions/claude.decide`, { method: 'POST', headers, body })
    expect(await second.json()).toEqual({ ok: false, error: { code: 'invalidState', message: expect.any(String) } })
  })

  it('timer.reset accepts a length only when idle or done', async () => {
    const action = async (name: string, params = {}) => (await fetch(`${base}/api/actions/timer.${name}`, {
      method: 'POST', body: JSON.stringify(params),
    })).json()
    await action('reset')
    expect((await action('reset', { durationSec: 10_860 })).error?.code).toBe('badRequest')
    expect(await action('reset', { durationSec: 3600 })).toEqual({ ok: true })
    await action('start')
    expect((await action('reset', { durationSec: 900 })).error?.code).toBe('invalidState')
    await action('pause')
    expect((await action('reset', { durationSec: 900 })).error?.code).toBe('invalidState')
    await action('reset')
    const snapshot = await (await fetch(`${base}/api/snapshot`)).json()
    expect(snapshot.slices.timer.data).toEqual({ state: 'idle', durationSec: 3600 })
  })

  it('SSE delivers a slice event after a POST', async () => {
    const ac = new AbortController()
    const res = await fetch(`${base}/api/events`, { signal: ac.signal })
    expect(res.ok).toBe(true)
    const reader = res.body!.getReader()
    const dec = new TextDecoder()
    await fetch(`${base}/api/actions/layout.set`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ version: 1, placed: {} }),
    })
    let text = ''
    const deadline = Date.now() + 5000
    while (!text.includes('event: slice') && Date.now() < deadline) {
      const { value, done } = await reader.read()
      if (done) break
      text += dec.decode(value)
    }
    ac.abort()
    expect(text).toContain('event: slice')
  })
})
