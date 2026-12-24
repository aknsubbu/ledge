import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { fixtures } from '../contract'
import { act, refreshSnapshot, resync, startStore, toast, useStore, useToast } from './store'

const enc = new TextEncoder()
type Call = { url: string; init: RequestInit }

let calls: Call[]
let handler: (url: string, init: RequestInit) => Promise<Response>
let sse: { res: Response; push: (s: string) => void; end: () => void }
let stop: (() => void) | undefined

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } })

function openSse() {
  let ctrl!: ReadableStreamDefaultController<Uint8Array>
  const body = new ReadableStream<Uint8Array>({ start: (c) => (ctrl = c) })
  return {
    res: new Response(body, { status: 200 }),
    push: (s: string) => ctrl.enqueue(enc.encode(s)),
    end: () => ctrl.close(),
  }
}

const env = (rev: number, name: 'system' = 'system') => {
  const e = structuredClone(fixtures.slices[name].ok)
  e.rev = rev
  return e
}

function route(snapshot: unknown = { slices: { system: env(17) } }) {
  handler = async (url) => {
    if (url === '/api/snapshot') return json(snapshot)
    if (url === '/api/events') return sse.res
    return json({ ok: true })
  }
}

const sliceEvent = (name: string, e: unknown) => `event: slice\ndata: ${JSON.stringify({ name, slice: e })}\n\n`

const flush = () => (vi.isFakeTimers() ? vi.advanceTimersByTimeAsync(0) : new Promise((r) => setTimeout(r, 0)))
const callsTo = (url: string) => calls.filter((c) => c.url === url)

beforeEach(() => {
  vi.stubGlobal('fetch', (url: string, init: RequestInit = {}) => {
    calls.push({ url, init })
    return handler(url, init)
  })
  calls = []
  sse = openSse()
  route()
  window.location.hash = ''
  useStore.setState(useStore.getInitialState(), true)
  useToast.setState({ message: undefined })
})

afterEach(() => {
  stop?.()
  stop = undefined
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

test('snapshotLoadPopulatesSlices', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(17))
})

test('each applied snapshot is counted, so a reload can be told from a live update', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(17))
  expect(useStore.getState().snapshots).toBe(1)
  sse.push(sliceEvent('system', env(18)))
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(18))
  expect(useStore.getState().snapshots).toBe(1)
  await refreshSnapshot()
  expect(useStore.getState().snapshots).toBe(2)
})

test('an edit published during the snapshot fetch is replayed on top of the snapshot', async () => {
  handler = async (url) => {
    if (url === '/api/events') return sse.res
    expect(callsTo('/api/events')).toHaveLength(1)
    sse.push(sliceEvent('system', env(18)))
    return json({ slices: { system: env(17) } })
  }
  stop = startStore()
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(18))
})

test('a failing snapshot does not cut off live updates, and is retried without undoing them', async () => {
  vi.useFakeTimers()
  let snapshotWorks = false
  handler = async (url) => {
    if (url === '/api/events') return sse.res
    if (url === '/api/snapshot') return snapshotWorks ? json({ slices: { system: env(17) } }) : json({}, 500)
    return json({ ok: true })
  }
  stop = startStore()
  await flush()
  sse.push(sliceEvent('system', env(18)))
  await flush()
  expect(useStore.getState().slices.system?.rev).toBe(18)

  snapshotWorks = true
  await vi.advanceTimersByTimeAsync(500)
  expect(callsTo('/api/snapshot')).toHaveLength(2)
  expect(callsTo('/api/events')).toHaveLength(1)
  expect(useStore.getState().slices.system?.rev).toBe(18)
})

test('sliceEventAppliedOnlyWhenRevNewer', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(17))
  sse.push(sliceEvent('system', env(16)))
  await flush()
  expect(useStore.getState().slices.system?.rev).toBe(17)
  sse.push(sliceEvent('system', env(18)))
  await vi.waitFor(() => expect(useStore.getState().slices.system?.rev).toBe(18))
})

test('reconnectBackoffIs500_1000_2000_4000_8000_8000 and reloads the snapshot each time', async () => {
  vi.useFakeTimers()
  handler = async (url) => {
    if (url === '/api/snapshot') return json({ slices: {} })
    if (url === '/api/events') throw new TypeError('network down')
    return json({ ok: true })
  }
  stop = startStore()
  await flush()
  const delays = [500, 1000, 2000, 4000, 8000, 8000]
  expect(callsTo('/api/events')).toHaveLength(1)
  for (const [i, d] of delays.entries()) {
    await vi.advanceTimersByTimeAsync(d - 1)
    expect(callsTo('/api/events')).toHaveLength(i + 1)
    await vi.advanceTimersByTimeAsync(1)
    expect(callsTo('/api/events')).toHaveLength(i + 2)
    expect(callsTo('/api/snapshot')).toHaveLength(i + 2)
  }
})

