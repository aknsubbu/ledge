import { fireEvent, screen } from '@testing-library/react'
import { expect, test, vi } from 'vitest'
import type { SliceState } from '../store/types'
import { renderScreen } from '../test/harness'
import { StatusGate } from './StatusGate'

const base = { stale: false, updatedAt: 1 }

test('loading renders the loading marker', () => {
  renderScreen(
    <StatusGate slice={{ ...base, status: 'loading' } as SliceState<'calendar'>}>{() => 'X'}</StatusGate>,
  )
  expect(screen.getByTestId('gate-loading')).toBeTruthy()
})

test('denied renders the permission copy and Grant access sends permissions.request', async () => {
  const { actCalls } = renderScreen(
    <StatusGate slice={{ ...base, status: 'denied' } as SliceState<'calendar'>} kind="calendars">
      {() => 'X'}
    </StatusGate>,
  )
  expect(screen.getByText('Grant Calendar access')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await vi.waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'calendars' } }]))
})

// CalendarService reports a not-yet-requested permission as unavailable "Grant access", not denied.
test('unavailable "Grant access" renders a button that sends permissions.request', async () => {
  const { actCalls } = renderScreen(
    <StatusGate slice={{ ...base, status: 'unavailable', message: 'Grant access' } as SliceState<'calendar'>} kind="calendars">
      {() => 'X'}
    </StatusGate>,
  )
  expect(screen.getByText('Grant Calendar access')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await vi.waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'calendars' } }]))
})

test('unavailable and error render the message, falling back to Unavailable', () => {
  renderScreen(
    <>
      <StatusGate slice={{ ...base, status: 'unavailable', message: 'Offline' } as SliceState<'calendar'>}>
        {() => 'X'}
      </StatusGate>
      <StatusGate slice={{ ...base, status: 'error' } as SliceState<'calendar'>}>{() => 'X'}</StatusGate>
    </>,
  )
  expect(screen.getByText('Offline')).toBeTruthy()
  expect(screen.getByText('Unavailable')).toBeTruthy()
})

test('ok with data calls children with the data', () => {
  renderScreen(
    <StatusGate slice={{ ...base, status: 'ok', data: { openCount: 3, today: [] } } as unknown as SliceState<'reminders'>}>
      {(d) => `open:${d.openCount}`}
    </StatusGate>,
  )
  expect(screen.getByText('open:3')).toBeTruthy()
})

test('ok without data renders an em dash, never zero', () => {
  renderScreen(
    <StatusGate slice={{ ...base, status: 'ok' } as SliceState<'reminders'>}>{() => 'X'}</StatusGate>,
  )
  expect(screen.getByText('—')).toBeTruthy()
})

test('widget loading is a skeleton with no digits', () => {
  renderScreen(
    <StatusGate variant="widget" label="Battery" slice={{ ...base, status: 'loading' } as SliceState<'power'>}>
      {() => 'X'}
    </StatusGate>,
  )
  const el = screen.getByTestId('gate-loading')
  expect(el.className).toContain('skel')
  expect(el.textContent).not.toMatch(/\d/)
})

test('widget unavailable names the widget and shows the reason', () => {
  renderScreen(
    <StatusGate variant="widget" label="Battery" slice={{ ...base, status: 'unavailable', message: 'Offline' } as SliceState<'power'>}>
      {() => 'X'}
    </StatusGate>,
  )
  expect(screen.getByText('Battery')).toBeTruthy()
  expect(screen.getByText('Offline')).toBeTruthy()
})

test('a custom unavailable body replaces the default', () => {
  renderScreen(
    <StatusGate variant="widget" unavailable={(m) => <p>--° {m}</p>} slice={{ ...base, status: 'error', message: 'Offline' } as SliceState<'weather'>}>
      {() => 'X'}
    </StatusGate>,
  )
  expect(screen.getByText('--° Offline')).toBeTruthy()
})
