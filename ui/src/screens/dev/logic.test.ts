import { describe, expect, it } from 'vitest'
import { netBarPct, pressureLabel, quitLabel } from './logic'

describe('dev logic', () => {
  it('pressureLabel maps the contract levels and never invents a value', () => {
    expect(pressureLabel('normal')).toBe('normal')
    expect(pressureLabel('warn')).toBe('medium')
    expect(pressureLabel('critical')).toBe('high')
    expect(pressureLabel(undefined)).toBe('—')
  })

  it('netBarPct scales against 100 MB/s and caps at 100', () => {
    expect(netBarPct(0)).toBe(0)
    expect(netBarPct(100 * 1024 * 1024)).toBe(100)
    expect(netBarPct(50 * 1024 * 1024)).toBe(50)
    expect(netBarPct(10 ** 12)).toBe(100)
  })

  it('quitLabel stays Quit for 3 s after the first press, then reads Force', () => {
    expect(quitLabel(null, 5000)).toBe('Quit')
    expect(quitLabel(1000, 3999)).toBe('Quit')
    expect(quitLabel(1000, 4000)).toBe('Force')
  })
})
