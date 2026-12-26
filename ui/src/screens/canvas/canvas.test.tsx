import { fireEvent, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import type { Session } from '../../contract'
import { ConfirmDialog } from '../../components/ConfirmDialog'
import { fmtDuration } from '../../lib/format'
import { fx, renderScreen } from '../../test/harness'
import { useToast } from '../../store/store'
import type { RawEnvelope } from '../../store/types'
import Canvas from './Canvas'
import App from '../../app/App'
import * as store from '../../store/store'

const NOW = 1795694400 // fixture updatedAt
const W = 1004
const H = 570

// Plain 2D-context double: records every call; getImageData returns a distinct object per call.
let ctx: Record<string, any>
// The context of any other canvas: the one the exported picture is painted on.
let out: Record<string, any>

function makeCtx() {
  return {
    imageSmoothingQuality: '',
    lineWidth: 1,
    strokeStyle: '',
    fillStyle: '',
    fillRect: vi.fn(),
    lineCap: '',
    lineJoin: '',
    beginPath: vi.fn(),
    moveTo: vi.fn(),
    lineTo: vi.fn(),
    stroke: vi.fn(),
    clearRect: vi.fn(),
    drawImage: vi.fn(),
  }
}

beforeEach(() => {
  ctx = makeCtx()
  out = makeCtx()
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(function (this: HTMLCanvasElement) {
    return (this.id === 'cv' ? ctx : out) as never
  })
  // The drawing surface itself is see-through, so exporting it directly is told apart here.
  vi.spyOn(HTMLCanvasElement.prototype, 'toDataURL').mockImplementation(function (this: HTMLCanvasElement) {
    return this.id === 'cv' ? 'data:image/png;base64,SEETHROUGH' : 'data:image/png;base64,AAAA'
  })
  localStorage.clear()
  sessionStorage.clear()
})

afterEach(() => {
  vi.restoreAllMocks()
})

function claudeEnv(mutate?: (sessions: Session[]) => void): RawEnvelope {
  const env = fx('claude')
  mutate?.((env.data as { sessions: Session[] }).sessions)
  return env
}

const canvasEl = () => document.querySelector('canvas') as HTMLCanvasElement
const sendButtons = () => screen.getAllByRole('button', { name: /^Send to / })

test('pointerDragStrokesAndUsesPenPressure', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  const cv = canvasEl()
  fireEvent.pointerDown(cv, { pointerType: 'pen', pressure: 0.5, clientX: 10, clientY: 10 })
  fireEvent.pointerMove(cv, { pointerType: 'pen', pressure: 0.5, clientX: 50, clientY: 20 })
  fireEvent.pointerUp(cv, { pointerType: 'pen', pressure: 0, clientX: 50, clientY: 20 })
  expect(ctx.lineWidth).toBe(3)
  expect(ctx.lineTo).toHaveBeenCalledWith(50, 20)
  expect(ctx.stroke).toHaveBeenCalled()
})

const drag = (from: number, to: number) => {
  const cv = canvasEl()
  fireEvent.pointerDown(cv, { pointerType: 'mouse', clientX: from, clientY: from })
  fireEvent.pointerMove(cv, { pointerType: 'mouse', clientX: to, clientY: to })
  fireEvent.pointerUp(cv, { pointerType: 'mouse', clientX: to, clientY: to })
}

// Where the lines painted by the next repaint end.
function repaintedBy(button: string) {
  ctx.lineTo.mockClear()
  fireEvent.click(screen.getByRole('button', { name: button }))
  return ctx.lineTo.mock.calls
}

const contact = (pointerType: string, from: number, to: number) => {
  const cv = canvasEl()
  fireEvent.pointerDown(cv, { pointerType, pressure: 0.5, clientX: from, clientY: from })
  fireEvent.pointerMove(cv, { pointerType, pressure: 0.5, clientX: to, clientY: to })
  fireEvent.pointerUp(cv, { pointerType, clientX: to, clientY: to })
}
const open = () => renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
const linesBy = (act: () => void) => {
  ctx.lineTo.mockClear()
  act()
  return ctx.lineTo.mock.calls
}

test('a finger draws until a Pencil has been used', () => {
  open()
  expect(linesBy(() => contact('touch', 1, 5))).toEqual([[5, 5]])
})

