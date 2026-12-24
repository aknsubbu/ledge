import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { fx } from '../../test/harness'
import type { Approval, ClaudeSlice, Session, TimerSlice } from '../../contract'
import type { RawEnvelope, SliceName } from '../../store/types'

type Oscillator = { frequency: { value: number }; onended: (() => void) | null }
let oscillators: Oscillator[]
let contexts: FakeContext[]

class FakeContext {
  state = 'suspended'
  currentTime = 0
  destination = {}
  // The session type at creation decides whether other audio is interrupted.
  sessionType = (navigator as unknown as { audioSession: { type: string } }).audioSession.type
  constructor() {
    contexts.push(this)
  }
  resume = async () => void (this.state = 'running')
  suspend = async () => void (this.state = 'suspended')
  createOscillator() {
    const oscillator = {
      type: '',
      frequency: { value: 0 },
      onended: null as (() => void) | null,
      connect: <T,>(node: T) => node,
      start: () => {},
      stop: () => queueMicrotask(() => oscillator.onended?.()),
    }
    oscillators.push(oscillator)
    return oscillator
  }
  createGain() {
    return {
      gain: { setValueAtTime: () => {}, linearRampToValueAtTime: () => {} },
      connect: <T,>(node: T) => node,
    }
  }
}

const session = (status: Session['status']): Session => ({
  ...(fx('claude').data as ClaudeSlice).sessions[0]!, id: 's1', status,
})
const approval = (id: string): Approval => ({
  ...(fx('claude').data as ClaudeSlice).approvals[0]!, id, state: 'pending',
})

let rev = 0
function claude(approvals: string[] = [], status: Session['status'] = 'working'): RawEnvelope {
  return { ...fx('claude'), rev: ++rev, data: { sessions: [session(status)], approvals: approvals.map(approval) } }
}
function timer(state: TimerSlice['state']): RawEnvelope {
  return { ...fx('timer'), rev: ++rev, data: { durationSec: 5, state } }
}

function audioSession() {
  Object.defineProperty(navigator, 'audioSession', { configurable: true, value: { type: 'auto' } })
}

// Fresh modules each time: the chime keeps its audio context and tap unlock for the life of the page.
async function load({ client = 'lan', supported = true } = {}) {
  vi.resetModules()
  oscillators = []
  contexts = []
  if (supported) audioSession()
  else Reflect.deleteProperty(navigator, 'audioSession')
  const [{ useStore, startStore }, { ChimeRuntime }, chime, { ThisDevice }] = await Promise.all([
    import('../../store/store'),
    import('./ChimeRuntime'),
    import('./chime'),
    import('../../screens/settings/ipad/ThisDevice'),
  ])
  const appinfo = fx('appinfo')
  useStore.setState({
    slices: { appinfo: { ...appinfo, data: { ...(appinfo.data as object), client: { kind: client, scope: 'control' } } } },
  })
  const apply = (slices: Partial<Record<SliceName, RawEnvelope>>, rest: { snapshots?: number; stale?: boolean } = {}) =>
    act(async () => useStore.setState((s) => ({ slices: { ...s.slices, ...slices }, ...rest })))
  const tap = () => act(async () => void fireEvent.click(document.body))
  return { useStore, startStore, ChimeRuntime, ThisDevice, chime, apply, tap }
}

async function running(options?: Parameters<typeof load>[0]) {
  const page = await load(options)
  render(<page.ChimeRuntime />)
  await page.apply({ claude: claude(), timer: timer('running') })
  return page
}

const later = () => vi.setSystemTime(Date.now() + 2001)

beforeEach(() => {
  localStorage.removeItem('ledge.chime')
  vi.stubGlobal('AudioContext', FakeContext)
  vi.useFakeTimers({ toFake: ['Date'] })
})
afterEach(() => {
  Reflect.deleteProperty(navigator, 'audioSession')
  localStorage.removeItem('ledge.chime')
})

test('chimes once for a new pending approval', async () => {
  const page = await load()
  render(<page.ChimeRuntime />)
  await page.tap()
  await page.apply({ claude: claude(['old']) })
  expect(oscillators).toHaveLength(0) // what is already waiting when the page first sees it

  await page.apply({ claude: claude(['old', 'new']) })
  expect(oscillators.map((o) => o.frequency.value)).toEqual([880, 1320])
  expect(contexts).toHaveLength(1)
  expect(contexts[0]!.sessionType).toBe('ambient')
  expect(contexts[0]!.state).toBe('suspended')

  later()
  await page.apply({ claude: claude(['old', 'new']) })
  expect(oscillators).toHaveLength(2)
})

test('stays quiet for what was already waiting after a reconnect', async () => {
  const page = await running()
  await page.tap()

  // A stream that stalled: the snapshot lands while stale, then the first byte clears it.
  await page.apply({}, { stale: true })
  await page.apply({ claude: claude(['a']) }, { snapshots: 1 })
  await page.apply({}, { stale: false })
  expect(oscillators).toHaveLength(0)

  // A quick reconnect never goes stale; the new snapshot alone must keep it quiet.
  await page.apply({ claude: claude(['a', 'b']) }, { snapshots: 2 })
  expect(oscillators).toHaveLength(0)

  await page.apply({ claude: claude(['a', 'b', 'c']) })
  expect(oscillators).toHaveLength(2)
})

