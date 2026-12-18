import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import * as store from '../../store/store'
import { fx } from '../../test/harness'
import { PwaRuntime } from './PwaRuntime'
import { setVideoFallbackEnabled, wakeStatus } from './wakeLock'

afterEach(() => {
  localStorage.removeItem('ledge.keepawake.video')
  store.useToast.setState({ message: undefined })
  store.useStore.setState(store.useStore.getInitialState())
  vi.restoreAllMocks()
  vi.useRealTimers()
})

test('prompts for a fresh tap if Safari blocks playback after a reload', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play')
    .mockRejectedValueOnce(new DOMException('Blocked', 'NotAllowedError'))
    .mockResolvedValue()
  vi.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {})
  setVideoFallbackEnabled(true)
  store.useStore.setState({ slices: { appinfo: fx('appinfo', 'lan-view') } })
  const app = render(<PwaRuntime />)
  await act(async () => {})
  expect(store.useToast.getState().message).toMatch(/Tap Ledge/)
  await act(async () => fireEvent.click(document.body))
  expect(play).toHaveBeenCalledTimes(2)
  expect(wakeStatus()).toBe('video')
  app.unmount()
})

test('restores a saved LAN wake preference across page cache and stops on unmount', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  const pause = vi.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {})
  setVideoFallbackEnabled(true)
  store.useStore.setState({ slices: { appinfo: fx('appinfo', 'lan-view') } })
  const app = render(<PwaRuntime />)
  await act(async () => {})
  expect(wakeStatus()).toBe('video')
  window.dispatchEvent(new Event('pagehide'))
  expect(pause).toHaveBeenCalledOnce()
  expect(document.querySelector('video')).toBeNull()
  await act(async () => { window.dispatchEvent(new Event('pageshow')) })
  expect(wakeStatus()).toBe('video')
  expect(play).toHaveBeenCalledTimes(2)
  app.unmount()
  expect(wakeStatus()).toBe('off')
  window.dispatchEvent(new Event('pageshow'))
  expect(play).toHaveBeenCalledTimes(2)
  expect(document.querySelector('video')).toBeNull()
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
