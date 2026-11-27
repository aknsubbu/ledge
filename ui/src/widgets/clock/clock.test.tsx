import { render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { Component } from './index'

afterEach(() => vi.useRealTimers())

test('clock.formatsUnpaddedHour', () => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(2027, 0, 15, 9, 5))
  render(<Component />)
  expect(screen.getByText('9:05')).toBeTruthy()
})