test('staleTrueAfter20sWithoutBytes, and late bytes reopen the stream with a fresh snapshot', async () => {
  vi.useFakeTimers()
  stop = startStore()
  await flush()
  await vi.advanceTimersByTimeAsync(21_000)
  expect(useStore.getState().stale).toBe(true)

  const late = sse
  sse = openSse()
  sse.push(': connected\n\n')
  late.push(sliceEvent('system', env(99))) // queued during the silence: the new snapshot replaces it
  await vi.waitFor(() => expect(useStore.getState().stale).toBe(false))
  expect(callsTo('/api/events')).toHaveLength(2)
  expect(callsTo('/api/snapshot')).toHaveLength(2)
  expect(useStore.getState().slices.system?.rev).toBe(17)
})

test('bytes that arrive on time keep the same stream', async () => {
  vi.useFakeTimers()
  stop = startStore()
  await flush()
  for (let i = 0; i < 4; i++) {
    await vi.advanceTimersByTimeAsync(15_000)
    sse.push(': ping\n\n')
    await flush()
  }
  expect(useStore.getState().stale).toBe(false)
  expect(callsTo('/api/events')).toHaveLength(1)
})

test('firstLoadExchangesHashToken', async () => {
  window.location.hash = '#token=abc'
  stop = startStore()
  await vi.waitFor(() => expect(callsTo('/api/session')).toHaveLength(1))
  const s = callsTo('/api/session')[0]!
  expect(s.init.method).toBe('POST')
  expect((s.init.headers as Record<string, string>).Authorization).toBe('Bearer abc')
  expect(window.location.hash).toBe('')
})

test('noHashMeansNoSessionCall', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(callsTo('/api/snapshot')).toHaveLength(1))
  expect(callsTo('/api/session')).toHaveLength(0)
})

test('everyRequestSendsXLedgeAndSameOriginCredentials', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(callsTo('/api/events')).toHaveLength(1))
  await act('audio.setVolume', { value: 0.5 })
  expect(calls.length).toBeGreaterThan(2)
  for (const c of calls) {
    expect((c.init.headers as Record<string, string>)['X-Ledge']).toBe('1')
    expect(c.init.credentials).toBe('same-origin')
  }
})

test('actPostsJsonToActionsPath', async () => {
  const r = await act('audio.setVolume', { value: 0.5 })
  expect(r).toEqual({ ok: true })
  const c = callsTo('/api/actions/audio.setVolume')[0]!
  expect(c.init.method).toBe('POST')
  expect(c.init.body).toBe(JSON.stringify({ value: 0.5 }))
  expect((c.init.headers as Record<string, string>)['Content-Type']).toBe('application/json')
})

test('actErrorToastsMessage', async () => {
  handler = async () => json({ ok: false, error: { code: 'badRequest', message: 'Nope' } }, 400)
  const r = await act('x')
  expect(r.ok).toBe(false)
  expect(useToast.getState().message).toBe('Nope')
})

test('actSilentSuppressesToast', async () => {
  handler = async () => json({ ok: false, error: { code: 'badRequest', message: 'Nope' } }, 400)
  await act('x', undefined, { silent: true })
  expect(useToast.getState().message).toBeUndefined()
})

test('actNetworkFailureResolvesUnavailable', async () => {
  handler = async () => {
    throw new TypeError('offline')
  }
  const r = await act('x')
  expect(r).toEqual({ ok: false, error: { code: 'unavailable', message: "Can't reach Ledge" } })
})

const clientIs = (scope: 'view' | 'control') =>
  useStore.setState({
    slices: { appinfo: { rev: 1, status: 'ok', updatedAt: 0, data: { client: { kind: 'lan', scope } } } },
  })

test('a 403 denied on a view-only device says so', async () => {
  clientIs('view')
  handler = async () => json({ ok: false, error: { code: 'denied', message: 'not allowed' } }, 403)
  await act('claude.decide', { approvalId: 'a', decision: 'allow' })
  expect(useToast.getState().message).toBe('View-only device')
})

test('a 403 denied on a device with control shows why', async () => {
  clientIs('control')
  const message = 'Screen Recording access denied'
  handler = async () => json({ ok: false, error: { code: 'denied', message } }, 403)
  const r = await act('capture.screen', {})
  expect(useToast.getState().message).toBe(message)
  expect(r).toEqual({ ok: false, error: { code: 'denied', message } })
})

test('a short message goes away quickly and a long one stays long enough to read', () => {
  vi.useFakeTimers()
  try {
    toast('Saved')
    vi.advanceTimersByTime(1300)
    expect(useToast.getState().message).toBeUndefined()

    const long = 'Screen Recording access denied — enable Ledge in System Settings, then reopen Ledge'
    toast(long)
    vi.advanceTimersByTime(4000)
    expect(useToast.getState().message).toBe(long)
    vi.advanceTimersByTime(5000)
    expect(useToast.getState().message).toBeUndefined()
  } finally {
    vi.useRealTimers()
  }
})

test('resyncReopensTheStreamAndSnapshot', async () => {
  stop = startStore()
  await vi.waitFor(() => expect(callsTo('/api/events')).toHaveLength(1))
  await resync()
  expect(callsTo('/api/events')).toHaveLength(2)
  expect(callsTo('/api/snapshot')).toHaveLength(2)
})

test('refreshSnapshotAppliesTheSnapshot', async () => {
  handler = async (url) => (url === '/api/snapshot' ? json({ slices: { system: env(40) } }) : json({ ok: true }))
  await refreshSnapshot()
  expect(useStore.getState().slices.system?.rev).toBe(40)
})
