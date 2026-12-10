import { useEffect, useState } from 'react'
import { sizeOf } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import { Dial } from './Dial'
import './clock.css'

export const defaultRect: Rect = [0, 0, 3, 2]
export const minSize: [number, number] = [2, 1]

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 1000)
    return () => clearInterval(id)
  }, [])
  const weekday = now.toLocaleDateString('en-GB', { weekday: 'long' })
  const date = now.toLocaleDateString('en-GB', { day: 'numeric', month: 'long' })
  return (
    <div className="wg wg-clock" data-size={sizeOf(rect)}>
      <Dial date={now} />
      <div className="ck-text">
        <div className="ck-time">{`${now.getHours()}:${String(now.getMinutes()).padStart(2, '0')}`}</div>
        <div className="ck-day">{weekday}</div>
        <div className="ck-date">{date}</div>
      </div>
    </div>
  )
}
