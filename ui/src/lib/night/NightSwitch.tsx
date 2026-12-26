import { useSyncExternalStore } from 'react'
import { useSlice } from '../../store/store'
import { nightOn, setNightOn, subscribeNight } from './night'

/** Remembered per device: the Mac and each iPad choose for themselves. */
export function NightSwitch() {
  const on = useSyncExternalStore(subscribeNight, nightOn)
  const weather = useSlice('weather').data
  const known = weather?.sunrise !== undefined && weather.sunset !== undefined

  return (
    <>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" disabled={!known} checked={known && on}
          onChange={(e) => setNightOn(e.target.checked)} />
        Night mode
      </label>
      <p className="m">{known ? 'Dim red from sunset to sunrise.' : 'Needs a weather city, set on the Mac.'}</p>
    </>
  )
}
