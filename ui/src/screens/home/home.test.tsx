import { fireEvent, screen, waitFor, within } from '@testing-library/react'
import { expect, test } from 'vitest'
import { Fit } from '../../app/FitStage'
import { DEF } from '../../lib/grid/engine'
import { useUi } from '../../store/ui'
import { fx, renderScreen } from '../../test/harness'
import Home from './index'

const frames = () => [...document.querySelectorAll<HTMLElement>('#home .h')].map((e) => e.dataset.k)
const layoutEnv = (placed: Record<string, number[]>) => ({ ...fx('layout'), data: { version: 1 as const, placed } })

test('layoutSliceMissingRendersDEF', () => {
  renderScreen(<Home />)
  expect(frames()).toEqual(Object.keys(DEF))
  expect(document.getElementById('home')!.classList.contains('on')).toBe(true)
  const clock = document.querySelector<HTMLElement>('[data-k=clock]')!
  expect(clock.style.gridArea).toBe('1 / 1 / span 2 / span 3')
  expect(clock.dataset.n).toBe('Clock')
})

test('a stored layout from another id scheme renders without crashing and without the unknown ids', () => {
  renderScreen(<Home />, { slices: { layout: fx('layout') } })
  expect(frames()).toContain('system')
  expect(frames()).toContain('tasks')
  for (const k of ['limits', 'upnext', 'media', 'servers']) expect(frames()).not.toContain(k)
})

test('removeSendsWidgetToShelfAndGalleryListsIt', () => {
  renderScreen(<Home />)
  fireEvent.click(screen.getByRole('button', { name: 'Edit Home' }))
  fireEvent.click(screen.getByRole('button', { name: 'Remove Weather' }))
  expect(frames()).not.toContain('weather')
  fireEvent.click(screen.getByRole('button', { name: 'Add widget' }))
  const gal = document.getElementById('gal')!
  expect(gal.style.display).toBe('flex')
  expect(within(gal).getByRole('button', { name: 'Weather' })).toBeTruthy()
  fireEvent.click(within(gal).getByRole('button', { name: 'Weather' }))
  expect(frames()).toContain('weather')
  expect(gal.style.display).toBe('none')
})

test('galleryEmptyShowsAllWidgetsAreOnHome', () => {
  const all = ['clock', 'next', 'claude', 'weather', 'tasks', 'focus', 'battery', 'system', 'countdown', 'note']
  const placed = Object.fromEntries(all.map((k, i) => [k, [i % 6, Math.floor(i / 6), 1, 1]]))
  renderScreen(<Home />, { slices: { layout: layoutEnv(placed) } })
  fireEvent.click(screen.getByRole('button', { name: 'Edit Home' }))
  fireEvent.click(screen.getByRole('button', { name: 'Add widget' }))
  expect(document.getElementById('gal')!.textContent).toBe('All widgets are on Home')
})

test('editing toggles #pad.editing and the ✎/✓ label; going elsewhere leaves it', () => {
  renderScreen(<Fit><Home /></Fit>)
  const pad = document.getElementById('pad')!
  const btn = screen.getByRole('button', { name: 'Edit Home' })
  expect(btn.textContent).toBe('✎')
  fireEvent.click(btn)
  expect(pad.classList.contains('editing')).toBe(true)
  expect(btn.textContent).toBe('✓')
  fireEvent.click(btn)
  expect(pad.classList.contains('editing')).toBe(false)
})

test('view-only devices get a disabled edit button with the standard tooltip', () => {
  renderScreen(<Home />, { slices: { appinfo: fx('appinfo', 'lan-view') } })
  const btn = screen.getByRole('button', { name: 'Edit Home' }) as HTMLButtonElement
  expect(btn.disabled).toBe(true)
  expect(btn.title).toBe('View-only device')
})

test('the native context menu (iPad long-press callout) is suppressed on widgets outside edit mode', () => {
  renderScreen(<Home />)
  const clock = document.querySelector('[data-k=clock]')!
  expect(fireEvent.contextMenu(clock)).toBe(false) // false = preventDefault was called
})

test('frames carry their span and wrap the widget in a face', () => {
  renderScreen(<Home />)
  const clock = document.querySelector<HTMLElement>('[data-k=clock]')!
  expect([clock.dataset.w, clock.dataset.h]).toEqual(['3', '2'])
  expect(clock.querySelector(':scope > .face')).toBeTruthy()
})

test.each([
  ['checkbox', 'Water plants'],
  ['button', 'Start'],
])('pressing a %s inside a widget does not open another screen', async (role, name) => {
  const reminders = { ...fx('reminders'), data: { openCount: 1, today: [{ id: 'r1', title: 'Water plants', done: false }] } }
  renderScreen(<Home />, { slices: { reminders, timer: fx('timer', 'idle') } })
  const control = await screen.findByRole(role, { name })
  fireEvent.pointerDown(control)
  fireEvent.pointerUp(window)
  expect(useUi.getState().screen).toBe('home')
})

test('gallery shows a preview that is hidden from assistive tech beside each Add button', async () => {
  renderScreen(<Home />)
  fireEvent.click(screen.getByRole('button', { name: 'Edit Home' }))
  fireEvent.click(screen.getByRole('button', { name: 'Remove Weather' }))
  fireEvent.click(screen.getByRole('button', { name: 'Add widget' }))
  const gal = document.getElementById('gal')!
  await waitFor(() => expect(gal.querySelector('.gprev[aria-hidden="true"]')).toBeTruthy())
  expect(within(gal).getByRole('button', { name: 'Weather' })).toBeTruthy()
})
