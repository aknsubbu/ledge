import { act } from '@testing-library/react'
import { beforeEach, expect, test, vi } from 'vitest'
import { fx, renderScreen } from '../../test/harness'
import { useToast } from '../../store/store'
import { useUi } from '../../store/ui'
import { DEF as FULL, type Placed, type Rect } from './engine'
import { useEditMode } from './useEditMode'

// The drag tests need free cells, and the shipped default fills the grid.
const { system: _system, countdown: _countdown, ...GEO } = FULL

type Api = ReturnType<typeof useEditMode>
type Known = Parameters<typeof useEditMode>[0]['known']

const CELL = { cw: 100, ch: 100, k: 1 }
const known: Known = {
  clock: { minSize: [2, 1], defaultRect: [0, 0, 3, 2] },
  next: { minSize: [2, 1], defaultRect: [3, 0, 3, 1] },
  claude: { minSize: [2, 1], defaultRect: [3, 1, 3, 1], go: 'claude' },
  weather: { minSize: [1, 1], defaultRect: [0, 2, 2, 1] },
  tasks: { minSize: [1, 1], defaultRect: [2, 2, 2, 1], go: 'day' },
  focus: { minSize: [1, 1], defaultRect: [4, 2, 2, 1], go: 'day' },
  battery: { minSize: [2, 1], defaultRect: [0, 3, 2, 1] },
  system: { minSize: [1, 1], defaultRect: [0, 0, 2, 1] },
}

let api: Api
function Probe({ placed, k = known }: { placed: Placed; k?: Known }) {
  api = useEditMode({ placed, known: k, cell: () => CELL })
  return null
}

const ev = (x: number, y: number, pointerType = 'mouse') => ({ clientX: x, clientY: y, pointerType }) as unknown as PointerEvent
const fire = (type: 'pointermove' | 'pointerup' | 'pointercancel', x = 0, y = 0) =>
  act(() => {
    window.dispatchEvent(new MouseEvent(type, { clientX: x, clientY: y }))
  })
const down = (key: string, x = 0, y = 0, mode: 'move' | 'resize' = 'move', type = 'mouse') =>
  act(() => api.pointerDown(key, ev(x, y, type), mode))
const tick = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms))
const edit = () => act(() => useUi.getState().setEditing(true))
const layoutCalls = (calls: { name: string; params: unknown }[]) => calls.filter((c) => c.name === 'layout.set')

beforeEach(() => {
  vi.useFakeTimers()
  useToast.setState({ message: undefined })
})

test('longPress550OnWidgetEntersEditing', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('clock')
  await tick(549)
  expect(useUi.getState().editing).toBe(false)
  await tick(1)
  expect(useUi.getState().editing).toBe(true)
  expect(api.editing).toBe(true)
})

test('release549NoEdit', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('clock')
  await tick(549)
  await fire('pointerup')
  await tick(100)
  expect(useUi.getState().editing).toBe(false)
})

test('moveOver8pxCancelsLongPress', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('clock', 10, 10)
  await fire('pointermove', 17, 10) // 7px: still pressing
  await tick(100)
  await fire('pointermove', 10, 19) // 9px from the start: cancelled
  await tick(600)
  expect(useUi.getState().editing).toBe(false)
})

test('longPressOnEmptyBackgroundEntersEditing', async () => {
  renderScreen(<Probe placed={GEO} />)
  await act(() => api.backgroundPointerDown())
  await tick(550)
  expect(useUi.getState().editing).toBe(true)
})

test('touch long-press works the same and pointercancel aborts it', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('clock', 5, 5, 'move', 'touch')
  await tick(550)
  expect(useUi.getState().editing).toBe(true)

  useUi.getState().setEditing(false)
  await down('clock', 5, 5, 'move', 'touch')
  await tick(300)
  await fire('pointercancel')
  await tick(600)
  expect(useUi.getState().editing).toBe(false)
})

test('tapWithDataGoNavigates', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('tasks')
  await tick(100)
  await fire('pointerup')
  expect(useUi.getState().screen).toBe('day')
})

test('a tap on a widget without go stays on Home', async () => {
  renderScreen(<Probe placed={GEO} />)
  await down('clock')
  await fire('pointerup')
  expect(useUi.getState().screen).toBe('home')
})

test('view-only devices cannot enter edit mode', async () => {
  renderScreen(<Probe placed={GEO} />, { slices: { appinfo: fx('appinfo', 'lan-view') } })
  await down('clock')
  await tick(700)
  expect(useUi.getState().editing).toBe(false)
})

test('dragIntoFreeSpaceShowsGreenGhostThenSaves', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('battery', 0, 0)
  expect(api.dragKey).toBe('battery')
  await fire('pointermove', 400, 0)
  expect(api.ghost).toEqual({ rect: [4, 3, 2, 1], ok: true })
  expect(api.dragOffset).toEqual({ dx: 400, dy: 0 })
  await fire('pointerup', 400, 0)
  expect(api.dragKey).toBeNull()
  expect(api.ghost).toBeNull()
  expect(api.placed.battery).toEqual([4, 3, 2, 1])
  expect(layoutCalls(actCalls)).toHaveLength(0) // debounced
  await tick(300)
  expect(layoutCalls(actCalls)).toEqual([{ name: 'layout.set', params: { version: 1, placed: { ...GEO, battery: [4, 3, 2, 1] } } }])
})

test('dragOntoTwoWidgetsShowsBadGhostAndToastsThatSpaceIsTaken', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('clock')
  await fire('pointermove', 300, 0)
  expect(api.ghost).toEqual({ rect: [3, 0, 3, 2], ok: false })
  await fire('pointerup', 300, 0)
  expect(useToast.getState().message).toBe('That space is taken')
  expect(api.placed.clock).toEqual([0, 0, 3, 2])
  await tick(500)
  expect(layoutCalls(actCalls)).toHaveLength(0)
})

