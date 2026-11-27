import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { expect, test } from 'vitest'

// vitest runs with ui/ as the working directory (npm --prefix ui test).
const wireframe = readFileSync(resolve(process.cwd(), '../docs/design/command-centre-v5.html'), 'utf8')
const ported = readFileSync(resolve(process.cwd(), 'src/styles/wireframe.css'), 'utf8')

const squash = (s: string) => s.replace(/\s+/g, '')

test('equalsWireframeMinusDropped', () => {
  const style = /<style>([\s\S]*?)<\/style>/.exec(wireframe)?.[1]
  expect(style).toBeDefined()

  // The three permitted edits, each must match exactly once.
  const edits: [string, string][] = [
    ['p.cap{text-align:center;color:#98989f;margin-bottom:12px}', ''],
    ['border:14px solid #2c2c2e;border-radius:40px;', ''],
    [';padding:16px}', '}'],
  ]
  let expected = style!
  for (const [from, to] of edits) {
    expect(expected.split(from).length - 1).toBe(1)
    expected = expected.replace(from, to)
  }

  expect(squash(ported)).toBe(squash(expected))
})
