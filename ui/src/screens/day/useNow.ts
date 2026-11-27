import { useEffect, useState } from 'react'

// Unix seconds (fractional), refreshed every `ms` so countdowns tick.
export function useNow(ms = 1000): number {
  const [now, setNow] = useState(() => Date.now() / 1000)
  useEffect(() => {
    const id = setInterval(() => setNow(Date.now() / 1000), ms)
    return () => clearInterval(id)
  }, [ms])
  return now
}
