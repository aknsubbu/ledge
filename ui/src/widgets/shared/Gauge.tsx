import type { ReactNode } from 'react'
import './shared.css'

type Props = { pct: number | null; color: string; stroke?: number; className?: string; children?: ReactNode }

// Activity-style ring. A missing value draws the empty track only, never a zero arc.
export function Gauge({ pct, color, stroke = 11, className, children }: Props) {
  const v = pct === null || !Number.isFinite(pct) ? null : Math.min(100, Math.max(0, pct))
  const r = 50 - stroke / 2
  const len = 2 * Math.PI * r
  return (
    <div className={className ? `gauge ${className}` : 'gauge'} data-pct={v ?? ''}>
      <svg viewBox="0 0 100 100" aria-hidden="true">
        <circle className="gauge-track" cx="50" cy="50" r={r} strokeWidth={stroke} />
        {v !== null && v > 0 && (
          <circle cx="50" cy="50" r={r} strokeWidth={stroke} stroke={color} strokeDasharray={`${(v / 100) * len} ${len}`} />
        )}
      </svg>
      <div className="gauge-c">{children}</div>
    </div>
  )
}
