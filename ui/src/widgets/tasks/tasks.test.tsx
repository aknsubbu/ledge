import { fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { RawEnvelope } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
import { Component } from './index'

const NOW = 1_800_000_000
const env = (data: unknown, status: RawEnvelope['status'] = 'ok'): RawEnvelope => ({
  rev: 1,
  status,
  updatedAt: NOW,
  data,
})

test('tasks.openCount', () => {
  renderScreen(<Component />, { slices: { reminders: env({ openCount: 4, today: [] }) } })
  expect(screen.getByText('4')).toBeTruthy()
  expect(screen.getByText('Today')).toBeTruthy()
})

test('tasks.deniedRendersGrantRemindersAndRequests', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { reminders: env(undefined, 'denied') } })
  expect(screen.getByText('Grant Reminders access')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'reminders' } }]))
})

const item = { id: 'r1', title: 'Water plants', done: false }
const row = () => screen.getByRole('checkbox', { name: 'Water plants' }) as HTMLButtonElement

test('tapping a row completes the reminder', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { reminders: env({ openCount: 1, today: [item] }) } })
  fireEvent.click(row())
  expect(row().getAttribute('aria-checked')).toBe('true')
  await waitFor(() => expect(actCalls).toEqual([{ name: 'reminders.toggle', params: { id: 'r1', done: true } }]))
})

test('a rejected tick flips back', async () => {
  renderScreen(<Component />, {
    slices: { reminders: env({ openCount: 1, today: [item] }) },
    respond: () => ({ ok: false, error: { code: 'unavailable', message: 'no' } }),
  })
  fireEvent.click(row())
  await waitFor(() => expect(row().getAttribute('aria-checked')).toBe('false'))
})

test('view-only disables the rows', () => {
  renderScreen(<Component />, {
    slices: { reminders: env({ openCount: 1, today: [item] }), appinfo: fx('appinfo', 'lan-view') },
  })
  expect(row().disabled).toBe(true)
  expect(row().title).toBe('View-only device')
})

test('only the tall sizes list finished reminders', () => {
  const done = { id: 'r2', title: 'Renew domain', done: true }
  const slices = { reminders: env({ openCount: 1, today: [done, item] }) }
  const small = renderScreen(<Component rect={[0, 0, 2, 1]} />, { slices })
  expect(screen.queryByRole('checkbox', { name: 'Renew domain' })).toBeNull()
  small.unmount()
  renderScreen(<Component rect={[0, 0, 2, 2]} />, { slices })
  expect(screen.getAllByRole('checkbox').map((b) => b.getAttribute('aria-label'))).toEqual(['Water plants', 'Renew domain'])
})