test('once a Pencil has drawn, a finger or palm draws nothing and leaves no Undo step', () => {
  open()
  contact('pen', 1, 5)
  expect(linesBy(() => contact('touch', 10, 20))).toEqual([])
  expect(repaintedBy('Undo')).toEqual([])
})

test('the Pencil is still remembered after leaving the screen and coming back', () => {
  const first = open()
  contact('pen', 1, 5)
  first.unmount()
  open()
  expect(linesBy(() => contact('touch', 10, 20))).toEqual([])
})

test('a trackpad or mouse still draws after the Pencil', () => {
  open()
  contact('pen', 1, 5)
  expect(linesBy(() => contact('mouse', 10, 20))).toEqual([[20, 20]])
})

test('clearEmptiesCanvasAndIsUndoable', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  drag(1, 5)
  expect(repaintedBy('Clear')).toEqual([])
  expect(ctx.clearRect).toHaveBeenCalledWith(0, 0, W, H)
  expect(repaintedBy('Undo')).toEqual([[5, 5]])
})

test('undo takes away the last stroke and keeps the ones before it', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  drag(1, 5)
  drag(10, 20)
  expect(repaintedBy('Undo')).toEqual([[5, 5]])
  expect(repaintedBy('Undo')).toEqual([])
})

test('a grab whose picture cannot be loaded says so', async () => {
  class BrokenImage {
    onerror: (() => void) | null = null
    set src(_v: string) {
      queueMicrotask(() => this.onerror?.())
    }
  }
  vi.stubGlobal('Image', BrokenImage)
  renderScreen(<Canvas />, {
    slices: { claude: fx('claude') },
    now: NOW,
    respond: () => ({ ok: true, data: { path: '/c/x.png', url: '/api/assets/capture/x.png' } }),
  })
  fireEvent.click(screen.getByRole('button', { name: 'Grab Mac screen' }))
  await waitFor(() => expect(useToast.getState().message).toBe("Couldn't load the screenshot"))
  expect(ctx.drawImage).not.toHaveBeenCalled()
})

async function grabPicture(naturalWidth: number, naturalHeight: number) {
  class FakeImage {
    onload: (() => void) | null = null
    naturalWidth = naturalWidth
    naturalHeight = naturalHeight
    set src(_v: string) {
      queueMicrotask(() => this.onload?.())
    }
  }
  vi.stubGlobal('Image', FakeImage)
  ctx.drawImage.mockClear()
  fireEvent.click(screen.getByRole('button', { name: 'Grab Mac screen' }))
  await waitFor(() => expect(ctx.drawImage).toHaveBeenCalled())
}

const renderWithGrab = () =>
  renderScreen(<Canvas />, {
    slices: { claude: fx('claude') },
    now: NOW,
    respond: (name) =>
      name === 'capture.screen'
        ? { ok: true, data: { path: '/c/x.png', url: '/api/assets/capture/x.png' } }
        : { ok: true },
  })

const size = () => [canvasEl().width, canvasEl().height]

test('a grab keeps the screen at its own size', async () => {
  const { actCalls } = renderWithGrab()
  await grabPicture(2560, 1440)
  expect(actCalls.map((a) => a.name)).toContain('capture.screen')
  expect(size()).toEqual([2560, 1440])
  expect(ctx.drawImage).toHaveBeenCalledWith(expect.anything(), 0, 0, 2560, 1440)
})

test('a screen larger than Claude keeps is shrunk in proportion', async () => {
  renderWithGrab()
  await grabPicture(3024, 1964)
  const [w, h] = size()
  expect(w).toBeGreaterThan(2300)
  expect(w).toBeLessThanOrEqual(2576)
  // Claude counts 28px squares and keeps at most 4784 of them.
  expect(Math.ceil(w! / 28) * Math.ceil(h! / 28)).toBeLessThanOrEqual(4784)
  expect(w! / h!).toBeCloseTo(3024 / 1964, 2)
})

test('a tall screen is not squeezed into the wide sheet', async () => {
  renderWithGrab()
  await grabPicture(1080, 1920)
  expect(size()).toEqual([1080, 1920])
  // The stylesheet fits the sheet to the card from these.
  expect(canvasEl().style.getPropertyValue('--w')).toBe('1080')
  expect(canvasEl().style.getPropertyValue('--h')).toBe('1920')
})

