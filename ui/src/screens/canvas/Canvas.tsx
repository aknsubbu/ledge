import { useRef, useState, type CSSProperties, type PointerEvent as ReactPointerEvent } from 'react'
import type { Session } from '../../contract'
import { useNow } from '../../components/approval/useNow'
import { useConfirm } from '../../components/ConfirmDialog'
import { StatusGate } from '../../components/StatusGate'
import { isClaudeSession } from '../../lib/agents'
import { fmtDuration } from '../../lib/format'
import { act, toast, useCanAct, useSlice } from '../../store/store'
import { pressureToWidth } from './geometry'
import { notePencil, pencilUsed } from './pencil'
import { INKS, rememberedInk, rememberInk } from './inks'
import { pictureBase64 } from './picture'
import { BLANK, drawSegment, paint, pictureSize, type Scene, type Segment, type Stroke } from './scene'
import { SnapshotStack } from './SnapshotStack'

const VIEW_ONLY = 'View-only device'

function injectReason(s: Session): string | undefined {
  if (s.canInject) return undefined
  return s.terminal === 'vscode' ? 'VS Code sessions are monitor-only' : 'This terminal does not support injection'
}

export default function Canvas() {
  const canAct = useCanAct()
  const claude = useSlice('claude')
  const confirm = useConfirm()
  const now = useNow()
  const ref = useRef<HTMLCanvasElement>(null)
  // The one contact that is drawing: its stroke, where it was last and how wide it began. Null when none is.
  const last = useRef<{ id: number; type: string; x: number; y: number; width: number; stroke: Stroke } | null>(null)
  const scene = useRef<Scene>(BLANK)
  const [ink, setInk] = useState(rememberedInk)
  const [undo] = useState(() => new SnapshotStack<Scene>())

  const context = () => ref.current?.getContext('2d') ?? null

  // Swap the whole sheet. A stroke in progress ends here, or it would carry onto the new one.
  function show(next: Scene) {
    last.current = null
    scene.current = next
    const c = context()
    if (ref.current && c) paint(ref.current, c, next)
  }

  // Clear and grab. Undo gets back what they replaced.
  function replace(next: Scene) {
    undo.push(scene.current)
    show(next)
  }

  function toCanvas(e: ReactPointerEvent<HTMLCanvasElement>): { x: number; y: number; scale: number } {
    const cv = ref.current!
    const r = cv.getBoundingClientRect()
    // Fit scales the stage, so map CSS pixels to canvas pixels; fall back to 1 when unmeasured.
    const sx = r.width ? cv.width / r.width : 1
    const sy = r.height ? cv.height / r.height : 1
    return { x: (e.clientX - r.left) * sx, y: (e.clientY - r.top) * sy, scale: sx }
  }

  // A stroke joins the picture with its first mark, so a contact that draws nothing leaves no Undo step.
  function mark(c: CanvasRenderingContext2D, stroke: Stroke, segment: Segment) {
    if (!stroke.segments.length) {
      // A new scene, so Undo still has the one without this stroke.
      undo.push(scene.current)
      scene.current = { ...scene.current, strokes: [...scene.current.strokes, stroke] }
    }
    stroke.segments.push(segment)
    drawSegment(c, stroke.color, segment)
  }

  function down(e: ReactPointerEvent<HTMLCanvasElement>) {
    const cv = ref.current
    if (!context() || !cv) return
    if (e.pointerType === 'pen') notePencil()
    else if (e.pointerType === 'touch' && pencilUsed()) return
    const held = last.current
    if (held) {
      // One contact draws at a time. A palm often lands before the Pencil, so the Pencil takes over
      // and what the touch drew is taken back.
      if (e.pointerType !== 'pen' || held.type !== 'touch') return
      const before = held.stroke.segments.length ? undo.pop() : undefined
      if (before) show(before)
    }
    cv.setPointerCapture?.(e.pointerId)
    const p = toCanvas(e)
    last.current = {
      id: e.pointerId,
      type: e.pointerType,
      x: p.x,
      y: p.y,
      // Pen width is a size on screen, so it looks the same on a picture with more pixels than the screen shows.
      width: pressureToWidth(e) * p.scale,
      stroke: { color: ink, segments: [] },
    }
  }

  function move(e: ReactPointerEvent<HTMLCanvasElement>) {
    const from = last.current
    if (!from || from.id !== e.pointerId) return
    const c = context()
    if (!c) return
    const p = toCanvas(e)
    mark(c, from.stroke, { x0: from.x, y0: from.y, x1: p.x, y1: p.y, width: pressureToWidth(e) * p.scale })
    from.x = p.x
    from.y = p.y
  }

  function up(e: ReactPointerEvent<HTMLCanvasElement>) {
    const from = last.current
    if (!from || from.id !== e.pointerId) return
    last.current = null
    const c = context()
    // A tap never moves, so its dot is painted here.
    if (c && !from.stroke.segments.length)
      mark(c, from.stroke, { x0: from.x, y0: from.y, x1: from.x, y1: from.y, width: from.width })
  }

  function cancel(e: ReactPointerEvent<HTMLCanvasElement>) {
    if (last.current?.id === e.pointerId) last.current = null
  }

  function pickInk(color: string) {
    setInk(color)
    rememberInk(color)
  }

  async function copy() {
    const png = ref.current && pictureBase64(ref.current)
    if (!png) return toast("Couldn't prepare the picture")
    const res = await act('clipboard.copyImage', { pngBase64: png })
    if (res.ok) toast("Copied to your Mac's clipboard")
  }

  function clear() {
    replace(BLANK)
  }

  function doUndo() {
    const prev = undo.pop()
    if (prev) show(prev)
  }

  async function grab() {
    const res = await act('capture.screen', {})
    if (!res.ok) return
    const url = (res.data as { url: string }).url
    const img = await new Promise<HTMLImageElement | null>((resolve) => {
      const i = new Image()
      i.onload = () => resolve(i)
      i.onerror = () => resolve(null)
      i.src = url
    })
    if (!img) return toast("Couldn't load the screenshot")
    replace({ ...pictureSize(img.naturalWidth, img.naturalHeight), image: img, strokes: [] })
  }

  async function send(s: Session) {
    const busy = s.status === 'working' || s.status === 'needsYou'
    if (busy) {
      const ok = await confirm({
        title: `${s.project} is busy`,
        body:
          s.status === 'needsYou'
            ? 'This session is waiting for approval. Sending now may answer its prompt.'
            : 'This session is working. Sending now may disturb its current turn.',
        confirmLabel: 'Send anyway',
      })
      if (!ok) return
    }
    const png = ref.current && pictureBase64(ref.current)
    if (!png) return toast("Couldn't prepare the picture")
    const saved = await act('canvas.save', { pngBase64: png })
    if (!saved.ok) return
    const path = (saved.data as { path: string }).path
    await act('claude.injectImage', {
      sessionId: s.id,
      path,
      caption: 'Annotated screenshot',
      ...(busy ? { force: true } : {}),
    })
  }

  return (
    <section id="canvas" className="on" data-screen="canvas">
      <div className="w full">
        <div className="r">
          <div className="g">
            <button
              type="button"
              className="t"
              disabled={!canAct}
              title={canAct ? undefined : VIEW_ONLY}
              onClick={() => void grab()}
            >
              Grab Mac screen
            </button>
          </div>
          <button type="button" className="t" onClick={doUndo}>
            Undo
          </button>
          <button type="button" id="clr" onClick={clear}>
            Clear
          </button>
          <button
            type="button"
            className="t"
            disabled={!canAct}
            title={canAct ? undefined : VIEW_ONLY}
            onClick={() => void copy()}
          >
            Copy to Mac
          </button>
          <span style={{ flex: 1 }} />
          <StatusGate slice={claude}>
            {({ sessions }) => {
              const targets = sessions.filter(isClaudeSession)
              return (
                <div className="g">
                  {targets.map((s) => {
                    const reason = !canAct ? VIEW_ONLY : injectReason(s)
                    // Sessions in one project share a name, so say what each was last doing.
                    const shared = targets.some((o) => o.id !== s.id && o.project === s.project)
                    return (
                      <button
                        key={s.id}
                        type="button"
                        className="t"
                        disabled={reason !== undefined}
                        title={reason}
                        onClick={() => void send(s)}
                      >
                        Send to {s.project}
                        {shared && (
                          <span className="send-what">
                            {s.activity || `started ${fmtDuration(Math.max(0, now - s.startedAt))} ago`}
                          </span>
                        )}
                      </button>
                    )
                  })}
                </div>
              )
            }}
          </StatusGate>
        </div>
        <div className="inks" role="group" aria-label="Ink colour">
          {INKS.map((i) => (
            <button
              key={i.name}
              type="button"
              className="ink"
              aria-label={`${i.name} ink`}
              aria-pressed={ink === i.color}
              style={{ '--ink': i.color } as CSSProperties}
              onClick={() => pickInk(i.color)}
            />
          ))}
        </div>
        <div className="cv-box">
          <canvas
            id="cv"
            ref={ref}
            width={BLANK.w}
            height={BLANK.h}
            onPointerDown={down}
            onPointerMove={move}
            onPointerUp={up}
            onPointerCancel={cancel}
            onLostPointerCapture={cancel}
          />
        </div>
      </div>
    </section>
  )
}
