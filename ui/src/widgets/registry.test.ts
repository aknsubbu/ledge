import { expect, test } from 'vitest'
import { widgets } from './registry'

test('keysAreExactlyTheTen', () => {
  expect(Object.keys(widgets).sort()).toEqual(
    ['battery', 'claude', 'clock', 'countdown', 'focus', 'next', 'note', 'system', 'tasks', 'weather'],
  )
})

test('every key loads a module with a Component, defaultRect and minSize', async () => {
  for (const [key, entry] of Object.entries(widgets)) {
    expect(entry.name.length, key).toBeGreaterThan(0)
    const mod = await entry.load()
    expect(typeof mod.Component, key).toBe('function')
    expect(mod.defaultRect.length, key).toBe(4)
    expect(mod.minSize.length, key).toBe(2)
  }
})
