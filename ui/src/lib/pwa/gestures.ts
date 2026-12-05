const guardedStyles = {
  '-webkit-touch-callout': 'none',
  'user-select': 'none',
  'overscroll-behavior': 'none',
  'touch-action': 'manipulation',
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

function canScroll(event: Event, stage: HTMLElement): boolean {
  if (closestTarget(event, '[data-allow-scroll]')) return true
  const view = stage.ownerDocument.defaultView
  let target = event.target
  while (view && target instanceof Element && target !== stage) {
    const style = view.getComputedStyle(target)
    const scrollable = /^(auto|scroll)$/
    if (scrollable.test(style.overflowY || style.overflow) && target.scrollHeight > target.clientHeight) return true
    if (scrollable.test(style.overflowX || style.overflow) && target.scrollWidth > target.clientWidth) return true
    target = target.parentElement
  }
  return false
}

export function installGestureGuards(element: HTMLElement): () => void {
  const restoreStage = applyStyles(element)
  const restoreBody = applyStyles(element.ownerDocument.body)
  const prevent = (event: Event) => event.preventDefault()
  const protectSelection = (event: Event) => {
    if (!closestTarget(event, 'input, textarea, select, [contenteditable]:not([contenteditable="false"])')) prevent(event)
  }
  const protectScroll = (event: TouchEvent) => {
    if (event.touches.length > 1 || !canScroll(event, element)) prevent(event)
  }

  element.addEventListener('gesturestart', prevent)
  element.addEventListener('gesturechange', prevent)
  element.addEventListener('touchmove', protectScroll, { passive: false })
  element.addEventListener('contextmenu', protectSelection)
  element.addEventListener('selectstart', protectSelection)
  return () => {
    restoreBody()
    restoreStage()
    element.removeEventListener('gesturestart', prevent)
    element.removeEventListener('gesturechange', prevent)
    element.removeEventListener('touchmove', protectScroll)
    element.removeEventListener('contextmenu', protectSelection)
    element.removeEventListener('selectstart', protectSelection)
  }
}
