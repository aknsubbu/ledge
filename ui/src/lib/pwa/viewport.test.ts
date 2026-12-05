import { act, renderHook } from '@testing-library/react'
import { expect, test } from 'vitest'
import { fitScale } from '../../app/fit'
import { computeStageViewport, readSafeAreaInsets, useStageViewport } from './viewport'

test('subtracts the safe area from the visual viewport and clamps at zero', () => {
  expect(computeStageViewport({ width: 1180, height: 820 }, { top: 0, right: 0, bottom: 20, left: 0 }))
    .toEqual({ width: 1180, height: 800 })
  expect(computeStageViewport({ width: 10, height: 10 }, { top: 0, right: 20, bottom: 20, left: 0 }))
    .toEqual({ width: 0, height: 0 })
})

test('uses zero insets where CSS environment variables are unavailable', () => {
  const before = document.body.childElementCount
  expect(readSafeAreaInsets()).toEqual({ top: 0, right: 0, bottom: 0, left: 0 })
  expect(document.body.childElementCount).toBe(before)
})

test('reads visual viewport updates and falls back to window dimensions', () => {
  const previous = Object.getOwnPropertyDescriptor(window, 'visualViewport')
  const viewport = Object.assign(new EventTarget(), { width: 1180, height: 800 })
  Object.defineProperty(window, 'visualViewport', { value: viewport, configurable: true })
  try {
    const hook = renderHook(useStageViewport)
    expect(hook.result.current).toEqual({ width: 1180, height: 800, scale: fitScale(1180, 800) })

    act(() => {
      viewport.width = 1100
      viewport.dispatchEvent(new Event('resize'))
    })
    expect(hook.result.current.width).toBe(1100)
    act(() => {
      viewport.height = 700
      viewport.dispatchEvent(new Event('scroll'))
    })
    expect(hook.result.current.height).toBe(700)
    hook.unmount()
  } finally {
    if (previous) Object.defineProperty(window, 'visualViewport', previous)
    else Reflect.deleteProperty(window, 'visualViewport')
  }
  const fallback = renderHook(useStageViewport)
  expect(fallback.result.current.width).toBe(window.innerWidth)
  expect(fallback.result.current.height).toBe(window.innerHeight)
})
