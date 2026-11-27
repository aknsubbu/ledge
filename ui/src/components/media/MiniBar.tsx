import { useRef, type PointerEvent } from 'react'
import type { MediaSlice } from '../../contract'
import { act, useCanAct, useSlice } from '../../store/store'
import { StatusGate } from '../StatusGate'
import { classifyGesture } from './logic'
import { useMediaStore } from './mediaStore'
import { artUrl, controlDisabled, noPlayer, type Control } from './shared'

// Collapsed #mini bar: tap or swipe up opens the sheet; its transport buttons send media commands.
export function MiniBar() {
  const media = useSlice('media')
  const canAct = useCanAct()
  const set = useMediaStore((s) => s.set)
  const startY = useRef<number | null>(null)
  const viewOnly = canAct ? undefined : 'View-only device'

  const onDown = (e: PointerEvent<HTMLDivElement>) => {
    if ((e.target as HTMLElement).closest('button,input')) {
      startY.current = null
      return
    }
    startY.current = e.clientY
    e.currentTarget.setPointerCapture?.(e.pointerId)
  }
  const onUp = (e: PointerEvent<HTMLDivElement>) => {
    if (startY.current === null) return
    const dy = e.clientY - startY.current
    startY.current = null
    if (classifyGesture('mini', dy) === 'open') set(true)
  }

  const transport = (m: MediaSlice, key: Control, label: string, glyph: string, cmd: string) => (
    <button
      className="t"
      aria-label={label}
      title={viewOnly}
      disabled={controlDisabled(m, canAct, key)}
      onClick={() => void act('media.command', { cmd })}
    >
      {glyph}
    </button>
  )

  return (
    <div id="mini" onPointerDown={onDown} onPointerUp={onUp}>
      <span className="grip" />
      <StatusGate slice={media} label="Media">
        {(m) => (
          <>
            {m.artworkRev ? <img className="art" src={artUrl(m.artworkRev)} alt="" /> : <span className="art" />}
            <div>
              <b>{noPlayer(m) ? 'No supported player' : (m.title ?? '—')}</b>
              <div className="m">{m.artist ?? ''}</div>
            </div>
            <span style={{ flex: 1 }} />
            {transport(m, 'prev', 'Previous', '⏮', 'prev')}
            {transport(m, 'toggle', 'Play or pause', '⏯', 'toggle')}
            {transport(m, 'next', 'Next', '⏭', 'next')}
          </>
        )}
      </StatusGate>
    </div>
  )
}
