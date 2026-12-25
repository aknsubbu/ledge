import { useRef, useState, type CSSProperties, type PointerEvent as ReactPointerEvent } from 'react'
import type { Session } from '../../contract'
import { useConfirm } from '../../components/ConfirmDialog'
import { StatusGate } from '../../components/StatusGate'
import { isClaudeSession } from '../../lib/agents'
import { act, toast, useCanAct, useSlice } from '../../store/store'
import { fitImage, pressureToWidth } from './geometry'
import { INKS, rememberedInk, rememberInk } from './inks'
import { pictureBase64 } from './picture'
import { SnapshotStack } from './SnapshotStack'

const W = 1004
const H = 570
const VIEW_ONLY = 'View-only device'

function injectReason(s: Session): string | undefined {
  if (s.canInject) return undefined
  return s.terminal === 'vscode' ? 'VS Code sessions are monitor-only' : 'This terminal does not support injection'
}

export default function Canvas() {
  const canAct = useCanAct()
  const claude = useSlice('claude')
  const confirm = useConfirm()
  const ref = useRef<HTMLCanvasElement>(null)
  // The pen's last position while it is down, null otherwise.
  const last = useRef<{ x: number; y: number } | null>(null)
  const [ink, setInk] = useState(rememberedInk)
  const [undo] = useState(() => new SnapshotStack<ImageData>())

  const context = () => ref.current?.getContext('2d') ?? null

  // Undo history: capture the current pixels before any change (stroke, clear, grab).
  function snapshot(c: CanvasRenderingContext2D) {
    undo.push(c.getImageData(0, 0, W, H))
  }

  function toCanvas(e: ReactPointerEvent<HTMLCanvasElement>): { x: number; y: number } {
    const cv = ref.current!
    const r = cv.getBoundingClientRect()
    // Fit scales the stage, so map CSS pixels to canvas pixels; fall back to 1 when unmeasured.
    const sx = r.width ? cv.width / r.width : 1
    const sy = r.height ? cv.height / r.height : 1
    return { x: (e.clientX - r.left) * sx, y: (e.clientY - r.top) * sy }
  }

  function down(e: ReactPointerEvent<HTMLCanvasElement>) {
    const c = context()
    const cv = ref.current
    if (!c || !cv) return
    snapshot(c)
    cv.setPointerCapture?.(e.pointerId)
    last.current = toCanvas(e)
  }

  function move(e: ReactPointerEvent<HTMLCanvasElement>) {
    const from = last.current
    if (!from) return
    const c = context()
    if (!c) return
    const p = toCanvas(e)
    c.lineCap = 'round'
    c.lineWidth = pressureToWidth(e)
    c.strokeStyle = ink
    // One path per stretch: stroking the whole line again would repaint it at the newest width.
    c.beginPath()
    c.moveTo(from.x, from.y)
    c.lineTo(p.x, p.y)
    c.stroke()
    last.current = p
  }

  function up() {
    last.current = null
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
    const c = context()
    if (!c) return
    snapshot(c)
    c.clearRect(0, 0, W, H)
  }

  function doUndo() {
    const prev = undo.pop()
    const c = context()
    if (prev && c) c.putImageData(prev, 0, 0)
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
    const c = context()
    if (!c) return
    snapshot(c)
    c.clearRect(0, 0, W, H)
    const f = fitImage(img.naturalWidth, img.naturalHeight, W, H)
    c.drawImage(img, f.x, f.y, f.w, f.h)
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
            {({ sessions }) => (
              <div className="g">
                {sessions.filter(isClaudeSession).map((s) => {
                  const reason = !canAct ? VIEW_ONLY : injectReason(s)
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
                    </button>
                  )
                })}
              </div>
            )}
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
            width={W}
            height={H}
            onPointerDown={down}
            onPointerMove={move}
            onPointerUp={up}
            onPointerCancel={up}
          />
        </div>
      </div>
    </section>
  )
}
