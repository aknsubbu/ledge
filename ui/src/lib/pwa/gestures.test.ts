import { expect, test } from 'vitest'
import { installGestureGuards } from './gestures'

function preventable(target: HTMLElement, type: string, touches?: number) {
  const event = new Event(type, { bubbles: true, cancelable: true })
  if (touches !== undefined) Object.defineProperty(event, 'touches', { value: { length: touches } })
  target.dispatchEvent(event)
  return event.defaultPrevented
}

test('guards stage gestures while preserving selection in inputs and marked scroll areas', () => {
  const stage = document.createElement('div')
  const input = document.createElement('input')
  const scroll = document.createElement('div')
  scroll.dataset.allowScroll = ''
  stage.append(input, scroll)
  document.body.append(stage)
  stage.style.userSelect = 'text'
  const cleanup = installGestureGuards(stage)

  expect(stage.style.userSelect).toBe('none')
  expect(preventable(stage, 'gesturestart')).toBe(true)
  expect(preventable(stage, 'gesturechange')).toBe(true)
  expect(preventable(stage, 'touchmove', 1)).toBe(true)
  expect(preventable(scroll, 'touchmove', 1)).toBe(false)
  expect(preventable(scroll, 'touchmove', 2)).toBe(true)
  expect(preventable(stage, 'contextmenu')).toBe(true)
  expect(preventable(input, 'contextmenu')).toBe(false)
  expect(preventable(stage, 'selectstart')).toBe(true)
  expect(preventable(input, 'selectstart')).toBe(false)

  cleanup()
  expect(stage.style.userSelect).toBe('text')
  expect(preventable(stage, 'touchmove', 1)).toBe(false)
  stage.remove()
})
