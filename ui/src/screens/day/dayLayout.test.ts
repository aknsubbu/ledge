import { expect, test } from 'vitest'
import { dayBlocks } from './dayLayout'

const at = (h: number, m = 0) => new Date(2027, 0, 15, h, m).getTime() / 1000
const ev = (id: string, start: number, end: number, allDay = false) => ({ id, title: id, start, end, allDay })

test('overlapping events share the width', () => {
  const { blocks } = dayBlocks([ev('a', at(10), at(11)), ev('b', at(10, 30), at(11, 30)), ev('c', at(13), at(14))], 60)
  expect(blocks.map((b) => [b.event.id, b.lane, b.lanes])).toEqual([
    ['a', 0, 2],
    ['b', 1, 2],
    ['c', 0, 1],
  ])
})

test('short events stay tappable and do not cover the next one', () => {
  const { blocks } = dayBlocks([ev('a', at(10), at(10, 5)), ev('b', at(10, 15), at(11))], 60)
  expect(blocks[0]!.height).toBe(44)
  expect(blocks[0]!.lanes).toBe(2)
})

test('all-day events are not placed on the hour grid', () => {
  expect(dayBlocks([ev('x', at(0), at(23), true)], 60).blocks).toEqual([])
})

test('the grid runs from the first hour to the end of the last block', () => {
  const { startHour, endHour, blocks } = dayBlocks([ev('a', at(9, 30), at(10)), ev('b', at(13), at(14, 15))], 60)
  expect([startHour, endHour]).toEqual([9, 15])
  expect(blocks.map((b) => b.top)).toEqual([30, 240])
})