test('chimes for a request that arrives right after the stream comes back', async () => {
  const page = await running()
  await page.tap()
  await page.apply({}, { stale: true })
  await page.apply({}, { snapshots: 1 })
  // Both updates in one tick, as the stream delivers them: React would batch these into a single render.
  await act(async () => {
    page.useStore.setState({ stale: false })
    page.useStore.setState((s) => ({ slices: { ...s.slices, claude: claude(['a']) } }))
  })
  expect(oscillators).toHaveLength(2)
})

test('chimes for a session that starts needing you and for a finished timer', async () => {
  const page = await running()
  await page.tap()
  await page.apply({ claude: claude([], 'needsYou') })
  expect(oscillators).toHaveLength(2)

  await page.apply({ claude: claude(['a'], 'needsYou') })
  expect(oscillators).toHaveLength(2) // at most one every two seconds

  later()
  await page.apply({ timer: timer('done') })
  expect(oscillators).toHaveLength(4)
})

test('is silent before a tap', async () => {
  const page = await running()
  await page.apply({ claude: claude(['a']) })
  expect(contexts).toHaveLength(0)
  expect(oscillators).toHaveLength(0)
})

test('is silent when switched off, but a tap still unlocks it', async () => {
  localStorage.setItem('ledge.chime', 'off')
  const page = await running()
  await page.tap()
  await page.apply({ claude: claude(['a']) })
  expect(oscillators).toHaveLength(0)
  expect(page.chime.chimeUnlocked()).toBe(true)

  await act(async () => page.chime.setChimeOn(true))
  expect(oscillators).toHaveLength(0) // nothing is replayed
  await page.apply({ claude: claude(['a', 'b']) })
  expect(oscillators).toHaveLength(2)
})

test('is silent without audioSession', async () => {
  const page = await running({ supported: false })
  await page.tap()
  await page.apply({ claude: claude(['a']) })
  expect(contexts).toHaveLength(0)
})

test('does not run in the Mac window', async () => {
  const page = await running({ client: 'window' })
  await page.tap()
  await page.apply({ claude: claude(['a']) })
  expect(contexts).toHaveLength(0)
})

test('the tap hint goes once sound is unlocked', async () => {
  const page = await load()
  render(<><page.ChimeRuntime /><page.ThisDevice /></>)
  expect(screen.getByText('Tap anywhere to turn on sound')).toBeTruthy()
  await page.tap()
  expect(screen.queryByText('Tap anywhere to turn on sound')).toBeNull()
})

function fakeMac(first: RawEnvelope) {
  const streams: ReadableStreamDefaultController<Uint8Array>[] = []
  const appinfo = fx('appinfo')
  const slices = {
    appinfo: { ...appinfo, data: { ...(appinfo.data as object), client: { kind: 'lan', scope: 'control' } } },
    claude: first,
  }
  vi.stubGlobal('fetch', async (url: string) => {
    if (url === '/api/snapshot') return new Response(JSON.stringify({ slices }))
    const body = new ReadableStream<Uint8Array>({ start: (controller) => void streams.push(controller) })
    return new Response(body)
  })
  const send = (stream: number, text: string) =>
    act(async () => {
      streams[stream]!.enqueue(new TextEncoder().encode(text))
      await new Promise((done) => setTimeout(done, 0))
    })
  const change = (stream: number, envelope: RawEnvelope) => {
    slices.claude = envelope
    return send(stream, `event: slice\ndata: ${JSON.stringify({ name: 'claude', slice: envelope })}\n\n`)
  }
  return { send, change, streams }
}

test('stays quiet for a request the stream held while the iPad slept', async () => {
  const page = await load()
  const mac = fakeMac(claude())
  const stop = page.startStore()
  try {
    render(<page.ChimeRuntime />)
    await vi.waitFor(() => expect(mac.streams).toHaveLength(1))
    await mac.send(0, ': connected\n\n')
    await page.tap()

    vi.setSystemTime(Date.now() + 5 * 60_000)
    await mac.change(0, claude(['asleep']))
    await vi.waitFor(() => expect(mac.streams).toHaveLength(2))
    await mac.send(1, ': connected\n\n')
    expect(oscillators).toHaveLength(0)

    later()
    await mac.change(1, claude(['asleep', 'awake']))
    await vi.waitFor(() => expect(oscillators).toHaveLength(2))
    expect(mac.streams).toHaveLength(2)
  } finally {
    stop()
  }
})

test('comes back after iOS takes the audio away', async () => {
  const page = await running()
  await page.tap()
  contexts[0]!.resume = async () => void (contexts[0]!.state = 'interrupted')
  await page.apply({ claude: claude(['a']) })
  expect(oscillators).toHaveLength(0)
  expect(page.chime.chimeUnlocked()).toBe(false)

  contexts[0]!.resume = async () => void (contexts[0]!.state = 'running')
  await page.tap()
  expect(page.chime.chimeUnlocked()).toBe(true)
  later()
  await page.apply({ claude: claude(['a', 'b']) })
  expect(oscillators).toHaveLength(2)
})

test('gives up on audio that never resumes, so a tap can try again', async () => {
  const page = await running()
  await page.tap()
  vi.useFakeTimers()
  contexts[0]!.resume = () => new Promise<never>(() => {})
  await page.apply({ claude: claude(['a']) })
  await act(async () => void (await vi.advanceTimersByTimeAsync(1100)))
  expect(oscillators).toHaveLength(0)
  expect(page.chime.chimeUnlocked()).toBe(false)
})
