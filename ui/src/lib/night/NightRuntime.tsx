import { useEffect, useRef, useSyncExternalStore } from 'react'
import { useSettingsReadOnly } from '../../screens/settings/sections/shared'
import { useSlice } from '../../store/store'
import { nightOn, subscribeNight, sunIsDown } from './night'

export function NightRuntime() {
  const { sunrise, sunset } = useSlice('weather').data ?? {}
  const wanted = useSyncExternalStore(subscribeNight, nightOn)
  // Only a paired device has the switch, so only a paired device is tinted.
  const paired = useSettingsReadOnly()
  // The last times seen: the screen must not turn bright while the Mac restarts and the weather is empty.
  const last = useRef<[number, number]>(undefined)

  useEffect(() => {
    if (paired && sunrise !== undefined && sunset !== undefined) last.current = [sunrise, sunset]
    if (!wanted || !last.current) return
    const [rise, set] = last.current
    const root = document.documentElement.classList
    const apply = () => root.toggle('night', sunIsDown(Date.now() / 1000, rise, set))
    apply()
    const timer = setInterval(apply, 30_000)
    return () => {
      clearInterval(timer)
      root.remove('night')
    }
  }, [paired, wanted, sunrise, sunset])

  return null
}
