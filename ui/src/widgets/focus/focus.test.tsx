import { render, screen } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import { FOCUS_KEY } from '../../lib/keys'
import { Component } from './index'

afterEach(() => localStorage.clear())

test('focus.showsRemainingFromStorage', () => {
  localStorage.setItem(
    FOCUS_KEY,
    JSON.stringify({ status: 'running', durationSec: 1500, endsAt: Date.now() + 600_000, remainingSec: 600 }),
  )
  render(<Component />)
  expect(screen.getByText('10:00')).toBeTruthy()
})

test('focus.idleShowsTapToStart', () => {
  render(<Component />)
  expect(screen.getByText('25:00')).toBeTruthy()
  expect(screen.getByText('tap to start')).toBeTruthy()
})
