import { expect, test } from 'vitest'
import { installGestureGuards } from './gestures'

function preventable(target: HTMLElement, type: string, touches?: number) {
  const event = new Event(type, { bubbles: true, cancelable: true })
  if (touches !== undefined) Object.defineProperty(event, 'touches', { value: { length: touches } })
  target.dispatchEvent(event)
  return event.defaultPrevented
}

test('guards stage gestures while leaving one-finger drags to the browser', () => {
  const stage = document.createElement('div')
  const input = document.createElement('input')
  input.type = 'range'
  stage.append(input)
  document.body.append(stage)
  stage.style.userSelect = 'text'
  const cleanup = installGestureGuards(stage)

  expect(stage.style.userSelect).toBe('none')
  // CSS, not JavaScript, stops the page panning: cancelling touchmove also froze native sliders.
  for (const element of [stage, document.body, document.documentElement]) {
    expect(element.style.getPropertyValue('touch-action')).toBe('none')
  }
  expect(preventable(stage, 'gesturestart')).toBe(true)
  expect(preventable(stage, 'gesturechange')).toBe(true)
  expect(preventable(stage, 'touchmove', 1)).toBe(false)
  expect(preventable(input, 'touchmove', 1)).toBe(false)
  expect(preventable(stage, 'touchmove', 2)).toBe(true)
  expect(preventable(stage, 'contextmenu')).toBe(true)
  expect(preventable(input, 'contextmenu')).toBe(false)
  expect(preventable(stage, 'selectstart')).toBe(true)
  expect(preventable(input, 'selectstart')).toBe(false)

  cleanup()
  expect(stage.style.userSelect).toBe('text')
  expect(preventable(stage, 'touchmove', 2)).toBe(false)
  expect(document.documentElement.style.getPropertyValue('touch-action')).toBe('')
  stage.remove()
})