test('Clear gives back the blank sheet, and Undo brings the grab back', async () => {
  renderWithGrab()
  await grabPicture(2560, 1440)
  fireEvent.click(screen.getByRole('button', { name: 'Clear' }))
  expect(size()).toEqual([W, H])
  ctx.drawImage.mockClear()
  fireEvent.click(screen.getByRole('button', { name: 'Undo' }))
  expect(size()).toEqual([2560, 1440])
  expect(ctx.drawImage).toHaveBeenCalledWith(expect.anything(), 0, 0, 2560, 1440)
})

test('undoing a grab restores the blank sheet and what was drawn on it', async () => {
  renderWithGrab()
  drag(1, 5)
  await grabPicture(2560, 1440)
  ctx.drawImage.mockClear()
  expect(repaintedBy('Undo')).toEqual([[5, 5]])
  expect(size()).toEqual([W, H])
  expect(ctx.drawImage).not.toHaveBeenCalled()
})

test('a grab ends the stroke in progress, so no line carries onto the new picture', async () => {
  renderWithGrab()
  fireEvent.pointerDown(canvasEl(), { pointerType: 'mouse', clientX: 1, clientY: 1 })
  await grabPicture(2560, 1440)
  ctx.stroke.mockClear()
  fireEvent.pointerMove(canvasEl(), { pointerType: 'mouse', clientX: 9, clientY: 9 })
  expect(ctx.stroke).not.toHaveBeenCalled()
})

test('pen width is a size on screen, however many pixels the picture has', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  // Shown at half its own size, so each screen pixel is two of the picture's.
  vi.spyOn(canvasEl(), 'getBoundingClientRect').mockReturnValue(new DOMRect(0, 0, W / 2, H / 2))
  drag(1, 5)
  expect(ctx.lineWidth).toBe(5)
  expect(ctx.lineTo).toHaveBeenCalledWith(10, 10)
})

test('a picture too large for the Mac is sent smaller instead of being refused', async () => {
  const widths: number[] = []
  vi.spyOn(HTMLCanvasElement.prototype, 'toDataURL').mockImplementation(function (this: HTMLCanvasElement) {
    widths.push(this.width)
    return `data:image/png;base64,${this.width >= W ? 'A'.repeat(14_000_000) : 'AAAA'}`
  })
  const { actCalls } = renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  fireEvent.click(screen.getByRole('button', { name: 'Copy to Mac' }))
  await waitFor(() => expect(actCalls).toHaveLength(1))
  expect(actCalls[0]!.params).toEqual({ pngBase64: 'AAAA' })
  expect(widths).toEqual([W, 753])
})

test('canvas only offers Claude sessions as image destinations', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude', 'codex') }, now: NOW })
  expect(sendButtons().map((b) => b.textContent)).toEqual(['Send to docs'])
})

test('sessions that share a name say what each last did, and the others stay as they are', () => {
  const env = fx('claude')
  const sessions = (env.data as { sessions: Session[] }).sessions
  renderScreen(<Canvas />, { slices: { claude: env }, now: NOW })
  const quiet = sessions.find((s) => s.project === 'ledge' && !s.activity)!
  expect(sendButtons().map((b) => [...b.childNodes].map((n) => n.textContent).join('').trim())).toContain('Send to dotfiles')
  expect(sendButtons().map((b) => b.querySelector('.send-what')?.textContent ?? null)).toEqual(
    sessions.map((s) =>
      s.project !== 'ledge' ? null : s === quiet ? `started ${fmtDuration(NOW - s.startedAt)} ago` : s.activity,
    ),
  )
})

test('sendDisabledWithReasonWhenNoCanInject', () => {
  const env = claudeEnv((ss) => {
    ss.forEach((s) => (s.canInject = false))
    ss[0]!.terminal = 'vscode'
    ss[1]!.terminal = 'unknown'
  })
  renderScreen(<Canvas />, { slices: { claude: env }, now: NOW })
  const buttons = sendButtons()
  expect((buttons[0] as HTMLButtonElement).disabled).toBe(true)
  expect(buttons[0]!.title).toBe('VS Code sessions are monitor-only')
  expect((buttons[1] as HTMLButtonElement).disabled).toBe(true)
  expect(buttons[1]!.title).toBe('This terminal does not support injection')
})

