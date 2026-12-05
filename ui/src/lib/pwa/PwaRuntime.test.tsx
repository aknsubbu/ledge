import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import * as store from '../../store/store'
import { fx } from '../../test/harness'
import { PwaRuntime } from './PwaRuntime'

afterEach(() => {
  store.useStore.setState(store.useStore.getInitialState())
  vi.restoreAllMocks()
  vi.useRealTimers()
})

test('applies gesture guards to the LAN stage and dispatches the existing manual resync', async () => {
  vi.useFakeTimers()
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  const resync = vi.spyOn(store, 'resync').mockResolvedValue()
  store.useStore.setState({ slices: { lan: { ...fx('lan', 'ok'), data: { enabled: true } } } })
  const app = render(<><PwaRuntime /><div id="pad" /></>)
  const stage = document.getElementById('pad')!
  expect(stage.style.userSelect).toBe('none')

  await act(() => vi.advanceTimersByTimeAsync(3000))
  fireEvent.click(screen.getByRole('button', { name: 'Retry now' }))
  expect(resync).toHaveBeenCalledOnce()
  app.unmount()
  expect(stage.style.userSelect).toBe('')
})

test('leaves the Mac window stage alone', () => {
  store.useStore.setState({ slices: { lan: fx('lan', 'ok') } })
  render(<><PwaRuntime /><div id="pad" /></>)
  expect(document.getElementById('pad')?.style.userSelect).toBe('')
  expect(screen.queryByRole('status')).toBeNull()
})
