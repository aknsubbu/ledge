import { screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { RawEnvelope } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
import { Component } from './index'

const NOW = 1_800_000_000
const env = (data: unknown, status: RawEnvelope['status'] = 'ok', message?: string): RawEnvelope => ({
  rev: 1,
  status,
  message,
  updatedAt: NOW,
  data,
})
const session = (id: string, status: string) => ({
  id,
  terminal: 'terminalApp',
  canInject: true,
  cwd: '/p',
  project: 'p',
  startedAt: NOW,
  lastEventAt: NOW,
  status,
  activity: 'x',
})

test('claude.waitingCountAndAllQuiet', () => {
  renderScreen(<Component />, {
    slices: {
      claude: env({ sessions: [session('a', 'needsYou'), session('b', 'needsYou'), session('c', 'working')], approvals: [] }),
    },
    now: NOW,
  })
  expect(screen.getByText('2 need you')).toBeTruthy()
})

test('claude.allQuietWhenNothingWaiting', () => {
  renderScreen(<Component />, { slices: { claude: env({ sessions: [session('c', 'working')], approvals: [] }) }, now: NOW })
  expect(screen.getByText('All quiet')).toBeTruthy()
})

test('claude.limitDashWhenMissing', () => {
  renderScreen(<Component />, {
    slices: { claude: env({ sessions: [], approvals: [] }), usage: env({ source: 'none' }) },
    now: NOW,
  })
  expect(screen.getByText('—')).toBeTruthy()
  expect(screen.getByText('5-hour limit')).toBeTruthy()
  expect(screen.getByText('not reported')).toBeTruthy()
})

test('claude.limitShowsPercentWhenReported', () => {
  renderScreen(<Component />, {
    slices: {
      claude: env({ sessions: [], approvals: [] }),
      usage: env({ source: 'statusline', fiveHour: { usedPct: 38, resetsAt: NOW + 8040 } }),
    },
    now: NOW,
  })
  expect(screen.getByText('38%')).toBeTruthy()
  expect(screen.getByText('5-hour limit')).toBeTruthy()
})

test('claude.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { claude: env(undefined, 'unavailable', 'Offline') }, now: NOW })
  expect(screen.getByText('Offline')).toBeTruthy()
})

test('an expired window shows a dash, not the old percent', () => {
  renderScreen(<Component />, {
    slices: {
      claude: env({ sessions: [], approvals: [] }),
      usage: env({ source: 'statusline', fiveHour: { usedPct: 38, resetsAt: NOW - 1 } }),
    },
    now: NOW,
  })
  expect(screen.queryByText('38%')).toBeNull()
  expect(screen.getByText('—')).toBeTruthy()
})

test('mixed sessions identify their agents and keep Claude usage separate', () => {
  renderScreen(<Component />, { slices: { claude: fx('claude', 'codex') }, now: NOW })
  expect(screen.getByText('AI sessions')).toBeTruthy()
  expect(screen.getByText('Claude 5h')).toBeTruthy()
  expect(screen.getByText('1 needs you')).toBeTruthy()
  expect(screen.getAllByText('Codex')).toHaveLength(2)
  expect(screen.getByText('Claude')).toBeTruthy()
})

test('wide layout lists sessions with status words', () => {
  renderScreen(<Component rect={[0, 0, 3, 1]} />, {
    slices: {
      claude: env({ sessions: [session('a', 'needsYou'), session('b', 'needsYou'), session('c', 'working')], approvals: [] }),
    },
    now: NOW,
  })
  expect(screen.getAllByText('Needs you')).toHaveLength(2)
  expect(screen.getByText('Working')).toBeTruthy()
})