test('sendSavesThenInjectsWithCaption', async () => {
  const env = claudeEnv((ss) => ss.forEach((s) => ((s.canInject = true), (s.status = 'idle'))))
  const session = (env.data as { sessions: Session[] }).sessions[0]!
  const { actCalls } = renderScreen(
    <>
      <Canvas />
      <ConfirmDialog />
    </>,
    {
      slices: { claude: env },
      now: NOW,
      respond: (name) => (name === 'canvas.save' ? { ok: true, data: { path: '/d/c.png' } } : { ok: true }),
    },
  )
  fireEvent.click(sendButtons()[0]!)
  await waitFor(() => expect(actCalls.map((a) => a.name)).toEqual(['canvas.save', 'claude.injectImage']))
  expect(actCalls[0]!.params).toEqual({ pngBase64: 'AAAA' })
  expect(actCalls[1]!.params).toEqual({ sessionId: session.id, path: '/d/c.png', caption: 'Annotated screenshot' })
})

test('sendToWorkingSessionConfirmsThenForce', async () => {
  const env = claudeEnv((ss) => ss.forEach((s) => ((s.canInject = true), (s.status = 'working'))))
  const { actCalls } = renderScreen(
    <>
      <Canvas />
      <ConfirmDialog />
    </>,
    {
      slices: { claude: env },
      now: NOW,
      respond: (name) => (name === 'canvas.save' ? { ok: true, data: { path: '/d/c.png' } } : { ok: true }),
    },
  )
  fireEvent.click(sendButtons()[0]!)
  fireEvent.click(await screen.findByRole('button', { name: 'Send anyway' }))
  await waitFor(() => expect(actCalls.map((a) => a.name)).toEqual(['canvas.save', 'claude.injectImage']))
  expect(actCalls[1]!.params).toMatchObject({ force: true })
})

test('saveFailureDoesNotInject', async () => {
  const env = claudeEnv((ss) => ss.forEach((s) => ((s.canInject = true), (s.status = 'idle'))))
  const { actCalls } = renderScreen(<Canvas />, {
    slices: { claude: env },
    now: NOW,
    respond: (name) =>
      name === 'canvas.save' ? { ok: false, error: { code: 'internal', message: 'disk full' } } : { ok: true },
  })
  fireEvent.click(sendButtons()[0]!)
  await waitFor(() => expect(actCalls.map((a) => a.name)).toEqual(['canvas.save']))
  await new Promise((r) => setTimeout(r, 20))
  expect(actCalls.map((a) => a.name)).toEqual(['canvas.save'])
})

test('viewOnlyDisablesGrabAndSend', () => {
  const app = fx('appinfo')
  ;(app.data as { client: { kind: string; scope: string } }).client = { kind: 'lan', scope: 'view' }
  const env = claudeEnv((ss) => ss.forEach((s) => (s.canInject = true)))
  renderScreen(<Canvas />, { slices: { claude: env, appinfo: app }, now: NOW })
  const grab = screen.getByRole('button', { name: 'Grab Mac screen' })
  expect((grab as HTMLButtonElement).disabled).toBe(true)
  expect(grab.title).toBe('View-only device')
  expect((sendButtons()[0] as HTMLButtonElement).disabled).toBe(true)
  expect(sendButtons()[0]!.title).toBe('View-only device')
})

test('navigating away and back preserves the drawn canvas and its undo history', async () => {
  vi.spyOn(store, 'startStore').mockReturnValue(() => {})
  renderScreen(<App />, { slices: { claude: fx('claude') } })
  fireEvent.click(screen.getByRole('button', { name: 'Canvas' }))
  await screen.findByRole('button', { name: 'Grab Mac screen' })
  const drawing = canvasEl()
  fireEvent.pointerDown(drawing, { clientX: 5, clientY: 5 })
  fireEvent.pointerMove(drawing, { clientX: 10, clientY: 10 })
  fireEvent.pointerUp(drawing)

  fireEvent.click(screen.getByRole('button', { name: 'AI' }))
  await waitFor(() => expect(screen.queryByRole('button', { name: 'Grab Mac screen' })).toBeNull())
  fireEvent.click(screen.getByRole('button', { name: 'Canvas' }))
  await screen.findByRole('button', { name: 'Grab Mac screen' })
  expect(canvasEl()).toBe(drawing)
  expect(ctx.clearRect).not.toHaveBeenCalled()
  expect(repaintedBy('Undo')).toEqual([])
  expect(ctx.clearRect).toHaveBeenCalledWith(0, 0, W, H)
})

