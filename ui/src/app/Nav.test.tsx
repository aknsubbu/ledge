import { fireEvent, screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import { renderScreen } from '../test/harness'
import { useUi } from '../store/ui'
import { Fit } from './FitStage'
import Nav from './Nav'

test('nav has the six wireframe buttons plus settings, in order', () => {
  renderScreen(<Fit><Nav /></Fit>)
  const labels = screen.getAllByRole('button').map((b) => b.getAttribute('aria-label'))
  expect(labels).toEqual(['Home', 'Claude', 'Dev', 'Canvas', 'Day', 'Mac', 'Settings'])
})

test('clicking a nav button calls go(); #pad carries onhome only on Home', () => {
  renderScreen(<Fit><Nav /></Fit>)
  const pad = document.getElementById('pad')!
  expect(pad.classList.contains('onhome')).toBe(true)
  fireEvent.click(screen.getByRole('button', { name: 'Claude' }))
  expect(useUi.getState().screen).toBe('claude')
  expect(pad.classList.contains('onhome')).toBe(false)
})
