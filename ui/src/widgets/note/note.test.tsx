import { act as rtlAct, fireEvent, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { useStore } from '../../store/store'
import type { RawEnvelope } from '../../store/types'
import { renderScreen } from '../../test/harness'
import { Component } from './index'

const NOW = 1_800_000_000
const env = (data: unknown, status: RawEnvelope['status'] = 'ok', message?: string): RawEnvelope => ({
  rev: 1,
  status,
  message,
  updatedAt: NOW,
  data,
})

afterEach(() => vi.useRealTimers())

test('note.debouncesSetBy500ms', async () => {
  vi.useFakeTimers()
  const { actCalls } = renderScreen(<Component />, { slices: { note: env({ text: '' }) } })
  const box = screen.getByRole('textbox') as HTMLTextAreaElement
  fireEvent.change(box, { target: { value: 'a' } })
  await vi.advanceTimersByTimeAsync(100)
  fireEvent.change(box, { target: { value: 'ab' } })
  await vi.advanceTimersByTimeAsync(100)
  fireEvent.change(box, { target: { value: 'abc' } })
  await vi.advanceTimersByTimeAsync(499)
  expect(actCalls).toEqual([])
  await vi.advanceTimersByTimeAsync(1)
  await vi.waitFor(() => expect(actCalls).toEqual([{ name: 'note.set', params: { text: 'abc' } }]))
})

test('note.doesNotClobberWhileFocused', () => {
  renderScreen(<Component />, { slices: { note: env({ text: 'hello' }) } })
  const box = screen.getByRole('textbox') as HTMLTextAreaElement
  fireEvent.focus(box)
  fireEvent.change(box, { target: { value: 'hello there' } })
  rtlAct(() => {
    useStore.setState({ slices: { note: env({ text: 'remote' }) } })
  })
  expect(box.value).toBe('hello there')
})

test('note.unavailableRendersGateMessage', async () => {
  renderScreen(<Component />, { slices: { note: env(undefined, 'unavailable', 'Offline') } })
  await waitFor(() => expect(screen.getByText('Offline')).toBeTruthy())
})
