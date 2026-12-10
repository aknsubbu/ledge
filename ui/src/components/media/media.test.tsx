import { act, fireEvent, screen, within } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { fx, renderScreen } from '../../test/harness'
import type { HarnessOptions } from '../../test/harness'
import { useUi } from '../../store/ui'
import { MiniBar } from './MiniBar'
import { Sheet } from './Sheet'
import { useMediaStore } from './mediaStore'

function renderBoth(slices?: HarnessOptions['slices']) {
  return renderScreen(
    <>
      <MiniBar />
      <Sheet />
    </>,
    { slices: slices ?? { media: fx('media', 'ok'), audio: fx('audio', 'ok') } },
  )
}

const mini = () => document.getElementById('mini') as HTMLElement
const sheet = () => document.getElementById('media') as HTMLElement
const scrim = () => document.getElementById('scrim') as HTMLElement
const openSheet = () => act(() => useMediaStore.getState().set(true))

beforeEach(() => {
  useMediaStore.setState({ up: false })
  useUi.setState({ screen: 'home', editing: false })
})
afterEach(() => {
  useMediaStore.setState({ up: false })
})

const audioOutputs = () => (fx('audio', 'ok').data as { outputs: { id: string; name: string; active: boolean }[] }).outputs
const activeOutput = () => audioOutputs().find((o) => o.active)!
const otherOutput = () => audioOutputs().find((o) => !o.active)!

describe('gestures', () => {
  it('miniTapOpensSheet', () => {
    renderBoth()
    fireEvent.pointerDown(mini(), { clientY: 100, pointerId: 1 })
    fireEvent.pointerUp(mini(), { clientY: 100, pointerId: 1 })
    expect(useMediaStore.getState().up).toBe(true)
    expect(sheet().classList.contains('up')).toBe(true)
  })

  it('miniSwipeUpOpensSheet', () => {
    renderBoth()
    fireEvent.pointerDown(mini(), { clientY: 100, pointerId: 1 })
    fireEvent.pointerUp(mini(), { clientY: 50, pointerId: 1 })
    expect(useMediaStore.getState().up).toBe(true)
  })

  it('sheetDragDown41Closes', () => {
    renderBoth()
    openSheet()
    fireEvent.pointerDown(sheet(), { clientY: 100, pointerId: 1 })
    fireEvent.pointerUp(sheet(), { clientY: 141, pointerId: 1 })
    expect(useMediaStore.getState().up).toBe(false)
  })

  it('scrimClickCloses', () => {
    renderBoth()
    openSheet()
    fireEvent.click(scrim())
    expect(useMediaStore.getState().up).toBe(false)
  })

  it('escCloses', () => {
    renderBoth()
    openSheet()
    fireEvent.keyDown(window, { key: 'Escape' })
    expect(useMediaStore.getState().up).toBe(false)
  })

  it('screenChangeCloses', () => {
    renderBoth()
    openSheet()
    act(() => useUi.getState().go('dev'))
    expect(useMediaStore.getState().up).toBe(false)
  })
})

describe('mini bar states', () => {
  it('miniRendersWhenUnavailable', () => {
    renderBoth({ media: fx('media', 'unavailable'), audio: fx('audio', 'ok') })
    expect(mini()).not.toBeNull()
    expect(within(mini()).getByText(fx('media', 'unavailable').message ?? 'Unavailable')).toBeTruthy()
  })
})

describe('transport, time and outputs', () => {
  beforeEach(() => {
    vi.useFakeTimers()
    vi.setSystemTime(1000 * 1000)
  })

  it('elapsedAdvancesWhilePlayingFakeTimers', () => {
    renderBoth({ media: { rev: 1, status: 'ok', updatedAt: 1000, data: { state: 'playing', title: 'T', elapsed: 84, duration: 211 } }, audio: fx('audio', 'ok') })
    openSheet()
    expect(screen.getByText('1:24')).toBeTruthy()
    act(() => {
      vi.advanceTimersByTime(10_000)
    })
    expect(screen.getByText('1:34')).toBeTruthy()
  })

  it('elapsedFrozenWhenPaused', () => {
    renderBoth({ media: { rev: 1, status: 'ok', updatedAt: 1000, data: { state: 'paused', title: 'T', elapsed: 84, duration: 211 } }, audio: fx('audio', 'ok') })
    openSheet()
    act(() => {
      vi.advanceTimersByTime(10_000)
    })
    expect(screen.getByText('1:24')).toBeTruthy()
  })

  it('buttonsSendMediaCommand', async () => {
    const { actCalls } = renderBoth()
    openSheet()
    const cmds = ['shuffle', 'prev', 'toggle', 'next', 'repeat']
    const labels = ['Shuffle', 'Previous', 'Play or pause', 'Next', 'Repeat']
    for (const label of labels) {
      fireEvent.click(within(sheet()).getByRole('button', { name: label }))
    }
    await vi.waitFor(() => expect(actCalls.length).toBe(5))
    expect(actCalls.map((c) => c.name)).toEqual(Array(5).fill('media.command'))
    expect(actCalls.map((c) => c.params)).toEqual(cmds.map((cmd) => ({ cmd })))
  })

  it('volumeRangeThrottledAndScaled', async () => {
    const { actCalls } = renderBoth()
    openSheet()
    const slider = within(sheet()).getByRole('slider', { name: 'Volume' })
    fireEvent.change(slider, { target: { value: '10' } })
    fireEvent.change(slider, { target: { value: '20' } })
    fireEvent.change(slider, { target: { value: '30' } })
    act(() => {
      vi.advanceTimersByTime(200)
    })
    const volCalls = actCalls.filter((c) => c.name === 'audio.setVolume')
    expect(volCalls.length).toBeLessThanOrEqual(2)
    expect(volCalls.at(-1)?.params).toEqual({ value: 0.3 })
  })

  it('outputsListAndSelect', () => {
    const { actCalls } = renderBoth()
    openSheet()
    const active = within(sheet()).getByRole('button', { name: activeOutput().name })
    expect(active.classList.contains('on')).toBe(true)
    fireEvent.click(within(sheet()).getByRole('button', { name: otherOutput().name }))
    expect(actCalls.at(-1)).toEqual({ name: 'audio.setOutput', params: { id: otherOutput().id } })
  })

  it('stoppedWithoutTitleShowsNoSupportedPlayer', () => {
    renderBoth({ media: { rev: 1, status: 'ok', updatedAt: 1000, data: { state: 'stopped' } }, audio: fx('audio', 'ok') })
    openSheet()
    expect(within(sheet()).getByText('No supported player')).toBeTruthy()
    expect((within(sheet()).getByRole('button', { name: 'Play or pause' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('artworkUsesRevUrl', () => {
    renderBoth({ media: { rev: 1, status: 'ok', updatedAt: 1000, data: { state: 'playing', title: 'T', artworkRev: 'a1b2c3d4' } }, audio: fx('audio', 'ok') })
    openSheet()
    expect(sheet().querySelector('img')?.getAttribute('src')).toBe('/api/assets/artwork/a1b2c3d4')
  })
})

describe('mini player progress', () => {
  const mediaEnv = (data: object) => ({ ...fx('media', 'ok'), data })

  it('shows progress when position and length are known', () => {
    renderBoth({ media: mediaEnv({ state: 'paused', title: 'T', elapsed: 50, duration: 200 }) })
    expect(mini().querySelector<HTMLElement>('.prog i')!.style.width).toBe('25%')
  })

  it('has no progress line without a duration', () => {
    renderBoth({ media: mediaEnv({ state: 'playing', title: 'T' }) })
    expect(mini().querySelector('.prog')).toBeNull()
  })
})
