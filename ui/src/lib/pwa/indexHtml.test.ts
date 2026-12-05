import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'

test('the main HTML links the installed-app assets and enables safe areas', () => {
  const html = new DOMParser().parseFromString(readFileSync('index.html', 'utf8'), 'text/html')
  expect(html.querySelector('meta[name="viewport"]')?.getAttribute('content')).toContain('viewport-fit=cover')
  expect(html.querySelector('meta[name="apple-mobile-web-app-capable"]')?.getAttribute('content')).toBe('yes')
  expect(html.querySelector('meta[name="apple-mobile-web-app-status-bar-style"]')?.getAttribute('content')).toBe('black')
  expect(html.querySelector('link[rel="manifest"]')?.getAttribute('href')).toBe('/manifest.webmanifest')
  expect(html.querySelector('link[rel="apple-touch-icon"]')?.getAttribute('href')).toBe('/apple-touch-icon.png')
})
