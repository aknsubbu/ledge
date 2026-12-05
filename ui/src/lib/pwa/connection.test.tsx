import { fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { createConnectionMonitor, type ConnState } from './connection'
import { DisconnectBanner } from './DisconnectBanner'

afterEach(() => vi.useRealTimers())

test('uses a three second grace period, then counts down and retries immediately on request', async () => {
  vi.useFakeTimers()
  const probe = vi.fn(async (): Promise<void> => { throw new Error('offline') })
  const monitor = createConnectionMonitor({ probe })
  const notify = vi.fn<(state: ConnState) => void>()
  monitor.subscribe(notify)
  monitor.start()
  await vi.advanceTimersByTimeAsync(2999)
  expect(notify.mock.lastCall?.[0].showBanner).toBe(false)
  await vi.advanceTimersByTimeAsync(1)
  expect(notify.mock.lastCall?.[0]).toEqual({ online: false, showBanner: true, retryInMs: 500 })
  await vi.advanceTimersByTimeAsync(500)
  expect(notify.mock.lastCall?.[0].retryInMs).toBe(4000)
  await vi.advanceTimersByTimeAsync(1000)
  expect(notify.mock.lastCall?.[0].retryInMs).toBe(3000)

  probe.mockResolvedValueOnce(undefined)
  monitor.retryNow()
  await vi.advanceTimersByTimeAsync(0)
  expect(notify.mock.lastCall?.[0].showBanner).toBe(false)
  const calls = probe.mock.calls.length
  monitor.stop()
  await vi.advanceTimersByTimeAsync(8000)
  expect(probe).toHaveBeenCalledTimes(calls)
})

test('offline events begin the grace period before the first failed retry returns', async () => {
  vi.useFakeTimers()
  const probe = vi.fn(() => new Promise<void>(() => {}))
  const monitor = createConnectionMonitor({ probe })
  const notify = vi.fn<(state: ConnState) => void>()
  monitor.subscribe(notify)
  monitor.start()
  window.dispatchEvent(new Event('offline'))
  await vi.advanceTimersByTimeAsync(3000)
  expect(notify.mock.lastCall?.[0].showBanner).toBe(true)
  monitor.stop()
})

test('mounts accessible retry controls and a seconds countdown only when needed', () => {
  const retry = vi.fn()
  const view = render(<DisconnectBanner state={{ online: false, showBanner: false }} onRetry={retry} />)
  expect(screen.queryByRole('status')).toBeNull()
  view.rerender(<DisconnectBanner state={{ online: false, showBanner: true, retryInMs: 1500 }} onRetry={retry} />)
  expect(screen.getByRole('status').textContent).toBe('Disconnected from Mac — retrying')
  expect(screen.getByText('Retrying in 2s')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Retry now' }))
  expect(retry).toHaveBeenCalledOnce()
})
