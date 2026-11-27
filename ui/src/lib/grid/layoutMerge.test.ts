import { describe, expect, test } from 'vitest'
import { fx } from '../../test/harness'
import { DEF, hit, inside, validateLayout, type Rect } from './engine'

const KNOWN = ['clock', 'next', 'claude', 'weather', 'tasks', 'focus', 'battery', 'system', 'countdown', 'note']

function sound(placed: Record<string, Rect>) {
  const entries = Object.entries(placed)
  for (const [k, r] of entries) {
    expect(KNOWN, k).toContain(k)
    expect(inside(r), k).toBe(true)
  }
  for (let i = 0; i < entries.length; i++)
    for (let j = i + 1; j < entries.length; j++)
      expect(hit(entries[i]![1], entries[j]![1]), `${entries[i]![0]} vs ${entries[j]![0]}`).toBe(false)
}

describe('layout merge (widget ids are owned by the UI)', () => {
  test('unknownIdsIgnored', () => {
    const placed = { clock: [0, 0, 3, 2], limits: [3, 0, 3, 1], upnext: [0, 2, 2, 1] }
    const out = validateLayout({ version: 1, placed }, KNOWN)
    expect(out).not.toHaveProperty('limits')
    expect(out).not.toHaveProperty('upnext')
    expect(out.clock).toEqual([0, 0, 3, 2])
    sound(out)
  })

  test('unknown ids never crash, whatever their value', () => {
    expect(() => validateLayout({ version: 1, placed: { a: [0, 0, 1, 1], b: 'x', c: null } }, KNOWN)).not.toThrow()
  })

  test('missingWidgetsAppended: a foreign-scheme layout gets the missing default widgets back', () => {
    const placed = { clock: [0, 0, 2, 2], mystery: [2, 0, 1, 1] }
    const out = validateLayout({ version: 1, placed }, KNOWN)
    expect(out.clock).toEqual([0, 0, 2, 2])
    for (const k of Object.keys(DEF)) expect(out, k).toHaveProperty(k)
    expect(out).not.toHaveProperty('mystery')
    expect(out.next).toEqual(DEF.next) // default position when it is free
    sound(out)
  })

  test('appended widgets that no longer fit their default spot take the first free spot or stay on the shelf', () => {
    const placed = { claude: [0, 0, 6, 3], x: [0, 3, 1, 1] }
    const out = validateLayout({ version: 1, placed }, KNOWN)
    expect(out.claude).toEqual([0, 0, 6, 3])
    sound(out)
    expect(Object.keys(out).length).toBeGreaterThan(1)
  })

  test('a layout with only known ids is the user’s choice: removed widgets stay removed', () => {
    const out = validateLayout({ version: 1, placed: { clock: [0, 0, 3, 2] } }, KNOWN)
    expect(out).toEqual({ clock: [0, 0, 3, 2] })
  })

  test('the contract fixture (limits, system, upnext, media, tasks, servers) yields a sound layout', () => {
    const out = validateLayout(fx('layout').data, KNOWN)
    sound(out)
    expect(out.system).toEqual([2, 0, 2, 2])
    expect(out.tasks).toEqual([0, 2, 3, 2])
    for (const k of ['limits', 'upnext', 'media', 'servers']) expect(out).not.toHaveProperty(k)
  })
})
