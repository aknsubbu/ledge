// Night mode: if switched on, the screen turns dim red while the sun is down in the weather's city.

const preferenceKey = 'ledge.night'
const DAY = 86_400

let memoryPreference = false
const listeners = new Set<() => void>()

/** Counted around the clock, so sun times from an earlier day still give the right answer. */
export function sunIsDown(now: number, sunrise: number, sunset: number): boolean {
  const since = (from: number, to: number) => (((to - from) % DAY) + DAY) % DAY
  return since(sunset, now) < since(sunset, sunrise)
}

export function nightOn(): boolean {
  try {
    return localStorage.getItem(preferenceKey) === 'on'
  } catch {
    return memoryPreference
  }
}

export function setNightOn(on: boolean): void {
  memoryPreference = on
  try {
    localStorage.setItem(preferenceKey, on ? 'on' : 'off')
  } catch {
    // Keep the switch usable in private browsing.
  }
  listeners.forEach((listener) => listener())
}

export function subscribeNight(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}