test('dragOntoSameSizeSwapsAndSavesOnce', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('weather')
  await fire('pointermove', 200, 0)
  expect(api.ghost?.ok).toBe(true)
  await fire('pointerup', 200, 0)
  await tick(1000)
  const calls = layoutCalls(actCalls)
  expect(calls).toHaveLength(1)
  expect(calls[0]!.params).toEqual({ version: 1, placed: { ...GEO, weather: [2, 2, 2, 1], tasks: [0, 2, 2, 1] } })
})

test('twoChangesWithin300msSendOneLayoutSet', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('battery')
  await fire('pointermove', 400, 0)
  await fire('pointerup', 400, 0)
  await tick(100)
  act(() => api.remove('weather'))
  await tick(299)
  expect(layoutCalls(actCalls)).toHaveLength(0)
  await tick(1)
  const calls = layoutCalls(actCalls)
  expect(calls).toHaveLength(1)
  const { weather: _w, ...rest } = GEO
  expect(calls[0]!.params).toEqual({ version: 1, placed: { ...rest, battery: [4, 3, 2, 1] } })
})

test('resizeHandleRespectsMinSize', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('battery', 0, 0, 'resize')
  await fire('pointermove', -100, 0) // would be 1 wide; battery min is 2
  expect(api.ghost).toEqual({ rect: [0, 3, 2, 1], ok: true })
  await fire('pointerup', -100, 0)
  await tick(500)
  expect(api.placed.battery).toEqual([0, 3, 2, 1])
  expect(layoutCalls(actCalls)).toHaveLength(0) // nothing changed, nothing saved

  await down('battery', 0, 0, 'resize')
  await fire('pointermove', 100, 0)
  await fire('pointerup', 100, 0)
  await tick(300)
  expect(layoutCalls(actCalls)[0]!.params).toMatchObject({ placed: { battery: [0, 3, 3, 1] } })
})

test('resizeIntoNeighbourIsBadAndNeverSwaps', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  await edit()
  await down('weather', 0, 0, 'resize')
  await fire('pointermove', 100, 0)
  expect(api.ghost).toEqual({ rect: [0, 2, 3, 1], ok: false })
  await fire('pointerup', 100, 0)
  expect(useToast.getState().message).toBe('That space is taken')
  await tick(500)
  expect(layoutCalls(actCalls)).toHaveLength(0)
})

test('removeSendsWidgetToShelf', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  expect(api.shelf).toEqual(['system'])
  act(() => api.remove('weather'))
  expect(api.shelf).toEqual(['weather', 'system'])
  await tick(300)
  expect(layoutCalls(actCalls)[0]!.params).toEqual({ version: 1, placed: Object.fromEntries(Object.entries(GEO).filter(([k]) => k !== 'weather')) })
})

test('addUsesDefaultRectThenMinSize', async () => {
  const { actCalls } = renderScreen(<Probe placed={GEO} />)
  act(() => api.remove('weather'))
  act(() => api.add('weather'))
  expect(api.placed.weather).toEqual([0, 2, 2, 1]) // its default rect, free again
  await tick(300)
  expect(layoutCalls(actCalls)).toHaveLength(1)
})

test('addUsesDefaultSizeAtFirstFreeSpotThenMinSize', () => {
  const k: Known = { ...known, system: { minSize: [1, 1], defaultRect: [0, 0, 2, 1] } }
  // Default position is taken, but a 2x1 fits at [2,3].
  renderScreen(<Probe placed={GEO} k={k} />)
  act(() => api.add('system'))
  expect(api.placed.system).toEqual([2, 3, 2, 1])
})

test('addFallsBackToMinSizeWhenDefaultSizeHasNoRoom', () => {
  const full: Placed = { a: [0, 0, 6, 3], b: [0, 3, 5, 1] } // only [5,3] is free
  renderScreen(<Probe placed={full} />)
  act(() => api.add('system'))
  expect(api.placed.system).toEqual([5, 3, 1, 1])
})

test('addWithNoRoomToastsNoRoomRemoveOrShrink', async () => {
  const { actCalls } = renderScreen(<Probe placed={{ a: [0, 0, 6, 4] }} />)
  act(() => api.add('system'))
  expect(useToast.getState().message).toBe('No room. Remove or shrink a widget.')
  expect(api.placed.system).toBeUndefined()
  await tick(500)
  expect(layoutCalls(actCalls)).toHaveLength(0)
})

test('a pending save is flushed on unmount (navigating away must not lose it)', async () => {
  const { actCalls, unmount } = renderScreen(<Probe placed={GEO} />)
  act(() => api.remove('weather'))
  unmount()
  await tick(0)
  expect(layoutCalls(actCalls)).toHaveLength(1)
})

test('input placed is adopted when its content changes, but not while a save is pending', async () => {
  const { rerender } = renderScreen(<Probe placed={GEO} />)
  act(() => api.remove('weather'))
  const echoOfOlderState: Placed = { ...GEO, focus: [4, 2, 1, 1] } // differing server echo while our save is pending
  rerender(<Probe placed={echoOfOlderState} />)
  expect(api.placed.weather).toBeUndefined()
  expect(api.placed.focus).toEqual([4, 2, 2, 1])
  await tick(300)

  const fromServer: Placed = { ...GEO, battery: [4, 3, 2, 1] as Rect }
  rerender(<Probe placed={fromServer} />)
  expect(api.placed.battery).toEqual([4, 3, 2, 1])
})
