import { act as rtlAct, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { fx, renderScreen } from '../../test/harness'
import { useStore, useToast } from '../../store/store'
import type { ActionResult, RawEnvelope, SliceName } from '../../store/types'
import Screen from './index'

const flush = () => rtlAct(async () => {})
const ok: ActionResult = { ok: true }

function base(over: Partial<Record<SliceName, RawEnvelope>> = {}): Partial<Record<SliceName, RawEnvelope>> {
  return {
    modes: fx('modes'),
    audio: fx('audio'),
    display: fx('display'),
    focus: fx('focus'),
    camera: fx('camera'),
    windows: fx('windows'),
    settings: fx('settings'),
    clipboard: fx('clipboard'),
    ...over,
  }
}

// jsdom has no layout: give a slider a 200px track whose top is at y=100 (bottom at 300).
function track(el: HTMLElement) {
  el.getBoundingClientRect = () =>
    ({ top: 100, bottom: 300, height: 200, left: 0, right: 0, width: 0, x: 0, y: 100, toJSON() {} }) as DOMRect
}

const calls = (actCalls: { name: string; params: unknown }[], name: string) => actCalls.filter((c) => c.name === name)

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
  useToast.setState({ message: undefined })
})

describe('Mac screen', () => {
  it('modeClickAppliesPresetId', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Meeting' }))
    await flush()
    expect(calls(actCalls, 'mode.apply')).toEqual([{ name: 'mode.apply', params: { id: 'meeting' } }])
  })

  it('modeFailureToasts', async () => {
    renderScreen(<Screen />, {
      slices: base(),
      respond: () =>
        ({
          ok: true,
          data: {
            results: [
              { action: 'a', ok: false },
              { action: 'b', ok: true },
              { action: 'c', ok: false },
            ],
          },
        }) as ActionResult,
    })
    fireEvent.click(screen.getByRole('button', { name: 'Meeting' }))
    await waitFor(() => expect(useToast.getState().message).toBe('2 of 3 actions failed'))
    expect(screen.getByText('Meeting: a, c failed')).toBeTruthy()
  })

  it('micTileCallsSetInputMuted', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Mute mic' }))
    await flush()
    expect(calls(actCalls, 'audio.setInputMuted')).toEqual([{ name: 'audio.setInputMuted', params: { muted: true } }])
  })

  it('cameraIsStatusNotButton', () => {
    renderScreen(<Screen />, { slices: base({ camera: fx('camera', 'in-use') }) })
    const status = screen.getByRole('status')
    expect(status.textContent).toBe('Camera in use')
    expect(status.className).toContain('on')
    expect(screen.queryByRole('button', { name: /camera/i })).toBeNull()
  })

  it('focusTileCallsFocusSet', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Focus' }))
    await flush()
    expect(calls(actCalls, 'focus.set')).toEqual([{ name: 'focus.set', params: { on: true } }])
  })

  it('keepAwakeTile', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Keep awake' }))
    await flush()
    expect(calls(actCalls, 'power.keepAwake')).toEqual([{ name: 'power.keepAwake', params: { on: true } }])
  })

  it('sliderThrottlesTo20PerSecondAndSendsFinalValue', () => {
    vi.useFakeTimers()
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const slider = screen.getByRole('slider', { name: 'Volume' })
    track(slider)
    fireEvent.pointerDown(slider, { clientY: 300, pointerId: 1 })
    for (let i = 1; i <= 40; i++) {
      fireEvent.pointerMove(slider, { clientY: 300 - i * 4, pointerId: 1 })
      vi.advanceTimersByTime(25)
    }
    fireEvent.pointerUp(slider, { clientY: 140, pointerId: 1 })
    const sent = calls(actCalls, 'audio.setVolume')
    expect(sent.length).toBeLessThanOrEqual(21)
    expect(sent.at(-1)?.params).toEqual({ value: 0.8 })
  })

  it('sliderAriaValuenowUpdatesImmediately', () => {
    renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const slider = screen.getByRole('slider', { name: 'Volume' })
    track(slider)
    expect(slider.getAttribute('aria-valuenow')).toBe('45')
    fireEvent.pointerDown(slider, { clientY: 200, pointerId: 1 })
    expect(slider.getAttribute('aria-valuenow')).toBe('50')
    fireEvent.pointerMove(slider, { clientY: 100, pointerId: 1 })
    expect(slider.getAttribute('aria-valuenow')).toBe('100')
    fireEvent.pointerUp(slider, { clientY: 100, pointerId: 1 })
  })

  it('sliderRollsBackOnError', async () => {
    renderScreen(<Screen />, {
      slices: base(),
      respond: () => ({ ok: false, error: { code: 'unavailable', message: 'nope' } }),
    })
    const slider = screen.getByRole('slider', { name: 'Volume' })
    track(slider)
    fireEvent.pointerDown(slider, { clientY: 100, pointerId: 1 })
    fireEvent.pointerUp(slider, { clientY: 100, pointerId: 1 })
    expect(slider.getAttribute('aria-valuenow')).toBe('100')
    await waitFor(() => expect(slider.getAttribute('aria-valuenow')).toBe('45'))
  })

  it('sliderStaleOverrideClearsOnSliceChange', () => {
    renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const slider = screen.getByRole('slider', { name: 'Volume' })
    track(slider)
    const setSliceVolume = (value: number) => {
      const audio = fx('audio')
      ;(audio.data as { outputVolume: number }).outputVolume = value
      rtlAct(() => useStore.setState((s) => ({ slices: { ...s.slices, audio } })))
    }
    fireEvent.pointerDown(slider, { clientY: 140, pointerId: 1 })
    fireEvent.pointerUp(slider, { clientY: 140, pointerId: 1 })
    expect(slider.getAttribute('aria-valuenow')).toBe('80')
    setSliceVolume(0.8)
    setSliceVolume(0.45) // changed back from outside: must not show the old drag value
    expect(slider.getAttribute('aria-valuenow')).toBe('45')
  })

  it('brightnessHiddenWhenUndefined', () => {
    renderScreen(<Screen />, { slices: base({ display: fx('display', 'external') }) })
    expect(screen.queryByRole('slider', { name: 'Bright' })).toBeNull()
  })

  it('volumeUndefinedShowsDashAndIsDisabled', () => {
    const audio = fx('audio', 'no-software-volume')
    renderScreen(<Screen />, { slices: base({ audio }) })
    const slider = screen.getByRole('slider', { name: 'Volume' })
    expect(slider.textContent).toContain('—')
    expect(slider.getAttribute('aria-disabled')).toBe('true')
  })

  it('windowMapScalesIntoScreenBox', () => {
    renderScreen(<Screen />, { slices: base() })
    const map = document.querySelector('.screen') as HTMLElement
    const term = within(map).getByRole('button', { name: 'Terminal' })
    expect(term.style.left).toBe('0%')
    expect(term.style.width).toBe('50%')
    const brave = within(map).getByRole('button', { name: 'Brave Browser' })
    expect(brave.style.left).toBe('50%')
  })

  it('snapDisabledUntilWindowSelected', () => {
    const windows = fx('windows')
    if (windows.data) (windows.data as { windows: { frontmost: boolean }[] }).windows.forEach((w) => (w.frontmost = false))
    renderScreen(<Screen />, { slices: base({ windows }) })
    expect((screen.getByRole('button', { name: 'Left' }) as HTMLButtonElement).disabled).toBe(true)
    fireEvent.click(within(document.querySelector('.screen') as HTMLElement).getByRole('button', { name: 'Brave Browser' }))
    expect((screen.getByRole('button', { name: 'Left' }) as HTMLButtonElement).disabled).toBe(false)
  })

  it('tapWindowThenSnapSendsFractions', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(within(document.querySelector('.screen') as HTMLElement).getByRole('button', { name: 'Brave Browser' }))
    fireEvent.click(screen.getByRole('button', { name: 'Right' }))
    await flush()
    expect(calls(actCalls, 'windows.snap')).toEqual([
      { name: 'windows.snap', params: { id: 4102, rect: { x: 0.5, y: 0, w: 0.5, h: 1 } } },
    ])
  })

  it('windowsDeniedShowsGrantAccessibility', () => {
    renderScreen(<Screen />, { slices: base({ windows: fx('windows', 'denied') }) })
    expect(screen.getByText('Grant Accessibility access')).toBeTruthy()
  })

  it('dockRendersEightWithIconUrls', () => {
    const settings = fx('settings')
    const ids = Array.from({ length: 9 }, (_, i) => `com.example.App${i}`)
    ;(settings.data as { dock: string[] }).dock = ids
    renderScreen(<Screen />, { slices: base({ settings }) })
    const imgs = document.querySelectorAll('.dock img')
    expect(imgs).toHaveLength(8)
    expect(imgs[0]?.getAttribute('src')).toBe('/api/assets/icon/com.example.App0')
  })

  it('dockClickLaunches', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(within(document.querySelector('.dock') as HTMLElement).getByRole('button', { name: 'Terminal' }))
    await flush()
    expect(calls(actCalls, 'app.launch')).toEqual([{ name: 'app.launch', params: { bundleId: 'com.apple.Terminal' } }])
  })

  it('screenshotAndOcrActions', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Screenshot' }))
    fireEvent.click(screen.getByRole('button', { name: 'Text from screen' }))
    await flush()
    expect(actCalls.map((c) => c.name)).toEqual(['capture.screen', 'capture.ocr'])
  })

  it('recordHidden', () => {
    renderScreen(<Screen />, { slices: base() })
    expect(screen.queryByRole('button', { name: 'Record' })).toBeNull()
    expect(screen.queryByText('Record')).toBeNull()
  })

  it('clipboardPopoverCopiesItem', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Clipboard' }))
    fireEvent.click(screen.getByText('swift test --filter LedgeProtoTests'))
    await flush()
    expect(calls(actCalls, 'clipboard.copy')).toEqual([{ name: 'clipboard.copy', params: { id: 'clip-18' } }])
    await waitFor(() => expect(useToast.getState().message).toBe('Copied'))
    expect(screen.queryByText('swift test --filter LedgeProtoTests')).toBeNull()
  })

  it('lockAndDisplayOff', async () => {
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    fireEvent.click(screen.getByRole('button', { name: 'Lock' }))
    fireEvent.click(screen.getByRole('button', { name: 'Display off' }))
    await flush()
    expect(actCalls).toEqual([
      { name: 'power.lock', params: {} },
      { name: 'display.sleep', params: {} },
    ])
  })

  it('holdToSleep799msDoesNothing', () => {
    vi.useFakeTimers()
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const btn = screen.getByRole('button', { name: 'Hold to sleep' })
    fireEvent.pointerDown(btn, { pointerId: 1 })
    vi.advanceTimersByTime(799)
    fireEvent.pointerUp(btn, { pointerId: 1 })
    vi.advanceTimersByTime(2000)
    expect(calls(actCalls, 'power.sleep')).toHaveLength(0)
  })

  it('holdToSleep800msCallsPowerSleepOnce', () => {
    vi.useFakeTimers()
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const btn = screen.getByRole('button', { name: 'Hold to sleep' })
    fireEvent.pointerDown(btn, { pointerId: 1 })
    vi.advanceTimersByTime(800)
    fireEvent.pointerUp(btn, { pointerId: 1 })
    vi.advanceTimersByTime(2000)
    expect(calls(actCalls, 'power.sleep')).toEqual([{ name: 'power.sleep', params: {} }])
  })

  it('releaseEarlyCancelsProgress', () => {
    vi.useFakeTimers()
    const { actCalls } = renderScreen(<Screen />, { slices: base(), respond: () => ok })
    const btn = screen.getByRole('button', { name: 'Hold to sleep' })
    fireEvent.pointerDown(btn, { pointerId: 1 })
    vi.advanceTimersByTime(400)
    fireEvent.pointerLeave(btn, { pointerId: 1 })
    vi.advanceTimersByTime(1000)
    expect(calls(actCalls, 'power.sleep')).toHaveLength(0)
  })

  it('viewOnlyDisablesActions', () => {
    const appinfo = fx('appinfo')
    ;(appinfo.data as { client: unknown }).client = { kind: 'lan', scope: 'view' }
    renderScreen(<Screen />, { slices: base({ appinfo }) })
    const lock = screen.getByRole('button', { name: 'Lock' }) as HTMLButtonElement
    expect(lock.disabled).toBe(true)
    expect(lock.title).toBe('View-only device')
  })
})
