import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { StrictMode } from 'react'
import { beforeEach, expect, test, vi } from 'vitest'
import { PairForm } from './Pair'
import { defaultDeviceName } from './deviceName'

const credentials = vi.hoisted(() => ({ enabled: false, save: vi.fn() }))
vi.mock('../../lib/pwa/credential', () => ({
  get PWA_BEARER_FALLBACK() { return credentials.enabled },
  saveDeviceToken: credentials.save,
}))

beforeEach(() => {
  credentials.enabled = false
  credentials.save.mockClear()
})

test.each([
  ['MacIntel', 5, 'iPad'],
  ['MacIntel', 0, 'MacIntel'],
  ['iPhone', 5, 'iPhone'],
  ['', 0, 'Device'],
])('chooses a default name for %s with %s touch points', (platform, maxTouchPoints, name) => {
  expect(defaultDeviceName({ platform, maxTouchPoints })).toBe(name)
})

const response = (status: number, body = {}, headers = {}) =>
  new Response(JSON.stringify(body), { status, headers })

test('automatically submits a URL code once in Strict Mode and redirects after success', async () => {
  const fetch = vi.fn().mockResolvedValue(response(200, { ok: true, data: { deviceId: '1' } }))
  vi.stubGlobal('fetch', fetch)
  const onPaired = vi.fn()
  render(<StrictMode><PairForm initialCode="123456" onPaired={onPaired} /></StrictMode>)
  await waitFor(() => expect(onPaired).toHaveBeenCalledOnce())
  expect(fetch).toHaveBeenCalledExactlyOnceWith('/lan/pair', {
    method: 'POST',
    credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json', 'X-Ledge': '1' },
    body: JSON.stringify({ code: '123456', deviceName: defaultDeviceName(navigator) }),
  })
  expect(credentials.save).not.toHaveBeenCalled()
})

test('uses a single generic message for rejected codes', async () => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue(response(403)))
  render(<PairForm initialCode="123456" onPaired={vi.fn()} />)
  expect((await screen.findByRole('alert')).textContent).toBe(
    'That code is wrong or has expired. Generate a new one on the Mac.',
  )
})

test('uses Retry-After to block requests and show a countdown', async () => {
  vi.useFakeTimers()
  const fetch = vi.fn().mockResolvedValue(response(429, {}, { 'Retry-After': '600' }))
  vi.stubGlobal('fetch', fetch)
  await act(async () => { render(<PairForm initialCode="123456" onPaired={vi.fn()} />) })
  const button = screen.getByRole('button', { name: 'Pair' }) as HTMLButtonElement
  expect(button.disabled).toBe(true)
  expect(screen.getByRole('status').textContent).toBe('Too many attempts. Try again in 10:00')
  act(() => vi.advanceTimersByTime(61_000))
  expect(screen.getByRole('status').textContent).toBe('Too many attempts. Try again in 08:59')
  fireEvent.click(button)
  expect(fetch).toHaveBeenCalledOnce()
  act(() => vi.advanceTimersByTime(539_000))
  expect(screen.queryByRole('status')).toBeNull()
  expect(button.disabled).toBe(false)
})

test('shows the network failure message', async () => {
  vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new Error('offline')))
  render(<PairForm initialCode="123456" onPaired={vi.fn()} />)
  expect((await screen.findByRole('alert')).textContent).toBe("Can't reach Ledge")
})

test('accepts an editable device name and six-digit code without a query', async () => {
  const fetch = vi.fn().mockResolvedValue(response(200, { ok: true }))
  vi.stubGlobal('fetch', fetch)
  const onPaired = vi.fn()
  render(<PairForm initialCode="" onPaired={onPaired} />)
  expect(fetch).not.toHaveBeenCalled()
  const code = screen.getByRole('textbox', { name: 'Pairing code' })
  expect(code.getAttribute('inputmode')).toBe('numeric')
  fireEvent.change(code, { target: { value: '654321' } })
  fireEvent.change(screen.getByRole('textbox', { name: 'Device name' }), { target: { value: 'Kitchen iPad' } })
  fireEvent.click(screen.getByRole('button', { name: 'Pair' }))
  await waitFor(() => expect(onPaired).toHaveBeenCalledOnce())
  expect(JSON.parse(fetch.mock.calls[0]![1].body)).toEqual({ code: '654321', deviceName: 'Kitchen iPad' })
})

test('requests and persists the fallback token only with the feature enabled', async () => {
  credentials.enabled = true
  const fetch = vi.fn().mockResolvedValue(response(200, { ok: true, data: { token: 'device-token' } }))
  vi.stubGlobal('fetch', fetch)
  const onPaired = vi.fn()
  render(<PairForm initialCode="123456" onPaired={onPaired} />)
  await waitFor(() => expect(onPaired).toHaveBeenCalledOnce())
  expect(fetch.mock.calls[0]![1].headers['X-Ledge-Bearer']).toBe('1')
  expect(credentials.save).toHaveBeenCalledExactlyOnceWith('device-token')
})
