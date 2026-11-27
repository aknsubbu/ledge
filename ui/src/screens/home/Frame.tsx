import type { PointerEvent as ReactPointerEvent } from 'react'
import type { Rect } from '../../lib/grid/engine'
import type { WidgetModule } from '../../widgets/types'

export const gridArea = ([x, y, w, h]: Rect) => `${y + 1} / ${x + 1} / span ${h} / span ${w}`

type Props = {
  k: string
  name: string
  rect: Rect
  mod?: WidgetModule
  editing: boolean
  dragging: boolean
  offset: { dx: number; dy: number } | null
  onPointerDown: (key: string, e: PointerEvent, mode: 'move' | 'resize') => void
  onRemove: (key: string) => void
}

// The wireframe `.w.h` frame: grid cell + remove and resize handles. The widget draws only its content.
export function Frame({ k, name, rect, mod, editing, dragging, offset, onPointerDown, onRemove }: Props) {
  const down = (e: ReactPointerEvent<HTMLDivElement>) => {
    const t = e.target as Element
    if (t.closest('button,input,textarea,[contenteditable]')) return
    e.stopPropagation() // the background long-press must not also start
    if (editing) e.preventDefault()
    onPointerDown(k, e.nativeEvent, t.closest('.rz') ? 'resize' : 'move')
  }
  return (
    <div
      className={dragging ? 'w h drag' : 'w h'}
      data-k={k}
      data-n={name}
      style={{ gridArea: gridArea(rect), transform: dragging && offset ? `translate(${offset.dx}px,${offset.dy}px)` : undefined }}
      onPointerDown={down}
      onContextMenu={(e) => {
        if (!editing) e.preventDefault() // iPad long-press callout
      }}
    >
      {mod ? <mod.Component rect={rect} editing={editing} /> : null}
      <button className="rm" aria-label={`Remove ${name}`} onClick={() => onRemove(k)}>
        −
      </button>
      <span className="rz" aria-label="Resize" />
    </div>
  )
}
