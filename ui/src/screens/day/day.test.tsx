import { act, fireEvent, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { Toast } from '../../components/Toast'
import { fx, renderScreen } from '../../test/harness'
import { useStore, useToast } from '../../store/store'
import type { ActionResult, RawEnvelope, SliceName } from '../../store/types'
import Screen from './index'

const NOW = 1795694400 // fixture updatedAt; Standup (10:00-10:15 UTC) is already past, Design review (12:25) is upcoming

const withStatus = (name: SliceName, status: RawEnvelope['status'], message?: string): RawEnvelope => ({
  ...fx(name),
  status,
  ...(message ? { message } : {}),
})

const viewOnly = (): RawEnvelope => {
  const env = fx('appinfo')
  const data = structuredClone(env.data as { client: { kind: string; scope?: string } })
  data.client.scope = 'view'
  return { ...env, data }
}

function renderDay(opts: Parameters<typeof renderScreen>[1] = {}) {
  return renderScreen(
    <>
      <Screen />
      <Toast />
    </>,
    opts,
  )
}

const rowOf = (text: string) => screen.getByText(text).closest('.r') as HTMLElement
const checkbox = (label: string) => screen.getByLabelText(label) as HTMLInputElement

async function flush() {
  await act(async () => {})
}

describe('Day screen', () => {
  afterEach(() => {
    vi.useRealTimers()
    vi.unstubAllGlobals()
    useToast.setState({ message: undefined })
  })

  it('scheduleListsTodayEventsPastHiddenBehindToggle', () => {
    renderDay({ slices: { calendar: fx('calendar'), timer: fx('timer', 'idle') }, now: NOW })
    expect(screen.getByText('Design review')).toBeTruthy()
    expect(screen.getByText('12:25')).toBeTruthy()
    expect(screen.queryByText('Standup')).toBeNull()
    expect(screen.getByRole('button', { name: 'Show earlier (1)' })).toBeTruthy()
  })

  it('pastEventsDimmedWhenShown', () => {
    renderDay({ slices: { calendar: fx('calendar'), timer: fx('timer', 'idle') }, now: NOW })
    fireEvent.click(screen.getByRole('button', { name: 'Show earlier (1)' }))
    const standup = rowOf('Standup')
    expect(standup.style.opacity).toBe('0.5')
    expect(rowOf('Design review').style.opacity).not.toBe('0.5')
  })

  const tomorrow = [
    { id: 'EK:h', title: 'Holiday', start: NOW + 43_200, end: NOW + 129_599, allDay: true },
    { id: 'EK:r', title: 'Retro', start: NOW + 86_400, end: NOW + 88_200, allDay: false },
  ]
  const day = (today: unknown[], next?: unknown[]) => ({ ...fx('calendar'), data: { today, tomorrow: next } })
  const standup = () => (fx('calendar').data as { today: unknown[] }).today[0]

  it('shows tomorrow once nothing is left today', () => {
    renderDay({ slices: { calendar: day([standup()], tomorrow), timer: fx('timer', 'idle') }, now: NOW })
    expect(screen.getByText('No more events today')).toBeTruthy()
    expect(screen.getByText('Tomorrow')).toBeTruthy()
    expect(rowOf('Retro').textContent).toBe('12:00Retro')
    expect(rowOf('Holiday').textContent).toBe('All dayHoliday')
  })

  it('keeps tomorrow out of the way while something is still to come', () => {
    renderDay({ slices: { calendar: day((fx('calendar').data as { today: unknown[] }).today, tomorrow), timer: fx('timer', 'idle') }, now: NOW })
    expect(screen.queryByText('Tomorrow')).toBeNull()
  })

  // An all-day event, such as a public holiday, lasts until midnight and must not hide tomorrow all day.
  it('shows tomorrow when only all-day events are left', () => {
    const allDay = { id: 'EK:a', title: 'Christmas Day', start: NOW - 36_000, end: NOW + 50_399, allDay: true }
    renderDay({ slices: { calendar: day([allDay], tomorrow), timer: fx('timer', 'idle') }, now: NOW })
    expect(screen.getByText('Christmas Day')).toBeTruthy()
    expect(screen.getByText('Retro')).toBeTruthy()
  })

  it('says when tomorrow is empty too', () => {
    renderDay({ slices: { calendar: day([], []), timer: fx('timer', 'idle') }, now: NOW })
    expect(screen.getByText('Nothing tomorrow')).toBeTruthy()
  })

  it('deniedCalendarRendersGrantAccess', () => {
    renderDay({
      slices: {
        calendar: withStatus('calendar', 'denied', 'Calendar access was not granted'),
        timer: fx('timer', 'idle'),
      },
      now: NOW,
    })
    expect(screen.getByText('Grant Calendar access')).toBeTruthy()
  })

  it('tasksFromRemindersToday', () => {
    renderDay({ slices: { reminders: fx('reminders'), timer: fx('timer', 'idle') }, now: NOW })
    expect(checkbox('Send invoice').checked).toBe(false)
    expect(checkbox('Renew domain').checked).toBe(true)
    expect(checkbox('Water plants').checked).toBe(false)
  })

  it('checkboxCallsToggleWithIdAndDone', () => {
    const { actCalls } = renderDay({
      slices: { reminders: fx('reminders'), timer: fx('timer', 'idle') },
      now: NOW,
    })
    fireEvent.click(checkbox('Send invoice'))
    expect(actCalls).toContainEqual({
      name: 'reminders.toggle',
      params: { id: 'x-apple-reminder://7C1D', done: true },
    })
  })

  it('checkboxFlipsOptimisticallyThenRollsBackOnError', async () => {
    let resolveToggle!: (r: ActionResult) => void
    renderDay({
      slices: { reminders: fx('reminders'), timer: fx('timer', 'idle') },
      now: NOW,
      respond: (name) =>
        name === 'reminders.toggle'
          ? new Promise<ActionResult>((resolve) => {
              resolveToggle = resolve
            })
          : { ok: true },
    })
    fireEvent.click(checkbox('Send invoice'))
    expect(checkbox('Send invoice').checked).toBe(true)
    await act(async () => resolveToggle({ ok: false, error: { code: 'internal', message: 'Could not save' } }))
    await flush()
    expect(checkbox('Send invoice').checked).toBe(false)
  })

  it('offers the four lengths at once and picks one with a single tap', () => {
    const { actCalls } = renderDay({ slices: { timer: fx('timer', 'idle') } })
    const group = screen.getByRole('group', { name: 'Focus length' })
    expect(within(group).getAllByRole('button').map((b) => b.textContent)).toEqual(['15 min', '25 min', '45 min', '60 min'])
    expect(within(group).getByRole('button', { name: '25 min' }).getAttribute('aria-pressed')).toBe('true')
    fireEvent.click(within(group).getByRole('button', { name: '45 min' }))
    expect(actCalls).toEqual([{ name: 'timer.reset', params: { durationSec: 2700 } }])
  })

  it.each(['running', 'paused'])('locks the length while %s', (state) => {
    renderDay({ slices: { timer: fx('timer', state) } })
    const group = screen.getByRole('group', { name: 'Focus length' })
    for (const b of within(group).getAllByRole('button')) expect((b as HTMLButtonElement).disabled).toBe(true)
  })

  it('timerShowsPausedRemaining', () => {
    renderDay({ slices: { timer: fx('timer', 'paused') }, now: NOW })
    expect(screen.getByText('10:10')).toBeTruthy()
  })

  it('timerUnavailableRendersMessageNotZero', () => {
    renderDay({ slices: { timer: withStatus('timer', 'unavailable', 'Timer state unavailable') }, now: NOW })
    expect(screen.getByText('Timer state unavailable')).toBeTruthy()
    expect(screen.queryByText('00:00')).toBeNull()
  })

  it('timerTicksWhileRunning', () => {
    vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] })
    vi.setSystemTime(NOW * 1000)
    renderDay({ slices: { timer: fx('timer', 'running') } })
    expect(screen.getByText('15:00')).toBeTruthy()
    act(() => {
      vi.advanceTimersByTime(1000)
    })
    expect(screen.getByText('14:59')).toBeTruthy()
  })

  it('timerSurvivesRemount', () => {
    const first = renderDay({ slices: { timer: fx('timer', 'running') }, now: NOW })
    expect(screen.getByText('15:00')).toBeTruthy()
    first.unmount()
    renderDay({ slices: { timer: fx('timer', 'running') }, now: NOW })
    expect(screen.getByText('15:00')).toBeTruthy()
  })

  it('startPauseResetCallTimerActions', () => {
    const { actCalls } = renderDay({ slices: { timer: fx('timer', 'running') }, now: NOW })
    fireEvent.click(screen.getByRole('button', { name: 'Pause' }))
    fireEvent.click(screen.getByRole('button', { name: 'Reset' }))
    expect(actCalls.map((c) => c.name)).toEqual(['timer.pause', 'timer.reset'])
  })

  it('startCallsTimerStartWhenIdle', () => {
    const { actCalls } = renderDay({ slices: { timer: fx('timer', 'idle') }, now: NOW })
    fireEvent.click(screen.getByRole('button', { name: 'Start' }))
    expect(actCalls.map((c) => c.name)).toEqual(['timer.start'])
  })

  it('completionToastsFocusSessionDone', () => {
    renderDay({ slices: { timer: fx('timer', 'running') }, now: NOW })
    expect(screen.queryByText('Focus session done')).toBeNull()
    act(() => {
      useStore.setState((s) => ({ slices: { ...s.slices, timer: fx('timer', 'done') } }))
    })
    expect(screen.getByText('Focus session done')).toBeTruthy()
  })

  it('noToastWhenAlreadyDoneOnMount', () => {
    renderDay({ slices: { timer: fx('timer', 'done') }, now: NOW })
    expect(screen.queryByText('Focus session done')).toBeNull()
  })

  it('viewOnlyDisablesTimerAndTaskControls', () => {
    renderDay({
      slices: { timer: fx('timer', 'idle'), reminders: fx('reminders'), appinfo: viewOnly() },
      now: NOW,
    })
    const start = screen.getByRole('button', { name: 'Start' }) as HTMLButtonElement
    expect(start.disabled).toBe(true)
    expect((screen.getByRole('button', { name: '45 min' }) as HTMLButtonElement).disabled).toBe(true)
    expect(start.title).toBe('View-only device')
    expect(checkbox('Send invoice').disabled).toBe(true)
    const tasks = screen.getByText('Tasks').closest('.w') as HTMLElement
    expect(within(tasks).getAllByRole('checkbox').length).toBe(3)
  })
})
