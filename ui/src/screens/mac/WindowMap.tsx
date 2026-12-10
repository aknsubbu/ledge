import { useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { act, useCanAct, useSlice } from '../../store/store'
import type { SliceData } from '../../store/types'
import { rectToStyle, SNAPS } from './logic'

// Window map: tap a window, then a snap position. Selection defaults to the frontmost window.
export function WindowMap() {
  const slice = useSlice('windows')
  return (
    <div className="w win">
      <div className="l">Windows · tap one, then a position</div>
      <StatusGate slice={slice} kind="accessibility">
        {(d) => <Body data={d} />}
      </StatusGate>
    </div>
  )
}

function Body({ data }: { data: SliceData<'windows'> }) {
  const canAct = useCanAct()
  const [picked, setPicked] = useState<number | undefined>(undefined)
  const frontmost = data.windows.find((w) => w.frontmost)?.id
  const wanted = picked ?? frontmost
  const selected = data.windows.some((w) => w.id === wanted) ? wanted : undefined

  return (
    <>
      <div className="screen">
        {data.windows.map((w) => (
          <button
            key={w.id}
            type="button"
            className={w.id === selected ? 'wn on' : 'wn'}
            style={rectToStyle(w, data.screen)}
            aria-label={w.app}
            onClick={() => setPicked(w.id)}
          >
            <span className="tb" aria-hidden="true">
              <i />
              <i />
              <i />
            </span>
            <span className="wn-name">{w.app}</span>
          </button>
        ))}
      </div>
      <div className="g snaps">
        {SNAPS.map((s) => (
          <button
            key={s.label}
            type="button"
            className="snap"
            disabled={selected === undefined || !canAct}
            title={canAct ? undefined : 'View-only device'}
            onClick={() => {
              if (selected !== undefined) void act('windows.snap', { id: selected, rect: s.rect })
            }}
          >
            <i className="ms" aria-hidden="true">
              <i style={rectToStyle(s.rect, { w: 1, h: 1 })} />
            </i>
            {s.label}
          </button>
        ))}
      </div>
    </>
  )
}
