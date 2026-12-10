import { StatusGate } from '../../components/StatusGate'
import { fmtPct } from '../../lib/format'
import { useSlice } from '../../store/store'
import { Gauge } from '../shared/Gauge'
import { sizeOf } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './battery.css'

export const defaultRect: Rect = [0, 3, 2, 1]
export const minSize: [number, number] = [1, 1]

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const power = useSlice('power')
  const size = sizeOf(rect)
  // The percent sits inside the ring on narrow sizes and beside it on wide ones.
  const inRing = size === 's' || size === 't' || size === 'l'
  return (
    <StatusGate slice={power} label="Battery" variant="widget">
      {(d) => {
        const src = d.source === 'ac' ? 'AC' : 'Battery'
        const m = d.minutesRemaining
        const until = d.charging ? 'to full' : 'left'
        const sub = m === undefined ? src : `${src} · ${Math.floor(m / 60)}:${String(m % 60).padStart(2, '0')} ${until}`
        const low = d.percent !== undefined && d.percent <= 20 && !d.charging
        const percent = <div className="bt-pct">{fmtPct(d.percent)}</div>
        return (
          <div className="wg wg-battery" data-size={size}>
            <Gauge pct={d.percent ?? null} color={low ? 'var(--red)' : 'var(--green)'}>
              {inRing ? percent : <span className="bt-glyph" aria-hidden="true">{d.charging ? '⚡' : '🔋'}</span>}
            </Gauge>
            <div className="bt-body">
              {!inRing && percent}
              <div className="m">{sub}</div>
            </div>
          </div>
        )
      }}
    </StatusGate>
  )
}
