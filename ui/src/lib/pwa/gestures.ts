const guardedStyles = {
  '-webkit-touch-callout': 'none',
  'user-select': 'none',
  'overscroll-behavior': 'none',
  // The browser stops panning itself. Scroll areas still scroll: `touch-action` stops at the nearest scroller.
  'touch-action': 'none',
}

function applyStyles(element: HTMLElement): () => void {
  const previous = Object.entries(guardedStyles).map(([property, value]) => {
    const original = element.style.getPropertyValue(property)
    const priority = element.style.getPropertyPriority(property)
    element.style.setProperty(property, value)
    return { property, original, priority }
  })
  return () => {
    for (const { property, original, priority } of previous) {
      element.style.setProperty(property, original, priority)
    }
  }
}

function closestTarget(event: Event, selector: string): Element | null {
  const target = event.target
  return target instanceof Element ? target.closest(selector) : null
}

export function installGestureGuards(element: HTMLElement): () => void {
  const restoreStage = applyStyles(element)
  const restoreBody = applyStyles(element.ownerDocument.body)
  const restoreRoot = applyStyles(element.ownerDocument.documentElement)
  const prevent = (event: Event) => event.preventDefault()
  const protectSelection = (event: Event) => {
    if (!closestTarget(event, 'input, textarea, select, [contenteditable]:not([contenteditable="false"])')) prevent(event)
  }
  // One-finger drags are never cancelled: that froze native controls such as the volume slider.
  const preventPinch = (event: TouchEvent) => {
    if (event.touches.length > 1) prevent(event)
  }

  element.addEventListener('gesturestart', prevent)
  element.addEventListener('gesturechange', prevent)
  element.addEventListener('touchmove', preventPinch, { passive: false })
  element.addEventListener('contextmenu', protectSelection)
  element.addEventListener('selectstart', protectSelection)
  return () => {
    restoreRoot()
    restoreBody()
    restoreStage()
    element.removeEventListener('gesturestart', prevent)
    element.removeEventListener('gesturechange', prevent)
    element.removeEventListener('touchmove', preventPinch)
    element.removeEventListener('contextmenu', protectSelection)
    element.removeEventListener('selectstart', protectSelection)
  }
}
