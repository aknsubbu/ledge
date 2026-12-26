import { useEffect, useSyncExternalStore } from 'react'
import { useSlice } from '../../store/store'
import { nightOn, subscribeNight, sunIsDown } from './night'

export function NightRuntime() {
  const { sunrise, sunset } = useSlice('weather').data ?? {}
  const wanted = useSyncExternalStore(subscribeNight, nightOn)

  useEffect(() => {
    if (!wanted || sunrise === undefined || sunset === undefined) return
    const root = document.documentElement.classList
    const apply = () => root.toggle('night', sunIsDown(Date.now() / 1000, sunrise, sunset))
    apply()
    const timer = setInterval(apply, 30_000)
    return () => {
      clearInterval(timer)
      root.remove('night')
    }
  }, [wanted, sunrise, sunset])

  return null
}
