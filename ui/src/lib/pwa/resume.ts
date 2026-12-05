type ResumeOptions = { debounceMs?: number; doc?: Document; win?: Window }

export function onResume(callback: () => void, options: ResumeOptions = {}): () => void {
  const doc = options.doc ?? document
  const win = options.win ?? window
  const debounceMs = options.debounceMs ?? 300
  let timer: number | undefined

  const schedule = () => {
    win.clearTimeout(timer)
    timer = win.setTimeout(callback, debounceMs)
  }
  const onVisibility = () => {
    if (doc.visibilityState === 'visible') schedule()
    else win.clearTimeout(timer)
  }

  doc.addEventListener('visibilitychange', onVisibility)
  win.addEventListener('pageshow', schedule)
  win.addEventListener('online', schedule)
  return () => {
    win.clearTimeout(timer)
    doc.removeEventListener('visibilitychange', onVisibility)
    win.removeEventListener('pageshow', schedule)
    win.removeEventListener('online', schedule)
  }
}
