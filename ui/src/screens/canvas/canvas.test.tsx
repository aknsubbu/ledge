import { fireEvent, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import type { Session } from '../../contract'
import { ConfirmDialog } from '../../components/ConfirmDialog'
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

function makeCtx() {
  let n = 0
  return {
    lineWidth: 1,
    strokeStyle: '',
    lineCap: '',
    lineJoin: '',
    beginPath: vi.fn(),
    moveTo: vi.fn(),
    lineTo: vi.fn(),
    stroke: vi.fn(),
    clearRect: vi.fn(),
    drawImage: vi.fn(),
    putImageData: vi.fn(),
    getImageData: vi.fn(() => ({ id: ++n, width: W, height: H, data: new Uint8ClampedArray(4) })),
  }
}

beforeEach(() => {
  ctx = makeCtx()
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(() => ctx as never)
  vi.spyOn(HTMLCanvasElement.prototype, 'toDataURL').mockImplementation(() => 'data:image/png;base64,AAAA')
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

test('clearEmptiesCanvasAndIsUndoable', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  fireEvent.click(screen.getByRole('button', { name: 'Clear' }))
  expect(ctx.clearRect).toHaveBeenCalledWith(0, 0, W, H)
  fireEvent.click(screen.getByRole('button', { name: 'Undo' }))
  expect(ctx.putImageData).toHaveBeenCalledTimes(1)
})

test('undoRestoresPreviousImageData', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude') }, now: NOW })
  const cv = canvasEl()
  // The snapshot taken before the stroke is the first getImageData call.
  fireEvent.pointerDown(cv, { pointerType: 'mouse', clientX: 1, clientY: 1 })
  fireEvent.pointerMove(cv, { pointerType: 'mouse', clientX: 5, clientY: 5 })
  fireEvent.pointerUp(cv, { pointerType: 'mouse', clientX: 5, clientY: 5 })
  fireEvent.click(screen.getByRole('button', { name: 'Undo' }))
  expect(ctx.putImageData).toHaveBeenCalledWith(expect.objectContaining({ id: 1 }), 0, 0)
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

test('grabCallsCaptureThenDrawsImage', async () => {
  class FakeImage {
    onload: (() => void) | null = null
    naturalWidth = 2000
    naturalHeight = 1000
    set src(_v: string) {
      queueMicrotask(() => this.onload?.())
    }
  }
  vi.stubGlobal('Image', FakeImage)
  const { actCalls } = renderScreen(<Canvas />, {
    slices: { claude: fx('claude') },
    now: NOW,
    respond: (name) =>
      name === 'capture.screen'
        ? { ok: true, data: { path: '/c/x.png', url: '/api/assets/capture/x.png' } }
        : { ok: true },
  })
  fireEvent.click(screen.getByRole('button', { name: 'Grab Mac screen' }))
  await waitFor(() => expect(ctx.drawImage).toHaveBeenCalledWith(expect.anything(), 0, 34, 1004, 502))
  expect(actCalls.map((a) => a.name)).toContain('capture.screen')
  expect(ctx.clearRect).toHaveBeenCalledWith(0, 0, W, H)
  expect(ctx.getImageData).toHaveBeenCalled()
})

test('canvas only offers Claude sessions as image destinations', () => {
  renderScreen(<Canvas />, { slices: { claude: fx('claude', 'codex') }, now: NOW })
  expect(sendButtons().map((b) => b.textContent)).toEqual(['Send to docs'])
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
  const beforeStroke = ctx.getImageData.mock.results[0]!.value

  fireEvent.click(screen.getByRole('button', { name: 'AI' }))
  await waitFor(() => expect(screen.queryByRole('button', { name: 'Grab Mac screen' })).toBeNull())
  fireEvent.click(screen.getByRole('button', { name: 'Canvas' }))
  await screen.findByRole('button', { name: 'Grab Mac screen' })
  expect(canvasEl()).toBe(drawing)
  expect(ctx.clearRect).not.toHaveBeenCalled()
  fireEvent.click(screen.getByRole('button', { name: 'Undo' }))
  expect(ctx.putImageData).toHaveBeenCalledWith(beforeStroke, 0, 0)
})
