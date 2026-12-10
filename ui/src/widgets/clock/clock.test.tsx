import { render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { handAngles } from './Dial'
import { Component } from './index'

afterEach(() => vi.useRealTimers())

test('clock.formatsUnpaddedHour', () => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(2027, 0, 15, 9, 5))
  render(<Component />)
  expect(screen.getByText('9:05')).toBeTruthy()
})

test('hand angles', () => {
  expect(handAngles(new Date(2027, 0, 1, 3, 0, 0))).toEqual({ hour: 90, minute: 0, second: 0 })
  expect(handAngles(new Date(2027, 0, 1, 21, 5, 30))).toEqual({ hour: 272.5, minute: 33, second: 180 })
})

test('shows the dial, weekday and date in 24-hour time', () => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(2027, 0, 15, 21, 5))
  render(<Component />)
  expect(screen.getByText('21:05')).toBeTruthy()
  expect(screen.getByText('Friday')).toBeTruthy()
  expect(screen.getByText('15 January')).toBeTruthy()
  expect(document.querySelector('svg.dial')).toBeTruthy()
})
