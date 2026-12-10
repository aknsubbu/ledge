import { render } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Rect } from '../types'
import { Gauge } from './Gauge'
import { sizeOf } from './size'

test.each([
  [[0, 0, 1, 1], 's'],
  [[0, 0, 2, 1], 'm'],
  [[0, 0, 3, 1], 'w'],
  [[0, 0, 6, 1], 'w'],
  [[0, 0, 1, 2], 't'],
  [[0, 0, 2, 2], 'l'],
  [[0, 0, 3, 2], 'xl'],
  [[0, 0, 6, 4], 'xl'],
])('sizeOf(%j)=%s', (r, s) => expect(sizeOf(r as Rect)).toBe(s))

test('gauge with no value draws only the track', () => {
  const { container } = render(<Gauge pct={null} color="red" />)
  expect(container.querySelectorAll('circle')).toHaveLength(1)
})

test('gauge with a value draws the arc and its centre content', () => {
  const { container } = render(
    <Gauge pct={38} color="red">
      38%
    </Gauge>,
  )
  expect(container.querySelectorAll('circle')).toHaveLength(2)
  expect(container.textContent).toBe('38%')
})

test('gauge clamps to 0..100', () => {
  const { container } = render(<Gauge pct={140} color="red" />)
  expect(container.querySelector('.gauge')!.getAttribute('data-pct')).toBe('100')
})
