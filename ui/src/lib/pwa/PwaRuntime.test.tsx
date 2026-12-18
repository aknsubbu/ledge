import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import * as store from '../../store/store'
import { fx } from '../../test/harness'
import { PwaRuntime } from './PwaRuntime'
import { wakeStatus } from './wakeLock'

afterEach(() => {
  localStorage.removeItem('ledge.keepawake.video')
  localStorage.removeItem('ledge.keepawake')
  store.useStore.setState(store.useStore.getInitialState())
  vi.restoreAllMocks()
  vi.useRealTimers()
})

test('a previous HTTP opt-in never starts media on reload, tap or page restore', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  localStorage.setItem('ledge.keepawake.video', 'true')
  store.useStore.setState({ slices: { appinfo: fx('appinfo', 'lan-view') } })
  const app = render(<PwaRuntime />)
  await act(async () => fireEvent.click(document.body))
  window.dispatchEvent(new Event('pagehide'))
  await act(async () => { window.dispatchEvent(new Event('pageshow')) })
  await act(async () => fireEvent.click(document.body))
  expect(play).not.toHaveBeenCalled()
  expect(document.querySelector('audio, video')).toBeNull()
  expect(wakeStatus()).toBe('off')
  app.unmount()
})

test('restores a native lock across page cache and stops on unmount', async () => {
  const release = vi.fn(async () => {})
  const request = vi.fn(async () => Object.assign(new EventTarget(), { released: false, release }))
  vi.stubGlobal('navigator', { wakeLock: { request }, onLine: true })
  store.useStore.setState({ slices: { appinfo: fx('appinfo', 'lan-view') } })
  const app = render(<PwaRuntime />)
  await act(async () => {})
  expect(wakeStatus()).toBe('wakelock')
  window.dispatchEvent(new Event('pagehide'))
  expect(release).toHaveBeenCalledOnce()
  await act(async () => { window.dispatchEvent(new Event('pageshow')) })
  expect(wakeStatus()).toBe('wakelock')
  expect(request).toHaveBeenCalledTimes(2)
  app.unmount()
  expect(wakeStatus()).toBe('off')
  window.dispatchEvent(new Event('pageshow'))
  expect(request).toHaveBeenCalledTimes(2)
  expect(release).toHaveBeenCalledTimes(2)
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
