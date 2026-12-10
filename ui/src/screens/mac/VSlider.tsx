import { useEffect, useMemo, useRef, useState, type CSSProperties, type PointerEvent } from 'react'
import { throttle } from '../../lib/throttle'
import { valueFromPointer } from './logic'

type Props = {
  label: string
  value: number | undefined // 0..1 from the slice; undefined shows "—" and disables the slider
  onCommit: (v: number) => Promise<boolean>
  disabled?: boolean
  title?: string
}

// Wireframe .vs slider. While dragging the local value is authoritative; onCommit is throttled to 20/s
// and its trailing call carries the final value. A failed commit returns the slider to the slice value.
export function VSlider({ label, value, onCommit, disabled, title }: Props) {
  // `base` remembers which slice value the local override was made against; a new slice value wins.
  const [local, setLocal] = useState<{ base: number | undefined; v: number } | undefined>(undefined)
  const dragging = useRef(false)
  const commitRef = useRef(onCommit)
  commitRef.current = onCommit

  const send = useMemo(
    () =>
      throttle((v: number) => {
        void commitRef.current(v).then((ok) => {
          if (!ok) setLocal(undefined)
        })
      }, 50),
    [],
  )
  useEffect(() => () => send.cancel(), [send])
  // A slice change made outside a drag (another client, keyboard, the system) ends any local override.
  useEffect(() => {
    if (!dragging.current) setLocal(undefined)
  }, [value])

  const off = disabled === true || value === undefined
  const shown = local && local.base === value ? local.v : value
  const pct = shown === undefined ? undefined : Math.round(shown * 100)

  const set = (el: HTMLElement, clientY: number) => {
    const v = valueFromPointer(clientY, el.getBoundingClientRect())
    setLocal({ base: value, v })
    send(v)
  }
  const onDown = (e: PointerEvent<HTMLDivElement>) => {
    if (off) return
    dragging.current = true
    e.currentTarget.setPointerCapture?.(e.pointerId)
    set(e.currentTarget, e.clientY)
  }
  const onMove = (e: PointerEvent<HTMLDivElement>) => {
    if (dragging.current) set(e.currentTarget, e.clientY)
  }
  const onUp = () => {
    if (!dragging.current) return
    dragging.current = false
    send.flush()
  }

  return (
    <div
      className="vs"
      role="slider"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={pct}
      aria-disabled={off}
      title={title}
      style={{ '--v': `${pct ?? 0}%` } as CSSProperties}
      onPointerDown={onDown}
      onPointerMove={onMove}
      onPointerUp={onUp}
      onPointerCancel={onUp}
    >
      <b>{pct === undefined ? '—' : `${pct}%`}</b>
      <div className="vs-foot">
        <span>{label}</span>
        <svg viewBox="0 0 24 24" aria-hidden="true">
          {label === 'Volume' ? (
            <path d="M4 9h4l5-4v14l-5-4H4zM16.5 9a4 4 0 010 6M19 6.5a8 8 0 010 11" />
          ) : (
            <path d="M12 8a4 4 0 100 8 4 4 0 000-8zM12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2" />
          )}
        </svg>
      </div>
    </div>
  )
}
