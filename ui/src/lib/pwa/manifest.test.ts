import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { expect, test } from 'vitest'

const publicDirectory = resolve(process.cwd(), 'public')
function expectPng(file: string, size: number) {
  const png = readFileSync(resolve(publicDirectory, file))
  expect(png.toString('hex', 0, 8)).toBe('89504e470d0a1a0a')
  expect(png.readUInt32BE(16)).toBe(size)
  expect(png.readUInt32BE(20)).toBe(size)
}

test('the manifest describes the standalone app and references matching PNGs', () => {
  const manifest = JSON.parse(readFileSync(resolve(publicDirectory, 'manifest.webmanifest'), 'utf8'))
  expect(manifest).toMatchObject({
    name: 'Ledge', display: 'standalone', orientation: 'landscape',
    theme_color: '#000000', background_color: '#000000', start_url: '/',
  })
  expect(manifest.icons.map(({ sizes, purpose }: { sizes: string; purpose: string }) => [sizes, purpose]))
    .toEqual([['192x192', 'any'], ['512x512', 'any'], ['512x512', 'maskable']])
  for (const { src, sizes } of manifest.icons) expectPng(src.slice(1), parseInt(sizes, 10))
  expectPng('apple-touch-icon.png', 180)
})