const touch = (type: 'Down' | 'Move' | 'Up' | 'Cancel', pointerId: number, pointerType: string, at: number) =>
  fireEvent[`pointer${type}`](canvasEl(), { pointerId, pointerType, clientX: at, clientY: at })

test('a tap leaves a dot, and Undo takes it away', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  touch('Down', 1, 'touch', 7)
  expect(ctx.stroke).not.toHaveBeenCalled()
  touch('Up', 1, 'touch', 7)
  expect(ctx.stroke).toHaveBeenCalledTimes(1)
  expect(ctx.moveTo).toHaveBeenCalledWith(7, 7)
  // A line of no length paints nothing.
  expect(ctx.lineTo.mock.calls[0]![0]).toBeGreaterThan(7)
  expect(ctx.lineTo.mock.calls[0]![0]).toBeLessThan(7.1)
  expect(repaintedBy('Undo')).toEqual([])
})

test('a Pencil tap that only changes pressure still leaves its dot', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  const at = { pointerId: 1, pointerType: 'pen', clientX: 7, clientY: 7 }
  fireEvent.pointerDown(canvasEl(), { ...at, pressure: 0.2 })
  fireEvent.pointerMove(canvasEl(), { ...at, pressure: 0.6 })
  fireEvent.pointerUp(canvasEl(), { ...at, pressure: 0 })
  // Every stretch painted has some length, or nothing would show.
  for (const [x] of ctx.lineTo.mock.calls) expect(x).toBeGreaterThan(7)
  expect(ctx.stroke).toHaveBeenCalled()
  expect(repaintedBy('Undo')).toEqual([])
})

test('a pen lift that never arrives does not stop the next stroke', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  touch('Down', 1, 'touch', 1)
  fireEvent.lostPointerCapture(canvasEl(), { pointerId: 1 })
  touch('Down', 2, 'touch', 20)
  touch('Move', 2, 'touch', 30)
  expect(ctx.lineTo.mock.calls).toEqual([[30, 30]])
})

test('a second contact draws nothing while one is drawing', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  touch('Down', 1, 'touch', 1)
  touch('Down', 2, 'touch', 50)
  touch('Move', 2, 'touch', 60)
  touch('Up', 2, 'touch', 60)
  expect(ctx.stroke).not.toHaveBeenCalled()
  touch('Move', 1, 'touch', 5)
  expect(ctx.moveTo.mock.calls).toEqual([[1, 1]])
  expect(ctx.lineTo.mock.calls).toEqual([[5, 5]])
})

test('the Pencil takes over from a palm, and what the palm drew is taken back', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  drag(100, 110)
  touch('Down', 1, 'touch', 1)
  touch('Move', 1, 'touch', 5)
  ctx.lineTo.mockClear()
  touch('Down', 2, 'pen', 30)
  // The sheet is repainted without the palm's mark.
  expect(ctx.lineTo.mock.calls).toEqual([[110, 110]])
  touch('Move', 1, 'touch', 9)
  touch('Move', 2, 'pen', 40)
  touch('Up', 2, 'pen', 40)
  expect(repaintedBy('Undo')).toEqual([[110, 110]])
})

test('a contact the iPad cancels leaves no dot and no extra Undo step', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  drag(100, 110)
  touch('Down', 1, 'touch', 7)
  touch('Cancel', 1, 'touch', 7)
  expect(ctx.stroke).toHaveBeenCalledTimes(1)
  expect(repaintedBy('Undo')).toEqual([])
})

const ink = (name: string) => screen.getByRole('button', { name: `${name} ink` })

function stroke() {
  const cv = canvasEl()
  fireEvent.pointerDown(cv, { pointerType: 'mouse', clientX: 1, clientY: 1 })
  fireEvent.pointerMove(cv, { pointerType: 'mouse', clientX: 5, clientY: 5 })
  fireEvent.pointerUp(cv, { pointerType: 'mouse', clientX: 5, clientY: 5 })
}

