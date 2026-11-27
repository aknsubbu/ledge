import { useRef, type PointerEvent } from 'react'
import { act, useCanAct, useSlice } from '../../store/store'
import { classifyGesture } from './logic'
import { useMediaStore } from './mediaStore'
import { artUrl, controlDisabled, noPlayer } from './shared'

// Collapsed #mini bar: tap or swipe up opens the sheet; its transport buttons send media commands.
export function MiniBar() {
  const media = useSlice('media')
  const canAct = useCanAct()
  const set = useMediaStore((s) => s.set)
  const startY = useRef<number | null>(null)

  if (media.status !== 'ok' || !media.data) return null
  const m = media.data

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

  return (
    <div id="mini" onPointerDown={onDown} onPointerUp={onUp}>
      <span className="grip" />
      {m.artworkRev ? <img className="art" src={artUrl(m.artworkRev)} alt="" /> : <span className="art" />}
      <div>
        <b>{noPlayer(m) ? 'No supported player' : (m.title ?? '—')}</b>
        <div className="m">{m.artist ?? ''}</div>
      </div>
      <span style={{ flex: 1 }} />
      <button aria-label="Previous" disabled={controlDisabled(m, canAct, 'prev')} onClick={() => void act('media.command', { cmd: 'prev' })}>
        ⏮
      </button>
      <button aria-label="Play or pause" disabled={controlDisabled(m, canAct, 'toggle')} onClick={() => void act('media.command', { cmd: 'toggle' })}>
        ⏯
      </button>
      <button aria-label="Next" disabled={controlDisabled(m, canAct, 'next')} onClick={() => void act('media.command', { cmd: 'next' })}>
        ⏭
      </button>
    </div>
  )
}
