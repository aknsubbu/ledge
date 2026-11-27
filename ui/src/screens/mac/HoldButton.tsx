import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'

type Props = {
  ms?: number
  onComplete: () => void
  disabled?: boolean
  title?: string
  children: ReactNode
}

// Fires onComplete once after `ms` of continuous press. Release, leave or cancel before that does nothing.
export function HoldButton({ ms = 800, onComplete, disabled, title, children }: Props) {
  const [holding, setHolding] = useState(false)
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)

  useEffect(() => () => clearTimeout(timer.current), [])

  const cancel = () => {
    clearTimeout(timer.current)
    timer.current = undefined
    setHolding(false)
  }
  const start = () => {
    if (disabled || timer.current !== undefined) return
    setHolding(true)
    timer.current = setTimeout(() => {
      timer.current = undefined
      setHolding(false)
      onComplete()
    }, ms)
  }

  return (
    <button
      type="button"
      className={holding ? 't hold on' : 't hold'}
      disabled={disabled}
      title={title}
      onPointerDown={start}
      onPointerUp={cancel}
      onPointerLeave={cancel}
      onPointerCancel={cancel}
    >
      {children}
      <svg className="hold-ring" viewBox="0 0 36 36" aria-hidden="true" style={{ '--ms': `${ms}ms` } as CSSProperties}>
        <circle cx="18" cy="18" r="15.9" pathLength="100" />
      </svg>
    </button>
  )
}
