import { act } from '@testing-library/react'
import { expect, test } from 'vitest'
import { useUi } from '../store/ui'
import { renderScreen } from '../test/harness'
import { Fit } from './FitStage'

test('stage has a wallpaper element behind the content', () => {
  renderScreen(
    <Fit>
      <span />
    </Fit>,
  )
  expect(document.querySelector('#pad > #wall:first-child')).toBeTruthy()
})

test('settings screen renders unscaled at viewport size for responsive reflow', () => {
  Object.defineProperty(window, 'innerWidth', { configurable: true, value: 820 })
  Object.defineProperty(window, 'innerHeight', { configurable: true, value: 1180 })
  renderScreen(
    <Fit>
      <span />
    </Fit>,
  )
  act(() => useUi.setState({ screen: 'settings' }))
  const pad = document.getElementById('pad') as HTMLElement
  expect(pad.style.width).toBe('820px')
  expect(pad.style.height).toBe('1180px')
  expect(pad.style.transform).toBe('scale(1)')
})

// Scaling Settings differently made the sidebar and mini player change size between tabs.
test.each([
  [1373, 822],
  [1180, 820],
  [1000, 700],
])('at %ix%i the settings screen is scaled like every other screen', (width, height) => {
  Object.defineProperty(window, 'innerWidth', { configurable: true, value: width })
  Object.defineProperty(window, 'innerHeight', { configurable: true, value: height })
  act(() => useUi.setState({ screen: 'home' }))
  renderScreen(
    <Fit>
      <span />
    </Fit>,
  )
  const pad = () => document.getElementById('pad') as HTMLElement
  const home = [pad().style.width, pad().style.height, pad().style.transform]
  act(() => useUi.setState({ screen: 'settings' }))
  expect([pad().style.width, pad().style.height, pad().style.transform]).toEqual(home)
})
