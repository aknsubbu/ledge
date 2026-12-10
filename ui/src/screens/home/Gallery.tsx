import { useEffect, useState, type CSSProperties } from 'react'
import { createPortal } from 'react-dom'
import type { WidgetModule } from '../../widgets/types'

type Props = {
  open: boolean
  shelf: string[]
  names: Record<string, string>
  mods: Record<string, WidgetModule>
  onPick: (key: string) => void
}

// Nominal grid cell, and the box a preview is scaled into.
const CELL = { w: 160, h: 165, gap: 14 }
const BOX = { w: 132, h: 74 }

// The widget itself, drawn at its default size and scaled down. Inert: it is a picture, not a control.
function Preview({ mod }: { mod: WidgetModule }) {
  const [, , cols, rows] = mod.defaultRect
  const width = cols * CELL.w + (cols - 1) * CELL.gap
  const height = rows * CELL.h + (rows - 1) * CELL.gap
  const style: CSSProperties = { width, height, transform: `scale(${Math.min(BOX.w / width, BOX.h / height)}) translate(-50%, -50%)` }
  return (
    <div className="gprev" aria-hidden="true" inert>
      <div className="face gface" style={style}>
        <mod.Component rect={mod.defaultRect} editing={false} />
      </div>
    </div>
  )
}

// Widgets that are not on Home. Renders into App's `#gal` host (its CSS positions it); without a host
// (tests) it renders its own `#gal`.
export function Gallery({ open, shelf, names, mods, onPick }: Props) {
  const [host] = useState(() => document.getElementById('gal'))
  useEffect(() => {
    if (!host) return
    host.style.display = open ? 'flex' : 'none'
    return () => {
      host.style.display = 'none'
    }
  }, [host, open])

  const body = shelf.length
    ? shelf.map((k) => {
        const mod = mods[k]
        return (
          <div className="gcard" key={k}>
            {open && mod && <Preview mod={mod} />}
            <span className="gname" aria-hidden="true">
              {names[k]}
            </span>
            <button type="button" aria-label={names[k]} onClick={() => onPick(k)}>
              Add
            </button>
          </div>
        )
      })
    : 'All widgets are on Home'
  if (host) return createPortal(body, host)
  return (
    <div id="gal" style={{ display: open ? 'flex' : 'none' }}>
      {body}
    </div>
  )
}
