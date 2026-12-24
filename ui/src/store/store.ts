import { create } from 'zustand'
import type { AppClient, AppInfoSlice } from '../contract'
import { request } from './api'
import { readSse } from './sse'
import type { ActionResult, RawEnvelope, SliceData, SliceName, SliceState } from './types'

type StoreState = {
  slices: Partial<Record<SliceName, RawEnvelope>>
  stale: boolean
  lastBytesAt: number
  // How many snapshots have been applied, so a reload can be told from a live update.
  snapshots: number
}

export const useStore = create<StoreState>()(() => ({ slices: {}, stale: false, lastBytesAt: 0, snapshots: 0 }))

const STALE_MS = 20_000
const BACKOFF_MS = [500, 1000, 2000, 4000, 8000, 8000]

let gen = 0
let running = false
let attempt = 0
let timer: ReturnType<typeof setTimeout> | undefined
let controller: AbortController | undefined

function touch() {
  useStore.setState({ lastBytesAt: Date.now(), stale: false })
}

function tickStale() {
  const stale = Date.now() - useStore.getState().lastBytesAt > STALE_MS
  if (stale !== useStore.getState().stale) useStore.setState({ stale })
}

function applySlice(name: string, env: RawEnvelope) {
  const cur = useStore.getState().slices[name as SliceName]
  if (cur && env.rev <= cur.rev) return
  useStore.setState((s) => ({ slices: { ...s.slices, [name]: env } }))
}

type Slices = StoreState['slices']

async function fetchSnapshot(signal?: AbortSignal): Promise<Slices> {
  const res = await request('/api/snapshot', { signal })
  if (!res.ok) throw new Error(`snapshot ${res.status}`)
  return ((await res.json()) as { slices: Slices }).slices
}

export async function refreshSnapshot(signal?: AbortSignal): Promise<void> {
  const slices = await fetchSnapshot(signal)
  if (!signal?.aborted) useStore.setState((s) => ({ slices, snapshots: s.snapshots + 1 }))
}

// Loads the snapshot under its own time limit, so a slow or failing one never closes the event stream.
// `live` holds what the stream has delivered; the snapshot must not undo anything newer in it.
async function loadSnapshot(connection: AbortSignal, live: Slices): Promise<boolean> {
  const limit = new AbortController()
  const abort = () => limit.abort()
  connection.addEventListener('abort', abort)
  const timeout = setTimeout(abort, STALE_MS)
  try {
    const slices: Record<string, RawEnvelope | undefined> = await fetchSnapshot(limit.signal)
    if (connection.aborted) return false
    for (const [name, env] of Object.entries(live as Record<string, RawEnvelope>)) {
      const loaded = slices[name]
      if (!loaded || env.rev > loaded.rev) slices[name] = env
    }
    useStore.setState((s) => ({ slices, snapshots: s.snapshots + 1 }))
    return true
  } catch {
    return false
  } finally {
    clearTimeout(timeout)
    connection.removeEventListener('abort', abort)
  }
}

async function retrySnapshot(connection: AbortSignal, live: Slices): Promise<void> {
  for (let n = 0; !connection.aborted; n++) {
    await new Promise((done) => setTimeout(done, BACKOFF_MS[Math.min(n, BACKOFF_MS.length - 1)]))
    if (connection.aborted || (await loadSnapshot(connection, live))) return
  }
}

async function connect(): Promise<void> {
  const my = ++gen
  clearTimeout(timer)
  controller?.abort()
  const c = new AbortController()
  controller = c
  const retry = () => {
    if (my !== gen || !running) return
    c.abort()
    timer = setTimeout(() => void connect(), BACKOFF_MS[Math.min(attempt, BACKOFF_MS.length - 1)])
    attempt++
  }
  const deadline = setTimeout(() => c.abort(), STALE_MS)
  try {
    // The server registers the subscriber before sending the stream headers.
    // Bytes received during the snapshot fetch stay queued in the response body.
    let response: Response
    try {
      response = await request('/api/events', { signal: c.signal })
      if (!response.ok || !response.body) throw new Error(`events ${response.status}`)
    } catch (error) {
      if (!c.signal.aborted) await refreshSnapshot(c.signal)
      throw error
    }
    clearTimeout(deadline)
    const live: Record<string, RawEnvelope> = {}
    const loaded = await loadSnapshot(c.signal, live as Slices)
    c.signal.throwIfAborted()
    // Counted per stream: a new one must not inherit the silence that ended the last.
    let lastChunk = Date.now()
    void readSse(response.body, {
      onChunk: () => {
        if (c.signal.aborted) return
        // Silence this long means the page slept or the link stalled. What the stream still holds from then is
        // old news that would look new if applied as live, so start over from a snapshot.
        if (Date.now() - lastChunk > STALE_MS) return void resync()
        lastChunk = Date.now()
        attempt = 0
        touch()
      },
      onSlice: (name, slice) => {
        if (c.signal.aborted) return
        const env = slice as RawEnvelope
        if (!live[name] || env.rev > live[name].rev) live[name] = env
        applySlice(name, env)
      },
    }).then(retry, retry)
    if (!loaded) void retrySnapshot(c.signal, live as Slices)
  } catch {
    retry()
  } finally {
    clearTimeout(deadline)
  }
}

