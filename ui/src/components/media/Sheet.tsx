import { useEffect, useMemo, useRef, useState, type PointerEvent } from 'react'
import { throttle } from '../../lib/throttle'
import { act, useCanAct, useSlice } from '../../store/store'
import { useUi } from '../../store/ui'
import { StatusGate } from '../StatusGate'
import { MediaIcon, type MediaIconName } from './icons'
import { classifyGesture, interpolateElapsed } from './logic'
import { useMediaStore } from './mediaStore'
import { artUrl, controlDisabled, fmtTime, noPlayer, useNowSec, type Control } from './shared'
import { useArtworkTint } from './tint'
import './media.css'

// Expanded #media sheet over #scrim: transport, progress, volume and audio outputs.
export function Sheet() {
  const up = useMediaStore((s) => s.up)
  const set = useMediaStore((s) => s.set)
  const media = useSlice('media')
  const audio = useSlice('audio')
  const canAct = useCanAct()
  const nowSec = useNowSec(up)
  const rev = media.data?.artworkRev
  const tint = useArtworkTint(rev ? artUrl(rev) : undefined)
  const startY = useRef<number | null>(null)
  const [localVol, setLocalVol] = useState<number | null>(null)
  const sendVolume = useMemo(
    () => throttle((value: number) => void act('audio.setVolume', { value }), 50),
    [],
  )

  useEffect(() => () => sendVolume.cancel(), [sendVolume])
  // The server's echo replaces the local drag value.
  useEffect(() => setLocalVol(null), [audio.data?.outputVolume])
  // Closes when the screen changes.
  useEffect(() => useUi.subscribe((s, p) => { if (s.screen !== p.screen) set(false) }), [set])
  useEffect(() => {
    if (!up) return
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') set(false)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [up, set])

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
    if (classifyGesture('sheet', dy) === 'close') set(false)
  }

  const vol = audio.data?.outputVolume
  const outputs = audio.status === 'ok' ? (audio.data?.outputs ?? []) : undefined
  const viewOnly = canAct ? undefined : 'View-only device'

  return (
    <>
      <div id="scrim" className={up ? 'up' : undefined} onClick={() => set(false)} />
      <div
        id="media"
        className={up ? 'up' : undefined}
        style={tint ? { background: `linear-gradient(160deg, ${tint[0]}, ${tint[1]})` } : undefined}
        onPointerDown={onDown}
        onPointerUp={onUp}
      >
        <span className="grip" />
        <StatusGate slice={media} label="Media">
          {(m) => {
            const elapsed = media.updatedAt === undefined ? m.elapsed : interpolateElapsed(m, media.updatedAt, nowSec)
            const pct = elapsed !== undefined && m.duration ? Math.min(100, (elapsed / m.duration) * 100) : undefined
            const btn = (key: Control, label: string, icon: MediaIconName, cmd: string, kind: string, pressed?: boolean) => (
              <button
                className={kind}
                aria-label={label}
                aria-pressed={pressed}
                title={viewOnly}
                disabled={controlDisabled(m, canAct, key)}
                onClick={() => void act('media.command', { cmd })}
              >
                <MediaIcon name={icon} />
              </button>
            )
            return (
              <>
                {m.artworkRev ? <img className="art" src={artUrl(m.artworkRev)} alt="" /> : <span className="art" />}
                <div className="col">
                  <div className="r">
                    <div>
                      <div className="mid">{noPlayer(m) ? 'No supported player' : (m.title ?? '—')}</div>
                      <div className="m">{m.artist ?? ''}</div>
                    </div>
                    <button id="close" aria-label="Close" onClick={() => set(false)}>
                      <MediaIcon name="chevron" />
                    </button>
                  </div>
                  <div>
                    <div className="bar">{pct !== undefined && <i style={{ width: `${pct}%`, background: '#fff' }} />}</div>
                    <div className="r m">
                      <span>{fmtTime(elapsed)}</span>
                      <span>{fmtTime(m.duration)}</span>
                    </div>
                  </div>
                  <div className="g trans">
                    {btn('shuffle', 'Shuffle', 'shuffle', 'shuffle', 'side', m.shuffle)}
                    {btn('prev', 'Previous', 'prev', 'prev', 'step')}
                    {btn('toggle', 'Play or pause', m.state === 'playing' ? 'pause' : 'play', 'toggle', 'main')}
                    {btn('next', 'Next', 'next', 'next', 'step')}
                    {btn('repeat', 'Repeat', 'repeat', 'repeat', 'side')}
                  </div>
                  <div className="r">
                    <span>Volume</span>
                    <input
                      type="range"
                      aria-label="Volume"
                      min={0}
                      max={100}
                      title={viewOnly}
                      disabled={!canAct || vol === undefined}
                      value={localVol ?? Math.round((vol ?? 0) * 100)}
                      onChange={(e) => {
                        const v = Number(e.target.value)
                        setLocalVol(v)
                        sendVolume(v / 100)
                      }}
                    />
                  </div>
                  <div className="g">
                    {outputs === undefined || outputs.length === 0 ? (
                      <span className="m">—</span>
                    ) : (
                      outputs.map((o) => (
                        <button
                          key={o.id}
                          className={o.active ? 'out on' : 'out'}
                          title={viewOnly}
                          disabled={!canAct}
                          onClick={() => void act('audio.setOutput', { id: o.id })}
                        >
                          {o.name}
                        </button>
                      ))
                    )}
                  </div>
                </div>
              </>
            )
          }}
        </StatusGate>
      </div>
    </>
  )
}