test('ink is black until a colour is picked, and the pick colours the next stroke', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  expect(ink('Black').getAttribute('aria-pressed')).toBe('true')
  stroke()
  expect(ctx.strokeStyle).toBe('#000000')
  fireEvent.click(ink('Red'))
  expect(ink('Red').getAttribute('aria-pressed')).toBe('true')
  expect(ink('Black').getAttribute('aria-pressed')).toBe('false')
  stroke()
  expect(ctx.strokeStyle).toBe('#ff3b30')
})

test('offers six inks', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  const names = screen.getAllByRole('button', { name: / ink$/ }).map((b) => b.getAttribute('aria-label'))
  expect(names).toEqual(['Black ink', 'White ink', 'Red ink', 'Orange ink', 'Green ink', 'Blue ink'])
})

test('the chosen colour is remembered on this device', () => {
  const first = renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  fireEvent.click(ink('Green'))
  first.unmount()
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  expect(ink('Green').getAttribute('aria-pressed')).toBe('true')
  stroke()
  expect(ctx.strokeStyle).toBe('#34c759')
})

test('a remembered colour that is not on offer falls back to black', () => {
  localStorage.setItem('ledge.canvas.ink', 'chartreuse')
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  expect(ink('Black').getAttribute('aria-pressed')).toBe('true')
})

test('each move paints only its own stretch, so pressing harder leaves earlier ink alone', () => {
  const widths: number[] = []
  ctx.stroke = vi.fn(() => widths.push(ctx.lineWidth))
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  const cv = canvasEl()
  fireEvent.pointerDown(cv, { pointerType: 'pen', pressure: 0.25, clientX: 10, clientY: 10 })
  fireEvent.pointerMove(cv, { pointerType: 'pen', pressure: 0.25, clientX: 20, clientY: 10 })
  fireEvent.pointerMove(cv, { pointerType: 'pen', pressure: 1, clientX: 30, clientY: 10 })
  fireEvent.pointerUp(cv, { pointerType: 'pen', pressure: 0, clientX: 30, clientY: 10 })
  expect(widths).toEqual([2, 5])
  expect(ctx.beginPath).toHaveBeenCalledTimes(2)
  expect(ctx.moveTo.mock.calls).toEqual([[10, 10], [20, 10]])
  expect(ctx.lineTo.mock.calls).toEqual([[20, 10], [30, 10]])
})

test('copy puts a picture with a solid background on the Mac clipboard and says so', async () => {
  const { actCalls } = renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  fireEvent.click(screen.getByRole('button', { name: 'Copy to Mac' }))
  await waitFor(() => expect(useToast.getState().message).toBe("Copied to your Mac's clipboard"))
  expect(actCalls.map((a) => [a.name, a.params])).toEqual([['clipboard.copyImage', { pngBase64: 'AAAA' }]])
  expect(out.fillStyle).toBe('#f2f2f7')
  expect(out.fillRect).toHaveBeenCalledWith(0, 0, W, H)
  expect(out.drawImage).toHaveBeenCalledWith(canvasEl(), 0, 0, W, H)
  // Background first, or it would paint over the drawing.
  expect(out.fillRect.mock.invocationCallOrder[0]).toBeLessThan(out.drawImage.mock.invocationCallOrder[0])
})

test('a copy the Mac refuses is not reported as copied', async () => {
  const { actCalls } = renderScreen(<Canvas />, {
    slices: { claude: fx('claude') },
    now: NOW,
    respond: () => ({ ok: false, error: { code: 'internal', message: 'no clipboard' } }),
  })
  fireEvent.click(screen.getByRole('button', { name: 'Copy to Mac' }))
  await waitFor(() => expect(actCalls.map((a) => a.name)).toEqual(['clipboard.copyImage']))
  await new Promise((r) => setTimeout(r, 20))
  expect(useToast.getState().message).not.toBe("Copied to your Mac's clipboard")
})

test('a view-only device cannot copy', () => {
  const app = fx('appinfo')
  ;(app.data as { client: { kind: string; scope: string } }).client = { kind: 'lan', scope: 'view' }
  renderScreen(<Canvas />, { slices: { claude: fx('claude'), appinfo: app }, now: NOW })
  const copy = screen.getByRole('button', { name: 'Copy to Mac' }) as HTMLButtonElement
  expect(copy.disabled).toBe(true)
  expect(copy.title).toBe('View-only device')
})
