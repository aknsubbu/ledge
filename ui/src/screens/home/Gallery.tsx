import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'

type Props = { open: boolean; shelf: string[]; names: Record<string, string>; onPick: (key: string) => void }

// Widgets that are not on Home. Renders into App's `#gal` host (its CSS positions it); without a host
// (tests) it renders its own `#gal`.
export function Gallery({ open, shelf, names, onPick }: Props) {
  const [host] = useState(() => document.getElementById('gal'))
  useEffect(() => {
    if (!host) return
    host.style.display = open ? 'flex' : 'none'
    return () => {
      host.style.display = 'none'
    }
  }, [host, open])

  const body = shelf.length
    ? shelf.map((k) => (
        <button key={k} onClick={() => onPick(k)}>
          {names[k]}
        </button>
      ))
    : 'All widgets are on Home'
  if (host) return createPortal(body, host)
  return (
    <div id="gal" style={{ display: open ? 'flex' : 'none' }}>
      {body}
    </div>
  )
}
