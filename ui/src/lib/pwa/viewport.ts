import { useEffect, useState } from 'react'
import { fitScale } from '../../app/fit'

export type Insets = { top: number; right: number; bottom: number; left: number }
export type StageViewport = { width: number; height: number; scale: number }

export function computeStageViewport(viewport: { width: number; height: number }, insets: Insets) {
  return {
    width: Math.max(0, viewport.width - insets.left - insets.right),
    height: Math.max(0, viewport.height - insets.top - insets.bottom),
  }
}

export function readSafeAreaInsets(doc: Document = document): Insets {
  const probe = doc.createElement('div')
  probe.style.cssText = [
    'position:fixed', 'visibility:hidden', 'pointer-events:none',
    'padding-top:env(safe-area-inset-top, 0px)', 'padding-right:env(safe-area-inset-right, 0px)',
    'padding-bottom:env(safe-area-inset-bottom, 0px)', 'padding-left:env(safe-area-inset-left, 0px)',
  ].join(';')
  doc.body.append(probe)
  try {
    const style = doc.defaultView?.getComputedStyle(probe)
    return {
      top: Number.parseFloat(style?.paddingTop ?? '') || 0,
      right: Number.parseFloat(style?.paddingRight ?? '') || 0,
      bottom: Number.parseFloat(style?.paddingBottom ?? '') || 0,
      left: Number.parseFloat(style?.paddingLeft ?? '') || 0,
    }
  } finally {
    probe.remove()
  }
}

function read(): StageViewport {
  const viewport = window.visualViewport ?? { width: window.innerWidth, height: window.innerHeight }
  const { width, height } = computeStageViewport(viewport, readSafeAreaInsets())
  return { width, height, scale: fitScale(width, height) }
}

export function useStageViewport(): StageViewport {
  const [viewport, setViewport] = useState(read)
  useEffect(() => {
    const visualViewport = window.visualViewport
    const update = () => setViewport(read())
    window.addEventListener('resize', update)
    visualViewport?.addEventListener('resize', update)
    visualViewport?.addEventListener('scroll', update)
    return () => {
      window.removeEventListener('resize', update)
      visualViewport?.removeEventListener('resize', update)
      visualViewport?.removeEventListener('scroll', update)
    }
  }, [])
  return viewport
}