async function exchangeToken(): Promise<void> {
  const m = /[#&]token=([^&]+)/.exec(window.location.hash)
  if (!m) return
  const token = decodeURIComponent(m[1]!)
  window.history.replaceState(null, '', window.location.pathname + window.location.search)
  try {
    await request('/api/session', { method: 'POST', bearer: token })
  } catch {
    // Offline or refused: the snapshot request will surface the error state.
  }
}

// Starts the snapshot + SSE loop. Returns a stop function (used by App's effect cleanup).
export function startStore(): () => void {
  running = true
  touch()
  const tick = setInterval(tickStale, 1000)
  void (async () => {
    await exchangeToken()
    if (running) await connect()
  })()
  return () => {
    running = false
    gen++
    controller?.abort()
    clearTimeout(timer)
    clearInterval(tick)
  }
}

// Re-fetches the snapshot and reopens the stream with a fresh backoff (used on resume).
export async function resync(): Promise<void> {
  attempt = 0
  await connect()
}

export function useSlice<K extends SliceName>(name: K): SliceState<K> {
  const env = useStore((s) => s.slices[name])
  const stale = useStore((s) => s.stale)
  if (!env) return { status: 'loading', stale }
  return {
    status: env.status,
    message: env.message,
    data: env.data as SliceData<K> | undefined,
    stale,
    updatedAt: env.updatedAt,
  }
}

// Missing appinfo (not loaded yet) is treated as a control window; the server enforces scope anyway.
export function useClient(): AppClient {
  const env = useStore((s) => s.slices.appinfo)
  return (env?.data as AppInfoSlice | undefined)?.client ?? { kind: 'window', scope: 'control' }
}

export function useCanAct(): boolean {
  return useClient().scope !== 'view'
}

type ToastState = { message?: string }
export const useToast = create<ToastState>()(() => ({}))
let toastTimer: ReturnType<typeof setTimeout> | undefined

export function toast(msg: string): void {
  useToast.setState({ message: msg })
  clearTimeout(toastTimer)
  // Long messages say what to do next, so they stay long enough to read.
  const ms = Math.min(9000, Math.max(1300, msg.length * 60))
  toastTimer = setTimeout(() => useToast.setState({ message: undefined }), ms)
}

export async function act(name: string, params?: unknown, opts?: { silent?: boolean }): Promise<ActionResult> {
  const silent = opts?.silent === true
  const fail = (code: string, message: string): ActionResult => {
    if (!silent) toast(message)
    return { ok: false, error: { code, message } }
  }
  let res: Response
  try {
    res = await request(`/api/actions/${name}`, { json: params ?? {} })
  } catch {
    return fail('unavailable', "Can't reach Ledge")
  }
  let body: Partial<ActionResult> | undefined
  try {
    body = (await res.json()) as Partial<ActionResult>
  } catch {
    body = undefined
  }
  if (body && body.ok === true) return body as ActionResult
  const err = body && body.ok === false ? body.error : undefined
  // A refusal is only about the device when the device is view-only; otherwise the server's reason matters
  // (a missing macOS permission, a process that cannot be quit).
  const client = (useStore.getState().slices.appinfo?.data as AppInfoSlice | undefined)?.client
  if (res.status === 403 && err?.code === 'denied' && client?.scope === 'view') return fail('denied', 'View-only device')
  return fail(err?.code ?? 'internal', err?.message ?? `HTTP ${res.status}`)
}
