import { StatusGate } from '../../components/StatusGate'
import { fmtPct } from '../../lib/format'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 3, 2, 1]
export const minSize: [number, number] = [1, 1]

export function Component() {
  const power = useSlice('power')
  return (
    <StatusGate slice={power} label="Battery">
      {(d) => {
        const src = d.source === 'ac' ? 'AC' : 'Battery'
        const m = d.minutesRemaining
        const sub = m === undefined ? src : `${src} · ${Math.floor(m / 60)}:${String(m % 60).padStart(2, '0')} left`
        return (
          <>
            <div className="l">Battery</div>
            <div className="mid">{fmtPct(d.percent)}</div>
            <div className="m">{sub}</div>
          </>
        )
      }}
    </StatusGate>
  )
}
