import { expect, test } from 'vitest'
import { fmtBytes, fmtClock, fmtDuration, fmtPct, fmtResetsIn } from './format'

test('fmtBytes', () => {
  expect(fmtBytes(11.2 * 1024 ** 3)).toBe('11.2 GB')
  expect(fmtBytes(620 * 1024 ** 2)).toBe('620 MB')
  expect(fmtBytes(undefined)).toBe('—')
  expect(fmtBytes(null)).toBe('—')
})

test('fmtDuration', () => {
  expect(fmtDuration(7200)).toBe('2h')
  expect(fmtDuration(259200)).toBe('3d')
  expect(fmtDuration(840)).toBe('14m')
  expect(fmtDuration(undefined)).toBe('—')
})

test('fmtResetsIn', () => {
  const now = 1_800_000_000
  expect(fmtResetsIn(now + 8040, now)).toBe('2h 14m')
  expect(fmtResetsIn(now + 840, now)).toBe('14m')
  expect(fmtResetsIn(now - 1, now)).toBe('—')
})

test('fmtPct', () => {
  expect(fmtPct(null)).toBe('—')
  expect(fmtPct(undefined)).toBe('—')
  expect(fmtPct(38.4)).toBe('38%')
})

test('fmtClock is 24h local HH:MM (TZ pinned to UTC in setup)', () => {
  expect(fmtClock(Date.UTC(2026, 10, 27, 13, 5) / 1000)).toBe('13:05')
  expect(fmtClock(Date.UTC(2026, 10, 27, 0, 7) / 1000)).toBe('00:07')
})
