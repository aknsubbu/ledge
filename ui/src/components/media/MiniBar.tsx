import { useRef, type PointerEvent } from 'react'
import type { MediaSlice } from '../../contract'
import { act, useCanAct, useSlice } from '../../store/store'
import { StatusGate } from '../StatusGate'
import { MediaIcon, type MediaIconName } from './icons'
import { classifyGesture, interpolateElapsed } from './logic'
import { useMediaStore } from './mediaStore'
import { artUrl, controlDisabled, noPlayer, useNowSec, type Control } from './shared'
import './media.css'

// Collapsed #mini bar: tap or swipe up opens the sheet; its transport buttons send media commands.
export function MiniBar() {
  const media = useSlice('media')
  const canAct = useCanAct()
  const set = useMediaStore((s) => s.set)
  const startY = useRef<number | null>(null)
  // The progress line only needs to move once a second, and only while something plays.
  const nowSec = useNowSec(media.data?.state === 'playing', 1000)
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

  const transport = (m: MediaSlice, key: Control, label: string, icon: MediaIconName, cmd: string) => (
    <button
      className="t"
      aria-label={label}
      title={viewOnly}
      disabled={controlDisabled(m, canAct, key)}
      onClick={() => void act('media.command', { cmd })}
    >
      <MediaIcon name={icon} />
    </button>
  )

  return (
    <div id="mini" onPointerDown={onDown} onPointerUp={onUp}>
      <span className="grip" />
      <StatusGate slice={media} label="Media">
        {(m) => {
          const elapsed = media.updatedAt === undefined ? m.elapsed : interpolateElapsed(m, media.updatedAt, nowSec)
          const pct = elapsed !== undefined && m.duration ? Math.min(100, (elapsed / m.duration) * 100) : undefined
          return (
            <>
              {m.artworkRev ? <img className="art" src={artUrl(m.artworkRev)} alt="" /> : <span className="art" />}
              <div className="mini-t">
                <b className="ell">{noPlayer(m) ? 'No supported player' : (m.title ?? '—')}</b>
                <div className="m ell">{m.artist ?? ''}</div>
              </div>
              {pct !== undefined && (
                <span className="prog">
                  <i style={{ width: `${pct}%` }} />
                </span>
              )}
              {transport(m, 'prev', 'Previous', 'prev', 'prev')}
              {transport(m, 'toggle', 'Play or pause', m.state === 'playing' ? 'pause' : 'play', 'toggle')}
              {transport(m, 'next', 'Next', 'next', 'next')}
            </>
          )
        }}
      </StatusGate>
    </div>
  )
}
