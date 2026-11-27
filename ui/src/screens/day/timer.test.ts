import { describe, expect, it } from 'vitest'
import type { TimerSlice } from '../../contract'
import { fmtTimer, remainingFrom } from './timer'

const NOW = 1795694400 // fixture updatedAt, unix seconds

describe('remainingFrom (server-side timer slice)', () => {
  it('idle shows the full duration', () => {
    expect(remainingFrom({ durationSec: 1500, state: 'idle' }, NOW)).toBe(1500)
  })

  it('running counts down to endsAt', () => {
    const t: TimerSlice = { durationSec: 1500, state: 'running', endsAt: NOW + 900 }
    expect(remainingFrom(t, NOW)).toBe(900)
  })

  it('running rounds up and never goes negative', () => {
    const t: TimerSlice = { durationSec: 1500, state: 'running', endsAt: NOW + 900 }
    expect(remainingFrom(t, NOW + 899.5)).toBe(1)
    expect(remainingFrom(t, NOW + 900)).toBe(0)
    expect(remainingFrom(t, NOW + 5000)).toBe(0)
  })

  it('paused shows pausedRemainingSec', () => {
    expect(remainingFrom({ durationSec: 1500, state: 'paused', pausedRemainingSec: 610 }, NOW)).toBe(610)
  })

  it('done is zero', () => {
    expect(remainingFrom({ durationSec: 1500, state: 'done', endsAt: NOW - 30 }, NOW)).toBe(0)
  })

  it('missing fields or data render as null (never zero)', () => {
    expect(remainingFrom(undefined, NOW)).toBeNull()
    expect(remainingFrom({ durationSec: 1500, state: 'running' }, NOW)).toBeNull()
    expect(remainingFrom({ durationSec: 1500, state: 'paused' }, NOW)).toBeNull()
  })
})

describe('fmtTimer', () => {
  it('pads minutes and seconds', () => {
    expect(fmtTimer(1500)).toBe('25:00')
    expect(fmtTimer(610)).toBe('10:10')
    expect(fmtTimer(3599)).toBe('59:59')
    expect(fmtTimer(0)).toBe('00:00')
  })

  it('renders a dash for missing values', () => {
    expect(fmtTimer(null)).toBe('—')
    expect(fmtTimer(undefined)).toBe('—')
  })
})
