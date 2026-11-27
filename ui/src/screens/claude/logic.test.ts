import { describe, expect, test } from 'vitest'
import { fx } from '../../test/harness'
import type { Session, UsageSlice } from '../../contract'
import { BUTTONS, CHIP, limitView, selectSession } from './logic'

const usage = () => fx('usage').data as UsageSlice
const sessions = () => (fx('claude').data as { sessions: Session[] }).sessions

describe('limitView', () => {
  test('ringAndResetsInFromFixture', () => {
    const u = usage()
    const v = limitView(u, u.fiveHour!.resetsAt - 8040)
    expect(v.pct).toBe(37.5)
    expect(v.resetsIn).toBe('2h 14m')
    expect(v.at).toBe('13:30') // fixture resetsAt in UTC (the plan's 15:15 was the wireframe's made-up number)
    expect(v.weeklyPct).toBe(12.5)
    expect(v.hint).toBeNull()
  })
  test('missingFiveHourShowsDashAndHint', () => {
    const v = limitView({ source: 'none' }, 1000)
    expect(v.pct).toBeNull()
    expect(v.resetsIn).toBeNull()
    expect(v.at).toBeNull()
    expect(v.hint).toBe('Not reported by Claude Code on this plan/version')
    expect(limitView(undefined, 1000).hint).toBe('Not reported by Claude Code on this plan/version')
  })
  test('expiredWindowShowsDashNeverZero', () => {
    const u = usage()
    const v = limitView(u, u.fiveHour!.resetsAt + 1)
    expect(v.pct).toBeNull()
    expect(v.resetsIn).toBeNull()
    expect(v.hint).toBeNull()
  })
  test('asOfOlderThan2MinShowsAsOf', () => {
    const u = usage()
    expect(limitView(u, u.asOf! + 120).asOf).toBeNull()
    expect(limitView(u, u.asOf! + 121).asOf).toMatch(/^as of \d\d:\d\d$/)
  })
})

describe('selectSession', () => {
  test('explicitBeatsNeedsYouBeatsRecent', () => {
    const s = sessions()
    expect(selectSession(s, s[2]!.id)?.id).toBe(s[2]!.id)
    expect(selectSession(s)?.status).toBe('needsYou')
    expect(selectSession(s.filter((x) => x.status !== 'needsYou'))?.id).toBe(s[1]!.id) // greatest lastEventAt
    expect(selectSession(s, 'nope')?.status).toBe('needsYou')
    expect(selectSession([])).toBeUndefined()
  })
})

test('chip and button tables', () => {
  expect(CHIP.needsYou).toEqual({ text: 'Needs you', bg: '#c93400' })
  expect(CHIP.idle.bg).toBeNull()
  expect(BUTTONS.working).toEqual(['Diff', 'Interrupt'])
  expect(BUTTONS.idle).toEqual([])
})
