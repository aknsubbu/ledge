export type Throttled<A extends unknown[]> = ((...args: A) => void) & { flush(): void; cancel(): void }
export type Debounced<A extends unknown[]> = ((...args: A) => void) & { flush(): void; cancel(): void }

// Leading + trailing throttle: the first call runs immediately; calls inside the window keep only the last args.
export function throttle<A extends unknown[]>(fn: (...args: A) => void, ms: number): Throttled<A> {
  let timer: ReturnType<typeof setTimeout> | undefined
  let pending: A | undefined
  const run = (args: A) => {
    fn(...args)
    timer = setTimeout(onTimer, ms)
  }
  const onTimer = () => {
    if (pending) {
      const a = pending
      pending = undefined
      run(a)
    } else {
      timer = undefined
    }
  }
  const t = (...args: A) => {
    if (timer === undefined) run(args)
    else pending = args
  }
  t.flush = () => {
    if (pending === undefined) return
    clearTimeout(timer)
    const a = pending
    pending = undefined
    run(a)
  }
  t.cancel = () => {
    clearTimeout(timer)
    timer = undefined
    pending = undefined
  }
  return t
}

// Trailing debounce: fires once after `ms` of quiet with the last args.
export function debounce<A extends unknown[]>(fn: (...args: A) => void, ms: number): Debounced<A> {
  let timer: ReturnType<typeof setTimeout> | undefined
  let pending: A | undefined
  const d = (...args: A) => {
    pending = args
    clearTimeout(timer)
    timer = setTimeout(() => {
      timer = undefined
      const a = pending
      pending = undefined
      if (a) fn(...a)
    }, ms)
  }
  d.flush = () => {
    if (pending === undefined) return
    clearTimeout(timer)
    timer = undefined
    const a = pending
    pending = undefined
    fn(...a)
  }
  d.cancel = () => {
    clearTimeout(timer)
    timer = undefined
    pending = undefined
  }
  return d
}
