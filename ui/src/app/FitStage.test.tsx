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
