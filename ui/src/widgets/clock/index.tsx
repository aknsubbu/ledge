import { useEffect, useState } from 'react'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 0, 3, 2]
export const minSize: [number, number] = [2, 1]

export function Component() {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 1000)
    return () => clearInterval(id)
  }, [])
  const date = now.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' })
  return (
    <>
      <div className="mid">{`${now.getHours()}:${String(now.getMinutes()).padStart(2, '0')}`}</div>
      <div className="m">{date}</div>
    </>
  )
}
