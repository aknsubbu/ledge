import { describe, expect, it } from 'vitest'
import { SNAPS, appLabel, rectToStyle, valueFromPointer } from './logic'

describe('mac logic', () => {
  it('valueFromPointer maps bottom-up, rounds to 0.01 and clamps', () => {
    const r = { top: 100, height: 200 }
    expect(valueFromPointer(300, r)).toBe(0)
    expect(valueFromPointer(100, r)).toBe(1)
    expect(valueFromPointer(200, r)).toBe(0.5)
    expect(valueFromPointer(50, r)).toBe(1)
  })

  it('rectToStyle uses percentages of the screen', () => {
    expect(rectToStyle({ x: 100, y: 50, w: 500, h: 400 }, { w: 1000, h: 800 })).toEqual({
      left: '10%',
      top: '6.25%',
      width: '50%',
      height: '50%',
    })
  })

  it('SNAPS matches the wireframe data-r presets', () => {
    expect(SNAPS.find((s) => s.label === 'Left')?.rect).toEqual({ x: 0, y: 0, w: 0.5, h: 1 })
    expect(SNAPS.find((s) => s.label === 'Full')?.rect).toEqual({ x: 0, y: 0, w: 1, h: 1 })
    expect(SNAPS).toHaveLength(5)
  })

  it('appLabel takes the last dotted segment', () => {
    expect(appLabel('com.apple.Terminal')).toBe('Terminal')
    expect(appLabel('com.apple.dt.Xcode')).toBe('Xcode')
  })
})
